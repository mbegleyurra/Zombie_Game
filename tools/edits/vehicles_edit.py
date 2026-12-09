#!/usr/bin/env python3
"""Every car on the map is drivable: replay of the vehicles edit as minimal TEXT edits of the baked .tscn files.

Run from the project root (re-runnable; safe on top of scenes where unrelated nodes changed):
    python3 tools/edits/vehicles_edit.py            # apply
    python3 tools/edits/vehicles_edit.py --check    # report only, write nothing (exit 1 if an edit is still pending)
    python3 tools/edits/vehicles_edit.py --root /path/to/other/checkout   # apply to another project root

Input: tools/edits/vehicles_plan.json (written by tools/edits/plan_vehicles.gd; re-plan only if cars should move).
  removals: static Kenney car wrappers {scene: props|buildings, path} -> the wrapper block and every descendant block are
            removed; for buildings the matching bake collider box in the sibling `Collision` body (same transform/size) is
            removed too; ext_resources / sub_resources that nothing references any more are dropped.
  cars:     drivable cars {name, kind, xf} -> scenes/world/baked/vehicles.tscn `Vehicles/<name>` (vehicle.gd body) and
            scenes/world/baked/markers.tscn `VehicleSpawns/<name>` (Marker3D, group vehicle_spawn, meta kind) are
            replaced in place when present, appended otherwise.
Nothing else in the files is touched (no re-save through PackedScene, no reordering).
"""
import json
import math
import os
import re
import sys
import zlib

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
BAKED = os.path.join(ROOT, "scenes", "world", "baked")
PLAN = os.path.join(ROOT, "tools", "edits", "vehicles_plan.json")
CAR_DIR = "res://assets/kenney/cars/"
NOT_CARS = ("cone", "box", "debris", "wheel")
HEADER = re.compile(r'^\[(gd_scene|ext_resource|sub_resource|node|connection|editable)[ \]]')
NUM = r'-?[0-9.]+(?:e-?[0-9]+)?'


# ------------------------------------------------------------------ tscn text model

class Block:
    def __init__(self, lines):
        self.lines = lines              # including the header line and trailing blank lines
        self.head = lines[0]
        m = HEADER.match(self.head)
        self.kind = m.group(1) if m else "pre"

    def attr(self, key):
        m = re.search(r'\b' + key + r'="([^"]*)"', self.head)
        return m.group(1) if m else None

    @property
    def path(self):
        if self.kind != "node":
            return None
        name, parent = self.attr("name"), self.attr("parent")
        if parent is None:
            return "."
        return name if parent == "." else parent + "/" + name

    def prop(self, key):
        for ln in self.lines[1:]:
            if ln.startswith(key + " = "):
                return ln[len(key) + 3:].rstrip("\n")
        return None

    def text(self):
        return "".join(self.lines)


def parse(path):
    with open(path, encoding="utf-8") as f:
        lines = f.readlines()
    blocks, cur = [], []
    for ln in lines:
        if HEADER.match(ln) and cur:
            blocks.append(Block(cur))
            cur = []
        cur.append(ln)
    if cur:
        blocks.append(Block(cur))
    return blocks


def write(path, blocks):
    with open(path, "w", encoding="utf-8") as f:
        f.write("".join(b.text() for b in blocks))


def floats(s):
    """Numbers inside the parentheses of e.g. Transform3D(...) / Vector3(...) (the "3" of the type name is skipped)."""
    inner = s[s.index("(") + 1:s.rindex(")")] if "(" in s else s
    return [float(x) for x in re.findall(NUM, inner)]


def fmt(v):
    if abs(v) < 5e-9:
        return "0"
    return "%.7g" % v


def xf_text(xf):
    return "Transform3D(%s)" % ", ".join(fmt(v) for v in xf)


def refs(text, what):
    return set(re.findall(what + r'\("([^"]+)"\)', text))


def drop_unused_resources(blocks, candidates_ext, candidates_sub):
    """Remove ext/sub resources (only ids in the candidate sets) that no remaining block references."""
    removed = 0
    changed = True
    while changed:
        changed = False
        for b in list(blocks):
            rid = b.attr("id")
            if b.kind == "ext_resource" and rid in candidates_ext:
                what = "ExtResource"
            elif b.kind == "sub_resource" and rid in candidates_sub:
                what = "SubResource"
            else:
                continue
            others = "".join(o.text() for o in blocks if o is not b)
            if rid not in refs(others, what):
                blocks.remove(b)
                candidates_ext |= refs(b.text(), "ExtResource")
                candidates_sub |= refs(b.text(), "SubResource")
                removed += 1
                changed = True
    return removed


def ensure_blank_tail(b):
    """Every block ends with exactly one blank separator line (except possibly the last in the file)."""
    while len(b.lines) > 1 and b.lines[-1].strip() == "":
        b.lines.pop()
    if not b.lines[-1].endswith("\n"):
        b.lines[-1] += "\n"
    b.lines.append("\n")


# ------------------------------------------------------------------ removals

def colbox_blocks(blocks, wrap, by_id):
    """Bake collider box of a location / HandWorld car: CollisionShape3D in <parent>/Collision, origin = car xf *
    (0, h/2, 0), BoxShape3D size = car meta size."""
    size_s = wrap.prop("metadata/size")
    xf_s = wrap.prop("transform")
    if size_s is None or xf_s is None:
        return []
    sz = floats(size_s)
    t = floats(xf_s)
    # Transform3D text is the basis row by row (x.x, y.x, z.x, x.y, ...) then the origin: basis.y = (t1, t4, t7).
    want = (t[9] + t[1] * sz[1] * 0.5, t[10] + t[4] * sz[1] * 0.5, t[11] + t[7] * sz[1] * 0.5)
    parent = wrap.attr("parent")
    coll = "Collision" if parent == "." else parent + "/Collision"
    out = []
    for b in blocks:
        if b.kind != "node" or b.attr("parent") != coll or b.attr("type") != "CollisionShape3D":
            continue
        bt = b.prop("transform")
        sh = b.prop("shape")
        if bt is None or sh is None:
            continue
        o = floats(bt)[9:12]
        if max(abs(o[i] - want[i]) for i in range(3)) > 0.02:
            continue
        m = re.match(r'SubResource\("([^"]+)"\)', sh)
        sub = by_id.get(m.group(1)) if m else None
        if sub is None or sub.prop("size") is None:
            continue
        ss = floats(sub.prop("size"))
        if max(abs(ss[i] - sz[i]) for i in range(3)) > 0.02:
            continue
        out.append(b)
    return out


def apply_removals(scene, items, check):
    path = os.path.join(BAKED, scene + ".tscn")
    blocks = parse(path)
    by_id = {b.attr("id"): b for b in blocks if b.kind == "sub_resource"}
    dead = set()
    done = missing = cols = 0
    for it in items:
        p = it["path"]
        wraps = [b for b in blocks if b.path == p]
        if not wraps:
            missing += 1
            continue
        for b in blocks:
            bp = b.path
            if bp is not None and (bp == p or bp.startswith(p + "/")):
                dead.add(id(b))
        if scene == "buildings":
            for cb in colbox_blocks(blocks, wraps[0], by_id):
                dead.add(id(cb))
                cols += 1
        done += 1
    removed = [b for b in blocks if id(b) in dead]
    cand_ext, cand_sub = set(), set()
    for b in removed:
        cand_ext |= refs(b.text(), "ExtResource")
        cand_sub |= refs(b.text(), "SubResource")
    blocks = [b for b in blocks if id(b) not in dead]
    res = drop_unused_resources(blocks, cand_ext, cand_sub)
    print("%-10s removed %d car wrappers (%d node blocks, %d collider boxes, %d unused resources); %d already gone"
          % (scene, done, len(removed), cols, res, missing))
    # report car models that are still static (new ones added after the plan was made)
    left = []
    ext_cars = {b.attr("id"): b.attr("path") for b in blocks if b.kind == "ext_resource"
                and (b.attr("path") or "").startswith(CAR_DIR)
                and not os.path.basename(b.attr("path")).startswith(NOT_CARS)}
    for b in blocks:
        m = re.search(r'instance=ExtResource\("([^"]+)"\)', b.head)
        if m and m.group(1) in ext_cars:
            left.append(b.path)
    if left:
        print("WARNING   %s still has %d static car models (re-run plan_vehicles.gd): %s" % (scene, len(left), left))
    if not check and removed:
        write(path, blocks)
    return done


# ------------------------------------------------------------------ cars + markers

def unique_id(name, salt, taken):
    v = zlib.crc32((salt + ":" + name).encode()) & 0x7FFFFFFF
    while v in taken or v == 0:
        v = (v + 7919) & 0x7FFFFFFF
    taken.add(v)
    return v


def upsert(path, parent, items, make_block, check):
    """items: [(name, lines-builder)]; replaces `parent/name` blocks in place, appends new ones after the parent's last
    child block. Returns (replaced, added, unchanged)."""
    blocks = parse(path)
    taken = set(int(x) for x in re.findall(r'unique_id=(\d+)', "".join(b.head for b in blocks)))
    rep = add = same = 0
    for name, car in items:
        idx = next((i for i, b in enumerate(blocks) if b.path == parent + "/" + name), None)
        if idx is not None:
            old = blocks[idx]
            m = re.search(r'unique_id=(\d+)', old.head)
            uid = int(m.group(1)) if m else unique_id(name, parent, taken)
            nb = make_block(name, car, uid)
            ensure_blank_tail(nb)
            if old.text().rstrip("\n") == nb.text().rstrip("\n"):
                same += 1
                continue
            if idx == len(blocks) - 1 and not old.text().endswith("\n\n"):
                nb.lines.pop()
            blocks[idx] = nb
            rep += 1
        else:
            uid = unique_id(name, parent, taken)
            nb = make_block(name, car, uid)
            last = max((i for i, b in enumerate(blocks) if b.path == parent or (b.path or "").startswith(parent + "/")
                        and b.attr("parent") == parent), default=len(blocks) - 1)
            ensure_blank_tail(blocks[last])
            ensure_blank_tail(nb)
            if last == len(blocks) - 1:
                nb.lines.pop()
            blocks.insert(last + 1, nb)
            add += 1
    if not check and (rep or add):
        write(path, blocks)
    return rep, add, same


def apply_adjustments(plan):
    """plan["adjust"]: hand corrections on top of the planner's cars (see vehicles_plan.json "adjust_note"):
    {name, pos: [x, y, z], yaw_deg} moves a car to an absolute spot / heading (rotation.y, 0 = nose to -Z);
    {name, flip: true} turns it 180 deg about its own up axis in place (same footprint, nose the other way).
    Computed from the untouched planner xf every run, so re-running is idempotent."""
    by_name = {c["name"]: c for c in plan["cars"]}
    for a in plan.get("adjust", []):
        car = by_name.get(a["name"])
        if car is None:
            print("WARNING   adjust: no car %s in the plan" % a["name"])
            continue
        xf = list(car["xf"])
        if "yaw_deg" in a:
            t = math.radians(float(a["yaw_deg"]))
            c, s = math.cos(t), math.sin(t)
            xf[0:9] = [c, 0.0, s, 0.0, 1.0, 0.0, -s, 0.0, c]
        if a.get("flip"):
            for i in (0, 3, 6, 2, 5, 8):   # basis x and z columns (text is row by row)
                xf[i] = -xf[i]
        if "pos" in a:
            xf[9:12] = [float(v) for v in a["pos"]]
        car["xf"] = xf


def vehicle_script_id(path):
    for b in parse(path):
        if b.kind == "ext_resource" and b.attr("path") == "res://scripts/vehicles/vehicle.gd":
            return b.attr("id")
    raise SystemExit("vehicles.tscn has no vehicle.gd ext_resource")


def main():
    global BAKED
    check = "--check" in sys.argv
    if "--root" in sys.argv:   # apply to another checkout's scenes (the plan is still read from this script's folder)
        BAKED = os.path.join(os.path.abspath(sys.argv[sys.argv.index("--root") + 1]), "scenes", "world", "baked")
    with open(PLAN, encoding="utf-8") as f:
        plan = json.load(f)
    apply_adjustments(plan)
    pending = 0
    for scene in ("props", "buildings"):
        items = [r for r in plan["removals"] if r["scene"] == scene]
        pending += apply_removals(scene, items, check)

    vpath = os.path.join(BAKED, "vehicles.tscn")
    sid = vehicle_script_id(vpath)

    def car_block(name, car, uid):
        return Block([
            '[node name="%s" type="VehicleBody3D" parent="Vehicles" unique_id=%d groups=["vehicles"]]\n' % (name, uid),
            "transform = %s\n" % xf_text(car["xf"]),
            "center_of_mass_mode = 1\n",
            "center_of_mass = Vector3(0, 0.25, 0)\n",
            "freeze_mode = 1\n",
            "linear_damp = 0.05\n",
            "angular_damp = 0.6\n",
            "brake = 25.0\n",
            'script = ExtResource("%s")\n' % sid,
            'kind = "%s"\n' % car["kind"],
        ])

    def marker_block(name, car, uid):
        return Block([
            '[node name="%s" type="Marker3D" parent="VehicleSpawns" unique_id=%d groups=["vehicle_spawn"]]\n' % (name, uid),
            "transform = %s\n" % xf_text(car["xf"]),
            'metadata/kind = "%s"\n' % car["kind"],
        ])

    items = [(c["name"], c) for c in plan["cars"]]
    r = upsert(vpath, "Vehicles", items, car_block, check)
    print("vehicles   cars: %d replaced, %d added, %d unchanged" % r)
    pending += r[0] + r[1]
    r = upsert(os.path.join(BAKED, "markers.tscn"), "VehicleSpawns", items, marker_block, check)
    print("markers    vehicle_spawn markers: %d replaced, %d added, %d unchanged" % r)
    pending += r[0] + r[1]
    print("%s: %d cars in plan" % ("CHECK" if check else "APPLIED", len(items)))
    if check and pending:
        sys.exit(1)


if __name__ == "__main__":
    main()

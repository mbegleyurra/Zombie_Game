#!/usr/bin/env python3
"""Church clean-up pass (agent/church). Re-runnable and idempotent; run AFTER tools/edits/map_edit.py.

    python3 tools/edits/church_edit.py            # from any cwd
    python3 tools/edits/church_edit.py --dry-run  # report only
    godot --headless --path . --script res://tools/edits/refresh_manifest.gd   # then sync manifest counts

Minimal TEXT edits (never a Godot re-save) on the "Saint Brigid Chapel" location (metadata/location_type = "church")
in scenes/world/baked/buildings.tscn and its church loot containers in markers.tscn:

1. Pews: the graveyard bench model's backrest is on its -Z side (seat faces +Z). map_edit.py used to yaw it -90 deg,
   so every pew faced the entrance. Each pew model is re-fitted with yaw +90 deg: seated people face the altar (+X).
2. Removes decorations that make no sense at a church: carved / plain pumpkins (Halloween), loose candles on the
   grass pressed into the back fence, a shovel-in-dirt clipping into a headstone, and the two headstones standing in
   the graveyard gateway (with their colliders), so the gate opens onto the lantern-lined path.
3. The graveyard iron fence was ONE fence model stretched 13 m / 4 m wide (posts turned into huge green blobs);
   each run is re-tiled with native 1 m fence segments (same wrapper, same collider).
4. The gate pillars stood 1.1 m inside the fence, detached from it; they now stand on the fence line at the gate.
   The crooked pine squeezed between fence and back wall (canopy through the wall) moves into the empty NE corner.
5. Loot containers (markers.tscn, table "church", functionality kept): the altar chest was a second altar stone in
   front of the altar -> a low wooden side cabinet with a stone top (graveyard altar-wood, a credence table) against
   the east wall beside the altar; the two cupboards were shop shelves full of cardboard and
   the "locker" was an arcade vending machine squeezed against a pew under a window -> wooden storage trunks
   (kind "crate", collider fitted to the trunk) by the vestry walls. Contents are untouched.

Nodes are matched by location type + local position + model (not generated names alone). Cars are never touched.
"""
import math
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from tscn_text import Scene, parse_vec3, xform_text, yaw_rows, fmt  # noqa: E402
import map_edit as ME  # noqa: E402  (fit_xform, model_node, BOUNDS; importing it does not run it)

DRY = '--dry-run' in sys.argv
ROOT = ME.ROOT
BAKED = ME.BAKED
K = ME.K
KD = ME.KD
GY = K + 'graveyard/'
F = 0.06

report = {}


def bump(key, n=1):
    report[key] = report.get(key, 0) + n


def near(a, b, tol):
    return all(abs(a[i] - b[i]) <= tol for i in range(len(b)))


def church_roots(sc):
    return [b for b in sc.children.get('.', []) if b.prop('metadata/location_type') == '"church"']


def instance_model(sc, b):
    return sc.ext_path(b.instance) if b.instance else None


def wrapper_model(sc, w):
    for c in sc.children.get(w.path, []):
        if c.instance:
            return sc.ext_path(c.instance)
    return None


def drop_unused_resources(sc):
    """Removes sub_resources / ext_resources nothing references any more (after node removals)."""
    live = '\n'.join(b.text for b in sc.blocks if not b.removed and b.kind in ('node', 'sub_resource'))
    n = 0
    for b in sc.blocks:
        if b.removed or b.kind != 'sub_resource':
            continue
        if 'SubResource("%s")' % b.attrs.get('id') not in live:
            b.removed = True
            n += 1
    live = '\n'.join(b.text for b in sc.blocks if not b.removed and b.kind in ('node', 'sub_resource'))
    for i, b in enumerate(sc.blocks):
        if b.removed or b.kind != 'ext_resource':
            continue
        if 'ExtResource("%s")' % b.attrs.get('id') not in live:
            # keep the blank line that separates the ext_resource section from what follows
            if b.text.endswith('\n'):
                prev = max(j for j in range(i) if not sc.blocks[j].removed)
                if not sc.blocks[prev].text.endswith('\n') and sc.blocks[prev].kind == 'ext_resource':
                    sc.blocks[prev].text += '\n'
            b.removed = True
            n += 1
    sc.reindex()
    return n


# ------------------------------------------------------------------ 1. pews face the altar

BENCH = GY + 'bench.glb'
PEW_SIZE = [0.6, 0.5, 2.8]
PEW_YAW = math.pi / 2   # model +Z (seat front) -> world +X (altar); backrest (-Z) -> entrance side


def pass_pews(sc, root):
    for w in sc.children.get(root.path, []):
        sz = w.prop('metadata/size')
        if not sz or not near(parse_vec3(sz), PEW_SIZE, 0.03):
            continue
        for c in sc.children.get(w.path, []):
            if instance_model(sc, c) != BENCH:
                continue
            xf = ME.fit_xform(BENCH, PEW_SIZE, PEW_YAW, 'stretch', 0.9)
            if c.prop('transform') != xf:
                c.set_prop('transform', xf)
                bump('church: pew turned to face the altar')
            else:
                bump('church: pew already faces the altar')


# ------------------------------------------------------------------ 2. nonsense decorations

# (model, local x, local z, why); headstones also lose their collider in the location Collision body
REMOVE = [
    (GY + 'pumpkin-carved.glb', -2.0, 10.0, 'carved pumpkin (Halloween decoration)'),
    (GY + 'pumpkin-tall-carved.glb', 6.0, 13.2, 'carved pumpkin (Halloween decoration)'),
    (GY + 'pumpkin.glb', 10.0, 16.8, 'pumpkin lying between the graves'),
    (GY + 'candle-multiple.glb', -0.9, 18.3, 'candles on the grass, pushed into the back fence'),
    (GY + 'candle.glb', 0.8, 18.2, 'candle on the grass, pushed into the back fence'),
    (GY + 'shovel-dirt.glb', -5.8, 17.2, 'shovel-in-dirt clipping into a headstone'),
    (GY + 'gravestone-bevel.glb', 0.38, 8.57, 'headstone blocking the graveyard gateway'),
    (GY + 'gravestone-bevel.glb', 0.1, 11.45, 'headstone blocking the gateway path'),
]


def static_body_twin(sc, root, w):
    """Generated authored models have a sibling StaticBody3D_N with the identical transform."""
    rows, o = w.xform()
    for b in sc.children.get(root.path, []):
        if b.attrs.get('type') == 'StaticBody3D' and b.name != 'Collision':
            r2, o2 = b.xform()
            if near(o2, o, 0.005) and near(sum(r2, []), sum(rows, []), 0.005):
                return b
    return None


def location_colliders(sc, root, center, tol=0.03):
    out = []
    for b in sc.children.get(root.path + '/Collision', []):
        if b.attrs.get('type') != 'CollisionShape3D':
            continue
        _, o = b.xform()
        if near(o, center, tol):
            out.append(b)
    return out


def pass_remove(sc, root):
    for model, x, z, why in REMOVE:
        for w in list(sc.children.get(root.path, [])):
            if not w.prop('metadata/size') or wrapper_model(sc, w) != model:
                continue
            _, o = w.xform()
            if not near([o[0], o[2]], [x, z], 0.06):
                continue
            twin = static_body_twin(sc, root, w)
            if twin is not None:
                sc.remove_subtree(twin.path)
                bump('church: removed collider body with the decoration')
            if model.endswith('gravestone-bevel.glb'):
                # CH_STONE headstones: collider (0.7 x 0.9 x 0.16) lives in the location Collision body
                for cs in location_colliders(sc, root, o):
                    cs.removed = True
                    bump('church: removed headstone collider (location Collision)')
            sc.remove_subtree(w.path)
            sc.reindex()
            bump('church: removed %s' % why)


# ------------------------------------------------------------------ 3. graveyard fence tiling

FENCE = GY + 'iron-fence.glb'


def pass_fence(sc, root):
    fid = sc.ext_ids().get(FENCE)
    for w in list(sc.children.get(root.path, [])):
        sz = w.prop('metadata/size')
        if not sz:
            continue
        kids = [c for c in sc.children.get(w.path, []) if c.instance == fid and fid]
        if len(kids) != 1:
            continue
        c = kids[0]
        rows, o = c.xform()
        sx = rows[0][0]
        if abs(sx) < 1.5:
            continue   # already tiled
        L = abs(sx) * ME.BOUNDS[FENCE]['size'][0]
        n = max(1, int(round(L / 1.0)))
        seg = L / n
        texts = []
        for i in range(n):
            nm = c.name if i == 0 else '%s_%d' % (c.name, i)
            xf = xform_text([[seg / ME.BOUNDS[FENCE]['size'][0], 0, 0], [0, rows[1][1], 0], [0, 0, rows[2][2]]],
                            [o[0] - L / 2 + (i + 0.5) * seg, o[1], o[2]])
            texts.append('[node name="%s" type="Node3D" parent="%s" unique_id=%d instance=ExtResource("%s")]\ntransform = %s\n' % (
                nm, w.path, sc.new_uid(w.path + '/' + nm), fid, xf))
        c.removed = True
        sc.reindex()
        sc.insert_after_subtree(w.path, texts)
        bump('church: stretched fence run re-tiled with 1 m segments')
        bump('church: fence segments placed', n)


# ------------------------------------------------------------------ 4. gate pillars onto the fence line

# (model, old local x/z, new local x/z, why)
MOVES = [
    (GY + 'stone-wall-column.glb', [-2.9, 7.6], [-2.9, 6.5], 'gate pillar moved onto the fence line'),
    (GY + 'stone-wall-column.glb', [2.9, 7.6], [2.9, 6.5], 'gate pillar moved onto the fence line'),
    (GY + 'pine-crooked.glb', [11.5, 20.4], [12.0, 16.0], 'pine squeezed through the back wall moved into the empty graveyard corner'),
]


def pass_moves(sc, root):
    for model, old, new, why in MOVES:
        for w in list(sc.children.get(root.path, [])):
            if wrapper_model(sc, w) != model:
                continue
            rows, o = w.xform()
            if not near([o[0], o[2]], old, 0.03):
                continue
            twin = static_body_twin(sc, root, w)
            o2 = [new[0], o[1], new[1]]
            w.set_prop('transform', xform_text(rows, o2))
            if twin is not None:
                twin.set_prop('transform', xform_text(rows, o2))
            bump('church: %s' % why)


def pass_buildings():
    sc = Scene(os.path.join(BAKED, 'buildings.tscn'))
    for root in church_roots(sc):
        pass_pews(sc, root)
        pass_remove(sc, root)
        pass_fence(sc, root)
        pass_moves(sc, root)
    n = drop_unused_resources(sc)
    if n:
        bump('buildings: unused sub/ext resources dropped', n)
    return sc


# ------------------------------------------------------------------ 5. church loot containers (markers.tscn)

def church_origin():
    sc = Scene(os.path.join(BAKED, 'buildings.tscn'))
    r = church_roots(sc)[0]
    return r.xform()[1]


# kind -> (new kind, model, local pos [x|None, y, z] or None to keep, yaw or None to keep, fitted size, why).
# The new kinds keep the loot (contents are baked); only the label/visual/collider follow the believable object.
TRUNK = KD + 'trunk_large_A.gltf'
CONTAINERS = {
    # (was a KayKit domed, iron-banded treasure chest here; the tester read it as fantasy loot -> credence table)
    'altar_chest': ('altar_chest', GY + 'altar-wood.glb', [8.25, F + 0.15, -2.75], math.pi / 2, [1.2, 0.9, 0.6],
                    'altar chest: second altar stone in front of the altar -> wooden side cabinet (credence table) beside it'),
    'cupboard': ('crate', TRUNK, [None, F, -3.9], 0.0, [0.9, 0.6, 0.78],
                 'cupboard: shop shelf of cardboard boxes -> wooden storage trunk by the vestry wall'),
    'locker': ('crate', TRUNK, [4.1, F, 3.9], math.pi, [0.9, 0.6, 0.78],
               'locker: arcade vending machine against a pew under a window -> wooden storage trunk on the vestry wall'),
}


def body_fit(model, size):
    """Uniform instance transform for a model inside a container's Body (base on y=0, centred, front +Z)."""
    b = ME.BOUNDS[model]
    P, B = b['pos'], b['size']
    k = min(size[0] / B[0], size[1] / B[1])
    o = [-(P[0] + B[0] / 2) * k, -P[1] * k, -(P[2] + B[2] / 2) * k]
    return xform_text([[k, 0, 0], [0, k, 0], [0, 0, k]], o), [B[0] * k, B[1] * k, B[2] * k]


def pass_markers():
    sc = Scene(os.path.join(BAKED, 'markers.tscn'))
    org = church_origin()
    for c in list(sc.children.get('LootContainers', [])):
        if c.prop('table') != '"church"':
            continue
        kind = (c.prop('kind') or '').strip('"')
        if kind not in CONTAINERS:
            continue
        new_kind, model, pos, yaw, size, why = CONTAINERS[kind]
        ixf, fsz = body_fit(model, size)
        # move
        rows, o = c.xform()
        if pos is not None:
            o2 = [o[0] if pos[0] is None else org[0] + pos[0], org[1] + pos[1], org[2] + pos[2]]
            rows2 = yaw_rows(yaw) if yaw is not None else rows
            xf = xform_text(rows2, o2)
            if c.prop('transform') != xf:
                c.set_prop('transform', xf)
                bump('markers: church container moved (%s)' % kind)
        if new_kind != kind:
            c.set_prop('kind', '"%s"' % new_kind)
            bump('markers: church container kind %s -> %s' % (kind, new_kind))
        # collider follows the visible object's footprint (own BoxShape, the old one may be shared)
        sid = 'BoxShape3D_church_%s' % c.name
        want = 'Vector3(%s, %s, %s)' % tuple(fmt(v) for v in fsz)
        for cs in sc.children.get(c.path, []):
            if cs.attrs.get('type') != 'CollisionShape3D':
                continue
            sub = sc.sub_by_id(sid)
            if cs.prop('shape') != 'SubResource("%s")' % sid or sub is None or sub.prop('size') != want:
                sc.add_sub('BoxShape3D', sid, [('size', want)])
                sc.sub_by_id(sid).set_prop('size', want)   # an older run may have fitted it to a different model
                cs.set_prop('shape', 'SubResource("%s")' % sid)
                cs.set_prop('transform', xform_text([[1, 0, 0], [0, 1, 0], [0, 0, 1]], [0, fsz[1] / 2, 0]))
                bump('markers: church container collider fitted to its model')
        # visual
        body = sc.by_path.get(c.path + '/Body')
        if body is None:
            continue
        mid = sc.ensure_ext(model)
        insts = [x for x in sc.children.get(body.path, []) if x.instance]
        if len(insts) == 1 and insts[0].instance == mid:
            bump('markers: church container visual already sensible')
            continue
        for x in sc.descendants(body.path):
            x.removed = True
        sc.reindex()
        body.set_prop('transform', xform_text([[1, 0, 0], [0, 1, 0], [0, 0, 1]], [0, 0, 0]))
        body.set_prop('metadata/size', 'Vector3(%s, %s, %s)' % tuple(fmt(v) for v in fsz))
        base = model.rsplit('/', 1)[-1].rsplit('.', 1)[0]
        sc.insert_after_subtree(body.path, ['[node name="%s" type="Node3D" parent="%s" unique_id=%d instance=ExtResource("%s")]\ntransform = %s\n' % (
            base, body.path, sc.new_uid(body.path + '/' + base), mid, ixf)])
        bump('markers: %s' % why)
    n = drop_unused_resources(sc)
    if n:
        bump('markers: unused sub/ext resources dropped', n)
    return sc


def main():
    scenes = [pass_buildings(), pass_markers()]
    for k in sorted(report):
        print('%5d  %s' % (report[k], k))
    if DRY:
        print('dry run: nothing written')
        return
    for sc in scenes:
        sc.save()
    print('written:', ', '.join(os.path.relpath(s.file, ROOT) for s in scenes))


if __name__ == '__main__':
    main()

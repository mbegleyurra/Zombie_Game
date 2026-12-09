#!/usr/bin/env python3
"""Map clean-up pass for the baked Dead Acres world (agent/map). Re-runnable and idempotent.

    python3 tools/edits/map_edit.py            # from the project root (or any cwd)
    python3 tools/edits/map_edit.py --dry-run  # report only
    # then sync the node counts verify_bake.gd compares against:
    godot --headless --path . --script res://tools/edits/refresh_manifest.gd
    # optional audit (vegetation/dressing on roads, inside buildings, floating, overlapping):
    godot --headless --path . --script res://tools/edits/audit_world.gd -- /tmp/audit.json

Minimal TEXT edits on scenes/world/baked/*.tscn (never a Godot re-save, so it re-applies cleanly after merges):

1. buildings.tscn: the location factory (tools/worldgen/building_factory.gd `_box`) used a stretched cardboard
   box (survival/box-large.glb) as the visual stand-in for EVERY primitive that was not a wall panel or floor:
   window sills, door lintels, fascias, signs, beds, counters, benches, church pews and steeple, hay bales,
   shipping containers, shelf planks, painted parking lines, and whole wrecked cars. Each such visual "unit"
   (a fit wrapper, or a tile group of boxes) is swapped for a fitting model, or deleted (with its collider when
   the object itself is removed). Cardboard boxes stay only where they make sense: goods on the warehouse
   racks and the stacked crates in the warehouse corner.
2. props.tscn: the cardboard box in each roadside camp becomes a wooden supply chest (collider kept).
3. Adds a few believable box clusters (police dumpster, hospital supply bay, warehouse dock) and tidies
   vegetation that grows through roads and buildings (see VEG section).

Node identification never relies on generated names alone: units are matched by location type + local centre +
size, so the script still finds them after other branches add or remove nodes. Cars/vehicles are never touched.
"""
import json
import math
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, '..', '..'))
sys.path.insert(0, HERE)
from tscn_text import Scene, Block, parse_xform, parse_vec3, xform_text, mat_mul, mat_vec, yaw_rows, fmt  # noqa: E402

DRY = '--dry-run' in sys.argv
BAKED = os.path.join(ROOT, 'scenes', 'world', 'baked')
BOUNDS = json.load(open(os.path.join(HERE, 'model_bounds.json')))

K = 'res://assets/kenney/'
KD = 'res://assets/kaykit/dungeon/KayKit_Dungeon_Pack_1.1_FREE/Assets/gltf/'
BOX_LARGE = K + 'survival/box-large.glb'
BOX = K + 'survival/box.glb'
FLOOR = K + 'survival/floor.glb'
PANEL = K + 'survival/metal-panel.glb'
F = 0.06

report = {}


def bump(key, n=1):
    report[key] = report.get(key, 0) + n


# ------------------------------------------------------------------ model fitting

def fit_xform(model, size, yaw=None, mode='stretch', h=None, bottom=None, pre=None):
    """Instance transform placing `model` inside a box of `size` centred on its parent's origin.
    yaw None = auto (align the model's long horizontal axis with the box's). mode 'uniform' keeps proportions
    (fits the footprint). h = target height. The model always stands on the box bottom (or y=`bottom`)."""
    b = BOUNDS[model]
    P, B = b['pos'], b['size']
    if yaw is None:
        m_long_x = B[0] >= B[2]
        t_long_x = size[0] >= size[2]
        yaw = 0.0 if (m_long_x == t_long_x or abs(size[0] - size[2]) < 0.05 or abs(B[0] - B[2]) < 0.02 * max(B)) else math.pi / 2
    R = yaw_rows(yaw)
    if pre is not None:
        R = mat_mul(R, pre)
    # target extent seen in the model's own frame (R is a signed permutation for the rotations used here)
    T = [abs(R[0][i]) * size[0] + abs(R[1][i]) * size[1] + abs(R[2][i]) * size[2] for i in range(3)]
    k = [T[i] / max(B[i], 1e-4) for i in range(3)]
    if mode == 'uniform':
        u = min(k[0], k[2])
        k = [u, u, u]
    if h is not None:
        k[1] = h / max(B[1], 1e-4)
    M = mat_mul(R, [[k[0], 0, 0], [0, k[1], 0], [0, 0, k[2]]])
    c = [P[i] + B[i] * 0.5 for i in range(3)]
    mc = mat_vec(M, c)
    H = sum(abs(M[1][i]) * B[i] for i in range(3))
    base = -size[1] * 0.5 if bottom is None else bottom
    o = [-mc[0], -mc[1] + base + H * 0.5, -mc[2]]
    return xform_text(M, o)


def model_node(sc, parent, model, xf, name='Model'):
    rid = sc.ensure_ext(model)
    uid = sc.new_uid(parent + '/' + name + model)
    return '[node name="%s" type="Node3D" parent="%s" unique_id=%d instance=ExtResource("%s")]\ntransform = %s\n' % (
        name, parent, uid, rid, xf)


# ------------------------------------------------------------------ buildings: unit discovery

def compose(sc, root_path, path):
    """Transform of `path` in the frame of `root_path` (rows, origin)."""
    segs = path[len(root_path) + 1:].split('/')
    rows, o = [[1, 0, 0], [0, 1, 0], [0, 0, 1]], [0.0, 0.0, 0.0]
    cur = root_path
    for s in segs:
        cur = cur + '/' + s
        r2, o2 = sc.by_path[cur].xform()
        o = [o[i] + mat_vec(rows, o2)[i] for i in range(3)]
        rows = mat_mul(rows, r2)
    return rows, o


def find_units(sc, model_paths):
    ids = sc.ext_ids()
    want = {ids[p]: p for p in model_paths if p in ids}
    units = {}
    for b in list(sc.blocks):
        if b.removed or b.kind != 'node' or b.instance not in want:
            continue
        w = sc.by_path.get(b.parent)
        if w is None or w.parent in (None, '.'):
            continue
        g = sc.by_path.get(w.parent)
        unit = w
        if g is not None and g.parent not in (None, '.') and g.name.startswith('Node3D') and g.prop('metadata/size'):
            unit = g
        root = unit.path.split('/')[0]
        if root == 'HandWorld' or '/MapDressing' in unit.path or not unit.prop('metadata/size'):
            continue
        if unit.path in units:
            continue
        rows, o = compose(sc, root, unit.path)
        units[unit.path] = {'path': unit.path, 'root': root, 'type': root.rsplit('_', 1)[0], 'center': o,
                            'size': parse_vec3(unit.prop('metadata/size')), 'model': want[b.instance]}
    return list(units.values())


def near(a, b, tol):
    return all(abs(a[i] - b[i]) <= tol for i in range(len(b)))


def match(u, rule):
    if rule['type'] not in ('*', u['type']):
        return False
    if rule.get('model', BOX_LARGE) != u['model']:
        return False
    if 'size' in rule and not near(u['size'], rule['size'], 0.03):
        return False
    if 'at' in rule and not any(near([u['center'][0], u['center'][2]], c, 0.2) for c in rule['at']):
        return False
    if 'y' in rule and abs(u['center'][1] - rule['y']) > 0.1:
        return False
    if 'thin' in rule:
        s = u['size']
        if not (min(s[0], s[2]) <= rule['thin'] and max(s[0], s[2]) >= 0.12):
            return False
    return True


# Building rules, first match wins. Coordinates are location-local (building_factory.gd), y = unit centre.
WRECK = 'wreck'   # delete visual + collider
R = [
    # ---- wrecked cars built out of boxes (a real Kenney car already stands nearby): remove entirely
    {'type': 'hospital', 'size': [5.0, 1.5, 2.2], 'at': [[-8, 14]], 'do': WRECK, 'why': 'box-built ambulance wreck'},
    {'type': 'hospital', 'size': [1.6, 1.2, 2.0], 'at': [[-5, 14]], 'do': WRECK, 'why': 'box-built ambulance wreck'},
    {'type': 'hospital', 'model': FLOOR, 'size': [5.02, 0.35, 2.22], 'at': [[-8, 14]], 'do': WRECK, 'why': 'floating stripe of the ambulance wreck'},
    {'type': 'hospital', 'size': [0.8, 0.7, 0.3], 'at': [[-9.5, 13], [-9.5, 15], [-6, 13], [-6, 15]], 'do': WRECK, 'why': 'box-built wreck wheels'},
    {'type': 'gas_station', 'size': [4.2, 0.8, 1.8], 'at': [[-10, 9]], 'do': WRECK, 'why': 'box-built car wreck'},
    {'type': 'gas_station', 'size': [2.2, 0.7, 1.6], 'at': [[-10.4, 9]], 'do': WRECK, 'why': 'box-built car wreck'},
    {'type': 'gas_station', 'size': [0.8, 0.7, 0.3], 'at': [[-11.5, 8], [-11.5, 10], [-8.5, 8], [-8.5, 10]], 'do': WRECK, 'why': 'box-built wreck wheels'},
    # ---- painted parking lines / pew backs: drop the box visual (no collider of their own)
    {'type': 'police_station', 'size': [0.12, 0.02, 4.0], 'do': 'delete', 'why': 'parking line drawn as boxes'},
    {'type': 'church', 'size': [0.1, 0.9, 2.8], 'do': 'delete', 'why': 'pew back (bench model has one)'},
    # ---- furniture
    {'type': 'hospital', 'size': [1.0, 0.6, 2.0], 'do': KD + 'bed_frame.gltf', 'mode': 'uniform', 'why': 'patient bed'},
    {'type': 'police_station', 'size': [1.8, 0.5, 0.8], 'do': KD + 'bed_frame.gltf', 'mode': 'uniform', 'why': 'cell bunk'},
    {'type': 'farm', 'size': [2.0, 0.5, 1.0], 'do': KD + 'bed_frame.gltf', 'mode': 'uniform', 'why': 'farmhouse bed'},
    {'type': 'hospital', 'size': [4.0, 1.1, 0.9], 'do': KD + 'table_long.gltf', 'why': 'reception desk'},
    {'type': 'police_station', 'size': [5.0, 1.1, 0.9], 'do': KD + 'table_long.gltf', 'why': 'lobby counter'},
    {'type': 'gas_station', 'size': [3.6, 1.1, 0.8], 'do': KD + 'table_long.gltf', 'why': 'shop counter'},
    {'type': 'farm', 'size': [2.4, 0.9, 0.7], 'do': KD + 'table_long.gltf', 'why': 'kitchen counter'},
    {'type': 'farm', 'size': [1.4, 0.8, 1.2], 'do': KD + 'table_medium.gltf', 'why': 'dinner table'},
    {'type': 'hospital', 'size': [2.2, 0.5, 0.6], 'do': K + 'graveyard/bench.glb', 'h': 0.8, 'why': 'waiting bench'},
    {'type': 'police_station', 'size': [2.4, 0.5, 0.6], 'do': K + 'graveyard/bench.glb', 'h': 0.8, 'why': 'lobby bench'},
    {'type': 'church', 'size': [0.6, 0.5, 2.8], 'do': K + 'graveyard/bench.glb', 'h': 0.9, 'yaw': math.pi / 2, 'why': 'pew (faces the altar)'},   # bench backrest is on model -Z: +90 deg puts it toward the entrance
    {'type': 'church', 'size': [0.9, 1.1, 2.4], 'do': K + 'graveyard/altar-stone.glb', 'why': 'altar'},
    {'type': 'church', 'size': [2.4, 5.6, 2.4], 'do': KD + 'pillar.gltf', 'why': 'bell tower shaft'},
    {'type': 'farm', 'size': [1.4, 0.9, 1.0], 'do': K + 'graveyard/hay-bale.glb', 'why': 'hay bale'},
    {'type': 'farm', 'size': [1.2, 0.9, 0.9], 'do': K + 'graveyard/hay-bale.glb', 'why': 'hay bale'},
    {'type': 'farm', 'size': [3.0, 1.0, 1.2], 'do': K + 'graveyard/hay-bale-bundled.glb', 'why': 'hay stack (was wagon bed)'},
    {'type': 'warehouse', 'size': [2.4, 2.6, 6.0], 'at': [[-16.5, -4]], 'y': F + 1.3, 'do': K + 'city-kit-industrial/shipping-container-a.glb', 'why': 'shipping container'},
    {'type': 'warehouse', 'size': [2.4, 2.6, 6.0], 'at': [[-16.5, -4]], 'do': K + 'city-kit-industrial/shipping-container-b.glb', 'why': 'shipping container'},
    {'type': 'warehouse', 'size': [2.4, 2.6, 6.0], 'do': K + 'city-kit-industrial/shipping-container-c.glb', 'why': 'shipping container'},
    {'type': 'warehouse', 'size': [14.0, 0.08, 0.9], 'do': FLOOR, 'why': 'rack shelf plank'},
    {'type': 'police_station', 'size': [2.2, 1.2, 1.2], 'do': K + 'city-kit-roads/dumpster.glb', 'why': 'dumpster'},
    # ---- outdoor concrete slabs were tiled with wooden deck planks: parking lot / forecourt / loading yard -> asphalt
    {'type': 'police_station', 'model': FLOOR, 'size': [22.0, 0.5, 11.0], 'do': 'retile', 'tile': K + 'city-kit-roads/road-square.glb', 'why': 'parking lot'},
    {'type': 'gas_station', 'model': FLOOR, 'size': [16.0, 0.5, 10.0], 'do': 'retile', 'tile': K + 'city-kit-roads/road-square.glb', 'why': 'forecourt'},
    {'type': 'warehouse', 'model': FLOOR, 'size': [30.0, 0.5, 10.0], 'do': 'retile', 'tile': K + 'city-kit-roads/road-square.glb', 'why': 'loading yard'},
    {'type': 'gas_station', 'size': [1.2, 0.2, 4.5], 'do': FLOOR, 'why': 'pump island kerb'},
    # ---- cardboard that makes sense: warehouse rack goods and the corner crate stack
    {'type': 'warehouse', 'keep': True, 'why': 'warehouse goods (sensible cardboard)'},
    # ---- everything thin is part of a wall/sign: window sills, lintels, fascias, sign boards, flags, crosses
    {'type': '*', 'thin': 0.35, 'do': PANEL, 'why': 'wall/sign piece (sill, lintel, fascia, sign)'},
]


def collider_for(sc, root, center, size):
    out = []
    for b in sc.children.get(root + '/Collision', []):
        if b.attrs.get('type') != 'CollisionShape3D':
            continue
        rows, o = b.xform()
        if not near(o, center, 0.03):
            continue
        sh = b.prop('shape') or ''
        sid = sh[len('SubResource("'):-2] if sh.startswith('SubResource(') else None
        sub = sc.sub_by_id(sid) if sid else None
        if sub is None or sub.attrs.get('type') != 'BoxShape3D':
            continue
        if near(parse_vec3(sub.prop('size')), size, 0.02):
            out.append((b, sub))
    return out


def replace_unit(sc, u, model, rule):
    path = u['path']
    for d in sc.descendants(path):
        d.removed = True
    sc.reindex()
    base = model.rsplit('/', 1)[-1].rsplit('.', 1)[0]
    xf = fit_xform(model, u['size'], rule.get('yaw'), rule.get('mode', 'stretch'), rule.get('h'))
    # rename the unit after its new model so the editor tree reads sensibly
    unit = sc.by_path[path]
    new_name = sc.unique_child_name(unit.parent, base.replace('.', '_'))
    path = sc.rename(path, new_name)
    sc.insert_after_subtree(path, [model_node(sc, path, model, xf)])


def retile_unit(sc, u, model):
    """Swaps the model of every tile wrapper inside a tile group (keeps the wrappers and their layout)."""
    n = 0
    rid_old = {sc.ext_ids()[p] for p in (FLOOR,) if p in sc.ext_ids()}
    for w in list(sc.children.get(u['path'], [])):
        size = w.prop('metadata/size')
        insts = [c for c in sc.children.get(w.path, []) if c.instance in rid_old]
        if not size or not insts:
            continue
        for c in insts:
            c.removed = True
        sc.reindex()
        xf = fit_xform(model, parse_vec3(size), 0.0, 'stretch')
        sc.insert_after_subtree(w.path, [model_node(sc, w.path, model, xf)])
        n += 1
    return n


# Nodes that float: the steeple cross was authored 11 m above the vestibule roof but the spire under it was never
# built, so it hangs ~5 m above the bell tower. Lower it onto the tower top. (type, local centre, size, dy)
MOVES = [
    ('church', [-10.5, F + 5.0 + 11.1, 0.0], [0.14, 1.2, 0.14], -4.5, 'steeple cross (floating)'),
    ('church', [-10.5, F + 5.0 + 11.3, 0.0], [0.14, 0.14, 0.7], -4.5, 'steeple cross arm (floating)'),
]


def pass_moves(sc):
    roots = [b for b in sc.children.get('.', [])]
    for typ, c, size, dy, why in MOVES:
        for r in roots:
            if r.name.rsplit('_', 1)[0] != typ:
                continue
            for b in sc.children.get(r.path, []):
                sz = b.prop('metadata/size')
                if not sz or not near(parse_vec3(sz), size, 0.02):
                    continue
                rows, o = b.xform()
                if near(o, c, 0.05):
                    o[1] += dy
                    b.set_prop('transform', xform_text(rows, o))
                    bump('buildings: moved %s' % why)


# Wall finishes: every location used the same corrugated metal panel. Give the church stone walls and the farms
# (farmhouse + barn) timber plank walls. Glass panes, louvres and crosses (thinner than 0.25 m) keep their look.
TILT_X = [[1, 0, 0], [0, 0, -1], [0, 1, 0]]   # lays a flat (floor) model up on its edge: model y -> z
WALLS = {
    'church': (KD + 'wall.gltf', None, 'stone'),
    'farm': (FLOOR, TILT_X, 'timber plank'),
}


def pass_walls(sc):
    pid = sc.ext_ids().get(PANEL)
    if pid is None:
        return
    for b in list(sc.blocks):
        if b.removed or b.kind != 'node' or b.instance != pid:
            continue
        root = b.path.split('/')[0]
        typ = root.rsplit('_', 1)[0]
        if typ not in WALLS:
            continue
        w = sc.by_path.get(b.parent)
        sz = w.prop('metadata/size') if w else None
        if not sz:
            continue
        size = parse_vec3(sz)
        if min(size[0], size[2]) < 0.25:
            continue
        model, pre, label = WALLS[typ]
        b.removed = True
        sc.reindex()
        yaw = math.pi / 2 if size[2] > size[0] else 0.0
        xf = fit_xform(model, size, yaw, 'stretch', pre=pre)
        sc.insert_after_subtree(w.path, [model_node(sc, w.path, model, xf, 'Wall')])
        bump('buildings: metal wall panel -> %s wall (%s)' % (label, typ))


def pass_buildings():
    sc = Scene(os.path.join(BAKED, 'buildings.tscn'))
    units = find_units(sc, [BOX_LARGE, FLOOR])
    unmatched = []
    for u in sorted(units, key=lambda x: x['path']):
        rule = next((r for r in R if match(u, r)), None)
        if rule is None:
            if u['model'] == BOX_LARGE:
                unmatched.append(u)
            continue
        if rule.get('keep'):
            bump('buildings: kept cardboard (%s)' % rule['why'])
            continue
        act = rule['do']
        if act == 'retile':
            n = retile_unit(sc, u, rule['tile'])
            bump('buildings: deck planks -> asphalt tiles (%s)' % rule['why'], n)
            continue
        if act in (WRECK, 'delete'):
            if act == WRECK:
                for cs, sub in collider_for(sc, u['root'], u['center'], u['size']):
                    cs.removed = True
                    sub.removed = True
                    bump('buildings: colliders removed with wrecks')
            sc.remove_subtree(u['path'])
            sc.reindex()
            bump('buildings: removed (%s)' % rule['why'])
        else:
            replace_unit(sc, u, act, rule)
            bump('buildings: box -> %s (%s)' % (act.rsplit('/', 1)[-1], rule['why']))
    pass_moves(sc)
    pass_walls(sc)
    pass_additions(sc)
    for u in unmatched:
        print('  unmatched box unit', u['path'], [round(v, 2) for v in u['center']], u['size'])
    bump('buildings: unmatched box units left as-is', len(unmatched))
    return sc


# ------------------------------------------------------------------ props: camp boxes -> supply chests

def pass_props():
    sc = Scene(os.path.join(BAKED, 'props.tscn'))
    ids = sc.ext_ids()
    bid = ids.get(BOX_LARGE)
    for w in list(sc.children.get('KenneyDressing', [])):
        if not w.name.startswith('box-large2_'):
            continue
        inst = [c for c in sc.children.get(w.path, []) if c.instance == bid]
        if not inst:
            continue
        # is it part of a camp? (a tent within 6 m)
        _, o = w.xform()
        camp = False
        for t in sc.children.get('KenneyDressing', []):
            if t.name.startswith('tent2_'):
                _, to = t.xform()
                if math.hypot(to[0] - o[0], to[2] - o[2]) < 6.0:
                    camp = True
        if not camp:
            continue
        size = parse_vec3(w.prop('metadata/size'))
        # chest sits on the ground (the wrapper origin is at ground level, like load_fit)
        chest = K + 'survival/chest.glb'
        xf = fit_xform(chest, [size[0] * 1.1, size[1], size[0] * 1.1], 0.0, 'uniform', bottom=0.0)
        for c in inst:
            c.removed = True
        sc.reindex()
        new_path = sc.rename(w.path, sc.unique_child_name('KenneyDressing', 'chest2_%s' % w.name.rsplit('_', 1)[1]))
        sc.insert_after_subtree(new_path, [model_node(sc, new_path, chest, xf, 'chest2')])
        bump('props: camp cardboard box -> supply chest')
    return sc


# ------------------------------------------------------------------ believable clusters (location-local, y = 0 ground)

SURV = K + 'survival/'
DUMPSTER = K + 'city-kit-roads/dumpster.glb'
# (location type, model, height, x, z, yaw)
ADD = [
    # police: bags of rubbish / flattened boxes next to the (now real) dumpster at (12, -8)
    ('police_station', SURV + 'box-large.glb', 0.7, 10.25, -8.3, 0.4),
    ('police_station', SURV + 'box.glb', 0.5, 10.3, -7.3, -0.2),
    ('police_station', SURV + 'box-open.glb', 0.5, 13.75, -8.55, 0.9),
    # warehouse: goods waiting at the loading-dock door (door centre x=4, wall z=8; the box truck stands at x=4)
    ('warehouse', SURV + 'box-large.glb', 0.8, 7.4, 9.1, 0.1),
    ('warehouse', SURV + 'box-large.glb', 0.8, 8.35, 9.15, -0.15),
    ('warehouse', SURV + 'box.glb', 0.55, 7.45, 10.3, 0.5),
    ('warehouse', SURV + 'box-open.glb', 0.55, 9.1, 9.9, 1.1),
    # hospital: a dumpster and supply boxes along the blank west wall (x=-12)
    ('hospital', DUMPSTER, 1.2, -13.6, -4.5, math.pi / 2),
    ('hospital', SURV + 'box-large.glb', 0.7, -13.5, -2.4, 0.2),
    ('hospital', SURV + 'box.glb', 0.5, -14.25, -2.0, -0.4),
    # gas stations: a dumpster beside the existing box/barrel pile behind the shop (clear of the back door at x=4.2)
    ('gas_station', DUMPSTER, 1.2, 2.0, -5.5, 0.0),
]


def pass_additions(sc):
    roots = [b for b in sc.children.get('.', [])]
    k = 0
    for r in roots:
        typ = r.name.rsplit('_', 1)[0]
        items = [a for a in ADD if a[0] == typ]
        if not items:
            continue
        grp = r.path + '/MapDressing'
        if grp in sc.by_path:
            continue   # already added
        sc.insert_after_subtree(r.path, ['[node name="MapDressing" type="Node3D" parent="%s" unique_id=%d]\n' % (r.path, sc.new_uid(grp))])
        texts = []
        for i, (_, model, h, x, z, yaw) in enumerate(items):
            b = BOUNDS[model]
            P, B = b['pos'], b['size']
            sc_ = h / B[1]
            size = [B[0] * sc_, h, B[2] * sc_]
            base = model.rsplit('/', 1)[-1].rsplit('.', 1)[0]
            wp = '%s/%s_%d' % (grp, base, i)
            wrap_xf = xform_text(yaw_rows(yaw), [x, 0.0, z])
            texts.append('[node name="%s_%d" type="Node3D" parent="%s" unique_id=%d]\ntransform = %s\nmetadata/size = Vector3(%s, %s, %s)\nmetadata/_edit_group_ = true\n' % (
                base, i, grp, sc.new_uid(wp), wrap_xf, fmt(size[0]), fmt(size[1]), fmt(size[2])))
            inst_xf = xform_text([[sc_, 0, 0], [0, sc_, 0], [0, 0, sc_]], [-(P[0] + B[0] / 2) * sc_, -P[1] * sc_, -(P[2] + B[2] / 2) * sc_])
            texts.append(model_node(sc, wp, model, inst_xf, base))
            sid = sc.add_sub('BoxShape3D', 'BoxShape3D_map_%s_%d' % (typ, i), [('size', 'Vector3(%s, %s, %s)' % tuple(fmt(v * 0.9) for v in size))])
            texts.append('[node name="Body" type="StaticBody3D" parent="%s" unique_id=%d]\n' % (wp, sc.new_uid(wp + '/Body')))
            texts.append('[node name="Shape" type="CollisionShape3D" parent="%s/Body" unique_id=%d]\ntransform = Transform3D(1, 0, 0, 0, 1, 0, 0, 0, 1, 0, %s, 0)\nshape = SubResource("%s")\n' % (
                wp, sc.new_uid(wp + '/Body/Shape'), fmt(h * 0.5), sid))
            k += 1
        sc.insert_after_subtree(grp, texts)
    bump('buildings: added props in believable clusters (dumpsters, dock goods)', k)


# ------------------------------------------------------------------ vegetation growing on the road surface: nudge off
# (name, old x/z, new x/y/z) from tools/edits/audit_world.gd (road raster of the real road meshes)
VEG_MOVES = [
    ('KayKitForest/Bushes/Bush_3_B_0007', [73.05, 83.71], [75.05, 3.039, 83.71]),
    ('KayKitForest/Rocks/Rock_3_E_0007', [27.47, 97.49], [29.47, 0.7, 97.49]),
    ('KayKitForest/Grass/Grass_1_A_0093', [157.08, 71.44], [155.23, -1.162, 72.21]),
    ('KayKitForest/Grass/Grass_2_B_0185', [21.2, 173.16], [19.35, -1.063, 173.93]),
]


def pass_vegetation():
    sc = Scene(os.path.join(BAKED, 'vegetation.tscn'))
    for path, old, new in VEG_MOVES:
        b = sc.by_path.get(path)
        if b is None:
            continue
        rows, o = b.xform()
        if abs(o[0] - old[0]) < 0.05 and abs(o[2] - old[1]) < 0.05:
            b.set_prop('transform', xform_text(rows, new))
            bump('vegetation: moved off the road')
    return sc


# ------------------------------------------------------------------ main

def main():
    scenes = [pass_buildings(), pass_props(), pass_vegetation()]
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

#!/usr/bin/env python3
"""Named locations read as real buildings (agent/mapfix). Re-runnable, idempotent; run AFTER map_edit.py and
church_edit.py (vehicles_edit.py is independent of it):

    python3 tools/edits/map_edit.py && python3 tools/edits/church_edit.py && python3 tools/edits/locations_edit.py
    python3 tools/edits/locations_edit.py --dry-run     # report only
    godot --headless --path . --script res://tools/edits/refresh_manifest.gd

Minimal TEXT edits (never a Godot re-save) on scenes/world/baked/buildings.tscn and markers.tscn. Nodes are
matched by location type + local centre + size + current model, so a second run finds nothing left to change.

buildings.tscn
1. Church gate: the two tall gate pillars stood ON the iron fence line at the inner gate and their colliders cut
   into the fence colliders (t_kenney overlap check). They now flank a new opening in the churchyard's stone
   boundary wall facing the street: the wall pieces in front of the back gate (and their colliders) are removed,
   so the gate in the iron fence (urns either side) is reachable from the road. The memorial cross that stood in
   the middle of that gateway moves beside it.
2. Floors: the factory floors were deck planks with gaps (survival/floor.glb stretched 0.5 m tall), so the green
   terrain showed between the planks. Every floor tile becomes a solid model: stone flags (church), solid wooden
   boards (farmhouse, barn, church altar dais), smooth concrete (hospital, police, gas station, warehouse).
3. Flat roofs (hospital, police, gas-station shop + canopy, church vestibule) were the same gappy planks (sky
   showed through): solid ceiling tiles (dark tar-paper top, ceiling underside).
4. Gable roofs (church, warehouse, farmhouse, barn) were ONE open rafter frame (survival/structure-roof.glb)
   stretched over the building. Each becomes two closed roof slopes (slate-dark tiles on the church and
   farmhouse, corrugated metal on the barn and warehouse) plus two closed gable triangles. The roof's existing
   convex collider is unchanged; roofs sit above every door.
5. Walls: hospital, police station and gas station used the corrugated metal shed panel (it also shimmered: its
   fine corrugation aliases at range). Hospital and gas station: smooth rendered (plaster) walls; police: brick.
   Farm walls were planks with gaps (light / grass through the wall): solid wooden boards.
6. Lots: police parking lot, gas-station forecourts and the warehouse yard were tiled with road-square pieces, so
   each 2 m tile drew a white kerb square and the sunken asphalt centre disappeared under the grass ("white grid
   on grass"). Police lot and forecourts are ONE asphalt surface with a kerb edge, raised above the terrain (the
   police lot gets painted bay lines); the warehouse yard, whose outer half lies under a road bed, gets a plain
   concrete apron along the building.
7. Police station: the wooden farm rail fence around it becomes a low brick wall (same gaps); its colliders are
   lowered to the wall height.

markers.tscn
8. The three church medkits lay in the middle of the aisle; they move to the floor by the walls (near the door and
   the vestry). (Their look - formerly an open cardboard box for every medkit - is fixed in pickup_visuals.gd.)
(The church altar container - a KayKit domed treasure chest - is now a wooden side cabinet: see church_edit.py.)
"""
import math
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from tscn_text import Scene, parse_vec3, xform_text, yaw_rows, mat_mul, mat_vec, fmt  # noqa: E402
import map_edit as ME  # noqa: E402
import church_edit as CE  # noqa: E402

DRY = '--dry-run' in sys.argv
ROOT, BAKED, K, KD, BOUNDS = ME.ROOT, ME.BAKED, ME.K, ME.KD, ME.BOUNDS
F = 0.06
GY = K + 'graveyard/'
FLOOR = ME.FLOOR
PANEL = ME.PANEL
ROAD_SQUARE = K + 'city-kit-roads/road-square.glb'
TILE_LOW = K + 'city-kit-roads/tile-low.glb'          # plain light concrete / render
WEDGE = K + 'city-kit-roads/tile-slantHigh.glb'        # right-angled wedge, high end at model +X
CEIL = KD + 'ceiling_tile.gltf'                        # dark top, ceiling underside
STONE_FLAGS = KD + 'floor_tile_large.gltf'
BOARDS = KD + 'floor_wood_large.gltf'
BRICK = GY + 'brick-wall.glb'
FENCE_WOOD = K + 'survival/fence.glb'
STRUCT_ROOF = K + 'survival/structure-roof.glb'
TILT_X = ME.TILT_X

report = {}


def bump(key, n=1):
    report[key] = report.get(key, 0) + n


def near(a, b, tol):
    return all(abs(a[i] - b[i]) <= tol for i in range(len(b)))


def loc_roots(sc, typ=None):
    out = []
    for b in sc.children.get('.', []):
        t = (b.prop('metadata/location_type') or '').strip('"')
        if t and (typ is None or t == typ):
            out.append((t, b))
    return out


def inst_node(sc, parent, model, xf, name):
    rid = sc.ensure_ext(model)
    return '[node name="%s" type="Node3D" parent="%s" unique_id=%d instance=ExtResource("%s")]\ntransform = %s\n' % (
        name, parent, sc.new_uid(parent + '/' + name + model), rid, xf)


def bounds(model):
    b = BOUNDS[model]
    return b['pos'], b['size']


def basis_text(cols, o):
    """Transform3D text from basis COLUMNS (model x, y, z axes in the parent frame) and origin."""
    rows = [[cols[0][i], cols[1][i], cols[2][i]] for i in range(3)]
    return xform_text(rows, o)


def placed(model, cols_unit, ext, center):
    """Instance transform mapping the model's native AABB onto a box: model axis i -> unit vector cols_unit[i]
    with world extent ext[i]; the box centre lands on `center` (parent frame)."""
    P, B = bounds(model)
    cols = [[cols_unit[i][j] * ext[i] / max(B[i], 1e-5) for j in range(3)] for i in range(3)]
    c = [P[i] + B[i] / 2 for i in range(3)]
    mc = [sum(cols[i][j] * c[i] for i in range(3)) for j in range(3)]
    return basis_text(cols, [center[j] - mc[j] for j in range(3)])


# ================================================================== 1. church gate

GATE_PILLAR = GY + 'stone-wall-column.glb'
CROSS = GY + 'cross-column.glb'
WALL_Z = 21.6
OPEN_WALL = [(GY + 'stone-wall.glb', -1.06), (GY + 'stone-wall-column.glb', 0.48), (GY + 'stone-wall-damaged.glb', 2.01)]
PILLAR_MOVES = [([-2.9, 6.5], [-2.1, WALL_Z]), ([2.9, 6.5], [2.1, WALL_Z])]
CROSS_MOVE = ([0.0, 19.5], [-4.6, 20.1])


def pass_church_gate(sc):
    for _, root in loc_roots(sc, 'church'):
        kids = list(sc.children.get(root.path, []))
        # open the boundary wall in front of the back gate (wall piece + its StaticBody twin)
        for model, x in OPEN_WALL:
            for w in kids:
                if w.removed or CE.wrapper_model(sc, w) != model:
                    continue
                _, o = w.xform()
                if not near([o[0], o[2]], [x, WALL_Z], 0.05):
                    continue
                twin = CE.static_body_twin(sc, root, w)
                if twin is not None:
                    sc.remove_subtree(twin.path)
                sc.remove_subtree(w.path)
                sc.reindex()
                bump('church: boundary wall piece removed to open the street gate (%s)' % model.rsplit('/', 1)[-1])
        # tall gate pillars (only the two scaled 1.5 m ones) and the cross
        for old, new in PILLAR_MOVES + [CROSS_MOVE]:
            model = CROSS if old == CROSS_MOVE[0] else GATE_PILLAR
            for w in list(sc.children.get(root.path, [])):
                if CE.wrapper_model(sc, w) != model:
                    continue
                rows, o = w.xform()
                if not near([o[0], o[2]], old, 0.03):
                    continue
                if model == GATE_PILLAR and abs(parse_vec3(w.prop('metadata/size'))[1] - 1.5) > 0.05:
                    continue
                twin = CE.static_body_twin(sc, root, w)
                o2 = [new[0], o[1], new[1]]
                w.set_prop('transform', xform_text(rows, o2))
                if twin is not None:
                    twin.set_prop('transform', xform_text(rows, o2))
                bump('church: %s moved %s -> %s' % (model.rsplit('/', 1)[-1], old, new))


# ================================================================== 2/3. floors and flat roofs (retile in place)

# (location type, unit centre (x, y, z) or None = any, unit size, new model, label)
SLABS = [
    ('church', [0.0, -0.19, 0.0], [18.6, 0.5, 9.6], STONE_FLAGS, 'nave floor: stone flags'),
    ('church', [-10.5, -0.19, 0.0], [3.6, 0.5, 6.6], STONE_FLAGS, 'vestibule floor: stone flags'),
    ('church', [7.0, 0.14, 0.0], [4.0, 0.15, 7.0], BOARDS, 'altar dais: solid boards'),
    ('church', [-10.5, 5.26, 0.0], [3.6, 0.4, 6.6], CEIL, 'vestibule roof: solid'),
    ('farm', [0.0, -0.19, 0.0], [10.6, 0.5, 8.6], BOARDS, 'farmhouse floor: solid boards'),
    ('farm', [14.0, -0.19, -2.0], [8.6, 0.5, 6.6], BOARDS, 'barn floor: solid boards'),
    ('hospital', [0.0, -0.19, 0.0], [24.6, 0.5, 16.6], TILE_LOW, 'hospital floor: smooth'),
    ('hospital', [0.0, 3.86, 0.0], [25.2, 0.4, 17.2], CEIL, 'hospital roof: solid'),
    ('police_station', [0.0, -0.19, 0.0], [16.6, 0.5, 10.6], TILE_LOW, 'police floor: smooth'),
    ('police_station', [0.0, 3.66, 0.0], [16.8, 0.4, 10.8], CEIL, 'police roof: solid'),
    ('gas_station', [0.0, -0.19, 0.0], [12.6, 0.5, 8.6], TILE_LOW, 'gas-station shop floor: smooth'),
    ('gas_station', [0.0, 3.46, 0.0], [13.2, 0.4, 9.2], CEIL, 'gas-station shop roof: solid'),
    ('gas_station', [0.0, 4.56, 11.0], [14.0, 0.25, 9.0], CEIL, 'gas-station canopy: solid'),
    ('gas_station', [0.0, 4.81, 11.0], [14.3, 0.25, 9.3], CEIL, 'gas-station canopy top: solid'),
    ('gas_station', None, [1.2, 0.2, 4.5], TILE_LOW, 'pump island kerb: concrete'),
    ('warehouse', [0.0, -0.19, 0.0], [25.0, 0.5, 17.0], TILE_LOW, 'warehouse floor: concrete'),
]


def slab_fit(model, size):
    """Solid tile filling its whole box (top face up, stretched; the model's own bottom face closes the slab)."""
    return ME.fit_xform(model, size, 0.0, 'stretch')


def pass_slabs(sc):
    fid = sc.ext_ids().get(FLOOR)
    if fid is None:
        return
    for typ, root in loc_roots(sc):
        for w in list(sc.children.get(root.path, [])):
            sz = w.prop('metadata/size')
            if not sz:
                continue
            size = parse_vec3(sz)
            _, o = w.xform()
            rule = None
            for t, c, s, model, label in SLABS:
                if t == typ and near(size, s, 0.03) and (c is None or near(o, c, 0.05)):
                    rule = (model, label)
                    break
            if rule is None:
                continue
            model, label = rule
            # tiles: either direct instance children (single piece) or tile wrappers holding one instance each
            targets = []
            for c in sc.children.get(w.path, []):
                if c.instance == fid:
                    targets.append((w, c))
                for g in sc.children.get(c.path, []):
                    if g.instance == fid:
                        targets.append((c, g))
            for holder, inst in targets:
                hs = holder.prop('metadata/size')
                hsize = parse_vec3(hs) if hs else size
                inst.removed = True
                sc.reindex()
                sc.insert_after_subtree(holder.path, [inst_node(sc, holder.path, model, slab_fit(model, hsize), 'Slab')])
            if targets:
                bump('buildings: %s (%d tiles)' % (label, len(targets)))
                if model in (STONE_FLAGS, BOARDS):
                    # the KayKit tiles have open grout / board joints: a plain slab just under their top closes them
                    ux = ME.fit_xform(TILE_LOW, [size[0], size[1] - 0.03, size[2]], 0.0, 'stretch', bottom=-size[1] / 2)
                    sc.insert_after_subtree(w.path, [inst_node(sc, w.path, TILE_LOW, ux, 'Underlay')])


# ================================================================== 4. gable roofs

# location type -> (slope model, gable inset from the roof end). Barn = the farm roof whose centre x is 14.
ROOF_STYLE = {'church': (CEIL, 0.4), 'warehouse': (PANEL, 0.6), 'farm': (CEIL, 0.6), 'barn': (PANEL, 0.6)}
ROOF_T = 0.3      # slope thickness (covers the eave gap above the side walls)
ROOF_LIFT = 0.03  # roof top sits this far above the true plane so the gable tops stay hidden inside it
WALL_T = 0.3


def slope_tiles(model, cx, cz, hx, hz, ye, rise, side, prefix, parent, sc):
    """Tiles of one roof slope (side +1 = +z half). Returns node texts."""
    L = math.hypot(hz, rise)
    d = [0.0, -rise / L, side * hz / L]          # ridge -> eave, along the slope
    n = [0.0, hz / L, side * rise / L]            # outward normal
    ex = [1.0, 0.0, 0.0]
    cell = 4.0 if model == CEIL else 2.5
    nx = max(1, round(2 * hx / cell))
    nu = max(1, round(L / cell))
    sx, su = 2 * hx / nx, L / nu
    ridge = [cx, ye + rise, cz]
    xdir = ex if side > 0 else [-1.0, 0.0, 0.0]     # keeps every basis right-handed (no mirrored faces)
    texts = []
    for i in range(nx):
        for j in range(nu):
            u = (j + 0.5) * su
            off = ROOF_LIFT - ROOF_T / 2
            c = [ridge[k] + d[k] * u + n[k] * off for k in range(3)]
            c[0] = cx - hx + (i + 0.5) * sx
            if model == CEIL:      # model y = normal, model z = down the slope
                xf = placed(model, [xdir, n, d], [sx, ROOF_T, su], c)
            else:                  # metal panel: model y = up the slope (corrugation runs down the roof), z = normal
                xf = placed(model, [xdir, [-v for v in d], n], [sx, su, ROOF_T], c)
            texts.append(inst_node(sc, parent, model, xf, '%s_%d_%d' % (prefix, i, j)))
    return texts


def gable_wedges(gx, cz, hz, ye, rise, prefix, parent, sc):
    """Closed gable triangle at x = gx: two wedges (tile-slantHigh, high end at model +X)."""
    texts = []
    for k, s in enumerate((-1.0, 1.0)):
        # half on side s (z from cz to cz + s*hz): model +X points toward the ridge (-s along z)
        c0 = [0.0, 0.0, -s]
        c1 = [0.0, 1.0, 0.0]
        c2 = [c0[1] * c1[2] - c0[2] * c1[1], c0[2] * c1[0] - c0[0] * c1[2], c0[0] * c1[1] - c0[1] * c1[0]]
        xf = placed(WEDGE, [c0, c1, c2], [hz, rise, WALL_T], [gx, ye + rise / 2, cz + s * hz / 2])
        texts.append(inst_node(sc, parent, WEDGE, xf, '%s_%d' % (prefix, k)))
    return texts


def pass_gables(sc):
    sid = sc.ext_ids().get(STRUCT_ROOF)
    if sid is None:
        return
    for typ, root in loc_roots(sc):
        for w in list(sc.children.get(root.path, [])):
            if CE.wrapper_model(sc, w) != STRUCT_ROOF or not w.prop('metadata/size'):
                continue
            size = parse_vec3(w.prop('metadata/size'))
            _, o = w.xform()
            hx, rise, hz = size[0] / 2, size[1], size[2] / 2
            cx, cz, ye = o[0], o[2], o[1] - rise / 2
            style = 'barn' if typ == 'farm' and abs(cx - 14.0) < 0.1 else typ
            model, inset = ROOF_STYLE[style]
            for d_ in sc.descendants(w.path):
                d_.removed = True
            sc.reindex()
            # wrapper keeps its node (and editor group); children are expressed in the wrapper's frame
            wp = sc.rename(w.path, sc.unique_child_name(root.path, 'Roof'))
            texts = []
            for side in (1, -1):
                for t in slope_tiles(model, 0.0, 0.0, hx, hz, -rise / 2, rise, side, 'Slope%s' % ('S' if side > 0 else 'N'), wp, sc):
                    texts.append(t)
            for k, gx in enumerate((-(hx - inset), hx - inset)):
                texts += gable_wedges(gx, 0.0, hz, -rise / 2, rise, 'Gable%d' % k, wp, sc)
            tp = wp + '/Tiles'
            texts = [t.replace('parent="%s"' % wp, 'parent="%s"' % tp, 1) for t in texts]
            sc.insert_after_subtree(wp, ['[node name="Tiles" type="Node3D" parent="%s" unique_id=%d]\n' % (wp, sc.new_uid(tp))] + texts)
            bump('buildings: open rafter roof -> closed roof (%s, %d slope tiles + 4 gable wedges)' % (style, len(texts) - 4))


# ================================================================== 5. walls

# highest wall top per location type (F + wall height): signs / pillars / fascias above it keep their look
WALL_TOP = {'hospital': 3.67, 'gas_station': 3.27, 'police_station': 3.47, 'farm': 3.67}
WALLS = {
    'hospital': (TILE_LOW, 'rendered plaster'),
    'gas_station': (TILE_LOW, 'rendered plaster'),
    'police_station': (BRICK, 'brick'),
}


def wall_fit(model, size):
    yaw = math.pi / 2 if size[2] > size[0] else 0.0
    if model == TILE_LOW:
        return ME.fit_xform(model, size, yaw, 'stretch', pre=TILT_X)
    return ME.fit_xform(model, size, yaw, 'stretch')


def pass_walls(sc):
    pid = sc.ext_ids().get(PANEL)
    fid = sc.ext_ids().get(FLOOR)
    for b in list(sc.blocks):
        if b.removed or b.kind != 'node' or b.instance not in (pid, fid) or b.instance is None:
            continue
        root = sc.by_path.get(b.path.split('/')[0])
        typ = (root.prop('metadata/location_type') or '').strip('"') if root else ''
        w = sc.by_path.get(b.parent)
        sz = w.prop('metadata/size') if w else None
        if not sz:
            continue
        size = parse_vec3(sz)
        if size[1] < 0.3 or min(size[0], size[2]) < 0.15 or min(size[0], size[2]) > 0.45:
            continue   # not a wall piece (glass panes / louvres are thinner, slabs are flat)
        if typ not in WALL_TOP:
            continue
        _, wc = ME.compose(sc, root.path, w.path)
        if wc[1] + size[1] / 2 > WALL_TOP[typ] + 0.01:
            continue   # sign board / canopy pillar / fascia above the walls
        if b.instance == pid and typ in WALLS:
            model, label = WALLS[typ]
            if typ == 'police_station' and min(size[0], size[2]) < 0.25:
                model, label = TILE_LOW, 'rendered plaster (interior)'
        elif typ == 'farm':
            model, label = BOARDS, 'solid wooden boards'
            # timber walls were the deck-plank model on its edge: same orientation trick for the boards
            b.removed = True
            sc.reindex()
            yaw = math.pi / 2 if size[2] > size[0] else 0.0
            pre = mat_mul(TILT_X, yaw_rows(math.pi / 2))   # boards run vertically (board-and-batten barn siding)
            sc.insert_after_subtree(w.path, [inst_node(sc, w.path, model, ME.fit_xform(model, size, yaw, 'stretch', pre=pre), 'Wall')])
            bump('buildings: wall -> %s (%s)' % (label, typ))
            continue
        else:
            continue
        b.removed = True
        sc.reindex()
        sc.insert_after_subtree(w.path, [inst_node(sc, w.path, model, wall_fit(model, size), 'Wall')])
        bump('buildings: corrugated shed panel -> %s wall (%s)' % (label, typ))


# ================================================================== 6. lots

# (type, unit centre, unit size, painted bay lines [(x, z, len)], label). The road-square kerb edge is ~2.5 m wide on
# the long sides, so bay lines only go on the asphalt between x = -6 and 6 (cars stand at +-4.5 / +-7.5).
LOTS = [
    ('police_station', [0.0, -0.19, 10.5], [22.0, 0.5, 11.0], [(-6.0 + 3.0 * i, 11.0, 4.0) for i in range(5)], 'police parking lot'),
    ('gas_station', [0.0, -0.19, 11.0], [16.0, 0.5, 10.0], [], 'gas-station forecourt'),
    ('warehouse', [0.0, -0.19, 13.0], [30.0, 0.5, 10.0], [], 'warehouse loading yard'),
]
# Lots whose far part is under raised terrain (the warehouse yard: a road bed climbs 0.4 m across its outer half and
# a road crosses its edge) get plain concrete pieces only where the pad is flat: (x0, x1, z0, z1), location-local.
LOT_PIECES = {'warehouse': [(-15.0, 15.0, 8.0, 11.6)]}
LOT_RAISE = 0.06    # asphalt surface above the slab top (the pad terrain sits at the slab top)
LOT_H = 0.06        # model height (kerb edge 1/3 higher than the asphalt in road-square)


def pass_lots(sc):
    rid = sc.ext_ids().get(ROAD_SQUARE)
    if rid is None:
        return
    for typ, root in loc_roots(sc):
        for w in list(sc.children.get(root.path, [])):
            sz = w.prop('metadata/size')
            if not sz:
                continue
            size = parse_vec3(sz)
            _, o = w.xform()
            rule = next((r for r in LOTS if r[0] == typ and near(size, r[2], 0.03) and near(o, r[1], 0.05)), None)
            if rule is None:
                continue
            tiles = [c for c in sc.children.get(w.path, []) if any(g.instance == rid for g in sc.children.get(c.path, []))]
            if len(tiles) < 2:
                continue   # already one surface
            for t in tiles:
                sc.remove_subtree(t.path)
            sc.reindex()
            top = size[1] / 2      # slab top in the wrapper frame
            texts = []
            if typ in LOT_PIECES:
                for i, (x0, x1, z0, z1) in enumerate(LOT_PIECES[typ]):
                    c = [(x0 + x1) / 2 - o[0], top + LOT_RAISE / 2 + LOT_H / 2, (z0 + z1) / 2 - o[2]]
                    pxf = placed(TILE_LOW, [[1, 0, 0], [0, 1, 0], [0, 0, 1]], [x1 - x0, LOT_H, z1 - z0], c)
                    texts.append(inst_node(sc, w.path, TILE_LOW, pxf, 'Concrete_%d' % i))
            else:
                xf = ME.fit_xform(ROAD_SQUARE, [size[0], LOT_H, size[2]], 0.0, 'stretch', bottom=top + LOT_RAISE)
                texts.append(inst_node(sc, w.path, ROAD_SQUARE, xf, 'Asphalt'))
            for i, (lx, lz, ln) in enumerate(rule[3]):
                c = [lx - o[0], top + LOT_RAISE + LOT_H / 2 + 0.004, lz - o[2]]   # road-square asphalt = half its height
                lxf = placed(TILE_LOW, [[1, 0, 0], [0, 1, 0], [0, 0, 1]], [0.12, 0.006, ln], c)
                texts.append(inst_node(sc, w.path, TILE_LOW, lxf, 'BayLine_%d' % i))
            sc.insert_after_subtree(w.path, texts)
            bump('buildings: %s -> %s (%d grid tiles removed, %d bay lines)' % (rule[4], 'concrete apron' if typ in LOT_PIECES else 'one asphalt surface', len(tiles), len(rule[3])))


# ================================================================== 7. police fence -> low brick wall

BRICK_H = 1.0


def pass_police_fence(sc):
    fid = sc.ext_ids().get(FENCE_WOOD)
    if fid is None:
        return
    for typ, root in loc_roots(sc, 'police_station'):
        for w in list(sc.children.get(root.path, [])):
            insts = [c for c in sc.children.get(w.path, []) if c.instance == fid]
            sz = w.prop('metadata/size')
            if not insts or not sz:
                continue
            size = parse_vec3(sz)
            if abs(size[1] - 2.0) > 0.05:
                continue
            rows, o = w.xform()
            ln = size[0]
            # matching collider (same transform) in the location Collision body
            for cs in sc.children.get(root.path + '/Collision', []):
                if cs.attrs.get('type') != 'CollisionShape3D':
                    continue
                r2, o2 = cs.xform()
                if not (near(o2, o, 0.01) and near(sum(r2, []), sum(rows, []), 0.01)):
                    continue
                sid = 'BoxShape3D_policewall_%s' % fmt(ln).replace('.', '_')
                sc.add_sub('BoxShape3D', sid, [('size', 'Vector3(%s, %s, 0.3)' % (fmt(ln), fmt(BRICK_H)))])
                cs.set_prop('shape', 'SubResource("%s")' % sid)
                cs.set_prop('transform', xform_text(r2, [o2[0], F + BRICK_H / 2, o2[2]]))
                bump('buildings: police fence collider lowered to the brick wall')
            for c in insts:
                c.removed = True
            sc.reindex()
            w.set_prop('transform', xform_text(rows, [o[0], F + BRICK_H / 2, o[2]]))
            w.set_prop('metadata/size', 'Vector3(%s, %s, 0.3)' % (fmt(ln), fmt(BRICK_H)))
            P, B = bounds(BRICK)
            k = BRICK_H / B[1]
            n = max(1, round(ln / (B[0] * k)))
            seg = ln / n
            texts = []
            for i in range(n):
                cx = -ln / 2 + (i + 0.5) * seg
                xf = placed(BRICK, [[1, 0, 0], [0, 1, 0], [0, 0, 1]], [seg, BRICK_H, 0.3], [cx, 0.0, 0.0])
                texts.append(inst_node(sc, w.path, BRICK, xf, 'Brick_%d' % i))
            sc.insert_after_subtree(w.path, texts)
            bump('buildings: police farm rail fence run -> low brick wall (%d segments)' % n)


def pass_buildings():
    sc = Scene(os.path.join(BAKED, 'buildings.tscn'))
    pass_church_gate(sc)
    pass_slabs(sc)
    pass_gables(sc)
    pass_walls(sc)
    pass_lots(sc)
    pass_police_fence(sc)
    n = CE.drop_unused_resources(sc)
    if n:
        bump('buildings: unused sub/ext resources dropped', n)
    return sc


# ================================================================== 8. markers

# loot_id -> new church-local (x, z): medkits off the aisle, onto the floor by the walls
MEDKIT_MOVES = {38: (-8.3, -3.95), 39: (2.75, 3.95), 40: (-8.3, 3.95)}

def pass_markers():
    sc = Scene(os.path.join(BAKED, 'markers.tscn'))
    org = CE.church_origin()
    for b in list(sc.children.get('GroundLoot', [])):
        lid = b.prop('loot_id')
        if lid is None or int(lid) not in MEDKIT_MOVES or b.prop('item_id') != '"medkit"':
            continue
        rows, o = b.xform()
        x, z = MEDKIT_MOVES[int(lid)]
        if not (abs(o[0] - org[0]) < 12 and abs(o[2] - org[2]) < 6):
            continue   # not the church ones
        o2 = [org[0] + x, org[1] + F + 0.02, org[2] + z]
        if near(o, o2, 0.005):
            continue
        b.set_prop('transform', xform_text(rows, o2))
        bump('markers: church medkit moved off the aisle (loot %s)' % lid)
    n = CE.drop_unused_resources(sc)
    if n:
        bump('markers: unused sub/ext resources dropped', n)
    return sc


def main():
    scenes = [pass_buildings(), pass_markers()]
    for k in sorted(report):
        print('%5d  %s' % (report[k], k))
    if not report:
        print('nothing to change (already applied)')
    if DRY:
        print('dry run: nothing written')
        return
    for sc in scenes:
        sc.save()
    print('written:', ', '.join(os.path.relpath(s.file, ROOT) for s in scenes))


if __name__ == '__main__':
    main()

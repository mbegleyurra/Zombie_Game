extends RefCounted
## Generation context for Dead Acres 2 (bake-only). Holds the sub-scene roots and everything the builders share:
## mesh saving, collision bodies, model placement with footprint bookkeeping, loot / marker records, the terrain
## height function and the map tint image.

const Kit = preload("res://tools/worldgen2/w2_kit.gd")
const ModelUtil = preload("res://scripts/world/model_util.gd")
const Fallback = preload("res://tools/worldgen2/w2_furnish_fallback.gd")
const LootContainer = preload("res://scripts/world/loot_container.gd")
const LootItem = preload("res://scripts/world/loot_item.gd")
const ItemDB = preload("res://scripts/world/item_db.gd")
const INTERIORS_PATH := "res://tools/worldgen2/interiors.gd"
const RES := "res://scenes/world2/baked/res/"

var roots: Dictionary = {}       # name -> Node3D sub-scene root
var height_fn: Callable          # (x, z) -> float
var interiors: Script = null     # Interiors2 when the library exists
var mesh_count: int = 0
var shape_cache: Dictionary = {}
var occ: Array = []              # [{c: Vector2, half: Vector2, yaw: float, tag: String}]
var containers: Array = []       # {pos, yaw, kind, table, contents, loc}
var items: Array = []            # {pos, item, count}
var zombie_spawns: Array = []    # {pos, yaw}
var vehicles: Array = []         # {kind, pos, yaw}
var locations: Array = []        # {id, type, name, pos, rot, radius}
var footprints: Array = []       # [x, z, w, d, yaw, kind, height]
var player_spawns: Array = []    # Vector3
var stats: Dictionary = {}
var rng := RandomNumberGenerator.new()
var ground: Image                # map tint, 1 px per GROUND_CELL m
const GROUND_CELL := 2.0
const HALF := 320.0

## World2 loot tables (container contents are baked from these; `table` names the nearest classic table for re-rolls).
const TABLES := {
	"residential": [["food", 30, 1, 2], ["water", 26, 1, 2], ["medkit", 6, 1, 1], ["ammo_9mm", 6, 4, 10], ["scrap", 8, 1, 2],
		["backpack_small", 2, 1, 1], ["weapon_pistol", 1, 1, 1], ["ammo_12ga", 3, 2, 4]],
	"grocery": [["food", 50, 1, 3], ["water", 40, 1, 3], ["medkit", 3, 1, 1]],
	"diner": [["food", 50, 1, 3], ["water", 30, 1, 2]],
	"pharmacy": [["medkit", 60, 1, 2], ["water", 15, 1, 1], ["food", 6, 1, 1]],
	"hardware": [["planks", 30, 2, 6], ["scrap", 30, 2, 5], ["ammo_12ga", 6, 2, 5], ["backpack_small", 3, 1, 1]],
	"office": [["water", 30, 1, 2], ["food", 20, 1, 1], ["medkit", 8, 1, 1], ["scrap", 10, 1, 2], ["ammo_9mm", 4, 4, 8]],
	"fire_station": [["medkit", 30, 1, 2], ["water", 20, 1, 2], ["scrap", 15, 1, 3], ["planks", 10, 1, 3], ["backpack_medium", 3, 1, 1]],
}
const CLASSIC_TABLE := {"residential": "farm", "grocery": "gas_station", "diner": "gas_station", "pharmacy": "hospital",
	"hardware": "warehouse", "office": "wild", "fire_station": "hospital"}
## item category returned by the interiors library -> item ids (picked by rng) per loot table
const CATEGORY := {
	"medical": ["medkit"], "medkit": ["medkit"], "food": ["food"], "water": ["water"], "drink": ["water"],
	"tools": ["scrap", "planks"], "materials": ["planks", "scrap"], "scrap": ["scrap"], "planks": ["planks"],
}


func _init() -> void:
	rng.seed = 20261209
	var n: int = int(HALF * 2.0 / GROUND_CELL) + 1
	ground = Image.create(n, n, false, Image.FORMAT_RGBA8)
	ground.fill(Color(0.33, 0.5, 0.22, 0.0))
	if ResourceLoader.exists(INTERIORS_PATH) or FileAccess.file_exists(INTERIORS_PATH):
		interiors = load(INTERIORS_PATH)
		print("[W2] interiors library found: ", INTERIORS_PATH)
	else:
		print("[W2] interiors library missing, using the built-in fallback furnisher")


func h(x: float, z: float) -> float:
	return float(height_fn.call(x, z))


# ------------------------------------------------------------------ meshes / collision

func save_mesh(mesh: Mesh, prefix: String = "mesh") -> Mesh:
	DirAccess.make_dir_recursive_absolute(RES + "meshes")
	var p := RES + "meshes/%s_%04d.res" % [prefix, mesh_count]
	mesh_count += 1
	ResourceSaver.save(mesh, p, ResourceSaver.FLAG_COMPRESS)
	return load(p)


func mesh_node(parent: Node3D, name: String, acc, vis_end: float = 0.0) -> MeshInstance3D:
	if acc.is_empty():
		return null
	var mi := MeshInstance3D.new()
	mi.name = name
	mi.mesh = save_mesh(acc.build(), parent.name.to_lower().left(24))
	if vis_end > 0.0:
		mi.visibility_range_end = vis_end
		mi.visibility_range_end_margin = 10.0
	parent.add_child(mi)
	stats["tris"] = int(stats.get("tris", 0)) + int(acc.tris)
	return mi


func box_shape(size: Vector3) -> BoxShape3D:
	var key := "%.2f_%.2f_%.2f" % [size.x, size.y, size.z]
	if not shape_cache.has(key):
		var s := BoxShape3D.new()
		s.size = Vector3(snappedf(size.x, 0.01), snappedf(size.y, 0.01), snappedf(size.z, 0.01))
		shape_cache[key] = s
	return shape_cache[key]


## StaticBody3D with one CollisionShape3D per [centre, size, basis] entry (layer 1 = world).
func collision_body(parent: Node3D, name: String, cols: Array) -> StaticBody3D:
	if cols.is_empty():
		return null
	var b := StaticBody3D.new()
	b.name = name
	parent.add_child(b)
	var i := 0
	for c in cols:
		var cs := CollisionShape3D.new()
		cs.name = "S%d" % i
		cs.shape = box_shape(c[1])
		cs.transform = Transform3D(c[2], c[0])
		b.add_child(cs)
		i += 1
	stats["col_shapes"] = int(stats.get("col_shapes", 0)) + cols.size()
	return b


# ------------------------------------------------------------------ models

var _bounds: Dictionary = {}


func model_bounds(path: String) -> AABB:
	if _bounds.has(path):
		return _bounds[path]
	var inst: Node3D = (load(path) as PackedScene).instantiate()
	var bb := ModelUtil.bounds(inst)
	inst.free()
	_bounds[path] = bb
	return bb


## Places a model so its footprint is centred on `pos` with its base on pos.y. Scale: opts.h (target height),
## opts.s (uniform), opts.fit (Vector3 per-axis size). opts.col: "box" adds a Body/Shape fitted to the bounds
## (opts.col_size overrides). opts.occ: footprint tag to register (and refuse when it overlaps). Returns the wrapper
## or null when the spot is taken.
func place(parent: Node3D, path: String, pos: Vector3, yaw: float, opts: Dictionary = {}) -> Node3D:
	if not ResourceLoader.exists(path):
		push_warning("[W2] missing model " + path)
		return null
	var bb := model_bounds(path)
	var sc := Vector3.ONE
	if opts.has("h"):
		var s: float = float(opts["h"]) / maxf(bb.size.y, 0.001)
		sc = Vector3(s, s, s)
	elif opts.has("s"):
		sc = Vector3.ONE * float(opts["s"])
	elif opts.has("fit"):
		var f: Vector3 = opts["fit"]
		sc = Vector3(f.x / maxf(bb.size.x, 0.001), f.y / maxf(bb.size.y, 0.001), f.z / maxf(bb.size.z, 0.001))
	var size := bb.size * sc
	if opts.has("occ"):
		var rect := {"c": Vector2(pos.x, pos.z), "half": Vector2(size.x, size.z) * 0.5 + Vector2.ONE * float(opts.get("pad", 0.0)), "yaw": yaw, "tag": str(opts["occ"])}
		if not occ_free(rect, opts.get("ignore", [])):
			return null
		occ.append(rect)
	var wrap := Node3D.new()
	wrap.name = str(opts.get("name", path.get_file().get_basename().capitalize().replace(" ", "")))
	wrap.transform = Transform3D(Basis(Vector3.UP, yaw), pos)
	var ps := load(path) as PackedScene
	var inst: Node3D = ps.instantiate()
	inst.scale = sc
	var ctr := bb.get_center()
	inst.position = Vector3(-ctr.x * sc.x, -bb.position.y * sc.y, -ctr.z * sc.z)
	wrap.add_child(inst)
	wrap.set_meta("size", size)
	wrap.set_meta("_edit_group_", true)
	if opts.has("vis"):
		_set_vis(inst, float(opts["vis"]))
	if str(opts.get("col", "")) == "box":
		var csz: Vector3 = opts.get("col_size", size)
		var b := StaticBody3D.new()
		b.name = "Body"
		var cs := CollisionShape3D.new()
		cs.name = "Shape"
		cs.shape = box_shape(csz)
		cs.position = Vector3(0, csz.y * 0.5, 0) + (opts.get("col_off", Vector3.ZERO) as Vector3)
		b.add_child(cs)
		wrap.add_child(b)
	parent.add_child(wrap)
	stats["models"] = int(stats.get("models", 0)) + 1
	return wrap


func _set_vis(n: Node, d: float) -> void:
	if n is GeometryInstance3D:
		(n as GeometryInstance3D).visibility_range_end = d
	for c in n.get_children():
		_set_vis(c, d)


# ------------------------------------------------------------------ footprints

static func _corners(r: Dictionary) -> Array:
	var c: Vector2 = r["c"]
	var hh: Vector2 = r["half"]
	var yaw: float = float(r["yaw"])
	var ax := Vector2(cos(yaw), -sin(yaw))   # local +x in world xz for Basis(UP, yaw)
	var az := Vector2(sin(yaw), cos(yaw))    # local +z
	return [c + ax * hh.x + az * hh.y, c - ax * hh.x + az * hh.y, c - ax * hh.x - az * hh.y, c + ax * hh.x - az * hh.y]


static func obb_overlap(a: Dictionary, b: Dictionary) -> bool:
	var ca: Array = _corners(a)
	var cb: Array = _corners(b)
	for poly in [ca, cb]:
		for i in 4:
			var e: Vector2 = poly[(i + 1) % 4] - poly[i]
			var n := Vector2(-e.y, e.x).normalized()
			var amin := INF
			var amax := -INF
			for p in ca:
				var d: float = n.dot(p)
				amin = minf(amin, d)
				amax = maxf(amax, d)
			var bmin := INF
			var bmax := -INF
			for p in cb:
				var d2: float = n.dot(p)
				bmin = minf(bmin, d2)
				bmax = maxf(bmax, d2)
			if amax <= bmin or bmax <= amin:
				return false
	return true


func occ_free(rect: Dictionary, ignore: Array = []) -> bool:
	var c: Vector2 = rect["c"]
	var reach: float = (rect["half"] as Vector2).length()
	for o in occ:
		if ignore.has(str(o["tag"])):
			continue
		if (o["c"] as Vector2).distance_to(c) > reach + (o["half"] as Vector2).length():
			continue
		if obb_overlap(rect, o):
			return false
	return true


func occ_hit(rect: Dictionary, ignore: Array = []) -> String:
	for o in occ:
		if not ignore.has(str(o["tag"])) and obb_overlap(rect, o):
			return str(o["tag"])
	return ""


func occ_add(c: Vector2, half: Vector2, yaw: float, tag: String) -> void:
	occ.append({"c": c, "half": half, "yaw": yaw, "tag": tag})


# ------------------------------------------------------------------ furnishing / loot

## Calls the interiors library (or the fallback) for one room, then records its loot in world space.
func furnish_room(holder: Node3D, building: Node3D, kind: String, room: AABB, doors: Array, sd: int, table: String) -> void:
	var res: Dictionary = {}
	if interiors != null:
		res = interiors.call("furnish", holder, kind, room, doors, sd)
	else:
		res = Fallback.furnish(holder, kind, room, doors, sd)
	stats["rooms_furnished"] = int(stats.get("rooms_furnished", 0)) + 1
	var xf: Transform3D = building.transform * holder.transform
	var yaw0: float = building.rotation.y
	var r := RandomNumberGenerator.new()
	r.seed = sd
	for c in res.get("loot_containers", []):
		var p: Vector3 = xf * (c["pos"] as Vector3)
		add_container(p, yaw0 + float(c.get("yaw", 0.0)), str(c.get("kind", "crate")), table, str(building.name))
	for it in res.get("loot_items", []):
		var p2: Vector3 = xf * (it["pos"] as Vector3)
		var pick := item_for(str(it.get("category", "generic")), table, r)
		add_item(p2, str(pick["id"]), int(pick["count"]))


func roll(table: String, r: RandomNumberGenerator, rolls: int = -1) -> Array:
	if TABLES.has(table):
		var entries: Array = TABLES[table]
		var n: int = rolls if rolls > 0 else r.randi_range(1, 3)
		var acc := {}
		for i in n:
			var tot := 0.0
			for e in entries:
				tot += float(e[1])
			var x := r.randf() * tot
			for e in entries:
				x -= float(e[1])
				if x <= 0.0:
					if ItemDB.has_item(str(e[0])):
						acc[str(e[0])] = int(acc.get(str(e[0]), 0)) + r.randi_range(int(e[2]), int(e[3]))
					break
		var out: Array = []
		var keys: Array = acc.keys()
		keys.sort()
		for k in keys:
			out.append({"id": k, "count": acc[k]})
		return out
	return ItemDB.roll_table(table, r)


func item_for(category: String, table: String, r: RandomNumberGenerator) -> Dictionary:
	if CATEGORY.has(category):
		var ids: Array = CATEGORY[category]
		var id: String = ids[r.randi() % ids.size()]
		var cnt := 1 if id in ["medkit", "food", "water"] else r.randi_range(2, 4)
		return {"id": id, "count": cnt}
	if category in ["ammo", "weapon", "weapons"]:
		var t := table if not TABLES.has(table) else str(CLASSIC_TABLE.get(table, "wild"))
		for _i in 20:
			var pick: Dictionary = ItemDB.pick_one(t, r)
			var id2: String = str(pick.get("id", ""))
			if (category == "ammo" and id2.begins_with("ammo_")) or (category != "ammo" and id2.begins_with("weapon_")):
				return pick
		return {"id": "ammo_9mm", "count": 8}
	var got := roll(table, r, 1)
	return got[0] if not got.is_empty() else {"id": "scrap", "count": 1}


func add_container(pos: Vector3, yaw: float, kind: String, table: String, loc: String) -> void:
	var r := RandomNumberGenerator.new()
	r.seed = hash("%.2f|%.2f|%.2f|%s" % [pos.x, pos.y, pos.z, kind])
	containers.append({"pos": pos, "yaw": yaw, "kind": kind, "table": table, "contents": roll(table, r), "loc": loc})


func add_item(pos: Vector3, id: String, count: int) -> void:
	items.append({"pos": pos, "item": id, "count": count})


func classic_table(table: String) -> String:
	return str(CLASSIC_TABLE.get(table, table))


# ------------------------------------------------------------------ map tint

func paint_rect(c: Vector2, size: Vector2, yaw: float, col: Color) -> void:
	var n: int = ground.get_width()
	var reach: float = size.length() * 0.5
	var cs: float = cos(yaw)
	var sn: float = sin(yaw)
	var x0: int = maxi(int(floor((c.x - reach + HALF) / GROUND_CELL)), 0)
	var x1: int = mini(int(ceil((c.x + reach + HALF) / GROUND_CELL)), n - 1)
	var y0: int = maxi(int(floor((c.y - reach + HALF) / GROUND_CELL)), 0)
	var y1: int = mini(int(ceil((c.y + reach + HALF) / GROUND_CELL)), n - 1)
	for y in range(y0, y1 + 1):
		for x in range(x0, x1 + 1):
			var dx: float = -HALF + float(x) * GROUND_CELL - c.x
			var dz: float = -HALF + float(y) * GROUND_CELL - c.y
			var lx: float = dx * cs - dz * sn
			var lz: float = dx * sn + dz * cs
			if absf(lx) <= size.x * 0.5 and absf(lz) <= size.y * 0.5:
				var old := ground.get_pixel(x, y)
				ground.set_pixel(x, y, Color(col.r, col.g, col.b, old.a))

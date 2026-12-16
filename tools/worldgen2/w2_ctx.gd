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
## Output folder for saved meshes / shapes: the same as W2Kit.RES (bake_world3.gd points both at scenes/world3/).
static var RES: String:
	get:
		return Kit.RES

var roots: Dictionary = {}       # name -> Node3D sub-scene root
var height_fn: Callable          # (x, z) -> float
var planning := false            # generator planning pass: layout + occupancy only (no meshes, models, furniture)
var shape_count: int = 0
var interiors: Script = null     # Interiors2 when the library exists
var mesh_count: int = 0
var shape_cache: Dictionary = {}
var occ: Array = []              # [{c: Vector2, half: Vector2, yaw: float, tag: String}]
var containers: Array = []       # {pos, yaw, kind, table, contents, loc}
var items: Array = []            # {pos, item, count}
var zombie_spawns: Array = []    # {pos, yaw}
var vehicles: Array = []         # {kind, pos, yaw}
var name_seen: Dictionary = {}   # building spec name -> count built so far (repeated names get distinct room seeds)
var locations: Array = []        # {id, type, name, pos, rot, radius}
var footprints: Array = []       # [x, z, w, d, yaw, kind, height]
var player_spawns: Array = []    # Vector3
var car_rejects: Array
var trunks: Array = []   # xz of every placed tree trunk (spacing check) = []      # "kind at (x, z): tag" for cars the occupancy check refused
var door_zones: Array = []       # {c, half, yaw, building}: clear zones in front of exterior doors
var stats: Dictionary = {}
var rng := RandomNumberGenerator.new()
var ground: Image                # map tint, 1 px per GROUND_CELL m
const GROUND_CELL := 2.0
const HALF := 480.0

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
	if planning:
		return mesh
	DirAccess.make_dir_recursive_absolute(RES + "meshes")
	var p := RES + "meshes/%s_%04d.res" % [prefix, mesh_count]
	mesh_count += 1
	ResourceSaver.save(mesh, p, ResourceSaver.FLAG_COMPRESS)
	return load(p)


func mesh_node(parent: Node3D, name: String, acc, vis_end: float = 0.0) -> MeshInstance3D:
	if planning:
		var dummy := MeshInstance3D.new()
		dummy.name = name
		parent.add_child(dummy)
		return dummy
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


## Saves a (trimesh) collision shape under baked/res/shapes/ and returns the loaded resource.
func save_shape(shape: Shape3D, prefix: String = "shape") -> Shape3D:
	if planning:
		return shape
	DirAccess.make_dir_recursive_absolute(RES + "shapes")
	var p := RES + "shapes/%s_%04d.res" % [prefix, shape_count]
	shape_count += 1
	ResourceSaver.save(shape, p, ResourceSaver.FLAG_COMPRESS)
	return load(p)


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
	if planning:
		wrap.set_meta("size", size)
		parent.add_child(wrap)
		return wrap
	var ps := load(path) as PackedScene
	var inst: Node3D = ps.instantiate()
	inst.scale = sc
	var ctr := bb.get_center()
	inst.position = Vector3(-ctr.x * sc.x, -bb.position.y * sc.y, -ctr.z * sc.z)
	if opts.get("keep_origin", false):   # trees: trunk at the model origin, canopy may be off-centre
		inst.position = Vector3(0, -bb.position.y * sc.y, 0)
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


func occ_hit_entry(rect: Dictionary, ignore: Array = []) -> Dictionary:
	for o in occ:
		if not ignore.has(str(o["tag"])) and obb_overlap(rect, o):
			return o
	return {}


## Axis-aligned bounds (Rect2, xz) of an occupancy entry.
static func occ_bounds(o: Dictionary) -> Rect2:
	var cs: Array = _corners(o)
	var lo: Vector2 = cs[0]
	var hi: Vector2 = cs[0]
	for c in cs:
		lo = lo.min(c)
		hi = hi.max(c)
	return Rect2(lo, hi - lo)


func occ_add(c: Vector2, half: Vector2, yaw: float, tag: String) -> void:
	occ.append({"c": c, "half": half, "yaw": yaw, "tag": tag})


# ------------------------------------------------------------------ furnishing / loot

## Room kinds the generator asks for that the interiors library may not have yet (the sibling library adds them):
## until it does, the room is furnished as the closest existing kind instead of the library's generic fallback.
const KIND_FALLBACK := {
	"church_vestry": "office", "hardware_store": "store_generic", "police_briefing": "police_office",
	"fire_bunks": "house_bedroom", "townhall_chamber": "office", "townhall_records": "office",
	"townhall_reception": "police_lobby", "commercial_kitchen": "apartment_kitchen", "laundry": "store_generic",
	"public_wc": "apartment_bathroom", "staff_room": "office", "classroom": "office", "school_gym": "warehouse_floor",
}
## Indoor vehicles: the interiors library reserves the floor space + exit lane of each parked vehicle and returns it as
## data (res["vehicles"]: pos, yaw, heading, kind, key, size, door). Each becomes a drivable vehicle.gd car; the
## library kind picks the class (sedan / suv / firetruck / tractor), these variants add body-style variety within it
## (same class footprint or smaller, so the reserved space still fits).
const VehicleScript = preload("res://scripts/vehicles/vehicle.gd")
const VEHICLE_VARIANTS := {"sedan": ["sedan", "hatchback-sports", "sedan", "sedan-sports"],
	"suv": ["suv", "suv-luxury", "suv"]}

var _lib_kinds: Array = []


func lib_kind(kind: String) -> String:
	if interiors == null:
		return kind
	if _lib_kinds.is_empty():
		for m in interiors.get_script_method_list():
			if str(m["name"]) == "supported_kinds":
				_lib_kinds = interiors.call("supported_kinds")
				break
	if _lib_kinds.is_empty() or _lib_kinds.has(kind):
		return kind
	return str(KIND_FALLBACK.get(kind, kind))


## Calls the interiors library (or the fallback) for one room, then records its loot in world space.
func furnish_room(holder: Node3D, building: Node3D, kind: String, room: AABB, doors: Array, sd: int, table: String) -> void:
	var res: Dictionary = {}
	var use_kind := lib_kind(kind)
	holder.set_meta("kind", kind)
	if use_kind != kind:
		holder.set_meta("kind_used", use_kind)
	if interiors != null:
		res = interiors.call("furnish", holder, use_kind, room, doors, sd)
	else:
		res = Fallback.furnish(holder, use_kind, room, doors, sd)
	var lanes: Array = _drivable_vehicles(holder, building, res, sd, doors, holder.get_meta("ext_door_w", []))
	_clear_lanes(holder, lanes, res, doors.slice(0, int(holder.get_meta("ext_doors", 0))), holder.get_meta("windows", []), room.position.y,
		_wide_door_zones(room, doors, holder.get_meta("ext_door_w", [])), door_corridors(room, doors))
	holder.remove_meta("windows")
	holder.remove_meta("ext_door_w")
	stats["rooms_furnished"] = int(stats.get("rooms_furnished", 0)) + 1
	# share box shapes of equal size across the whole bake (one sub-resource per size in buildings.tscn)
	for cs in holder.find_children("*", "CollisionShape3D", true, false):
		var shp := (cs as CollisionShape3D).shape
		if shp is BoxShape3D:
			(cs as CollisionShape3D).shape = box_shape((shp as BoxShape3D).size)
	var pieces := 0
	for ch in holder.get_children():
		if ch.has_meta("piece") or ch.has_meta("size"):
			pieces += 1
	room_audit.append({"building": str(building.name), "room": str(holder.name), "kind": kind,
		"size": Vector2(room.size.x, room.size.z), "doors": doors.size(), "pieces": pieces})
	var xf: Transform3D = building.transform * holder.transform
	var yaw0: float = building.rotation.y
	var r := RandomNumberGenerator.new()
	r.seed = sd
	for c in res.get("loot_containers", []):
		var p: Vector3 = xf * (c["pos"] as Vector3)
		var ctable := container_table(str(c.get("table", "")), table)
		var furn: Node3D = null
		if c.get("node") is Node3D:
			furn = c["node"]
		elif str(c.get("node", "")) != "":
			furn = holder.get_node_or_null(NodePath(str(c["node"]))) as Node3D
		var cnode: StaticBody3D = null
		if furn != null:
			cnode = adopt_furniture(furn, str(c.get("kind", "crate")))
		add_container(p, yaw0 + float(c.get("yaw", 0.0)), str(c.get("kind", "crate")), ctable, str(building.name), cnode)
	for it in res.get("loot_items", []):
		var p2: Vector3 = xf * (it["pos"] as Vector3)
		var pick: Dictionary
		var iid := str(it.get("item", ""))
		if iid != "" and ItemDB.has_item(iid):
			pick = {"id": iid, "count": count_for(iid, str(it.get("table", "")), r)}
		else:
			pick = item_for(str(it.get("category", "generic")), table, r)
		add_item(p2, str(pick["id"]), int(pick["count"]))


var room_audit: Array = []   # [{building, room, kind, size, doors, pieces}]
var window_audit: Array = []   # "building/room piece" removed because it hung over a window
var lane_audit: Array = []   # "building/room piece" removed from an indoor vehicle drive-out lane (safety net)


## Turns the library's vehicle records for this room (res["vehicles"], holder-local) into drivable car records (baked as
## vehicle.gd VehicleBody3D by tools/bake_world2.gd): same spot, rotation.y = the library heading (nose out through the
## room's main door). Returns the drive-out lanes for the _clear_lanes safety net.
## Also checks each car fits through its exit door (door widths from the building spec): a car whose side would clip the
## door frame (library off-centre parking + a narrow door) is counted in stats "vehicle_door_tight" and listed.
func _drivable_vehicles(holder: Node3D, building: Node3D, res: Dictionary, sd: int, doors: Array = [], widths: Array = []) -> Array:
	var lanes: Array = []
	var to_world: Transform3D = building.transform * holder.transform
	for v in res.get("vehicles", []):
		var lp: Vector3 = v["pos"]
		var hd: float = float(v.get("heading", float(v.get("yaw", 0.0)) + PI))
		var nose_l := Vector3(-sin(hd), 0, -cos(hd))   # vehicle.gd drives toward local -Z
		var nose: Vector3 = to_world.basis * nose_l
		var lkind := str(v.get("kind", "sedan"))
		var kinds: Array = VEHICLE_VARIANTS.get(lkind, [lkind])
		var kind: String = kinds[absi(sd + vehicles.size()) % kinds.size()]
		var p: Vector3 = to_world * lp
		vehicles.append({"kind": kind, "pos": Vector3(p.x, p.y + 0.06, p.z), "yaw": atan2(-nose.x, -nose.z),
			"indoor": str(building.name), "room": str(holder.name), "lib_kind": lkind})
		var sz: Vector3 = v.get("size", Vector3(2.0, 1.5, 4.5))
		var di: int = int(v.get("door", 0))
		if di < widths.size() and di < doors.size() and doors[di] is Vector3:
			var dp: Vector3 = doors[di]
			var side_ax := Vector2(-nose_l.z, nose_l.x)
			var lat: float = absf(Vector2(lp.x - dp.x, lp.z - dp.z).dot(side_ax))
			var w_body: float = float(VehicleScript.CAR_H.get(kind, 1.45)) / float(VehicleScript.CAR_H.get(lkind, 1.45)) * sz.x if VehicleScript.CAR_H.has(kind) and VehicleScript.CAR_H.has(lkind) else sz.x
			if lat + w_body * 0.5 + 0.05 > float(widths[di]) * 0.5:
				stats["vehicle_door_tight"] = int(stats.get("vehicle_door_tight", 0)) + 1
				lane_audit.append("%s/%s %s door %.1f m, car %.2f m wide %.2f m off-centre (TIGHT)" % [building.name, holder.name, kind, float(widths[di]), w_body, lat])
		lanes.append({"o": Vector2(lp.x, lp.z), "n": Vector2(nose_l.x, nose_l.z).normalized(),
			"hw": maxf(sz.x * 0.5 + 0.2, 1.3 if lkind in ["sedan", "suv"] else 1.75)})
		stats["indoor_vehicles"] = int(stats.get("indoor_vehicles", 0)) + 1
	# a library without the vehicles contract (or the fallback) may still instance vehicle props: never leave a
	# static car mesh in a garage, so drop any (no drivable car is made from them)
	for ch in holder.get_children():
		if str(ch.get_meta("piece", "")) in ["car", "car_suv", "firetruck", "tractor"]:
			holder.remove_child(ch)
			ch.free()
			stats["vehicle_props_dropped"] = int(stats.get("vehicle_props_dropped", 0)) + 1
	return lanes


## Drive-out lanes: removes every library piece (and its loot container) that stands in the strip in front of a
## converted vehicle (car width + margin, from just behind its centre to 14 m ahead), so the car can leave.
## Also an exterior-doorway sweep: a piece whose body stands within 0.55 m of an outside door centre (the library sometimes backs a drum
## or shelf against a side door) is removed so every door can be walked through.
## Window sweep: a wall-mounted piece (wall cabinet, notice board, mirror, wall shelf: hung 0.3 m or more above the
## floor, not standing on other furniture) that covers a window opening is removed (the library does not know where
## the windows are). `windows` = building-local AABBs of the openings' inside faces.
## Wide exterior doors (garage / bay / barn doors over 1.6 m): the library only keeps a 1.5 m zone at the door centre,
## so lockers or shelves on the wall beside the opening can stand in its edges. Zone = the full opening width x 1.2 m
## deep, inside the room (AABB, building-local). Pieces whose footprint enters it are removed by _clear_lanes.
static func _wide_door_zones(room: AABB, doors: Array, widths: Array) -> Array:
	var out: Array = []
	for i in mini(widths.size(), doors.size()):
		var w: float = float(widths[i])
		if w <= 1.6 or not doors[i] is Vector3:
			continue
		var d: Vector3 = doors[i]
		var dist := [absf(d.x - room.position.x), absf(d.x - room.end.x), absf(d.z - room.position.z), absf(d.z - room.end.z)]
		var k: int = dist.find(dist.min())
		var lo: Vector3
		var hi: Vector3
		match k:
			0:
				lo = Vector3(room.position.x, room.position.y, d.z - w * 0.5); hi = Vector3(room.position.x + 1.2, room.end.y, d.z + w * 0.5)
			1:
				lo = Vector3(room.end.x - 1.2, room.position.y, d.z - w * 0.5); hi = Vector3(room.end.x, room.end.y, d.z + w * 0.5)
			2:
				lo = Vector3(d.x - w * 0.5, room.position.y, room.position.z); hi = Vector3(d.x + w * 0.5, room.end.y, room.position.z + 1.2)
			_:
				lo = Vector3(d.x - w * 0.5, room.position.y, room.end.z - 1.2); hi = Vector3(d.x + w * 0.5, room.end.y, room.end.z)
		out.append(AABB(lo, hi - lo))
	return out


## Door clear corridors (world-side safety net over whatever the furnisher did): for EVERY door of the room (exterior,
## side and interior doors) a strip CORRIDOR_W wide straight in from the door, CORRIDOR_D deep (in rooms shallower
## than CORRIDOR_D + 0.65 m it stops 0.65 m short of the far wall, so a shallow piece may still stand there).
## Floor furniture whose footprint enters a strip is removed by _clear_lanes. Returns [Rect2] (building-local XZ).
const CORRIDOR_W := 1.0
const CORRIDOR_D := 2.4
## Built-in structure the corridor sweep never removes (cell bars, cubicle panels, partitions are walls, not furniture).
const CORRIDOR_KEEP := ["partition", "cell_bars", "wc_panel", "stall", "curtain"]
var corridor_audit: Array = []   # "building/room piece" removed from a door's clear corridor
var door_approaches: Array = []   # [{c, n, hw, d, who}] world XZ strip outside every exterior door (see w2_building)
var fence_gaps: Array = []        # "building: fence gap" where a fence would have crossed a doorway


## Splits a fence run a..b (world XZ) into the spans that keep out of every door approach strip (+0.2 m), so no fence
## runs across a doorway. Returns [[a, b], ...].
func fence_spans(a: Vector2, b: Vector2) -> Array:
	var length := a.distance_to(b)
	if length < 0.01:
		return [[a, b]]
	var cuts: Array = []
	for z in door_approaches:
		var c: Vector2 = z["c"]
		var n: Vector2 = z["n"]
		var lat := Vector2(-n.y, n.x)
		var hw: float = float(z["hw"])
		var dd: float = float(z["d"])
		# Liang-Barsky clip of a + (b - a) t against 0 <= u <= d, -hw <= v <= hw
		var u0 := (a - c).dot(n)
		var du := (b - a).dot(n)
		var v0 := (a - c).dot(lat)
		var dv := (b - a).dot(lat)
		var t0 := 0.0
		var t1 := 1.0
		var ok := true
		for pq in [[-du, u0 - (-0.2)], [du, dd - u0], [-dv, v0 + hw], [dv, hw - v0]]:
			var pp: float = pq[0]
			var qq: float = pq[1]
			if absf(pp) < 1e-9:
				if qq < 0.0:
					ok = false
					break
				continue
			var r := qq / pp
			if pp < 0.0:
				t0 = maxf(t0, r)
			else:
				t1 = minf(t1, r)
		if ok and t0 < t1:
			var m := 0.2 / length
			cuts.append([maxf(t0 - m, 0.0), minf(t1 + m, 1.0)])
			fence_gaps.append("%s: fence gap %.1f m at (%.1f, %.1f)" % [z["who"], (t1 - t0) * length, c.x, c.y])
	if cuts.is_empty():
		return [[a, b]]
	cuts.sort_custom(func(x, y): return x[0] < y[0])
	var out: Array = []
	var t := 0.0
	for cu in cuts:
		if cu[0] > t:
			out.append([a.lerp(b, t), a.lerp(b, cu[0])])
		t = maxf(t, cu[1])
	if t < 1.0:
		out.append([a.lerp(b, t), b])
	return out


static func door_corridors(room: AABB, doors: Array) -> Array:
	var out: Array = []
	for d in doors:
		if not d is Vector3:
			continue
		var dp: Vector3 = d
		var dist := [absf(dp.x - room.position.x), absf(dp.x - room.end.x), absf(dp.z - room.position.z), absf(dp.z - room.end.z)]
		var k: int = dist.find(dist.min())
		var deep: float = room.size.x if k < 2 else room.size.z   # room depth straight in from this door
		var dd := clampf(CORRIDOR_D, 1.2, maxf(1.2, deep - 0.65))
		var hw := CORRIDOR_W * 0.5
		match k:
			0:
				out.append(Rect2(room.position.x, dp.z - hw, dd, CORRIDOR_W))
			1:
				out.append(Rect2(room.end.x - dd, dp.z - hw, dd, CORRIDOR_W))
			2:
				out.append(Rect2(dp.x - hw, room.position.z, CORRIDOR_W, dd))
			_:
				out.append(Rect2(dp.x - hw, room.end.z - dd, CORRIDOR_W, dd))
	return out


func _clear_lanes(holder: Node3D, lanes: Array, res: Dictionary, doors: Array = [], windows: Array = [], floor_y: float = 0.0,
		wide_doors: Array = [], corridors: Array = []) -> void:
	var gone := {}
	for ch in holder.get_children():
		if not ch is Node3D:
			continue
		var q3: Vector3 = (ch as Node3D).position
		var sz: Vector3 = ch.get_meta("size", Vector3(0.6, 1, 0.6)) if ch.get_meta("size", null) is Vector3 else Vector3(0.6, 1, 0.6)
		var ext: float = minf(sz.x, sz.z) * 0.5
		if not corridors.is_empty() and not ch.has_meta("on") and not ch.get_meta("walkable", false) and ch.get_meta("solid", true) \
				and q3.y < floor_y + 1.9 and not str(ch.get_meta("piece", "")) in CORRIDOR_KEEP:
			var yc: float = (ch as Node3D).rotation.y
			var hxc: float = absf(cos(yc)) * sz.x * 0.5 + absf(sin(yc)) * sz.z * 0.5
			var hzc: float = absf(sin(yc)) * sz.x * 0.5 + absf(cos(yc)) * sz.z * 0.5
			var fr := Rect2(q3.x - hxc, q3.z - hzc, hxc * 2.0, hzc * 2.0).grow(-0.02)
			var hit_c := false
			for cr in corridors:
				if fr.intersects(cr):
					hit_c = true
					break
			if hit_c:
				gone[ch] = true
				stats["door_corridor_cleared"] = int(stats.get("door_corridor_cleared", 0)) + 1
				corridor_audit.append("%s/%s %s" % [holder.get_parent().get_parent().name, holder.name, str(ch.get_meta("piece", ch.name))])
				continue
		if not wide_doors.is_empty() and not ch.has_meta("on"):
			var yw2: float = (ch as Node3D).rotation.y
			var hx2: float = absf(cos(yw2)) * sz.x * 0.5 + absf(sin(yw2)) * sz.z * 0.5
			var hz2: float = absf(sin(yw2)) * sz.x * 0.5 + absf(cos(yw2)) * sz.z * 0.5
			var fb := AABB(Vector3(q3.x - hx2, q3.y, q3.z - hz2), Vector3(hx2 * 2.0, maxf(sz.y, 0.05), hz2 * 2.0))
			var in_door := false
			for dz in wide_doors:
				if fb.intersects((dz as AABB).grow(-0.03)):
					in_door = true
					break
			if in_door:
				gone[ch] = true
				stats["wide_door_cleared"] = int(stats.get("wide_door_cleared", 0)) + 1
				window_audit.append("%s/%s %s (wide door)" % [holder.get_parent().get_parent().name, holder.name, str(ch.get_meta("piece", ch.name))])
				continue
		if not windows.is_empty() and q3.y > floor_y + 0.3 and not ch.has_meta("on"):
			var yw: float = (ch as Node3D).rotation.y
			var hx: float = absf(cos(yw)) * sz.x * 0.5 + absf(sin(yw)) * sz.z * 0.5
			var hz: float = absf(sin(yw)) * sz.x * 0.5 + absf(cos(yw)) * sz.z * 0.5
			var box := AABB(Vector3(q3.x - hx, q3.y, q3.z - hz), Vector3(hx * 2.0, sz.y, hz * 2.0))
			var hit := false
			for wb in windows:
				if box.intersects((wb as AABB).grow(-0.02)):
					hit = true
					break
			if hit:
				gone[ch] = true
				stats["window_cleared"] = int(stats.get("window_cleared", 0)) + 1
				window_audit.append("%s/%s %s" % [holder.get_parent().get_parent().name, holder.name, str(ch.get_meta("piece", ch.name))])
				continue
		for dp in doors:
			if dp is Vector3 and absf((dp as Vector3).y - q3.y) < 1.5 and Vector2(q3.x, q3.z).distance_to(Vector2(dp.x, dp.z)) - ext < 0.55:
				gone[ch] = true
				stats["door_cleared"] = int(stats.get("door_cleared", 0)) + 1
				break
		for L in lanes:
			var d: Vector2 = Vector2(q3.x, q3.z) - (L["o"] as Vector2)
			var t: float = d.dot(L["n"])
			var s: float = absf(d.cross(L["n"]))
			if t > -1.5 and t < 14.0 and s < float(L["hw"]) + ext:
				if not gone.has(ch):
					stats["vehicle_lane_cleared"] = int(stats.get("vehicle_lane_cleared", 0)) + 1
					lane_audit.append("%s/%s %s" % [holder.get_parent().get_parent().name, holder.name, str(ch.get_meta("piece", ch.name))])
				gone[ch] = true
				break
	if not gone.is_empty():
		var names := {}
		for g in gone.keys():
			names[str(g.name)] = true
		for ch in holder.get_children():
			if ch.has_meta("on") and names.has(str(ch.get_meta("on"))):
				gone[ch] = true
	var gone_rects: Array = []   # [centre xz, half xz, yaw] of removed pieces (drop the loot that stood on them)
	for ch in gone.keys():
		var gz: Vector3 = ch.get_meta("size", Vector3(0.6, 1, 0.6)) if ch.get_meta("size", null) is Vector3 else Vector3(0.6, 1, 0.6)
		gone_rects.append([Vector2(ch.position.x, ch.position.z), Vector2(gz.x, gz.z) * 0.5 + Vector2(0.25, 0.25), (ch as Node3D).rotation.y])
		stats["lane_cleared"] = int(stats.get("lane_cleared", 0)) + 1
		holder.remove_child(ch)
		ch.free()
	if gone.is_empty():
		return
	var keep: Array = []
	for c in res.get("loot_containers", []):
		var cp: Vector3 = c["pos"]
		var inside := false
		for L in lanes:
			var d: Vector2 = Vector2(cp.x, cp.z) - (L["o"] as Vector2)
			if d.dot(L["n"]) > -1.5 and d.dot(L["n"]) < 14.0 and absf(d.cross(L["n"])) < float(L["hw"]) + 0.3:
				inside = true
		var nd = c.get("node")
		if inside or (typeof(nd) == TYPE_OBJECT and not is_instance_valid(nd)):
			continue
		# containers that name their furniture piece: the piece was removed -> no stand-alone container in its place
		if typeof(nd) == TYPE_STRING and str(nd) != "" and holder.get_node_or_null(NodePath(str(nd))) == null:
			continue
		keep.append(c)
	res["loot_containers"] = keep
	var keep_items: Array = []
	for it in res.get("loot_items", []):
		var ip: Vector3 = it["pos"]
		var on_gone := false
		if ip.y > 0.2:
			for gr in gone_rects:
				var gh: Vector2 = gr[1]
				if Vector2(ip.x, ip.z).distance_to(gr[0]) < maxf(gh.x, gh.y):
					on_gone = true
					break
		if on_gone:
			stats["lane_loot_dropped"] = int(stats.get("lane_loot_dropped", 0)) + 1
		else:
			keep_items.append(it)
	res["loot_items"] = keep_items


## Container contents table: the library's per-piece table (fridge -> food, med cabinet -> hospital, gun rack ->
## police); generic "wild" cupboards take the building's world2 table (residential, office, ...) instead.
func container_table(lib_table: String, building_table: String) -> String:
	if lib_table == "" or (lib_table == "wild" and TABLES.has(building_table)):
		return building_table
	return lib_table


## Stack size for a concrete item rolled from `table` (the table entry's count range; 1 when not listed).
func count_for(id: String, table: String, r: RandomNumberGenerator) -> int:
	var tables: Dictionary = ItemDB._tables()
	for tn in [table, "wild"]:
		var t: Dictionary = tables.get(tn, {})
		for e in (t.get("entries", []) as Array):
			if str(e[0]) == id:
				return r.randi_range(int(e[2]), int(e[3]))
	return 1


## Turns a furniture wrapper placed by the interiors library (fridge, wardrobe, gun rack...) into the loot container
## itself: a loot_container.gd StaticBody3D takes the wrapper's place (same name, transform, metas), the wrapper's
## model + clutter move under its "Body" (the visual loot_container darkens when searched) and the wrapper's fitted
## box shape becomes the container's collision, so the player's interact ray hits the container. No stand-in model.
func adopt_furniture(w: Node3D, kind: String) -> StaticBody3D:
	var parent: Node = w.get_parent()
	var c: StaticBody3D = LootContainer.new()
	c.transform = w.transform
	for m in w.get_meta_list():
		c.set_meta(m, w.get_meta(m))
	c.set_meta("furniture", true)
	c.set("kind", kind if LootContainer.KINDS.has(kind) else "crate")
	var vis := Node3D.new()
	vis.name = "Body"
	c.add_child(vis)
	var old_body: Node = w.get_node_or_null("Body")
	for ch in w.get_children():
		if ch == old_body:
			continue
		w.remove_child(ch)
		vis.add_child(ch)
	if old_body != null:
		var sh: Node = old_body.get_node_or_null("Shape")
		if sh != null:
			old_body.remove_child(sh)
			c.add_child(sh)
	if c.get_node_or_null("Shape") == null:
		var sz: Vector3 = w.get_meta("size", Vector3(0.8, 1.0, 0.6))
		var cs := CollisionShape3D.new()
		cs.name = "Shape"
		var bs := BoxShape3D.new()
		bs.size = sz
		cs.shape = bs
		cs.position = Vector3(0, sz.y * 0.5, 0)
		c.add_child(cs)
	var nm := w.name
	var idx := w.get_index()
	parent.remove_child(w)
	w.free()
	c.name = nm
	parent.add_child(c)
	parent.move_child(c, idx)
	c.set("label", str(nm).rstrip("0123456789").trim_suffix("_").capitalize())
	stats["furniture_containers"] = int(stats.get("furniture_containers", 0)) + 1
	return c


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


## `node` = an existing container node (furniture adopted by adopt_furniture) that the bake fills in instead of
## creating a stand-in container in markers.tscn.
func add_container(pos: Vector3, yaw: float, kind: String, table: String, loc: String, node: Node = null) -> void:
	var r := RandomNumberGenerator.new()
	r.seed = hash("%.2f|%.2f|%.2f|%s" % [pos.x, pos.y, pos.z, kind])
	# a roll can come up empty (a table entry whose item is missing); re-roll so every container holds something
	var contents: Array = roll(table, r)
	var tries := 0
	while contents.is_empty() and tries < 8:
		contents = roll(table, r)
		tries += 1
	containers.append({"pos": pos, "yaw": yaw, "kind": kind, "table": table, "contents": contents, "loc": loc, "node": node})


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

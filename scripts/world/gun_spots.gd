extends RefCounted
## Guns lying where people really leave them (owner: "on the benches and stuff ... inside the houses where it would make
## sense to have a gun", not on the floor, and only the guns of the pack in use: GunLoot.GUNS).
##
## Runs once per world build on every peer (World.build -> apply), after the baked loot is registered. Deterministic:
## the same baked scene gives the same guns, ids and spots on every machine, so pickups sync by loot id as usual.
##   1. Floor guns: a baked gun pickup that is not lying on a furniture top is moved onto the nearest free surface
##      that could hold it (same rules as below, within MOVE_RADIUS); with none near it is removed. Ids are kept.
##   2. New guns: every furniture top with a rule (RULES, keyed "<room>|<piece>") rolls its chance from a hash of its
##      node path; a hit puts one gun (weighted, and only a gun that fits the top) and usually a stack of its ammo on
##      it. New pickups get ids from ID_BASE up, a range nothing else uses.
## A spot is free when the gun's footprint (plus a little clearance) above the top meets no other furniture or
## decoration of the room (lamps, computers, TVs, books) and no other pickup.
## Only world 2 has furniture metadata (meta "piece" / "interior_kind" / "size"); the classic world is left alone.
## Census / placement check: tests/t_gun_spots.gd.

const LootItem := preload("res://scripts/world/loot_item.gd")
const GunLoot := preload("res://scripts/world/gun_loot.gd")

const ID_BASE := 600000
const MOVE_RADIUS := 25.0
const EDGE := 0.04        ## metres kept clear of a top's edges
const CLEAR_H := 0.22     ## height above the top that must be empty
const ON_TOP_TOL := 0.08  ## a pickup this close above a top counts as lying on it

## "<interior_kind>|<piece>": [chance, {gun item id: weight}, chance of an ammo stack beside the gun]
const RULES := {
	# homes: a handgun by the bed or in the den (M1911, Glock, .357), now and then a shotgun or the deer rifle
	"house_bedroom|nightstand": [0.05, {"weapon_pistol": 3, "weapon_glock": 3, "weapon_revolver": 2}, 0.7],
	"house_bedroom|dresser": [0.06, {"weapon_pistol": 2, "weapon_glock": 2, "weapon_revolver": 2, "weapon_shotgun": 1,
		"weapon_sawedoff": 1}, 0.7],
	"house_bedroom|desk": [0.05, {"weapon_glock": 2, "weapon_pistol": 2, "weapon_revolver": 1}, 0.7],
	"house_living|tv_cabinet": [0.03, {"weapon_revolver": 1, "weapon_pistol": 1, "weapon_shotgun": 1}, 0.5],
	"house_living|dresser": [0.03, {"weapon_pistol": 1, "weapon_revolver": 1, "weapon_shotgun": 1, "weapon_rem700": 1}, 0.5],
	"house_kitchen|table": [0.04, {"weapon_pistol": 1, "weapon_glock": 1, "weapon_shotgun": 1, "weapon_sawedoff": 1}, 0.5],
	"apartment_bedroom|nightstand": [0.03, {"weapon_glock": 2, "weapon_pistol": 1, "weapon_revolver": 1}, 0.6],
	"apartment_bedroom|desk": [0.03, {"weapon_glock": 1, "weapon_pistol": 1, "weapon_smg": 1}, 0.6],
	"hotel_room|nightstand": [0.03, {"weapon_glock": 1, "weapon_pistol": 1}, 0.5],
	"hotel_room|desk": [0.04, {"weapon_glock": 2, "weapon_smg": 1, "weapon_apc9": 1}, 0.6],
	# farms: shotguns, the sawed-off and the scoped deer rifle on the kitchen table, by the bed, on the barn bench
	"farmhouse_bedroom|nightstand": [0.25, {"weapon_revolver": 2, "weapon_pistol": 1}, 0.8],
	"farmhouse_bedroom|dresser": [0.35, {"weapon_shotgun": 2, "weapon_sawedoff": 2, "weapon_rem700": 2, "weapon_revolver": 1}, 0.8],
	"farmhouse_bedroom|desk": [0.25, {"weapon_rem700": 2, "weapon_shotgun": 1, "weapon_revolver": 1}, 0.8],
	"farmhouse_kitchen|table_rustic": [0.5, {"weapon_shotgun": 2, "weapon_sawedoff": 2, "weapon_rem700": 1}, 0.9],
	"farmhouse_living|dresser": [0.35, {"weapon_rem700": 2, "weapon_shotgun": 2, "weapon_revolver": 1}, 0.8],
	"barn|workbench": [0.7, {"weapon_rem700": 3, "weapon_shotgun": 2, "weapon_sawedoff": 2}, 0.9],
	"machine_shed|workbench": [0.8, {"weapon_rem700": 2, "weapon_sawedoff": 1, "weapon_shotgun": 1}, 0.9],
	# garages and workshops
	"garage|workbench": [0.15, {"weapon_shotgun": 2, "weapon_sawedoff": 2, "weapon_pistol": 1, "weapon_revolver": 1,
		"weapon_akm": 1}, 0.6],
	"hardware_store|workbench": [0.4, {"weapon_shotgun": 2, "weapon_rem700": 1, "weapon_pistol": 1}, 0.6],
	# law enforcement: carbines, SMGs, patrol shotguns and service pistols; a seized AKM
	"police_armory|desk_steel": [1.0, {"weapon_m4": 3, "weapon_apc9": 2, "weapon_shotgun": 2, "weapon_akm": 1,
		"weapon_rem700": 1}, 1.0],
	"police_office|desk_steel": [0.5, {"weapon_glock": 4, "weapon_pistol": 1, "weapon_apc9": 1, "weapon_revolver": 1}, 0.7],
	"police_office|table": [0.7, {"weapon_m4": 2, "weapon_apc9": 2, "weapon_shotgun": 2, "weapon_akm": 1}, 0.8],
	"police_cells|desk_steel": [0.5, {"weapon_glock": 1}, 0.6],
	"police_briefing|side_table": [0.6, {"weapon_glock": 2, "weapon_apc9": 1, "weapon_smg": 1}, 0.6],
	# shopkeepers keep one by the till
	"gas_shop|checkout": [0.6, {"weapon_pistol": 1, "weapon_glock": 1, "weapon_revolver": 1, "weapon_sawedoff": 1}, 0.6],
	"liquor_store|checkout": [0.6, {"weapon_revolver": 2, "weapon_sawedoff": 2, "weapon_pistol": 1, "weapon_glock": 1}, 0.6],
	"kiosk|checkout": [0.5, {"weapon_pistol": 1, "weapon_glock": 1}, 0.5],
	"hardware_store|checkout": [0.35, {"weapon_revolver": 1, "weapon_glock": 1, "weapon_pistol": 1}, 0.5],
	# security, and the shady back office
	"bank_vault|table": [0.7, {"weapon_glock": 2, "weapon_apc9": 1, "weapon_pistol": 1}, 0.7],
	"bank_hall|desk": [0.2, {"weapon_glock": 1}, 0.4],
	"warehouse_office|desk_steel": [0.5, {"weapon_pistol": 1, "weapon_smg": 1, "weapon_akm": 1, "weapon_sawedoff": 1}, 0.6],
}

const FLAT_TOL := 0.025   ## max height difference under the gun's footprint (the top must really be flat there)
const MIN_TOP := 0.3      ## a visible surface lower than this above the piece's floor is not a top

static var last_report: Dictionary = {}
static var _faces: Dictionary = {}   ## piece instance id -> PackedVector3Array of its visible triangles (world space)
static var _gun_size: Dictionary = {}


## Worlds 2 and 3 (the generated worlds with furnished interiors). Returns {"moved", "removed", "added", "ammo"} (also kept in last_report for tests).
static func apply(world: Node) -> Dictionary:
	var rep := {"moved": 0, "removed": 0, "added": 0, "ammo": 0, "spots": []}
	last_report = rep
	_faces.clear()
	if world == null or int(world.get("world_id")) < 2:
		return rep
	var rooms: Array = []          # [room Node3D]
	var pieces: Array = []         # every furniture piece: {node, room, xf, size}
	for f in world.find_children("Furniture", "Node3D", true, false):
		for room in f.get_children():
			rooms.append(room)
			for p in room.get_children():
				if p is Node3D and p.has_meta("piece") and p.has_meta("size"):
					pieces.append({"node": p, "room": room, "xf": (p as Node3D).global_transform, "size": p.get_meta("size") as Vector3,
						"key": "%s|%s" % [str(p.get_meta("interior_kind", "")), str(p.get_meta("piece"))]})
	var occupied: Array = []       # world AABBs of pickups already on tops / placed here
	var guns_on_floor: Array = []
	var loots: Array = []
	for n in world.get("loot_by_id").values():
		if is_instance_valid(n) and (n as Node).is_in_group("loot_item"):
			loots.append(n)
	loots.sort_custom(func(a, b): return int(a.loot_id) < int(b.loot_id))
	var grid := _grid(pieces)
	for it in loots:
		var p3: Vector3 = (it as Node3D).global_position
		occupied.append(AABB(p3 - Vector3(0.15, 0.0, 0.15), Vector3(0.3, 0.2, 0.3)))
		if str(it.item_id).begins_with("weapon_") and not _on_some_top(p3, grid):
			guns_on_floor.append(it)
	var deco_cache: Dictionary = {}
	# 1. floor guns onto the nearest surface that takes them
	for it in guns_on_floor:
		var gun := str(it.item_id)
		var from: Vector3 = (it as Node3D).global_position
		var best: Dictionary = {}
		var best_d := MOVE_RADIUS
		for pc in pieces:
			if not RULES.has(pc["key"]):
				continue
			var d: float = ((pc["xf"] as Transform3D).origin - from).length()
			if d >= best_d:
				continue
			var spot := _fit(pc, gun, hash("move|%d" % int(it.loot_id)), occupied, deco_cache)
			if not spot.is_empty():
				best = spot
				best_d = d
		if best.is_empty():
			world.get("loot_by_id").erase(int(it.loot_id))
			(it as Node).queue_free()
			rep["removed"] = int(rep["removed"]) + 1
			continue
		(it as Node3D).global_position = best["pos"]
		(it as Node3D).rotation = Vector3(0.0, float(best["yaw"]), 0.0)
		occupied.append(best["box"])
		rep["moved"] = int(rep["moved"]) + 1
		(rep["spots"] as Array).append({"id": int(it.loot_id), "item": gun, "key": best["key"], "pos": best["pos"], "moved": true})
	# 2. new guns on tops with a rule
	var next_id := ID_BASE
	var holder: Node3D = null
	for pc in pieces:
		var rule: Array = RULES.get(pc["key"], [])
		if rule.is_empty():
			continue
		var path := str(world.get_path_to(pc["node"]))
		var rng := RandomNumberGenerator.new()
		rng.seed = hash("gunspot|" + path)
		if rng.randf() >= float(rule[0]):
			continue
		var gun := _pick_fitting(rng, rule[1], pc)
		if gun == "":
			continue
		var spot := _fit(pc, gun, rng.randi(), occupied, deco_cache)
		if spot.is_empty():
			continue
		if holder == null:
			holder = _holder(world)
		next_id += 1
		var item := LootItem.create(gun, 1, next_id)
		item.position = spot["pos"]   # World sits at the origin
		item.rotation.y = float(spot["yaw"])
		holder.add_child(item)
		world.call("register_loot", item)
		occupied.append(spot["box"])
		rep["added"] = int(rep["added"]) + 1
		(rep["spots"] as Array).append({"id": next_id, "item": gun, "key": pc["key"], "pos": spot["pos"], "moved": false})
		if rng.randf() < float(rule[2]):
			var ammo := str(GunLoot.AMMO_OF.get(gun, ""))
			var aspot := _ammo_spot(pc, spot, occupied, deco_cache)
			if ammo != "" and not aspot.is_empty():
				next_id += 1
				var a := LootItem.create(ammo, int(GunLoot.MAG[gun]) * rng.randi_range(GunLoot.GUN_MAGS.x, GunLoot.GUN_MAGS.y), next_id)
				a.position = aspot["pos"]
				a.rotation.y = float(aspot["yaw"])
				holder.add_child(a)
				world.call("register_loot", a)
				occupied.append(aspot["box"])
				rep["ammo"] = int(rep["ammo"]) + 1
	_faces.clear()   # only needed while placing
	return rep


## Lying size (x = length along the barrel, y = height, z = width) of a gun pickup.
static func gun_size(gun: String) -> Vector3:
	if _gun_size.has(gun):
		return _gun_size[gun]
	var s := Vector3(0.3, 0.12, 0.15)
	var wid := gun.trim_prefix("weapon_")
	if WeaponDB.has_weapon(wid):
		var g: Node3D = GunMesh.world_pickup(WeaponDB.get_weapon(wid).model)
		if g != null:
			s = g.get_meta("size") as Vector3
			g.free()
	_gun_size[gun] = s
	return s


static func _pick_fitting(rng: RandomNumberGenerator, weights: Dictionary, pc: Dictionary) -> String:
	var ok: Dictionary = {}
	for g in weights:
		if _fits(pc, str(g)):
			ok[g] = weights[g]
	if ok.is_empty():
		return ""
	var total := 0.0
	for g in ok:
		total += float(ok[g])
	var r := rng.randf() * total
	for g in ok:
		r -= float(ok[g])
		if r <= 0.0:
			return str(g)
	return str(ok.keys()[0])


static func _fits(pc: Dictionary, gun: String) -> bool:
	var sz: Vector3 = pc["size"]
	var gs := gun_size(gun)
	var long_side := maxf(sz.x, sz.z) - 2.0 * EDGE
	var short_side := minf(sz.x, sz.z) - 2.0 * EDGE
	return gs.x <= long_side and gs.z <= short_side


## A free spot for `gun` on piece `pc`: {"pos", "yaw", "box", "key"} or {}. A few seeded tries along the top.
static func _fit(pc: Dictionary, gun: String, seed_value: int, occupied: Array, deco_cache: Dictionary) -> Dictionary:
	if not _fits(pc, gun):
		return {}
	var sz: Vector3 = pc["size"]
	var xf: Transform3D = pc["xf"]
	var gs := gun_size(gun)
	var along_x := sz.x >= sz.z
	var L := (sz.x if along_x else sz.z) - 2.0 * EDGE
	var W := (sz.z if along_x else sz.x) - 2.0 * EDGE
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var deco: Array = _deco_boxes(pc, deco_cache)
	for _try in 6:
		var u := rng.randf_range(-0.5, 0.5) * maxf(L - gs.x, 0.0)
		var v := rng.randf_range(-0.5, 0.5) * maxf(W - gs.z, 0.0)
		var flip := PI if rng.randf() < 0.5 else 0.0
		var jitter := rng.randf_range(-0.2, 0.2)
		var local := Vector3(u, sz.y + 0.005, v) if along_x else Vector3(v, sz.y + 0.005, u)
		var local_yaw := (0.0 if along_x else PI * 0.5) + flip + jitter
		var pos := xf * local
		var yaw := xf.basis.get_euler().y + local_yaw
		# sit on the real visible top: the collision box is only the piece's bounds (a checkout's box covers its
		# conveyor, its till and the gap between), so the mesh must be flat under the whole gun
		var top := _visible_top(pc, pos, yaw, gs)
		if is_nan(top):
			continue
		pos.y = top + 0.005
		var box := _footprint(pos, yaw, gs)
		if _hits(box, deco) or _hits(box, occupied):
			continue
		return {"pos": pos, "yaw": yaw, "box": box, "key": pc["key"]}
	return {}


## Ammo stack beside the gun on the same top (a 0.16 m box).
static func _ammo_spot(pc: Dictionary, gun_spot: Dictionary, occupied: Array, deco_cache: Dictionary) -> Dictionary:
	var sz: Vector3 = pc["size"]
	var xf: Transform3D = pc["xf"]
	var inv := xf.affine_inverse()
	var g_local: Vector3 = inv * (gun_spot["pos"] as Vector3)
	var a := Vector3(0.16, 0.1, 0.16)
	var deco: Array = _deco_boxes(pc, deco_cache)
	var hx := sz.x * 0.5 - EDGE - a.x * 0.5
	var hz := sz.z * 0.5 - EDGE - a.z * 0.5
	if hx < 0.0 or hz < 0.0:
		return {}
	for off in [Vector3(0.0, 0.0, 0.2), Vector3(0.0, 0.0, -0.2), Vector3(0.28, 0.0, 0.0), Vector3(-0.28, 0.0, 0.0),
			Vector3(0.2, 0.0, 0.15), Vector3(-0.2, 0.0, -0.15)]:
		var l: Vector3 = g_local + off
		l.x = clampf(l.x, -hx, hx)
		l.z = clampf(l.z, -hz, hz)
		l.y = sz.y + 0.005
		var pos := xf * l
		var top := _visible_top(pc, pos, 0.0, Vector3(a.x, 0.0, a.z))
		if is_nan(top):
			continue
		pos.y = top + 0.005
		var box := AABB(pos - Vector3(a.x * 0.5, 0.0, a.z * 0.5) + Vector3(0, 0.01, 0), Vector3(a.x, CLEAR_H, a.z))
		if _hits(box, deco) or _hits(box, occupied):
			continue
		return {"pos": pos, "yaw": xf.basis.get_euler().y + 0.3, "box": box}
	return {}


## Height of the piece's visible top under a footprint (centre, both ends, both sides), or NAN when the mesh is not
## there under every sample or not flat. Rays come down from just above the nominal top (meta size), so a lamp or
## monitor part standing higher is ignored only when it is not over the footprint.
static func _visible_top(pc: Dictionary, pos: Vector3, yaw: float, gs: Vector3) -> float:
	var faces := _piece_faces(pc)
	if faces.is_empty():
		return NAN
	var xf: Transform3D = pc["xf"]
	var sz: Vector3 = pc["size"]
	var b := Basis(Vector3.UP, yaw)
	var ax := b * Vector3(gs.x * 0.45, 0.0, 0.0)
	var az := b * Vector3(0.0, 0.0, gs.z * 0.45)
	var from_y := xf.origin.y + sz.y + 0.15
	var floor_y := xf.origin.y + MIN_TOP
	var lo := INF
	var hi := -INF
	for off in [Vector3.ZERO, ax, -ax, az, -az, ax + az, -ax - az]:
		var p: Vector3 = pos + off
		var h := _ray_down(faces, Vector2(p.x, p.z), from_y)
		if is_nan(h) or h < floor_y:
			return NAN
		lo = minf(lo, h)
		hi = maxf(hi, h)
	if hi - lo > FLAT_TOL:
		return NAN
	return hi


## Highest triangle under (x, z) below `from_y` (vertical ray), or NAN.
static func _ray_down(faces: PackedVector3Array, p: Vector2, from_y: float) -> float:
	var best := NAN
	var o := Vector3(p.x, from_y, p.y)
	var i := 0
	var n := faces.size()
	while i + 2 < n:
		var a := faces[i]
		var b := faces[i + 1]
		var c := faces[i + 2]
		i += 3
		if (p.x < minf(a.x, minf(b.x, c.x))) or (p.x > maxf(a.x, maxf(b.x, c.x))) \
				or (p.y < minf(a.z, minf(b.z, c.z))) or (p.y > maxf(a.z, maxf(b.z, c.z))):
			continue
		var hit: Variant = Geometry3D.ray_intersects_triangle(o, Vector3.DOWN, a, b, c)
		if hit != null:
			var y: float = (hit as Vector3).y
			if is_nan(best) or y > best:
				best = y
	return best


static func _piece_faces(pc: Dictionary) -> PackedVector3Array:
	var node: Node3D = pc["node"]
	var key := node.get_instance_id()
	if _faces.has(key):
		return _faces[key]
	var out := PackedVector3Array()
	for mi in node.find_children("*", "MeshInstance3D", true, false):
		var m := mi as MeshInstance3D
		if m.mesh == null or not m.visible:
			continue
		var gx := m.global_transform
		for v in m.mesh.get_faces():
			out.append(gx * v)
	_faces[key] = out
	return out


## Markers/GunSpots: new pickups live with the other placed loot (Markers), in world coordinates.
static func _holder(world: Node3D) -> Node3D:
	var parent: Node3D = world.get_node_or_null("Markers") as Node3D
	if parent == null:
		parent = world
	var h := Node3D.new()
	h.name = "GunSpots"
	parent.add_child(h)
	if parent != world:
		h.transform = world.call("local_xf", parent).affine_inverse()
	return h


static func _footprint(pos: Vector3, yaw: float, gs: Vector3) -> AABB:
	var b := Basis(Vector3.UP, yaw)
	var hx := b * Vector3(gs.x * 0.5, 0.0, 0.0)
	var hz := b * Vector3(0.0, 0.0, gs.z * 0.5)
	var ex := Vector2(absf(hx.x) + absf(hz.x), absf(hx.z) + absf(hz.z))
	# raised a hair so the top it lies on never counts as touching it
	return AABB(Vector3(pos.x - ex.x, pos.y + 0.01, pos.z - ex.y), Vector3(ex.x * 2.0, CLEAR_H, ex.y * 2.0))


static func _hits(box: AABB, boxes: Array) -> bool:
	for b in boxes:
		if box.intersects(b as AABB):
			return true
	return false


## World AABBs of everything else in the piece's room (other furniture, lamps, computers, books, ...).
static func _deco_boxes(pc: Dictionary, cache: Dictionary) -> Array:
	var room: Node = pc["room"]
	var key := room.get_instance_id()
	var all: Array
	if cache.has(key):
		all = cache[key]
	else:
		all = []
		for c in room.get_children():
			if c is Node3D:
				all.append([c, _node_aabb(c as Node3D)])
		cache[key] = all
	var out: Array = []
	for e in all:
		if e[0] != pc["node"] and (e[1] as AABB).size != Vector3.ZERO:
			out.append(e[1])
	return out


static func _node_aabb(n: Node3D) -> AABB:
	var have := false
	var box := AABB()
	for mi in n.find_children("*", "VisualInstance3D", true, false):
		var v := mi as VisualInstance3D
		if not v.visible:
			continue
		var b: AABB = v.global_transform * v.get_aabb()
		if not have:
			box = b
			have = true
		else:
			box = box.merge(b)
	if not have and n.has_meta("size"):
		var s: Vector3 = n.get_meta("size")
		box = n.global_transform * AABB(Vector3(-s.x * 0.5, 0.0, -s.z * 0.5), s)
		have = true
	return box if have else AABB()


## Pieces bucketed by 4 m cell for the "is this pickup on a top" test.
static func _grid(pieces: Array) -> Dictionary:
	var g: Dictionary = {}
	for pc in pieces:
		var o: Vector3 = (pc["xf"] as Transform3D).origin
		var k := Vector2i(floori(o.x / 4.0), floori(o.z / 4.0))
		if not g.has(k):
			g[k] = []
		(g[k] as Array).append(pc)
	return g


static func _on_some_top(p: Vector3, grid: Dictionary) -> bool:
	var k := Vector2i(floori(p.x / 4.0), floori(p.z / 4.0))
	for dx in range(-1, 2):
		for dz in range(-1, 2):
			for pc in grid.get(k + Vector2i(dx, dz), []):
				var xf: Transform3D = pc["xf"]
				var sz: Vector3 = pc["size"]
				if sz.y < 0.3:
					continue   # a rug or mat is still the floor
				var l := xf.affine_inverse() * p
				if absf(l.x) <= sz.x * 0.5 + 0.05 and absf(l.z) <= sz.z * 0.5 + 0.05 and absf(l.y - sz.y) <= ON_TOP_TOL:
					return true
	return false

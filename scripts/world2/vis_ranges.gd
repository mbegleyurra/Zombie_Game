extends Node
## Dead Acres 2 draw-distance limits (VirtualBox / gl_compatibility budget). Runs once after the world is built and
## gives small things a visibility range where the bake left none: furniture and loot models (built by the
## instanced .glb scenes / loot scripts, so not settable in the baked .tscn) and small street props.
## Room culling: every furnished room (Building/Furniture/F<floor>_<room>) is hidden while the camera is inside the
## same building on another floor (slabs block the view; the renderer has no occlusion culling) or farther than
## room_range_inside / room_range_outside from the room. Hiding only affects drawing: collisions and loot interaction are unchanged.
## Tune the distances here; set `enabled = false` to see everything.

@export var enabled: bool = true
@export var furniture_range: float = 40.0
## rooms are drawn only within these distances of the camera (room box, not piece centre): from outside a building
## you see furniture through windows, inside it walls hide farther rooms of the same storey
@export var room_range_outside: float = 18.0
@export var room_range_inside: float = 10.0
## small pieces standing on other furniture (lamps, TVs, microwaves) and shelf clutter (books)
@export var clutter_range: float = 9.0
@export var loot_range: float = 30.0
@export var prop_range: float = 160.0
@export var vegetation_range: float = 280.0
## Instanced tree / bush models (their own scenes: the bake cannot store a range on their inner meshes).
@export var tree_range: float = 160.0
@export var bush_range: float = 85.0
## Interior partition walls of small buildings (houses, garages, sheds: footprint under small_building_area m2) are
## only seen through windows / doors: drawn within this range (the shell stays).
@export var small_interior_range: float = 50.0
@export var small_building_area: float = 260.0
## Whole small buildings (houses, garages, sheds) are drawn within this range (agent/bigmap: the 960 m map has ~2x
## the buildings; past ~300 m the day haze has mostly swallowed them). 0 = no limit.
@export var small_shell_range: float = 300.0
## Cars parked inside a garage / fire bay / barn (meta "indoor") are drawn only within this range while they still
## stand in their building; once driven out they get no limit again.
@export var indoor_car_range: float = 40.0
@export var room_cull: bool = true
@export var cull_interval: float = 0.2

var _rooms: Array = []        # [{node, lo: Vector3, hi: Vector3, bld: int}]
var _blds: Array = []         # [{lo: Vector3, hi: Vector3}] union of a building's rooms
var _t := 0.0
var _cars: Array = []         # [{car, lo: Vector2, hi: Vector2, meshes: Array, limited: bool}] indoor parked cars


func _ready() -> void:
	if enabled:
		_apply.call_deferred()
	else:
		set_process(false)


func _apply() -> void:
	var world: Node = get_parent()
	if world == null:
		return
	var n := 0
	for c in world.get_children():
		var nm := String(c.name)
		if nm == "Markers":
			n += _limit(c, loot_range)
		elif nm == "Props" or nm == "Sidewalks" or nm == "StreetLights" or nm == "TrafficLights" or nm == "Signs" or nm == "Yards":
			n += _limit(c, prop_range)
		elif nm == "KayKitForest" or nm == "Vegetation":
			for t in c.get_children():
				match str(t.get_meta("kind", "")):
					"tree":
						n += _limit(t, tree_range)
					"bush":
						n += _limit(t, bush_range)
			n += _limit(c, vegetation_range)
	for f in world.find_children("Furniture", "Node3D", true, false):
		for room in f.get_children():
			for piece in room.get_children():
				var small: bool = piece.has_meta("on")
				n += _limit(piece, clutter_range if small else furniture_range, clutter_range)
		if room_cull:
			_collect(f as Node3D)
	var si := 0
	for b in world.find_children("*", "Node3D", true, false):
		if not b.has_meta("footprint"):
			continue
		var fp: Vector2 = b.get_meta("footprint")
		var inter := b.get_node_or_null("Interior") as GeometryInstance3D
		if inter != null and small_interior_range > 0.0 and fp.x * fp.y < small_building_area and (inter.visibility_range_end <= 0.0 or inter.visibility_range_end > small_interior_range):
			inter.visibility_range_end = small_interior_range
			inter.visibility_range_end_margin = small_interior_range * 0.1
			si += 1
		if small_shell_range > 0.0 and fp.x * fp.y < small_building_area:
			for mi in b.get_children():
				if mi is GeometryInstance3D and mi != inter and ((mi as GeometryInstance3D).visibility_range_end <= 0.0 or (mi as GeometryInstance3D).visibility_range_end > small_shell_range):
					(mi as GeometryInstance3D).visibility_range_end = small_shell_range
					(mi as GeometryInstance3D).visibility_range_end_margin = 20.0
					(mi as GeometryInstance3D).visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	_collect_cars(world)
	var gl: Node = world.get_node_or_null("Markers/GroundLoot")
	var tied := 0
	if room_cull and gl != null:
		tied = _tie_loot(gl)
	print("[World2] visibility ranges set on %d meshes, %d rooms culled by floor/distance (+%d pickups), %d small-building interiors at %.0f m, %d indoor cars at %.0f m" % [n, _rooms.size(), tied, si, small_interior_range, _cars.size(), indoor_car_range])


## Limits every mesh under `root` to `dist`; meshes nested inside another furniture piece (shelf books, the model
## of a container's clutter) get `nested_dist` when given.
static func _limit(root: Node, dist: float, nested_dist: float = -1.0) -> int:
	var n := 0
	for g in root.find_children("*", "GeometryInstance3D", true, false):
		var gi := g as GeometryInstance3D
		if gi.visibility_range_end <= 0.0:
			var d := dist
			if nested_dist > 0.0 and _nested_clutter(gi, root):
				d = nested_dist
			gi.visibility_range_end = d
			gi.visibility_range_end_margin = d * 0.1
			n += 1
	return n


static func _nested_clutter(g: Node, piece: Node) -> bool:
	var p: Node = g.get_parent()
	while p != null and p != piece:
		if String(p.name).begins_with("Books") or String(p.name).begins_with("Carton_"):
			return true
		p = p.get_parent()
	return false


## Indoor parked cars: remember the building footprint (xz box) each one stands in.
func _collect_cars(world: Node) -> void:
	_cars.clear()
	if indoor_car_range <= 0.0:
		return
	for car in world.get_tree().get_nodes_in_group("vehicles"):
		if not (car is Node3D) or not car.has_meta("indoor") or not world.is_ancestor_of(car):
			continue
		var p: Vector3 = (car as Node3D).global_position
		var meshes: Array = (car as Node).find_children("*", "GeometryInstance3D", true, false)
		_cars.append({"car": car, "lo": Vector2(p.x, p.z) - Vector2(3.5, 3.5), "hi": Vector2(p.x, p.z) + Vector2(3.5, 3.5),
			"meshes": meshes, "limited": false})
	_update_cars()


## Limit an indoor car's meshes while it is still parked in its building (within 3.5 m of where it was baked).
func _update_cars() -> void:
	for e in _cars:
		var car: Node3D = e["car"]
		if not is_instance_valid(car):
			continue
		var p := car.global_position
		var lo: Vector2 = e["lo"]
		var hi: Vector2 = e["hi"]
		var parked: bool = p.x >= lo.x and p.x <= hi.x and p.z >= lo.y and p.z <= hi.y
		if parked == bool(e["limited"]):
			continue
		e["limited"] = parked
		for g in e["meshes"]:
			if is_instance_valid(g):
				(g as GeometryInstance3D).visibility_range_end = indoor_car_range if parked else 0.0
				(g as GeometryInstance3D).visibility_range_end_margin = indoor_car_range * 0.1 if parked else 0.0


func _collect(furn: Node3D) -> void:
	var bi := _blds.size()
	var blo := Vector3.INF
	var bhi := -Vector3.INF
	for room in furn.get_children():
		if not (room is Node3D):
			continue
		var lo := Vector3.INF
		var hi := -Vector3.INF
		for piece in room.get_children():
			if piece is Node3D:
				var p: Vector3 = (piece as Node3D).global_position
				var sz: Vector3 = piece.get_meta("size", Vector3.ONE)
				var r: float = maxf(sz.x, sz.z) * 0.5
				lo = lo.min(p - Vector3(r, 0, r))
				hi = hi.max(p + Vector3(r, sz.y, r))
		if lo.x == INF:
			continue
		_rooms.append({"node": room, "lo": lo, "hi": hi, "bld": bi, "extra": []})
		blo = blo.min(lo)
		bhi = bhi.max(hi)
	_blds.append({"lo": blo - Vector3(1.0, 0, 1.0), "hi": bhi + Vector3(1.0, 0, 1.0)})


## Ground pickups lying inside a furnished room are culled with that room (they sit on its floor / furniture).
func _tie_loot(gl: Node) -> int:
	var n := 0
	for it in gl.get_children():
		if not (it is Node3D):
			continue
		var p: Vector3 = (it as Node3D).global_position
		for bi in _blds.size():
			var b: Dictionary = _blds[bi]
			var blo: Vector3 = b["lo"]
			var bhi: Vector3 = b["hi"]
			if p.x < blo.x or p.x > bhi.x or p.z < blo.z or p.z > bhi.z or p.y < blo.y - 0.3 or p.y > bhi.y + 3.0:
				continue
			for r in _rooms:
				if int(r["bld"]) != bi:
					continue
				var lo: Vector3 = r["lo"]
				var hi: Vector3 = r["hi"]
				if p.x >= lo.x - 0.6 and p.x <= hi.x + 0.6 and p.z >= lo.z - 0.6 and p.z <= hi.z + 0.6 and p.y >= lo.y - 0.3 and p.y <= lo.y + 2.6:
					(r["extra"] as Array).append(it)
					n += 1
					break
			break
	return n


func _process(delta: float) -> void:
	if _rooms.is_empty() and _cars.is_empty():
		return
	_t -= delta
	if _t > 0.0:
		return
	_t = cull_interval
	_update_cars()
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var c := cam.global_position
	var inside := -1
	for i in _blds.size():
		var b: Dictionary = _blds[i]
		var lo: Vector3 = b["lo"]
		var hi: Vector3 = b["hi"]
		if c.x >= lo.x and c.x <= hi.x and c.z >= lo.z and c.z <= hi.z and c.y >= lo.y - 0.5 and c.y <= hi.y + 3.5:
			inside = i
			break
	var r_out := room_range_outside * room_range_outside
	var r_in := room_range_inside * room_range_inside
	for r in _rooms:
		var lo2: Vector3 = r["lo"]
		var hi2: Vector3 = r["hi"]
		var q := Vector3(clampf(c.x, lo2.x, hi2.x), clampf(c.y, lo2.y, hi2.y), clampf(c.z, lo2.z, hi2.z))
		var same: bool = int(r["bld"]) == inside
		var vis: bool = c.distance_squared_to(q) <= (r_in if same else r_out)
		if vis and same:
			# same building: only the camera's own storey (floor y .. y + 3 m)
			vis = c.y >= lo2.y - 0.3 and c.y <= lo2.y + 3.2
		var node: Node3D = r["node"]
		if node.visible != vis:
			node.visible = vis
			for e in r["extra"]:
				if is_instance_valid(e):
					(e as Node3D).visible = vis

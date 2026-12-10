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
@export var room_range_outside: float = 24.0
@export var room_range_inside: float = 10.0
## small pieces standing on other furniture (lamps, TVs, microwaves) and shelf clutter (books)
@export var clutter_range: float = 9.0
@export var loot_range: float = 30.0
@export var prop_range: float = 160.0
@export var vegetation_range: float = 280.0
## Instanced tree / bush models (their own scenes: the bake cannot store a range on their inner meshes).
@export var tree_range: float = 200.0
@export var bush_range: float = 85.0
@export var room_cull: bool = true
@export var cull_interval: float = 0.2

var _rooms: Array = []        # [{node, lo: Vector3, hi: Vector3, bld: int}]
var _blds: Array = []         # [{lo: Vector3, hi: Vector3}] union of a building's rooms
var _t := 0.0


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
	var gl: Node = world.get_node_or_null("Markers/GroundLoot")
	var tied := 0
	if room_cull and gl != null:
		tied = _tie_loot(gl)
	print("[World2] visibility ranges set on %d meshes, %d rooms culled by floor/distance (+%d pickups)" % [n, _rooms.size(), tied])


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
	if _rooms.is_empty():
		return
	_t -= delta
	if _t > 0.0:
		return
	_t = cull_interval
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

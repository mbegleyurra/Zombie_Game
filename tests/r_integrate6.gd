extends SceneTree
## Dead Acres 2 room-kind review renders (needs a renderer: xvfb-run, NOT --headless):
##   xvfb-run -a -s '-screen 0 1280x720x24' godot --path . --script res://tests/r_integrate6.gd -- /abs/outdir [group ...]
## Groups: kinds vehicles house (default: all). One eye-level shot of every Interiors2 dedicated room kind as baked in
## the world (first room of that kind found), indoor drivable cars (garage, fire bay, barn) seen from outside the
## door and from inside, a house front door and a bedroom. Loads world2 like the game
## (world.tscn + world2.tscn, VisRanges + Lights2 managers on). NO camera light: interiors are lit only by the baked
## ceiling fixtures that scripts/world2/lights2.gd switches on near the camera.

var out := "/tmp/integrate6"
var groups: Array = []
var world: Node3D
var cam: Camera3D
var dn: Node
var lights: Node


func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	if a.size() > 0:
		out = a[0]
	for i in range(1, a.size()):
		groups.append(a[i])
	DirAccess.make_dir_recursive_absolute(out)
	_run.call_deferred()


func _want(g: String) -> bool:
	return groups.is_empty() or groups.has(g)


func _save(name: String) -> void:
	if lights != null:
		lights.call("update_for", cam.global_position)
	for i in 4:
		await process_frame
	if lights != null:
		lights.call("update_for", cam.global_position)
	await process_frame
	await process_frame
	root.get_viewport().get_texture().get_image().save_png("%s/%s.png" % [out, name])
	var dc: int = RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)
	var st: Dictionary = lights.get("stats") if lights != null else {}
	print("SAVED %s draw_calls=%d lights_int=%s lights_street=%s" % [name, dc, st.get("active_interior", "-"), st.get("active_street", "-")])


func _shot(name: String, pos: Vector3, look: Vector3, fov: float = 70.0) -> void:
	cam.projection = Camera3D.PROJECTION_PERSPECTIVE
	cam.fov = fov
	cam.global_position = pos
	cam.look_at(look, Vector3.UP if absf((look - pos).normalized().y) < 0.99 else Vector3.FORWARD)
	await _save(name)


func _top(name: String, centre: Vector3, size: float, height: float = 300.0) -> void:
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = size
	cam.far = 2000.0
	cam.global_position = centre + Vector3(0, height, 0)
	cam.look_at(centre, Vector3.FORWARD)
	await _save(name)
	cam.projection = Camera3D.PROJECTION_PERSPECTIVE


func _time(h: float) -> void:
	if dn != null:
		dn.call("set_time", h)


func _find(n: Node, name: String, parent_prefix: String = "") -> Node3D:
	if String(n.name) == name and n.has_meta("rooms") and (parent_prefix == "" or String(n.get_parent().name).begins_with(parent_prefix)):
		return n as Node3D
	for c in n.get_children():
		var r := _find(c, name, parent_prefix)
		if r != null:
			return r
	return null


## Eye-level view of a room: corridors from one end along their length, other rooms from just inside the main door.
func _room(shot: String, bname: String, room: String, f: int, parent_prefix: String = "") -> void:
	var b := _find(world, bname, parent_prefix)
	if b == null:
		print("NO BUILDING ", bname)
		return
	for r in b.get_meta("rooms"):
		if str(r["name"]) != room or int(r["f"]) != f:
			continue
		var bb: AABB = r["aabb"]
		var y := bb.position.y + 1.65
		var from: Vector3
		var look: Vector3
		if maxf(bb.size.x, bb.size.z) > 2.5 * minf(bb.size.x, bb.size.z):
			if bb.size.x >= bb.size.z:
				from = Vector3(bb.position.x + 0.5, y, bb.get_center().z)
				look = Vector3(bb.end.x, y - 0.25, bb.get_center().z)
			else:
				from = Vector3(bb.get_center().x, y, bb.position.z + 0.5)
				look = Vector3(bb.get_center().x, y - 0.25, bb.end.z)
		else:
			var doors: Array = r["doors"]
			var d: Vector3 = doors[0] if not doors.is_empty() else bb.get_center()
			var dl := [absf(d.x - bb.position.x), absf(d.x - bb.end.x), absf(d.z - bb.position.z), absf(d.z - bb.end.z)]
			var inward: Vector3 = [Vector3(1, 0, 0), Vector3(-1, 0, 0), Vector3(0, 0, 1), Vector3(0, 0, -1)][dl.find(dl.min())]
			from = Vector3(d.x, y, d.z) + inward * 0.4
			look = Vector3(bb.get_center().x, y - 0.55, bb.get_center().z).lerp(Vector3(d.x, y, d.z) + inward * maxf(bb.size.x, bb.size.z), 0.4)
		cam.projection = Camera3D.PROJECTION_PERSPECTIVE
		cam.fov = 80.0
		cam.global_position = b.global_transform * from
		cam.look_at(b.global_transform * look, Vector3.UP)
		await _save(shot)
		return
	print("NO ROOM ", bname, " ", room)


## First (building, room dict) whose room kind is `kind` (optionally the n-th one).
func _find_kind(kind: String, nth: int = 0) -> Array:
	var seen := 0
	for b in world.find_children("*", "Node3D", true, false):
		if not b.has_meta("rooms"):
			continue
		for r in b.get_meta("rooms"):
			if str(r["kind"]) == kind:
				if seen == nth:
					return [b, r]
				seen += 1
	return []


func _kind_shot(shot: String, kind: String, nth: int = 0) -> void:
	var br := _find_kind(kind, nth)
	if br.is_empty():
		print("NO KIND ", kind)
		return
	var b: Node3D = br[0]
	var r: Dictionary = br[1]
	print("KIND %s -> %s/%s f%d" % [kind, b.name, r["name"], int(r["f"])])
	await _room_in(shot, b, r)


## Same framing as _room but with the building node + room dict already known.
func _room_in(shot: String, b: Node3D, r: Dictionary, back: bool = false) -> void:
	var bb: AABB = r["aabb"]
	var y := bb.position.y + 1.65
	var doors: Array = r["doors"]
	var d: Vector3 = doors[0] if not doors.is_empty() else bb.get_center()
	var dl := [absf(d.x - bb.position.x), absf(d.x - bb.end.x), absf(d.z - bb.position.z), absf(d.z - bb.end.z)]
	var inward: Vector3 = [Vector3(1, 0, 0), Vector3(-1, 0, 0), Vector3(0, 0, 1), Vector3(0, 0, -1)][dl.find(dl.min())]
	var from := Vector3(d.x, y, d.z) + inward * 0.4
	var look := Vector3(bb.get_center().x, y - 0.55, bb.get_center().z).lerp(Vector3(d.x, y, d.z) + inward * maxf(bb.size.x, bb.size.z), 0.4)
	if back:
		# from the far corner back toward the door
		from = Vector3(bb.get_center().x, y, bb.get_center().z) + inward * (maxf(bb.size.x, bb.size.z) * 0.5 - 0.5)
		from.x = clampf(from.x, bb.position.x + 0.3, bb.end.x - 0.3)
		from.z = clampf(from.z, bb.position.z + 0.3, bb.end.z - 0.3)
		look = Vector3(d.x, y - 0.6, d.z)
	cam.projection = Camera3D.PROJECTION_PERSPECTIVE
	cam.fov = 80.0
	cam.global_position = b.global_transform * from
	cam.look_at(b.global_transform * look, Vector3.UP)
	await _save(shot)


func _run() -> void:
	var w: Node3D = (load("res://scenes/world/world.tscn") as PackedScene).instantiate()
	w.baked_scene = w.WORLD2_SCENE
	w.name = "World"
	root.add_child(w)
	w.build(0)
	world = w
	cam = Camera3D.new()
	cam.far = 1500.0
	cam.near = 0.05
	root.add_child(cam)
	cam.current = true
	dn = w.get_node_or_null("DayNight")
	lights = w.get_node_or_null("Lights2")
	if dn != null:
		dn.set("paused", true)
	_time(12.0)
	for i in 10:
		await physics_frame
	if _want("kinds"):
		var kinds := ["public_wc", "church_vestry", "hardware_store", "police_briefing", "fire_bunks", "townhall_chamber",
			"townhall_records", "townhall_reception", "commercial_kitchen", "laundry", "staff_room"]
		for i in kinds.size():
			await _kind_shot("%02d_%s" % [i, kinds[i]], kinds[i])
			await _room_in("%02d_%s_back" % [i, kinds[i]], _find_kind(kinds[i])[0], _find_kind(kinds[i])[1], true)
		# a second instance of the multi-room kinds
		await _kind_shot("20_public_wc_2", "public_wc", 4)
		await _kind_shot("21_commercial_kitchen_2", "commercial_kitchen", 2)
		await _kind_shot("22_laundry_2", "laundry", 1)
	if _want("vehicles"):
		var done := {}
		for car in w.get_tree().get_nodes_in_group("vehicles"):
			if not (car as Node).has_meta("indoor"):
				continue
			var tag := str(car.get_meta("indoor"))
			var key := tag if tag != "Garage" else "Garage%d" % int(done.get("g", 0))
			if tag == "Garage":
				done["g"] = int(done.get("g", 0)) + 1
				if int(done["g"]) > 2:
					continue
			if done.has(key):
				continue
			done[key] = true
			var cn := car as Node3D
			var nose: Vector3 = -cn.global_transform.basis.z
			var half: float = float((cn.get("size") as Vector3).z) * 0.5 if cn.get("size") is Vector3 else 2.3
			var eye: Vector3 = cn.global_position + nose * (half + 5.0) + Vector3(0, 1.7, 0)
			await _shot("30_%s_%s_outside" % [key, cn.get("kind")], eye, cn.global_position + Vector3(0, 0.8, 0), 75.0)
			var tall: float = float((cn.get("size") as Vector3).y) if cn.get("size") is Vector3 else 1.5
			var eye2: Vector3 = cn.global_position - nose * (half + 0.4) + cn.global_transform.basis.x * 0.9 + Vector3(0, maxf(1.9, tall + 0.5), 0)
			await _shot("31_%s_%s_inside" % [key, cn.get("kind")], eye2, cn.global_position + nose * (half + 4.0) + Vector3(0, 1.0, 0), 80.0)
	if _want("house"):
		var h := _find(world, "House_3")
		if h != null:
			var ent: Array = h.get_meta("entrances", [])
			if not ent.is_empty():
				var o: Vector3 = ent[0][0]
				var i2: Vector3 = ent[0][1]
				var dirv := (i2 - o).normalized()
				await _shot("40_house_front_door", o - dirv * 4.0 + Vector3(0, 1.7, 0), i2 + Vector3(0, 1.2, 0), 70.0)
				await _shot("41_house_door_inside", i2 + dirv * 0.3 + Vector3(0, 1.7, 0), i2 + dirv * 6.0 + Vector3(0, 1.1, 0), 80.0)
		await _kind_shot("42_house_bedroom", "house_bedroom", 3)
		await _kind_shot("43_house_bedroom_b", "house_bedroom", 10)
		await _kind_shot("44_apartment_bathroom_small", "apartment_bathroom", 1)
	quit(0)

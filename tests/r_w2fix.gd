extends SceneTree
## Dead Acres 2 review renders (needs a renderer: xvfb-run, NOT --headless):
##   xvfb-run -a -s '-screen 0 1280x720x24' godot --path . --script res://tests/r_w2fix.gd -- /abs/outdir [group ...]
## Groups: aerial landmarks interiors garages farms downtown night (default: all). Loads world2 like the game
## (world.tscn + world2.tscn, VisRanges + Lights2 managers on). NO camera light: interiors are lit only by the baked
## ceiling fixtures that scripts/world2/lights2.gd switches on near the camera.

var out := "/tmp/w2fix"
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
	var env: Environment = dn.env if dn != null else null
	if _want("aerial"):
		if env != null:
			env.fog_enabled = false
		await _top("00_overview", Vector3(0, 0, 0), 660.0, 400.0)
		await _top("01_city_top", Vector3(0, 0, 0), 280.0, 300.0)
		if env != null:
			env.fog_enabled = true
		await _shot("02_aerial_city", Vector3(160, 120, 200), Vector3(0, 0, 0), 60.0)
		await _shot("03_aerial_nw", Vector3(-230, 90, -230), Vector3(-60, 0, -60), 60.0)
		await _shot("04_aerial_suburb_w", Vector3(-110, 45, -40), Vector3(-160, 0, -30), 65.0)
		await _shot("05_aerial_se", Vector3(110, 50, 110), Vector3(155, 0, 155), 65.0)
		await _shot("06_aerial_ne", Vector3(110, 50, -110), Vector3(155, 0, -155), 65.0)
		await _top("07_suburb_top_w", Vector3(-155, 0, -30), 120.0, 200.0)
	if _want("landmarks"):
		await _shot("10_police", Vector3(78, 12, 8), Vector3(90, 3, -38))
		await _shot("11_hospital", Vector3(-8, 14, 2), Vector3(-30, 4, 22))
		await _shot("12_hospital_er", Vector3(-2, 6, 46), Vector3(-10, 2, 22))
		await _shot("13_apartments", Vector3(-20, 8, -62), Vector3(-30, 6, -100))
		await _shot("14_hotel", Vector3(40, 8, -62), Vector3(30, 6, -100))
		await _shot("15_fire_station", Vector3(100, 6, -62), Vector3(88, 3, -95))
		await _shot("16_church", Vector3(-58, 8, -78), Vector3(-85, 5, -98))
		await _shot("17_grocery", Vector3(-78, 7, -4), Vector3(-90, 2, -38))
		await _shot("18_shops", Vector3(32, 5, -3), Vector3(30, 2.5, -18))
		await _shot("19_gas_station", Vector3(108, 6, 3), Vector3(90, 2, 30))
		await _shot("20_warehouse", Vector3(118, 9, 118), Vector3(93, 3, 88))
		await _shot("21_town_square", Vector3(-12, 6, -12), Vector3(-30, 1, -30))
		await _shot("22_town_hall", Vector3(-30, 6, 63), Vector3(-30, 4, 80))
		await _shot("23_ball_field", Vector3(128, 12, -128), Vector3(158, 0, -158))
		await _shot("24_trailer_park", Vector3(152, 10, 122), Vector3(152, 0, 150))
		await _shot("25_cul_de_sac", Vector3(-154, 14, -62), Vector3(-154, 0, -25))
		await _shot("26_road_closed", Vector3(1.0, 1.7, -280), Vector3(4.0, 1.4, -294))
	if _want("downtown"):
		await _shot("30_downtown_street", Vector3(4.5, 1.7, 55), Vector3(4.5, 1.6, -40))
		await _shot("31_downtown_elm", Vector3(55, 1.7, 3.0), Vector3(10, 2.5, 3.0))
		await _shot("32_downtown_mill", Vector3(-66, 1.7, 63), Vector3(-110, 2.5, 63))
		await _shot("33_downtown_second", Vector3(56, 1.7, 116), Vector3(10, 3.0, 116))
		await _shot("34_downtown_aerial", Vector3(70, 40, 120), Vector3(30, 0, 60), 60.0)
		await _shot("35_suburb_street", Vector3(-30, 1.7, -140), Vector3(-30, 1.5, -175))
		await _shot("36_houses", Vector3(150, 3, -30), Vector3(165, 2, -10))
	if _want("farms"):
		await _shot("40_farm_miller", Vector3(-20, 45, -230), Vector3(35, 0, -270), 65.0)
		await _shot("41_farm_hollow", Vector3(250, 45, 30), Vector3(275, 0, -30), 65.0)
		await _shot("42_farm_johnson", Vector3(20, 45, 200), Vector3(-30, 0, 240), 65.0)
		await _shot("43_farm_cedar", Vector3(-230, 45, -20), Vector3(-260, 0, 40), 65.0)
		await _shot("44_fields", Vector3(150, 40, -190), Vector3(150, 0, -260), 65.0)
		await _shot("45_woods", Vector3(-180, 3.0, -190), Vector3(-240, 4, -240))
		await _shot("46_country_road", Vector3(2, 1.8, 200), Vector3(0, 1.5, 300))
	if _want("garages"):
		# drivable cars in garages / fire bays / barns: camera just outside the door looking in
		var n := 0
		for car in w.get_tree().get_nodes_in_group("vehicles"):
			if not (car as Node).has_meta("indoor") or n >= 6:
				continue
			var cn := car as Node3D
			var nose: Vector3 = -cn.global_transform.basis.z
			var target := ["Garage", "FireStation", "Barn", "MachineShed", "DairyBarn"]
			var tag := str(car.get_meta("indoor"))
			if n > 0 and tag == "Garage" and n % 2 == 1:
				continue
			var eye: Vector3 = cn.global_position + nose * (cn.get("size").z * 0.5 + 5.5) + Vector3(0, 1.7, 0)
			await _shot("50_indoor_%d_%s" % [n, tag], eye, cn.global_position + Vector3(0, 0.8, 0), 75.0)
			var _t := target
			n += 1
	if _want("interiors"):
		for tm in [[12.0, "noon"], [23.0, "night"]]:
			_time(float(tm[0]))
			for i in 3:
				await process_frame
			var sfx: String = tm[1]
			await _room("60_apt_corridor_top_" + sfx, "Apartments", "corridor", 3, "apartments")
			await _room("61_hotel_corridor_" + sfx, "Hotel", "corridor", 2)
			await _room("62_hospital_upper_corridor_" + sfx, "Hospital", "corridor", 1)
			await _room("63_hospital_upper_ward_" + sfx, "Hospital", "ward_f1", 1)
			await _room("64_church_vestry_" + sfx, "Church", "vestry", 0)
			await _room("65_police_office_" + sfx, "PoliceStation", "office_e", 0)
			await _room("66_house_living_" + sfx, "House_3", "living", 0)
			await _room("67_warehouse_" + sfx, "Warehouse", "floor", 0)
		_time(12.0)
	if _want("night"):
		_time(22.5)
		for i in 3:
			await process_frame
		await _shot("70_night_street", Vector3(4.5, 1.7, -30), Vector3(4.5, 1.6, -100))
		await _shot("71_night_suburb", Vector3(-30, 1.7, -150), Vector3(-90, 1.5, -150))
		await _shot("72_night_aerial", Vector3(60, 60, 140), Vector3(0, 0, 0), 60.0)
		_time(12.0)
	quit(0)

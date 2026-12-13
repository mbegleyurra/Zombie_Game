extends SceneTree
## Dead Acres 2 screenshots (needs a renderer: xvfb-run, NOT --headless):
##   xvfb-run -a -s '-screen 0 1280x720x24' godot --path . --script res://tests/r_world2_shots.gd -- /abs/outdir [only1 only2 ...]
## Loads the baked world2 (world_builder.gd with baked_scene = world2.tscn, no player) and saves aerial, landmark,
## street, interior, farmland and map-edge views. Optional trailing names render only those shots.

var out := "/tmp/w2_shots"
var only: Array = []
var world: Node3D
var cam: Camera3D


func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	if a.size() > 0:
		out = a[0]
	for i in range(1, a.size()):
		only.append(a[i])
	DirAccess.make_dir_recursive_absolute(out)
	_run.call_deferred()


func _shot(name: String, pos: Vector3, look: Vector3, fov: float = 70.0) -> void:
	if not only.is_empty() and not only.has(name):
		return
	cam.projection = Camera3D.PROJECTION_PERSPECTIVE
	cam.fov = fov
	cam.global_position = pos
	cam.look_at(look, Vector3.UP if absf((look - pos).normalized().y) < 0.99 else Vector3.FORWARD)
	for i in 3:
		await process_frame
	root.get_viewport().get_texture().get_image().save_png("%s/%s.png" % [out, name])
	print("SAVED ", name)


func _top(name: String, centre: Vector3, size: float, height: float = 300.0) -> void:
	if not only.is_empty() and not only.has(name):
		return
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = size
	cam.far = 2000.0
	cam.global_position = centre + Vector3(0, height, 0)
	cam.look_at(centre, Vector3.FORWARD)
	for i in 3:
		await process_frame
	root.get_viewport().get_texture().get_image().save_png("%s/%s.png" % [out, name])
	print("SAVED ", name)


func _find(n: Node, name: String) -> Node3D:
	if String(n.name) == name and n.has_meta("rooms"):
		return n as Node3D
	for c in n.get_children():
		var r := _find(c, name)
		if r != null:
			return r
	return null


func _room(shot: String, bname: String, room: String, f: int) -> void:
	if not only.is_empty() and not only.has(shot):
		return
	var b := _find(world, bname)
	if b == null:
		print("NO BUILDING ", bname)
		return
	for r in b.get_meta("rooms"):
		if str(r["name"]) == room and int(r["f"]) == f:
			var bb: AABB = r["aabb"]
			var lo := bb.position + Vector3(0.45, 1.65, 0.45)
			var hi := Vector3(bb.end.x - 0.45, bb.position.y + 1.2, bb.end.z - 0.45)
			# start in the corner nearest a door (so the view shows the room as you walk in)
			var doors: Array = r["doors"]
			var corners := [Vector3(lo.x, lo.y, lo.z), Vector3(hi.x, lo.y, lo.z), Vector3(lo.x, lo.y, hi.z), Vector3(hi.x, lo.y, hi.z)]
			var best: Vector3 = corners[0]
			if not doors.is_empty():
				var dmin := INF
				for c in corners:
					var dd: float = Vector2(c.x, c.z).distance_to(Vector2((doors[0] as Vector3).x, (doors[0] as Vector3).z))
					if dd < dmin:
						dmin = dd
						best = c
			var opp := Vector3(bb.position.x + bb.end.x - best.x, bb.position.y + 1.0, bb.position.z + bb.end.z - best.z)
			await _shot(shot, b.global_transform * best, b.global_transform * opp, 80.0)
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
	root.add_child(cam)
	cam.current = true
	var dn = w.get_node_or_null("DayNight")
	if dn != null:
		dn.set("time_hours", 10.5)
		dn.set("paused", true)
	for i in 10:
		await physics_frame
	var env: Environment = dn.env if dn != null else null
	# overview without haze
	if env != null:
		env.fog_enabled = false
	await _top("00_overview", Vector3(0, 0, 0), 980.0, 500.0)
	await _top("01_city_top", Vector3(0, 0, 0), 400.0, 300.0)
	if env != null:
		env.fog_enabled = true
	await _shot("02_aerial_city", Vector3(240, 180, 300), Vector3(0, 0, 0), 60.0)
	await _shot("03_aerial_nw", Vector3(-345, 135, -345), Vector3(-90, 0, -90), 60.0)
	# landmarks
	await _shot("10_police", Vector3(78, 12, 8), Vector3(90, 3, -38))
	await _shot("11_hospital", Vector3(-8, 14, 2), Vector3(-30, 4, 22))
	await _shot("12_hospital_er", Vector3(-2, 6, 42), Vector3(-12, 2, 22))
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
	await _shot("23_downtown", Vector3(58, 7, 58), Vector3(30, 8, 30))
	# street level
	await _shot("30_street_main", Vector3(4.5, 1.7, 55), Vector3(4.5, 1.6, -40))
	await _shot("31_street_cross", Vector3(-52, 1.7, -4), Vector3(40, 1.5, -4))
	await _shot("32_suburb_street", Vector3(-30, 1.7, -200), Vector3(-30, 1.5, -235))
	await _shot("33_suburb_aerial", Vector3(-60, 30, -170), Vector3(-30, 0, -220), 65.0)
	await _shot("34_houses", Vector3(210, 3, -30), Vector3(225, 2, -10))
	await _shot("35_spawn_park", Vector3(-200, 2, 200), Vector3(-220, 1.5, 220))
	# farmland and the map edge
	await _shot("40_farm_aerial", Vector3(-20, 40, -340), Vector3(35, 0, -340), 65.0)
	await _shot("41_farm_ground", Vector3(5, 1.8, -310), Vector3(30, 3, -345))
	await _shot("42_fields", Vector3(225, 25, -330), Vector3(225, 0, -390), 65.0)
	await _shot("43_country_road", Vector3(2, 1.8, 300), Vector3(0, 1.5, 440))
	await _shot("44_map_edge", Vector3(-1.5, 1.8, -425), Vector3(0, 1.5, -470))
	await _shot("45_edge_aerial", Vector3(0, 60, -350), Vector3(0, 0, -450), 65.0)
	await _shot("46_woods", Vector3(-300, 2.0, -300), Vector3(-360, 3, -360))
	# interiors: camera in a room corner (from the building's rooms meta), looking across the room
	await _room("50_apt_corridor", "Apartments", "corridor", 0)
	await _room("51_apt_living", "Apartments", "f1_living", 1)
	await _room("52_apt_kitchen", "Apartments", "b2_kitchen", 2)
	await _room("53_apt_stairs", "Apartments", "stairs", 0)
	await _room("54_police_armory", "PoliceStation", "armory", 0)
	await _room("55_police_cells", "PoliceStation", "cells", 0)
	await _room("56_police_lobby", "PoliceStation", "lobby", 0)
	await _room("57_hospital_ward", "Hospital", "ward_f1", 1)
	await _room("58_hospital_er", "Hospital", "er", 0)
	await _room("59_hospital_pharmacy", "Hospital", "pharmacy", 0)
	await _room("60_hotel_lobby", "Hotel", "lobby", 0)
	await _room("61_hotel_room", "Hotel", "room_f2", 1)
	await _room("62_grocery", "Grocery", "sales", 0)
	await _room("63_warehouse", "Warehouse", "floor", 0)
	await _room("64_church", "Church", "nave", 0)
	await _room("65_diner", "Diner", "front", 0)
	await _room("66_gas_shop", "GasShop", "shop", 0)
	await _room("67_house_living", "House_0", "living", 0)
	await _room("68_farm_kitchen", "Farmhouse", "kitchen", 0)
	await _room("69_barn", "Barn", "barn", 0)
	await _room("70_fire_bay", "FireStation", "bay", 0)
	await _room("71_town_hall_office", "TownHall", "of1", 1)
	quit(0)

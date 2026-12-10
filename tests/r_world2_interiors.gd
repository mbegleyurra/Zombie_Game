extends SceneTree
## Dead Acres 2 furnished interiors IN THE WORLD (needs a renderer: xvfb-run, NOT --headless):
##   xvfb-run -a -s '-screen 0 1280x720x24' godot --path . --script res://tests/r_world2_interiors.gd -- /abs/outdir [only...]
## Loads the baked world2 like the game (world.tscn + world2.tscn, VisRanges on) and renders every landmark room at eye
## level (1.65 m) from just inside its main door ("_a") and from above the furniture near the room centre toward the
## far corner ("_b", 2.3 m), plus an overview.
## Ceiling lights are not baked, so a camera-attached OmniLight stands in for a torch (rooms are otherwise unlit).

var out := "/tmp/w2_interiors"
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


func _save(name: String) -> void:
	for i in 4:
		await process_frame
	root.get_viewport().get_texture().get_image().save_png("%s/%s.png" % [out, name])
	print("SAVED ", name)


func _find(n: Node, name: String, parent_name: String = "") -> Node3D:
	if String(n.name) == name and n.has_meta("rooms") and (parent_name == "" or String(n.get_parent().name).begins_with(parent_name)):
		return n as Node3D
	for c in n.get_children():
		var r := _find(c, name, parent_name)
		if r != null:
			return r
	return null


func _room(shot: String, bname: String, room: String, f: int, parent_name: String = "") -> void:
	if not only.is_empty() and not only.has(shot):
		return
	var b := _find(world, bname, parent_name)
	if b == null:
		print("NO BUILDING ", bname)
		return
	for r in b.get_meta("rooms"):
		if str(r["name"]) != room or int(r["f"]) != f:
			continue
		var bb: AABB = r["aabb"]
		var y := bb.position.y + 1.65
		var ctr := Vector3(bb.get_center().x, y, bb.get_center().z)
		var doors: Array = r["doors"]
		var views: Array = []
		# "a": standing just inside the main door (doors[0]), looking across the room as a player walking in
		if not doors.is_empty():
			var d: Vector3 = doors[0]
			var inward := Vector3.ZERO
			var dl := [absf(d.x - bb.position.x), absf(d.x - bb.end.x), absf(d.z - bb.position.z), absf(d.z - bb.end.z)]
			var m := dl.find(dl.min())
			inward = [Vector3(1, 0, 0), Vector3(-1, 0, 0), Vector3(0, 0, 1), Vector3(0, 0, -1)][m]
			var from := Vector3(d.x, y, d.z) + inward * 0.45
			var far_pt := from + inward * maxf(bb.size.x, bb.size.z)
			var look := Vector3(clampf(far_pt.x, bb.position.x, bb.end.x), y, clampf(far_pt.z, bb.position.z, bb.end.z))
			look = look.lerp(ctr, 0.35) + Vector3(0, -0.6, 0)
			views.append(["a", from, look, 85.0])
		# "b": from the room centre at 2.3 m (above the furniture) toward the main door's opposite corner area
		var tgt := ctr + Vector3(0, -1.6, 0)
		var src := ctr + Vector3(0, 0.65, 0)
		if not doors.is_empty():
			var d2: Vector3 = doors[0]
			src = Vector3(d2.x, y + 0.65, d2.z).lerp(src, 0.8)
			tgt = Vector3(bb.position.x + bb.end.x - d2.x, bb.position.y + 0.3, bb.position.z + bb.end.z - d2.z)
		views.append(["b", src, tgt, 95.0])
		for v in views:
			cam.projection = Camera3D.PROJECTION_PERSPECTIVE
			cam.fov = float(v[3])
			cam.global_position = b.global_transform * (v[1] as Vector3)
			cam.look_at(b.global_transform * (v[2] as Vector3), Vector3.UP)
			await _save("%s_%s" % [shot, v[0]])
		# "t": orthographic plan view from just under the ceiling (the camera's near plane cuts the ceiling away)
		cam.projection = Camera3D.PROJECTION_ORTHOGONAL
		cam.size = maxf(bb.size.z, bb.size.x * 9.0 / 16.0) + 1.0   # KEEP_HEIGHT: size = vertical extent
		var top := Vector3(ctr.x, bb.position.y + minf(bb.size.y - 0.15, 2.7), ctr.z)
		cam.global_position = b.global_transform * top
		cam.global_basis = b.global_transform.basis * Basis.looking_at(Vector3.DOWN, Vector3.FORWARD)
		await _save("%s_t" % shot)
		cam.projection = Camera3D.PROJECTION_PERSPECTIVE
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
	var torch := OmniLight3D.new()
	torch.omni_range = 14.0
	torch.light_energy = 1.4
	torch.position = Vector3(0, 0.3, 0)
	cam.add_child(torch)
	var dn = w.get_node_or_null("DayNight")
	if dn != null:
		dn.set("time_hours", 11.0)
		dn.set("paused", true)
	for i in 10:
		await physics_frame
	if only.is_empty() or only.has("00_overview"):
		torch.visible = false
		var env: Environment = dn.env if dn != null else null
		if env != null:
			env.fog_enabled = false
		cam.projection = Camera3D.PROJECTION_PERSPECTIVE
		cam.fov = 60.0
		cam.global_position = Vector3(160, 120, 200)
		cam.look_at(Vector3.ZERO, Vector3.UP)
		await _save("00_overview")
		if env != null:
			env.fog_enabled = true
		torch.visible = true
	await _room("10_apt_kitchen", "Apartments", "f1_kitchen", 1, "apartments")
	await _room("11_apt_living", "Apartments", "f1_living", 1, "apartments")
	await _room("12_apt_bedroom", "Apartments", "f1_bed", 1, "apartments")
	await _room("13_apt_bath", "Apartments", "f1_bath", 1, "apartments")
	await _room("14_apt_bedroom2", "Apartments", "f1_bed2", 1, "apartments")
	await _room("20_hotel_lobby", "Hotel", "lobby", 0)
	await _room("21_hotel_room", "Hotel", "room_f2", 1)
	await _room("30_police_office", "PoliceStation", "office_w", 0)
	await _room("31_police_cells", "PoliceStation", "cells", 0)
	await _room("32_police_armory", "PoliceStation", "armory", 0)
	await _room("40_hospital_ward", "Hospital", "ward_f1", 1)
	await _room("41_hospital_er", "Hospital", "er", 0)
	await _room("50_warehouse_floor", "Warehouse", "floor", 0)
	await _room("51_grocery", "Grocery", "sales", 0)
	await _room("52_diner", "Diner", "front", 0)
	await _room("53_gas_shop", "GasShop", "shop", 0)
	await _room("60_church_nave", "Church", "nave", 0)
	await _room("61_barn", "Barn", "barn", 0)
	await _room("70_house_living", "House_0", "living", 0)
	await _room("71_house_kitchen", "House_0", "kitchen", 0)
	await _room("72_house_bedroom", "House_0", "bed1", 0)
	await _room("73_house_bath", "House_0", "bath", 0)
	await _room("74_garage", "Garage", "garage", 0)
	await _room("80_fire_bay", "FireStation", "bay", 0)
	# run 4: rooms that were furnished as something else, and the doors that opened onto furniture
	await _room("90_bookstore", "Books", "front", 0)
	await _room("91_bank_hall", "Bank", "front", 0)
	await _room("92_bank_vault", "Bank", "back", 0)
	await _room("93_liquor", "Liquor", "front", 0)
	await _room("94_storeroom_hardware", "Hardware", "back", 0)
	await _room("95_storeroom_books", "Books", "back", 0)
	await _room("96_kiosk", "Concession", "kiosk", 0)
	await _room("97_machine_shed", "MachineShed", "shed", 0)
	await _room("98_trailer_bath", "Trailer_0", "bath", 0)
	await _room("99_fire_office", "FireStation", "office", 0)
	await _room("9a_diner_kitchen", "Diner", "back", 0)
	await _door("9b_gas_front_door", "GasShop", "shop", 0, 0)
	await _door("9c_garage_side_door", "Garage", "garage", 0, 1, "House_31")
	await _door("9d_garage_side_door", "Garage", "garage", 0, 1, "House_50")
	await _door("9e_shed_side_door", "MachineShed", "shed", 0, 2)
	await _door("9f_apt_bedroom2_door", "Apartments", "f1_bed2", 1, 0, "apartments")
	quit(0)


## Eye-level view from 1.6 m outside door `di` of a room straight in through the doorway (what a player walking in sees).
func _door(shot: String, bname: String, room: String, f: int, di: int, parent_name: String = "") -> void:
	if not only.is_empty() and not only.has(shot):
		return
	var b := _find(world, bname, parent_name)
	if b == null:
		print("NO BUILDING ", bname)
		return
	for r in b.get_meta("rooms"):
		if str(r["name"]) != room or int(r["f"]) != f:
			continue
		var bb: AABB = r["aabb"]
		var doors: Array = r["doors"]
		if di >= doors.size():
			break
		var d: Vector3 = doors[di]
		var dl := [absf(d.x - bb.position.x), absf(d.x - bb.end.x), absf(d.z - bb.position.z), absf(d.z - bb.end.z)]
		var m := dl.find(dl.min())
		var inward: Vector3 = [Vector3(1, 0, 0), Vector3(-1, 0, 0), Vector3(0, 0, 1), Vector3(0, 0, -1)][m]
		var y := bb.position.y + 1.65
		var from := Vector3(d.x, y, d.z) - inward * 1.6
		cam.projection = Camera3D.PROJECTION_PERSPECTIVE
		cam.fov = 80.0
		cam.global_position = b.global_transform * from
		cam.look_at(b.global_transform * (from + inward * 4.0 + Vector3(0, -0.45, 0)), Vector3.UP)
		await _save(shot)
		return
	print("NO ROOM ", bname, " ", room)

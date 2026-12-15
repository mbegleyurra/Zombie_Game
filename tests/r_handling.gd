extends SceneTree
## Handling render: hip, mid-recoil, ADS with the barrel off centre (free aim) and the gun pulled back on a wall,
## for the M4, pistol and shotgun. Screen centre marked in magenta; the red cross should sit where the barrel points.
## xvfb-run -a -s '-screen 0 1280x720x24' godot --path . --script res://tests/r_handling.gd -- /abs/out_dir

const MAX_PX := 2.0
var out_dir := "/tmp/ads_render"
var fails := 0


func check(cond: bool, label: String) -> void:
	if cond:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label)


func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	if a.size() > 0:
		out_dir = a[0]
	DirAccess.make_dir_recursive_absolute(out_dir)
	_run.call_deferred()


func _frames(n: int) -> void:
	for _i in range(n):
		await process_frame


func _save(name: String) -> void:
	if DisplayServer.get_name() == "headless":
		return
	await RenderingServer.frame_post_draw
	var img := root.get_viewport().get_texture().get_image()
	var c := img.get_size() / 2
	for d in range(-14, 15):
		if absi(d) < 3:
			continue
		img.set_pixel(c.x + d, c.y, Color(1, 0, 1))
		img.set_pixel(c.x, c.y + d, Color(1, 0, 1))
	img.save_png("%s/%s.png" % [out_dir, name])
	var crop := img.get_region(Rect2i(c - Vector2i(60, 60), Vector2i(120, 120)))
	crop.resize(480, 480, Image.INTERPOLATE_NEAREST)
	crop.save_png("%s/%s_zoom.png" % [out_dir, name])
	print("SAVED %s/%s.png" % [out_dir, name])


func _run() -> void:
	var floor_body := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(400, 1, 400)
	cs.shape = box
	floor_body.add_child(cs)
	floor_body.position = Vector3(0, -0.5, 0)
	root.add_child(floor_body)
	var ground := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(400, 400)
	ground.mesh = pm
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.35, 0.5, 0.25)
	ground.material_override = gm
	root.add_child(ground)
	# target board 25 m down range, so a sight picture has something to sit on
	var board := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(2.0, 2.0, 0.1)
	board.mesh = bm
	var bmat := StandardMaterial3D.new()
	bmat.albedo_color = Color(0.85, 0.82, 0.75)
	board.material_override = bmat
	board.position = Vector3(0, 1.62, -25)
	root.add_child(board)
	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-50, 30, 0)
	root.add_child(light)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.62, 0.72, 0.85)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.62, 0.62, 0.66)
	env.ambient_light_energy = 0.9
	var we := WorldEnvironment.new()
	we.environment = env
	root.add_child(we)
	var player = (load("res://scenes/player/player.tscn") as PackedScene).instantiate()
	player.name = "1"
	player.position = Vector3(0, 0.2, 0)
	root.add_child(player)
	await _frames(20)
	var w: WeaponController = player.weapons
	var args := OS.get_cmdline_user_args()
	var ids := ["m4", "pistol", "shotgun"]
	var wall := StaticBody3D.new()
	var wcs := CollisionShape3D.new()
	var wb := BoxShape3D.new()
	wb.size = Vector3(4, 4, 0.2)
	wcs.shape = wb
	wall.add_child(wcs)
	var wm := MeshInstance3D.new()
	var wbm := BoxMesh.new()
	wbm.size = wb.size
	wm.mesh = wbm
	var wmat := StandardMaterial3D.new()
	wmat.albedo_color = Color(0.6, 0.55, 0.5)
	wm.material_override = wmat
	wall.add_child(wm)
	wall.position = Vector3(0, 1.5, 60)
	root.add_child(wall)
	for id in ids:
		w.give_weapon(id)
	for id in ids:
		var wd: WeaponData = WeaponDB.get_weapon(id)
		w.equip(w.weapon_ids().find(id))
		var guard := 0
		while w.state != WeaponController.State.READY and guard < 600:
			await process_frame
			guard += 1
		player.look_pitch = 0.0
		player.head.rotation_degrees.x = 0.0
		for shot: String in ["hip", "recoil", "ads_freeaim", "wall"]:
			wall.position = Vector3(0, 1.5, player.head.global_position.z - 0.55) if shot == "wall" else Vector3(0, 1.5, 60)
			w.set_process(true)
			await _frames(30)
			w.set_process(false)
			var ads: bool = shot == "ads_freeaim"
			w.aiming = ads
			w._ads = 1.0 if ads else 0.0
			w._sway = Vector2.ZERO
			w._mouse_rel = Vector2.ZERO
			w._kickback = 0.0
			w._breath = Vector2.ZERO
			w._lag = Vector2(1.2, -0.6) if ads else Vector2.ZERO
			w._vm_kick_pos = Vector3.ZERO
			w._vm_kick_rot = Vector3.ZERO
			w._vm_kick_pos_v = Vector3.ZERO
			w._vm_kick_rot_v = Vector3.ZERO
			if shot == "recoil":
				w._kick_visuals(wd, wd.kick_for_shot(0))
				w._update_recoil(0.035, wd)
			for _k in 3:
				w._update_viewmodel(1.0, wd)
			await _frames(3)
			player._crosshair.queue_redraw()
			await _frames(2)
			await _save("%s_%s" % [id, shot])
	print("DONE")
	quit(0)

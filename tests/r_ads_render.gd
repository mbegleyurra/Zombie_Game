extends SceneTree
## Aim-down-sights render + check for every weapon: the gun is held at full ADS and the frame is saved with the screen
## centre marked (thin magenta cross = where every round goes). PASS when the front sight tip (or the optic's reticle
## centre) projects within MAX_PX of the screen centre and the rear sight / eyepiece too (sight line on the view axis).
## Also saves the hip view of each gun. Under xvfb (renders):
## xvfb-run -a -s '-screen 0 1280x720x24' godot --path . --script res://tests/r_ads_render.gd -- /abs/out_dir [ids...]
## Headless it still runs the numeric checks (no PNGs).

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
	var cam: Camera3D = player.camera
	var ids: Array = WeaponDB.ids()
	var args := OS.get_cmdline_user_args()
	if args.size() > 1:
		ids = args.slice(1)
	for id in ids:
		w.give_weapon(str(id))
	for id in ids:
		var sid := str(id)
		var wd: WeaponData = WeaponDB.get_weapon(sid)
		w.equip(w.weapon_ids().find(sid))
		var guard := 0
		while w.state != WeaponController.State.READY and guard < 600:
			await process_frame
			guard += 1
		player.look_pitch = 0.0
		player.head.rotation_degrees.x = 0.0
		w.set_process(false)
		for ads in [false, true]:
			w.aiming = ads
			w._ads = 1.0 if ads else 0.0
			w._time = 0.0
			w._sway = Vector2.ZERO
			w._mouse_rel = Vector2.ZERO
			w._kickback = 0.0
			for _k in 3:
				w._update_viewmodel(1.0, wd)
			await _frames(3)
			if ads:
				var sight: Dictionary = w._gun.get_meta("sight", {})
				check(not sight.is_empty(), "[%s] gun has sight-line data (%s)" % [sid, str(sight.get("kind", "-"))])
				if not sight.is_empty():
					var size := Vector2(1280, 720)
					var ct := cam.global_transform
					for which in ["front", "rear"]:
						var gp: Vector3 = w._gun.global_transform * (sight[which] as Vector3)
						var lp := ct.affine_inverse() * gp
						var depth := -lp.z
						# pixel offset on a 720-line screen at the camera's ADS fov (fov is vertical)
						var px_per := (size.y * 0.5) / tan(deg_to_rad(cam.fov) * 0.5)
						var off := Vector2(lp.x, lp.y) / depth * px_per
						check(depth > cam.near and off.length() <= MAX_PX, "[%s] ADS %s sight on the screen centre (%.2f px off at 720p, %.3f m from the eye)" % [sid, which, off.length(), depth])
			await _save("%s_%s" % [sid, "ads" if ads else "hip"])
			if not ads and DisplayServer.get_name() != "headless" and w._hands != null:
				# close-up of both hands from a second camera beside the gun (the viewmodel lives in the world)
				var hl: Vector3 = (w._hands.get_node("Hand_L") as Node3D).global_position
				var hr: Vector3 = (w._hands.get_node("Hand_R") as Node3D).global_position
				var mid := (hl + hr) * 0.5
				var cam2 := Camera3D.new()
				cam2.fov = 40.0
				cam2.near = 0.01
				root.add_child(cam2)
				var span := maxf(hl.distance_to(hr), 0.15)
				cam2.global_position = mid + cam.global_transform.basis * Vector3(-0.35, 0.25, 0.25).normalized() * span * 1.9
				cam2.look_at(mid, Vector3.UP)
				cam2.current = true
				await _frames(2)
				await _save("%s_hands" % sid)
				cam2.current = false
				cam.current = true
				cam2.queue_free()
				await _frames(1)
		w.set_process(true)
	print("---- r_ads_render: %d FAIL" % fails)
	quit(1 if fails > 0 else 0)

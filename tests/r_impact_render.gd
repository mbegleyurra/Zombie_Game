extends SceneTree
## What a player SEES when shooting: the real game (main.tscn, real HUD crosshair, real recoil, real impact marks) on a
## platform high above the map, a light wall at 5 / 20 / 60 m. For pistol, AK rifle and shotgun, hip and ADS (and third
## person for the pistol and rifle), one trigger pull is fired with the gun's normal spread switched off (shotgun: its
## real pellet spread), then the game runs on for RECOVER_S so recoil settles the way it does in play, and the frame is
## saved. Checks: every impact is within MAX_PX of the screen centre as seen through the camera the shot was taken with,
## and after recoil recovery the red cross is still within MAX_SETTLE_PX of the hole.
## xvfb-run -a -s '-screen 0 1280x720x24' godot --path . --script res://tests/r_impact_render.gd -- /abs/out_dir [filter...]
## (filters: only cases whose "id mode dist" tag contains every filter word, e.g. "pistol" "hip")

const MAX_PX := 1.5
const MAX_SETTLE_PX := 8.0
const RECOVER_S := 0.9
var out_dir := "/tmp/impact_render"
var fails := 0


func check(cond: bool, label: String) -> void:
	print(("PASS  " if cond else "FAIL  ") + label)
	if not cond:
		fails += 1


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out_dir = args[0]
	DirAccess.make_dir_recursive_absolute(out_dir)
	_run.call_deferred()


func _save(name: String) -> void:
	await RenderingServer.frame_post_draw
	var img := root.get_viewport().get_texture().get_image()
	img.save_png("%s/%s.png" % [out_dir, name])
	var c := img.get_size() / 2
	var crop := img.get_region(Rect2i(c - Vector2i(80, 80), Vector2i(160, 160)))
	crop.resize(480, 480, Image.INTERPOLATE_NEAREST)
	crop.save_png("%s/%s_zoom.png" % [out_dir, name])
	print("SAVED %s/%s.png" % [out_dir, name])


func _box(main: Node, size: Vector3, pos: Vector3, color: Color) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.collision_layer = 1
	var cs := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	cs.shape = shape
	body.add_child(cs)
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 1.0
	mi.material_override = mat
	body.add_child(mi)
	main.add_child(body)
	body.global_position = pos
	return body


## Pixel offset of world point `p` from the screen centre through camera transform `ct` with vertical fov `fov`.
func _px(ct: Transform3D, fov: float, p: Vector3) -> Vector2:
	var l := ct.affine_inverse() * p
	return Vector2(l.x, -l.y) / -l.z * (360.0 / tan(deg_to_rad(fov) * 0.5))


func _run() -> void:
	await physics_frame
	var net: Node = root.get_node_or_null("Net")
	net.host_solo(31337)
	var main: Node = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	current_scene = main
	for _i in 60:
		await physics_frame
	var p = net.players.get(1)
	var sp = get_first_node_in_group("spawner")
	if sp != null:
		sp.enabled = false
		sp.kill_all()
	var w: WeaponController = p.weapons
	Bullet.log_impacts = true
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	var base: Vector3 = p.global_position + Vector3(0, 60, 0)
	_box(main, Vector3(6, 1, 6), base + Vector3(0, -0.5, 0), Color(0.4, 0.4, 0.42))
	p.global_position = base + Vector3(0, 0.1, 0)
	p.velocity = Vector3.ZERO
	p.rotation.y = 0.0
	for _i in 30:
		await physics_frame
	var cases := []
	for id in ["pistol", "ak", "shotgun"]:
		for mode in ["hip", "ads", "tp"]:
			if mode == "tp" and id == "shotgun":
				continue
			for dist in [5.0, 20.0, 60.0]:
				cases.append([id, mode, dist])
	var filters: Array = OS.get_cmdline_user_args().slice(1)
	for c in cases:
		var ctag := "%s %s %dm" % [c[0], c[1], int(c[2])]
		var skip := false
		for f in filters:
			if not ctag.contains(str(f)):
				skip = true
		if skip:
			continue
		var id: String = c[0]
		var mode: String = c[1]
		var dist: float = c[2]
		p.give_weapon(id)
		w.equip(w._find_slot(id))
		p.set_third_person(mode == "tp")
		if mode == "ads":
			Input.action_press("aim")
		else:
			Input.action_release("aim")
		for _i in 40:
			await physics_frame
		var wd := w.weapon_data()
		var keep := [wd.spread_deg, wd.move_spread_deg]
		if wd.pellets <= 1:
			wd.spread_deg = 0.0
		wd.move_spread_deg = 0.0
		p.rotation.y = 0.0
		p.look_pitch = 0.0
		p.head.rotation_degrees.x = 0.0
		w._recoil_target = Vector2.ZERO
		w._recoil_cur = Vector2.ZERO
		var eye: Vector3 = p.camera.global_position
		var wall := _box(main, Vector3(30, 20, 0.3), Vector3(eye.x, eye.y, eye.z - dist - 0.15), Color(0.55, 0.54, 0.5))
		for _i in 12:
			await physics_frame
		Bullet.impact_log.clear()
		w.slots[w.current_slot]["chambered"] = true
		w.slots[w.current_slot]["mag"] = wd.mag_size
		w.state = WeaponController.State.READY
		w._cooldown = 0.0
		var shot_ct: Transform3D = w.view_transform()
		var shot_cam: Camera3D = p._tp_camera if mode == "tp" else p.camera
		var shot_fov: float = shot_cam.fov
		w._try_fire(wd)
		var t0 := Time.get_ticks_msec()
		while Bullet.impact_log.size() < wd.pellets and Time.get_ticks_msec() - t0 < 3000:
			await physics_frame
		# let recoil kick and recover in game time, as in play
		var steps := int(RECOVER_S * Engine.physics_ticks_per_second)
		for _i in steps:
			await physics_frame
		var worst := 0.0
		for ip in Bullet.impact_log:
			worst = maxf(worst, _px(shot_ct, shot_fov, ip).length())
		var tag := "%s %s %dm" % [id, mode, int(dist)]
		print("INFO  [%s] impacts %s, eye %s" % [tag, str(Bullet.impact_log), str(eye)])
		if wd.pellets <= 1:
			check(Bullet.impact_log.size() == 1 and worst <= MAX_PX, "[%s] the round hits the crosshair centre it was aimed with (%.2f px off)" % [tag, worst])
			var now_cam: Camera3D = p._tp_camera if mode == "tp" else p.camera
			var settle := _px(now_cam.global_transform, now_cam.fov, Bullet.impact_log[0]).length() if Bullet.impact_log.size() > 0 else 999.0
			check(settle <= MAX_SETTLE_PX, "[%s] after %.1f s of recoil recovery the red cross is back on the hole (%.1f px)" % [tag, RECOVER_S, settle])
		else:
			var r: float = p._crosshair.cone_to_pixels(w.current_spread_deg(), shot_cam, Vector2(1280, 720))
			check(Bullet.impact_log.size() == wd.pellets and worst <= r + MAX_PX, "[%s] all %d pellets inside the drawn spread (worst %.1f px, ring %.1f px)" % [tag, Bullet.impact_log.size(), worst, r])
		await _save("%s_%s_%dm" % [id, mode, int(dist)])
		wd.spread_deg = keep[0]
		wd.move_spread_deg = keep[1]
		wall.queue_free()
		for _i in 5:
			await physics_frame
	Input.action_release("aim")
	print("---- r_impact_render: %d FAIL" % fails)
	quit(1 if fails > 0 else 0)

extends SceneTree
## Third-person look: the real game, over-the-shoulder camera, pistol and AK. Saves an idle frame and the frame right
## after a shot (muzzle flash + tracer leaving the body's gun), plus a 3x crop round the crosshair. Prints where the
## body sits on screen relative to the crosshair (it must stand clear of it).
## xvfb-run -a -s '-screen 0 1280x720x24' godot --path . --script res://tests/r_thirdperson_render.gd -- /abs/out_dir

var out_dir := "/tmp/tp_render"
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
	print("SAVED %s/%s.png" % [out_dir, name])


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
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	p.set_third_person(true)
	for id in ["pistol", "smg", "m4", "shotgun"]:
		p.give_weapon(id)
		w.equip(w._find_slot(id))
		p.look_pitch = -3.0
		p.head.rotation_degrees.x = -3.0
		for _i in 50:
			await physics_frame
		var cam: Camera3D = p._tp_camera
		# body on screen: project the model's head and chest; the crosshair (screen centre) must be clear of them
		var head: Vector3 = p.head.global_position
		var chest: Vector3 = p.global_position + Vector3(0, 1.1, 0)
		var hp := cam.unproject_position(head)
		var cp := cam.unproject_position(chest)
		var vs := Vector2(root.get_viewport().get_visible_rect().size)
		var hp7 := hp * 720.0 / vs.y
		var cp7 := cp * 720.0 / vs.y
		print("INFO  [%s] head at %s, chest at %s (720p px), crosshair at %s" % [id, str(hp7), str(cp7), str(Vector2(640, 360))])
		check(640.0 - hp7.x > 110.0, "[%s] the body stands left of the crosshair (head %.0f px left of it)" % [id, 640.0 - hp7.x])
		await _save("tp_%s_idle" % id)
		var wd := w.weapon_data()
		w.slots[w.current_slot]["chambered"] = true
		w.state = WeaponController.State.READY
		w._cooldown = 0.0
		w._try_fire(wd)
		await process_frame
		await process_frame
		await _save("tp_%s_fire" % id)
		for _i in 30:
			await physics_frame
	print("---- r_thirdperson_render: %d FAIL" % fails)
	quit(1 if fails > 0 else 0)

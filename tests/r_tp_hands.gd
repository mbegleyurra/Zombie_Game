extends SceneTree
## Third-person avatar holding each of the 4 guns, seen from the front-right and the side (an extra camera, the
## player's own third-person view stays active for the body). Checks the gun's grip sits in the right fist.
## xvfb-run -a -s '-screen 0 1280x720x24' godot --path . --script res://tests/r_tp_hands.gd -- /abs/out_dir

var out_dir := "/tmp/tp_hands"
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
	net.host_solo(31338)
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
	p.set_third_person(true)
	var cam := Camera3D.new()
	cam.fov = 40.0
	main.add_child(cam)
	for id in ["pistol", "smg", "m4", "shotgun"]:
		w.equip(w._find_slot(id))
		p.look_pitch = 0.0
		p.head.rotation_degrees.x = 0.0
		for _i in 50:
			await physics_frame
		var g: Node3D = p._avatar_gun
		var fwd: Vector3 = -p.camera.global_basis.z
		fwd.y = 0.0
		fwd = fwd.normalized()
		var right: Vector3 = fwd.cross(Vector3.UP).normalized()
		if w._vm != null:
			w._vm.visible = false   # the first-person viewmodel would show in the extra camera
		var chest: Vector3 = p.global_position + Vector3(0, 1.0, 0)
		cam.current = true
		cam.global_position = chest + fwd * 4.0 + right * 2.2 + Vector3(0, 0.3, 0)
		cam.look_at(chest, Vector3.UP)
		await process_frame
		await _save("tp_hands_%s_front" % id)
		cam.global_position = chest + right * 4.5 + fwd * 0.6 + Vector3(0, 0.1, 0)
		cam.look_at(chest, Vector3.UP)
		await process_frame
		await _save("tp_hands_%s_side" % id)
		var pm = p._model
		if g != null and pm != null:
			var sk: Skeleton3D = pm._skel
			var ag: Transform3D = sk.get_bone_global_pose(pm._arm_r)
			var fist: Vector3 = sk.global_transform * (ag.origin + ag.basis.orthonormalized() * (Vector3.LEFT * PlayerModel.FIST_REACH))
			var grip: Vector3 = g.global_transform * Vector3(0, GunMesh.GRIP_Y, GunMesh.GRIP_Z)
			if OS.has_environment("TP_MARK"):
				var mk := MeshInstance3D.new()
				var sm := SphereMesh.new()
				sm.radius = 0.03
				sm.height = 0.06
				mk.mesh = sm
				var mm := StandardMaterial3D.new()
				mm.albedo_color = Color(1, 0, 1)
				mm.no_depth_test = true
				mm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
				mk.material_override = mm
				main.add_child(mk)
				mk.global_position = fist
				var sh := sk.global_transform * sk.get_bone_global_pose(pm._arm_r).origin
				var mk2 := mk.duplicate() as MeshInstance3D
				main.add_child(mk2)
				mk2.global_position = sh
				cam.current = true
				cam.global_position = chest + right * 4.5 + fwd * 0.6 + Vector3(0, 0.1, 0)
				cam.look_at(chest, Vector3.UP)
				await process_frame
				await _save("tp_mark_%s" % id)
				mk.queue_free()
				mk2.queue_free()
			if fist != Vector3.ZERO:
				print("INFO  [%s] grip %.3f m from the right fist" % [id, grip.distance_to(fist)])
				check(grip.distance_to(fist) < 0.08, "[%s] gun grip in the right fist (%.3f m)" % [id, grip.distance_to(fist)])
		p._tp_camera.current = true
		if w._vm != null:
			w._vm.visible = true
	print("---- r_tp_hands: %d FAIL" % fails)
	quit(1 if fails > 0 else 0)

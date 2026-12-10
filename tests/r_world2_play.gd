extends SceneTree
## Dead Acres 2 (world2) in the real game: the spawn view with HUD + gun, then a pack of zombies (walker, runner,
## bloater, brute) chasing the player, seen from the player's eye and from the side over ~1.5 s.
## xvfb-run -a -s '-screen 0 1280x720x24' godot --path . --script res://tests/r_world2_play.gd -- /abs/out_dir

var out_dir := "/tmp/w2_play"


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out_dir = args[0]
	DirAccess.make_dir_recursive_absolute(out_dir)
	_run.call_deferred()


func _save(name: String) -> void:
	await RenderingServer.frame_post_draw
	root.get_viewport().get_texture().get_image().save_png("%s/%s.png" % [out_dir, name])
	print("SAVED %s/%s.png" % [out_dir, name])


func _pf(n: int) -> void:
	for _i in n:
		await physics_frame


func _run() -> void:
	await physics_frame
	var net: Node = root.get_node_or_null("Net")
	net.world_id = 2
	net.host_solo(31339)
	var main: Node = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	current_scene = main
	await _pf(180)
	var p = net.players.get(1)
	var sp = get_first_node_in_group("spawner")
	if sp != null:
		sp.enabled = false
		sp.kill_all()
	var w: WeaponController = p.weapons
	w.equip(w._find_slot("m4"))
	await _pf(90)
	await _save("w2_spawn_hud_m4")
	# zombies chasing from ~14 m ahead
	var fwd: Vector3 = -p.camera.global_basis.z
	fwd.y = 0.0
	fwd = fwd.normalized()
	var right := fwd.cross(Vector3.UP).normalized()
	var zs: Array = []
	var kinds := [Zombie.KIND_WALKER, Zombie.KIND_RUNNER, Zombie.KIND_WALKER, Zombie.KIND_BLOATER, Zombie.KIND_BRUTE, Zombie.KIND_WALKER]
	for i in kinds.size():
		var pos: Vector3 = p.global_position + fwd * (13.0 + (i % 3) * 3.0) + right * ((i - 2.5) * 1.6) + Vector3(0, 0.5, 0)
		var z: Zombie = sp.spawn_zombie_at(pos, false, kinds[i])
		if z != null:
			z.variant_seed = i * 3 + 1
			zs.append(z)
	await _pf(10)
	for z in zs:
		(z as Zombie).alert_to(p)
	p.set_physics_process(false)   # the player stands still; zombies come to it
	await _pf(40)
	for k in 3:
		p.health = 100.0
		await _save("w2_zombies_chase_eye_%d" % k)
		await _pf(18)
	var cam := Camera3D.new()
	main.add_child(cam)
	cam.current = true
	var mid: Vector3 = p.global_position + fwd * 6.0
	for k in 3:
		p.health = 100.0
		cam.global_position = mid + right * 9.0 + Vector3(0, 1.6, 0)
		cam.look_at(mid + Vector3(0, 0.9, 0), Vector3.UP)
		await _save("w2_zombies_chase_side_%d" % k)
		await _pf(15)
	quit(0)

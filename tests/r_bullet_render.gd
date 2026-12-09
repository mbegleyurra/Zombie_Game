extends SceneTree
## Renders first-person frames right after a shot (tracer leaving the barrel, flash, smoke, brass) for a few guns.
## Needs a real renderer: xvfb-run -a -s '-screen 0 1280x720x24' godot --path . --script res://tests/r_bullet_render.gd -- /abs/out_dir [weapon ids...]

var out_dir := "/tmp/bullet_render"
var ids: Array = ["pistol", "ak", "m4", "shotgun", "hunting"]


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out_dir = args[0]
	if args.size() > 1:
		ids = args.slice(1)
	DirAccess.make_dir_recursive_absolute(out_dir)
	_run.call_deferred()


## Software GL under xvfb renders a frame in 100+ ms; scale game time so each rendered frame advances
## about 1/60 s, as on real hardware (otherwise flash and tracer live and die between two renders).
func _calibrate() -> void:
	Engine.time_scale = 1.0
	var t0 := Time.get_ticks_usec()
	for _i in 10:
		await RenderingServer.frame_post_draw
	var frame := float(Time.get_ticks_usec() - t0) / 10.0 / 1e6
	Engine.time_scale = clampf((1.0 / 60.0) / maxf(frame, 0.001), 0.02, 1.0)
	print("frame %.3f s -> time_scale %.3f" % [frame, Engine.time_scale])


func _debug() -> void:
	for n in (current_scene.get_children() as Array):
		if n is Bullet:
			print("  bullet t=%.4f vis_t=%.4f end=%.4f drawn=%d vis=%s" % [n._t, n._vis_t, n._end_t, n._drawn, n._streak.visible])


func _save(name: String) -> void:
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
	p.look_pitch = -2.0
	p.head.rotation_degrees.x = p.look_pitch
	for id in ids:
		p.give_weapon(id)
		w.equip(w._find_slot(id))
		for _i in 40:
			await process_frame
		var wd := w.weapon_data()
		wd.spread_deg = 0.0
		wd.move_spread_deg = 0.0
		await _calibrate()
		await RenderingServer.frame_post_draw
		_save("%s_0_before" % id)
		w._cooldown = 0.0
		w._try_fire(wd)
		for f in range(1, 4):
			await RenderingServer.frame_post_draw
			_save("%s_%d_after" % [id, f])
			_debug()
		for _i in 6:
			await process_frame
		await RenderingServer.frame_post_draw
		_save("%s_9_after" % id)
		for _i in 20:
			await process_frame
		await RenderingServer.frame_post_draw
		_save("%s_29_after" % id)
		Engine.time_scale = 1.0
	# third person: the tracer, flash and brass come from the gun in the body's hands
	if p.has_method("set_third_person"):
		p.set_third_person(true)
		for _i in 30:
			await process_frame
		var wd3 := w.weapon_data()
		await _calibrate()
		w._cooldown = 0.0
		w._try_fire(wd3)
		for f in range(1, 3):
			await RenderingServer.frame_post_draw
			_save("tp_%s_%d_after" % [wd3.id, f])
			_debug()
		Engine.time_scale = 1.0
	quit(0)

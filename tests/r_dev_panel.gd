extends SceneTree
## Screenshots of developer mode (needs a real renderer: run under xvfb-run, NOT --headless).
## xvfb-run -a -s '-screen 0 1280x720x24' godot --path . --script res://tests/r_dev_panel.gd -- /abs/out_dir

var out_dir := "/tmp/dev_panel_render"


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out_dir = args[0]
	DirAccess.make_dir_recursive_absolute(out_dir)
	_run.call_deferred()


func _save(name: String) -> void:
	for _i in 8:
		await process_frame
	var img := root.get_viewport().get_texture().get_image()
	img.save_png("%s/%s.png" % [out_dir, name])
	print("SAVED ", out_dir, "/", name, ".png ", img.get_size())


func _run() -> void:
	await physics_frame
	var net: Node = root.get_node_or_null("Net")
	var dev: Node = root.get_node_or_null("DevMode")
	net.host_solo(31337)
	var main: Node = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	current_scene = main
	for _i in 60:
		await physics_frame
	var sp = get_first_node_in_group("spawner")
	sp.enabled = false
	sp.kill_all()
	dev.set_enabled(true)
	dev.set_god(true)
	dev.set_infinite_ammo(true)
	dev.set_overlay(true)
	dev.spawn_zombies(2)
	await _save("dev_hud_tag")
	dev.open_panel(true)
	await _save("dev_panel_open")
	dev.open_panel(false)
	dev.set_collision_debug(true)
	dev.spawn_car("police")
	for _i in 30:
		await physics_frame
	await _save("dev_collision_car")
	quit(0)

extends SceneTree
## Renders the parked-car spots the tester flagged, with the game HUD on (host_solo + main.tscn). Needs a real
## renderer:  xvfb-run -a -s '-screen 0 1280x720x24' godot --path . --script res://tests/r_car_spots.gd -- /abs/out_dir
## Shots: police lot (top + low), church car spot (top + low), hospital ambulance bay (top + low).

var out_dir := "/tmp/car_spots"


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out_dir = args[0]
	DirAccess.make_dir_recursive_absolute(out_dir)
	_run.call_deferred()


func _shot(name: String, cam: Camera3D, pos: Vector3, look: Vector3) -> void:
	cam.global_position = pos
	if absf((look - pos).normalized().y) > 0.99:
		cam.look_at(look, Vector3.FORWARD)
	else:
		cam.look_at(look, Vector3.UP)
	for _i in 8:
		await process_frame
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
	for _i in 150:
		await physics_frame
	var sp = get_first_node_in_group("spawner")
	if sp != null:
		sp.set("enabled", false)
		if sp.has_method("kill_all"):
			sp.kill_all()
	var cam := Camera3D.new()
	cam.fov = 60
	root.add_child(cam)
	cam.current = true
	for c in get_nodes_in_group("vehicles"):
		if str(c.name) in ["Car_10", "Car_11", "Car_12", "Car_13", "Car_22", "Car_38"]:
			print("CAR %s %s at %s yaw %.0f" % [c.name, c.kind, c.global_position, rad_to_deg(c.global_rotation.y)])
	# police station root (46, 2, -90); church (134, 2, -96); hospital (90, 2, -90)
	await _shot("police_top", cam, Vector3(46, 40, -78), Vector3(46, 2, -78.01))
	await _shot("police_low", cam, Vector3(46, 7, -60), Vector3(46, 2, -80))
	await _shot("church_top", cam, Vector3(140, 45, -100), Vector3(140, 2, -100.01))
	await _shot("church_low", cam, Vector3(160, 7, -96), Vector3(140, 2, -100))
	await _shot("hospital_top", cam, Vector3(92, 45, -82), Vector3(92, 2, -82.01))
	await _shot("hospital_low", cam, Vector3(110, 7, -70), Vector3(95, 2, -78))
	await _shot("hospital_front", cam, Vector3(90, 5, -56), Vector3(90, 2.5, -80))
	await _shot("church_road", cam, Vector3(157, 4, -82), Vector3(155, 2, -100))
	quit()

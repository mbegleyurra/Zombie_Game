extends SceneTree
## Free look from the driver's seat. Needs a real renderer (xvfb-run, not --headless):
##   xvfb-run -a -s '-screen 0 1280x720x24' godot --path . --script res://tests/r_vehicle_look.gd -- /abs/out_dir
## Enters a police car on the baked map and saves: chase view straight / looking left / looking right-back, and the
## cockpit view straight / looking out of the side window. The mouse look goes through Player._look_motion.

var out_dir := "/tmp/vehicle_look"


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out_dir = args[0]
	DirAccess.make_dir_recursive_absolute(out_dir)
	_run.call_deferred()


func _shot(name: String) -> void:
	for _i in 10:
		await process_frame
	var img := root.get_viewport().get_texture().get_image()
	img.save_png("%s/%s.png" % [out_dir, name])
	print("SAVED %s/%s.png" % [out_dir, name])


func _look(player: Node, px: Vector2) -> void:
	# split into small steps like real mouse motion
	for i in 10:
		player.call("_look_motion", px / 10.0)


func _run() -> void:
	var w: Node3D = (load("res://scenes/world/world_baked.tscn") as PackedScene).instantiate()
	root.add_child(w)
	for _i in 150:
		await physics_frame
	var car: Node = null
	for c in get_nodes_in_group("vehicles"):
		if str(c.get("kind")) == "police":
			car = c
			break
	var player = (load("res://scenes/player/player.tscn") as PackedScene).instantiate()
	player.name = "1"
	w.add_child(player)
	player.global_position = car.global_position + car.global_transform.basis.x * 2.5 + Vector3.UP * 0.5
	await physics_frame
	car.interact(player)
	for _i in 30:
		await physics_frame
	var deg := 1.0 / rad_to_deg(player.mouse_sensitivity)   # pixels per degree
	await _shot("chase_straight")
	_look(player, Vector2(-90.0 * deg, 0.0))
	await _shot("chase_look_left90")
	_look(player, Vector2(220.0 * deg, 8.0 * deg))
	await _shot("chase_look_right130")
	car.call("recenter_look")
	for _i in 60:
		await process_frame
	car.call("toggle_view")
	await _shot("cockpit_straight")
	_look(player, Vector2(-95.0 * deg, -5.0 * deg))
	await _shot("cockpit_look_left_window")
	_look(player, Vector2(190.0 * deg, 0.0))
	await _shot("cockpit_look_right_window")
	print("CAR ", car.name, " at ", car.global_position, " look_yaw ", rad_to_deg(car.look_yaw))
	car.call("toggle_view")
	quit()

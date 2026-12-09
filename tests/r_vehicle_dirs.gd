extends SceneTree
## Proof frames for the control directions, with the game HUD (host_solo + main.tscn). Needs a real renderer:
##   xvfb-run -a -s '-screen 0 1280x720x24' godot --path . --script res://tests/r_vehicle_dirs.gd -- /abs/out_dir
## Mouse look: real InputEventMouseMotion events (Input.parse_input_event) in the chase and cockpit views: right, then
## up. Steering: a top-down frame of the car with A held (wheels must point to the car's LEFT) and one with D held.

var out_dir := "/tmp/vehicle_dirs"
var car: Node


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out_dir = args[0]
	DirAccess.make_dir_recursive_absolute(out_dir)
	_run.call_deferred()


func _shot(name: String) -> void:
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	root.get_viewport().get_texture().get_image().save_png("%s/%s.png" % [out_dir, name])
	print("SAVED %s/%s.png  look_yaw %.1f pitch %.1f steering %.2f" % [out_dir, name, rad_to_deg(car.look_yaw),
		rad_to_deg(car.look_pitch), car.steering])


func _mouse(rel: Vector2) -> void:
	for i in 10:
		var e := InputEventMouseMotion.new()
		e.relative = rel / 10.0
		e.position = Vector2(640, 360)
		Input.parse_input_event(e)
		await process_frame
	for _i in 5:
		await process_frame


func _key(k: Key, down: bool) -> void:
	var e := InputEventKey.new()
	e.physical_keycode = k
	e.keycode = k
	e.pressed = down
	Input.parse_input_event(e)


func _run() -> void:
	await physics_frame
	var net: Node = root.get_node_or_null("Net")
	net.host_solo(31337)
	var main: Node = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	current_scene = main
	for _i in 120:
		await physics_frame
	var sp = get_first_node_in_group("spawner")
	if sp != null:
		sp.set("enabled", false)
		if sp.has_method("kill_all"):
			sp.kill_all()
	var player = net.players.get(1)
	for c in get_nodes_in_group("vehicles"):
		if str(c.name) == "Car_45":   # sports sedan in the open near the start
			car = c
	if car == null:
		car = get_first_node_in_group("vehicles")
	player.global_position = car.global_position + car.global_transform.basis.x * 2.5 + Vector3.UP * 0.5
	await physics_frame
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	car.interact(player)
	for _i in 30:
		await physics_frame
	print("MOUSE mode captured: ", Input.mouse_mode == Input.MOUSE_MODE_CAPTURED, "  car ", car.name, " ", car.kind)
	await _shot("look_chase_0_straight")
	await _mouse(Vector2(300, 0))
	await _shot("look_chase_1_mouse_right")
	await _mouse(Vector2(0, -200))
	await _shot("look_chase_2_mouse_up")
	car.call("recenter_look")
	for _i in 40:
		await process_frame
	car.call("toggle_view")
	await _shot("look_cockpit_0_straight")
	await _mouse(Vector2(300, 0))
	await _shot("look_cockpit_1_mouse_right")
	await _mouse(Vector2(0, -200))
	await _shot("look_cockpit_2_mouse_up")
	car.call("recenter_look")
	car.call("toggle_view")
	# top-down steering frames (a spare camera straight above, car nose to the top of the image)
	var cam := Camera3D.new()
	root.add_child(cam)
	var nose: Vector3 = -car.global_transform.basis.z
	cam.global_position = car.global_position + Vector3.UP * 9.0
	cam.look_at(car.global_position, Vector3(nose.x, 0.0, nose.z).normalized())
	cam.fov = 40.0
	cam.current = true
	_key(KEY_A, true)
	for _i in 30:
		await physics_frame
	await _shot("steer_top_A_held")
	_key(KEY_A, false)
	_key(KEY_D, true)
	for _i in 30:
		await physics_frame
	await _shot("steer_top_D_held")
	# same with the body hidden (wheels only), so the wheel angles are plain to see from above
	var hidden: Array = []
	for mi in car.find_children("*", "MeshInstance3D", true, false):
		if not str(mi.name).begins_with("wheel") and (mi as MeshInstance3D).visible:
			(mi as MeshInstance3D).visible = false
			hidden.append(mi)
	await _shot("steer_top_D_held_wheels_only")
	_key(KEY_D, false)
	_key(KEY_A, true)
	for _i in 30:
		await physics_frame
	await _shot("steer_top_A_held_wheels_only")
	_key(KEY_A, false)
	for mi in hidden:
		(mi as MeshInstance3D).visible = true
	quit()

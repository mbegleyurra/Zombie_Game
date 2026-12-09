extends SceneTree
## Driving HUD + free look + cockpit renders WITH the game HUD (Net.host_solo + main.tscn, so the Hud autoload's
## vitals are on screen). Needs a real renderer:
##   xvfb-run -a -s '-screen 0 1280x720x24' godot --path . --script res://tests/r_vehicle_hud.gd -- /abs/out_dir
## A police car is put on the longest straight road and driven flat out with a lane-keeping steer (looped back to
## the start of the straight at its end, speed kept). Shots: chase with
## the control hints (fresh), chase at speed (hints faded), cockpit at speed, cockpit looking out of the left window
## right away and after holding it 5 s, chase looking right held 5 s, after C (recentre), parked.

var out_dir := "/tmp/vehicle_hud"
var car: Node
var seg_a: Vector2
var seg_dir: Vector2
var seg_len: float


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
	print("SAVED %s/%s.png  speed %d km/h  look_yaw %.1f deg  first_person %s" % [out_dir, name,
		int(absf(car.forward_speed()) * 3.6), rad_to_deg(car.look_yaw), car.first_person])


## Physics frames with a lane-keeping steer along the chosen road; throttle `thr` (brakes near the segment end).
func _drive(frames: int, thr: float) -> void:
	for _i in frames:
		var p2 := Vector2(car.global_position.x, car.global_position.z)
		var along := (p2 - seg_a).dot(seg_dir)
		var lateral := seg_dir.cross(p2 - seg_a)
		var nose: Vector3 = -car.global_transform.basis.z
		car.steer_in = clampf(lateral * 0.15 + seg_dir.angle_to(Vector2(nose.x, nose.z)) * 2.0, -1.0, 1.0)
		car.throttle_in = thr
		if along > seg_len - 30.0:
			# end of the straight: put the car back at its start, speed kept (keeps it at speed for the shots)
			var s0 := seg_a + seg_dir * 10.0 + Vector2(-seg_dir.y, seg_dir.x) * lateral
			var t = current_scene.world.terrain
			car.global_position = Vector3(s0.x, t.height_at(s0.x, s0.y) + (car.global_position.y - t.height_at(p2.x, p2.y)), s0.y)
		await physics_frame


func _look(player: Node, deg: Vector2) -> void:
	var px := 1.0 / rad_to_deg(player.mouse_sensitivity)   # pixels per degree
	for i in 10:
		player.call("_look_motion", deg * px / 10.0)
		await process_frame


func _run() -> void:
	await physics_frame
	var net: Node = root.get_node_or_null("Net")
	net.host_solo(31337)
	var main: Node = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	current_scene = main
	for _i in 60:
		await physics_frame
	var sp = get_first_node_in_group("spawner")
	if sp != null:
		sp.set("enabled", false)
		if sp.has_method("kill_all"):
			sp.kill_all()
	var player = net.players.get(1)
	var t = main.world.terrain
	var segs: Array = []
	for i in t.road_a.size():
		segs.append([t.road_a[i], t.road_b[i]])
	segs.sort_custom(func(x, y): return (x[0] as Vector2).distance_to(x[1]) > (y[0] as Vector2).distance_to(y[1]))
	seg_a = segs[0][0]
	seg_dir = ((segs[0][1] as Vector2) - seg_a).normalized()
	seg_len = seg_a.distance_to(segs[0][1])
	for c in get_nodes_in_group("vehicles"):
		if str(c.get("kind")) == "police":
			car = c
			break
	var s0 := seg_a + seg_dir * 10.0
	car.global_transform = Transform3D(Basis(Vector3.UP, atan2(-seg_dir.x, -seg_dir.y)), Vector3(s0.x, t.height_at(s0.x, s0.y) + 1.0, s0.y))
	car.linear_velocity = Vector3.ZERO
	for _i in 90:
		await physics_frame
	player.global_position = car.global_position + car.global_transform.basis.x * 2.5 + Vector3.UP * 0.5
	await physics_frame
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	car.interact(player)
	await physics_frame
	car.scripted = true
	print("ROAD segment %.0f m from %s, car %s %s" % [seg_len, seg_a, car.name, car.kind])
	await _drive(150, 1.0)
	await _shot("1_chase_hints")          # 2.5 s in: control hints still up
	await _drive(330, 1.0)
	await _shot("2_chase_speed")          # 8 s in: hints faded, speedometer only
	car.call("toggle_view")
	await _drive(20, 1.0)
	await _shot("3_cockpit_speed")
	await _look(player, Vector2(-90.0, -4.0))
	await _drive(5, 0.6)
	await _shot("4_cockpit_look_left_t0")
	await _drive(300, 0.6)                # hold the look 5 s, no mouse input
	await _shot("5_cockpit_look_left_t5")
	car.call("toggle_view")
	await _drive(5, 0.6)
	await _look(player, Vector2(190.0, 4.0))
	await _drive(5, 0.6)
	await _shot("6_chase_look_right_t0")
	await _drive(300, 0.6)
	await _shot("7_chase_look_right_t5")
	car.call("recenter_look")
	await _drive(30, 0.6)
	await _shot("8_chase_after_recentre")
	await _drive(270, -1.0)               # brake to a stop on the road (lane keeping on)
	car.throttle_in = 0.0
	car.handbrake_in = 1.0
	for _i in 60:
		await physics_frame
	await _shot("9_parked_chase")
	quit()

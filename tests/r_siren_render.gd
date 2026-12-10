extends SceneTree
## Police siren at night WITH the HUD (Net.host_solo + main.tscn, 23:00): a police car on the longest straight road,
## the player gets in, presses the siren key (Q -> toggle_siren) and the chase view is saved over a flash cycle (hints
## show "Q  Siren off"), then the player gets out (siren stays on) and looks at the car from the roadside on foot.
## An ambulance with its siren on is parked behind for comparison.
##   xvfb-run -a -s '-screen 0 1280x720x24' godot --path . --script res://tests/r_siren_render.gd -- /abs/out_dir

const Siren := preload("res://scripts/vehicles/siren.gd")
var out_dir := "/tmp/siren_render"
var car: Node


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out_dir = args[0]
	DirAccess.make_dir_recursive_absolute(out_dir)
	_run.call_deferred()


func _save(name: String) -> void:
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	root.get_viewport().get_texture().get_image().save_png("%s/%s.png" % [out_dir, name])
	var s = car.siren
	car.siren.set_process(true)
	print("SAVED %s/%s.png  siren_on %s  L %.1f R %.1f" % [out_dir, name, car.siren_on, s.lights[0].light_energy, s.lights[1].light_energy])


## Waits until the siren's left (side 0) or right (side 1) light is at full flash.
## The flash is ~75 ms and llvmpipe frames are slower than that, so the siren is held (process off) at that moment
## for the save and released by _release().
func _wait_flash(side: int) -> void:
	car.siren.set_process(true)
	for _i in 400:
		await process_frame
		if car.siren.lights[side].light_energy > 3.0 and car.siren.lights[1 - side].light_energy < 0.5:
			car.siren.set_process(false)
			return
	print("WARN no flash caught for side %d" % side)


func _run() -> void:
	await physics_frame
	var net: Node = root.get_node_or_null("Net")
	net.host_solo(31345)
	var main: Node = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	current_scene = main
	for _i in 60:
		await physics_frame
	var dn = main.world.day_night
	dn.set_time(23.0)
	dn.paused = true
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
	var seg_a: Vector2 = segs[0][0]
	var seg_dir: Vector2 = ((segs[0][1] as Vector2) - seg_a).normalized()
	var amb: Node = null
	var fire: Node = null
	for c in get_nodes_in_group("vehicles"):
		if str(c.get("kind")) == "police" and car == null:
			car = c
		elif str(c.get("kind")) == "ambulance" and amb == null:
			amb = c
		elif str(c.get("kind")) == "firetruck" and fire == null:
			fire = c
	if fire == null and amb != null:   # the map has no fire truck: bring one for the comparison shot
		fire = (load("res://scripts/vehicles/vehicle.gd") as GDScript).new()
		fire.name = "RenderFiretruck"
		fire.kind = "firetruck"
		amb.get_parent().add_child(fire)
	var yaw := atan2(-seg_dir.x, -seg_dir.y)
	var s0 := seg_a + seg_dir * 40.0
	car.global_transform = Transform3D(Basis(Vector3.UP, yaw), Vector3(s0.x, t.height_at(s0.x, s0.y) + 1.0, s0.y))
	car.linear_velocity = Vector3.ZERO
	if amb != null:
		var s1 := seg_a + seg_dir * 30.0 + Vector2(-seg_dir.y, seg_dir.x) * 3.5
		amb.global_transform = Transform3D(Basis(Vector3.UP, yaw), Vector3(s1.x, t.height_at(s1.x, s1.y) + 1.0, s1.y))
		amb.linear_velocity = Vector3.ZERO
	if fire != null:
		var s2 := seg_a + seg_dir * 16.0 - Vector2(-seg_dir.y, seg_dir.x) * 4.0
		fire.global_transform = Transform3D(Basis(Vector3.UP, yaw), Vector3(s2.x, t.height_at(s2.x, s2.y) + 1.0, s2.y))
		fire.linear_velocity = Vector3.ZERO
	for _i in 90:
		await physics_frame
	if amb != null:
		amb.set_siren(true)
	if fire != null:
		fire.set_siren(true)
	player.global_position = car.global_position + car.global_transform.basis.x * 2.5 + Vector3.UP * 0.5
	await physics_frame
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	car.interact(player)
	await physics_frame
	car.scripted = true
	car.handbrake_in = 1.0
	car.toggle_siren()   # what Q does for the local driver
	for _i in 30:
		await physics_frame
	print("SIREN on=%s playing=%s stream=%s" % [car.siren_on, car.siren.player.playing, car.siren.player.stream])
	await _wait_flash(0)
	await _save("1_chase_siren_red")
	await _wait_flash(1)
	await _save("2_chase_siren_blue")
	car.call("toggle_view")
	for _i in 10:
		await physics_frame
	await _wait_flash(0)
	await _save("3_cockpit_siren")
	car.call("toggle_view")
	car.scripted = false
	car._last_toggle = -100000
	car.interact(player)   # get out; the siren stays on
	for _i in 30:
		await physics_frame
	# stand at the roadside ~9 m ahead-right of the car, looking back at it
	var fwd: Vector3 = -car.global_transform.basis.z
	var right: Vector3 = car.global_transform.basis.x
	var stand: Vector3 = car.global_position + fwd * 8.0 + right * 4.0
	player.global_position = Vector3(stand.x, t.height_at(stand.x, stand.z) + 0.1, stand.z)
	var to: Vector3 = car.global_position - player.global_position
	player.rotation.y = atan2(-to.x, -to.z)
	player.look_pitch = -6.0
	player.head.rotation_degrees.x = -6.0
	for _i in 20:
		await physics_frame
	await _wait_flash(0)
	await _save("4_on_foot_red")
	await _wait_flash(1)
	await _save("5_on_foot_blue")
	# ambulance + fire truck from the verge, each caught mid-flash (left side lit on one, right on the other)
	if amb != null and fire != null:
		var mid: Vector3 = (amb.global_position + fire.global_position) * 0.5
		var side_dir: Vector3 = amb.global_transform.basis.x
		var stand2: Vector3 = mid + (-amb.global_transform.basis.z) * 16.0 + side_dir * 2.0   # in the lane ahead, looking back
		player.global_position = Vector3(stand2.x, t.height_at(stand2.x, stand2.z) + 0.1, stand2.z)
		var to2: Vector3 = mid - player.global_position
		player.rotation.y = atan2(-to2.x, -to2.z)
		player.look_pitch = 2.0
		player.head.rotation_degrees.x = 2.0
		for _i in 20:
			await physics_frame
		for v in [[amb, 0.02], [fire, 0.33]]:
			v[0].siren._t = v[1] / Siren.FLASH_HZ
			v[0].siren._process(0.0)
			v[0].siren.set_process(false)
		await _save("6_ambulance_firetruck")
	quit()

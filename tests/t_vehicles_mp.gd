extends SceneTree
## Two-process vehicle replication test (host launches the client itself):
##   godot --headless --path . --script res://tests/t_vehicles_mp.gd
## Both peers build the same two cars (World/Vehicles/Car_A police, Car_B garbage-truck) like the baked world does.
## Host drives Car_A -> the client sees it move. The client enters Car_B through the server (RPC), drives it with its own
## physics authority -> the host sees it move; then exits and the host is authority again. Parked cars must not drift.

const Vehicle = preload("res://scripts/vehicles/vehicle.gd")
const PORT := 17893
const SEED := 99

var role := "host"
var net: Node
var world: Node3D
var reports := {}
var fails := 0
var car_a
var car_b


func check(cond: bool, label: String) -> void:
	if cond:
		print("[%s] PASS  %s" % [role, label])
	else:
		fails += 1
		print("[%s] FAIL  %s" % [role, label])


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		role = args[0]
	_run.call_deferred()


func _wait_for(cond: Callable, timeout: float) -> bool:
	var t := 0.0
	while t < timeout:
		if cond.call():
			return true
		await create_timer(0.1).timeout
		t += 0.1
	return cond.call()


func _mk_world() -> void:
	world = Node3D.new()
	world.name = "World"
	root.add_child(world)
	var fb := StaticBody3D.new()
	fb.collision_layer = 1
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(400, 1, 400)
	cs.shape = box
	fb.add_child(cs)
	fb.position = Vector3(0, -0.5, 0)
	world.add_child(fb)


func _mk_cars() -> void:
	var vn := Node3D.new()
	vn.name = "Vehicles"
	world.add_child(vn)
	car_a = Vehicle.new()
	car_a.name = "Car_A"
	car_a.kind = "police"
	car_a.position = Vector3(0, 0.4, 20)
	vn.add_child(car_a)
	car_b = Vehicle.new()
	car_b.name = "Car_B"
	car_b.kind = "garbage-truck"
	car_b.position = Vector3(-20, 0.4, -20)
	vn.add_child(car_b)


func _run() -> void:
	await physics_frame
	net = root.get_node_or_null("Net")
	if net == null:
		net = (load("res://scripts/net/network.gd") as GDScript).new()
		net.name = "Net"
		root.add_child(net)
	_mk_world()
	net.spawn_root = world
	if role == "host":
		await _host()
	else:
		await _client()


func _host() -> void:
	net.client_report.connect(func(_from: int, msg: String) -> void:
		print("[host] client says: ", msg)
		reports[msg.get_slice(":", 0)] = msg)
	check(net.host(PORT, SEED) == OK, "host() ok")
	_mk_cars()
	var pid := -1
	if OS.get_cmdline_user_args().has("nolaunch"):   # debugging: start "-- client" yourself to see its output
		pid = 0
	else:
		pid = OS.create_process(OS.get_executable_path(), ["--headless", "--path", ProjectSettings.globalize_path("res://"),
			"--script", "res://tests/t_vehicles_mp.gd", "--", "client"])
	check(pid >= 0, "client process launched")
	var ok: bool = await _wait_for(func() -> bool: return net.players.size() == 2 and reports.has("ready"), 25.0)
	check(ok, "host sees 2 players and the client's cars (%s)" % str(net.players.keys()))
	if ok:
		var me = net.players[1]
		me.global_position = car_a.global_position + Vector3(2.5, 0.2, 0)
		await create_timer(0.5).timeout
		car_a.interact(me)
		await create_timer(0.3).timeout
		check(car_a.driver_id == 1, "host entered Car_A")
		car_a.scripted = true
		car_a.throttle_in = 1.0
		await create_timer(2.0).timeout
		car_a.throttle_in = 0.0
		car_a.handbrake_in = 1.0
		await create_timer(1.0).timeout
		print("[host] Car_A at ", car_a.global_position)
		var a_pos: Vector3 = car_a.global_position
		check(a_pos.distance_to(Vector3(0, 0, 20)) > 5.0, "host drove Car_A (%s)" % str(a_pos))
		ok = await _wait_for(func() -> bool: return reports.has("a_ok") or reports.has("fail"), 10.0)
		check(reports.has("a_ok"), "client saw Car_A move (%s)" % str(reports.get("a_ok", reports.get("fail", "no report"))))
		# client drives Car_B
		ok = await _wait_for(func() -> bool: return car_b.driver_id != 0, 10.0)
		check(ok and car_b.driver_id != 1, "client entered Car_B via the server (driver %d)" % car_b.driver_id)
		check(car_b.get_multiplayer_authority() == car_b.driver_id and car_b.freeze, "Car_B authority moved to the client, host copy frozen")
		ok = await _wait_for(func() -> bool: return car_b.global_position.distance_to(Vector3(-20, 0, -20)) > 5.0, 10.0)
		check(ok, "host saw Car_B move by replication (%s)" % str(car_b.global_position))
		ok = await _wait_for(func() -> bool: return car_b.driver_id == 0, 10.0)
		check(ok and car_b.get_multiplayer_authority() == 1 and not car_b.freeze, "client exited Car_B, host simulates it again")
		await create_timer(1.0).timeout
		var b_rest: Vector3 = car_b.global_position
		await create_timer(1.5).timeout
		check(car_b.global_position.distance_to(b_rest) < 0.3, "parked Car_B stays put on the host")
		check(car_a.global_position.distance_to(a_pos) < 0.5 or car_a.driver_id == 1, "Car_A stays where the host left it")
	if pid > 0 and OS.is_process_running(pid):
		await create_timer(1.0).timeout
		OS.kill(pid)
	print("RESULT  failures=%d" % fails)
	quit(1 if fails > 0 else 0)


func _client() -> void:
	if net.join("127.0.0.1", PORT) != OK:
		quit(1)
		return
	var ok: bool = await _wait_for(func() -> bool: return net.players.size() == 2 and net.world_seed == SEED, 20.0)
	if not ok:
		net.report("fail:client sees players %s" % str(net.players.keys()))
		await create_timer(1.0).timeout
		quit(1)
		return
	_mk_cars()
	await create_timer(0.5).timeout
	net.notify_scene_ready()
	net.report("ready:cars built")
	var start_a: Vector3 = car_a.global_position
	var moved: bool = await _wait_for(func() -> bool: return car_a.global_position.distance_to(start_a) > 5.0 and car_a.linear_velocity.length() < 50.0, 15.0)
	await create_timer(1.5).timeout
	net.report(("a_ok:" if moved and car_a.freeze else "fail:Car_A ") + "%s frozen=%s driver=%d" % [str(car_a.global_position), car_a.freeze, car_a.driver_id])
	# enter Car_B through the server
	var cid: int = net.local_id()
	var me = net.players[cid]
	me.global_position = car_b.global_position + Vector3(2.5, 0.2, 0)
	await create_timer(0.5).timeout
	car_b.interact(me)
	ok = await _wait_for(func() -> bool: return car_b.driver_id == cid, 5.0)
	if not ok:
		net.report("fail:client could not enter Car_B (driver %d)" % car_b.driver_id)
	car_b.scripted = true
	car_b.throttle_in = 1.0
	for i in 6:
		await create_timer(0.5).timeout
		print("[client] Car_B pos %s vel %s freeze %s auth %d" % [car_b.global_position, car_b.linear_velocity, car_b.freeze, car_b.get_multiplayer_authority()])
	car_b.throttle_in = 0.0
	car_b.handbrake_in = 1.0
	await create_timer(1.0).timeout
	car_b.scripted = false
	car_b.handbrake_in = 0.0
	car_b._last_toggle = -100000
	car_b.interact(me)
	await create_timer(6.0).timeout
	quit(0)

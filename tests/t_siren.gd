extends SceneTree
## Police / emergency sirens (scripts/vehicles/siren.gd + vehicle.gd siren API).
## Part 1 (offline, this process): police, ambulance and fire truck get a light bar (two lenses + two OmniLights) and a
## 3D siren player, a sedan gets none; the synthesised sounds loop and differ per tone; Q is bound; toggling as the
## driver turns sound + flashing lights on, the lights alternate left/right; a real zombie 45 m away starts
## investigating, one 100 m away does not; the hint panel shows the Q key; off stops everything.
## Part 2 (two processes, host launches the client): the client drives the police car and switches the siren through
## the server -> the host and the client both see it on and the host pings zombies (stub listener) every second with
## radius 60 m; a peer that is not the driver cannot switch it; an ambulance siren switched on before the client
## joined shows on the client (late join); switching off replicates and stops the pings.
##   godot --headless --fixed-fps 60 --path . --script res://tests/t_siren.gd

const Vehicle = preload("res://scripts/vehicles/vehicle.gd")
const Siren = preload("res://scripts/vehicles/siren.gd")
const PORT := 17911
const SEED := 77

var role := "host"
var net: Node
var world: Node3D
var reports := {}
var fails := 0
var car_p
var car_m
var pings: Array = []   ## [time_s, pos, radius] heard by the stub listener (host)


func check(cond: bool, label: String) -> void:
	print("[%s] %s  %s" % [role, "PASS" if cond else "FAIL", label])
	if not cond:
		fails += 1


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


func _frames(n: int) -> void:
	for _i in n:
		await physics_frame


func _mk_world(name: String) -> Node3D:
	var w := Node3D.new()
	w.name = name
	root.add_child(w)
	var fb := StaticBody3D.new()
	fb.collision_layer = 1
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(400, 1, 400)
	cs.shape = box
	fb.add_child(cs)
	fb.position = Vector3(0, -0.5, 0)
	w.add_child(fb)
	return w


func _car(parent: Node, nm: String, kind: String, pos: Vector3):
	var c = Vehicle.new()
	c.name = nm
	c.kind = kind
	c.position = pos
	parent.add_child(c)
	return c


func _run() -> void:
	await physics_frame
	net = root.get_node_or_null("Net")
	if net == null:
		net = (load("res://scripts/net/network.gd") as GDScript).new()
		net.name = "Net"
		root.add_child(net)
	if role == "host":
		await _offline()
	world = _mk_world("World")
	net.spawn_root = world
	if role == "host":
		await _host()
	else:
		await _client()


# ------------------------------------------------------------------ part 1
func _offline() -> void:
	var w := _mk_world("OfflineWorld")
	var police = _car(w, "P", "police", Vector3(0, 0.4, 0))
	var amb = _car(w, "M", "ambulance", Vector3(10, 0.4, 0))
	var fire = _car(w, "F", "firetruck", Vector3(-12, 0.4, 0))
	var sedan = _car(w, "S", "sedan", Vector3(20, 0.4, 0))
	await _frames(5)
	for c in [police, amb, fire]:
		var s = c.siren
		var ok: bool = s != null and s.lenses.size() == 2 and s.lights.size() == 2 and s.player is AudioStreamPlayer3D
		check(ok, "%s has emergency lights (2 lenses, 2 lights) and a 3D siren player" % c.kind)
		if s != null:
			for side in 2:
				var lens: MeshInstance3D = s.lenses[side]
				var m: Mesh = lens.mesh
				var tris := 0 if m == null else (m.surface_get_arrays(0)[Mesh.ARRAY_VERTEX] as PackedVector3Array).size() / 3
				var ab := AABB() if m == null else m.get_aabb()
				var src := str(m.get_meta("source_asset", "")) if m != null else ""
				check(tris >= 2 and ab.get_center().y > c.size.y * 0.8 and (ab.get_center().x < 0.0) == (side == 0),
					"%s %s lens is the model's own roof light (%d tris at %s)" % [c.kind, ["left", "right"][side], tris, str(ab.get_center())])
				check(src.begins_with("res://assets/") and ResourceLoader.exists(src), "%s lens geometry is stamped with its asset (%s)" % [c.kind, src])
	check(police.siren.lights[0].light_color.r > 0.8 and police.siren.lights[1].light_color.b > 0.8, "police: red on the left, blue on the right")
	check(sedan.siren == null, "a sedan has no siren")
	var wail: AudioStreamWAV = Siren.stream_for("wail")
	var hilo: AudioStreamWAV = Siren.stream_for("hilo")
	var growl: AudioStreamWAV = Siren.stream_for("growl")
	check(wail.loop_mode == AudioStreamWAV.LOOP_FORWARD and wail.data.size() > 22050 * 2, "wail is a looping synthesised WAV (%d bytes)" % wail.data.size())
	check(wail.data != hilo.data and hilo.data != growl.data, "police, ambulance and fire tones differ")
	check(Siren.stream_for("wail") == wail, "siren sounds are built once and shared")
	var peak := 0
	for i in range(0, wail.data.size(), 2):
		peak = maxi(peak, absi(wail.data.decode_s16(i)))
	check(peak > 15000, "wail is loud, not silence (peak %d)" % peak)
	Vehicle._ensure_look_actions()
	var qbound := false
	for ev in InputMap.action_get_events("vehicle_siren"):
		if ev is InputEventKey and (ev as InputEventKey).physical_keycode == KEY_Q:
			qbound = true
	check(qbound, "Q toggles the siren (action vehicle_siren)")
	# alternating flash
	var alt := false
	for i in 40:
		var t := float(i) * 0.025
		if Siren.flash_level(0, t) > 0.5 and Siren.flash_level(1, t) < 0.5:
			alt = true
	var both := false
	for i in 40:
		var t := float(i) * 0.025
		if Siren.flash_level(0, t) > 0.5 and Siren.flash_level(1, t) > 0.5:
			both = true
	check(alt and not both, "left and right lights alternate (never both lit)")
	# zombies hear it
	var zs: Array = []
	for d in [45.0, 100.0]:
		var z = (load("res://scenes/zombies/zombie.tscn") as PackedScene).instantiate()
		z.position = Vector3(0, 0.05, -d)
		w.add_child(z)
		zs.append(z)
	await _frames(5)
	for z in zs:
		z.night_mult = 0.0
		z._set_state(Zombie.State.IDLE)
		z._target = null
	police._apply_driver(1)   # offline: peer 1 drives (no player body needed)
	police.toggle_siren()
	check(police.siren_on and police.siren.on, "driver toggles the siren on")
	check(police.siren.player.playing, "siren sound plays")
	check(police.siren.lights[0].visible and police.siren.lights[1].visible, "light bar lights on")
	var lit := [false, false]
	for _i in 60:
		await process_frame
		for k in 2:
			if police.siren.lights[k].light_energy > 1.0:
				lit[k] = true
	check(lit[0] and lit[1], "both sides flash while it is on")
	await _frames(90)
	check(zs[0].state_id == Zombie.State.INVESTIGATE, "zombie 45 m away hears the siren and investigates (state %d)" % zs[0].state_id)
	check(zs[1].state_id == Zombie.State.IDLE, "zombie 100 m away does not (state %d)" % zs[1].state_id)
	police._start_driver_view()
	police._update_driver_hud(0.016)
	check(police._hint_label.text.contains("Q  Siren"), "driving hints show the siren key")
	police.toggle_siren()
	check(not police.siren_on and not police.siren.player.playing and not police.siren.lights[0].visible, "toggling again turns sound and lights off")
	police._apply_driver(0)
	police.request_siren(true)
	check(not police.siren_on, "nobody at the wheel: a request is refused (only the driver may switch it)")
	var dummy := Node3D.new()
	police._stop_driver_view(dummy)
	dummy.free()
	w.queue_free()
	for z in zs:
		z.queue_free()
	await _frames(5)


# ------------------------------------------------------------------ part 2
func _mk_cars() -> void:
	var vn := Node3D.new()
	vn.name = "Vehicles"
	world.add_child(vn)
	car_p = _car(vn, "Car_P", "police", Vector3(0, 0.4, 20))
	car_m = _car(vn, "Car_M", "ambulance", Vector3(-20, 0.4, -20))


func _host() -> void:
	net.client_report.connect(func(_from: int, msg: String) -> void:
		print("[host] client says: ", msg)
		reports[msg.get_slice(":", 0)] = msg)
	check(net.host(PORT, SEED) == OK, "host() ok")
	_mk_cars()
	await _frames(3)
	var t0 := Time.get_ticks_msec()
	var stub := Node.new()
	stub.name = "ZombieStub"
	var gs := GDScript.new()
	gs.source_code = "extends Node\nsignal heard(pos, radius)\nfunc hear_noise(pos: Vector3, radius: float) -> void:\n\theard.emit(pos, radius)\n"
	gs.reload()
	stub.set_script(gs)
	stub.add_to_group("zombies")
	root.add_child(stub)
	stub.connect("heard", func(pos: Vector3, radius: float) -> void:
		pings.append([float(Time.get_ticks_msec() - t0) / 1000.0, pos, radius]))
	car_m.set_siren(true)   # on before the client joins: late-join replication
	var pid := OS.create_process(OS.get_executable_path(), ["--headless", "--fixed-fps", "60", "--path",
		ProjectSettings.globalize_path("res://"), "--script", "res://tests/t_siren.gd", "--", "client"])
	check(pid > 0, "client process launched")
	var ok: bool = await _wait_for(func() -> bool: return net.players.size() == 2 and reports.has("ready"), 30.0)
	check(ok, "host sees 2 players and the client's cars")
	if ok:
		ok = await _wait_for(func() -> bool: return reports.has("late") or reports.has("fail"), 10.0)
		check(reports.has("late") and str(reports["late"]).contains("true"), "late joiner sees the ambulance siren that was already on (%s)" % str(reports.get("late", "no report")))
		car_m.set_siren(false)
		ok = await _wait_for(func() -> bool: return car_p.driver_id != 0 and car_p.driver_id != 1, 10.0)
		check(ok, "client entered the police car via the server (driver %d)" % car_p.driver_id)
		pings.clear()
		ok = await _wait_for(func() -> bool: return car_p.siren_on, 10.0)
		check(ok and car_p.siren.on and car_p.siren.player.playing, "client's siren toggle reached the host (on, sound playing)")
		var p0 := pings.size()
		await create_timer(3.2).timeout
		var got := pings.slice(p0)
		var radius_ok := true
		var pos_ok := true
		for pg in got:
			radius_ok = radius_ok and is_equal_approx(float(pg[2]), Vehicle.SIREN_NOISE_RADIUS)
			pos_ok = pos_ok and (pg[1] as Vector3).distance_to(car_p.global_position) < 8.0
		check(got.size() >= 3 and got.size() <= 5 and radius_ok and pos_ok, "host pings zombies about once a second at the car, radius 60 m (%d pings in 3.2 s)" % got.size())
		# the host is not the driver: its request is refused
		car_p.request_siren(false)
		await create_timer(0.5).timeout
		check(car_p.siren_on, "a peer that is not the driver cannot switch the siren off")
		ok = await _wait_for(func() -> bool: return reports.has("on"), 10.0)
		check(reports.has("on"), "client sees its siren on (%s)" % str(reports.get("on", "no report")))
		# Handshake instead of matching clocks: the client runs --fixed-fps (unthrottled), the host may run in real
		# time, so a fixed client-side wait could end before the host has measured anything. The ambulance siren
		# (replicated, already proven above) is the host's "done measuring, switch it off now" signal.
		car_m.set_siren(true)
		ok = await _wait_for(func() -> bool: return not car_p.siren_on, 10.0)
		check(ok and not car_p.siren.player.playing, "client switched it off; the host sees it off")
		car_m.set_siren(false)   # its own pings would count below
		await create_timer(0.3).timeout
		var p1 := pings.size()
		await create_timer(2.0).timeout
		check(pings.size() == p1, "no more zombie pings once it is off")
		ok = await _wait_for(func() -> bool: return reports.has("off"), 10.0)
		check(reports.has("off"), "client sees it off (%s)" % str(reports.get("off", "no report")))
	if pid > 0 and OS.is_process_running(pid):
		await create_timer(1.0).timeout
		OS.kill(pid)
	print("---- t_siren: %d FAIL" % fails)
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
	await _wait_for(func() -> bool: return car_m.siren_on, 5.0)
	net.report("late:ambulance siren_on=%s playing=%s" % [car_m.siren_on, car_m.siren.player.playing])
	var cid: int = net.local_id()
	var me = net.players[cid]
	me.global_position = car_p.global_position + Vector3(2.5, 0.2, 0)
	await create_timer(0.5).timeout
	car_p.interact(me)
	ok = await _wait_for(func() -> bool: return car_p.driver_id == cid, 5.0)
	if not ok:
		net.report("fail:client could not enter the police car (driver %d)" % car_p.driver_id)
	car_p.toggle_siren()   # what Q does for the local driver
	ok = await _wait_for(func() -> bool: return car_p.siren_on, 5.0)
	net.report("on:siren_on=%s lights=%s" % [car_p.siren_on, car_p.siren.lights[0].visible])
	# keep it on until the host has counted its pings and signals with the ambulance siren (see _host)
	# real-time timeout: this process runs --fixed-fps unthrottled, so game-time timers expire many times too early
	var deadline := Time.get_ticks_msec() + 60000
	while not car_m.siren_on and Time.get_ticks_msec() < deadline:
		await process_frame
	car_p.toggle_siren()
	ok = await _wait_for(func() -> bool: return not car_p.siren_on, 5.0)
	net.report(("off:" if ok else "fail:off ") + "siren_on=%s" % car_p.siren_on)
	await create_timer(5.0).timeout
	quit(0)

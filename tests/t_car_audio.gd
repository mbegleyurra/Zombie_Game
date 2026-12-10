extends SceneTree
## Car sounds (scripts/vehicles/car_audio.gd). Run unthrottled:
##   godot --headless --path . --fixed-fps 60 --script res://tests/t_car_audio.gd
## Flat floor + one sedan: enter -> starter + idle; drive -> higher RPM band, rising pitch, gear shift;
## hard turn / hard braking -> skid; low-speed braking -> squeal; horn action -> horn; drop -> landing thump;
## a non-authority copy fed only the replicated values plays the same engine mix; exit -> engine stops.
## Loudness: every car sound's effective level (Vehicles bus + player cap) must be <= -20 dB, and the measured
## source peaks (WAV files) + those gains are printed as the real dBFS numbers.

const Vehicle = preload("res://scripts/vehicles/vehicle.gd")
const CarAudio = preload("res://scripts/vehicles/car_audio.gd")
const LIMIT_DB := -20.0

var fails := 0
var max_eff_db := -200.0         # loudest (bus + volume_db) of any playing car player seen during the run
var max_engine_sum_db := -200.0  # power sum of the engine layers (+ bus)
var _land_seen := 0
var _frame := 0


func check(cond: bool, label: String) -> void:
	if cond:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label)


func _initialize() -> void:
	_run()


func _frames(n: int, a = null) -> void:
	for _i in range(n):
		await physics_frame
		if a != null:
			_sample(a)


func _sample(a) -> void:
	_frame += 1
	if a.snd_land_n != _land_seen:
		_land_seen = a.snd_land_n
		print("INFO  landing event #%d at frame %d (power %.2f)" % [_land_seen, _frame, a.snd_land_power])
	var bus: float = CarAudio.bus_db()
	var pow_sum := 0.0
	for p in a.all_players():
		if p.playing:
			max_eff_db = maxf(max_eff_db, bus + p.volume_db)
	for p in a.layers:
		if p.playing and p.volume_db > -79.0:
			pow_sum += db_to_linear(p.volume_db) ** 2
	if pow_sum > 0.0:
		max_engine_sum_db = maxf(max_engine_sum_db, bus + 10.0 * log(pow_sum) / log(10.0))


## Peak of a 16-bit PCM WAV source file in dBFS (reads the original file, not the import).
func _wav_peak_db(path: String) -> float:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return 0.0
	var b := f.get_buffer(f.get_length())
	var i := 12
	while i + 8 <= b.size():
		var id := b.slice(i, i + 4).get_string_from_ascii()
		var sz := b.decode_u32(i + 4)
		if id == "data":
			var peak := 0
			var j := i + 8
			while j + 1 < mini(i + 8 + sz, b.size()):
				peak = maxi(peak, absi(b.decode_s16(j)))
				j += 2
			return 20.0 * log(maxf(float(peak), 1.0) / 32768.0) / log(10.0)
		i += 8 + sz + (sz & 1)
	return 0.0


func _run() -> void:
	await physics_frame
	var floor_body := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(800, 1, 800)
	cs.shape = box
	floor_body.add_child(cs)
	floor_body.position = Vector3(0, -0.5, 0)
	root.add_child(floor_body)
	var player = (load("res://scenes/player/player.tscn") as PackedScene).instantiate()
	player.name = "1"
	player.position = Vector3(3, 0.2, 0)
	root.add_child(player)
	var car = Vehicle.new()
	car.setup("sedan")
	car.name = "TestCar"
	car.position = Vector3(0, 0.7, 0)
	root.add_child(car)
	await _frames(120)
	var a = car.get_node_or_null("CarAudio")
	check(a != null, "car has a CarAudio child")
	if a == null:
		print("RESULT  fails=%d" % fails)
		quit(1)
		return

	# ---------------------------------------------------------------- loudness setup
	var bi := AudioServer.get_bus_index("Vehicles")
	check(bi != -1, "audio bus 'Vehicles' exists")
	var bus: float = CarAudio.bus_db()
	print("INFO  Vehicles bus volume %.1f dB (layout file: %s)" % [bus, str(ResourceLoader.exists("res://default_bus_layout.tres"))])
	check(bus <= -12.0, "Vehicles bus is turned down (%.1f dB)" % bus)
	check(InputMap.has_action("horn"), "input action 'horn' registered")
	var all: Array = a.all_players()
	check(all.size() == 10, "10 car players (4 engine layers + start/horn/skid/squeal/gear/land)")
	var missing := 0
	for p in all:
		if p.stream == null:
			missing += 1
		check(p.bus == "Vehicles", "%s routed to Vehicles bus" % p.name)
		var eff: float = bus + p.max_db
		var peak := _wav_peak_db("res://assets/audio/vehicles/DD_%s_01.wav" % p.name)
		print("INFO  dB  %-18s player cap %6.1f  + bus %5.1f = %6.1f dB  | source peak %5.1f dBFS -> output peak %6.1f dBFS  | max_distance %.0f m" \
			% [p.name, p.max_db, bus, eff, peak, eff + peak, p.max_distance])
		check(eff <= LIMIT_DB, "%s effective level %.1f dB <= %.0f" % [p.name, eff, LIMIT_DB])
	check(missing == 0, "all car sound streams loaded (%d missing)" % missing)
	for p in a.layers:
		check(p.max_distance <= 30.0 + 0.01, "%s audible only to %.0f m" % [p.name, p.max_distance])
	for p in a.layers:
		check((p.stream as AudioStreamWAV).loop_mode == AudioStreamWAV.LOOP_FORWARD, "%s imported as a forward loop" % p.name)
	var noisy := 0
	for p in all:
		if p.playing:
			noisy += 1
	check(noisy == 0, "parked car without driver is silent")

	# ---------------------------------------------------------------- enter -> start + idle
	car.interact(player)
	await _frames(3, a)
	check(car.driver_id == 1, "driver entered")
	check(a.start_player.playing and a.stats["start"] == 1, "start-up sound plays on entering")
	check(a.engine_on and a.layers[0].playing, "engine loops started")
	await _frames(120, a)
	check(a.engine_fade > 0.9, "engine faded in after the starter (fade %.2f)" % a.engine_fade)
	check(a.band == 0 and a.layers[0].volume_db > -40.0, "idle loop dominant at standstill (band %d, idle %.1f dB)" % [a.band, a.layers[0].volume_db])
	var idle_rpm: float = a.rpm

	# ---------------------------------------------------------------- drive -> RPM sweep
	car.scripted = true
	car.throttle_in = 1.0
	var bands_seen := {}
	var rising_ok := false
	var prev_band := -1
	var band_start_pitch := 0.0
	var skids_before: int = a.stats["skid"]
	var max_slip := 0.0
	for _i in range(330):
		await physics_frame
		_sample(a)
		max_slip = maxf(max_slip, a.snd_slip)
		var b: int = a.band
		bands_seen[b] = true
		var pitch: float = a.layers[b].pitch_scale
		if b != prev_band:
			prev_band = b
			band_start_pitch = pitch
		elif pitch > band_start_pitch + 0.05:
			rising_ok = true
	print("INFO  after 5.5 s full throttle: speed %.1f m/s, snd_rpm %.2f, rpm %.2f, band %d, pitches %s, max slip %.2f, bands seen %s" \
		% [car.forward_speed(), a.snd_rpm, a.rpm, a.band, str(a.layers.map(func(p): return snapped(p.pitch_scale, 0.01))), max_slip, str(bands_seen.keys())])
	check(a.rpm > idle_rpm + 0.4, "RPM rises with speed (%.2f -> %.2f)" % [idle_rpm, a.rpm])
	check(a.band >= 2, "higher RPM band dominant at speed (band %d)" % a.band)
	check(bands_seen.size() >= 3, "engine swept through >= 3 bands (%d)" % bands_seen.size())
	check(rising_ok, "pitch bends up within a band while accelerating")
	check(a.stats["gear"] >= 1 and a.stats["gear"] <= 3, "subtle gear-shift sound on band changes (%d)" % a.stats["gear"])
	check(a.stats["skid"] - skids_before <= 1, "straight acceleration does not spam skids (%d)" % (a.stats["skid"] - skids_before))

	# ---------------------------------------------------------------- hard turn at speed -> skid
	skids_before = a.stats["skid"]
	car.steer_in = 1.0
	var turn_slip := 0.0
	for _i in range(150):
		await physics_frame
		_sample(a)
		turn_slip = maxf(turn_slip, a.snd_slip)
	var turn_skids: int = a.stats["skid"] - skids_before
	print("INFO  hard turn: max slip %.2f, skids %d, speed now %.1f, up.y %.2f" % [turn_slip, turn_skids, car.forward_speed(), car.global_transform.basis.y.y])
	check(turn_skids >= 1, "hard turn at speed plays a skid (%d)" % turn_skids)
	check(turn_skids <= 4, "skid is rate-limited during a 2.5 s turn (%d)" % turn_skids)
	car.steer_in = 0.0
	await _frames(120, a)

	# ---------------------------------------------------------------- hard braking at speed -> skid, then squeal near the stop
	car.throttle_in = 1.0
	await _frames(300, a)
	var v0: float = car.forward_speed()
	skids_before = a.stats["skid"]
	var squeal_before: int = a.stats["squeal"]
	car.throttle_in = -1.0
	for _i in range(240):
		await physics_frame
		_sample(a)
		if car.forward_speed() < 0.5:
			break
	car.throttle_in = 0.0
	print("INFO  braking from %.1f m/s: skids %d, squeals %d" % [v0, a.stats["skid"] - skids_before, a.stats["squeal"] - squeal_before])
	check(a.stats["skid"] - skids_before >= 1, "hard braking at speed skids")
	check(a.stats["squeal"] - squeal_before == 1, "one brake squeal at low speed (no spam)")
	await _frames(60, a)

	# ---------------------------------------------------------------- horn via the input action and a real key event
	Input.action_press("horn")
	await _frames(2, a)
	await process_frame   # the horn reads the action in _process: under load two physics ticks can pass without one
	await process_frame
	Input.action_release("horn")
	check(a.stats["horn"] == 1 and a.horn_player.playing, "horn action plays the horn")
	await _frames(30, a)
	var ev := InputEventKey.new()
	ev.physical_keycode = CarAudio.HORN_KEY
	ev.pressed = true
	Input.parse_input_event(ev)
	await _frames(2, a)
	await process_frame
	await process_frame
	var ev2 := ev.duplicate() as InputEventKey
	ev2.pressed = false
	Input.parse_input_event(ev2)
	await _frames(2, a)
	check(a.stats["horn"] == 2, "horn key %s honks (count %d)" % [OS.get_keycode_string(CarAudio.HORN_KEY), a.stats["horn"]])

	# ---------------------------------------------------------------- airtime -> landing thump
	var land_before: int = a.stats["land"]
	car.global_position += Vector3.UP * 3.0
	car.linear_velocity = Vector3.ZERO
	for _i in range(120):
		await physics_frame
		_sample(a)
	# a 3 m drop bounces the car up once on its suspension, which is a real second (lighter) landing
	var lands: int = a.stats["land"] - land_before
	check(lands >= 1 and lands <= 2, "landing thump after airtime (%d)" % lands)

	# ---------------------------------------------------------------- remote copy: plays from replicated values only
	var cfg: SceneReplicationConfig = car.get_node("VehicleSync").replication_config
	var rep_ok := true
	for prop in ["snd_rpm", "snd_throttle", "snd_speed", "snd_slip", "snd_brake", "snd_horn_n", "snd_land_n"]:
		rep_ok = rep_ok and cfg.has_property(NodePath("CarAudio:" + prop))
	check(rep_ok, "sound state is in the car's replication config")
	var car2 = Vehicle.new()
	car2.setup("sedan")
	car2.name = "RemoteCar"
	car2.position = Vector3(40, 0.7, 40)
	root.add_child(car2)
	await _frames(5)
	car2.set_multiplayer_authority(99, true)   # this peer is not the authority: frozen kinematic copy
	car2._update_sim_mode()
	car2.driver_id = 99                         # driver_id arrives by RPC on every peer
	var a2 = car2.get_node("CarAudio")
	car.throttle_in = 1.0
	var props := ["snd_rpm", "snd_throttle", "snd_speed", "snd_slip", "snd_brake", "snd_horn_n", "snd_land_n", "snd_land_power"]
	for _i in range(240):
		await physics_frame
		for prop in props:
			a2.set(prop, a.get(prop))   # what the synchronizer does
	car.throttle_in = 0.0
	print("INFO  remote copy: rpm %.2f vs %.2f, band %d vs %d, start %d" % [a2.rpm, a.rpm, a2.band, a.band, a2.stats["start"]])
	check(car2.freeze and not car2.is_multiplayer_authority(), "remote copy is a non-authority frozen body")
	check(a2.stats["start"] == 1 and a2.engine_on, "remote peer hears the start-up and engine")
	check(absf(a2.rpm - a.rpm) < 0.1 and a2.band == a.band, "remote engine mix follows the replicated RPM")
	car2.queue_free()

	# ---------------------------------------------------------------- exit -> engine stops
	car._request(false, 1)
	await _frames(3, a)
	check(car.driver_id == 0, "driver left")
	check(a.engine_on, "engine idles on briefly after exit")
	var t := 0
	while a.engine_on and t < 400:
		await physics_frame
		_sample(a)
		t += 1
	var playing_loops := 0
	for p in a.layers:
		if p.playing:
			playing_loops += 1
	check(not a.engine_on and playing_loops == 0, "engine stops after exit (%.1f s, %d loops playing)" % [t / 60.0, playing_loops])

	# ---------------------------------------------------------------- overall loudness seen during the run
	print("INFO  loudest car player during run: %.1f dB (bus+volume); engine layer power sum max %.1f dB" % [max_eff_db, max_engine_sum_db])
	check(max_eff_db <= LIMIT_DB, "every car sound stayed <= %.0f dB during the run (%.1f)" % [LIMIT_DB, max_eff_db])
	check(max_engine_sum_db <= bus + CarAudio.ENGINE_MAX_DB + 0.1, "engine crossfade never exceeds ENGINE_MAX_DB (%.1f)" % max_engine_sum_db)

	print("RESULT  fails=%d" % fails)
	quit(1 if fails > 0 else 0)

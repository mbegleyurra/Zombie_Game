extends Node3D
## Car sounds (Rasterloom "Drive & Destroy SFX Lite", assets/audio/vehicles/). One CarAudio child per Vehicle.
##
## Multiplayer: the car's authority (the driver's peer, or the host for a parked car) computes a few `snd_*`
## values from the physics (engine RPM, tyre slip, braking, speed, throttle) plus event counters (horn, landing).
## vehicle.gd replicates them with its MultiplayerSynchronizer, and EVERY peer (authority included) plays the sounds
## only from those values plus the RPC-synced `driver_id`, so all peers hear the same thing.
##
## Owner asked for VERY QUIET car sounds. All loudness numbers are below; effective level of a sound =
## Vehicles bus volume + the per-player value (players are additionally capped with max_db, so 3D distance
## attenuation can only make them quieter). The source WAVs peak at -3 dBFS.

# ------------------------------------------------------------------ loudness (tweak here)
const BUS := "Vehicles"
const BUS_DB_IF_MISSING := -14.0   ## used only if default_bus_layout.tres has no Vehicles bus (that file holds -14)
const ENGINE_IDLE_DB := -17.0      ## engine at idle, no throttle
const ENGINE_MAX_DB := -12.0       ## engine at full revs/full throttle (hard cap for every engine layer)
const START_DB := -15.0            ## starter motor + catch
const HORN_DB := -15.0
const SKID_DB := -17.0             ## at full slip; lighter slips are quieter
const SQUEAL_DB := -22.0           ## low-speed brake squeal
const GEAR_DB := -24.0             ## gear shift clunk, subtle
const LAND_DB := -17.0             ## at a hard landing; soft landings quieter

# ------------------------------------------------------------------ distances (metres)
const ENGINE_MAX_DISTANCE := 30.0  ## other cars' engines are silent beyond this
const ENGINE_UNIT_SIZE := 6.0      ## inverse-distance reference distance
const ONESHOT_MAX_DISTANCE := 40.0 ## skid / squeal / gear / landing / start
const HORN_MAX_DISTANCE := 60.0
const ONESHOT_UNIT_SIZE := 6.0

# ------------------------------------------------------------------ behaviour
const HORN_KEY := KEY_L            ## H is already "use_medkit"; L was free
const LAYER_FILES := ["idle", "low", "mid", "high"]
const LAYER_RPM := [0.0, 1.0 / 3.0, 2.0 / 3.0, 1.0]   ## rpm01 at which each loop is at its natural pitch
const PITCH_BEND := 0.45           ## pitch change per 1.0 rpm01 away from a layer's centre (gentle)
const PITCH_MIN := 0.8
const PITCH_MAX := 1.25
const RPM_UP_RATE := 3.0           ## smoothing (1/s) when revving up
const RPM_DOWN_RATE := 1.8
const START_CATCH_DELAY := 0.7     ## s after the starter until the idle loop fades in
const ENGINE_FADE_IN := 0.8        ## s
const ENGINE_OFF_DELAY := 1.5      ## s the engine keeps idling after the driver leaves
const ENGINE_FADE_OUT := 1.0       ## s
const GEAR_COOLDOWN := 2.5
const SKID_MIN_SPEED := 4.0        ## m/s
const SKID_THRESHOLD := 0.35       ## snd_slip needed to start a skid sound
const SKID_COOLDOWN := 0.9         ## s between skid sounds (sample is 0.55 s)
const HARD_BRAKE := 0.6            ## snd_brake that counts as hard braking
const HARD_BRAKE_SPEED := 9.0      ## m/s above which hard braking skids
const SQUEAL_SPEED := Vector2(1.5, 7.0)
const SQUEAL_COOLDOWN := 3.0
const AIR_MIN_TIME := 0.35         ## s with no wheel on the ground before a landing thump
const LAND_MIN_FALL := 2.5         ## m/s downward speed needed for a thump (suspension bounces stay silent)
const LAND_COOLDOWN := 0.8
const HORN_COOLDOWN := 0.3
const JOIN_GRACE := 1.0            ## s after spawn during which replicated event counters only resync

const DIR := "res://assets/audio/vehicles/"

# ------------------------------------------------------------------ replicated state (written by the authority)
var snd_rpm: float = 0.0       ## 0 = idle .. 1 = redline (slightly above under full throttle)
var snd_throttle: float = 0.0  ## |throttle| 0..1
var snd_speed: float = 0.0     ## |velocity| m/s
var snd_slip: float = 0.0      ## 0 = full grip .. 1 = sliding (VehicleWheel3D skidinfo + lateral slip)
var snd_brake: float = 0.0     ## 0..1 brake beyond coasting drag
var snd_horn_n: int = 0        ## incremented per honk
var snd_land_n: int = 0        ## incremented per landing
var snd_land_power: float = 0.0

# ------------------------------------------------------------------ local state
var car: VehicleBody3D
var layers: Array[AudioStreamPlayer3D] = []
var start_player: AudioStreamPlayer3D
var horn_player: AudioStreamPlayer3D
var skid_player: AudioStreamPlayer3D
var squeal_player: AudioStreamPlayer3D
var gear_player: AudioStreamPlayer3D
var land_player: AudioStreamPlayer3D

var engine_on := false
var engine_fade := 0.0         ## 0..1 amplitude of the loop group
var rpm := 0.0                 ## smoothed rpm used for the mix (follows snd_rpm on every peer)
var band := 0                  ## dominant layer index
var stats := {"start": 0, "horn": 0, "skid": 0, "squeal": 0, "gear": 0, "land": 0}   ## counts, for tests

var _had_driver := false
var _catch_t := 0.0
var _off_t := 0.0
var _seen_horn := 0
var _seen_land := 0
var _age := 0.0
var _last_skid := -100.0
var _last_squeal := -100.0
var _last_gear := -100.0
var _last_horn := -100.0
var _squeal_armed := true
var _air_t := 0.0
var _air_min_vy := 0.0
var _last_land := -100.0
var _now := 0.0

static var _streams := {}


static func register_input() -> void:
	if InputMap.has_action("horn"):
		return
	InputMap.add_action("horn", 0.2)
	var ev := InputEventKey.new()
	ev.physical_keycode = HORN_KEY
	InputMap.action_add_event("horn", ev)


static func ensure_bus() -> void:
	if AudioServer.get_bus_index(BUS) != -1:
		return
	AudioServer.add_bus()
	var i := AudioServer.bus_count - 1
	AudioServer.set_bus_name(i, BUS)
	AudioServer.set_bus_volume_db(i, BUS_DB_IF_MISSING)
	AudioServer.set_bus_send(i, &"Master")


static func _stream(file: String) -> AudioStream:
	if not _streams.has(file):
		var path := DIR + "DD_" + file + "_01.wav"
		_streams[file] = load(path) if ResourceLoader.exists(path) else null
	return _streams[file]


## Effective level (dB relative to full scale of the source) a player can reach: bus + its max_db cap.
static func bus_db() -> float:
	var i := AudioServer.get_bus_index(BUS)
	return AudioServer.get_bus_volume_db(i) if i != -1 else 0.0


func _ready() -> void:
	name = "CarAudio"
	car = get_parent() as VehicleBody3D
	register_input()
	ensure_bus()
	var size: Vector3 = car.get("size") if car != null else Vector3(1.8, 1.4, 4.0)
	var engine_pos := Vector3(0.0, 0.7, -size.z * 0.3)   # under the hood (car drives toward -Z)
	for f in LAYER_FILES:
		var p := _player("engine_sedan_" + str(f), ENGINE_MAX_DB, ENGINE_UNIT_SIZE, ENGINE_MAX_DISTANCE, engine_pos)
		layers.append(p)
	start_player = _player("engine_sedan_start", START_DB, ONESHOT_UNIT_SIZE, ONESHOT_MAX_DISTANCE, engine_pos)
	horn_player = _player("horn_sedan", HORN_DB, ONESHOT_UNIT_SIZE, HORN_MAX_DISTANCE, engine_pos)
	gear_player = _player("gear_shift", GEAR_DB, ONESHOT_UNIT_SIZE, ONESHOT_MAX_DISTANCE, Vector3(0.0, 0.5, 0.0))
	skid_player = _player("skid_short", SKID_DB, ONESHOT_UNIT_SIZE, ONESHOT_MAX_DISTANCE, Vector3(0.0, 0.2, 0.0))
	squeal_player = _player("brake_squeal", SQUEAL_DB, ONESHOT_UNIT_SIZE, ONESHOT_MAX_DISTANCE, Vector3(0.0, 0.3, 0.0))
	land_player = _player("land_medium", LAND_DB, ONESHOT_UNIT_SIZE, ONESHOT_MAX_DISTANCE, Vector3(0.0, 0.2, 0.0))


func _player(file: String, db: float, unit: float, dist: float, pos: Vector3) -> AudioStreamPlayer3D:
	var p := AudioStreamPlayer3D.new()
	p.name = file
	p.stream = _stream(file)
	p.bus = BUS
	p.volume_db = db
	p.max_db = db   # hard cap: being close to the car can never make it louder than the constant
	p.unit_size = unit
	p.max_distance = dist
	p.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
	p.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_DISABLED
	p.position = pos
	p.set_meta("cap_db", db)
	add_child(p)
	return p


## All players, for tests/measurement.
func all_players() -> Array[AudioStreamPlayer3D]:
	var out: Array[AudioStreamPlayer3D] = []
	out.append_array(layers)
	out.append_array([start_player, horn_player, skid_player, squeal_player, gear_player, land_player])
	return out


## Asks for a honk (local driver). Only the authority bumps the replicated counter.
func honk() -> void:
	if _now - _last_horn < HORN_COOLDOWN or car == null or int(car.get("driver_id")) == 0:
		return
	_last_horn = _now
	if car.is_multiplayer_authority():
		snd_horn_n += 1


# ================================================================== authority: physics -> replicated values

func _physics_process(delta: float) -> void:
	if car == null:
		return
	var has_driver := int(car.get("driver_id")) != 0
	if car.has_method("_is_local_driver") and car.call("_is_local_driver"):
		var live := Input.mouse_mode == Input.MOUSE_MODE_CAPTURED or bool(car.get("scripted"))
		if live and InputMap.has_action("horn") and Input.is_action_just_pressed("horn"):
			honk()
	if not car.is_multiplayer_authority() or car.freeze:
		return
	var vel := car.linear_velocity
	snd_speed = vel.length()
	if not has_driver:
		snd_rpm = 0.0
		snd_throttle = 0.0
		snd_slip = 0.0
		snd_brake = 0.0
		_air_t = 0.0
		return
	var thr: float = absf(float(car.get("throttle_in")))
	snd_throttle = thr
	# wheel surface speed (includes wheelspin) and grip
	var wheel_speed := 0.0
	var n := 0
	var grip := 1.0
	var contact := false
	for c in car.get_children():
		if c is VehicleWheel3D:
			var vw := c as VehicleWheel3D
			wheel_speed += absf(vw.get_rpm()) * TAU / 60.0 * vw.wheel_radius
			n += 1
			if vw.is_in_contact():
				contact = true
				grip = minf(grip, vw.get_skidinfo())
	if n > 0:
		wheel_speed /= float(n)
	var top: float = float(car.get("MAX_SPEED")) if car.get("MAX_SPEED") != null else 30.0
	var spd := maxf(wheel_speed, snd_speed)
	var target := clampf(spd / top, 0.0, 1.0) * 0.9 + thr * 0.15
	if spd < 2.0:
		target = maxf(target, thr * 0.35)   # revving on the spot
	snd_rpm = clampf(target, 0.0, 1.05)
	# slip: tyre skid info and sideways sliding
	var right := car.global_transform.basis.x
	var lat := absf(vel.dot(right))
	var slip := 0.0
	if contact and snd_speed > 3.0:
		slip = maxf(1.0 - grip, clampf((lat - 2.0) / 4.0, 0.0, 1.0))
	snd_slip = slip
	var coast: float = float(car.get("COAST_BRAKE")) if car.get("COAST_BRAKE") != null else 1.0
	var full: float = float(car.get("BRAKE_FORCE")) if car.get("BRAKE_FORCE") != null else 22.0
	snd_brake = clampf((car.brake - coast) / maxf(full - coast, 0.01), 0.0, 1.0)
	# airtime -> landing
	if not contact:
		_air_t += delta
		_air_min_vy = minf(_air_min_vy, vel.y)
	else:
		if _air_t >= AIR_MIN_TIME and _air_min_vy < -LAND_MIN_FALL and _now - _last_land > LAND_COOLDOWN:
			_last_land = _now
			snd_land_power = clampf(-_air_min_vy / 8.0, 0.3, 1.0)
			snd_land_n += 1
		_air_t = 0.0
		_air_min_vy = 0.0


# ================================================================== every peer: replicated values -> sound

func _process(delta: float) -> void:
	if car == null:
		return
	_now += delta
	_age += delta
	var has_driver := int(car.get("driver_id")) != 0
	_update_engine(delta, has_driver)
	_update_events(has_driver)


func _update_engine(delta: float, has_driver: bool) -> void:
	if has_driver and not _had_driver:
		if not engine_on:
			engine_on = true
			engine_fade = 0.0
			_catch_t = START_CATCH_DELAY
			rpm = 0.0
			_play(start_player, START_DB)
			stats["start"] += 1
			for p in layers:
				if p.stream != null:
					p.volume_db = -80.0
					p.play()
		_off_t = 0.0
	_had_driver = has_driver
	if not engine_on:
		return
	if has_driver:
		_off_t = 0.0
		if _catch_t > 0.0:
			_catch_t -= delta
		else:
			engine_fade = minf(1.0, engine_fade + delta / ENGINE_FADE_IN)
	else:
		_off_t += delta
		if _off_t > ENGINE_OFF_DELAY:
			engine_fade = maxf(0.0, engine_fade - delta / ENGINE_FADE_OUT)
			if engine_fade <= 0.0:
				_engine_stop()
				return
	var target := snd_rpm if has_driver else 0.0
	var rate := RPM_UP_RATE if target > rpm else RPM_DOWN_RATE
	rpm = lerpf(rpm, target, 1.0 - exp(-rate * delta))
	# equal-power crossfade between the two neighbouring layers
	var x := clampf(rpm, 0.0, 1.0) * float(LAYER_FILES.size() - 1)
	var i0 := mini(int(floor(x)), LAYER_FILES.size() - 2)
	var f := x - float(i0)
	var weights := [0.0, 0.0, 0.0, 0.0]
	weights[i0] = cos(f * PI * 0.5)
	weights[i0 + 1] = sin(f * PI * 0.5)
	var new_band := i0 if f < 0.5 else i0 + 1
	if new_band > band and snd_throttle > 0.6 and engine_fade >= 1.0 and _now - _last_gear > GEAR_COOLDOWN:
		_last_gear = _now
		_play(gear_player, GEAR_DB)
		stats["gear"] += 1
	band = new_band
	var loud := clampf(rpm * 0.6 + snd_throttle * 0.4, 0.0, 1.0)
	var group_db := lerpf(ENGINE_IDLE_DB, ENGINE_MAX_DB, loud)
	for k in layers.size():
		var p := layers[k]
		var a: float = float(weights[k]) * engine_fade
		p.volume_db = minf(group_db + linear_to_db(a), ENGINE_MAX_DB) if a > 0.001 else -80.0
		p.pitch_scale = clampf(1.0 + (rpm - float(LAYER_RPM[k])) * PITCH_BEND, PITCH_MIN, PITCH_MAX)


func _engine_stop() -> void:
	engine_on = false
	engine_fade = 0.0
	rpm = 0.0
	band = 0
	for p in layers:
		p.stop()
	start_player.stop()


func _update_events(has_driver: bool) -> void:
	# counters: during the join grace a late joiner only resyncs, it does not replay old honks/landings
	if _age < JOIN_GRACE:
		_seen_horn = snd_horn_n
		_seen_land = snd_land_n
	if snd_horn_n != _seen_horn:
		_seen_horn = snd_horn_n
		_play(horn_player, HORN_DB)
		stats["horn"] += 1
	if snd_land_n != _seen_land:
		_seen_land = snd_land_n
		_play(land_player, LAND_DB + linear_to_db(clampf(snd_land_power, 0.3, 1.0)))
		stats["land"] += 1
	if not has_driver:
		return
	# skid: sideways slide / tyres losing grip, or hard braking at speed
	var level := snd_slip if snd_speed > SKID_MIN_SPEED else 0.0
	if snd_brake > HARD_BRAKE and snd_speed > HARD_BRAKE_SPEED:
		level = maxf(level, 0.7)
	if level > SKID_THRESHOLD and _now - _last_skid > SKID_COOLDOWN and not skid_player.playing:
		_last_skid = _now
		_play(skid_player, SKID_DB + linear_to_db(clampf(level, 0.5, 1.0)))
		stats["skid"] += 1
	# brake squeal: once per brake application, low speed
	if snd_brake < 0.1:
		_squeal_armed = true
	elif _squeal_armed and snd_brake > 0.25 and snd_speed > SQUEAL_SPEED.x and snd_speed < SQUEAL_SPEED.y \
			and _now - _last_squeal > SQUEAL_COOLDOWN:
		_squeal_armed = false
		_last_squeal = _now
		_play(squeal_player, SQUEAL_DB)
		stats["squeal"] += 1


func _play(p: AudioStreamPlayer3D, db: float) -> void:
	if p == null or p.stream == null:
		return
	p.volume_db = minf(db, float(p.get_meta("cap_db", db)))
	p.play()

class_name WeaponController
extends Node3D
## First-person weapon handling. Lives under the player's Camera3D.
## Owns: weapon slots, magazine + chambered round state, reload, ballistics
## (launches traveling Bullet projectiles; see bullet.gd), recoil, spread, sway.
## Only simulated on the node with multiplayer authority.
## The local player sees the Kuptchi pack's first-person arms (viewmodel.gd) holding the gun; the arms clips do
## the hip / ADS / reload / draw posing, this node only adds mouse sway. Gun sounds: gun_audio.gd.

signal ammo_changed
signal weapon_changed(weapon_id: String)
signal reload_started(weapon_id: String, duration: float)
signal shot_fired(weapon_id: String)
signal hit_confirmed(headshot: bool)
signal dry_fire

enum State { READY, RELOADING, SWITCHING }

## Flip to true for the later PVP mode: bullets then also hit other players.
static var pvp_enabled: bool = false

const HIP_POS := Vector3(0.13, -0.11, -0.4)
const WORLD_MASK := 1
const PLAYER_MASK := 2
const ZOMBIE_MASK := 4
const MAX_SLOT_KEYS := 7   ## number keys 1..7 = the hotbar (Player.hotbar_select: primary, sling, holster, melee, 3 quick slots)
const GRAVITY := 9.81
const SWITCH_TIME := 0.4
const PERMANENT_RECOIL := 0.2   ## default share of each kick that does not recover (per gun: WeaponData.recoil_permanent)
const HIDE_TIME := 0.22   ## the old gun's Hide clip is squeezed into this before the new one is drawn
const FLASH_TIME := 0.017        ## seconds the muzzle flash shows (one frame at 60 fps)
const FLASH_TEX := "res://assets/kuptchi_weapons/FX/MuzzleFlash.png"   ## the pack's muzzle flash star
## --- handling realism (free aim, sway, visual recoil, weapon on walls) ---
## Visual recoil springs: stiffness / damping (under-damped: a kick overshoots a hair and settles, so it reads as mass).
const VM_SPRING_K := 260.0
const VM_SPRING_C := 22.0
const ROLL_SPRING_K := 170.0
const ROLL_SPRING_C := 13.0
## Free aim: the barrel trails a fast turn and catches up (degrees of lag per px/s of mouse speed, and the cap).
const LAG_PER_PX := 0.0009
const LAG_MAX_HIP := 2.4
const LAG_MAX_ADS := 0.7
## Breathing + hand tremor, degrees for a gun with sway 1.0 aimed, standing still and rested.
const BREATH_DEG := 0.16
const BREATH_HOLD_MAX := 4.0     ## seconds a breath can be held (Shift while aiming: the player cannot sprint and aim)
const BREATH_GASP := 2.5         ## seconds of heavy sway after holding it too long
## Muzzle reach from the eye (m) by gun; a wall closer than this pushes the gun back and down and blocks the shot.
const REACH := {"pistol": 0.55, "smg": 0.62, "m4": 0.85, "shotgun": 0.95,
	"glock": 0.52, "revolver": 0.58, "apc9": 0.7, "akm": 0.9, "rem700": 1.1, "sawedoff": 0.7}
const OBSTRUCT_BLOCK := 0.55     ## obstruction above which the gun cannot fire or aim
## Bodycam head motion (camera position / roll; never the view direction, so aim is unaffected)
const CAM_BOB_WALK := 0.011
const CAM_BOB_SPRINT := 0.026
const CAM_STRAFE_ROLL := 1.1     ## degrees at full strafe speed
const ShotFx := preload("res://scripts/weapons/shot_fx.gd")
const GunAudio = preload("res://scripts/weapons/gun_audio.gd")

var player: Player
var camera: Camera3D

## Each slot: {"id": String, "mag": int, "chambered": bool}
var slots: Array = []
var current_slot: int = -1
var state: State = State.READY
var aiming: bool = false

var _cooldown: float = 0.0
var _reload_timer: float = 0.0
var _reload_total: float = 0.0
var _reload_phase: int = 0            # tube guns: -1 hand to the pouch, 0 loading shells, 1 chambering / hand back
var _switch_total: float = SWITCH_TIME
var _hide_left: float = 0.0           # > 0 while the old gun is being holstered (its viewmodel is still up)
var _switch_timer: float = 0.0
var _shot_index: int = 0
var _shot_idle: float = 0.0
var _recoil_target: Vector2 = Vector2.ZERO
var _recoil_cur: Vector2 = Vector2.ZERO
var _ads: float = 0.0
var _kickback: float = 0.0
var _sway: Vector2 = Vector2.ZERO
var _mouse_rel: Vector2 = Vector2.ZERO
var _bob_t: float = 0.0
var _time: float = 0.0
var _vm: Node3D
var _gun: Node3D
var _hands: Node3D   ## first-person hands + reload animation (scripts/weapons/viewmodel.gd); null on remote peers
var _muzzle: Node3D
var _flash_rig: Node3D   ## muzzle flash (star + side flames + light), see ShotFx.build_flash_rig
var _flash_time: float = 0.0
var _enabled: bool = false
## realism state
## Free aim, weapon-on-wall and the sprint-out lock. Off = the gun sits exactly on the view axis (tests that measure
## sight / impact geometry against the screen centre); t_handling covers it on.
var realism_enabled: bool = true
var holding_breath: bool = false
var _vm_kick_pos: Vector3 = Vector3.ZERO     ## viewmodel recoil spring (m): x right, y up, z back
var _vm_kick_pos_v: Vector3 = Vector3.ZERO
var _vm_kick_rot: Vector3 = Vector3.ZERO     ## radians: x muzzle up, y yaw, z roll
var _vm_kick_rot_v: Vector3 = Vector3.ZERO
var _cam_roll: float = 0.0
var _cam_roll_v: float = 0.0
var _strafe_roll: float = 0.0
var _fov_punch: float = 0.0
var _shake: float = 0.0
var _lag: Vector2 = Vector2.ZERO             ## free-aim lag, degrees (x right, y up)
var _lag_v: Vector2 = Vector2.ZERO
var _breath: Vector2 = Vector2.ZERO          ## breathing / tremor offset, degrees
var _breath_t: float = 0.0
var _breath_hold: float = 0.0
var _breath_gasp: float = 0.0
var _fatigue: float = 0.0                    ## 0..1, builds while sprinting
var _sprint_lock: float = 0.0
var _obstruct: float = 0.0                   ## 0 free .. 1 gun shoved right back by a wall
var _was_on_floor: bool = true
var _air_vy: float = 0.0
var _head_bob_t: float = 0.0
var _noise: FastNoiseLite
var _mouse_look: Vector2 = Vector2.ZERO


func setup(p_player: Player, p_camera: Camera3D, enabled: bool) -> void:
	player = p_player
	camera = p_camera
	_enabled = enabled
	_vm = Node3D.new()
	_vm.name = "ViewModel"
	_vm.position = HIP_POS
	add_child(_vm)
	_noise = FastNoiseLite.new()
	_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX
	_noise.frequency = 0.9
	_noise.seed = 7
	visible = enabled
	set_process(enabled)
	set_process_unhandled_input(enabled)
	if enabled and not InputMap.has_action("fire_mode"):
		InputMap.add_action("fire_mode")
		var ev := InputEventKey.new()
		ev.physical_keycode = KEY_X
		InputMap.action_add_event("fire_mode", ev)


# ------------------------------------------------------------------ public API

func weapon_data() -> WeaponData:
	if current_slot < 0 or current_slot >= slots.size():
		return null
	return WeaponDB.get_weapon(str(slots[current_slot]["id"]))


func has_weapon(id: String) -> bool:
	return _find_slot(id) >= 0


func weapon_ids() -> Array:
	var out: Array = []
	for s in slots:
		out.append(str(s["id"]))
	return out


## Adds a weapon (loaded by default). Returns its slot index or -1 for an unknown id.
func give_weapon(id: String, loaded: bool = true) -> int:
	if not WeaponDB.has_weapon(id):
		return -1
	var existing := _find_slot(id)
	if existing >= 0:
		return existing
	var wd := WeaponDB.get_weapon(id)
	var s := {"id": id, "mag": wd.mag_size - 1 if loaded else 0, "chambered": loaded}
	if wd.revolver:
		s = {"id": id, "mag": wd.mag_size if loaded else 0, "chambered": false}   # all six in the cylinder, no "+1"
	slots.append(s)
	var idx := slots.size() - 1
	if current_slot < 0:
		equip(idx)
	return idx


## Fills every carried gun's magazine (spawn kit / respawn); the reserve is not touched.
func refill_all_mags() -> void:
	for s in slots:
		var wd := WeaponDB.get_weapon(str(s["id"]))
		if wd == null:
			continue
		if wd.revolver:
			s["mag"] = wd.mag_size
			s["chambered"] = false
		else:
			s["mag"] = wd.mag_size - 1
			s["chambered"] = true
	ammo_changed.emit()


## Picks up a found weapon: adds it (loaded) and switches to it when it is new.
## Returns the slot index, or -1 for an unknown id.
func pickup_weapon(id: String, auto_equip: bool = true) -> int:
	if not WeaponDB.has_weapon(id):
		return -1
	var had := has_weapon(id)
	var idx := give_weapon(id)   # never duplicates: returns the existing slot
	if idx >= 0 and not had and auto_equip:
		equip(idx)
	ammo_changed.emit()
	return idx


## Spec sheet of the weapon in hand (empty dict when unarmed): ammo type, drop,
## reload times, rpm. Includes the live reload time for the current magazine state.
func inspect_current() -> Dictionary:
	var wd := weapon_data()
	if wd == null:
		return {}
	var d := wd.inspect()
	var s: Dictionary = slots[current_slot]
	d["mag"] = int(s["mag"])
	d["chambered"] = bool(s["chambered"])
	d["reload_now"] = wd.reload_time(not bool(s["chambered"]), wd.mag_size - int(s["mag"]))
	return d


func remove_weapon(id: String) -> void:
	var idx := _find_slot(id)
	if idx < 0:
		return
	slots.remove_at(idx)
	if idx == current_slot:
		current_slot = -1
		_clear_viewmodel()
		state = State.READY
		var nxt := 0
		if player != null and player.has_method("fallback_weapon_slot"):
			nxt = int(player.call("fallback_weapon_slot"))   # only a gun that sits in a gun slot, never one from the bag
		if nxt >= 0 and nxt < slots.size():
			equip(nxt)
		else:
			weapon_changed.emit("")
	elif idx < current_slot:
		current_slot -= 1
	ammo_changed.emit()


func equip(idx: int) -> void:
	if idx < 0 or idx >= slots.size() or idx == current_slot:
		return
	var had_gun := current_slot >= 0 and _hands != null and is_instance_valid(_hands)
	if state == State.RELOADING and _hands != null:
		_hands.cancel()
	current_slot = idx
	state = State.SWITCHING
	_reload_timer = 0.0
	_shot_index = 0
	_recoil_target = Vector2.ZERO
	var wd := weapon_data()
	_switch_total = maxf(wd.draw_time if (wd != null and _enabled) else SWITCH_TIME, 0.05)
	if had_gun:
		# holster the old gun (Hide clip), then build and draw the new one
		_hide_left = HIDE_TIME
		_hands.play_hide(HIDE_TIME)
		_switch_timer = HIDE_TIME + _switch_total
	else:
		_hide_left = 0.0
		_switch_timer = _switch_total
		_build_viewmodel()
	weapon_changed.emit(str(slots[idx]["id"]))
	ammo_changed.emit()


## Puts the gun in hand away (empty hands: melee drawn, or the gun went into a bag).
func holster() -> void:
	if current_slot < 0:
		return
	if state == State.RELOADING and _hands != null:
		_hands.cancel()
	current_slot = -1
	state = State.READY
	aiming = false
	_hide_left = 0.0
	_clear_viewmodel()
	weapon_changed.emit("")
	ammo_changed.emit()


func equip_next(step: int) -> void:
	if slots.size() < 2:
		return
	equip(posmod(current_slot + step, slots.size()))


## HUD-friendly snapshot.
func status() -> Dictionary:
	var wd := weapon_data()
	if wd == null:
		return {"weapon": "", "name": "", "mag": 0, "chambered": false, "reserve": 0, "state": int(state)}
	var s: Dictionary = slots[current_slot]
	return {
		"weapon": wd.id, "name": wd.display_name, "mag": int(s["mag"]),
		"chambered": bool(s["chambered"]), "reserve": player.count_item(wd.caliber),
		"state": int(state), "auto": is_full_auto(), "tube": wd.per_round_reload, "selector": wd.automatic,
	}


## Full auto right now: an automatic gun whose selector is not on semi (X toggles it).
func is_full_auto() -> bool:
	var wd := weapon_data()
	if wd == null or not wd.automatic:
		return false
	return not bool((slots[current_slot] as Dictionary).get("semi", false))


## X: flips an automatic gun between full auto and semi. Returns the new mode (true = auto), or false for a gun
## without a selector.
func toggle_fire_mode() -> bool:
	var wd := weapon_data()
	if wd == null or not wd.automatic:
		return false
	var s: Dictionary = slots[current_slot]
	s["semi"] = not bool(s.get("semi", false))
	GunAudio.dry(self, false)
	if player != null and player.has_method("notice_msg"):
		player.call("notice_msg", "Fire mode: %s" % ("SEMI" if bool(s["semi"]) else "AUTO"))
	ammo_changed.emit()
	return not bool(s["semi"])


## The gun is shoved against a wall (low ready): it cannot fire or aim, and the crosshair hides.
func is_obstructed() -> bool:
	return realism_enabled and _obstruct >= OBSTRUCT_BLOCK


## Where the barrel points off the view centre, degrees (x right, y up): free-aim lag + breathing. The crosshair
## is drawn there and every round goes there.
func aim_offset_deg() -> Vector2:
	if not realism_enabled or player == null or bool(player.get("third_person")):
		return Vector2.ZERO
	return _lag + _breath


func start_reload() -> bool:
	var wd := weapon_data()
	if wd == null or state != State.READY:
		return false
	var s: Dictionary = slots[current_slot]
	if int(s["mag"]) >= wd.mag_size:
		return false
	if player.count_item(wd.caliber) <= 0:
		return false
	state = State.RELOADING
	_reload_phase = 0
	var empty := not bool(s["chambered"])
	var missing := mini(wd.mag_size - int(s["mag"]), player.count_item(wd.caliber))
	if wd.per_round_reload:
		if wd.reload_start_time > 0.0:
			_reload_phase = -1
			_reload_total = wd.reload_start_time
		else:
			_reload_total = wd.round_time
	else:
		_reload_total = wd.reload_tactical if not empty else wd.reload_empty
	_reload_timer = _reload_total
	reload_started.emit(wd.id, _reload_total)
	var whole := wd.reload_time(empty, missing if wd.per_round_reload else -1)
	if _hands != null:
		_hands.play_reload(wd, empty, missing)
	_sfx("reload", whole, empty)
	return true


func cancel_reload() -> void:
	if _hands != null:
		_hands.cancel()
	if state == State.RELOADING:
		state = State.READY
		_reload_timer = 0.0


# ------------------------------------------------------------------ input

func _unhandled_input(event: InputEvent) -> void:
	if player == null or player.is_dead:
		return
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		_mouse_rel += (event as InputEventMouseMotion).relative
		_mouse_look += (event as InputEventMouseMotion).relative
	elif event is InputEventMouseButton and event.pressed and not _build_mode_active():
		var mb := event as InputEventMouseButton
		var step := -1 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else (1 if mb.button_index == MOUSE_BUTTON_WHEEL_DOWN else 0)
		if step != 0:
			if player.has_method("hotbar_cycle"):
				player.call("hotbar_cycle", step)   # primary / sling / holster / melee that are filled
			else:
				equip_next(step)
	if _build_mode_active():
		return   # number keys select building pieces in build mode
	if event.is_action_pressed("fire_mode"):
		toggle_fire_mode()
	for i in range(MAX_SLOT_KEYS):
		if event.is_action_pressed("slot_%d" % (i + 1)):
			if player.has_method("hotbar_select"):
				player.call("hotbar_select", i + 1)
			else:
				equip(i)


func _process(delta: float) -> void:
	if player == null:
		return
	_time += delta
	var wd := weapon_data()
	_vm.visible = wd != null and not player.is_dead
	_update_timers(delta, wd)
	if wd != null and not player.is_dead:
		_handle_actions(wd)
	_update_recoil(delta, wd)
	if _enabled:
		_update_handling(delta, wd)
	_update_viewmodel(delta, wd)


func _update_timers(delta: float, wd: WeaponData) -> void:
	_cooldown = maxf(0.0, _cooldown - delta)
	_shot_idle += delta
	if _shot_idle > 0.3:
		_shot_index = 0
	if _hide_left > 0.0:
		_hide_left -= delta
		if _hide_left <= 0.0:
			_build_viewmodel()
	if state == State.SWITCHING:
		_switch_timer -= delta
		if _switch_timer <= 0.0:
			state = State.READY
	elif state == State.RELOADING and wd != null:
		_reload_timer -= delta
		if _reload_timer <= 0.0:
			_advance_reload(wd)
	if _flash_time > 0.0:
		_flash_time -= delta
		if _flash_time <= 0.0:
			ShotFx.show_flash(_flash_rig, false)


## True while the Building autoload is in build mode (left/right click build or remove).
func _build_mode_active() -> bool:
	var b := get_node_or_null("/root/Building")
	return b != null and bool(b.get("build_mode"))


func _handle_actions(wd: WeaponData) -> void:
	var captured := Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
	var building := _build_mode_active()
	aiming = captured and not building and Input.is_action_pressed("aim") and state != State.RELOADING \
		and state != State.SWITCHING and not player.is_sprinting and (_obstruct < OBSTRUCT_BLOCK or not realism_enabled)
	# hold breath: Shift does nothing else while aiming (aiming and sprinting exclude each other)
	holding_breath = aiming and _breath_gasp <= 0.0 and Input.is_action_pressed("sprint") and _breath_hold < BREATH_HOLD_MAX
	if Input.is_action_just_pressed("reload") and not building:   # in build mode R rotates the piece
		start_reload()
	if not captured or building:
		return
	var wants_fire := Input.is_action_pressed("fire") if is_full_auto() else Input.is_action_just_pressed("fire")
	if not wants_fire or _cooldown > 0.0:
		return
	if state == State.SWITCHING:
		return
	if state == State.RELOADING:
		# Tube-fed guns can be interrupted by a shot if a round is chambered.
		if wd.per_round_reload and _reload_phase <= 0 and bool(slots[current_slot]["chambered"]):
			cancel_reload()
		else:
			return
	_try_fire(wd)


# ------------------------------------------------------------------ firing

func _try_fire(wd: WeaponData) -> void:
	if _enabled and realism_enabled and (_sprint_lock > 0.0 or _obstruct >= OBSTRUCT_BLOCK):
		return   # the gun is still coming up out of a sprint, or it is shoved against a wall
	var s: Dictionary = slots[current_slot]
	if wd.revolver:
		# double action: every pull turns the cylinder and fires the next round; an empty cylinder clicks / reloads
		s["chambered"] = false
		if int(s["mag"]) <= 0:
			if not start_reload():
				dry_fire.emit()
				_cooldown = 0.25
			return
		s["mag"] = int(s["mag"]) - 1
		_cooldown = wd.seconds_between_shots()
		_fire_shot(wd)
		ammo_changed.emit()
		return
	if not bool(s["chambered"]):
		if int(s["mag"]) > 0:
			if wd.per_round_reload:
				# Interrupted tube reload with nothing chambered: rack the pump first.
				state = State.RELOADING
				_reload_phase = 1
				_reload_total = wd.chamber_time
				_reload_timer = wd.chamber_time
				reload_started.emit(wd.id, _reload_total)
				if _hands != null:
					_hands.play_rack(wd)
				_sfx("rack", wd.chamber_time, true)
			else:
				_chamber(s)
				ammo_changed.emit()
		elif not start_reload():
			dry_fire.emit()
			GunAudio.dry(self, false)
			_cooldown = 0.25
		else:
			pass
		return
	s["chambered"] = false
	if int(s["mag"]) > 0:
		s["mag"] = int(s["mag"]) - 1
		s["chambered"] = true
	_cooldown = wd.seconds_between_shots()
	_fire_shot(wd)
	ammo_changed.emit()


## Fires one trigger pull. Every pellet first picks its direction inside the spread cone around the
## crosshair ray of the camera the player looks through (the drawn crosshair is that same cone), finds the
## world point that ray hits, then launches a traveling Bullet from the muzzle on the ballistic arc that
## passes exactly through that point (gravity drop compensated). So with no spread the round lands on the
## crosshair centre at any distance, and with spread it lands inside the drawn gap. The same launch goes to
## remote peers (visual copies); recoil, flash and noise come only after every direction is fixed.
func _fire_shot(wd: WeaponData) -> void:
	var cam_t := camera.global_transform
	var view := view_transform()
	# free aim: the round leaves along the barrel, which trails fast turns and moves with the breath
	var off := aim_offset_deg()
	if off != Vector2.ZERO:
		view.basis = view.basis * Basis.from_euler(Vector3(deg_to_rad(off.y), deg_to_rad(-off.x), 0.0))
	var mask := WORLD_MASK | ZOMBIE_MASK
	if pvp_enabled:
		mask |= PLAYER_MASK
	var exclude: Array[RID] = [player.get_rid()]
	var fwd := -view.basis.z
	var origin := _launch_origin(cam_t, mask, exclude)
	# point blank: the muzzle can reach past the point under the crosshair; then the round leaves the eye
	var centre := _aim_point(view, fwd, wd, mask, exclude)
	if (centre - origin).dot(fwd) < 0.05:
		origin = cam_t.origin
	var spread := _current_spread(wd)
	var g := GRAVITY * wd.gravity_scale
	var shot: Dictionary = {}
	var velocities := PackedVector3Array()
	# in third person the viewmodel is hidden: the tracer starts at the body's gun instead
	var vis_start: Vector3 = player.shot_visual_origin() if player.has_method("shot_visual_origin") else Vector3.INF
	for i in range(wd.pellets):
		var target := centre if spread <= 0.0 else _aim_point(view, _spread_dir(view.basis, spread), wd, mask, exclude)
		var v := ballistic_velocity(origin, target, wd.muzzle_velocity, g)
		velocities.append(v)
		var b := Bullet.launch(self, origin, v, g, wd.max_range)
		b.arm(wd, self, shot, exclude, pvp_enabled)
		if vis_start != Vector3.INF:
			b.set_visual_start(vis_start)
		elif _muzzle != null and origin.is_equal_approx(_muzzle.global_position):
			b.follow_muzzle(_muzzle)
	var aim_dir := velocities[0].normalized() if velocities.size() > 0 else fwd
	# recoil: part is permanent for this burst, part is recoverable kick
	var kick := wd.kick_for_shot(_shot_index) * _recoil_mult()
	_kick_visuals(wd, kick)
	var perm := wd.recoil_permanent
	player.apply_look_delta(kick.x * perm, kick.y * perm)
	_recoil_target += kick * (1.0 - perm)
	_shot_index += 1
	_shot_idle = 0.0
	# viewmodel slams back and pitches up with every shot (scaled by the weapon's recoil_scale)
	_kickback = minf(_kickback + (0.045 + wd.recoil_pitch * 0.006) * wd.recoil_scale, 0.2)
	_flash()
	var s: Dictionary = slots[current_slot]
	if _hands != null:
		_hands.play_fire(not bool(s["chambered"]) and int(s["mag"]) == 0, wd.seconds_between_shots())
	GunAudio.shot(self, wd.id, false)
	_shot_effects(wd, aim_dir)
	player.emit_noise(player.global_position, wd.noise_radius)
	player.broadcast_shot(origin, velocities, g, wd.max_range, wd.id)
	shot_fired.emit(wd.id)


## Felt recoil: steadier aimed and crouched, wilder on the move, in the air or out of breath.
func _recoil_mult() -> float:
	var m := 1.0
	if aiming:
		m *= 0.8
	if player.crouching:
		m *= 0.85
	if not player.is_on_floor():
		m *= 1.4
	m *= 1.0 + 0.2 * player.speed_ratio()
	m *= 1.0 + 0.25 * _fatigue
	return m


## Visual recoil on top of the pack's fire clip: the whole rig is shoved back, flips up and rolls on a spring, the
## view rolls a touch and shakes, the FOV punches. None of it moves the point of aim (that is the camera climb above).
func _kick_visuals(wd: WeaponData, kick: Vector2) -> void:
	if not _enabled:
		return
	var kp := absf(kick.y)
	var heavy := clampf(sqrt(kp) * 0.6, 0.4, 1.8)
	var vis := 0.5 if aiming else 1.0
	_vm_kick_pos_v += Vector3(randf_range(-0.06, 0.06) * heavy, 0.1 * heavy, 0.9 * heavy) * vis
	_vm_kick_rot_v += Vector3(2.6 * heavy * vis, (kick.x * 0.12 + randf_range(-0.4, 0.4)) * heavy, randf_range(-1.4, 1.4) * heavy)
	_cam_roll_v += deg_to_rad(0.3 * kp) * 21.0 * (1.0 if randf() < 0.5 else -1.0)
	_shake = minf(1.0, _shake + 0.1 * heavy)
	_fov_punch = minf(_fov_punch + kp * (0.15 if aiming else 0.3), 3.5)
	# a shot shoves the barrel off line a little too: the next round needs the sights brought back
	_lag_v += Vector2(randf_range(-1.0, 1.0) * 2.0, 3.0) * heavy * (0.4 if aiming else 1.0)


## Brass out of the ejection port (cosmetic, local view; no muzzle smoke). Revolvers keep their
## empties in the cylinder; pump and bolt guns throw the case when the action is worked, a beat later.
func _shot_effects(wd: WeaponData, aim_dir: Vector3) -> void:
	var gun := _gun
	if player.has_method("shot_visual_gun") and player.shot_visual_gun() != null:
		gun = player.shot_visual_gun()
		var gm := GunMesh.muzzle_of(gun)
		if gm != null:
			ShotFx.world_flash(self, gm.global_position, aim_dir, 1.5)
	if gun == null:
		return
	var prof: Dictionary = gun.get_meta("vm_profile", {})
	if bool(prof.get("revolver", false)) or wd.revolver:
		return   # a revolver / double barrel keeps its empties until it is reloaded
	var delay := 0.0
	if wd.per_round_reload or wd.fire_rate_rpm < 100.0:
		delay = clampf(wd.seconds_between_shots() * 0.45, 0.2, 0.6)   # pump / bolt cycle
	var vel: Vector3 = player.velocity if player is CharacterBody3D else Vector3.ZERO
	if delay <= 0.0:
		ShotFx.eject_casing(self, gun, wd.caliber, vel)
	else:
		# ids, not references: the gun (or this player) may be freed before the action is worked
		get_tree().create_timer(delay).timeout.connect(
			_eject_later.bind(gun.get_instance_id(), player.get_instance_id(), wd.caliber))


static func _eject_later(gun_id: int, player_id: int, caliber: String) -> void:
	var gun := instance_from_id(gun_id) as Node3D
	var p := instance_from_id(player_id) as CharacterBody3D
	if gun != null and p != null and gun.is_inside_tree():
		ShotFx.eject_casing(gun, gun, caliber, p.velocity)


## Where bullets start: the muzzle, unless the muzzle pokes through a wall (then the eye, so shots
## cannot pass through geometry the player is pressed against).
func _launch_origin(cam_t: Transform3D, mask: int, exclude: Array[RID]) -> Vector3:
	if _muzzle == null:
		return cam_t.origin
	var muzzle_pos := _muzzle.global_position
	var q := PhysicsRayQueryParameters3D.create(cam_t.origin, muzzle_pos, mask, exclude)
	if not get_world_3d().direct_space_state.intersect_ray(q).is_empty():
		return cam_t.origin
	return muzzle_pos


## Transform of the camera the player is looking through: its screen centre is the crosshair. First
## person: the head camera. Third person: the shoulder camera (the head camera only follows it a frame late).
func view_transform() -> Transform3D:
	var tp: Camera3D = player.get("_tp_camera") if player != null else null
	if player != null and bool(player.get("third_person")) and tp != null and tp.is_inside_tree():
		return tp.global_transform.orthonormalized()
	return camera.global_transform.orthonormalized()


## The world point along a crosshair ray `dir` from the view camera: the first thing it hits, or the far
## end of range. A third-person ray only counts from level with the head, so nothing between the shoulder
## camera and the player (e.g. a zombie behind) is picked.
func _aim_point(view: Transform3D, dir: Vector3, wd: WeaponData, mask: int, exclude: Array[RID]) -> Vector3:
	var start := view.origin
	var skip := (camera.global_position - view.origin).dot(dir)
	if skip > 0.0:
		start += dir * skip
	var far := start + dir * wd.max_range
	var q := PhysicsRayQueryParameters3D.create(start, far, mask, exclude)
	var res := get_world_3d().direct_space_state.intersect_ray(q)
	if res.is_empty():
		return far
	return res["position"]


## Launch velocity (length `speed`) whose gravity arc from `from` passes exactly through `to`: the flatter of
## the two ballistic solutions. Out of reach (never at game ranges) it uses the farthest-reaching angle.
static func ballistic_velocity(from: Vector3, to: Vector3, speed: float, g: float) -> Vector3:
	var d := to - from
	var hz := Vector2(d.x, d.z)
	var x := hz.length()
	if g <= 0.0 or x < 0.0001:
		return d.normalized() * speed
	# tan(theta) solves a*T^2 - x*T + (y + a) = 0 with a = g x^2 / (2 v^2); the stable form of the smaller root
	var a := g * x * x / (2.0 * speed * speed)
	var c := d.y + a
	var disc := x * x - 4.0 * a * c
	var tan_t := x / (2.0 * a) if disc < 0.0 else 2.0 * c / (x + sqrt(disc))
	var cos_t := 1.0 / sqrt(1.0 + tan_t * tan_t)
	var hd := hz / x
	return Vector3(hd.x * cos_t, tan_t * cos_t, hd.y * cos_t) * speed


## How far the gun is raised to the eye: 0 at the hip, 1 fully aimed down sights (eases with WeaponData.ads_time).
## The crosshair fades out with it.
func ads_amount() -> float:
	return _ads


## Current spread cone half angle in degrees for the weapon in hand (0 when unarmed); the HUD crosshair
## draws exactly this cone.
func current_spread_deg() -> float:
	var wd := weapon_data()
	if wd == null or player == null:
		return 0.0
	return _current_spread(wd)


func _current_spread(wd: WeaponData) -> float:
	var s := wd.spread_deg
	if aiming:
		s *= wd.ads_spread_mult
	if player.crouching:
		s *= 0.7
	s += wd.move_spread_deg * player.speed_ratio()
	if not player.is_on_floor():
		s += 3.0
	return s


static func _spread_dir(basis: Basis, cone_deg: float) -> Vector3:
	var ang := tan(deg_to_rad(cone_deg))
	var theta := randf() * TAU
	var r := sqrt(randf()) * ang
	var d := -basis.z + basis.x * cos(theta) * r + basis.y * sin(theta) * r
	return d.normalized()


## Damage multiplier for a bullet that has flown `dist` metres (used by Bullet).
static func _falloff(wd: WeaponData, dist: float) -> float:
	if dist <= wd.falloff_start:
		return 1.0
	var k := clampf((dist - wd.falloff_start) / maxf(wd.falloff_end - wd.falloff_start, 0.01), 0.0, 1.0)
	return lerpf(1.0, wd.min_damage_frac, k)


## Called by this controller's own Bullets when one strikes a damageable body. `shot` is shared by the
## pellets of one trigger pull so a shotgun blast shows one hit marker per target, not one per pellet.
func apply_bullet_hit(col: Object, damage: float, head: bool, hit_pos: Vector3, dir: Vector3, shot: Dictionary) -> void:
	if not is_instance_valid(col) or player == null or not is_instance_valid(player):
		return
	var attacker := player.get_multiplayer_authority()
	if col.has_method("request_hit"):
		# zombies also get the hit point (dismemberment regions) and shot direction (blood/knockback)
		col.call("request_hit", damage, head, attacker, hit_pos, dir)
	else:
		col.call("request_damage", damage, head, attacker)
	var key := col.get_instance_id()
	if not shot.has(key) or (head and not bool(shot[key])):
		shot[key] = head
		hit_confirmed.emit(head)


# ------------------------------------------------------------------ reload

func _advance_reload(wd: WeaponData) -> void:
	var s: Dictionary = slots[current_slot]
	if wd.per_round_reload:
		if _reload_phase == -1:
			# hand reached the pouch: start pushing shells
			_reload_phase = 0
			_reload_total = wd.round_time
			_reload_timer = wd.round_time
			return
		if _reload_phase == 1:
			if not wd.revolver:
				_chamber(s)
			_finish_reload()
			return
		var got := player.remove_item(wd.caliber, 1)
		if got > 0:
			s["mag"] = int(s["mag"]) + 1
			_sfx("shell", 0.0, false)   # the shell clicks into the tube
		ammo_changed.emit()
		if got == 0 or int(s["mag"]) >= wd.mag_size or player.count_item(wd.caliber) <= 0:
			# last shell in: rack the pump if nothing is chambered, otherwise just bring the hand back
			_reload_phase = 1
			_reload_total = wd.chamber_time if not bool(s["chambered"]) else wd.reload_end_time
			_reload_timer = _reload_total
			if _reload_total <= 0.0:
				_advance_reload(wd)
		else:
			_reload_timer = wd.round_time
		return
	var room := wd.mag_size - int(s["mag"])
	var removed := player.remove_item(wd.caliber, room)
	s["mag"] = int(s["mag"]) + removed
	if wd.revolver:
		s["chambered"] = false   # the cylinder holds every round; nothing extra is chambered
	elif not bool(s["chambered"]) and int(s["mag"]) > 0:
		_chamber(s)
	_finish_reload()


func _chamber(s: Dictionary) -> void:
	if int(s["mag"]) > 0:
		s["mag"] = int(s["mag"]) - 1
		s["chambered"] = true


func _finish_reload() -> void:
	if _hands != null:
		_hands.cancel()
	state = State.READY
	_reload_timer = 0.0
	ammo_changed.emit()


# ------------------------------------------------------------------ recoil / viewmodel

func _update_recoil(delta: float, wd: WeaponData) -> void:
	var prev := _recoil_cur
	_recoil_cur = _recoil_cur.lerp(_recoil_target, clampf(delta * 30.0, 0.0, 1.0))
	var d := _recoil_cur - prev
	if d.length_squared() > 0.0:
		player.apply_look_delta(d.x, d.y)
	if _shot_idle > 0.05:
		var rec := (wd.recoil_recovery if wd != null else 6.0) * delta
		_recoil_target = _recoil_target.move_toward(Vector2.ZERO, rec)
	_kickback = move_toward(_kickback, 0.0, delta * 0.5)
	if not _enabled:
		return
	var steps := clampi(int(ceil(delta / (1.0 / 240.0))), 1, 16)
	var h := delta / float(steps)
	for i in range(steps):
		_vm_kick_pos_v += (-VM_SPRING_K * _vm_kick_pos - VM_SPRING_C * _vm_kick_pos_v) * h
		_vm_kick_pos += _vm_kick_pos_v * h
		_vm_kick_rot_v += (-VM_SPRING_K * _vm_kick_rot - VM_SPRING_C * _vm_kick_rot_v) * h
		_vm_kick_rot += _vm_kick_rot_v * h
		_cam_roll_v += (-ROLL_SPRING_K * _cam_roll - ROLL_SPRING_C * _cam_roll_v) * h
		_cam_roll += _cam_roll_v * h
	_vm_kick_pos = Vector3(clampf(_vm_kick_pos.x, -0.03, 0.03), clampf(_vm_kick_pos.y, -0.05, 0.03), clampf(_vm_kick_pos.z, -0.02, 0.09))
	_vm_kick_rot = Vector3(clampf(_vm_kick_rot.x, -0.12, 0.3), clampf(_vm_kick_rot.y, -0.12, 0.12), clampf(_vm_kick_rot.z, -0.2, 0.2))
	_cam_roll = clampf(_cam_roll, -0.07, 0.07)
	_shake = move_toward(_shake, 0.0, 2.5 * delta)
	_fov_punch = lerpf(_fov_punch, 0.0, clampf(delta * 14.0, 0.0, 1.0))


## Free-aim lag, breathing, fatigue, breath holding, sprint-out lock, landing jolts, weapon-on-wall and the bodycam
## head motion. Local player only.
func _update_handling(delta: float, wd: WeaponData) -> void:
	var mass := wd.weight if wd != null else 1.0
	# --- fatigue and the sprint-out lock
	if player.is_sprinting:
		_fatigue = minf(1.0, _fatigue + 0.3 * delta)
		_sprint_lock = 0.12 + mass * 0.04
	else:
		_fatigue = maxf(0.0, _fatigue - 0.12 * delta)
		_sprint_lock = maxf(0.0, _sprint_lock - delta)
	# --- breath
	if not aiming:
		holding_breath = false
	if holding_breath:
		_breath_hold += delta
		if _breath_hold >= BREATH_HOLD_MAX:
			holding_breath = false
			_breath_gasp = BREATH_GASP
	else:
		_breath_hold = maxf(0.0, _breath_hold - delta * 1.5)
	_breath_gasp = maxf(0.0, _breath_gasp - delta)
	# --- free-aim lag: the gun trails the view on a spring (mouse speed in, degrees out)
	var mouse_vel := _mouse_look / maxf(delta, 0.001)
	_mouse_look = Vector2.ZERO
	var ads_k := lerpf(1.0, 0.3, _ads)
	var cap := lerpf(LAG_MAX_HIP, LAG_MAX_ADS, _ads)
	var lag_target := (Vector2(-mouse_vel.x, mouse_vel.y) * LAG_PER_PX * ads_k * (0.7 + mass * 0.12)).limit_length(cap)
	var k := 90.0 / (0.6 + mass * 0.15)
	var c := 2.0 * sqrt(k) * 0.72
	_lag_v += ((lag_target - _lag) * k - _lag_v * c) * delta
	_lag += _lag_v * delta
	_lag = _lag.limit_length(cap * 1.3)
	# --- breathing figure eight + tremor
	var amp := BREATH_DEG * (wd.sway if wd != null else 1.0)
	if player.crouching:
		amp *= 0.6
	amp *= 1.0 + 2.0 * _fatigue
	amp *= 1.0 + 1.2 * player.speed_ratio()
	amp *= lerpf(1.4, 1.0, _ads)
	var rate := 0.28 + 0.35 * _fatigue
	if holding_breath:
		amp *= 0.15
		rate *= 0.25
	if _breath_gasp > 0.0:
		amp *= 1.0 + 1.3 * (_breath_gasp / BREATH_GASP)
		rate *= 1.8
	_breath_t += delta * rate * TAU
	var tremor := Vector2(_noise.get_noise_1d(_time * 1.7), _noise.get_noise_1d(_time * 1.7 + 100.0)) * 0.7
	var target := Vector2(sin(_breath_t) * amp, sin(_breath_t * 2.0) * amp * 0.5 - absf(cos(_breath_t)) * amp * 0.25) + tremor * amp
	_breath = _breath.lerp(target, clampf(delta * 6.0, 0.0, 1.0))
	if player.is_dead or wd == null:
		_lag = Vector2.ZERO
		_breath = Vector2.ZERO
	# --- landing / jumping jolts
	var on_floor := player.is_on_floor()
	if not on_floor:
		_air_vy = player.velocity.y
		if _was_on_floor and player.velocity.y > 0.5:
			_vm_kick_pos_v.y -= 0.4
			_vm_kick_rot_v.x -= 0.6
	elif not _was_on_floor:
		var hit := clampf(-_air_vy * 0.12, 0.15, 1.0)
		_vm_kick_pos_v.y -= hit
		_vm_kick_rot_v.x -= hit * 1.4
		_vm_kick_rot_v.z += randf_range(-0.5, 0.5) * hit
		_lag_v.y -= hit * 8.0
	_was_on_floor = on_floor
	# --- weapon on a wall: the muzzle would poke through, so the gun is pulled back and canted down
	var want_obs := 0.0
	if wd != null and camera != null and camera.is_inside_tree():
		var reach: float = REACH.get(wd.id, 0.8)
		var fwd := -camera.global_transform.basis.z
		var q := PhysicsRayQueryParameters3D.create(camera.global_position, camera.global_position + fwd * reach, WORLD_MASK, [player.get_rid()])
		var res := get_world_3d().direct_space_state.intersect_ray(q)
		if not res.is_empty():
			var d := camera.global_position.distance_to(res["position"])
			want_obs = clampf((reach - d) / 0.35, 0.0, 1.0)
	_obstruct = move_toward(_obstruct, want_obs, delta * 5.0)
	# --- bodycam head motion: step bob and strafe lean on the camera position / roll (view direction untouched)
	if camera != null and camera.current and not bool(player.get("third_person")):
		var spd := player.speed_ratio() if on_floor else 0.0
		if spd > 0.05:
			_head_bob_t += delta * (7.0 + 6.0 * spd)
		var bob := (CAM_BOB_SPRINT if player.is_sprinting else CAM_BOB_WALK) * spd * lerpf(1.0, 0.35, _ads)
		var lv := player.global_transform.basis.inverse() * player.velocity
		_strafe_roll = lerpf(_strafe_roll, -clampf(lv.x / 5.0, -1.0, 1.0) * deg_to_rad(CAM_STRAFE_ROLL), clampf(delta * 6.0, 0.0, 1.0))
		var sh := _shake * _shake
		camera.position = Vector3(cos(_head_bob_t) * bob * 0.6 + _noise.get_noise_1d(_time * 40.0 + 300.0) * sh * 0.01,
			absf(sin(_head_bob_t)) * bob - bob * 0.5 + _noise.get_noise_1d(_time * 40.0 + 600.0) * sh * 0.01, 0.0)
		camera.rotation.z = _cam_roll + _strafe_roll


## Places the first-person gun each frame: hip/ADS blend, sway, bob, kick, reload/switch dip and sprint pose. At rest
## and in ADS the barrel stays parallel to the view axis, so its line vanishes at the crosshair (no hip yaw).
func _update_viewmodel(delta: float, wd: WeaponData) -> void:
	var ads_time := wd.ads_time if wd != null else 0.15
	_ads = move_toward(_ads, 1.0 if aiming else 0.0, delta / maxf(ads_time, 0.01))
	var ease_ads := _ads * _ads * (3.0 - 2.0 * _ads)
	if _hands != null and is_instance_valid(_hands):
		_update_arms(delta, wd, ease_ads)
		return
	var ads_pos := Vector3(0.0, -(wd.sight_height if wd != null else 0.07), -0.4)
	var pos := HIP_POS.lerp(ads_pos, ease_ads)
	var sway_mult := wd.sway if wd != null else 1.0
	# mouse-driven sway: the gun lags behind view movement
	var target_sway := Vector2(-_mouse_rel.x, _mouse_rel.y) * 0.0007 * sway_mult
	_mouse_rel = Vector2.ZERO
	_sway = _sway.lerp(target_sway.limit_length(0.06), clampf(delta * 10.0, 0.0, 1.0))
	pos.x += _sway.x * (1.0 - 0.7 * ease_ads)
	pos.y += _sway.y * (1.0 - 0.7 * ease_ads)
	# walk bob and breathing
	var spd := player.speed_ratio()
	if player.is_on_floor() and spd > 0.05:
		_bob_t += delta * (6.0 + 8.0 * spd)
	pos.y += sin(_bob_t * 2.0) * 0.006 * spd * (1.0 - 0.85 * ease_ads)
	pos.x += cos(_bob_t) * 0.008 * spd * (1.0 - 0.85 * ease_ads)
	pos.y += sin(_time * 1.3) * 0.0012 * sway_mult * (1.0 - 0.6 * ease_ads)
	pos.z += _kickback
	# the barrel points straight down the view axis at the hip too; only kick and sway tilt it. In ADS the gun also takes
	# the small pitch that makes its sight line (not its bore) parallel to the view axis.
	var rot := Vector3(_kickback * 4.0 + _sway.y * 0.6, _sway.x * 0.6, _sway.x * 1.2)
	# lower the gun while reloading or switching
	var lower := 0.0
	if state == State.RELOADING and _reload_total > 0.0:
		var prog := 1.0 - clampf(_reload_timer / _reload_total, 0.0, 1.0)
		lower = sin(prog * PI)
	elif state == State.SWITCHING:
		var prog2 := 1.0 - clampf(_switch_timer / SWITCH_TIME, 0.0, 1.0)
		lower = 1.0 - prog2
	# With hands attached the gun only dips a little: the hands do the reload work and must stay on screen.
	var dip := 0.05 if _hands != null else 0.18
	pos.y -= lower * dip
	rot.x -= lower * (0.15 if _hands != null else 0.5)
	rot.z += lower * (0.1 if _hands != null else 0.3)
	if player.is_sprinting and not aiming:
		pos += Vector3(-0.05, -0.04, 0.0)
		rot.y += 0.5
	_vm.position = _vm.position.lerp(pos, clampf(delta * 18.0, 0.0, 1.0))
	_vm.rotation = _vm.rotation.lerp(rot, clampf(delta * 14.0, 0.0, 1.0))
	if camera != null:
		var base_fov := player.base_fov
		var tgt := lerpf(base_fov, wd.ads_fov if wd != null else base_fov, ease_ads)
		camera.fov = tgt


## Viewmodel with the pack arms: the clips place the gun (hip, ADS, reload, fire); this adds mouse sway, the
## per-shot kick (WeaponController recoil: the camera climbs, the gun slams back) and the ADS FOV.
func _update_arms(delta: float, wd: WeaponData, ease_ads: float) -> void:
	var sway_mult := wd.sway if wd != null else 1.0
	var target_sway := Vector2(-_mouse_rel.x, _mouse_rel.y) * 0.0005 * sway_mult
	_mouse_rel = Vector2.ZERO
	_sway = _sway.lerp(target_sway.limit_length(0.04), clampf(delta * 10.0, 0.0, 1.0))
	var k := 1.0 - 0.8 * ease_ads
	var off := aim_offset_deg()
	var ob := _obstruct * _obstruct * (3.0 - 2.0 * _obstruct) if realism_enabled else 0.0
	# the rig turns about the eye by the bore offset, so sights, muzzle and the round all agree
	# against a wall: low ready. The gun turns about the grip (muzzle down and inboard) and comes in towards the
	# chest instead of poking through the wall; a long gun comes back further and dips more than a pistol.
	var long_k: float = clampf(float(REACH.get(wd.id if wd != null else "", 0.6)) / 0.55, 1.0, 1.8)
	var r_ob := Basis.from_euler(Vector3(-0.55 * long_k * ob, 0.35 * ob, 0.3 * ob))
	var grip := Vector3(0.1, -0.2, -0.25)
	var pos := Vector3(_sway.x * k, _sway.y * k, _kickback * 0.15) + _vm_kick_pos \
		+ (grip - r_ob * grip) + Vector3(0.0, -0.02, 0.12 * long_k) * ob
	var rot := Vector3(_sway.y * 0.5 * k + deg_to_rad(off.y) + _vm_kick_rot.x,
		_sway.x * 0.5 * k - deg_to_rad(off.x) + _vm_kick_rot.y, _sway.x * k + _vm_kick_rot.z)
	_vm.transform = Transform3D(Basis.from_euler(rot) * r_ob, pos)
	_hands.set_motion(aiming, _ads, player.speed_ratio() if player.is_on_floor() else 0.0, player.is_sprinting, player.crouching)
	if wd != null and wd.revolver and current_slot >= 0 and current_slot < slots.size():
		_hands.sync_rounds(int(slots[current_slot]["mag"]))   # revolver: cartridges in the cylinder match the rounds left
	if camera != null:
		var fov := lerpf(player.base_fov, wd.ads_fov if wd != null else player.base_fov, ease_ads)
		camera.fov = fov + _fov_punch * (fov / maxf(player.base_fov, 1.0))


## Screen-space check helper for tests: world position of the front sight tip (GunMesh meta "sight"), or INF.
func front_sight_global() -> Vector3:
	if _gun == null or not _gun.has_meta("sight"):
		return Vector3.INF
	var sight = _gun.get_meta("sight")
	if sight is Dictionary and (sight as Dictionary).has("front"):
		return _gun.global_transform * ((sight as Dictionary)["front"] as Vector3)
	return Vector3.INF


func _build_viewmodel() -> void:
	_clear_viewmodel()
	var wd := weapon_data()
	if wd == null:
		return
	_gun = GunMesh.build(wd.model)
	_vm.add_child(_gun)
	_muzzle = GunMesh.muzzle_of(_gun)
	if _enabled:
		_vm.position = Vector3.ZERO
		_vm.rotation = Vector3.ZERO
		_hands = load("res://scripts/weapons/viewmodel.gd").attach(_vm, _gun, wd)
	if _muzzle != null:
		_flash_rig = ShotFx.build_flash_rig(_muzzle, flash_size(wd), flash_light(wd))


func _clear_viewmodel() -> void:
	if _hands != null and is_instance_valid(_hands):
		_hands.queue_free()
	if _gun != null and is_instance_valid(_gun):
		_gun.queue_free()
	_gun = null
	_hands = null
	_hide_left = 0.0
	_muzzle = null
	_flash_rig = null


func _flash() -> void:
	_flash_time = FLASH_TIME
	ShotFx.show_flash(_flash_rig, true)


## Muzzle flash size for a gun (ShotFx.build_flash_rig scale): rifles and the shotgun throw a big fireball, the M1911 a
## short one, and the suppressed Micro Uzi only a small dim flicker at the can (the suppressor eats most of the flash).
static func flash_size(wd: WeaponData) -> float:
	if wd == null:
		return 1.5
	if wd.id == "smg":
		return 0.45
	if wd.pellets > 1:
		return 2.4
	return 1.2 if GunMesh.style(wd.model) == "pistol" else 2.0


## Light energy of the flash (OmniLight); the suppressed Uzi barely lights the scene.
static func flash_light(wd: WeaponData) -> float:
	return 0.35 if wd != null and wd.id == "smg" else 1.6


## Reload / rack / shell sounds for the shooter, and the same event to the other peers.
func _sfx(kind: String, seconds: float, empty: bool) -> void:
	var wd := weapon_data()
	if wd == null:
		return
	if kind == "rack":
		GunAudio.play(self, wd.id, "pump", false, maxf(seconds * 0.26, 0.0))
	elif kind == "shell":
		GunAudio.play(self, wd.id, "shell", false)
	else:
		GunAudio.reload_sfx(self, wd.id, false, seconds, empty)
	if player != null and player.has_method("broadcast_gun_sfx"):
		player.broadcast_gun_sfx(wd.id, kind, seconds, empty)


func _find_slot(id: String) -> int:
	for i in range(slots.size()):
		if str(slots[i]["id"]) == id:
			return i
	return -1

extends VehicleBody3D
## Drivable car built from a Kenney Car Kit model (the same .glb files KenneyDressing uses).
## Baked into scenes/world/baked/vehicles.tscn (exported `kind`), so every peer loads the same cars at the same paths
## (World/Vehicles/Car_N); the model, collider and wheels are built in _ready. No class_name on purpose: callers preload this script.
##
## Interaction: Player's hover ray finds this node (interact + get_prompt), so E enters; Player._interact
## forwards E to us while seated, so E exits. Enter/exit go through the server (any peer -> server validates ->
## _rpc_set_driver to everyone). The driver's peer owns the car physics while driving (multiplayer authority moves
## to them); everyone else sees a frozen kinematic copy that follows the replicated position/rotation.
## The driver's Player is hidden, parked on the seat each physics frame and told `vehicle = self` so it stops walking.

const ModelUtil = preload("res://scripts/world/model_util.gd")
## Kenney Car Kit folder and per-kind fitted height (also read by the bake-only tools/worldgen/kenney_dressing.gd).
const CARS := "res://assets/kenney/cars/"
const CAR_H := {
	"sedan": 1.45, "sedan-sports": 1.35, "hatchback-sports": 1.35, "suv": 1.75, "suv-luxury": 1.75,
	"van": 2.1, "truck": 2.6, "taxi": 1.45, "police": 1.5, "ambulance": 2.3, "delivery": 2.5,
	"garbage-truck": 3.0, "firetruck": 3.1, "tractor": 2.0, "tractor-police": 2.0, "tractor-shovel": 2.4,
	"truck-flat": 2.6, "delivery-flat": 2.5, "race": 1.2, "race-future": 1.2,
}
## Per-kind handling: mass (kg), top speed (m/s), accel (launch engine force per traction wheel per kg; 4 traction
## wheels, so ~4x this in m/s^2 off the line, tapering toward top speed), steer (max wheel angle at low speed, rad),
## grip (lateral acceleration the speed-sensitive steering aims for, m/s^2; lower = tall vehicles that would tip),
## brake (multiplier on the parking brake; driving brakes are a deceleration, so mass-independent).
## Unknown kinds fall back to DEFAULT_SPEC with the old height-based mass.
const DEFAULT_SPEC := {"speed": 48.0, "accel": 1.9, "steer": 0.5, "grip": 9.0, "brake": 1.0}
const SPECS := {
	"sedan": {"mass": 1250.0, "speed": 48.0, "accel": 1.9, "steer": 0.5, "grip": 9.5, "brake": 1.0},
	"taxi": {"mass": 1250.0, "speed": 48.0, "accel": 1.9, "steer": 0.5, "grip": 9.5, "brake": 1.0},
	"sedan-sports": {"mass": 1200.0, "speed": 60.0, "accel": 2.6, "steer": 0.5, "grip": 11.0, "brake": 1.1},
	"hatchback-sports": {"mass": 1150.0, "speed": 56.0, "accel": 2.5, "steer": 0.52, "grip": 11.0, "brake": 1.1},
	"race": {"mass": 1000.0, "speed": 66.0, "accel": 3.0, "steer": 0.5, "grip": 12.0, "brake": 1.2},
	"race-future": {"mass": 1000.0, "speed": 70.0, "accel": 3.1, "steer": 0.5, "grip": 12.0, "brake": 1.2},
	"police": {"mass": 1450.0, "speed": 58.0, "accel": 2.5, "steer": 0.5, "grip": 10.5, "brake": 1.2},
	"suv": {"mass": 1800.0, "speed": 45.0, "accel": 1.85, "steer": 0.48, "grip": 8.5, "brake": 1.3},
	"suv-luxury": {"mass": 1900.0, "speed": 49.0, "accel": 2.0, "steer": 0.48, "grip": 8.5, "brake": 1.4},
	"van": {"mass": 2100.0, "speed": 40.0, "accel": 1.55, "steer": 0.45, "grip": 7.5, "brake": 1.5},
	"ambulance": {"mass": 2800.0, "speed": 44.0, "accel": 1.75, "steer": 0.45, "grip": 7.5, "brake": 1.9},
	"delivery": {"mass": 3200.0, "speed": 37.0, "accel": 1.45, "steer": 0.42, "grip": 7.0, "brake": 2.1},
	"delivery-flat": {"mass": 3000.0, "speed": 37.0, "accel": 1.45, "steer": 0.42, "grip": 7.0, "brake": 2.0},
	"truck": {"mass": 3500.0, "speed": 38.0, "accel": 1.42, "steer": 0.42, "grip": 7.0, "brake": 2.3},
	"truck-flat": {"mass": 3300.0, "speed": 38.0, "accel": 1.42, "steer": 0.42, "grip": 7.0, "brake": 2.2},
	"garbage-truck": {"mass": 6000.0, "speed": 29.0, "accel": 1.2, "steer": 0.4, "grip": 6.0, "brake": 3.5},
	"firetruck": {"mass": 6500.0, "speed": 35.0, "accel": 1.3, "steer": 0.4, "grip": 6.0, "brake": 3.8},
	"tractor": {"mass": 2600.0, "speed": 18.0, "accel": 1.8, "steer": 0.6, "grip": 6.5, "brake": 1.8},
	"tractor-police": {"mass": 2600.0, "speed": 21.0, "accel": 1.8, "steer": 0.6, "grip": 6.5, "brake": 1.8},
	"tractor-shovel": {"mass": 3000.0, "speed": 16.0, "accel": 1.8, "steer": 0.6, "grip": 6.0, "brake": 2.0},
}

const FORWARD := Vector3(0.0, 0.0, -1.0)   ## local travel direction; the glb front (+Z) is turned to match
const MAX_SPEED := 48.0
const MAX_REVERSE := 12.0        ## m/s (43 km/h)
const MAX_STEER := 0.5
const ENGINE_PER_MASS := 1.9     ## engine force per traction wheel = this * mass (4 traction wheels)
## VehicleBody3D's `brake` is the max friction impulse per wheel per physics step (N*s), so a deceleration needs
## brake = decel * mass / (wheels * ticks). Driving brakes are given as decelerations (m/s^2) to stay mass-independent.
const BRAKE_DECEL := 11.5        ## service brake (S while rolling forward, W while rolling back)
const HANDBRAKE_DECEL := 12.0
const COAST_DECEL := 0.6         ## engine braking with no throttle
const PARK_BRAKE := 25.0         ## parked cars (old impulse units, scaled by spec brake)
## Stability aids (all scale with mass, so every kind behaves alike):
const DOWNFORCE := 0.0035        ## extra downward accel = this * v^2 (m/s^2): ~0.9 g at 50 m/s keeps the car planted
const AERO_DRAG := 0.00025       ## drag decel = this * v^2 (+ rolling resistance)
const ROLL_RESIST := 0.12
const ANTI_ROLL := 30.0          ## restoring roll/pitch torque per rad, * mass  (anti-roll bar stand-in)
const ANTI_ROLL_DAMP := 6.0      ## roll/pitch rate damping, * mass
const YAW_ASSIST := 2.5          ## pulls the yaw rate toward what the wheels steer for (stops spin-outs), * mass
const ENTER_RANGE := 6.0
const TOGGLE_DEBOUNCE_MSEC := 400   ## E both enters (hover ray) and exits (Player forward): ignore the echo
const REST := 0.2

@export var kind: String = "sedan"
## Handling for this kind (SPECS row merged over DEFAULT_SPEC), set in _build.
var spec: Dictionary = DEFAULT_SPEC.duplicate()
var driver_id: int = 0
var size := Vector3(1.8, 1.4, 4.0)
## Control inputs, -1..1. Read from the keyboard for the local driver unless `scripted` is set (tests).
var throttle_in: float = 0.0
var steer_in: float = 0.0   ## +1 = left
var handbrake_in: float = 0.0
var scripted: bool = false

var _wheels: Array = []   # {"vw": VehicleWheel3D or null while frozen, "mesh": Node3D, "front": bool, "spin": float, "pos", "radius"}
var _sync: MultiplayerSynchronizer
var _cam: Camera3D
var _hud: CanvasLayer
var _hud_label: Label
var _last_toggle: int = -100000
var _flip_t: float = 0.0
var _prev_pos := Vector3.ZERO
var _seat := Vector3(-0.35, 0.6, 0.0)
var _wheelbase: float = 2.6

## ---- local free look while driving (camera only, never replicated)
## Mouse moves the view relative to the car (yaw +-LOOK_YAW_MAX, pitch clamped); steering stays on A/D. After the
## mouse rests for LOOK_IDLE_S (LOOK_IDLE_PARKED_S while nearly stopped) the view eases back to straight ahead;
## C or the middle mouse button recentres at once. V switches chase / cockpit view (remembered between cars).
const LOOK_YAW_MAX := deg_to_rad(150.0)
const LOOK_PITCH_MIN := deg_to_rad(-60.0)
const LOOK_PITCH_MAX := deg_to_rad(55.0)
const LOOK_IDLE_S := 1.5
const LOOK_IDLE_PARKED_S := 4.0
const LOOK_RETURN_RATE := 3.0     ## exponential ease-back rate (1/s)
const LOOK_SNAP_RATE := 12.0      ## after C / middle mouse
const CHASE_PITCH := deg_to_rad(-12.0)
## Render layer the car's own model moves to while its driver uses the cockpit view: the Kenney bodies are solid shells
## (no interior, windows opaque), so the driver's camera skips this layer and sees out freely. Other cameras keep
## every layer, so everyone else still sees the car, and its shadow stays visible to the driver.
const OWN_BODY_LAYER := 1 << 19
static var prefer_first_person := false
var look_yaw: float = 0.0     ## + = left of the car's nose
var look_pitch: float = 0.0   ## + = up
var first_person: bool = false
var _look_idle: float = 0.0
var _look_snap: bool = false
var _cam_yaw: float = 0.0     ## smoothed car heading the chase camera orbits around
var _model: Node3D


func setup(p_kind: String) -> void:
	kind = p_kind


func _ready() -> void:
	add_to_group("vehicles")
	collision_layer = 1
	collision_mask = 1
	_build()
	_build_sync()
	_update_sim_mode()
	_prev_pos = global_position
	if multiplayer.has_multiplayer_peer():
		multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	var net := get_node_or_null("/root/Net")
	if net != null and net.has_signal("peer_scene_ready"):
		net.peer_scene_ready.connect(func(_id: int) -> void: _refresh_visibility())


# ================================================================== build

func _build() -> void:
	var h: float = float(CAR_H.get(kind, 1.6))
	var m: Node3D = ModelUtil.load_fit(CARS + kind + ".glb", h)
	if m == null:
		push_warning("[Vehicle] missing model %s, collider only (no primitive visual)" % kind)
		m = Node3D.new()
		m.set_meta("size", Vector3(1.8, h, 4.2))
	size = m.get_meta("size") as Vector3
	m.rotation.y = PI   # glb front is +Z, the vehicle drives toward -Z
	add_child(m)
	_model = m
	spec = DEFAULT_SPEC.duplicate()
	spec.merge(SPECS.get(kind, {}) as Dictionary, true)
	mass = float(spec.get("mass", 700.0 + 350.0 * h))
	# REPLACE: the project default damping (0.1) was ADDED on top before, a velocity-proportional drag that capped the
	# top speed and blunted acceleration; drag is now modelled in _drive (quadratic aero + rolling resistance)
	linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	linear_damp = 0.0
	angular_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	angular_damp = 0.8
	continuous_cd = true
	center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	center_of_mass = Vector3(0.0, 0.25, 0.0)
	freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	can_sleep = true
	# chassis: one box above the wheels
	var cs := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	var clearance := 0.45
	bs.size = Vector3(size.x * 0.9, maxf(size.y - clearance, 0.5), size.z * 0.95)
	cs.shape = bs
	cs.position = Vector3(0.0, clearance + bs.size.y * 0.5, 0.0)
	add_child(cs)
	_seat = Vector3(-size.x * 0.2, 0.6, -size.z * 0.05)
	_build_wheels(m)


func _find_wheels(n: Node, xf: Transform3D, out: Array) -> void:
	for c in n.get_children():
		if c is Node3D:
			var t: Transform3D = xf * (c as Node3D).transform
			var cn := str(c.name)
			# road wheels only: e.g. the suv's rear spare tyre ("wheel-back") is not a wheel on the ground
			if cn.begins_with("wheel") and (cn.contains("left") or cn.contains("right")):
				# Kenney wheel nodes sit on the inner face of the tyre: the physics wheel goes to the tyre's centre
				var pos := t.origin
				var bb := _mesh_bounds(c, t)
				if bb.size != Vector3.ZERO:
					pos.x = bb.get_center().x
				out.append({"node": c, "pos": pos})
			else:
				_find_wheels(c, t, out)


## Bounds of every mesh under `n` (whose transform in model space is `xf`), in model space.
func _mesh_bounds(n: Node, xf: Transform3D) -> AABB:
	var bb := AABB()
	var first := true
	var stack: Array = [[n, xf]]
	while not stack.is_empty():
		var it: Array = stack.pop_back()
		var node: Node = it[0]
		var t: Transform3D = it[1]
		if node is MeshInstance3D:
			var a: AABB = t * (node as MeshInstance3D).get_aabb()
			bb = a if first else bb.merge(a)
			first = false
		for c in node.get_children():
			if c is Node3D:
				stack.append([c, t * (c as Node3D).transform])
	return bb


func _build_wheels(m: Node3D) -> void:
	var found: Array = []
	_find_wheels(m, Transform3D.IDENTITY, found)
	var spots: Array = []   # {"pos": Vector3 (body space), "radius": float, "mesh": Node3D or null}
	var rot := Basis(Vector3.UP, PI)
	if found.size() >= 4:
		for f in found:
			var p: Vector3 = rot * (f["pos"] as Vector3)
			spots.append({"pos": p, "radius": clampf(float((f["pos"] as Vector3).y), 0.22, 0.7), "mesh": f["node"]})
	else:
		for sx in [-1.0, 1.0]:
			for sz in [-1.0, 1.0]:
				spots.append({"pos": Vector3(float(sx) * size.x * 0.42, 0.33, float(sz) * size.z * 0.3), "radius": 0.33, "mesh": null})
	var zf := 0.0
	var zr := 0.0
	var nf := 0
	var nr := 0
	for s in spots:
		var p: Vector3 = s["pos"]
		var front: bool = p.dot(FORWARD) > 0.0
		_wheels.append({"vw": null, "mesh": s["mesh"], "front": front, "spin": 0.0,
			"pos": p, "radius": float(s["radius"])})
		if front:
			zf += p.z
			nf += 1
		else:
			zr += p.z
			nr += 1
	if nf > 0 and nr > 0:
		_wheelbase = clampf(absf(zr / nr - zf / nf), 1.5, 6.0)


## Physics wheels exist only while this peer simulates the car. A frozen (kinematic) VehicleBody3D still runs the
## wheel raycasts with an infinite chassis mass, which fills the wheels with NaN (spinning NaN wheel meshes, and a car
## that will not move or turns NaN once the client that takes it over unfreezes it). Fresh wheels on every unfreeze.
func _set_physics_wheels(on: bool) -> void:
	for w in _wheels:
		var vw: VehicleWheel3D = w["vw"]
		if on and vw == null:
			var p: Vector3 = w["pos"]
			var r: float = float(w["radius"])
			vw = VehicleWheel3D.new()
			vw.position = Vector3(p.x, r + REST, p.z)
			vw.wheel_radius = r
			vw.wheel_rest_length = REST
			vw.suspension_travel = 0.4
			# Godot multiplies the spring by the chassis mass already: a mass-independent stiffness gives every kind
			# the same small sag (a mass-scaled one made the heavy trucks rattle on their springs)
			vw.suspension_stiffness = clampf(mass * 0.09, 95.0, 130.0)
			vw.suspension_max_force = mass * 12.0
			vw.damping_compression = 0.9
			vw.damping_relaxation = 1.1
			# rear grips a little more than the front: mild understeer instead of snap oversteer at speed
			vw.wheel_friction_slip = 2.4 if bool(w["front"]) else 2.7
			vw.wheel_roll_influence = 0.02
			vw.use_as_steering = bool(w["front"])
			vw.use_as_traction = true
			add_child(vw)
			w["vw"] = vw
		elif not on and vw != null:
			remove_child(vw)
			vw.queue_free()
			w["vw"] = null


func _build_sync() -> void:
	var cfg := SceneReplicationConfig.new()
	for prop in ["position", "rotation"]:
		var path := NodePath(".:" + prop)
		cfg.add_property(path)
		# ON_CHANGE: ~50 cars are parked most of the time; a still car sends nothing (a late joiner still gets the
		# current state when the car becomes visible to it)
		cfg.property_set_replication_mode(path, SceneReplicationConfig.REPLICATION_MODE_ON_CHANGE)
	_sync = MultiplayerSynchronizer.new()
	_sync.name = "VehicleSync"
	_sync.replication_config = cfg
	_sync.replication_interval = 0.05
	add_child(_sync)
	_refresh_visibility()


## Visibility follows the project convention (see zombies/spawner.gd): the host shows the car only to peers whose
## main scene exists. A client that is driving owns the sync and shows it to everyone.
func _refresh_visibility() -> void:
	if _sync == null or not is_multiplayer_authority():
		return
	var net := get_node_or_null("/root/Net")
	if net == null:
		return
	if multiplayer.is_server():
		_sync.public_visibility = false
		for id in net.scene_ready_peers:
			_sync.set_visibility_for(id, true)
	else:
		_sync.public_visibility = true


## Only the authority simulates; every other peer holds a kinematic copy driven by the synchronizer.
func _update_sim_mode() -> void:
	freeze = not is_multiplayer_authority()
	_set_physics_wheels(not freeze)
	if freeze:
		engine_force = 0.0
		steering = 0.0


# ================================================================== interaction (called by Player's hover/E)

func get_prompt() -> String:
	return "Drive %s" % kind.replace("-", " ")


func interact(by: Node) -> void:
	if by == null or Time.get_ticks_msec() - _last_toggle < TOGGLE_DEBOUNCE_MSEC:
		return
	var pid: int = int(by.get("peer_id"))
	if driver_id == 0:
		_request(true, pid)
	elif driver_id == pid:
		_request(false, pid)


func _online() -> bool:
	var peer := multiplayer.multiplayer_peer
	return peer != null and not (peer is OfflineMultiplayerPeer) \
		and peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED


func _request(enter: bool, pid: int) -> void:
	_last_toggle = Time.get_ticks_msec()
	if not _online() or multiplayer.is_server():
		_server_handle(enter, pid)
	else:
		_rpc_request.rpc_id(1, enter)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request(enter: bool) -> void:
	if multiplayer.is_server():
		_server_handle(enter, multiplayer.get_remote_sender_id())


## Server-side validation. Never trusts a client-supplied peer id: callers pass the RPC sender.
func _server_handle(enter: bool, pid: int) -> void:
	var p := _player_of(pid)
	if enter:
		if driver_id != 0 or p == null or bool(p.get("is_dead")) or p.get("vehicle") != null:
			return
		if p.global_position.distance_to(global_position) > ENTER_RANGE + size.z * 0.5:
			return
		_broadcast_driver(pid)
	elif driver_id == pid:
		_broadcast_driver(0)


func _broadcast_driver(pid: int) -> void:
	if _online():
		_rpc_set_driver.rpc(pid)
	else:
		_apply_driver(pid)


@rpc("any_peer", "call_local", "reliable")
func _rpc_set_driver(pid: int) -> void:
	var sender := multiplayer.get_remote_sender_id()
	if sender != 0 and sender != 1:
		return   # only the host may assign drivers
	_apply_driver(pid)


func _on_peer_disconnected(id: int) -> void:
	if multiplayer.is_server() and id == driver_id:
		_broadcast_driver(0)


func _player_of(pid: int) -> Node3D:
	if pid == 0:
		return null
	for p in get_tree().get_nodes_in_group("players"):
		if int(p.get("peer_id")) == pid:
			return p as Node3D
	return null


## Runs on every peer.
func _apply_driver(pid: int) -> void:
	_last_toggle = Time.get_ticks_msec()
	var old := _player_of(driver_id)
	if old != null:
		_release_player(old)
	driver_id = pid
	var np := _player_of(pid)
	if np != null:
		_seat_player(np)
	set_multiplayer_authority(pid if pid != 0 else 1, true)
	_update_sim_mode()
	_refresh_visibility()
	if pid == 0:
		throttle_in = 0.0
		steer_in = 0.0
		handbrake_in = 0.0


func _is_local_driver() -> bool:
	return driver_id != 0 and driver_id == multiplayer.get_unique_id()


func _seat_player(p: Node3D) -> void:
	p.set("vehicle", self)
	p.visible = false
	p.set("velocity", Vector3.ZERO)
	var w = p.get("weapons")
	if w != null and p.is_multiplayer_authority():
		w.set_process(false)
		w.set_process_unhandled_input(false)
	if p.is_multiplayer_authority():
		p.global_position = to_global(_seat)
		_start_driver_view()


func _release_player(p: Node3D) -> void:
	p.set("vehicle", null)
	p.visible = true
	var w = p.get("weapons")
	if w != null and p.is_multiplayer_authority():
		w.set_process(true)
		w.set_process_unhandled_input(true)
	if p.is_multiplayer_authority():
		p.global_position = _exit_pos()
		p.set("velocity", Vector3.ZERO)
		if _cam != null:
			# step out facing where the driving camera looked (free look included), pitch kept
			var d := -_cam.global_transform.basis.z
			var flat := Vector2(d.x, d.z)
			p.rotation = Vector3(0.0, atan2(-d.x, -d.z) if flat.length() > 0.01 else _heading(), 0.0)
			p.set("look_pitch", clampf(rad_to_deg(atan2(d.y, flat.length())), -60.0, 60.0))
			if p.has_method("apply_look_delta"):
				p.call("apply_look_delta", 0.0, 0.0)
		else:
			p.rotation = Vector3(0.0, _heading(), 0.0)
		_stop_driver_view(p)


## A spot beside the car (driver side first, then the other side, then behind) that has ground and a clear line.
func _exit_pos() -> Vector3:
	var space := get_world_3d().direct_space_state
	var b := global_transform.basis
	var from := global_position + Vector3.UP * 0.9
	var half := size.x * 0.5 + 0.9
	var back := -(b * FORWARD)
	for side in [-1.0, 1.0, 0.0]:
		var p: Vector3
		if side == 0.0:
			p = global_position + back * (size.z * 0.5 + 1.0)
		else:
			p = global_position + b.x * (half * float(side))
		var to := Vector3(p.x, from.y, p.z)
		if not space.intersect_ray(PhysicsRayQueryParameters3D.create(from, to, 1, [get_rid()])).is_empty():
			continue
		var r := space.intersect_ray(PhysicsRayQueryParameters3D.create(to + Vector3.UP * 2.0, to + Vector3.DOWN * 6.0, 1, [get_rid()]))
		if r.is_empty():
			continue
		return (r["position"] as Vector3) + Vector3.UP * 0.9
	return global_position + Vector3.UP * (size.y + 1.2)


# ================================================================== local driver view (camera + HUD)

func _start_driver_view() -> void:
	if _cam != null:
		return
	_ensure_look_actions()
	look_yaw = 0.0
	look_pitch = 0.0
	_look_idle = 0.0
	_look_snap = false
	first_person = prefer_first_person
	_cam_yaw = _heading()
	_cam = Camera3D.new()
	_cam.name = "ChaseCam"   # one camera for both views (name kept: tests and tools look for it)
	_cam.top_level = true
	_cam.fov = 75.0
	add_child(_cam)
	_update_camera(0.0)
	_cam.current = true
	_hud = CanvasLayer.new()
	_hud.name = "VehicleHUD"
	_hud_label = Label.new()
	_hud_label.position = Vector2(24, 24)
	_hud_label.add_theme_font_size_override("font_size", 22)
	_hud_label.add_theme_color_override("font_outline_color", Color.BLACK)
	_hud_label.add_theme_constant_override("outline_size", 6)
	_hud.add_child(_hud_label)
	add_child(_hud)


func _stop_driver_view(p: Node3D) -> void:
	if _cam != null:
		_cam.queue_free()
		_cam = null
	_set_own_body_hidden(false)
	if _hud != null:
		_hud.queue_free()
		_hud = null
		_hud_label = null
	# Hand the view back: set_third_person re-asserts whichever of the two player cameras was in use.
	if p.has_method("set_third_person"):
		p.call("set_third_person", bool(p.get("third_person")))
	var pc = p.get("camera")
	if pc is Camera3D and not bool(p.get("third_person")):
		(pc as Camera3D).current = true


func _focus() -> Vector3:
	return global_position + Vector3.UP * (size.y * 0.7)


## World yaw (rotation.y convention: 0 = facing -Z) of the car's nose, flattened.
func _heading() -> float:
	var f := global_transform.basis * FORWARD
	if Vector2(f.x, f.z).length() < 0.01:
		return rotation.y
	return atan2(-f.x, -f.z)


## Mouse look input in radians (+yaw = left, +pitch = up). Called by Player while seated.
func add_look(yaw: float, pitch: float) -> void:
	look_yaw = clampf(look_yaw + yaw, -LOOK_YAW_MAX, LOOK_YAW_MAX)
	look_pitch = clampf(look_pitch + pitch, LOOK_PITCH_MIN, LOOK_PITCH_MAX)
	_look_idle = 0.0
	_look_snap = false


## Ease the view back to straight ahead now (C / middle mouse).
func recenter_look() -> void:
	_look_snap = true
	_look_idle = LOOK_IDLE_PARKED_S


## Chase <-> cockpit (Player forwards its toggle_camera action, V, here while seated).
func toggle_view() -> void:
	first_person = not first_person
	prefer_first_person = first_person
	_update_camera(0.0)


func _set_own_body_hidden(on: bool) -> void:
	if _model == null or bool(_model.get_meta("own_hidden", false)) == on:
		return
	_model.set_meta("own_hidden", on)
	var stack: Array = [_model]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is VisualInstance3D:
			var vi := n as VisualInstance3D
			if on:
				vi.set_meta("own_layers", vi.layers)
				vi.layers = OWN_BODY_LAYER
			else:
				vi.layers = int(vi.get_meta("own_layers", 1))
		stack.append_array(n.get_children())


static func _ensure_look_actions() -> void:
	if InputMap.has_action("vehicle_look_reset"):
		return
	InputMap.add_action("vehicle_look_reset")
	var k := InputEventKey.new()
	k.physical_keycode = KEY_C   # C is also crouch on foot; crouch does nothing while seated
	InputMap.action_add_event("vehicle_look_reset", k)
	var mb := InputEventMouseButton.new()
	mb.button_index = MOUSE_BUTTON_MIDDLE
	InputMap.action_add_event("vehicle_look_reset", mb)


func _update_look(delta: float) -> void:
	if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED and InputMap.has_action("vehicle_look_reset") \
			and Input.is_action_just_pressed("vehicle_look_reset"):
		recenter_look()
	_look_idle += delta
	var wait := LOOK_IDLE_S if absf(forward_speed()) > 3.0 else LOOK_IDLE_PARKED_S
	if _look_snap or _look_idle >= wait:
		var k := 1.0 - exp(-(LOOK_SNAP_RATE if _look_snap else LOOK_RETURN_RATE) * delta)
		look_yaw = lerpf(look_yaw, 0.0, k)
		look_pitch = lerpf(look_pitch, 0.0, k)
		if absf(look_yaw) < 0.002 and absf(look_pitch) < 0.002:
			look_yaw = 0.0
			look_pitch = 0.0
			_look_snap = false


## Places the driving camera. Chase: orbits the car at (smoothed heading + look_yaw), so it follows the car's turns
## but not its body roll/pitch; no positional lag, so it keeps up at any speed. Cockpit: at the driver's eye, in the
## car's own frame (look offset relative to the car). delta 0 = snap.
func _update_camera(delta: float) -> void:
	if _cam == null:
		return
	var spd := absf(forward_speed())
	var top := float(spec.get("speed", MAX_SPEED))
	var k := 1.0 if delta <= 0.0 else 1.0 - exp(-5.0 * delta)
	_cam_yaw = lerp_angle(_cam_yaw, _heading(), k)
	var fov := 75.0 + 12.0 * clampf(spd / maxf(top, 1.0), 0.0, 1.0)   # a little wider at speed: sense of speed
	_cam.fov = fov if delta <= 0.0 else lerpf(_cam.fov, fov, 1.0 - exp(-3.0 * delta))
	_set_own_body_hidden(first_person)
	_cam.cull_mask = (0xFFFFF & ~OWN_BODY_LAYER) if first_person else 0xFFFFF
	if first_person:
		var eye := _seat + Vector3(0.0, clampf(size.y * 0.72 - _seat.y, 0.45, 1.9), size.z * 0.02)
		_cam.global_position = to_global(eye)
		var b := global_transform.basis.orthonormalized() * Basis(Vector3.UP, look_yaw) * Basis(Vector3.RIGHT, look_pitch)
		_cam.global_basis = b
		_cam.near = 0.05
		return
	_cam.near = 0.05
	var focus := _focus()
	var dist := size.z * 0.5 + 4.5 + 1.5 * clampf(spd / 40.0, 0.0, 1.0)
	var pitch := clampf(CHASE_PITCH - look_pitch, deg_to_rad(-75.0), deg_to_rad(30.0))   # mouse up = look up = camera lower
	var dir := Basis(Vector3.UP, _cam_yaw + look_yaw) * Basis(Vector3.RIGHT, pitch) * Vector3(0.0, 0.0, 1.0)
	var want := focus + dir * dist + Vector3.UP * 0.6
	# keep the camera out of walls/terrain between it and the car
	var space := get_world_3d().direct_space_state if is_inside_tree() else null
	if space != null:
		var q := PhysicsRayQueryParameters3D.create(focus, want, 1, [get_rid()])
		var hit := space.intersect_ray(q)
		if not hit.is_empty():
			want = (hit["position"] as Vector3) + (focus - want).normalized() * 0.3
	_cam.global_position = want
	var to_focus := focus - want
	if to_focus.length() > 0.05:
		_cam.look_at(focus, Vector3.UP)


func _process(delta: float) -> void:
	if _cam != null:
		_update_look(delta)
		_update_camera(delta)
	if _hud_label != null:
		var kmh := linear_velocity.length() * 3.6
		_hud_label.text = "%s  %d km/h\nW/S throttle   A/D steer   Space handbrake   E exit\nMouse look   C recentre   V %s view" \
			% [kind.replace("-", " "), int(kmh), "chase" if first_person else "cockpit"]
	_spin_wheels(delta)


## Cosmetic: roll the model's wheel meshes with the physics wheels and turn the front pair with the steering.
func _spin_wheels(delta: float) -> void:
	# a frozen copy (someone else drives) has no physics wheels: roll its wheels from the replicated motion
	var copy_fwd := 0.0
	if delta > 0.0:
		copy_fwd = (global_position - _prev_pos).dot(global_transform.basis * FORWARD) / delta
	_prev_pos = global_position
	for w in _wheels:
		var mesh = w["mesh"]
		if mesh == null or not is_instance_valid(mesh):
			continue
		var vw: VehicleWheel3D = w["vw"]
		var rpm: float = vw.get_rpm() if vw != null else -copy_fwd / (TAU * maxf(float(w["radius"]), 0.1)) * 60.0
		if not is_finite(rpm):
			rpm = 0.0
		var spin: float = float(w["spin"]) + rpm * TAU / 60.0 * delta
		w["spin"] = spin
		var steer: float = -steering if bool(w["front"]) else 0.0
		(mesh as Node3D).basis = Basis(Vector3.UP, steer) * Basis(Vector3.RIGHT, -spin)


# ================================================================== driving

func _axis(neg: String, pos: String) -> float:
	if not (InputMap.has_action(neg) and InputMap.has_action(pos)):
		return 0.0
	return Input.get_axis(neg, pos)


func _read_input() -> void:
	var live := Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
	throttle_in = _axis("move_back", "move_forward") if live else 0.0
	steer_in = _axis("move_right", "move_left") if live else 0.0
	handbrake_in = 1.0 if live and InputMap.has_action("jump") and Input.is_action_pressed("jump") else 0.0


func forward_speed() -> float:
	return linear_velocity.dot(global_transform.basis * FORWARD)


func _physics_process(delta: float) -> void:
	if not is_multiplayer_authority():
		return
	if driver_id == 0:
		engine_force = 0.0
		brake = PARK_BRAKE * float(spec.get("brake", 1.0))
		steering = move_toward(steering, 0.0, delta * 2.0)
		_check_flip(delta)
		return
	var p := _player_of(driver_id)
	if _is_local_driver() or scripted:
		if p != null and bool(p.get("is_dead")):
			_request(false, driver_id)
		if not scripted:
			_read_input()
	_drive(delta)
	if p != null and p.is_multiplayer_authority():
		p.global_position = to_global(_seat)
		p.set("velocity", Vector3.ZERO)
	_check_flip(delta)


## Brake impulse per wheel per step for a deceleration in m/s^2 (see BRAKE_DECEL).
func _brake_for(decel: float) -> float:
	return decel * mass / (maxf(float(_wheels.size()), 1.0) * float(Engine.physics_ticks_per_second))


## Engine force multiplier over the speed range: full shove off the line (punchy 0-100), easing off with speed like a
## power-limited engine, and fading to zero over the last few m/s so it settles at top speed instead of bouncing.
static func power_curve(speed: float, top: float) -> float:
	if top <= 0.0:
		return 0.0
	var r := clampf(speed / top, 0.0, 1.2)
	var base := 1.15 - 0.55 * r
	return maxf(base, 0.0) * clampf((top - speed) / (top * 0.06), 0.0, 1.0)


## Max steer angle at this speed: the wheel angle at which a car of this wheelbase would pull `grip` m/s^2 sideways
## (bicycle model), capped by the kind's lock. Full lock in town, gentle inputs at 50 m/s.
func max_steer_at(speed: float) -> float:
	var lock := float(spec.get("steer", MAX_STEER))
	var v2 := speed * speed
	if v2 < 1.0:
		return lock
	return clampf(atan(_wheelbase * float(spec.get("grip", 9.0)) / v2), lock * 0.04, lock)


func _wheels_down() -> int:
	var n := 0
	for w in _wheels:
		var vw: VehicleWheel3D = w["vw"]
		if vw != null and vw.is_in_contact():
			n += 1
	return n


func _drive(delta: float) -> void:
	var fwd := forward_speed()
	var unit := float(spec.get("accel", ENGINE_PER_MASS)) * mass
	var top := float(spec.get("speed", MAX_SPEED))
	var eng := 0.0
	var br := 0.0
	if throttle_in > 0.01:
		if fwd < -1.0:
			br = _brake_for(BRAKE_DECEL) * throttle_in
		else:
			eng = throttle_in * unit * power_curve(fwd, top)
	elif throttle_in < -0.01:
		if fwd > 1.0:
			br = _brake_for(BRAKE_DECEL) * -throttle_in
		else:
			eng = throttle_in * unit * 0.7 * clampf((MAX_REVERSE + fwd) / 2.0, 0.0, 1.0)
	else:
		br = _brake_for(COAST_DECEL)
	if handbrake_in > 0.5:
		br = _brake_for(HANDBRAKE_DECEL)
		eng = 0.0
	engine_force = -eng   # VehicleBody3D pushes toward +Z for positive force; this car drives toward -Z
	brake = br
	steering = move_toward(steering, steer_in * max_steer_at(fwd), delta * 2.5)
	_stability(fwd)


## Downforce, drag and the stability aids (anti-roll, pitch damping, yaw assist). Forces only, applied by the
## simulating peer like everything else in _drive.
func _stability(fwd: float) -> void:
	var b := global_transform.basis
	var up := b.y.normalized()
	if up.y < 0.3:
		return   # on its side / roof: leave it to _check_flip
	var v := linear_velocity
	var spd := v.length()
	var down := _wheels_down()
	var grounded := down >= 2
	# drag: rolling resistance + quadratic aero, opposing motion
	if spd > 0.5:
		apply_central_force(-v / spd * mass * ((ROLL_RESIST if grounded else 0.0) + AERO_DRAG * spd * spd))
	# downforce along the car's own down axis: more grip at speed, and the car does not float off small crests
	apply_central_force(-up * mass * DOWNFORCE * fwd * fwd)
	# anti-roll / anti-pitch: torque back toward level (world up), rate damped. Weaker in the air so a jump lands flat
	var fwd_ax := (b * FORWARD).normalized()
	var right := b.x.normalized()
	var roll := asin(clampf(right.dot(Vector3.UP), -1.0, 1.0))      # + = right side up
	var pitch := asin(clampf(fwd_ax.dot(Vector3.UP), -1.0, 1.0))    # + = nose up
	var roll_rate := angular_velocity.dot(fwd_ax)
	var pitch_rate := angular_velocity.dot(right)
	var air := 1.0 if grounded else 0.4
	# a positive rotation about the forward axis (local -Z) lowers the right side: roll (right side up) needs +torque,
	# and roll_rate > 0 means the right side is already going down
	var t := fwd_ax * (roll * ANTI_ROLL - roll_rate * ANTI_ROLL_DAMP) * mass * air
	t += -right * (pitch * ANTI_ROLL * 0.5 + pitch_rate * ANTI_ROLL_DAMP * 0.6) * mass * air
	# yaw assist: pull the yaw rate toward the one the front wheels steer for (stops spin-outs at speed)
	if grounded and absf(fwd) > 4.0:
		var want := fwd * tan(steering) / _wheelbase
		var yaw_rate := angular_velocity.dot(up)
		t += up * (want - yaw_rate) * YAW_ASSIST * mass
	apply_torque(t)


## A car resting on its roof stands back up after a couple of seconds.
func _check_flip(delta: float) -> void:
	if global_transform.basis.y.y < 0.2 and linear_velocity.length() < 2.5:
		_flip_t += delta
		if _flip_t > 2.5:
			_flip_t = 0.0
			global_transform = Transform3D(Basis(Vector3.UP, rotation.y), global_position + Vector3.UP * 1.2)
			linear_velocity = Vector3.ZERO
			angular_velocity = Vector3.ZERO
	else:
		_flip_t = 0.0

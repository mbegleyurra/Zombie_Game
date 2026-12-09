class_name Zombie
extends CharacterBody3D
## Zombie. AI runs ONLY on the multiplayer server; clients receive
## position/rotation/state/health through a MultiplayerSynchronizer built in _ready and
## only play animation and sound. Works without a baked navmesh (whisker steering); uses
## NavigationAgent3D automatically if a navmesh region exists.
##
## Look: one of the 16 Polyy.AI "3D Zombies Pack" models (CC0, assets/polyy_zombies/),
## picked deterministically from `kind` + the replicated `variant_seed`, so every peer
## shows the same model. The models are driven by their own clips (Idle / Shamble / Drag /
## Reach / Attack); playback speed follows ground speed. Sounds: one spatial voice per
## zombie (idle groans, aggro, attack), triggered from replicated state on every peer.
##
## Public API:
##   request_damage(amount, headshot, attacker_peer)  (bullets call this; routes to server)
##   is_head_hit(world_pos)
##   hear_noise(pos, radius)    (called via group "zombies" by Player.emit_noise)
##   alert_to(player)           (aggro on a player)
##   model_name() -> String     (Polyy model this zombie uses, e.g. "zombie_cop")
##   play_voice(what)           (VOICE_GROAN / VOICE_AGGRO / VOICE_ATTACK, local peer only)
##   signal died(zombie)

signal died(zombie: Zombie)

enum State { IDLE, WANDER, INVESTIGATE, CHASE, ATTACK, DEAD }

const GRAVITY := 18.0
const MASK_WORLD := 1
const KIND_WALKER := 0
const KIND_RUNNER := 1
const KIND_BLOATER := 2
const KIND_BRUTE := 3
const FLINCH_TIME := 0.28
const DEATH_TIME := 1.1   ## seconds for the full collapse animation

# --- Polyy.AI 3D Zombies Pack (CC0) ---
const MODEL_DIR := "res://assets/polyy_zombies/"
## Walkers pick from the everyday zombies (variant_seed % size) so a horde looks varied.
const WALKER_MODELS: Array[String] = [
	"zombie_cop", "zombie_overalls", "zombie_rotten_suit", "zombie_ragged", "zombie_yellow_hoodie",
	"zombie_green_sweater", "zombie_bathrobe", "zombie_office_clerk", "zombie_grocer", "zombie_chef",
	"zombie_red_dress", "zombie_butcher", "zombie_red_hoodie",
]
## Runners: the runner model (weighted x2) plus the other lean builds.
const RUNNER_MODELS: Array[String] = ["zombie_runner", "zombie_runner", "zombie_yellow_hoodie", "zombie_red_dress", "zombie_green_sweater"]
const BLOATER_MODELS: Array[String] = ["zombie_bloater"]
const BRUTE_MODELS: Array[String] = ["zombie_brute"]
const MIN_HEIGHT := 1.6     ## realistic adult heights: short models (1.25-1.3 m) are scaled up
const MAX_HEIGHT := 1.95
const CLIP_IDLE := "Zombie Idle"
const CLIP_SHAMBLE := "Zombie Shamble"
const CLIP_DRAG := "Zombie Drag"
const CLIP_REACH := "Zombie Reach"
const CLIP_ATTACK := "Zombie Attack"
const LOOP_CLIPS: Array[String] = [CLIP_IDLE, CLIP_SHAMBLE, CLIP_DRAG, CLIP_REACH]
const ATTACK_HIT_T := 0.85   ## seconds into "Zombie Attack" where the swipe is at full reach (measured: 0.84-0.88 s on all 16)
## Fallback ground speed of a walk clip at 1x, in body heights per second (measured per model at
## first use; these are only used if the measurement fails).
const CLIP_SPEED_FALLBACK := {CLIP_SHAMBLE: 0.15, CLIP_REACH: 0.2, CLIP_DRAG: 0.2}
const ANIM_CAP_WALKER := 2.6  ## max playback rate of a walk clip (the pack's walks are slow shuffles)
const ANIM_CAP_RUNNER := 3.4
const REACH_NEAR := 6.0       ## runners switch from a sped-up shamble to the reach this close to a player
## Mixamo bone that roots each severable part (Godot imports "mixamorig:X" as "mixamorig_X").
const PART_BONES := {1: "mixamorig_Head", 2: "mixamorig_LeftArm", 4: "mixamorig_RightArm", 8: "mixamorig_LeftUpLeg", 16: "mixamorig_RightUpLeg"}

# --- voice ---
const SND_GROANS: Array[String] = [
	"res://assets/audio/zombies/zombienoise1.ogg",
	"res://assets/audio/zombies/zombienoise2.ogg",
	"res://assets/audio/zombies/zombienoise3.ogg",
]
const SND_FAST := "res://assets/audio/zombies/fastzombie1.ogg"
const VOICE_GROAN := 0
const VOICE_AGGRO := 1
const VOICE_ATTACK := 2
const MAX_VOICES := 6         ## zombie voices playing at once on this peer (a horde must not be deafening)
const VOICE_RANGE := 30.0     ## AudioStreamPlayer3D max_distance
const GROAN_MIN := 4.0
const GROAN_MAX := 12.0

# --- dismemberment: bit flags in `severed` (replicated) ---
const PART_HEAD := 1
const PART_ARM_L := 2    ## _arms[0], zombie-local -X side
const PART_ARM_R := 4    ## _arms[1], +X side
const PART_LEG_L := 8    ## _legs[0], -X side
const PART_LEG_R := 16   ## _legs[1], +X side
const ARM_SEVER_FRAC := 0.3     ## damage a limb must take, as a fraction of max health, before it comes off
const LEG_SEVER_FRAC := 0.4
const HEAD_SEVER_FRAC := 0.9    ## accumulated head damage that decapitates (a killing headshot always does)
const ARM_REACH_LOSS := 0.2     ## attack range lost per missing arm
const ARM_DAMAGE_LOSS := 0.3    ## attack damage lost per missing arm
const LEG_SPEED := [1.0, 0.55, 0.25]   ## speed multiplier by number of missing legs (2 = crawling)
const CRAWL_HEIGHT := 0.5       ## head line and collision height multiplier while crawling
const MAX_GIBS := 16
const MAX_DECALS := 48

@export var max_health: float = 100.0
@export var walk_speed: float = 0.85     ## wander pace: a shamble (the pack's walk clips are slow)
@export var investigate_speed: float = 2.3
@export var chase_speed: float = 3.4
@export var runner_speed: float = 5.4
@export var sight_range: float = 28.0
@export var sight_fov_deg: float = 110.0
@export var attack_range: float = 1.55
@export var attack_damage: float = 12.0
@export var attack_interval: float = 1.2
@export var wind_up_time: float = 0.55      ## telegraphed, planted wind-up before a swing lands
@export var hearing_scale: float = 1.0
@export var wander_radius: float = 12.0
@export var corpse_time: float = 20.0
@export var piece_damage: float = 20.0      ## damage per swing against a player-built piece
@export var piece_interval: float = 1.0

## Replicated (spawn + continuous):
var state_id: int = State.IDLE:
	set(v):
		state_id = v
		_on_state_applied()
var health: float = 100.0
var runner: bool = false
## 0 walker, 1 runner, 2 bloater. Must be set before the zombie enters the tree.
var kind: int = KIND_WALKER
var variant_seed: int = 0:
	set(v):
		variant_seed = v
		if _built:
			_apply_variant()
## True while the zombie is planted and winding up a swing (replicated, so every peer
## shows the telegraph). Falling edge = the swing: plays the strike on every peer.
var winding: bool = false:
	set(v):
		if winding and not v and state_id != State.DEAD:
			_attack_anim = 0.6
		winding = v
## Bit mask of PART_* flags for body parts shot off. Server writes it; the setter plays the
## visuals/gib on every peer and reapplies the gameplay effects (reach, crawl).
var severed: int = 0:
	set(v):
		severed = v
		if _built:
			_apply_severed(true)
## Set by the spawner at creation (server only uses these).
var night_mult: float = 0.0

var _target: Player = null
var _last_known: Vector3 = Vector3.ZERO
var _lost_timer: float = 0.0
var _home: Vector3 = Vector3.ZERO
var _wander_target: Vector3 = Vector3.ZERO
var _investigate_pos: Vector3 = Vector3.ZERO
var _state_time: float = 0.0
var _state_limit: float = 4.0
var _think_timer: float = 0.0
var _avoid_timer: float = 0.0
var _avoid_angle: float = 0.0
var _attack_timer: float = 0.0
var _attack_cool: float = 0.0
var _piece_cool: float = 0.0
var _attack_wind: bool = false
var _stagger: float = 0.0
var _sep: Vector3 = Vector3.ZERO
var _jump_cool: float = 0.0
var _nav_timer: float = 0.0
var _use_nav: bool = false
var _dead_handled: bool = false
# dismemberment bookkeeping
var _part_dmg: Dictionary = {}          ## PART_* -> damage taken so far (server)
var _sev_applied: int = 0               ## bits whose visuals are already applied on this peer
var _base_range: float = -1.0
var _base_damage: float = -1.0
var _leg_speed: float = 1.0
var _crawling: bool = false
var _stumps: Array[Node] = []
var last_gib: RigidBody3D = null
static var _gibs: Array = []
static var _decals: Array = []
static var _blood_mat: StandardMaterial3D

# visuals / animation
var _built: bool = false
var _body: Node3D
var _head: Node3D
var _arms: Array[Node3D] = []
var _legs: Array[Node3D] = []
var _skel: Skeleton3D          ## Kenney walker rig (null for the procedural bodies)
var _bone_head: int = -1
var _bone_arm: Array[int] = []
var _bone_leg: Array[int] = []
var _body_dims := Vector2(1.0, 1.0)   ## (width, height) multipliers of the Kenney zombie for this kind
var _body_tint := Color.WHITE
var _mat_skin: StandardMaterial3D
var _mat_shirt: StandardMaterial3D
var _mat_pants: StandardMaterial3D
var _mat_blood: StandardMaterial3D
var _prev_health: float = 100.0
var _flinch: float = 0.0
var _flinch_side: float = 1.0
var _anim_phase: float = 0.0
var _anim_speed: float = 0.0
var _last_pos: Vector3 = Vector3.ZERO
var _attack_anim: float = 0.0
var _hit_flash: float = 0.0
var _wind_pose: float = 0.0
var _fall: float = 0.0


# Polyy model / animation / voice
static var _model_info: Dictionary = {}   ## model path -> {"height", "speeds": {clip: m/s per metre of height}}
static var _tri_cache: Dictionary = {}    ## model path -> per-triangle part table (dismemberment)
static var _voices: Array = []            ## AudioStreamPlayer3D currently speaking (all zombies, this peer)
var _polyy: bool = false
var _model_root: Node3D
var _model_path: String = ""
var _mesh_inst: MeshInstance3D
var _base_mesh: Mesh
var _anim_player: AnimationPlayer
var _clip: String = ""
var _scale: float = 1.0
var _height: float = 1.75
var _bones: Dictionary = {}               ## short name ("Head", "LeftArm", ...) -> bone index
var _mesh_mask: int = 0
var _atk_active: bool = false
var _atk_speed: float = 1.0
var _was_winding: bool = false
var _voice: AudioStreamPlayer3D
var _voice_prio: int = 0
var _groan_t: float = 0.0
var _aggro_cool: float = 0.0
var _rng := RandomNumberGenerator.new()
@onready var nav: NavigationAgent3D = $NavAgent


func _ready() -> void:
	add_to_group("zombies")
	collision_layer = 4
	collision_mask = MASK_WORLD
	if runner and kind == KIND_WALKER:
		kind = KIND_RUNNER   # older callers only set `runner`
	_apply_kind()
	if variant_seed == 0:
		variant_seed = randi_range(1, 2147483000)
	health = max_health
	_prev_health = health
	_build_body()
	_apply_variant()
	_setup_sync()
	_home = global_position
	_last_pos = global_position
	_think_timer = randf() * 0.2
	_avoid_timer = randf() * 0.1
	_state_limit = randf_range(2.0, 6.0)
	nav.path_desired_distance = 1.0
	nav.target_desired_distance = 1.2
	nav.avoidance_enabled = false


func _setup_sync() -> void:
	var cfg := SceneReplicationConfig.new()
	for prop in ["position", "rotation", "state_id", "health", "runner", "kind", "variant_seed", "winding", "severed"]:
		var path := NodePath(".:" + prop)
		cfg.add_property(path)
		cfg.property_set_spawn(path, true)
		cfg.property_set_replication_mode(path, SceneReplicationConfig.REPLICATION_MODE_ALWAYS)
	var sync := MultiplayerSynchronizer.new()
	sync.name = "ZombieSync"
	sync.replication_config = cfg
	sync.replication_interval = 0.05
	add_child(sync)


# ================================================================== damage

func request_damage(amount: float, headshot: bool = false, attacker: int = 0) -> void:
	if multiplayer.is_server():
		_take_damage(amount, headshot, attacker)
	else:
		rpc_id(1, "_rpc_damage", amount, headshot, attacker)


## Like request_damage, but also carries where the bullet hit (world position, picks the body
## part for dismemberment) and its direction (blood spray + knockback). Bullets call this.
func request_hit(amount: float, headshot: bool = false, attacker: int = 0, hit_pos: Vector3 = Vector3.ZERO, shot_dir: Vector3 = Vector3.ZERO) -> void:
	if multiplayer.is_server():
		_take_damage(amount, headshot, attacker, hit_pos, shot_dir)
	else:
		rpc_id(1, "_rpc_hit", amount, headshot, attacker, hit_pos, shot_dir)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_damage(amount: float, headshot: bool, attacker: int) -> void:
	if multiplayer.is_server():
		_take_damage(amount, headshot, attacker)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_hit(amount: float, headshot: bool, attacker: int, hit_pos: Vector3, shot_dir: Vector3) -> void:
	if multiplayer.is_server():
		_take_damage(amount, headshot, attacker, hit_pos, shot_dir)


func is_head_hit(world_pos: Vector3) -> bool:
	if _polyy and _bone_head >= 0:
		return to_local(world_pos).y > _head_y()   # posed head bone: follows clips, flinch and crawl
	return world_pos.y > global_position.y + _head_y() * (CRAWL_HEIGHT if _crawling else 1.0)


## Server only. `hit_pos` ZERO = unknown (region falls back to the headshot flag).
func _take_damage(amount: float, headshot: bool, attacker: int, hit_pos: Vector3 = Vector3.ZERO, shot_dir: Vector3 = Vector3.ZERO) -> void:
	if state_id == State.DEAD or amount <= 0.0:
		return
	health -= amount
	_hit_flash = 0.15
	var dir := _push_dir(attacker, shot_dir)
	# dismemberment: the part under the bullet takes the damage and comes off past its threshold
	var part := _part_at(hit_pos, headshot, shot_dir)
	var fatal := health <= 0.0
	var off := _damage_part(part, amount, fatal)
	if off != 0:
		_gib_dir = dir
		severed |= off
		if off & PART_HEAD:
			health = 0.0   # no head, no zombie
			fatal = true
	_hit_fx_all(hit_pos, dir, amount, headshot or (off & PART_HEAD) != 0)
	if fatal:
		health = 0.0
		_die()
		return
	var push := _knock(dir, amount, headshot)
	_stagger = maxf((0.35 if headshot else 0.2) * (0.4 if kind == KIND_BLOATER or kind == KIND_BRUTE else 1.0), push / 14.0)
	# a hit interrupts a swing in progress
	if winding:
		winding = false
		_attack_wind = false
		_attack_cool = maxf(_attack_cool, 0.3)
	# getting shot draws the zombie to the shooter
	for n in get_tree().get_nodes_in_group("players"):
		var p := n as Player
		if p != null and p.peer_id == attacker and not p.is_dead:
			alert_to(p)
			break


## Horizontal direction the hit shoves the zombie: along the shot when known, else away
## from the shooter, else straight back.
func _push_dir(attacker: int, shot_dir: Vector3) -> Vector3:
	var d := shot_dir
	d.y = 0.0
	if d.length_squared() < 0.01:
		d = Vector3.ZERO
		for n in get_tree().get_nodes_in_group("players"):
			var p := n as Player
			if p != null and p.peer_id == attacker:
				d = global_position - p.global_position
				d.y = 0.0
				break
	if d.length_squared() < 0.01:
		d = global_transform.basis.z   # zombies face -Z: shoved backwards
		d.y = 0.0
	return d.normalized()


## Server only: shove the zombie along `dir`. Scales with damage, harder on a headshot,
## bloaters barely move. Returns the horizontal speed added.
func _knock(dir: Vector3, amount: float, headshot: bool) -> float:
	var push := clampf(4.5 + amount * 0.08, 4.5, 10.0)
	if headshot:
		push *= 1.4
	if kind == KIND_BLOATER:
		push *= 0.35
	elif kind == KIND_BRUTE:
		push *= 0.5
	velocity.x += dir.x * push
	velocity.z += dir.z * push
	velocity.y = maxf(velocity.y, 1.6)   # small hop so the shove reads
	return push


func _die() -> void:
	_set_state(State.DEAD)
	velocity = Vector3.ZERO
	died.emit(self)
	get_tree().create_timer(corpse_time).timeout.connect(func() -> void:
		if is_instance_valid(self):
			queue_free())


# ================================================================== dismemberment & gore

var _crawl_t: float = 0.0
var _gib_dir: Vector3 = Vector3.BACK


## Body-region lines in zombie-local metres. Subclasses with another build override these.
## Polyy zombies read them from the posed Mixamo skeleton: the head line sits at the chin
## (the Head bone's origin), the leg line just below the hip joints.
func _head_y() -> float:
	if _polyy and _bone_head >= 0:
		return _bone_local(_bone_head).y + 0.02 * _scale
	return 1.48


func _leg_y() -> float:
	if _polyy and _bone_leg.size() == 2 and _bone_leg[0] >= 0:
		return minf(_bone_local(_bone_leg[0]).y, _bone_local(_bone_leg[1]).y) - 0.04 * _scale
	return 0.65     ## below this a hit is a leg


func _arm_x() -> float:
	if _polyy and _bone_arm.size() == 2 and _bone_arm[0] >= 0:
		return maxf(0.18, absf(_bone_local(_bone_arm[0]).x)) * 1.15
	return 0.4 if kind == KIND_BLOATER else 0.24   ## beyond this sideways offset a torso-height hit is an arm


## Skeleton bone origin in world / zombie-local space (current pose).
func _bone_world(b: int) -> Vector3:
	return _skel.global_transform * _skel.get_bone_global_pose(b).origin


func _bone_local(b: int) -> Vector3:
	return to_local(_bone_world(b))


func _stump_color() -> Color:
	return Color(0.4, 0.04, 0.04)


func _gib_color(part: int) -> Color:
	if (part & (PART_LEG_L | PART_LEG_R)) != 0:
		return Color(0.25, 0.28, 0.35)
	return Color(0.6, 0.66, 0.52)


func _supports_crawl() -> bool:
	return true


## Which PART_* a bullet at `hit_pos` struck (0 = torso). ZERO position = unknown: the
## headshot flag alone decides. Polyy zombies trace the shot line through the posed limb
## bones first (the hit point is on the movement capsule, not the mesh).
func _part_at(hit_pos: Vector3, headshot: bool, shot_dir: Vector3 = Vector3.ZERO) -> int:
	if hit_pos == Vector3.ZERO:
		return PART_HEAD if headshot else 0
	if headshot or is_head_hit(hit_pos):
		return PART_HEAD
	if _polyy:
		var traced := _trace_part(hit_pos, shot_dir)
		if traced >= 0:
			return traced
	var l := to_local(hit_pos)
	var k := CRAWL_HEIGHT if _crawling else 1.0
	if l.y < _leg_y() * k:
		return PART_LEG_L if l.x < 0.0 else PART_LEG_R
	if absf(l.x) > _arm_x():
		return PART_ARM_L if l.x < 0.0 else PART_ARM_R
	return 0


## Server: adds `amount` to the part's damage tally. Returns the part when it comes off
## (tally past its threshold, or the hit is fatal), else 0.
func _damage_part(part: int, amount: float, fatal: bool) -> int:
	if part == 0 or (severed & part) != 0:
		return 0
	var total := float(_part_dmg.get(part, 0.0)) + amount
	_part_dmg[part] = total
	var frac := LEG_SEVER_FRAC
	if part == PART_HEAD:
		frac = HEAD_SEVER_FRAC
	elif part == PART_ARM_L or part == PART_ARM_R:
		frac = ARM_SEVER_FRAC
	if fatal or total >= max_health * frac:
		return part
	return 0


const _TRACE_SEGS := [
	[0, "Hips", "Spine2", 0.17], [0, "Spine2", "Neck", 0.16],
	[PART_ARM_L, "LeftArm", "LeftForeArm", 0.07], [PART_ARM_L, "LeftForeArm", "LeftHand", 0.06],
	[PART_ARM_R, "RightArm", "RightForeArm", 0.07], [PART_ARM_R, "RightForeArm", "RightHand", 0.06],
	[PART_LEG_L, "LeftUpLeg", "LeftLeg", 0.09], [PART_LEG_L, "LeftLeg", "LeftFoot", 0.07],
	[PART_LEG_R, "RightUpLeg", "RightLeg", 0.09], [PART_LEG_R, "RightLeg", "RightFoot", 0.07],
]


## First body segment (capsule around a posed bone pair) the shot line meets after entering
## at `hit_pos`, or the nearest one within a few cm. -1 = nothing close: use the region lines.
func _trace_part(hit_pos: Vector3, shot_dir: Vector3) -> int:
	if _skel == null:
		return -1
	var a := hit_pos
	var b := hit_pos
	if shot_dir.length_squared() > 0.25:
		var d := shot_dir.normalized()
		a = hit_pos - d * 0.1
		b = hit_pos + d * 1.2
	var best_part := -1
	var best_t := INF
	var near_part := -1
	var near_gap := INF
	for seg in _TRACE_SEGS:
		var b0 := int(_bones.get(seg[1], -1))
		var b1 := int(_bones.get(seg[2], -1))
		if b0 < 0 or b1 < 0:
			continue
		var cp := Geometry3D.get_closest_points_between_segments(a, b, _bone_world(b0), _bone_world(b1))
		var gap: float = cp[0].distance_to(cp[1]) - float(seg[3]) * _scale
		if gap <= 0.0:
			var t: float = a.distance_to(cp[0])
			if t < best_t:
				best_t = t
				best_part = int(seg[0])
		elif gap < near_gap:
			near_gap = gap
			near_part = int(seg[0])
	if best_part >= 0:
		return best_part
	if near_gap < 0.05 * _scale:
		return near_part
	return -1


func _part_list() -> Array:
	return [PART_HEAD, PART_ARM_L, PART_ARM_R, PART_LEG_L, PART_LEG_R]


## Runs on every peer when `severed` changes (gibs = a live change, not a late-join catch-up).
func _apply_severed(gibs: bool) -> void:
	var diff := severed & ~_sev_applied
	_sev_applied = severed
	for part in _part_list():
		if (diff & part) != 0:
			_hide_part(part)
			_add_stump(part)
			if gibs:
				_spawn_gib(part)
	_recompute_limb_effects()
	_apply_sever_pose()


func _hide_part(part: int) -> void:
	var n: Node3D = null
	match part:
		PART_HEAD:
			n = _head
		PART_ARM_L:
			n = _arms[0] if _arms.size() > 0 else null
		PART_ARM_R:
			n = _arms[1] if _arms.size() > 1 else null
		PART_LEG_L:
			n = _legs[0] if _legs.size() > 0 else null
		PART_LEG_R:
			n = _legs[1] if _legs.size() > 1 else null
	if n != null:
		n.visible = false


## Zombie-local position of the joint a part comes off at.
func _joint_local(part: int) -> Vector3:
	if _polyy and PART_BONES.has(part):
		var jb := _skel.find_bone(PART_BONES[part])
		if jb >= 0:
			return _bone_local(jb)
	var sx := 1.0
	if (part & (PART_ARM_L | PART_LEG_L)) != 0:
		sx = -1.0
	if part == PART_HEAD:
		return Vector3(0.0, _head_y() - 0.02, 0.0)
	if part == PART_ARM_L or part == PART_ARM_R:
		return Vector3(sx * _arm_x() * 1.15, _head_y() - 0.2, 0.0)
	return Vector3(sx * 0.13, _leg_y() + 0.1, 0.0)


func _add_stump(part: int) -> void:
	if _body == null:
		return
	if _polyy and PART_BONES.has(part):
		# raw-flesh cap riding the joint bone, so it follows the clip
		var att := BoneAttachment3D.new()
		att.name = "Stump%d" % part
		_skel.add_child(att)
		att.bone_name = PART_BONES[part]
		var r := (0.075 if part == PART_HEAD else (0.065 if (part & (PART_ARM_L | PART_ARM_R)) != 0 else 0.095)) / _scale
		var ssm := SphereMesh.new()
		ssm.radius = r
		ssm.height = r * 2.0
		ssm.radial_segments = 8
		ssm.rings = 4
		var smi := _mesh(att, ssm, Vector3.ZERO, _material(_stump_color(), 0.6))
		smi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_stumps.append(att)
		return
	var sm := SphereMesh.new()
	sm.radius = 0.11 if part == PART_HEAD else 0.07
	sm.height = sm.radius * 2.0
	sm.radial_segments = 8
	sm.rings = 4
	var mi := _mesh(_body, sm, _joint_local(part), _material(_stump_color(), 0.6))
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_stumps.append(mi)


## Skinned bodies cannot hide a limb by visibility: Polyy zombies swap in a copy of the
## body mesh without the severed parts' triangles (cached per model + mask).
func _apply_sever_pose() -> void:
	if _polyy:
		_update_body_mesh()


func _update_body_mesh() -> void:
	var mask := severed & (PART_HEAD | PART_ARM_L | PART_ARM_R | PART_LEG_L | PART_LEG_R)
	if mask == _mesh_mask or _mesh_inst == null:
		return
	_mesh_mask = mask
	if mask == 0:
		_mesh_inst.mesh = _base_mesh
		return
	var cut := _build_cut_mesh(mask)   # not cached statically: resources held by statics leak at exit
	if cut != null:
		_mesh_inst.mesh = cut


## PART_* bit owning skeleton bone `b` (the part root or any child of it), 0 = torso.
func _bone_part(b: int) -> int:
	while b >= 0:
		var nm := _skel.get_bone_name(b)
		for part in PART_BONES:
			if PART_BONES[part] == nm:
				return int(part)
		b = _skel.get_bone_parent(b)
	return 0


## Per model (cached): surface arrays, skin bind -> bone, and the part of every triangle
## (by its vertices' heaviest bones).
func _tri_table() -> Dictionary:
	if _tri_cache.has(_model_path):
		return _tri_cache[_model_path]
	var out := {}
	var mesh := _base_mesh as ArrayMesh
	var skin := _mesh_inst.skin
	if mesh == null or skin == null:
		_tri_cache[_model_path] = out
		return out
	var arrays := mesh.surface_get_arrays(0)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
	var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
	var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	if verts.is_empty() or bones.is_empty() or idx.is_empty():
		_tri_cache[_model_path] = out
		return out
	var nb := bones.size() / verts.size()
	var bind_bone := PackedInt32Array()
	var bind_part := PackedInt32Array()
	for i in range(skin.get_bind_count()):
		var bb := skin.get_bind_bone(i)
		var bn := skin.get_bind_name(i)
		if bn != &"":
			bb = _skel.find_bone(bn)
		bind_bone.append(bb)
		bind_part.append(_bone_part(bb))
	var vpart := PackedInt32Array()
	vpart.resize(verts.size())
	for v in range(verts.size()):
		var best := 0
		var bw := -1.0
		for k in range(nb):
			var w := weights[v * nb + k]
			if w > bw:
				bw = w
				best = bones[v * nb + k]
		vpart[v] = bind_part[best] if best < bind_part.size() else 0
	var tri_part := PackedInt32Array()
	tri_part.resize(idx.size() / 3)
	for t in range(tri_part.size()):
		var pa := vpart[idx[t * 3]]
		var pb := vpart[idx[t * 3 + 1]]
		var pc := vpart[idx[t * 3 + 2]]
		tri_part[t] = pa if (pa == pb or pa == pc) else (pb if pb == pc else 0)
	out = {"arrays": arrays, "nb": nb, "tri_part": tri_part, "bind_bone": bind_bone}
	_tri_cache[_model_path] = out
	return out


func _build_cut_mesh(mask: int) -> ArrayMesh:
	var tt := _tri_table()
	if tt.is_empty():
		return null
	var arrays: Array = (tt["arrays"] as Array).duplicate()
	var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var tp: PackedInt32Array = tt["tri_part"]
	var keep := PackedInt32Array()
	for t in range(tp.size()):
		if (tp[t] & mask) == 0:
			keep.append(idx[t * 3])
			keep.append(idx[t * 3 + 1])
			keep.append(idx[t * 3 + 2])
	arrays[Mesh.ARRAY_INDEX] = keep
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS if int(tt["nb"]) == 8 else 0)
	m.surface_set_material(0, _base_mesh.surface_get_material(0))
	return m


## Builds the severed part as a real mesh (its own triangles, skinned to the current pose,
## textured) on `rb`. Returns the part's world centre (the body's position), or INF on failure.
func _fill_polyy_gib(rb: RigidBody3D, part: int) -> Vector3:
	var tt := _tri_table()
	if tt.is_empty():
		return Vector3.INF
	var arrays: Array = tt["arrays"]
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
	var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
	var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var tp: PackedInt32Array = tt["tri_part"]
	var nb: int = tt["nb"]
	var bind_bone: PackedInt32Array = tt["bind_bone"]
	var skin := _mesh_inst.skin
	var base_xf := _skel.global_transform
	var mats: Array[Transform3D] = []
	for i in range(skin.get_bind_count()):
		var bb := bind_bone[i]
		mats.append(base_xf * (_skel.get_bone_global_pose(bb) if bb >= 0 else Transform3D.IDENTITY) * skin.get_bind_pose(i))
	var remap := {}
	var ov := PackedVector3Array()
	var on := PackedVector3Array()
	var ouv := PackedVector2Array()
	var oi := PackedInt32Array()
	for t in range(tp.size()):
		if tp[t] != part:
			continue
		for k in range(3):
			var vi := idx[t * 3 + k]
			if not remap.has(vi):
				var p := Vector3.ZERO
				var n := Vector3.ZERO
				for j in range(nb):
					var w := weights[vi * nb + j]
					if w <= 0.0:
						continue
					var bi := bones[vi * nb + j]
					if bi >= mats.size():
						continue
					p += (mats[bi] * verts[vi]) * w
					if not normals.is_empty():
						n += (mats[bi].basis * normals[vi]) * w
				remap[vi] = ov.size()
				ov.append(p)
				on.append(n.normalized() if n.length_squared() > 0.0 else Vector3.UP)
				ouv.append(uvs[vi] if not uvs.is_empty() else Vector2.ZERO)
			oi.append(int(remap[vi]))
	if ov.size() < 3:
		return Vector3.INF
	var lo := ov[0]
	var hi := ov[0]
	for p in ov:
		lo = lo.min(p)
		hi = hi.max(p)
	var centre := (lo + hi) * 0.5
	for i in range(ov.size()):
		ov[i] -= centre
	var ga := []
	ga.resize(Mesh.ARRAY_MAX)
	ga[Mesh.ARRAY_VERTEX] = ov
	ga[Mesh.ARRAY_NORMAL] = on
	ga[Mesh.ARRAY_TEX_UV] = ouv
	ga[Mesh.ARRAY_INDEX] = oi
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, ga)
	var mi := MeshInstance3D.new()
	mi.mesh = am
	mi.material_override = _base_mesh.surface_get_material(0)
	rb.add_child(mi)
	var box := BoxShape3D.new()
	box.size = ((hi - lo) * 0.75).max(Vector3(0.06, 0.06, 0.06))
	var cshape := CollisionShape3D.new()
	cshape.shape = box
	rb.add_child(cshape)
	return centre


static func _bits(v: int, a: int, b: int) -> int:
	return (1 if (v & a) != 0 else 0) + (1 if (v & b) != 0 else 0)


## Gameplay effects of missing limbs: arms cut reach and damage, legs cut speed, two
## legs gone = crawling (low, slow, smaller hitbox).
func _recompute_limb_effects() -> void:
	if _base_range < 0.0:
		_base_range = attack_range
		_base_damage = attack_damage
	var arms := _bits(severed, PART_ARM_L, PART_ARM_R)
	var legs := _bits(severed, PART_LEG_L, PART_LEG_R)
	attack_range = _base_range * (1.0 - ARM_REACH_LOSS * arms)
	attack_damage = _base_damage * (1.0 - ARM_DAMAGE_LOSS * arms)
	_leg_speed = float(LEG_SPEED[legs])
	var crawl := legs >= 2 and _supports_crawl()
	if crawl and not _crawling:
		_crawling = true
		_apply_crawl_shape()


func _apply_crawl_shape() -> void:
	var cs := get_node_or_null("Collision") as CollisionShape3D
	if cs != null and cs.shape is CapsuleShape3D:
		var shape := (cs.shape as CapsuleShape3D).duplicate() as CapsuleShape3D   # never edit the shared scene shape
		shape.height = maxf(shape.radius * 2.0 + 0.02, shape.height * CRAWL_HEIGHT)
		cs.shape = shape
		cs.position.y = shape.height * 0.5
	var hc := get_node_or_null("HeadCollision") as CollisionShape3D
	if hc != null:
		hc.position.y *= CRAWL_HEIGHT


func _fx_root() -> Node:
	if not is_inside_tree():
		return null
	var cur := get_tree().current_scene
	return cur if cur != null else get_tree().root


## A severed part tumbling away: a real physics body that never collides with actors.
func _spawn_gib(part: int) -> RigidBody3D:
	var scene := _fx_root()
	if scene == null:
		return null
	var rb := RigidBody3D.new()
	rb.collision_layer = 0
	rb.collision_mask = MASK_WORLD
	rb.mass = 2.0
	var at := global_transform * _joint_local(part)
	if _polyy:
		var centre := _fill_polyy_gib(rb, part)
		if centre != Vector3.INF:
			scene.add_child(rb)
			rb.global_position = centre
			return _launch_gib(rb)
	var mi := MeshInstance3D.new()
	var cshape := CollisionShape3D.new()
	if part == PART_HEAD:
		var s := SphereShape3D.new()
		s.radius = 0.17
		cshape.shape = s
		mi.mesh = _sphere_mesh(0.17, 10, 6)
	else:
		var r := 0.06 if (part == PART_ARM_L or part == PART_ARM_R) else 0.08
		var h := 0.6 if r < 0.07 else 0.8
		var c := CapsuleShape3D.new()
		c.radius = r
		c.height = h
		cshape.shape = c
		mi.mesh = _capsule_mesh(r, h, 8, 3)
	mi.material_override = _material(_gib_color(part))
	rb.add_child(mi)
	rb.add_child(cshape)
	scene.add_child(rb)
	rb.global_position = at
	return _launch_gib(rb)


func _launch_gib(rb: RigidBody3D) -> RigidBody3D:
	var away := _gib_dir
	if away.length_squared() < 0.01:
		away = Vector3(randf_range(-1.0, 1.0), 0.0, randf_range(-1.0, 1.0)).normalized()
	rb.linear_velocity = away * randf_range(2.5, 4.5) + Vector3(randf_range(-1.0, 1.0), randf_range(2.5, 4.5), randf_range(-1.0, 1.0))
	rb.angular_velocity = Vector3(randf_range(-9.0, 9.0), randf_range(-9.0, 9.0), randf_range(-9.0, 9.0))
	_blood_burst(rb.global_position, away, 40, 1.3)
	while _gibs.size() >= MAX_GIBS:
		var old = _gibs.pop_front()
		if is_instance_valid(old):
			old.queue_free()
	_gibs.append(rb)
	get_tree().create_timer(12.0).timeout.connect(func() -> void:
		if is_instance_valid(rb):
			rb.queue_free())
	last_gib = rb
	return rb


## Particles for one hit: more with damage, much more on a headshot.
static func blood_amount(amount: float, headshot: bool) -> int:
	var n := 10 + int(amount * 0.6)
	if headshot:
		n = int(n * 1.8)
	return clampi(n, 10, 90)


## Server: shows the hit on this peer and tells the rest.
func _hit_fx_all(hit_pos: Vector3, dir: Vector3, amount: float, headshot: bool) -> void:
	var p := hit_pos if hit_pos != Vector3.ZERO else global_position + Vector3.UP * 1.2
	_hit_fx(p, dir, amount, headshot)
	if multiplayer.has_multiplayer_peer() and multiplayer.get_peers().size() > 0:
		rpc("_rpc_hit_fx", p, dir, amount, headshot)


@rpc("authority", "call_remote", "unreliable")
func _rpc_hit_fx(pos: Vector3, dir: Vector3, amount: float, headshot: bool) -> void:
	_hit_fx(pos, dir, amount, headshot)


func _hit_fx(pos: Vector3, dir: Vector3, amount: float, headshot: bool) -> CPUParticles3D:
	_gib_dir = dir
	var ps := _blood_burst(pos, dir, blood_amount(amount, headshot), 1.0 + (0.4 if headshot else 0.0))
	_floor_splat(pos, amount, headshot)
	return ps


static func _blood_material() -> StandardMaterial3D:
	if _blood_mat == null:
		_blood_mat = _material(Color(0.5, 0.02, 0.02), 0.4)
	return _blood_mat


func _blood_burst(pos: Vector3, dir: Vector3, n: int, speed: float = 1.0) -> CPUParticles3D:
	var scene := _fx_root()
	if scene == null:
		return null
	var ps := CPUParticles3D.new()
	ps.one_shot = true
	ps.amount = n
	ps.lifetime = 0.7
	ps.explosiveness = 1.0
	ps.direction = (dir + Vector3.UP * 0.35).normalized()
	ps.spread = 38.0
	ps.initial_velocity_min = 1.5 * speed
	ps.initial_velocity_max = (3.0 + n * 0.04) * speed
	ps.gravity = Vector3(0.0, -9.8, 0.0)
	var sm := SphereMesh.new()
	sm.radius = 0.03
	sm.height = 0.06
	sm.radial_segments = 4
	sm.rings = 2
	ps.mesh = sm
	ps.material_override = _blood_material()
	ps.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	scene.add_child(ps)
	ps.global_position = pos
	ps.emitting = true
	get_tree().create_timer(1.3).timeout.connect(func() -> void:
		if is_instance_valid(ps):
			ps.queue_free())
	return ps


## Flat blood puddles on the floor below the hit: more and bigger for harder hits.
func _floor_splat(pos: Vector3, amount: float, headshot: bool) -> void:
	var scene := _fx_root()
	if scene == null:
		return
	var q := PhysicsRayQueryParameters3D.create(pos, pos + Vector3.DOWN * 3.0, MASK_WORLD, [get_rid()])
	var res := get_world_3d().direct_space_state.intersect_ray(q)
	if res.is_empty():
		return
	var count := clampi(1 + int(amount / 40.0) + (2 if headshot else 0), 1, 4)
	for i in range(count):
		var cm := CylinderMesh.new()
		cm.top_radius = randf_range(0.08, 0.16) + minf(amount, 100.0) * 0.002
		cm.bottom_radius = cm.top_radius
		cm.height = 0.004
		cm.radial_segments = 8
		cm.rings = 1
		var mi := MeshInstance3D.new()
		mi.mesh = cm
		mi.material_override = _blood_material()
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		scene.add_child(mi)
		var fp: Vector3 = res["position"]
		mi.global_position = fp + Vector3(randf_range(-0.5, 0.5), 0.012 + 0.002 * i, randf_range(-0.5, 0.5))
		while _decals.size() >= MAX_DECALS:
			var old = _decals.pop_front()
			if is_instance_valid(old):
				old.queue_free()
		_decals.append(mi)


# ================================================================== senses / alerts

func hear_noise(pos: Vector3, radius: float) -> void:
	if not multiplayer.is_server() or state_id == State.DEAD:
		return
	var d := global_position.distance_to(pos)
	var eff := radius * hearing_scale * (1.0 + 0.3 * night_mult)
	if d > eff:
		return
	if state_id == State.CHASE or state_id == State.ATTACK:
		return
	# loud + close: go straight at it; otherwise investigate the noise spot
	var jitter := Vector3(randf_range(-3.0, 3.0), 0.0, randf_range(-3.0, 3.0)) * clampf(d / 40.0, 0.2, 1.5)
	if state_id != State.INVESTIGATE or d < global_position.distance_to(_investigate_pos):
		_investigate_pos = pos + jitter
	_set_state(State.INVESTIGATE)


func alert_to(p: Player) -> void:
	if not multiplayer.is_server() or state_id == State.DEAD or p == null:
		return
	_target = p
	_last_known = p.global_position
	_lost_timer = 0.0
	if state_id != State.CHASE and state_id != State.ATTACK:
		_set_state(State.CHASE)
		_alert_neighbors(p)


func _alert_neighbors(p: Player) -> void:
	for n in get_tree().get_nodes_in_group("zombies"):
		var z := n as Zombie
		if z == null or z == self or z.state_id == State.DEAD:
			continue
		if z.state_id == State.CHASE or z.state_id == State.ATTACK:
			continue
		if z.global_position.distance_to(global_position) < 14.0:
			z._target = p
			z._last_known = p.global_position
			z._lost_timer = 0.0
			z._set_state(State.CHASE)


func _vis_mult(p: Player) -> float:
	var m := 1.0 + 0.25 * night_mult
	if p.is_sprinting:
		m *= 1.35
	elif p.crouching:
		m *= 0.55
	return m


func _can_see(p: Player, d: float) -> bool:
	if d > sight_range * _vis_mult(p):
		return false
	var to := p.global_position - global_position
	to.y = 0.0
	if d > 3.0:
		var fwd := -global_transform.basis.z
		fwd.y = 0.0
		if fwd.normalized().dot(to.normalized()) < cos(deg_to_rad(sight_fov_deg * 0.5)):
			return false
	var from := global_position + Vector3.UP * 1.6
	var q := PhysicsRayQueryParameters3D.create(from, p.global_position + Vector3.UP * 1.4, MASK_WORLD, [get_rid()])
	return get_world_3d().direct_space_state.intersect_ray(q).is_empty()


func _perceive() -> void:
	var best: Player = null
	var best_d := INF
	for n in get_tree().get_nodes_in_group("players"):
		var p := n as Player
		if p == null or p.is_dead:
			continue
		var d := global_position.distance_to(p.global_position)
		if d < best_d and _can_see(p, d):
			best = p
			best_d = d
	if best != null:
		_target = best
		_last_known = best.global_position
		_lost_timer = 0.0
		if state_id != State.CHASE and state_id != State.ATTACK:
			_set_state(State.CHASE)
			_alert_neighbors(best)
	elif state_id == State.CHASE or state_id == State.ATTACK:
		_lost_timer += 0.2
		if _lost_timer > 6.0:
			_target = null
			_investigate_pos = _last_known
			_set_state(State.INVESTIGATE)


func _separation() -> void:
	_sep = Vector3.ZERO
	for n in get_tree().get_nodes_in_group("zombies"):
		var z := n as Zombie
		if z == null or z == self or z.state_id == State.DEAD:
			continue
		var off := global_position - z.global_position
		off.y = 0.0
		var d := off.length()
		if d < 1.0 and d > 0.001:
			_sep += off / d * (1.0 - d)


# ================================================================== state machine

func _set_state(s: int) -> void:
	state_id = s
	_state_time = 0.0
	match s:
		State.IDLE:
			_state_limit = randf_range(3.0, 8.0)
		State.WANDER:
			var ang := randf() * TAU
			var r := randf_range(3.0, wander_radius)
			_wander_target = _home + Vector3(cos(ang) * r, 0.0, sin(ang) * r)
			_state_limit = 12.0
		State.INVESTIGATE:
			_state_limit = 16.0
		State.ATTACK:
			_attack_wind = false
			_attack_timer = 0.0
	if s != State.ATTACK:
		winding = false


func _physics_process(delta: float) -> void:
	if not multiplayer.is_server():
		return
	if state_id == State.DEAD:
		if not is_on_floor():
			velocity.y -= GRAVITY * delta
		velocity.x = 0.0
		velocity.z = 0.0
		move_and_slide()
		return
	if not is_on_floor():
		velocity.y -= GRAVITY * delta
	else:
		velocity.y = maxf(velocity.y, -1.0)
	_state_time += delta
	_jump_cool = maxf(0.0, _jump_cool - delta)
	_attack_cool = maxf(0.0, _attack_cool - delta)
	_think_timer -= delta
	if _think_timer <= 0.0:
		_think_timer = 0.2
		_perceive()
		_separation()
	_nav_timer -= delta
	if _nav_timer <= 0.0:
		_nav_timer = 2.0
		_use_nav = NavigationServer3D.map_get_regions(nav.get_navigation_map()).size() > 0
	if _stagger > 0.0:
		_stagger -= delta
		velocity.x = move_toward(velocity.x, 0.0, 10.0 * delta)
		velocity.z = move_toward(velocity.z, 0.0, 10.0 * delta)
		move_and_slide()
		return
	match state_id:
		State.IDLE:
			_do_idle(delta)
		State.WANDER:
			_do_wander(delta)
		State.INVESTIGATE:
			_do_investigate(delta)
		State.CHASE:
			_do_chase(delta)
		State.ATTACK:
			_do_attack(delta)
	move_and_slide()


func _do_idle(delta: float) -> void:
	_halt(delta)
	if _state_time > _state_limit:
		_set_state(State.WANDER)


func _do_wander(delta: float) -> void:
	var to := _wander_target - global_position
	to.y = 0.0
	if to.length() < 1.2 or _state_time > _state_limit:
		_set_state(State.IDLE)
		return
	_steer(_wander_target, walk_speed * _speed_mult(), delta)


func _do_investigate(delta: float) -> void:
	var to := _investigate_pos - global_position
	to.y = 0.0
	if to.length() < 1.6:
		_halt(delta)
		if _state_time > 3.0 + _state_limit * 0.0:
			_home = global_position
			_set_state(State.WANDER)
		return
	if _state_time > _state_limit:
		_set_state(State.WANDER)
		return
	_steer(_investigate_pos, investigate_speed * _speed_mult(), delta)


func _do_chase(delta: float) -> void:
	if _target == null or not is_instance_valid(_target) or _target.is_dead:
		_target = null
		_investigate_pos = _last_known
		_set_state(State.INVESTIGATE)
		return
	var tp := _target.global_position
	var flat := tp - global_position
	flat.y = 0.0
	if flat.length() < attack_range * 0.9 and absf(tp.y - global_position.y) < 1.6:
		_set_state(State.ATTACK)
		return
	if _attack_blocking_piece(tp, delta):
		return
	var spd := (runner_speed if runner else chase_speed) * _speed_mult()
	_steer(tp, spd, delta)


func _do_attack(delta: float) -> void:
	if _target == null or not is_instance_valid(_target) or _target.is_dead:
		_target = null
		_set_state(State.INVESTIGATE)
		_investigate_pos = _last_known
		return
	var to := _target.global_position - global_position
	to.y = 0.0
	var dist := to.length()
	_face(to, 10.0, delta)
	velocity.x = move_toward(velocity.x, 0.0, 30.0 * delta)
	velocity.z = move_toward(velocity.z, 0.0, 30.0 * delta)
	if _attack_wind:
		_attack_timer -= delta
		if _attack_timer <= 0.0:
			_attack_wind = false
			winding = false
			_attack_cool = attack_interval
			if dist < attack_range * 1.3:
				_target.request_damage(attack_damage * (1.0 + 0.3 * night_mult), false, 0)
		return
	if dist > attack_range * 1.3:
		if _attack_cool <= 0.0:
			_set_state(State.CHASE)
		return
	if _attack_cool <= 0.0:
		_attack_wind = true
		_attack_timer = wind_up_time
		winding = true


func _speed_mult() -> float:
	return (1.0 + 0.2 * night_mult) * _leg_speed


## While chasing: if a player-built piece (wall, barricade, window, closed door) is in
## the way, stop and chew through it via Building.damage_piece (server only).
## Returns true when the zombie is busy attacking a piece this frame.
func _attack_blocking_piece(tp: Vector3, delta: float) -> bool:
	_piece_cool = maxf(0.0, _piece_cool - delta)
	var building := get_node_or_null("/root/Building")
	if building == null:
		return false
	var piece_id := _find_blocking_piece(building, tp)
	if piece_id <= 0:
		return false
	var to := tp - global_position
	to.y = 0.0
	_face(to, 10.0, delta)
	_halt(delta)
	if _piece_cool <= 0.0:
		_piece_cool = piece_interval
		_attack_anim = 0.6
		building.call("damage_piece", piece_id, piece_damage * (1.0 + 0.3 * night_mult))
	return true


func _find_blocking_piece(building: Node, tp: Vector3) -> int:
	var pieces: Dictionary = building.get("pieces")
	# 1) what the last move bumped into
	for i in range(get_slide_collision_count()):
		var c := get_slide_collision(i)
		if absf(c.get_normal().y) > 0.5:
			continue
		var id := _piece_id_of(c.get_collider(), pieces)
		if id > 0:
			return id
	# 2) a piece directly between the zombie and its target
	var flat := tp - global_position
	flat.y = 0.0
	if flat.length_squared() < 0.01:
		return 0
	var from := global_position + Vector3.UP * 1.0
	var to := from + flat.normalized() * (attack_range * 1.1 + 0.3)
	var q := PhysicsRayQueryParameters3D.create(from, to, MASK_WORLD, [get_rid()])
	var res := get_world_3d().direct_space_state.intersect_ray(q)
	if res.is_empty():
		return 0
	return _piece_id_of(res["collider"], pieces)


## Walks up from a collider to the node carrying the "piece_id" meta. 0 = not a
## player-built piece (or an open door, which can be walked through).
func _piece_id_of(col: Object, pieces: Dictionary) -> int:
	var node := col as Node
	for _i in range(4):
		if node == null:
			return 0
		if node.has_meta("piece_id"):
			var id := int(node.get_meta("piece_id"))
			var info: Dictionary = pieces.get(id, {})
			if info.is_empty() or bool(info.get("open", false)):
				return 0
			return id
		node = node.get_parent()
	return 0


# ================================================================== movement helpers

func _halt(delta: float) -> void:
	velocity.x = move_toward(velocity.x, 0.0, 12.0 * delta)
	velocity.z = move_toward(velocity.z, 0.0, 12.0 * delta)


func _face(dir: Vector3, turn: float, delta: float) -> void:
	if dir.length_squared() < 0.0001:
		return
	var yaw := atan2(-dir.x, -dir.z)
	rotation.y = lerp_angle(rotation.y, yaw, clampf(turn * delta, 0.0, 1.0))


func _steer(target_pos: Vector3, speed: float, delta: float) -> void:
	var aim := target_pos
	if _use_nav:
		nav.target_position = target_pos
		if not nav.is_navigation_finished():
			aim = nav.get_next_path_position()
	var dir := aim - global_position
	dir.y = 0.0
	if dir.length() < 0.05:
		_halt(delta)
		return
	dir = dir.normalized()
	_avoid_timer -= delta
	if _avoid_timer <= 0.0:
		_avoid_timer = 0.12
		_avoid_angle = _pick_clear_angle(dir)
	dir = dir.rotated(Vector3.UP, _avoid_angle)
	dir = (dir + _sep * 0.8).normalized()
	var accel := 14.0
	velocity.x = move_toward(velocity.x, dir.x * speed, accel * delta)
	velocity.z = move_toward(velocity.z, dir.z * speed, accel * delta)
	_face(dir, 7.0 if state_id != State.CHASE else 10.0, delta)
	if is_on_wall() and is_on_floor() and _jump_cool <= 0.0 and (state_id == State.CHASE or state_id == State.INVESTIGATE):
		velocity.y = 5.0   # clamber low fences / curbs
		_jump_cool = 1.0


## Whisker probe: returns the smallest turn (radians) that has a clear path ahead.
func _pick_clear_angle(dir: Vector3) -> float:
	var space := get_world_3d().direct_space_state
	var base := global_position + Vector3.UP * 0.5
	var angles := [0.0, 0.6, -0.6, 1.2, -1.2, 1.9, -1.9]
	if _avoid_angle < 0.0:
		angles = [0.0, -0.6, 0.6, -1.2, 1.2, -1.9, 1.9]
	for a in angles:
		var d := dir.rotated(Vector3.UP, a as float)
		var q := PhysicsRayQueryParameters3D.create(base, base + d * 1.7, MASK_WORLD, [get_rid()])
		if space.intersect_ray(q).is_empty():
			return a as float
	return 2.6


# ================================================================== visuals

func _process(delta: float) -> void:
	if not _built:
		return
	var moved := global_position - _last_pos
	moved.y = 0.0
	_last_pos = global_position
	_anim_speed = lerpf(_anim_speed, moved.length() / maxf(delta, 0.0001), clampf(delta * 8.0, 0.0, 1.0))
	_anim_phase += delta * (2.0 + _anim_speed * 1.6)
	_attack_anim = maxf(0.0, _attack_anim - delta)
	_hit_flash = maxf(0.0, _hit_flash - delta)
	_crawl_t = move_toward(_crawl_t, 1.0 if _crawling else 0.0, delta * 2.5)
	if _sev_applied != severed:
		_apply_severed(false)   # late joiner: parts already gone when this zombie spawned here
	_wind_pose = move_toward(_wind_pose, 1.0 if winding else 0.0, delta * (5.0 if winding else 16.0))
	# a drop in (replicated) health is a hit on every peer: play the flinch
	if health < _prev_health - 0.01 and state_id != State.DEAD:
		_flinch = FLINCH_TIME
		_flinch_side = 1.0 if (variant_seed + int(_prev_health)) % 2 == 0 else -1.0
	_prev_health = health
	_flinch = maxf(0.0, _flinch - delta)
	var dead := state_id == State.DEAD
	_fall = move_toward(_fall, 1.0 if dead else 0.0, delta / (DEATH_TIME * (1.3 if kind == KIND_BLOATER or kind == KIND_BRUTE else 1.0)))
	# Attack: the replicated wind-up's rising edge starts the swipe clip on every peer, timed so
	# the swipe reaches full extension when the wind-up ends (= when the server deals damage).
	if not dead:
		if winding and not _was_winding:
			_start_attack_clip(wind_up_time)
			play_voice(VOICE_ATTACK)
		elif _was_winding and not winding:
			_atk_speed = 1.25   # follow-through after the hit
		elif _attack_anim > 0.5 and not _atk_active:
			_start_attack_clip(0.3, ATTACK_HIT_T - 0.4)   # server-side strike on a built piece (no wind-up)
	_was_winding = winding
	_update_voice(delta, dead)
	_animate(delta, dead)
	_pose_body(dead)
	if _mat_skin:
		_mat_skin.emission_enabled = _hit_flash > 0.0
		_mat_skin.emission = Color(0.8, 0.1, 0.1)


func _start_attack_clip(lead: float, from: float = 0.0) -> void:
	_atk_active = true
	_atk_speed = clampf((ATTACK_HIT_T - from) / maxf(lead, 0.05), 0.6, 3.0)
	if _anim_player != null and _anim_player.has_animation(CLIP_ATTACK):
		_anim_player.play(CLIP_ATTACK, 0.1)
		_anim_player.seek(from, false)
		_clip = CLIP_ATTACK


## Picks the clip for the current state and advances the AnimationPlayer by hand (manual
## callback mode), so bone overrides and hit tests always see this frame's pose. Something is
## always playing: the rest pose (arms held out) is never shown.
func _animate(delta: float, dead: bool) -> void:
	if _anim_player == null:
		return
	var want := CLIP_IDLE
	var spd := 1.0
	if dead:
		want = _clip if _clip != "" else CLIP_IDLE
		spd = maxf(0.0, 1.0 - _fall * 1.5)   # the clip winds down as the body collapses
	elif _atk_active:
		if _clip != CLIP_ATTACK or not _anim_player.is_playing() or _anim_player.current_animation_position >= _anim_player.current_animation_length - 0.02:
			_atk_active = false
		else:
			want = CLIP_ATTACK
			spd = _atk_speed
	if not dead and not _atk_active:
		var legs := _bits(severed, PART_LEG_L, PART_LEG_R)
		var chasing := state_id == State.CHASE or state_id == State.ATTACK
		if _crawling:
			want = CLIP_REACH   # legless: clawing forward on its belly
			spd = clampf(0.5 + _anim_speed, 0.5, 1.5)
		elif _anim_speed > 0.2:
			if legs == 1:
				want = CLIP_DRAG
			elif chasing and (kind != KIND_RUNNER or _player_near(REACH_NEAR)):
				want = CLIP_REACH
			else:
				want = CLIP_SHAMBLE
			var cap := ANIM_CAP_RUNNER if kind == KIND_RUNNER else ANIM_CAP_WALKER
			spd = clampf(_anim_speed / maxf(_clip_speed(want), 0.05), 0.6, cap)
	if want != _clip or (not _anim_player.is_playing() and not dead):
		if _anim_player.has_animation(want):
			_anim_player.play(want, 0.25)
		_clip = want
	_anim_player.speed_scale = spd
	_anim_player.advance(delta)


func _player_near(dist: float) -> bool:
	for n in get_tree().get_nodes_in_group("players"):
		var p := n as Node3D
		if p != null and p.global_position.distance_squared_to(global_position) < dist * dist:
			return true
	return false


## Ground speed (m/s) at which `clip` at 1x keeps the feet planted, for this model and scale.
func _clip_speed(clip: String) -> float:
	var info: Dictionary = _model_info.get(_model_path, {})
	var sp: Dictionary = info.get("speeds", {})
	if sp.has(clip):
		return float(sp[clip]) * _scale
	return float(CLIP_SPEED_FALLBACK.get(clip, 0.2)) * _height


## Whole-body offsets on top of the clip: crawl pitch, flinch, death topple.
func _pose_body(dead: bool) -> void:
	if dead:
		_death_pose()
		return
	_body.rotation = Vector3.ZERO
	_body.position = Vector3.ZERO
	if _crawl_t > 0.0:
		# legless: pitched onto the belly; the hips (rotated about the feet) are brought back down
		# to the ground over the origin
		var a := -1.3 * _crawl_t
		var hip := _height * 0.52
		_body.rotation.x = a
		_body.position = Vector3(0.0, 0.12 - hip * cos(a), -hip * sin(a)).lerp(Vector3.ZERO, 1.0 - _crawl_t)
	if _flinch > 0.0:
		_apply_flinch()


func _on_state_applied() -> void:
	if state_id == State.DEAD and not _dead_handled:
		_dead_handled = true
		# bullets and bodies pass through corpses on every peer
		collision_layer = 0
		collision_mask = MASK_WORLD
		if _voice != null and _voice.playing and _voice_prio < 2:
			_voice.stop()
	# first sight of a player (replicated state change): aggro shout on every peer
	var chasing := state_id == State.CHASE or state_id == State.ATTACK
	if chasing and not _was_chasing and _voice != null and _aggro_cool <= 0.0:
		_aggro_cool = 8.0
		play_voice(VOICE_AGGRO)
		_groan_t = maxf(_groan_t, 3.0)
	_was_chasing = chasing


var _was_chasing: bool = false


func _build_body() -> void:
	_body = Node3D.new()
	_body.name = "Body"
	add_child(_body)
	_mat_skin = _material(Color(0.6, 0.66, 0.52))
	_mat_shirt = _material(Color(0.4, 0.3, 0.3))
	_mat_pants = _material(Color(0.25, 0.28, 0.35))
	_mat_blood = _material(Color(0.35, 0.03, 0.03), 0.6)
	# Part pivots: kept so a severed part can be "hidden" uniformly (the skinned mesh itself
	# is cut in _update_body_mesh).
	_head = Node3D.new()
	_head.name = "HeadPivot"
	_body.add_child(_head)
	for i in range(2):
		var arm := Node3D.new()
		arm.name = "ArmPivot%d" % i
		_body.add_child(arm)
		_arms.append(arm)
		var leg := Node3D.new()
		leg.name = "LegPivot%d" % i
		_body.add_child(leg)
		_legs.append(leg)
	if not _build_polyy():
		_build_fallback()
	_built = true
	_build_voice()


## Name of the Polyy model for this zombie ("zombie_cop", ...). Deterministic from kind and the
## replicated variant_seed, so every peer builds the same one.
func model_name() -> String:
	var pool: Array[String] = WALKER_MODELS
	match kind:
		KIND_RUNNER:
			pool = RUNNER_MODELS
		KIND_BLOATER:
			pool = BLOATER_MODELS
		KIND_BRUTE:
			pool = BRUTE_MODELS
	return pool[posmod(variant_seed, pool.size())]


func _build_polyy() -> bool:
	var path := MODEL_DIR + model_name() + ".glb"
	if not ResourceLoader.exists(path):
		return false
	var ps := load(path) as PackedScene
	if ps == null:
		return false
	var model := ps.instantiate() as Node3D
	if model == null:
		return false
	var skel := model.find_child("Skeleton3D", true, false) as Skeleton3D
	var ap := model.find_child("AnimationPlayer", true, false) as AnimationPlayer
	var mi: MeshInstance3D = null
	for n in model.find_children("*", "MeshInstance3D", true, false):
		mi = n as MeshInstance3D
		break
	if skel == null or ap == null or mi == null or mi.mesh == null:
		model.free()
		return false
	_model_root = model
	_model_path = path
	_skel = skel
	_anim_player = ap
	_mesh_inst = mi
	_base_mesh = mi.mesh
	_bones.clear()
	for short in ["Hips", "Spine", "Spine2", "Neck", "Head", "LeftArm", "LeftForeArm", "LeftHand",
			"RightArm", "RightForeArm", "RightHand", "LeftUpLeg", "LeftLeg", "LeftFoot",
			"RightUpLeg", "RightLeg", "RightFoot"]:
		_bones[short] = skel.find_bone("mixamorig_" + short)
	_bone_head = int(_bones["Head"])
	_bone_arm = [int(_bones["LeftArm"]), int(_bones["RightArm"])]
	_bone_leg = [int(_bones["LeftUpLeg"]), int(_bones["RightUpLeg"])]
	# realistic height: models run 1.25-1.95 m; short ones are scaled up to adult size
	var native := maxf(mi.get_aabb().size.y, 0.5)
	var rng := RandomNumberGenerator.new()
	rng.seed = variant_seed
	var target := native * rng.randf_range(0.97, 1.03)
	if native < MIN_HEIGHT:
		target = rng.randf_range(1.62, 1.74)
	_height = clampf(target, MIN_HEIGHT, MAX_HEIGHT)
	_scale = _height / native
	model.scale = Vector3(_scale, _scale, _scale)
	model.rotation.y = PI   # the pack faces +Z; zombies face -Z
	_body.add_child(model)
	# private material copy: the hit flash must not light up every zombie sharing the import
	var src := mi.get_active_material(0) as StandardMaterial3D
	if src != null:
		_mat_skin = src.duplicate() as StandardMaterial3D
		mi.material_override = _mat_skin
	_polyy = true
	_setup_clips()
	_size_capsule(mi.get_aabb())
	return true


func _setup_clips() -> void:
	for c in LOOP_CLIPS:
		if _anim_player.has_animation(c):
			_anim_player.get_animation(c).loop_mode = Animation.LOOP_LINEAR   # shared import resource: same for all
	_anim_player.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	if not _model_info.has(_model_path):
		_model_info[_model_path] = {"speeds": _measure_clips()}
	if _anim_player.has_animation(CLIP_IDLE):
		_anim_player.play(CLIP_IDLE)
		_anim_player.seek(randf() * _anim_player.get_animation(CLIP_IDLE).length, true)   # idles out of step
		_clip = CLIP_IDLE


## Ground speed of each walk clip at 1x (native size): two steps per loop, each as long as the
## feet's front-to-back spread. Measured once per model.
func _measure_clips() -> Dictionary:
	var out := {}
	var lf := int(_bones.get("LeftFoot", -1))
	var rf := int(_bones.get("RightFoot", -1))
	if lf < 0 or rf < 0:
		return out
	for clip in [CLIP_SHAMBLE, CLIP_REACH, CLIP_DRAG]:
		if not _anim_player.has_animation(clip):
			continue
		var anim := _anim_player.get_animation(clip)
		_anim_player.play(clip)
		var lo := INF
		var hi := -INF
		for i in range(17):
			_anim_player.seek(anim.length * i / 16.0, true)
			for b in [lf, rf]:
				var z := _skel.get_bone_global_pose(b).origin.z
				lo = minf(lo, z)
				hi = maxf(hi, z)
		if hi > lo and anim.length > 0.0:
			out[clip] = 2.0 * (hi - lo) / anim.length
	_anim_player.stop()
	return out


func _size_capsule(aabb: AABB) -> void:
	var r := clampf(aabb.size.z * _scale * 0.5, 0.28, 0.46)
	if kind == KIND_BLOATER or kind == KIND_BRUTE:
		r = maxf(r, 0.42)
	var cs := get_node_or_null("Collision") as CollisionShape3D
	if cs != null and cs.shape is CapsuleShape3D:
		var shape := (cs.shape as CapsuleShape3D).duplicate() as CapsuleShape3D   # scene sub-resource is shared by every zombie
		shape.radius = r
		shape.height = maxf(_height, r * 2.0 + 0.02)
		cs.shape = shape
		cs.position.y = shape.height * 0.5


## Asset missing: a plain capsule body so the zombie still works.
func _build_fallback() -> void:
	_height = 1.75
	_mesh(_body, _capsule_mesh(0.28, 1.7, 10, 4), Vector3(0, 0.85, 0), _mat_skin)


func _rebuild_model() -> void:
	if _model_root != null:
		_model_root.queue_free()
	_model_root = null
	_polyy = false
	_skel = null
	_anim_player = null
	_mesh_inst = null
	_mesh_mask = 0
	for s in _stumps:
		if is_instance_valid(s):
			s.queue_free()
	_stumps.clear()
	if not _build_polyy():
		_build_fallback()
	_sev_applied = 0   # _process re-applies the cut mesh and stumps (no gibs)
	if _voice != null:
		_voice.position.y = _height * 0.9


func _apply_kind() -> void:
	match kind:
		KIND_RUNNER:
			max_health = 70.0
			attack_damage = 9.0
			attack_interval = 0.9
			wind_up_time = 0.35
			sight_range = 32.0
		KIND_BLOATER:
			max_health = 260.0
			walk_speed = 0.6
			investigate_speed = 1.6
			chase_speed = 2.3
			attack_damage = 22.0
			attack_interval = 1.6
			wind_up_time = 0.8
			attack_range = 1.95
			piece_damage = 40.0
		KIND_BRUTE:
			max_health = 220.0
			walk_speed = 0.7
			investigate_speed = 1.8
			chase_speed = 2.9
			attack_damage = 28.0
			attack_interval = 1.5
			wind_up_time = 0.7
			attack_range = 1.85
			piece_damage = 50.0
			sight_range = 26.0
		_:
			kind = KIND_WALKER
	runner = kind == KIND_RUNNER


## The look follows variant_seed; a seed that changes after the build (late replication)
## rebuilds the model so every peer shows the same zombie.
func _apply_variant() -> void:
	if not _built or not _polyy:
		return
	if MODEL_DIR + model_name() + ".glb" != _model_path:
		_rebuild_model()


## Hit reaction: the whole body snaps back and twists to one side (on top of the clip).
func _apply_flinch() -> void:
	var f := sin(_flinch / FLINCH_TIME * PI)
	var weight := 0.5 if kind == KIND_BLOATER or kind == KIND_BRUTE else 1.0
	_body.rotation.x += 0.22 * f * weight
	_body.rotation.z += 0.1 * f * _flinch_side * weight
	_body.rotation.y += 0.15 * f * _flinch_side * weight


## Death: the clip winds down while the body topples (forward or backward by variant).
func _death_pose() -> void:
	var k := _fall
	var topple := clampf((k - 0.1) / 0.9, 0.0, 1.0)
	topple = topple * topple * (3.0 - 2.0 * topple)
	var side := 1.0 if variant_seed % 2 == 0 else -1.0
	var dir := 1.0 if variant_seed % 3 == 0 else -1.0   # +1 falls backwards
	_body.rotation = Vector3(dir * topple * PI * 0.5, 0.0, side * topple * 0.2)
	_body.position = Vector3(0.0, 0.08 * topple, 0.0)


# ================================================================== voice

func _build_voice() -> void:
	if not _polyy:
		return
	_rng.randomize()
	_voice = AudioStreamPlayer3D.new()
	_voice.name = "Voice"
	_voice.position = Vector3(0.0, _height * 0.9, 0.0)
	_voice.max_distance = VOICE_RANGE
	_voice.unit_size = 4.0
	_voice.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
	_voice.volume_db = -3.0
	_voice.max_db = 2.0
	_voice.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_DISABLED
	_voice.finished.connect(_on_voice_finished)
	add_child(_voice)
	_groan_t = _rng.randf_range(1.0, GROAN_MAX)   # first groan staggered: a horde never moans in sync


func _exit_tree() -> void:
	if _voice != null:
		_voices.erase(_voice)
		_voice.stop()   # also releases the stream playback when the game quits mid-groan


func _on_voice_finished() -> void:
	_voices.erase(_voice)


static func _stream(path: String) -> AudioStream:
	return load(path) as AudioStream if ResourceLoader.exists(path) else null   # ResourceLoader caches it


func _stream_for(what: int) -> AudioStream:
	if kind == KIND_RUNNER:
		return _stream(SND_FAST)
	match what:
		VOICE_AGGRO:
			return _stream(SND_GROANS[0])
		VOICE_ATTACK:
			return _stream(SND_GROANS[2])
	return _stream(SND_GROANS[_rng.randi_range(0, SND_GROANS.size() - 1)])


## Plays a line on this zombie's voice (local peer). Groans are skipped when MAX_VOICES zombies
## already speak; aggro/attack lines steal the farthest groan instead. Returns true if it plays.
func play_voice(what: int) -> bool:
	if _voice == null or not _voice.is_inside_tree():
		return false
	var prio := 1 if what == VOICE_GROAN else 2
	if _voice.playing and _voice_prio >= prio:
		return false
	var stream := _stream_for(what)
	if stream == null:
		return false
	var cam := get_viewport().get_camera_3d()
	if cam != null and cam.global_position.distance_to(_voice.global_position) > VOICE_RANGE:
		return false   # out of earshot on this peer
	for i in range(_voices.size() - 1, -1, -1):
		var v = _voices[i]
		if not is_instance_valid(v) or not (v as AudioStreamPlayer3D).playing:
			_voices.remove_at(i)
	if not _voices.has(_voice) and _voices.size() >= MAX_VOICES:
		if prio < 2 or not _steal_voice(cam):
			return false
	_voice.stream = stream
	_voice.pitch_scale = _rng.randf_range(0.9, 1.1)
	_voice_prio = prio
	_voice.set_meta("prio", prio)
	_voice.play()
	if not _voices.has(_voice):
		_voices.append(_voice)
	return true


func _steal_voice(cam: Camera3D) -> bool:
	var best: AudioStreamPlayer3D = null
	var best_d := -1.0
	for v in _voices:
		var p := v as AudioStreamPlayer3D
		if int(p.get_meta("prio", 1)) >= 2:
			continue
		var d := p.global_position.distance_to(cam.global_position) if cam != null else 0.0
		if d > best_d:
			best_d = d
			best = p
	if best == null:
		return false
	best.stop()
	_voices.erase(best)
	return true


func _update_voice(delta: float, dead: bool) -> void:
	if _voice == null:
		return
	_aggro_cool = maxf(0.0, _aggro_cool - delta)
	if dead:
		return
	_groan_t -= delta
	if _groan_t <= 0.0:
		var chasing := state_id == State.CHASE or state_id == State.ATTACK
		_groan_t = _rng.randf_range(GROAN_MIN, GROAN_MAX) * (0.6 if chasing else 1.0)
		play_voice(VOICE_GROAN)


static func _box_mesh(size: Vector3) -> BoxMesh:
	var m := BoxMesh.new()
	m.size = size
	return m


static func _capsule_mesh(radius: float, height: float, seg: int = 12, rings: int = 6) -> Mesh:
	var m := CapsuleMesh.new()
	m.radius = radius
	m.height = maxf(height, radius * 2.0 + 0.001)
	m.radial_segments = seg
	m.rings = rings
	return GunMesh.faceted(m)


## Faceted ellipsoid: `squash` scales its height relative to the diameter.
static func _sphere_mesh(radius: float, seg: int = 12, rings: int = 7, squash: float = 1.0) -> Mesh:
	var m := SphereMesh.new()
	m.radius = radius
	m.height = radius * 2.0 * squash
	m.radial_segments = seg
	m.rings = rings
	return GunMesh.faceted(m)


static func _material(color: Color, rough: float = 0.95) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = rough
	return m


static func _mesh(parent: Node3D, mesh: Mesh, pos: Vector3, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	parent.add_child(mi)
	return mi

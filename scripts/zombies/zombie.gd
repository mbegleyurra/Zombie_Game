class_name Zombie
extends CharacterBody3D
## Humanoid zombie. AI runs ONLY on the multiplayer server; clients receive position/rotation/
## state/health/severed limbs through a MultiplayerSynchronizer built in _ready and only animate.
## Works without a baked navmesh (whisker steering); uses NavigationAgent3D if a navmesh exists.
##
## Body: one of the 16 Polyy.AI "3D Zombies Pack" models (CC0, assets/polyy_zombies/), picked
## deterministically from `kind` + the replicated `variant_seed` so every peer shows the same model,
## wrapped in zombie_rig.gd (Mixamo skeleton, one skinned mesh). Upright it is driven by the pack's own
## clips (Idle / Shamble / Reach / Drag / Attack; playback speed follows ground speed); lying flat
## (crawling, squirming, knocked down) and dying it is posed procedurally on the same skeleton.
## Dismemberment cuts the actual triangles of a bone chain out of the body and throws them as a
## physics gib, leaves a torn stump with a bone stub that spurts blood, and changes how the zombie
## moves and fights (see _recompute_limb_effects). Voice: one spatial voice per zombie (groans,
## aggro shout, attack grunt; OpenGameArt "Zombie noises and moans", CC0), from replicated state.
##
## Public API:
##   request_damage(amount, headshot, attacker_peer)  (bullets call this; routes to server)
##   request_hit(amount, headshot, attacker, hit_pos, shot_dir)  (bullets with a hit point)
##   is_head_hit(world_pos)
##   hear_noise(pos, radius)    (called via group "zombies" by Player.emit_noise)
##   alert_to(player)           (aggro on a player)
##   model_name() -> String     (Polyy model this zombie uses, e.g. "zombie_cop")
##   play_voice(what)           (VOICE_GROAN / VOICE_AGGRO / VOICE_ATTACK, local peer only)
##   signal died(zombie)

signal died(zombie: Zombie)

enum State { IDLE, WANDER, INVESTIGATE, CHASE, ATTACK, DEAD }

const Rig = preload("res://scripts/zombies/zombie_rig.gd")
const Gore = preload("res://scripts/zombies/zombie_gore.gd")
const Anatomy = preload("res://scripts/zombies/zombie_anatomy.gd")

const GRAVITY := 18.0
const MASK_WORLD := 1
const KIND_WALKER := 0
const KIND_RUNNER := 1
const KIND_BLOATER := 2
const KIND_BRUTE := 3
const FLINCH_TIME := 0.28
const DEATH_TIME := 1.1   ## seconds for the full collapse animation
const WALKER_HEIGHT := 1.74      ## walker height, feet to crown
const WALKER_HEAD_LINE := 1.36   ## legacy head line (procedural fallback / tests); rig zombies test the real head
const WALKER_RADIUS := 0.3       ## collision capsule radius (fallback; Polyy zombies size it from the model)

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
## Stride matching (feet must not skate): the pack's walks are slow shuffles (Reach plants its feet at ~0.38 m/s at 1x),
## so a walk clip is both sped up (up to ANIM_CAP_*) and its leg swing widened (hip / knee rotation about the clip's
## own mean pose, up to STRIDE_MAX = a longer step). Playback goes up first to STRIDE_PREF, then stride, then the rest
## of the playback. Measured with tests/a_zombie_slide.gd (stance-foot slip per kind).
const ANIM_CAP_WALKER := 4.0  ## max playback rate of a walk clip
const ANIM_CAP_RUNNER := 5.2
const STRIDE_MAX := 1.6       ## widest leg swing (x the clip's)
const STRIDE_PREF := 1.8      ## playback rate reached before the stride starts widening
const STRIDE_BONES: Array[String] = ["LeftUpLeg", "RightUpLeg", "LeftLeg", "RightLeg", "LeftFoot", "RightFoot"]
const REACH_NEAR := 6.0       ## runners switch from a sped-up shamble to the reach this close to a player
const PROC_BLEND := 0.25      ## seconds to blend from the last clip pose into a procedural pose (fall, crawl, death)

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
## Loudness per line (the oggs are peak-normalised to -3 dBFS). Measured on the Master bus (tests/a_zombie_audio.gd):
## a groan 5 m away peaks near -18 dBFS, an attack grunt at arm's length near -12 dBFS, gunshots near -2 dBFS.
const VOICE_DB_GROAN := -9.0
const VOICE_DB_AGGRO := -8.0
const VOICE_DB_ATTACK := -13.5
const VOICE_MAX_DB := 0.0     ## cap after distance attenuation (a zombie in your face is not louder than this)
const VOICE_UNIT := 4.0       ## AudioStreamPlayer3D unit_size (inverse-distance falloff starts here)
const GROAN_MIN := 4.0
const GROAN_MAX := 12.0

# --- dismemberment: bit flags in `severed` (replicated) ---
const PART_HEAD := 1
const PART_ARM_L := 2        ## whole left arm off at the shoulder (zombie-local -X side = character's left)
const PART_ARM_R := 4
const PART_LEG_L := 8        ## whole left leg off at the hip
const PART_LEG_R := 16
const PART_FOREARM_L := 32   ## left forearm off at the elbow
const PART_FOREARM_R := 64
const PART_SHIN_L := 128     ## left lower leg off at the knee
const PART_SHIN_R := 256
const PART_TORSO := 512      ## upper body blown off at the waist (fatal)
const ARM_SEVER_FRAC := 0.3     ## legacy (skeleton enemies): limb damage as a fraction of max health
const LEG_SEVER_FRAC := 0.4
const HEAD_SEVER_FRAC := 0.9
const ARM_REACH_LOSS := 0.2     ## legacy per-missing-arm losses (skeleton enemies)
const ARM_DAMAGE_LOSS := 0.3
const LEG_SPEED := [1.0, 0.42, 0.27]   ## speed multiplier by number of missing legs (2 = crawling)
const CRAWL_HEIGHT := 0.5       ## legacy head-line multiplier while crawling
const MAX_GIBS := 14
const MAX_WOUNDS := 28           ## chunks one zombie can have torn out of it (then hits only bleed)
const HEAD_BURST := 60.0         ## a single hit at least this hard that takes the head off bursts it apart
## Anatomy region (zombie_anatomy.gd) -> severed bits that take it away with them.
const MAX_DECALS := 64
const GIB_LIFE := 20.0
const BURST_MS := 70            ## hits closer together than this pool (shotgun pellets, full-auto)
## Trauma a part takes before it comes off (walker; runner x0.9, bloater x1.5). A hit's trauma
## grows faster than its damage (see trauma_of), so heavy rounds and concentrated buckshot tear
## limbs off in one hit while a 9 mm needs several.
const PART_HP := {1: 70.0, 2: 34.0, 4: 34.0, 8: 56.0, 16: 56.0, 32: 24.0, 64: 24.0, 128: 40.0, 256: 40.0, 512: 1.0e9}
const TORSO_BLOWOUT := 100.0    ## pooled torso damage in one burst that splits a killed zombie at the waist
const PART_BONE := {1: "Head", 2: "LeftArm", 4: "RightArm", 8: "LeftUpLeg", 16: "RightUpLeg",
	32: "LeftForeArm", 64: "RightForeArm", 128: "LeftLeg", 256: "RightLeg", 512: "Spine"}
const PART_PARENT := {32: 2, 64: 4, 128: 8, 256: 16}
const REGION_PARTS := {"head": 1 | 512, "torso": 512, "belly": 512,
	"arm_l_upper": 2 | 512, "arm_l_lower": 2 | 32 | 512, "arm_r_upper": 4 | 512, "arm_r_lower": 4 | 64 | 512,
	"leg_l_upper": 8, "leg_l_lower": 8 | 128, "leg_r_upper": 16, "leg_r_lower": 16 | 256}
const PART_RADIUS := {1: 0.075, 2: 0.06, 4: 0.06, 8: 0.085, 16: 0.085, 32: 0.05, 64: 0.05, 128: 0.065, 256: 0.065, 512: 0.15}
const GAIT_WALK := 0
const GAIT_HOP := 1      ## one leg (or shin) gone: hops/limps on the other, lurching
const GAIT_CRAWL := 2    ## both legs gone: drags itself on its arms
const GAIT_SQUIRM := 3   ## no legs, no arms: wriggles in place

@export var max_health: float = 100.0
@export var walk_speed: float = 1.1
@export var investigate_speed: float = 2.0
@export var chase_speed: float = 2.4   ## walkers: a determined shuffle; the pack's clips can't sell more without skating
@export var runner_speed: float = 4.8
@export var sight_range: float = 28.0
@export var sight_fov_deg: float = 110.0
@export var attack_range: float = 1.55
@export var attack_damage: float = 12.0
@export var attack_interval: float = 1.2
@export var wind_up_time: float = 0.55      ## telegraphed, planted wind-up before a swing lands
@export var hearing_scale: float = 1.0
@export var wander_radius: float = 12.0
@export var corpse_time: float = 30.0   ## seconds a corpse lies (and can still be shot) before it despawns
@export var piece_damage: float = 20.0      ## damage per swing against a player-built piece
@export var piece_interval: float = 1.0

## Replicated (spawn + continuous):
var state_id: int = State.IDLE:
	set(v):
		state_id = v
		_on_state_applied()
var health: float = 100.0
var runner: bool = false
## 0 walker, 1 runner, 2 bloater, 3 brute. Must be set before the zombie enters the tree.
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
## visuals/gib on every peer and reapplies the gameplay effects (reach, gait, crawl).
var severed: int = 0:
	set(v):
		severed = v
		if _built:
			_apply_severed(true)
## Knocked off its feet (leg shot while running, a hopper losing balance). Replicated pose flag.
var downed: bool = false
## Set by the spawner at creation (server only uses these).
var night_mult: float = 0.0

var _target: Player = null
var _last_known: Vector3 = Vector3.ZERO
var _lost_timer: float = 0.0
var _home: Vector3 = Vector3.ZERO
# ---- indoor zombies (server-side AI only; set by ZombieSpawner.populate for zombies placed inside buildings) ----
## World-space floor box of the room the zombie was placed in: while calm it shuffles around inside it. Empty
## (size zero) for outdoor zombies and once the zombie has left its building.
var indoor_room: AABB = AABB()
## Door points from that room to the outside (through the rooms in between), ending just outside the building.
## Used while the zombie heads for something outside its building (a gunshot, a player it chases), so it walks
## out through the doors instead of pressing against a wall towards the noise.
var exit_path: PackedVector3Array = PackedVector3Array()
var _exit_i: int = 0
var _bld_box: AABB = AABB()   ## world box of the home building's ground-floor rooms; size zero = no building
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
var _part_dmg: Dictionary = {}          ## PART_* -> trauma taken so far (server)
var _burst: Dictionary = {}             ## PART_* -> [msec, pooled damage] of the current burst (server)
var _sev_applied: int = 0               ## bits whose visuals are already applied on this peer
var _base_range: float = -1.0
var _base_damage: float = -1.0
var _base_wind: float = -1.0
var _base_piece: float = -1.0
var _leg_speed: float = 1.0
var _crawling: bool = false
var _gait: int = GAIT_WALK
var _gait_phase: float = 0.0
var _bite: bool = false                 ## no hands left: bites / headbutts only
var _down_timer: float = 0.0
var _down_t: float = 0.0
var _stumble_cool: float = 0.0
var _stumps: Array[Node] = []
var _stump_info: Array = []             ## [bone, node, spurt, age, power] per body stump
var _hitboxes: Dictionary = {}          ## PART_* -> LimbHitbox
var _trail_dist: float = 0.0
var _trail_pos: Vector3 = Vector3.ZERO
var _headless_t: float = 0.0
var last_gib: RigidBody3D = null
var wound_count: int = 0                ## chunks torn out of this zombie so far (local, every peer)
var _wounds_on: bool = false            ## meat interior, skin staining and anatomy switched on
var _anat: Array = []                   ## [BoneAttachment3D, region] of the anatomy inside this zombie
var _flush_queued: bool = false
var _last_hit_amount: float = 0.0
var last_hit_part: int = 0              ## for tests / debugging: primary part of the last hit (server)
static var _gibs: Array = []
static var _decals: Array = Gore._decals
static var _blood_mat: StandardMaterial3D

# visuals / animation
var _built: bool = false
var _body: Node3D
var _head: Node3D
var _arms: Array[Node3D] = []
var _legs: Array[Node3D] = []
var _rig: Rig = null
var _skel: Skeleton3D          ## the rig's skeleton (null for skeleton enemies / fallback bodies)
var _bone_head: int = -1
var _bone_arm: Array[int] = []
var _bone_leg: Array[int] = []
var _body_dims := Vector3(1.0, 1.0, 1.0)   ## (width, height, depth) multipliers of the model for this kind
var _body_tint := Color.WHITE
var _skin := "zombieA"
var _mat_skin: StandardMaterial3D
var _mat_shirt: StandardMaterial3D
var _mat_pants: StandardMaterial3D
var _mat_blood: StandardMaterial3D
var _gib_mat: StandardMaterial3D
var _crawl_shift := 1.25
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
# corpse hit reaction (every peer, started in _hit_fx): a quick jerk of the body and the limb hit, decaying
var _jolt: float = 0.0
var _jolt_t: float = 0.0
var _jolt_dir: Vector3 = Vector3.ZERO
var _jolt_at: Vector3 = Vector3.ZERO
var _jolt_seed: int = 0
var _jolt_bone: int = -1
const JOLT_TIME := 0.32
var _crawl_t: float = 0.0
var _gib_dir: Vector3 = Vector3.BACK

# Polyy model / clips / voice
static var _model_info: Dictionary = {}   ## model path -> {"speeds": {clip: skeleton units/s at 1x}}
static var _voices: Array = []            ## AudioStreamPlayer3D currently speaking (all zombies, this peer)
var _polyy: bool = false
var _model_path: String = ""
var _mesh_inst: MeshInstance3D
var _base_mesh: Mesh
var _anim_player: AnimationPlayer
var _clip: String = ""
var _scale: float = 1.0                  ## model size / its native (import) size
var _height: float = WALKER_HEIGHT
var _atk_active: bool = false
var _atk_speed: float = 1.0
var _was_winding: bool = false
var _was_chasing: bool = false
var _proc_t: float = -1.0                ## time in a procedural pose (-1 = clip-driven)
var _pose_snap: Array = []               ## bone rotations when the clip handed over to the procedural pose
var _voice: AudioStreamPlayer3D
var _voice_prio: int = 0
var _groan_t: float = 0.0
var _aggro_cool: float = 0.0
var _rng := RandomNumberGenerator.new()

@onready var nav: NavigationAgent3D = $NavAgent


## Thin collision body that follows one limb bone so shots at outstretched arms (outside the
## movement capsule) still land. Layer 4 like the zombie, mask 0: only rays see it.
class LimbHitbox extends StaticBody3D:
	var zombie: Zombie
	var part: int = 0

	func request_damage(amount: float, headshot: bool = false, attacker: int = 0) -> void:
		if is_instance_valid(zombie):
			zombie.request_damage(amount, headshot, attacker)

	func request_hit(amount: float, headshot: bool = false, attacker: int = 0, hit_pos: Vector3 = Vector3.ZERO, shot_dir: Vector3 = Vector3.ZERO) -> void:
		if is_instance_valid(zombie):
			zombie.request_hit(amount, headshot, attacker, hit_pos, shot_dir)

	func is_head_hit(world_pos: Vector3) -> bool:
		return is_instance_valid(zombie) and zombie.is_head_hit(world_pos)


## A lying corpse's hit shape (torso and legs capsules along the posed bones): bullets and melee still strike the
## body after death (layer 4, which nothing walks against), and Zombie._corpse_hit makes it react.
class CorpseHit extends LimbHitbox:
	pass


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
	_trail_pos = global_position
	_think_timer = randf() * 0.2
	_avoid_timer = randf() * 0.1
	_state_limit = randf_range(2.0, 6.0)
	nav.path_desired_distance = 1.0
	nav.target_desired_distance = 1.2
	nav.avoidance_enabled = false


func _setup_sync() -> void:
	var cfg := SceneReplicationConfig.new()
	for prop in ["position", "rotation", "state_id", "health", "runner", "kind", "variant_seed", "winding", "severed", "downed"]:
		var path := NodePath(".:" + prop)
		cfg.add_property(path)
		cfg.property_set_spawn(path, true)
		cfg.property_set_replication_mode(path, SceneReplicationConfig.REPLICATION_MODE_ALWAYS)
	var sync := MultiplayerSynchronizer.new()
	sync.name = "ZombieSync"
	sync.replication_config = cfg
	sync.replication_interval = 0.05
	# Spawn visibility is evaluated the moment this zombie emits `ready` (inside the spawner's
	# add_child), before ZombieSpawner._gate_visibility runs: hide it from peers whose scene is not
	# built yet right here, or they get a spawn packet for a spawner they do not have yet and
	# their replication cache breaks for good (t_r5_late "early joiner sees the zombies").
	if multiplayer.has_multiplayer_peer() and multiplayer.is_server():
		var net := get_node_or_null("/root/Net")
		if net != null and "scene_ready_peers" in net:
			sync.public_visibility = false
			for id in net.scene_ready_peers:
				sync.set_visibility_for(id, true)
	add_child(sync)


# ================================================================== damage

func request_damage(amount: float, headshot: bool = false, attacker: int = 0) -> void:
	if multiplayer.is_server():
		_take_damage(amount, headshot, attacker)
	else:
		rpc_id(1, "_rpc_damage", amount, headshot, attacker)


## Like request_damage, but also carries where the bullet hit (world position, picks the body
## part for dismemberment) and its direction (blood spray, gib fling, knockback). Bullets call this.
## A penetrating round that crosses an outstretched arm (its hitbox) and then the body is two
## wounds, like any other penetration; limb hitboxes switch off while inside the body capsule.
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
	if _rig != null:
		if not _part_present(PART_HEAD):
			return false
		if state_id == State.DEAD:
			return world_pos.distance_to(_rig.head_world()) <= clampf(_rig.head_radius, 0.09, 0.14) + 0.05
		# the bullet reports where it met the movement capsule, which sits up to ~0.25 m off the
		# skull (behind it, from the back): above the chin and within the capsule's reach of the
		# head counts. Works the same for a crawler's low head.
		var hc := _rig.head_world()
		# the head-skinned vertices include hair, hoods and hats: a skull is ~0.24 m, so the radius is capped
		var hr := clampf(_rig.head_radius, 0.09, 0.14)
		if world_pos.distance_to(hc) <= hr + 0.04:
			return true
		if _crawling or downed:
			return world_pos.distance_to(hc) <= hr + 0.12
		var chin := hc.y - hr * 0.85
		var flat := Vector2(world_pos.x - hc.x, world_pos.z - hc.z).length()
		var off := Vector2(hc.x - global_position.x, hc.z - global_position.z).length()
		var top := maxf(hc.y + hr * 1.4, global_position.y + _height + 0.05)
		return world_pos.y >= chin and world_pos.y <= top and flat <= _capsule_radius() + off + 0.05
	return world_pos.y > global_position.y + _head_y() * (CRAWL_HEIGHT if _crawling else 1.0)


func _capsule_radius() -> float:
	var cs := get_node_or_null("Collision") as CollisionShape3D
	if cs != null and cs.shape is CapsuleShape3D:
		return (cs.shape as CapsuleShape3D).radius
	return WALKER_RADIUS


## Trauma `x` damage on a limb does when the zombie takes `blast` damage in that burst: grows
## faster than linear, so one heavy round (or a full load of buckshot at close range) does far
## more than the same damage spread over separate pistol hits.
static func trauma_of(x: float, blast: float = -1.0) -> float:
	return x * clampf((blast if blast >= 0.0 else x) / 45.0, 0.5, 2.0)


## Server only. `hit_pos` ZERO = unknown (region falls back to the headshot flag).
func _take_damage(amount: float, headshot: bool, attacker: int, hit_pos: Vector3 = Vector3.ZERO, shot_dir: Vector3 = Vector3.ZERO) -> void:
	if amount <= 0.0:
		return
	if state_id == State.DEAD:
		_corpse_hit(amount, headshot, attacker, hit_pos, shot_dir)
		return
	health -= amount
	_hit_flash = 0.15
	_last_hit_amount = amount
	var dir := _push_dir(attacker, shot_dir)
	var fatal := health <= 0.0
	# dismemberment: the part under the bullet (and any limb right next to it) takes trauma
	var parts := _hit_parts(hit_pos, shot_dir, headshot, amount)
	var primary: int = parts[0][0] if not parts.is_empty() else 0
	last_hit_part = primary
	# the whole blast this zombie takes in one burst (all pellets of a shotgun shell) sets how
	# violently each wound tears
	var bz := _pooled(-1) + amount
	var prev: Array = _burst[-1] if _pooled(-1) > 0.0 else [0, 0.0, 0, Vector3.ZERO, 0.0]
	var n_hits := int(prev[2]) + 1
	# where the pellet crosses the body's mid-plane (a target sheet at body depth)
	var at := hit_pos if hit_pos != Vector3.ZERO else global_position + Vector3.UP
	if hit_pos != Vector3.ZERO and shot_dir.length_squared() > 0.0001:
		var sd := shot_dir.normalized()
		var mid := global_position
		mid.y = hit_pos.y
		at = hit_pos + sd * (mid - hit_pos).dot(sd)
	var centroid_sum: Vector3 = (prev[3] as Vector3) + at * amount
	_burst[-1] = [Time.get_ticks_msec(), bz, n_hits, centroid_sum, float(prev[4])]
	if amount < 20.0:
		bz *= 0.75   # single buckshot pellets wound, the blast's centre (_burst_shock) tears
	var off := 0
	var torso_burst := 0.0
	for e in parts:
		var res := _damage_part(int(e[0]), amount * float(e[1]), fatal and int(e[0]) == primary, bz)
		off |= res
		if int(e[0]) == 0 or int(e[0]) == PART_TORSO:
			torso_burst = maxf(torso_burst, _pooled(PART_TORSO))
	if fatal and _rig != null and (primary == 0 or primary == PART_TORSO) and torso_burst >= TORSO_BLOWOUT * _kind_toughness():
		off |= PART_TORSO
	off |= _burst_shock(fatal)
	var legs_before := _legs_lost()
	if off != 0:
		_gib_dir = dir
		severed |= off
		if off & (PART_HEAD | PART_TORSO):
			health = 0.0   # no head (or no upper body), no zombie
			fatal = true
	_hit_fx_all(hit_pos, dir, amount, headshot or (off & PART_HEAD) != 0)
	if fatal:
		health = 0.0
		_die()
		return
	var push := _knock(dir, amount, headshot)
	_stagger = maxf((0.35 if headshot else 0.2) * (0.4 if _heavy() else 1.0), push / 14.0)
	_maybe_knockdown(primary, amount, legs_before)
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


## Server: a leg shot can take a running zombie off its feet, a fresh leg loss always does, and a
## one-legged hopper goes down easily. Downed zombies get back up after a moment.
func _maybe_knockdown(primary: int, amount: float, legs_before: int) -> void:
	if _crawling or _rig == null:
		return
	var legs_now := _legs_lost()
	var flat := Vector2(velocity.x, velocity.z).length()
	var p := 0.0
	if legs_now > legs_before:
		p = 1.0
	elif primary in [PART_LEG_L, PART_LEG_R, PART_SHIN_L, PART_SHIN_R] and amount >= 15.0 and (_anim_speed > 2.4 or flat > 2.4 or runner):
		p = 0.55
	elif _gait == GAIT_HOP:
		p = 0.3
	if p > 0.0 and randf() < p:
		_knock_down(randf_range(1.3, 2.0))


func _knock_down(secs: float) -> void:
	downed = true
	_down_timer = secs
	winding = false
	_attack_wind = false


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
## bloaters barely move, crawlers slide less. Returns the horizontal speed added.
const KNOCK_SPEED_SCALE := 0.7071   ## shove speed share: knockback distance is about half of what it was


func _knock(dir: Vector3, amount: float, headshot: bool) -> float:
	var push := clampf(4.5 + amount * 0.08, 4.5, 10.0)
	if headshot:
		push *= 1.4
	if _heavy():
		push *= 0.35
	if _crawling:
		push *= 0.4
	# half the slide: with ground friction the distance goes with speed squared, so 1/sqrt(2) of the speed (and a
	# lower hop) halves how far a hit carries the zombie. The returned push (stagger, gore) stays the full hit.
	velocity.x += dir.x * push * KNOCK_SPEED_SCALE
	velocity.z += dir.z * push * KNOCK_SPEED_SCALE
	velocity.y = maxf(velocity.y, 1.1 if not _crawling else 0.35)   # small hop so the shove reads
	return push


## Server: a shot into a corpse. It still bleeds and tears (wounds, a heavy round takes a limb, a big headshot bursts
## the head), and the body jolts with the hit (on every peer, in _hit_fx); it is already dead, so nothing else.
func _corpse_hit(amount: float, headshot: bool, attacker: int, hit_pos: Vector3, shot_dir: Vector3) -> void:
	if not _dead_handled or _rig == null:
		return
	var dir := shot_dir.normalized() if shot_dir.length_squared() > 0.0001 else _push_dir(attacker, shot_dir)
	var at := hit_pos if hit_pos != Vector3.ZERO else global_position + Vector3.UP * 0.25
	_last_hit_amount = amount
	var off := 0
	var parts: Array = [[PART_HEAD, 1.0]] if headshot else _corpse_parts(at)
	for e in parts:
		off |= _damage_part(int(e[0]), amount * float(e[1]), false, amount)
	off &= ~PART_TORSO
	if off != 0:
		_gib_dir = dir
		severed |= off
	_hit_fx_all(at, dir, amount, headshot or (off & PART_HEAD) != 0)
	# the round shoves the body a little along the ground
	var shove := Vector3(dir.x, 0.0, dir.z) * clampf(amount * 0.0015, 0.01, 0.07)
	global_position += shove


## Parts under a hit point on a lying body: the nearest limb segment within reach of the point (else the torso).
func _corpse_parts(at: Vector3) -> Array:
	var best := 0
	var best_d := 0.16 * _body_dims.x
	for part in [PART_ARM_L, PART_ARM_R, PART_FOREARM_L, PART_FOREARM_R, PART_LEG_L, PART_LEG_R, PART_SHIN_L, PART_SHIN_R]:
		if not _part_present(part):
			continue
		var seg: Array = _corpse_seg(part)
		if seg.is_empty():
			continue
		var d := _seg_point_dist(at, seg[0], seg[1])
		if d < best_d:
			best_d = d
			best = part
	if best == 0 and _part_present(PART_HEAD) and at.distance_to(_rig.head_world()) < clampf(_rig.head_radius, 0.09, 0.14) + 0.05:
		best = PART_HEAD
	return [[best, 1.0]]


const _CORPSE_BONES := {
	PART_ARM_L: ["LeftArm", "LeftForeArm"], PART_ARM_R: ["RightArm", "RightForeArm"],
	PART_FOREARM_L: ["LeftForeArm", "LeftHand"], PART_FOREARM_R: ["RightForeArm", "RightHand"],
	PART_LEG_L: ["LeftUpLeg", "LeftLeg"], PART_LEG_R: ["RightUpLeg", "RightLeg"],
	PART_SHIN_L: ["LeftLeg", "LeftFoot"], PART_SHIN_R: ["RightLeg", "RightFoot"],
}


func _corpse_seg(part: int) -> Array:
	var names: Array = _CORPSE_BONES[part]
	var a := _rig.b(names[0])
	var b := _rig.b(names[1])
	if a < 0 or b < 0:
		return []
	return [_bone_pos(a), _bone_pos(b)]


func _bone_pos(bone: int) -> Vector3:
	return _skel.global_transform * _skel.get_bone_global_pose(bone).origin


static func _seg_point_dist(p: Vector3, a: Vector3, b: Vector3) -> float:
	var ab := b - a
	var t := clampf((p - a).dot(ab) / maxf(ab.length_squared(), 1e-6), 0.0, 1.0)
	return p.distance_to(a + ab * t)


## Every peer: (re)build the lying corpse's hit shape from the posed bones: a torso capsule hips -> head and one
## capsule per remaining leg.
func _build_corpse_hit() -> void:
	if _rig == null or not is_inside_tree() or state_id != State.DEAD:
		return
	var ch := get_node_or_null("CorpseHit") as CorpseHit
	if ch == null:
		ch = CorpseHit.new()
		ch.name = "CorpseHit"
		ch.zombie = self
		ch.collision_layer = 4
		ch.collision_mask = 0
		add_child(ch)
	for c in ch.get_children():
		ch.remove_child(c)
		c.queue_free()
	var hips := _bone_pos(_rig.b("Hips"))
	var segs: Array = []
	var top := _rig.head_world() if _part_present(PART_HEAD) else _bone_pos(_rig.b("Neck"))
	segs.append([hips, top, 0.2 * _body_dims.x])
	for leg in [[PART_LEG_L, PART_SHIN_L, "LeftUpLeg", "LeftFoot", "LeftLeg"], [PART_LEG_R, PART_SHIN_R, "RightUpLeg", "RightFoot", "RightLeg"]]:
		if not _part_present(leg[0]):
			continue
		var end := _bone_pos(_rig.b(leg[3] if _part_present(leg[1]) else leg[4]))
		segs.append([_bone_pos(_rig.b(leg[2])), end, 0.1 * _body_dims.x])
	for sg in segs:
		var a: Vector3 = sg[0]
		var b: Vector3 = sg[1]
		var r: float = sg[2]
		var ln := a.distance_to(b)
		if ln < 0.05:
			continue
		var cs := CollisionShape3D.new()
		var cap := CapsuleShape3D.new()
		cap.radius = r
		cap.height = ln + r * 2.0
		cs.shape = cap
		ch.add_child(cs)
		var y := (b - a) / ln
		var x := y.cross(Vector3.UP if absf(y.y) < 0.95 else Vector3.RIGHT).normalized()
		cs.global_transform = Transform3D(Basis(x, y, x.cross(y)), (a + b) * 0.5)


func _die() -> void:
	_set_state(State.DEAD)
	velocity = Vector3.ZERO
	downed = false
	died.emit(self)
	get_tree().create_timer(corpse_time).timeout.connect(func() -> void:
		if is_instance_valid(self):
			queue_free())


# ================================================================== dismemberment & gore

## Body-region lines in zombie-local metres (legacy region test, used by skeleton enemies and
## when the rig is missing). Subclasses with another build override these.
func _head_y() -> float:
	if _rig != null:
		return _rig.head_world().y - global_position.y - clampf(_rig.head_radius, 0.09, 0.14) * 0.85   # chin line of the posed head
	return WALKER_HEAD_LINE if _skel != null else 1.48


## Bloaters and brutes: heavy builds that barely flinch or get shoved.
func _heavy() -> bool:
	return kind == KIND_BLOATER or kind == KIND_BRUTE


func _leg_y() -> float:
	return 0.65     ## below this a hit is a leg


func _arm_x() -> float:
	return 0.4 if _heavy() else 0.24   ## beyond this sideways offset a torso-height hit is an arm


func _stump_color() -> Color:
	return Color(0.4, 0.04, 0.04)


func _gib_color(part: int) -> Color:
	if (part & (PART_LEG_L | PART_LEG_R)) != 0:
		return Color(0.25, 0.28, 0.35)
	return Color(0.6, 0.66, 0.52)


func _supports_crawl() -> bool:
	return true


func _kind_toughness() -> float:
	match kind:
		KIND_RUNNER:
			return 0.9
		KIND_BLOATER:
			return 1.5
		KIND_BRUTE:
			return 1.4
	return 1.0


## True while a part (and the limb it hangs from) is still attached.
func _part_present(part: int) -> bool:
	if (severed & (part | PART_TORSO)) != 0 and part != 0:
		return false
	if PART_PARENT.has(part) and (severed & int(PART_PARENT[part])) != 0:
		return false
	if part in [PART_HEAD, PART_ARM_L, PART_ARM_R] and (severed & PART_TORSO) != 0:
		return false
	return true


func _side_arm_lost(left: bool) -> int:
	## 0 = intact, 1 = forearm/hand gone, 2 = whole arm gone
	var arm := PART_ARM_L if left else PART_ARM_R
	var fore := PART_FOREARM_L if left else PART_FOREARM_R
	if (severed & arm) != 0:
		return 2
	if (severed & fore) != 0:
		return 1
	return 0


func _side_leg_lost(left: bool) -> int:
	var leg := PART_LEG_L if left else PART_LEG_R
	var shin := PART_SHIN_L if left else PART_SHIN_R
	if (severed & leg) != 0:
		return 2
	if (severed & shin) != 0:
		return 1
	return 0


func _arms_lost() -> int:
	return (1 if _side_arm_lost(true) > 0 else 0) + (1 if _side_arm_lost(false) > 0 else 0)


func _legs_lost() -> int:
	return (1 if _side_leg_lost(true) > 0 else 0) + (1 if _side_leg_lost(false) > 0 else 0)


## Which PART_* a bullet at `hit_pos` struck (0 = torso). ZERO position = unknown: the
## headshot flag alone decides.
func _part_at(hit_pos: Vector3, headshot: bool, shot_dir: Vector3 = Vector3.ZERO) -> int:
	var parts := _hit_parts(hit_pos, shot_dir, headshot)
	return int(parts[0][0]) if not parts.is_empty() else 0


## Parts a hit affects as [[part, weight], ...]; the first entry is the part the bullet struck
## (weight 1). Rig zombies trace the shot line through the posed limb segments: the first limb
## the line enters wins, limbs grazed within 15 cm take a share (buckshot and big rounds tear
## the neighbouring limb too). Legacy bodies use the old height/side regions.
func _hit_parts(hit_pos: Vector3, shot_dir: Vector3, headshot: bool, amount: float = 30.0) -> Array:
	if hit_pos == Vector3.ZERO:
		return [[PART_HEAD if headshot else 0, 1.0]]
	if _rig == null:
		return [[_legacy_part_at(hit_pos, headshot), 1.0]]
	var segs := _segments()
	var dir := shot_dir.normalized() if shot_dir.length_squared() > 0.0001 else Vector3.ZERO
	var best := {}     # part -> min (distance - radius)
	var entry := {}    # part -> first sample index inside
	var samples: Array[Vector3] = []
	if dir == Vector3.ZERO:
		samples.append(hit_pos)
	else:
		for i in range(26):
			samples.append(hit_pos + dir * (-0.35 + 0.05 * i))
	for s in segs:
		var part: int = s[0]
		var m := INF
		for i in range(samples.size()):
			var d := _seg_dist(samples[i], s[1], s[2]) - float(s[3])
			if d < m:
				m = d
			if d < 0.03 and not entry.has(part):
				entry[part] = i
		best[part] = m
	var primary := -1
	var first := 1 << 30
	for part in entry:
		# on a tie the limb wins over the torso it hangs beside
		var tie_win: bool = primary == PART_TORSO or (part != PART_TORSO and float(best[part]) < float(best.get(primary, INF)))
		if int(entry[part]) < first or (int(entry[part]) == first and tie_win):
			first = int(entry[part])
			primary = part
	if primary == -1:
		var m := INF
		for part in best:
			if float(best[part]) < m:
				m = float(best[part])
				primary = part
		if m > 0.25:
			primary = PART_TORSO
	if headshot and _part_present(PART_HEAD) and primary != PART_HEAD and float(best.get(PART_HEAD, INF)) < 0.12:
		primary = PART_HEAD
	var out := [[0 if primary == PART_TORSO else primary, 1.0]]
	# a limb hit tears the limb it joins too (forearm <-> upper arm, shin <-> thigh) and one it
	# grazes; the torso soaks up its own hits
	var reach_r := 0.15 if primary != PART_TORSO else 0.04
	for part in best:
		if part == primary or part == PART_TORSO or part == PART_HEAD:
			continue
		var d: float = best[part]
		if d < reach_r:
			out.append([part, 0.5 * (1.0 - maxf(d, 0.0) / reach_r)])
	return out


## Posed limb segments in world space: [part, a, b, radius] for every attached part.
func _segments() -> Array:
	var r := _rig
	var w := _body_dims.x
	var out := []
	var defs := [
		[PART_TORSO, "Hips", "Neck"],
		[PART_ARM_L, "LeftArm", "LeftForeArm"], [PART_ARM_R, "RightArm", "RightForeArm"],
		[PART_FOREARM_L, "LeftForeArm", "LeftHandIndex3_end"], [PART_FOREARM_R, "RightForeArm", "RightHandIndex3_end"],
		[PART_LEG_L, "LeftUpLeg", "LeftLeg"], [PART_LEG_R, "RightUpLeg", "RightLeg"],
		[PART_SHIN_L, "LeftLeg", "LeftToes"], [PART_SHIN_R, "RightLeg", "RightToes"],
	]
	for d in defs:
		var part: int = d[0]
		if part != PART_TORSO and not _part_present(part):
			continue
		var a := r.b(d[1])
		var bb := r.b(d[2])
		if a < 0 or bb < 0:
			continue
		var rad: float = PART_RADIUS[part] * (w if part != PART_TORSO else w * 1.1)
		out.append([part, r.joint(a), r.joint(bb), rad])
	if _part_present(PART_HEAD):
		var hc := r.head_world()
		out.append([PART_HEAD, hc, hc, clampf(r.head_radius, 0.09, 0.14)])
	return out


static func _seg_dist(p: Vector3, a: Vector3, b: Vector3) -> float:
	var ab := b - a
	var l2 := ab.length_squared()
	if l2 < 1e-8:
		return p.distance_to(a)
	var t := clampf((p - a).dot(ab) / l2, 0.0, 1.0)
	return p.distance_to(a + ab * t)


func _legacy_part_at(hit_pos: Vector3, headshot: bool) -> int:
	if headshot or is_head_hit(hit_pos):
		return PART_HEAD
	var l := to_local(hit_pos)
	var k := CRAWL_HEIGHT if _crawling else 1.0
	if l.y < _leg_y() * k:
		return PART_LEG_L if l.x < 0.0 else PART_LEG_R
	if absf(l.x) > _arm_x():
		return PART_ARM_L if l.x < 0.0 else PART_ARM_R
	return 0


## Server: a close shotgun blast dumps its load where its pellets centre: once three or more pellets
## of one burst hit, the limb at the centre of their impacts (within ~10 cm) takes the blast's
## shock on top of its own pellet wounds. Centre-mass blasts centre on the chest and spare the
## arms; a blast aimed at a limb tears it off even when half the spread misses it.
func _burst_shock(fatal: bool) -> int:
	if _rig == null or _pooled(-1) <= 0.0:
		return 0
	var e: Array = _burst[-1]
	var n := int(e[2])
	var total := float(e[1])
	if n < 3:
		return 0
	var c: Vector3 = (e[3] as Vector3) / maxf(total, 0.001)
	var best_part := 0
	var best_d := 0.08
	for s in _segments():
		var part: int = s[0]
		if part == PART_TORSO or part == PART_HEAD:
			continue
		var d := _seg_dist(c, s[1], s[2]) - float(s[3])
		if d < best_d:
			best_d = d
			best_part = part
	if best_part == 0:
		return 0
	var want := trauma_of(total * 0.8, total * 1.5)
	var done := float(e[4])
	if want <= done:
		return 0
	e[4] = want
	return _add_trauma(best_part, want - done, fatal)


func _add_trauma(part: int, t: float, fatal: bool) -> int:
	if not _part_present(part):
		return 0
	var total := float(_part_dmg.get(part, 0.0)) + t
	_part_dmg[part] = total
	var hp: float = float(PART_HP[part]) * _kind_toughness()
	if total >= hp or (fatal and total >= hp * 0.5):
		return part
	return 0


## Server: pooled damage of the current burst on `part`.
func _pooled(part: int) -> float:
	var e = _burst.get(part, null)
	if e == null or Time.get_ticks_msec() - int(e[0]) > BURST_MS:
		return 0.0
	return float(e[1])


## Server: adds the hit's trauma to the part's tally. Returns the part when it comes off
## (tally past its threshold, or a fatal hit that tore it hard), else 0.
func _damage_part(part: int, amount: float, fatal: bool, blast: float = -1.0) -> int:
	if part == 0:
		var b0 := _pooled(PART_TORSO)
		_burst[PART_TORSO] = [Time.get_ticks_msec(), b0 + amount]
		return 0
	if not _part_present(part):
		return 0
	if _rig == null:
		return _legacy_damage_part(part, amount, fatal)
	if part == PART_HEAD:
		# the skull takes accumulated punishment (or one enormous hit); a killing headshot always
		var raw := float(_part_dmg.get(PART_HEAD, 0.0)) + amount
		_part_dmg[PART_HEAD] = raw
		if fatal or raw >= max_health * HEAD_SEVER_FRAC or amount >= 150.0:
			return PART_HEAD
		return 0
	var b_old := _pooled(part)
	var b_new := b_old + amount
	_burst[part] = [Time.get_ticks_msec(), b_new]
	var bl := maxf(blast, b_new)
	var total := float(_part_dmg.get(part, 0.0)) + trauma_of(b_new, bl) - trauma_of(b_old, bl)
	_part_dmg[part] = total
	var hp: float = float(PART_HP[part]) * _kind_toughness()
	if total >= hp:
		return part
	if fatal and (part == PART_HEAD or total >= hp * 0.5):
		return part
	return 0


func _legacy_damage_part(part: int, amount: float, fatal: bool) -> int:
	if part not in _part_list():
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


## Parts in the order their visuals apply: children before parents, so a forearm and the arm it
## hangs from shot off together come off as two pieces.
func _part_list() -> Array:
	if _rig != null:
		return [PART_FOREARM_L, PART_FOREARM_R, PART_SHIN_L, PART_SHIN_R, PART_ARM_L, PART_ARM_R, PART_LEG_L, PART_LEG_R, PART_HEAD, PART_TORSO]
	return [PART_HEAD, PART_ARM_L, PART_ARM_R, PART_LEG_L, PART_LEG_R]


## Runs on every peer when `severed` changes (gibs = a live change, not a late-join catch-up).
func _apply_severed(gibs: bool) -> void:
	var diff := severed & ~_sev_applied
	_sev_applied = severed
	for part in _part_list():
		if (diff & part) != 0:
			if _rig != null:
				_sever_rig_part(part, gibs)
			else:
				_hide_part(part)
				_add_stump(part)
				if gibs:
					_spawn_gib(part)
	_prune_anatomy()
	_recompute_limb_effects()
	_apply_sever_pose()


## Rig body: cut the chain's triangles out, throw them as a gib, cap the wound.
func _sever_rig_part(part: int, gibs: bool) -> void:
	_hide_part(part)
	var bone := _rig.b(PART_BONE[part])
	var tris := _rig.sever(bone)
	var hb: Node = _hitboxes.get(part, null)
	if hb != null:
		hb.queue_free()
		_hitboxes.erase(part)
	if PART_PARENT.values().has(part):
		for child in PART_PARENT:
			if int(PART_PARENT[child]) == part and _hitboxes.has(child):
				(_hitboxes[child] as Node).queue_free()
				_hitboxes.erase(child)
	if tris.is_empty():
		return   # nothing left of it (its child chain already took everything)
	_add_rig_stump(part, bone, gibs)
	if gibs:
		if part == PART_HEAD and _last_hit_amount >= HEAD_BURST:
			_burst_head(bone, tris)
		else:
			_spawn_rig_gib(part, bone, tris)


## A head hit hard enough bursts it: skull fragments, brain and bone chunks, a cloud of blood, no intact head.
func _burst_head(bone: int, tris: PackedInt32Array) -> void:
	var scene := _fx_root()
	if scene == null:
		return
	_enable_wounds()
	var centre := _rig.head_world()
	var wd: Array = _rig.wound_data()
	var vpos: PackedVector3Array = wd[0]
	var hc: Vector3 = _rig.head_center
	# four pieces: the triangles split by quadrant around the head centre (rest space)
	var quads := [PackedInt32Array(), PackedInt32Array(), PackedInt32Array(), PackedInt32Array()]
	for i in range(0, tris.size(), 3):
		var c := (vpos[tris[i]] + vpos[tris[i + 1]] + vpos[tris[i + 2]]) / 3.0 - hc
		var q := _rig.Ci * c
		var qi := (1 if q.x > 0.0 else 0) + (2 if q.y > 0.0 else 0)
		var arr: PackedInt32Array = quads[qi]
		arr.append(tris[i])
		arr.append(tris[i + 1])
		arr.append(tris[i + 2])
		quads[qi] = arr
	var away := _gib_dir if _gib_dir.length_squared() > 0.01 else Vector3.UP
	var last: RigidBody3D = null
	for arr in quads:
		if (arr as PackedInt32Array).size() < 9:
			continue
		var gm: Array = _rig.gib_mesh(arr, bone)
		var o: Vector3 = ((gm[1] as Vector3) - centre).normalized() + away * 0.8
		var rb := _spawn_fragment(arr, bone, o, 1.6)
		if rb != null:
			last = rb
	Gore.chunks(scene, centre, away, 26, 1.6, 0.35)
	Gore.chunks(scene, centre, away + Vector3.UP, 8, 1.2, 0.0)
	Gore.droplets(scene, centre, away + Vector3.UP * 0.3, 90, 7.0, 55.0, 1.3, 1.0)
	Gore.droplets(scene, centre, Vector3.UP, 30, 4.0, 80.0, 1.1, 0.9)
	Gore.mist(scene, centre, away, 0.75, 12)
	if is_inside_tree():
		var space := get_world_3d().direct_space_state
		Gore.spray_splat(scene, space, centre, away, 0.45, [get_rid()], 4.0)
		for _i in range(3):
			Gore.splat(scene, space, centre + away * Gore.rng.randf_range(0.6, 2.0) + Vector3(Gore.rng.randf_range(-0.5, 0.5), 0, Gore.rng.randf_range(-0.5, 0.5)), Gore.rng.randf_range(0.15, 0.3), [get_rid()])
	if last != null:
		_register_gib(last)


func _hide_part(part: int) -> void:
	var n: Node3D = null
	match part:
		PART_HEAD:
			n = _head
		PART_ARM_L, PART_FOREARM_L:
			n = _arms[0] if _arms.size() > 0 else null
		PART_ARM_R, PART_FOREARM_R:
			n = _arms[1] if _arms.size() > 1 else null
		PART_LEG_L, PART_SHIN_L:
			n = _legs[0] if _legs.size() > 0 else null
		PART_LEG_R, PART_SHIN_R:
			n = _legs[1] if _legs.size() > 1 else null
	if n != null:
		n.visible = false


## Zombie-local position of the joint a part comes off at (legacy bodies).
func _joint_local(part: int) -> Vector3:
	var sx := 1.0
	if (part & (PART_ARM_L | PART_LEG_L)) != 0:
		sx = -1.0
	if part == PART_HEAD:
		return Vector3(0.0, _head_y() - 0.02, 0.0)
	if part == PART_ARM_L or part == PART_ARM_R:
		return Vector3(sx * _arm_x() * 1.15, _head_y() - 0.2, 0.0)
	return Vector3(sx * 0.13, _leg_y() + 0.1, 0.0)


## Legacy stump (skeleton enemies): a small sphere at the joint.
func _add_stump(part: int) -> void:
	if _body == null:
		return
	var sm := SphereMesh.new()
	sm.radius = 0.11 if part == PART_HEAD else 0.07
	sm.height = sm.radius * 2.0
	sm.radial_segments = 8
	sm.rings = 4
	var mi := _mesh(_body, sm, _joint_local(part), _material(_stump_color(), 0.6))
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_stumps.append(mi)


## Rig stump: torn flesh cap + bone stub at the joint, facing along the lost limb, spurting.
func _add_rig_stump(part: int, bone: int, live: bool) -> void:
	var r: float = PART_RADIUS[part] * _body_dims.x * 1.3   # a little proud of the torn sleeve
	if part == PART_HEAD:
		r = 0.075 * _body_dims.x     # neck
	var node := Gore.stump_node(r)
	node.name = "Stump%d" % part
	add_child(node)
	_stumps.append(node)
	var power := 1.0
	if part == PART_HEAD:
		power = 1.45
	elif part == PART_TORSO:
		power = 1.3
	elif part in [PART_LEG_L, PART_LEG_R, PART_ARM_L, PART_ARM_R]:
		power = 1.15
	var sp: CPUParticles3D = Gore.spurt(node, power) if live else null
	_stump_info.append([bone, node, sp, 0.0, power, 0.0])
	_update_stumps(0.0)


## Keeps stumps on their joints (the pose moves every frame) and runs the spurt heartbeat:
## strong pulses for ~4 s (neck 6 s), then a dribble, then nothing.
func _update_stumps(delta: float) -> void:
	if _rig == null:
		return
	for e in _stump_info:
		var node := e[1] as Node3D
		if not is_instance_valid(node):
			continue
		var bone: int = e[0]
		var pos := _rig.joint(bone)
		var d := _rig.bone_dir_world(bone)
		if d.length_squared() < 0.0001:
			d = Vector3.UP
		var x := d.cross(Vector3.FORWARD if absf(d.z) < 0.9 else Vector3.RIGHT).normalized()
		var z := x.cross(d).normalized()
		node.global_transform = Transform3D(Basis(x, d, z), pos)
		e[3] = float(e[3]) + delta
		var sp = e[2]
		if sp != null and is_instance_valid(sp):
			var age: float = e[3]
			var strong := 6.0 if float(e[4]) > 1.4 else 4.0
			var ps := sp as CPUParticles3D
			if age < strong:
				ps.emitting = fmod(age, 0.42) < 0.24     # heartbeat pulses
				ps.initial_velocity_max = (3.4 - age * 0.35) * float(e[4])
				# where the jet comes down: a splat per pulse or two
				if e.size() > 5 and age >= float(e[5]):
					e[5] = age + 0.75
					_spurt_splat(node, (ps.initial_velocity_min + ps.initial_velocity_max) * 0.5)
			elif age < strong + 5.0:
				ps.emitting = fmod(age, 0.9) < 0.15
				ps.initial_velocity_min = 0.2
				ps.initial_velocity_max = 0.7
			else:
				ps.emitting = false
				ps.queue_free()
				e[2] = null


func _spurt_splat(node: Node3D, v: float) -> void:
	if not is_inside_tree():
		return
	var p0 := node.global_position
	var vel := node.global_transform.basis.y.normalized() * v
	var h := maxf(p0.y - global_position.y, 0.0)
	var t := (vel.y + sqrt(maxf(vel.y * vel.y + 2.0 * 9.8 * h, 0.0))) / 9.8
	var land := p0 + Vector3(vel.x, 0.0, vel.z) * t
	Gore.splat(_fx_root(), get_world_3d().direct_space_state, land, Gore.rng.randf_range(0.07, 0.13), [get_rid()])


## Skinned bodies of skeleton enemies hide a limb by scaling its bone (overridden there);
## rig zombies cut triangles instead, nothing to do per frame.
func _apply_sever_pose() -> void:
	pass


static func _bits(v: int, a: int, b: int) -> int:
	return (1 if (v & a) != 0 else 0) + (1 if (v & b) != 0 else 0)


## Gameplay effects of missing limbs (every peer, from `severed`):
##   one hand/arm gone: swings with the other only, less reach and damage, lopsided gait;
##   both gone: no grabbing, bites/headbutts only (must get right up close, weak);
##   one leg/shin gone: hops on the other (slow, lurching, falls easily);
##   both gone: crawls on its arms (low, slow, still bites ankles); no arms either: squirms.
func _recompute_limb_effects() -> void:
	if _base_range < 0.0:
		_base_range = attack_range
		_base_damage = attack_damage
		_base_wind = wind_up_time
		_base_piece = piece_damage
	if _rig == null:
		var arms0 := _bits(severed, PART_ARM_L, PART_ARM_R)
		var legs0 := _bits(severed, PART_LEG_L, PART_LEG_R)
		attack_range = _base_range * (1.0 - ARM_REACH_LOSS * arms0)
		attack_damage = _base_damage * (1.0 - ARM_DAMAGE_LOSS * arms0)
		_leg_speed = float(LEG_SPEED[legs0])
		if legs0 >= 2 and _supports_crawl() and not _crawling:
			_crawling = true
			_apply_crawl_shape()
		return
	var reach := 1.0
	var dmg := 1.0
	for left in [true, false]:
		match _side_arm_lost(left):
			1:
				reach -= 0.1
				dmg -= 0.3
			2:
				reach -= 0.15
				dmg -= 0.35
	var arms := _arms_lost()
	var legs := _legs_lost()
	_bite = arms >= 2
	wind_up_time = _base_wind
	piece_damage = _base_piece * (0.35 if _bite else 1.0)
	if _bite:
		reach = 0.95 / _base_range * (1.25 if _heavy() else 1.0)
		dmg = 0.5
		wind_up_time = _base_wind * 0.6
	var crawl := legs >= 2 and _supports_crawl()
	if crawl:
		_gait = GAIT_SQUIRM if arms >= 2 else GAIT_CRAWL
		if _gait == GAIT_SQUIRM:
			reach = 0.85 / _base_range
			dmg = 0.35
			_leg_speed = 0.05
		else:
			reach = 1.25 / _base_range
			dmg = 0.6 * (0.7 if arms == 1 else 1.0)
			_leg_speed = float(LEG_SPEED[2]) * (0.65 if arms == 1 else 1.0)
	elif legs == 1:
		_gait = GAIT_HOP
		_leg_speed = float(LEG_SPEED[1])
	else:
		_gait = GAIT_WALK
		_leg_speed = 1.0
	attack_range = _base_range * reach
	attack_damage = _base_damage * dmg
	if crawl and not _crawling:
		_crawling = true
		if multiplayer.is_server():
			downed = false
		_down_timer = 0.0
		_apply_crawl_shape()
	_update_hitboxes()


## Crawling: the movement capsule lies down along the body (low, long), centred on the torso.
func _apply_crawl_shape() -> void:
	var cs := get_node_or_null("Collision") as CollisionShape3D
	if cs != null and cs.shape is CapsuleShape3D:
		var old := cs.shape as CapsuleShape3D
		var shape := old.duplicate() as CapsuleShape3D   # never edit the shared scene shape
		if _rig != null:
			shape.radius = 0.2 * maxf(_body_dims.x, 1.0) if not _heavy() else 0.3
			shape.height = maxf(shape.radius * 2.0 + 0.1, 1.05)
			cs.shape = shape
			cs.rotation = Vector3(PI * 0.5, 0.0, 0.0)
			cs.position = Vector3(0.0, shape.radius + 0.02, 0.0)
		else:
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


func _register_gib(rb: RigidBody3D) -> void:
	while _gibs.size() >= MAX_GIBS:
		var old = _gibs.pop_front()
		if is_instance_valid(old):
			old.queue_free()
	_gibs.append(rb)
	get_tree().create_timer(GIB_LIFE).timeout.connect(rb.queue_free)
	last_gib = rb


static func gib_count() -> int:
	var n := 0
	for g in _gibs:
		if is_instance_valid(g) and not (g as Node).is_queued_for_deletion():
			n += 1
	return n


## A severed rig limb: the limb's own triangles (sleeve, hand, shoe...) as a tumbling rigid
## body, flung along the shot with spin, a bloody cap at the torn end and a short blood trail.
func _spawn_rig_gib(part: int, bone: int, tris: PackedInt32Array) -> RigidBody3D:
	var scene := _fx_root()
	if scene == null:
		return null
	var gm: Array = _rig.gib_mesh(tris, bone)
	var mesh := gm[0] as ArrayMesh
	var centre: Vector3 = gm[1]
	var rb := RigidBody3D.new()
	rb.name = "Gib"
	rb.collision_layer = 0
	rb.collision_mask = MASK_WORLD
	var aabb := mesh.get_aabb()
	var size := aabb.size
	rb.mass = clampf(size.x * size.y * size.z * 900.0, 0.6, 30.0)
	rb.linear_damp = 0.2
	rb.angular_damp = 0.6
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	_enable_wounds()
	mi.material_override = _gib_material()
	rb.add_child(mi)
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = (size * 0.8).max(Vector3(0.05, 0.05, 0.05))
	cs.shape = box
	cs.position = aabb.get_center()
	rb.add_child(cs)
	# bloody torn end where it came off
	var joint := _rig.joint(bone)
	var r: float = PART_RADIUS[part] * _body_dims.x
	if part == PART_HEAD:
		r = 0.06 * _body_dims.x
	var cap := Gore.stump_node(r)
	rb.add_child(cap)
	var outward := -_rig.bone_dir_world(bone)   # the torn end faces back where the body was
	if outward.length_squared() < 0.0001:
		outward = Vector3.DOWN
	outward = outward.normalized()
	# sit the cap on the actual torn end of the limb mesh (the skinning split can stop a few cm
	# short of the joint)
	var rel := joint - centre
	var t_end := -INF
	for v in (mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX] as PackedVector3Array):
		t_end = maxf(t_end, v.dot(outward))
	if t_end > -INF:
		rel = rel - outward * rel.dot(outward) + outward * (t_end - r * 0.35)
	var x := outward.cross(Vector3.FORWARD if absf(outward.z) < 0.9 else Vector3.RIGHT).normalized()
	cap.transform = Transform3D(Basis(x, outward, x.cross(outward).normalized()), rel)
	var trail := Gore.spurt(cap, 0.6)
	trail.amount = 20
	scene.add_child(rb)
	rb.global_position = centre
	var away := _gib_dir
	if away.length_squared() < 0.01:
		away = Vector3(Gore.rng.randf_range(-1.0, 1.0), 0.0, Gore.rng.randf_range(-1.0, 1.0)).normalized()
	var heavy: bool = part in [PART_TORSO, PART_LEG_L, PART_LEG_R]
	var spd := Gore.rng.randf_range(2.5, 4.5) if heavy else Gore.rng.randf_range(3.5, 6.0)
	rb.linear_velocity = away * spd + Vector3(Gore.rng.randf_range(-0.8, 0.8), Gore.rng.randf_range(2.0, 3.5) if not heavy else Gore.rng.randf_range(1.0, 2.0), Gore.rng.randf_range(-0.8, 0.8))
	rb.angular_velocity = Vector3(Gore.rng.randf_range(-10.0, 10.0), Gore.rng.randf_range(-10.0, 10.0), Gore.rng.randf_range(-10.0, 10.0)) * (0.5 if heavy else 1.0)
	get_tree().create_timer(1.6).timeout.connect(trail.set.bind("emitting", false))
	_blood_burst(joint, away, 55 if not heavy else 80, 1.4)
	Gore.chunks(scene, joint, away, 12 if not heavy else 22, 1.0)
	Gore.splat(scene, get_world_3d().direct_space_state, joint, Gore.rng.randf_range(0.25, 0.4), [get_rid()])
	_register_gib(rb)
	return rb


## Legacy gib (skeleton enemies): a primitive bone-coloured piece.
func _spawn_gib(part: int) -> RigidBody3D:
	var scene := _fx_root()
	if scene == null:
		return null
	var rb := RigidBody3D.new()
	rb.collision_layer = 0
	rb.collision_mask = MASK_WORLD
	rb.mass = 2.0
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
	rb.global_position = global_transform * _joint_local(part)
	var away := _gib_dir
	if away.length_squared() < 0.01:
		away = Vector3(randf_range(-1.0, 1.0), 0.0, randf_range(-1.0, 1.0)).normalized()
	rb.linear_velocity = away * randf_range(2.5, 4.5) + Vector3(randf_range(-1.0, 1.0), randf_range(2.5, 4.5), randf_range(-1.0, 1.0))
	rb.angular_velocity = Vector3(randf_range(-9.0, 9.0), randf_range(-9.0, 9.0), randf_range(-9.0, 9.0))
	_blood_burst(rb.global_position, away, 40, 1.3)
	_register_gib(rb)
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
	if state_id == State.DEAD and _dead_handled:
		_jolt = clampf(0.45 + amount / 60.0, 0.45, 1.6)
		_jolt_dir = dir
		_jolt_at = pos
		_jolt_seed += 1
		_jolt_t = 0.0
		_jolt_bone = -1
		if _rig != null:
			var jp: int = int(_corpse_parts(pos)[0][0])
			if _CORPSE_BONES.has(jp) and _part_present(jp):
				_jolt_bone = _rig.b(_CORPSE_BONES[jp][0])
			elif jp == PART_HEAD:
				_jolt_bone = _rig.b("Neck")
			_build_corpse_hit.call_deferred()
	_last_hit_amount = maxf(_last_hit_amount, amount)
	var ps := _blood_burst(pos, dir, blood_amount(amount, headshot), 1.0 + (0.4 if headshot else 0.0))
	var crowded := _fx_hits_this_frame() > 3   # 4+ hits this frame already: skip the extra decals
	if not crowded:
		_floor_splat(pos, amount, headshot)
	var scene := _fx_root()
	if not crowded and scene != null and dir.length_squared() > 0.0001 and is_inside_tree():
		# what goes on with the bullet lands on whatever is behind the zombie
		Gore.spray_splat(scene, get_world_3d().direct_space_state, pos, dir, 0.1 + minf(amount, 90.0) * 0.003, [get_rid()], 2.2)
	_wound(pos, dir, amount, headshot)
	return ps


static var _warmed := {}


## Builds the model's wound data and anatomy the first time a zombie of it appears (while the world loads), so the
## first wound in a fight does not stall a frame (~50 ms per model).
func _prewarm_wounds() -> void:
	if _rig == null or _warmed.has(_rig.path):
		return
	_warmed[_rig.path] = true
	_rig.wound_data()
	Anatomy.build(_rig)


static var _fx_frame := -1
static var _fx_hits := 0


## Tears a chunk out of the body where the shot went in (and out, for hard hits), Deep Rock style: the skin
## patch flies off, the hole shows wet meat (and bone / skull / ribs / gut where they are), blood soaks the skin
## around it. Local on every peer, from the same hit data, so everyone sees the same wounds.
func _wound(pos: Vector3, dir: Vector3, amount: float, headshot: bool) -> void:
	if _rig == null or amount < 6.0 or wound_count >= MAX_WOUNDS or pos == Vector3.ZERO:
		return
	var d := dir.normalized() if dir.length_squared() > 0.0001 else (global_position + Vector3.UP - pos).normalized()
	var k := _body_dims.x
	var r := clampf(0.02 + amount * 0.0008, 0.026, 0.07) * k
	var exit_r := r * 1.05 if amount >= 30.0 else 0.0
	var only := -1
	if headshot:
		# a headshot takes the face (or the back of the skull) with it: bodycam
		r = _rig.head_radius * clampf(0.2 + amount / 140.0, 0.3, 0.75)
		exit_r = r * 0.85 if amount >= 25.0 else 0.0
		only = Rig.GROUP_HEAD
	var res := _rig.blast(pos, d, r, exit_r, wound_count * 131 + int(amount * 7.0), only)
	if res.is_empty():
		return
	wound_count += 1
	_enable_wounds()
	_queue_flush()
	var scene := _fx_root()
	var bone: int = res["bone"]
	var pieces: Array = res["pieces"]
	if _busy_fx_frame():
		return   # holes and stains done; the flying bits of this many hits at once would only cost frames
	for i in range(pieces.size()):
		var out_dir := -d if i == 0 else d
		_spawn_fragment(pieces[i], bone, out_dir, 1.0 if i == 0 else 1.8)
	var entry: Vector3 = res["entry"]
	var bone_frac := 0.4 if headshot else 0.08
	Gore.chunks(scene, entry, -d + Vector3.UP * 0.3, 3 + int(amount / 9.0), 0.7, bone_frac)
	if bool(res["has_exit"]):
		var ex: Vector3 = res["exit"]
		Gore.droplets(scene, ex, d, 16 + int(amount * 0.5), 6.5, 18.0, 1.2, 0.9)
		Gore.mist(scene, ex, d, 0.3 + amount * 0.004, 8)
		Gore.chunks(scene, ex, d, 4 + int(amount / 7.0), 1.4, bone_frac + 0.1)
		if is_inside_tree():
			Gore.spray_splat(scene, get_world_3d().direct_space_state, ex, d, 0.2 + minf(amount, 100.0) * 0.004, [get_rid()], 3.5)


func _queue_flush() -> void:
	if not _flush_queued:
		_flush_queued = true
		_flush_rig.call_deferred()


func _flush_rig() -> void:
	_flush_queued = false
	if _rig != null:
		_rig.flush()


## First wound: the body gets its meat interior (back faces), takes vertex-colour blood, and the anatomy goes in.
func _enable_wounds() -> void:
	if _wounds_on or _rig == null:
		return
	_wounds_on = true
	_rig.ensure_colors()
	_rig.dirty = true
	_queue_flush()
	_rig.mat.next_pass = Gore.stain_material()   # blood overlay, then the meat interior
	_gib_mat = null
	for e in Anatomy.build(_rig):
		if (severed & int(REGION_PARTS.get(e["region"], 0))) != 0:
			continue
		var bone: int = e["bone"]
		var ba := BoneAttachment3D.new()
		ba.name = "Anatomy_" + str(e["region"])
		_rig.skel.add_child(ba)
		ba.bone_name = _rig.skel.get_bone_name(bone)
		var mi := MeshInstance3D.new()
		mi.mesh = e["mesh"]
		mi.material_override = Anatomy.material(e["kind"])
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.transform = _rig.skel.get_bone_global_rest(bone).affine_inverse()
		ba.add_child(mi)
		_anat.append([ba, e["region"]])


## Anatomy inside parts that are gone goes with them (a skull must not float over a neck stump).
func _prune_anatomy() -> void:
	var keep: Array = []
	for e in _anat:
		var ba := e[0] as Node
		if not is_instance_valid(ba):
			continue
		if (severed & int(REGION_PARTS.get(e[1], 0))) != 0:
			ba.queue_free()
		else:
			keep.append(e)
	_anat = keep


## Gib / fragment material: the body's look (texture and blood stains) with meat on the inside.
func _gib_material() -> StandardMaterial3D:
	if _gib_mat == null:
		_gib_mat = _rig.mat.duplicate() as StandardMaterial3D
		_gib_mat.emission_enabled = false
		_gib_mat.next_pass = Gore.stain_material()
	return _gib_mat


## A torn-off patch of the body (the actual triangles) flying away along `out_dir`.
func _spawn_fragment(tris: PackedInt32Array, bone: int, out_dir: Vector3, speed: float = 1.0) -> RigidBody3D:
	var scene := _fx_root()
	if scene == null or tris.size() < 3:
		return null
	var gm: Array = _rig.gib_mesh(tris, bone)
	var mesh := gm[0] as ArrayMesh
	var rb := RigidBody3D.new()
	rb.name = "Fragment"
	rb.collision_layer = 0
	rb.collision_mask = MASK_WORLD
	rb.mass = 0.15
	rb.angular_damp = 0.4
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = _gib_material()
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	rb.add_child(mi)
	# a lump of meat clinging to the inside of the patch
	var lump := MeshInstance3D.new()
	var sz := mesh.get_aabb().size
	lump.mesh = Gore.lump_mesh(clampf(sz.length() * 0.22, 0.012, 0.05), wound_count % 3)
	lump.material_override = Gore.surface_material()
	lump.position = mesh.get_aabb().get_center() - out_dir.normalized() * 0.01
	rb.add_child(lump)
	var cs := CollisionShape3D.new()
	var sph := SphereShape3D.new()
	sph.radius = clampf(sz.length() * 0.25, 0.015, 0.08)
	cs.shape = sph
	rb.add_child(cs)
	scene.add_child(rb)
	rb.global_position = gm[1]
	var o := out_dir.normalized() if out_dir.length_squared() > 0.0001 else Vector3.UP
	rb.linear_velocity = (o * Gore.rng.randf_range(1.5, 4.0) + Vector3(Gore.rng.randf_range(-0.8, 0.8), Gore.rng.randf_range(1.0, 2.6), Gore.rng.randf_range(-0.8, 0.8))) * speed
	rb.angular_velocity = Vector3(Gore.rng.randf_range(-14, 14), Gore.rng.randf_range(-14, 14), Gore.rng.randf_range(-14, 14))
	Gore.add_fragment(scene, rb)
	return rb


static func _blood_material() -> StandardMaterial3D:
	if _blood_mat == null:
		_blood_mat = Gore.mat("blood")
	return _blood_mat


## A hit's blood: streaking droplets carried on with the bullet (the bulk), a back-spatter towards the shooter and
## a red mist cloud hanging at the wound. Returns the main droplet emitter (`n` drops).
func _blood_burst(pos: Vector3, dir: Vector3, n: int, speed: float = 1.0) -> CPUParticles3D:
	var scene := _fx_root()
	if scene == null:
		return null
	var d := dir.normalized() if dir.length_squared() > 0.0001 else Vector3.UP
	var ps := Gore.droplets(scene, pos, (d + Vector3.UP * 0.2).normalized(), n, (3.2 + n * 0.05) * speed, 28.0, 1.0, 0.85)
	if _fx_hits_this_frame() <= 3:
		Gore.droplets(scene, pos, (-d + Vector3.UP * 0.45).normalized(), maxi(4, n / 4), 2.4 * speed, 42.0, 0.8, 0.6)
		Gore.mist(scene, pos, -d * 0.4 + Vector3.UP * 0.1, 0.2 + n * 0.005, 5 + n / 12)
	return ps


## Hits whose effects started this frame (every zombie on this peer).
static func _fx_hits_this_frame() -> int:
	var f := Engine.get_process_frames()
	if f != _fx_frame:
		_fx_frame = f
		_fx_hits = 0
	return _fx_hits


## Counts a hit's flying bits against the frame's budget; true when it is spent (the 5th+ hit of a frame).
static func _busy_fx_frame() -> bool:
	_fx_hits_this_frame()
	_fx_hits += 1
	return _fx_hits > 4


## Irregular blood pools on the floor below the hit: more and bigger for harder hits.
func _floor_splat(pos: Vector3, amount: float, headshot: bool) -> void:
	var scene := _fx_root()
	if scene == null:
		return
	var count := clampi(1 + int(amount / 40.0) + (2 if headshot else 0), 1, 4)
	var space := get_world_3d().direct_space_state
	for i in range(count):
		var r := Gore.rng.randf_range(0.08, 0.16) + minf(amount, 100.0) * 0.002
		Gore.splat(scene, space, pos + Vector3(Gore.rng.randf_range(-0.5, 0.5), 0.0, Gore.rng.randf_range(-0.5, 0.5)), r, [get_rid()])


## Wounded zombies leave a blood trail: a drop every ~0.6 m they move (every peer, local).
func _blood_trail(delta: float) -> void:
	var stumps_alive := 0
	for e in _stump_info:
		if float(e[3]) < 30.0:
			stumps_alive += 1
	if stumps_alive == 0 or state_id == State.DEAD:
		return
	var d := global_position - _trail_pos
	d.y = 0.0
	_trail_pos = global_position
	_trail_dist += d.length()
	if _trail_dist < 0.6:
		return
	_trail_dist = 0.0
	var e: Array = _stump_info[Gore.rng.randi() % _stump_info.size()]
	var node := e[1] as Node3D
	var p := node.global_position if is_instance_valid(node) else global_position
	Gore.splat(_fx_root(), get_world_3d().direct_space_state, p, Gore.rng.randf_range(0.06, 0.13), [get_rid()])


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
	var from := global_position + Vector3.UP * (0.4 if _crawling else 1.6)
	var ex: Array[RID] = [get_rid()]
	var car = p.get("vehicle")
	if car is CollisionObject3D and is_instance_valid(car):
		ex.append((car as CollisionObject3D).get_rid())   # a driver is seen through the car's windows
	var q := PhysicsRayQueryParameters3D.create(from, p.global_position + Vector3.UP * 1.4, MASK_WORLD, ex)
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
	var grid := _sep_grid(get_tree())
	var c := Vector2i(floori(global_position.x / SEP_CELL), floori(global_position.z / SEP_CELL))
	for dx in range(-1, 2):
		for dz in range(-1, 2):
			var cell: Array = grid.get(Vector2i(c.x + dx, c.y + dz), [])
			for z in cell:
				if z == self or not is_instance_valid(z) or (z as Zombie).state_id == State.DEAD:
					continue
				var off := global_position - (z as Zombie).global_position
				off.y = 0.0
				var d := off.length()
				if d < 1.0 and d > 0.001:
					_sep += off / d * (1.0 - d)


## Separation neighbours: every living zombie binned in SEP_CELL m cells, rebuilt every 6 physics frames
## (a scan of the whole population per zombie made the cost grow with population x awake zombies).
const SEP_CELL := 2.0
const HITBOX_NEAR := 25.0
const HITBOX_EVERY := 3
const ANIM_LOD_DIST := 30.0
## Distant zombies are posed every other frame (see _skip_pose). Tests that measure per-frame playback turn it off.
var anim_lod: bool = true
var _pose_acc: float = 0.0
var _pose_still: bool = false
static var _sep_cells: Dictionary = {}
static var _sep_frame: int = -1


static func _sep_grid(tree: SceneTree) -> Dictionary:
	var f := Engine.get_physics_frames()
	if f - _sep_frame < 6 and f >= _sep_frame:
		return _sep_cells   # 0.1 s old at most: the neighbours have moved a few cm
	_sep_frame = f
	_sep_cells = {}
	for n in tree.get_nodes_in_group("zombies"):
		var z := n as Zombie
		if z == null or z.state_id == State.DEAD:
			continue
		var p := z.global_position
		var k := Vector2i(floori(p.x / SEP_CELL), floori(p.z / SEP_CELL))
		if not _sep_cells.has(k):
			_sep_cells[k] = [z]
		else:
			(_sep_cells[k] as Array).append(z)
	return _sep_cells


# ================================================================== state machine

func _set_state(s: int) -> void:
	state_id = s
	_state_time = 0.0
	match s:
		State.IDLE:
			_state_limit = randf_range(3.0, 8.0)
		State.WANDER:
			if indoor_room.size != Vector3.ZERO:
				# indoors: shuffle about the room it was left in
				var lo := indoor_room.position
				var hi := indoor_room.end
				_wander_target = Vector3(lerpf(lo.x + 0.6, hi.x - 0.6, randf()), global_position.y, lerpf(lo.z + 0.6, hi.z - 0.6, randf()))
				_state_limit = 8.0
			else:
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
		velocity.x = 0.0
		velocity.z = 0.0
		if is_on_floor() and _fall >= 1.0:
			return   # settled corpse: nothing to move (a corpse shove moves global_position directly)
		if not is_on_floor():
			velocity.y -= GRAVITY * delta
		move_and_slide()
		return
	if not is_on_floor():
		velocity.y -= GRAVITY * delta
	else:
		velocity.y = maxf(velocity.y, -1.0)
	_state_time += delta
	_jump_cool = maxf(0.0, _jump_cool - delta)
	_attack_cool = maxf(0.0, _attack_cool - delta)
	_stumble_cool = maxf(0.0, _stumble_cool - delta)
	_think_timer -= delta
	if _think_timer <= 0.0:
		_think_timer = 0.2
		_perceive()
		_separation()
	_nav_timer -= delta
	if _nav_timer <= 0.0:
		_nav_timer = 2.0
		_use_nav = NavigationServer3D.map_get_regions(nav.get_navigation_map()).size() > 0
	if downed:
		_down_timer -= delta
		velocity.x = move_toward(velocity.x, 0.0, 8.0 * delta)
		velocity.z = move_toward(velocity.z, 0.0, 8.0 * delta)
		if _down_timer <= 0.0 or _crawling:
			downed = false
			_stumble_cool = 3.0
		move_and_slide()
		return
	if _stagger > 0.0:
		_stagger -= delta
		velocity.x = move_toward(velocity.x, 0.0, 10.0 * delta)
		velocity.z = move_toward(velocity.z, 0.0, 10.0 * delta)
		move_and_slide()
		return
	# a hopper chasing at full tilt loses its balance now and then
	if _gait == GAIT_HOP and state_id == State.CHASE and _stumble_cool <= 0.0 and randf() < 0.06 * delta:
		_knock_down(randf_range(1.2, 1.8))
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
	var car := _target_car()
	if car != null:
		# the target sits in a closed car: go for the car body (nearest point of its hull), not the seat inside it
		if _car_gap(car) < attack_range * 0.45:
			_set_state(State.ATTACK)
			return
	else:
		var flat := tp - global_position
		flat.y = 0.0
		if flat.length() < attack_range * 0.9 and absf(tp.y - global_position.y) < (1.0 if _crawling else 1.6):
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
	var car := _target_car()
	if car != null:
		# seated in a car: swing at the bodywork (the occupant is out of reach; the car takes the blows)
		to = _car_point(car) - global_position
		to.y = 0.0
		dist = _car_gap(car) + attack_range * 0.5
	_face(to, 10.0 if not _crawling else 4.0, delta)
	velocity.x = move_toward(velocity.x, 0.0, 30.0 * delta)
	velocity.z = move_toward(velocity.z, 0.0, 30.0 * delta)
	if _attack_wind:
		_attack_timer -= delta
		if _attack_timer <= 0.0:
			_attack_wind = false
			winding = false
			_attack_cool = attack_interval
			if car != null:
				if dist < attack_range * 1.3 and car.has_method("zombie_hit"):
					car.call("zombie_hit", _car_point(car))
			elif dist < attack_range * 1.3 and absf(_target.global_position.y - global_position.y) < (1.0 if _crawling else 1.6):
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


## The car the target sits in (a closed vehicle protects its occupant from zombie melee), or null on foot.
func _target_car() -> Node3D:
	if _target == null or not is_instance_valid(_target):
		return null
	var v = _target.get("vehicle")
	if v is Node3D and is_instance_valid(v):
		return v
	return null


## Nearest point of the car's box hull (vehicle `size`, car-local, centred over the ground) at the zombie's height.
func _car_point(car: Node3D) -> Vector3:
	var sz: Vector3 = car.get("size") if car.get("size") is Vector3 else Vector3(1.8, 1.4, 4.0)
	var lp: Vector3 = car.to_local(global_position)
	lp.x = clampf(lp.x, -sz.x * 0.45, sz.x * 0.45)   # the chassis collider is 0.9 x 0.95 of the model size
	lp.z = clampf(lp.z, -sz.z * 0.475, sz.z * 0.475)
	var wp: Vector3 = car.to_global(lp)
	wp.y = global_position.y
	return wp


## Horizontal gap from the zombie's centre to the car's hull (0 = touching / inside the box).
func _car_gap(car: Node3D) -> float:
	var d := _car_point(car) - global_position
	d.y = 0.0
	return d.length()


func _speed_mult() -> float:
	return (1.0 + 0.2 * night_mult) * _leg_speed


## Speed pulse of the current gait: hoppers surge on each hop, crawlers on each arm pull.
func _gait_pulse() -> float:
	match _gait:
		GAIT_HOP:
			return 0.3 + 1.4 * maxf(0.0, sin(_gait_phase))
		GAIT_CRAWL:
			return 0.35 + 1.3 * maxf(0.0, sin(_gait_phase * 2.0))
		GAIT_SQUIRM:
			return 0.5 + 0.5 * sin(_gait_phase * 2.0)
	return 1.0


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
	var from := global_position + Vector3.UP * (0.3 if _crawling else 1.0)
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


## Indoor zombie placement (spawner): the room it stands in, the way out, and its building's footprint.
func set_indoor(room: AABB, path: PackedVector3Array, building_box: AABB) -> void:
	indoor_room = room
	exit_path = path
	_exit_i = 0
	_bld_box = building_box


## Inside (the floor plan of) the building the zombie was placed in (false for outdoor zombies).
func in_home_building(p: Vector3) -> bool:
	if _bld_box.size == Vector3.ZERO:
		return false
	return p.x >= _bld_box.position.x and p.x <= _bld_box.end.x and p.z >= _bld_box.position.z and p.z <= _bld_box.end.z


## Where to walk for `target_pos`: when it lies outside the zombie's building and the zombie is still inside, the
## next door on the way out (doors are reached in order; the last point is just outside the entrance).
func _route(target_pos: Vector3) -> Vector3:
	if exit_path.is_empty() or _bld_box.size == Vector3.ZERO:
		return target_pos
	if not in_home_building(global_position):
		# out: the building no longer matters (it may wander back in, but then like any outdoor zombie)
		if _exit_i >= exit_path.size() - 1 or global_position.distance_to(exit_path[exit_path.size() - 1]) < 3.0:
			exit_path = PackedVector3Array()
			indoor_room = AABB()
			_bld_box = AABB()
		return target_pos
	if in_home_building(target_pos):
		return target_pos   # the target is in here too: go straight for it
	indoor_room = AABB()    # disturbed: no longer kept to its room
	while _exit_i < exit_path.size() - 1:
		var w := exit_path[_exit_i]
		if Vector2(w.x - global_position.x, w.z - global_position.z).length() > 0.7:
			break
		_exit_i += 1
	return exit_path[_exit_i]


func _steer(target_pos: Vector3, speed: float, delta: float) -> void:
	target_pos = _route(target_pos)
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
	speed *= _gait_pulse()
	var accel := 14.0 if _gait == GAIT_WALK else 9.0
	velocity.x = move_toward(velocity.x, dir.x * speed, accel * delta)
	velocity.z = move_toward(velocity.z, dir.z * speed, accel * delta)
	var turn := 7.0 if state_id != State.CHASE else 10.0
	if _crawling:
		turn *= 0.45
	_face(dir, turn, delta)
	if is_on_wall() and is_on_floor() and _jump_cool <= 0.0 and not _crawling and _gait != GAIT_HOP and (state_id == State.CHASE or state_id == State.INVESTIGATE):
		velocity.y = 5.0   # clamber low fences / curbs
		_jump_cool = 1.0


## Whisker probe: returns the smallest turn (radians) that has a clear path ahead.
func _pick_clear_angle(dir: Vector3) -> float:
	var space := get_world_3d().direct_space_state
	var base := global_position + Vector3.UP * (0.3 if _crawling else 0.5)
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
	var gait_rate := 1.0
	match _gait:
		GAIT_HOP:
			gait_rate = 5.0 + (2.0 if runner else 0.0)
		GAIT_CRAWL:
			gait_rate = 2.6 + (1.0 if runner else 0.0)
		GAIT_SQUIRM:
			gait_rate = 4.0
	_gait_phase += delta * gait_rate * (1.0 if (_anim_speed > 0.15 or _gait == GAIT_SQUIRM) else 0.25)
	_attack_anim = maxf(0.0, _attack_anim - delta)
	_hit_flash = maxf(0.0, _hit_flash - delta)
	_crawl_t = move_toward(_crawl_t, 1.0 if _crawling else 0.0, delta * 2.5)
	_down_t = move_toward(_down_t, 1.0 if downed else 0.0, delta * (3.0 if downed else 1.4))
	if _sev_applied != severed:
		_apply_severed(false)   # late joiner: parts already gone when this zombie spawned here
	_wind_pose = move_toward(_wind_pose, 1.0 if winding else 0.0, delta * (5.0 if winding else 16.0))
	# a drop in (replicated) health is a hit on every peer: play the flinch
	if health < _prev_health - 0.01 and state_id != State.DEAD:
		_flinch = FLINCH_TIME
		_flinch_side = 1.0 if (variant_seed + int(_prev_health)) % 2 == 0 else -1.0
	_prev_health = health
	_flinch = maxf(0.0, _flinch - minf(delta, 1.0 / 30.0))   # a hitch frame must not swallow the whole hit reaction
	var dead := state_id == State.DEAD
	if dead and (severed & PART_HEAD) != 0 and _headless_t < 0.7:
		_headless_t += delta   # a headless body staggers a moment before it drops
	else:
		_fall = move_toward(_fall, 1.0 if dead else 0.0, delta / (DEATH_TIME * (1.3 if _heavy() else 1.0)))
	if _jolt > 0.0:
		_jolt_t += delta
		if _jolt_t >= JOLT_TIME:
			_jolt = 0.0
	# Attack: the replicated wind-up's rising edge starts the swipe clip on every peer, timed so the swipe
	# reaches full extension when the wind-up ends (= when the server deals damage).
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
	if _rig != null:
		_pose_acc += delta
		if _skip_pose(dead):
			_blood_trail(delta)
		else:
			_pose_rig(_pose_acc)
			_update_stumps(_pose_acc)
			_update_hitbox_xforms()
			_blood_trail(delta)
			_pose_acc = 0.0
	else:
		_pose_pivots(dead)
	# hit flash tint
	if _mat_skin and _rig == null:
		_mat_skin.emission_enabled = _hit_flash > 0.0
		_mat_skin.emission = Color(0.8, 0.1, 0.1)


## Fallback body (no rig): only the pivots animate (nothing visible hangs off them).
func _pose_pivots(dead: bool) -> void:
	if dead:
		_death_pose()
		return
	_body.rotation.x = -1.0 * _crawl_t
	_body.position.y = 0.0


func _on_state_applied() -> void:
	if state_id == State.DEAD and not _dead_handled:
		_dead_handled = true
		# the corpse bleeds out into a spreading pool
		if _rig != null and is_inside_tree():
			var bleed := 0.45 + 0.12 * _stump_info.size() + 0.015 * wound_count
			get_tree().create_timer(0.9).timeout.connect(func() -> void:
				if is_instance_valid(self) and is_inside_tree():
					Gore.pool(_fx_root(), get_world_3d().direct_space_state, global_position + Vector3.UP * 0.3, minf(bleed, 1.1), 7.0, [get_rid()]))
		# bullets and bodies pass through the standing capsule; a lying hit shape replaces it once the body is down
		if _rig != null:
			get_tree().create_timer(DEATH_TIME * 1.6).timeout.connect(func() -> void:
				if is_instance_valid(self):
					_build_corpse_hit())
		collision_layer = 0
		collision_mask = MASK_WORLD
		for k in _hitboxes:
			(_hitboxes[k] as CollisionObject3D).collision_layer = 0
		if _voice != null and _voice.playing and _voice_prio < 2:
			_voice.stop()
	# first sight of a player (replicated state change): aggro shout on every peer
	var chasing := state_id == State.CHASE or state_id == State.ATTACK
	if chasing and not _was_chasing and _voice != null and _aggro_cool <= 0.0:
		_aggro_cool = 8.0
		play_voice(VOICE_AGGRO)
		_groan_t = maxf(_groan_t, 3.0)
	_was_chasing = chasing


func _build_body() -> void:
	_body = Node3D.new()
	_body.name = "Body"
	add_child(_body)
	_mat_skin = _material(Color(0.6, 0.66, 0.52))
	_mat_shirt = _material(Color(0.4, 0.3, 0.3))
	_mat_pants = _material(Color(0.25, 0.28, 0.35))
	_mat_blood = _material(Color(0.35, 0.03, 0.03), 0.6)
	_head = Node3D.new()
	_head.name = "HeadPivot"
	_body.add_child(_head)
	for _i in range(2):
		var arm := Node3D.new()
		_body.add_child(arm)
		_arms.append(arm)
		var leg := Node3D.new()
		_body.add_child(leg)
		_legs.append(leg)
	_build_walker()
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


## Every kind is a Polyy zombie on the dismemberment rig: the model (and its realistic height) follows
## kind + variant_seed; bloaters and brutes are their own heavy models (wider limb hit radii).
func _build_walker() -> void:
	var path := MODEL_DIR + model_name() + ".glb"
	match kind:
		KIND_BLOATER:
			_body_dims = Vector3(1.35, 1.0, 1.35)
		KIND_BRUTE:
			_body_dims = Vector3(1.25, 1.0, 1.2)
		KIND_RUNNER:
			_body_dims = Vector3(0.95, 1.0, 0.95)
		_:
			_body_dims = Vector3.ONE
	var native := _native_height(path)
	var rng := RandomNumberGenerator.new()
	rng.seed = variant_seed
	var target := native * rng.randf_range(0.97, 1.03)
	if native < MIN_HEIGHT:
		target = rng.randf_range(1.62, 1.74)
	var h := clampf(target, MIN_HEIGHT, MAX_HEIGHT)
	var rig := Rig.new()
	if not rig.build(h, Vector3.ONE, "", Color.WHITE, path, true):
		push_warning("Zombie: model %s missing, zombie has no visible body" % path)
		return
	_rig = rig
	_prewarm_wounds.call_deferred()
	_polyy = true
	_model_path = path
	_height = h
	_scale = h / maxf(native, 0.01)
	_body.add_child(rig.model)
	_skel = rig.skel
	_mesh_inst = rig.mi
	_base_mesh = rig.mi.mesh
	_mat_skin = rig.mat
	_gib_mat = null
	_bone_head = rig.b("Head")
	_bone_arm = [rig.b("LeftArm"), rig.b("RightArm")]
	_bone_leg = [rig.b("LeftUpLeg"), rig.b("RightUpLeg")]
	var hips_h := rig.joint_rest_height(rig.b("Hips"))
	_crawl_shift = (hips_h + h) * 0.5
	_size_capsule(rig.mi.get_aabb())
	_anim_player = rig.anim
	if _anim_player != null:
		_setup_clips()
	_make_hitboxes()


## Height of a model as imported (mesh AABB), for the realistic-height rule. Cached per model.
static func _native_height(path: String) -> float:
	var info: Dictionary = _model_info.get(path, {})
	if info.has("native"):
		return float(info["native"])
	var native := 1.75
	var ps := load(path) as PackedScene if ResourceLoader.exists(path) else null
	if ps != null:
		var tmp := ps.instantiate()
		for n in tmp.find_children("*", "MeshInstance3D", true, false):
			native = maxf((n as MeshInstance3D).get_aabb().size.y, 0.5)
			break
		tmp.free()
	info["native"] = native
	_model_info[path] = info
	return native


func _setup_clips() -> void:
	for c in LOOP_CLIPS:
		if _anim_player.has_animation(c):
			_anim_player.get_animation(c).loop_mode = Animation.LOOP_LINEAR   # shared import resource: same for all
	_anim_player.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	var info: Dictionary = _model_info.get(_model_path, {})
	if not info.has("speeds"):
		info["speeds"] = _measure_clips()
		_model_info[_model_path] = info
	if _anim_player.has_animation(CLIP_IDLE):
		_anim_player.play(CLIP_IDLE)
		_anim_player.seek(randf() * _anim_player.get_animation(CLIP_IDLE).length, true)   # idles out of step
		_clip = CLIP_IDLE


## Ground speed of each walk clip at 1x, in skeleton units per second: two steps per loop, each as long
## as the feet's front-to-back spread. Measured once per model.
func _measure_clips() -> Dictionary:
	var out := {}
	var lf := _rig.b("LeftFoot")
	var rf := _rig.b("RightFoot")
	if lf < 0 or rf < 0:
		return out
	var sb: Array[int] = []
	for n in STRIDE_BONES:
		sb.append(_rig.b(n))
	for clip in [CLIP_SHAMBLE, CLIP_REACH, CLIP_DRAG]:
		if not _anim_player.has_animation(clip):
			continue
		var anim := _anim_player.get_animation(clip)
		_anim_player.play(clip)
		# ground speed = how fast the planted (lower) foot travels backwards under the body, averaged over the loop
		var travel := 0.0
		var prev_l := Vector3.ZERO
		var prev_r := Vector3.ZERO
		var sums: Array[Vector4] = []
		sums.resize(sb.size())
		const N := 48
		for i in range(N + 1):
			_anim_player.seek(anim.length * (i % N) / float(N), true)   # frame N is frame 0 of the next loop
			var pl := _rig.Ci * _skel.get_bone_global_pose(lf).origin
			var pr := _rig.Ci * _skel.get_bone_global_pose(rf).origin
			if i > 0:
				travel += (pl.z - prev_l.z) if prev_l.y < prev_r.y else (pr.z - prev_r.z)
			prev_l = pl
			prev_r = pr
			if i < N and i % 3 == 0:
				for k in sb.size():
					if sb[k] >= 0:
						var q := _skel.get_bone_pose_rotation(sb[k])
						if sums[k].dot(Vector4(q.x, q.y, q.z, q.w)) < 0.0:
							q = -q
						sums[k] += Vector4(q.x, q.y, q.z, q.w)
		if anim.length > 0.0 and absf(travel) > 0.001:
			out[clip] = absf(travel) / anim.length
		var means := {}
		for k in sb.size():
			if sb[k] >= 0 and sums[k].length() > 0.0:
				var m := sums[k].normalized()
				means[sb[k]] = Quaternion(m.x, m.y, m.z, m.w)
		out["mean:" + clip] = means
	_anim_player.stop()
	_skel.reset_bone_poses()
	return out


## Ground speed (m/s) at which `clip` at 1x keeps the feet planted, for this model and size.
func _clip_speed(clip: String) -> float:
	var info: Dictionary = _model_info.get(_model_path, {})
	var sp: Dictionary = info.get("speeds", {})
	if sp.has(clip) and not (sp[clip] is Dictionary) and _rig != null:
		return float(sp[clip]) * _rig.unit
	return float(CLIP_SPEED_FALLBACK.get(clip, 0.2)) * _height


func _size_capsule(aabb: AABB) -> void:
	var r := clampf(aabb.size.z * _scale * 0.5, 0.28, 0.46)
	if _heavy():
		r = maxf(r, 0.42)
	var cs := get_node_or_null("Collision") as CollisionShape3D
	if cs != null and cs.shape is CapsuleShape3D:
		var shape := (cs.shape as CapsuleShape3D).duplicate() as CapsuleShape3D   # scene sub-resource is shared by every zombie
		shape.radius = r
		shape.height = maxf(_height, r * 2.0 + 0.02)
		cs.shape = shape
		cs.position.y = shape.height * 0.5


## A variant_seed that changes after the build (late replication) rebuilds the model so every peer shows
## the same zombie; the cut mesh and stumps are re-applied (no gibs) by _process.
func _rebuild_model() -> void:
	if _rig != null and is_instance_valid(_rig.model):
		_rig.model.queue_free()
	_rig = null
	_polyy = false
	_skel = null
	_anim_player = null
	_mesh_inst = null
	_clip = ""
	_proc_t = -1.0
	_lock_bones = []
	_stance = -1
	for s in _stumps:
		if is_instance_valid(s):
			s.queue_free()
	_stumps.clear()
	_stump_info.clear()
	_build_walker()
	_sev_applied = 0
	if _crawling:
		_apply_crawl_shape()
	if _voice != null:
		_voice.position.y = _height * 0.9


## Limb hitboxes for the arms (they reach out of the movement capsule) and the legs (they trail
## behind a crawler). Kept in sync with the pose in _update_hitbox_xforms.
## Plain children of the zombie, their local transform rewritten from the pose every frame.
func _make_hitboxes() -> void:
	if not _hitboxes.is_empty():
		return
	for part in [PART_ARM_L, PART_ARM_R, PART_FOREARM_L, PART_FOREARM_R, PART_LEG_L, PART_LEG_R, PART_SHIN_L, PART_SHIN_R]:
		var hb := LimbHitbox.new()
		hb.name = "Hitbox%d" % part
		hb.zombie = self
		hb.part = part
		hb.collision_layer = 4
		hb.collision_mask = 0
		var cs := CollisionShape3D.new()
		var cap := CapsuleShape3D.new()
		cap.radius = float(PART_RADIUS[part]) * _body_dims.x
		cap.height = 0.3
		cs.shape = cap
		hb.add_child(cs)
		add_child(hb)
		_hitboxes[part] = hb
	_update_hitboxes()


## Hitboxes only exist for attached limbs of a live zombie; _update_hitbox_xforms further switches
## each one off while its limb is inside the movement capsule (one collider per bullet path, so a
## penetrating round is not counted twice for the same flesh).
func _update_hitboxes() -> void:
	for part in _hitboxes:
		var hb := _hitboxes[part] as LimbHitbox
		if not is_instance_valid(hb):
			continue
		hb.set_meta("allowed", state_id != State.DEAD and _part_present(part))
		if not bool(hb.get_meta("allowed")):
			hb.collision_layer = 0


## Animation level of detail: a corpse that has settled keeps its last pose (posed once more after it stops moving),
## and a zombie farther than ANIM_LOD_DIST from the camera is posed every other frame (with the time of both).
func _skip_pose(dead: bool) -> bool:
	if dead:
		var still := _fall >= 1.0 and _jolt <= 0.0 and _proc_t > PROC_BLEND + 0.2 and ((severed & PART_HEAD) == 0 or _headless_t >= 0.7)
		if not still:
			_pose_still = false
			return false
		if not _pose_still:
			_pose_still = true
			return false   # one last pose at rest
		return true
	if _flinch > 0.0 or _jolt > 0.0 or not anim_lod:
		return false
	var vp := get_viewport()
	var cam := vp.get_camera_3d() if vp != null else null
	if cam == null or cam.global_position.distance_squared_to(global_position) < ANIM_LOD_DIST * ANIM_LOD_DIST:
		return false
	return (Engine.get_process_frames() + get_instance_id()) % 2 != 0


func _update_hitbox_xforms() -> void:
	if _hitboxes.is_empty() or state_id == State.DEAD:
		return
	# limbs of zombies farther than HITBOX_NEAR from every camera follow the pose every HITBOX_EVERY frames
	# (staggered): at that range an arm moves a few cm between updates
	var vp := get_viewport()
	var cam := vp.get_camera_3d() if vp != null else null
	if cam != null and cam.global_position.distance_squared_to(global_position) > HITBOX_NEAR * HITBOX_NEAR \
			and (Engine.get_process_frames() + get_instance_id()) % HITBOX_EVERY != 0:
		return
	var segs := {}
	for s in _segments():
		segs[s[0]] = s
	# movement capsule axis (world) to tell which limbs stick out of it
	var cs := get_node_or_null("Collision") as CollisionShape3D
	var cap_a := global_position
	var cap_b := global_position
	var cap_r := 0.0
	if cs != null and cs.shape is CapsuleShape3D:
		var c := cs.shape as CapsuleShape3D
		cap_r = c.radius
		var half := maxf(c.height * 0.5 - c.radius, 0.0)
		cap_a = cs.global_transform * Vector3(0.0, -half, 0.0)
		cap_b = cs.global_transform * Vector3(0.0, half, 0.0)
	var inv := global_transform.affine_inverse()
	for part in _hitboxes:
		var hb := _hitboxes[part] as LimbHitbox
		if not is_instance_valid(hb) or not bool(hb.get_meta("allowed", false)) or not segs.has(part):
			continue
		var a: Vector3 = segs[part][1]
		var bpos: Vector3 = segs[part][2]
		var lr: float = segs[part][3]
		var outside := _seg_dist(bpos, cap_a, cap_b) > cap_r - lr * 0.5 or _seg_dist(a, cap_a, cap_b) > cap_r - lr * 0.5
		hb.collision_layer = 4 if outside else 0
		if not outside:
			continue
		var axis := bpos - a
		var l := axis.length()
		if l < 0.01:
			continue
		var y := axis / l
		var x := y.cross(Vector3.FORWARD if absf(y.z) < 0.9 else Vector3.RIGHT).normalized()
		hb.transform = inv * Transform3D(Basis(x, y, x.cross(y).normalized()), (a + bpos) * 0.5)
		var cap := (hb.get_child(0) as CollisionShape3D).shape as CapsuleShape3D
		if absf(cap.height - (l + cap.radius * 2.0)) > 0.02:
			cap.height = l + cap.radius * 2.0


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
			investigate_speed = 1.4
			chase_speed = 1.8
			attack_damage = 22.0
			attack_interval = 1.6
			wind_up_time = 0.8
			attack_range = 1.95
			piece_damage = 40.0
		KIND_BRUTE:
			max_health = 220.0
			walk_speed = 0.7
			investigate_speed = 1.8
			chase_speed = 2.2   # heavy and short-strided: faster would skate
			attack_damage = 28.0
			attack_interval = 1.5
			wind_up_time = 0.7
			attack_range = 1.85
			piece_damage = 50.0
			sight_range = 26.0
		_:
			kind = KIND_WALKER
	runner = kind == KIND_RUNNER


func _apply_variant() -> void:
	if not _built or not _polyy:
		return
	if MODEL_DIR + model_name() + ".glb" != _model_path:
		_rebuild_model()


# ------------------------------------------------------------------ clips (upright)

func _start_attack_clip(lead: float, from: float = 0.0) -> void:
	_atk_active = true
	_atk_speed = clampf((ATTACK_HIT_T - from) / maxf(lead, 0.05), 0.6, 3.0)
	if _anim_player != null and _anim_player.has_animation(CLIP_ATTACK) and _proc_t < 0.0:
		_anim_player.play(CLIP_ATTACK, 0.1)
		_anim_player.seek(from, false)
		_clip = CLIP_ATTACK


## Picks the clip for the current state and advances the AnimationPlayer by hand (manual callback mode),
## so hit tests always see this frame's pose. Something is always playing: the rest pose (arms held
## out) is never shown.
func _animate(delta: float) -> void:
	if _anim_player == null:
		return
	var want := CLIP_IDLE
	var spd := 1.0
	if _atk_active:
		if _clip != CLIP_ATTACK or not _anim_player.is_playing() or _anim_player.current_animation_position >= _anim_player.current_animation_length - 0.02:
			_atk_active = false
		else:
			want = CLIP_ATTACK
			spd = _atk_speed
	if not _atk_active and _anim_speed > 0.2:
		var chasing := state_id == State.CHASE or state_id == State.ATTACK
		if _gait == GAIT_HOP:
			want = CLIP_DRAG
		elif chasing:
			want = CLIP_REACH   # the reach has the longest stride of the upright walks (runners too: arms out, lunging)
		else:
			want = CLIP_SHAMBLE
		var cap := ANIM_CAP_RUNNER if kind == KIND_RUNNER else ANIM_CAP_WALKER
		var need := _anim_speed / maxf(_clip_speed(want), 0.05)   # playback x stride that plants the feet
		spd = clampf(need, 0.6, minf(STRIDE_PREF, cap))
		_stride = clampf(need / spd, 1.0, STRIDE_MAX)
		spd = clampf(need / _stride, 0.6, cap)
	else:
		_stride = 1.0
	if want != _clip or not _anim_player.is_playing():
		if _anim_player.has_animation(want):
			_anim_player.play(want, 0.25)
		_clip = want
	_anim_player.speed_scale = spd
	_anim_player.advance(delta)
	_stride_cur = move_toward(_stride_cur, _stride, delta * 2.0)
	if _stride_cur > 1.01:
		_widen_stride(_stride_cur)
	_foot_lock(delta)


var _stride: float = 1.0
var _stride_cur: float = 1.0
var _lock_bones: Array = []              ## [[upleg, leg, foot] left, right] (empty = no legs to lock)
var _lock_pos: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]   ## world anchor of each foot
var _lock_w: Array[float] = [0.0, 0.0]   ## IK weight per foot (1 while it carries the weight, fades out on lift-off)
var _stance: int = -1

const LOCK_MAX := 0.2           ## x body height: farthest a planted foot may trail its clip pose before it is dragged along
const LOCK_FADE := 9.0          ## 1/s: how fast a lifted foot returns to the clip pose


## Foot planting: the foot that carries the weight (the lower one in the clip pose) is pinned where it touched down
## and the leg is bent to reach it (two-bone IK on thigh + shin, foot keeps its clip orientation); a lifted foot
## eases back into the clip. Removes the residual skate the playback / stride matching leaves.
func _foot_lock(delta: float) -> void:
	if _lock_bones.is_empty():
		for side in ["Left", "Right"]:
			var ids := [_rig.b(side + "UpLeg"), _rig.b(side + "Leg"), _rig.b(side + "Foot")]
			if ids.has(-1):
				_lock_bones = [[]]
				return
			_lock_bones.append(ids)
	if _lock_bones.size() < 2 or _skel == null:
		return
	var sx := _skel.global_transform
	var clip_pos: Array[Vector3] = []
	for i in 2:
		clip_pos.append(sx * _skel.get_bone_global_pose(_lock_bones[i][2]).origin)
	var lower := 0 if clip_pos[0].y < clip_pos[1].y else 1
	if _stance < 0 or (lower != _stance and clip_pos[lower].y < clip_pos[_stance].y - 0.004):
		_stance = lower
		_lock_pos[lower] = clip_pos[lower]
	var reach := LOCK_MAX * _height
	for i in 2:
		if (severed & (PART_LEG_L if i == 0 else PART_LEG_R)) != 0:
			continue
		if i == _stance:
			_lock_w[i] = 1.0
			var off := Vector2(_lock_pos[i].x - clip_pos[i].x, _lock_pos[i].z - clip_pos[i].z)
			if off.length() > reach:   # trailing too far: drag the anchor along (this is real slip)
				var o2 := off.normalized() * reach
				_lock_pos[i] = Vector3(clip_pos[i].x + o2.x, _lock_pos[i].y, clip_pos[i].z + o2.y)
		else:
			_lock_w[i] = maxf(0.0, _lock_w[i] - delta * LOCK_FADE)
		if _lock_w[i] <= 0.0:
			continue
		var tgt := Vector3(_lock_pos[i].x, clip_pos[i].y, _lock_pos[i].z)
		_leg_ik(_lock_bones[i], sx.affine_inverse() * clip_pos[i].lerp(tgt, _lock_w[i]))


## Two-bone IK in skeleton space: bends thigh + shin so the foot joint lands on `t`, knee kept in its clip plane.
func _leg_ik(ids: Array, t: Vector3) -> void:
	var up: int = ids[0]
	var leg: int = ids[1]
	var foot: int = ids[2]
	var foot_basis := _skel.get_bone_global_pose(foot).basis
	var ga := _skel.get_bone_global_pose(up)
	var a_p := ga.origin
	var b_p := _skel.get_bone_global_pose(leg).origin
	var c_p := _skel.get_bone_global_pose(foot).origin
	var la := a_p.distance_to(b_p)
	var lb := b_p.distance_to(c_p)
	var to_t := t - a_p
	var dl := to_t.length()
	if la < 1e-5 or lb < 1e-5 or dl < 1e-5:
		return
	var dir := to_t / dl
	var d := clampf(dl, absf(la - lb) + 1e-4, la + lb - 1e-4)
	var knee := (b_p - a_p) - dir * (b_p - a_p).dot(dir)
	if knee.length_squared() < 1e-10:
		knee = (c_p - a_p).cross(Vector3.RIGHT)
	knee = knee.normalized()
	var cos_a := clampf((la * la + d * d - lb * lb) / (2.0 * la * d), -1.0, 1.0)
	var new_b := a_p + dir * la * cos_a + knee * la * sqrt(1.0 - cos_a * cos_a)
	var q1 := Quaternion((b_p - a_p).normalized(), (new_b - a_p).normalized())
	_set_global_rot(up, Basis(q1) * ga.basis)
	var gb := _skel.get_bone_global_pose(leg)
	var c2 := _skel.get_bone_global_pose(foot).origin
	var q2 := Quaternion((c2 - gb.origin).normalized(), (t - gb.origin).normalized())
	_set_global_rot(leg, Basis(q2) * gb.basis)
	_set_global_rot(foot, foot_basis)


func _set_global_rot(bone: int, g: Basis) -> void:
	var par := _skel.get_bone_parent(bone)
	var pb := _skel.get_bone_global_pose(par).basis if par >= 0 else Basis.IDENTITY
	_skel.set_bone_pose_rotation(bone, (pb.orthonormalized().inverse() * g.orthonormalized()).get_rotation_quaternion())


## Widens the walk: each leg bone's rotation away from the clip's mean pose is scaled by k (longer steps, same rhythm).
func _widen_stride(k: float) -> void:
	var info: Dictionary = _model_info.get(_model_path, {})
	var means: Dictionary = (info.get("speeds", {}) as Dictionary).get("mean:" + _clip, {})
	for b in means:
		var mean: Quaternion = means[b]
		var rel := (mean.inverse() * _skel.get_bone_pose_rotation(b).normalized()).normalized()
		if rel.w < 0.0:
			rel = -rel   # shortest way round
		var ang := rel.get_angle()
		var axis := Vector3(rel.x, rel.y, rel.z)
		if ang > 1e-3 and ang < PI and axis.length_squared() > 1e-10:
			_skel.set_bone_pose_rotation(b, mean * Quaternion(axis.normalized(), ang * k))


func _player_near(dist: float) -> bool:
	for n in get_tree().get_nodes_in_group("players"):
		var pn := n as Node3D
		if pn != null and pn.global_position.distance_squared_to(global_position) < dist * dist:
			return true
	return false


# ================================================================== voice

func _build_voice() -> void:
	if not _polyy:
		return
	_rng.randomize()
	_voice = AudioStreamPlayer3D.new()
	_voice.name = "Voice"
	_voice.position = Vector3(0.0, _height * 0.9, 0.0)
	_voice.max_distance = VOICE_RANGE
	_voice.unit_size = VOICE_UNIT
	_voice.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
	_voice.volume_db = VOICE_DB_GROAN
	_voice.max_db = VOICE_MAX_DB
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


var _last_line: int = -1


## The recording for a line. Walkers never repeat the same file twice in a row (attack grunts rotate through all three
## groans, played higher and faster); runners screech (fastzombie1) when they spot you and strike, and moan like the
## others in between.
func _stream_for(what: int) -> AudioStream:
	if kind == KIND_RUNNER and what != VOICE_GROAN:
		return _stream(SND_FAST)
	var pick := _rng.randi_range(0, SND_GROANS.size() - 1)
	if pick == _last_line:
		pick = (pick + 1 + _rng.randi_range(0, SND_GROANS.size() - 2)) % SND_GROANS.size()
	_last_line = pick
	return _stream(SND_GROANS[pick])


## [volume_db, pitch] for a line: groans low and slow, attack grunts sharper; heavy builds lower, runners higher.
func _voice_params(what: int) -> Array:
	var db := VOICE_DB_GROAN
	var pitch := _rng.randf_range(0.88, 1.08)
	match what:
		VOICE_AGGRO:
			db = VOICE_DB_AGGRO
			pitch = _rng.randf_range(0.95, 1.12)
		VOICE_ATTACK:
			db = VOICE_DB_ATTACK
			pitch = _rng.randf_range(1.05, 1.3)
	if _heavy():
		pitch *= 0.85
	elif kind == KIND_RUNNER and what == VOICE_GROAN:
		pitch *= 1.15
	return [db, pitch]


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
	var vp := _voice_params(what)
	_voice.volume_db = float(vp[0])
	_voice.pitch_scale = float(vp[1])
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
		var pl := v as AudioStreamPlayer3D
		if int(pl.get_meta("prio", 1)) >= 2:
			continue
		var d := pl.global_position.distance_to(cam.global_position) if cam != null else 0.0
		if d > best_d:
			best_d = d
			best = pl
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


# ------------------------------------------------------------------ procedural rig animation
# Poses are written in the rig's character frame: x = the zombie's own left, y = up,
# z = forward. Upper arm "el" angles: 0 = hanging, pi/2 = straight forward, pi = overhead.

static func _limb_dir(side: float, out: float, el: float) -> Vector3:
	return Vector3(side * out, -cos(el), sin(el))


func _pose_rig(delta: float) -> void:
	var r := _rig
	var dead := state_id == State.DEAD
	var flinch := sin(_flinch / FLINCH_TIME * PI) if _flinch > 0.0 else 0.0
	# ---- body pivot: lying flat for crawlers / knocked down, toppling when dead
	var flat_t := maxf(_crawl_t, _down_t)
	if dead and _crawl_t < 0.5:
		_death_pose()
	else:
		_body.rotation = Vector3(-PI * 0.5 * flat_t, 0.0, 0.0)
		_body.position = Vector3(0.0, 0.13 * _body_dims.z * flat_t, _crawl_shift * flat_t)
		if _gait == GAIT_SQUIRM and not dead:
			_body.rotation.z = sin(_gait_phase * 2.0) * 0.25
	if not dead and flat_t <= 0.5 and _anim_player != null:
		# upright: the pack's own clips (walk / reach / drag / attack / idle), hit reaction on the body pivot
		if _proc_t >= 0.0:
			_proc_t = -1.0
			_clip = ""   # restart the clip with a blend when the zombie gets back up
		_animate(delta)
		if flinch > 0.0:
			_apply_flinch()
		return
	# lying flat or dying: procedural pose on the same skeleton, blended in from the last clip pose
	if _proc_t < 0.0:
		_proc_t = 0.0
		_stance = -1
		_lock_w = [0.0, 0.0]
		_pose_snap.clear()
		for i in range(_skel.get_bone_count()):
			_pose_snap.append(_skel.get_bone_pose_rotation(i))
	_proc_t += delta
	_skel.reset_bone_poses()
	r.begin_pose()
	if dead:
		_pose_dead(r, flat_t)
		if _jolt > 0.0:
			_apply_corpse_jolt()
	else:
		_pose_flat(r, flinch)
	var w := clampf(_proc_t / PROC_BLEND, 0.0, 1.0)
	if w < 1.0 and _pose_snap.size() == _skel.get_bone_count():
		for i in range(_skel.get_bone_count()):
			_skel.set_bone_pose_rotation(i, (_pose_snap[i] as Quaternion).slerp(_skel.get_bone_pose_rotation(i), w))


## Lying flat (pivot pitched forward 90 deg): crawling on the arms, squirming, or knocked down.
## In the character frame now: +y = world forward, +z = world down, -z = world up.
func _pose_flat(r: Rig, flinch: float) -> void:
	var gp := _gait_phase
	var moving := _anim_speed > 0.12
	var squirm := _gait == GAIT_SQUIRM
	var getting_up := not _crawling and _down_t > 0.0 and not downed
	r.hips_offset(Vector3.ZERO)
	r.turn(r.b("Spine"), Quaternion(Vector3.UP, (0.3 if squirm else 0.13) * sin(gp * 2.0)) * Quaternion(Vector3.RIGHT, -0.08 - 0.15 * flinch))
	r.turn(r.b("Chest"), Quaternion(Vector3.RIGHT, -0.12 if not getting_up else -0.35))
	var strike := sin((0.6 - _attack_anim) / 0.6 * PI) if _attack_anim > 0.0 else 0.0
	# head up, looking ahead along the ground; snaps forward on a bite
	r.turn(r.b("Neck"), Quaternion(Vector3.RIGHT, -0.55 + 0.3 * strike - 0.2 * _wind_pose))
	r.turn(r.b("Head"), Quaternion(Vector3.RIGHT, -0.45 + 0.25 * strike) * Quaternion(Vector3.BACK, 0.15 * sin(gp)))
	for i in range(2):
		var side := 1.0 if i == 0 else -1.0
		var arm := r.b("LeftArm" if i == 0 else "RightArm")
		var fore := r.b("LeftForeArm" if i == 0 else "RightForeArm")
		var hand := r.b("LeftHand" if i == 0 else "RightHand")
		var lost := _side_arm_lost(i == 0)
		var c := gp * 2.0 + (0.0 if i == 0 else PI)
		var v := 0.5 + 0.5 * sin(c) if moving else 0.75   # 1 = reaching far ahead, 0 = pulled in
		# army crawl, shoulders ~0.2 m off the ground: reach far ahead with the hand on the
		# ground, then pull with the elbow cocked up and out and the forearm planted
		var reach_d := Vector3(side * 0.35, 0.92, 0.12)
		var pull_d := Vector3(side * 0.85, -0.1, -0.3)
		var d := pull_d.lerp(reach_d, v).normalized()
		var fd := Vector3(side * 0.15, 0.75, 0.55).lerp(Vector3(side * 0.08, 0.95, 0.28), v).normalized()
		if getting_up or (downed and not _crawling):
			d = Vector3(side * 0.75, 0.1, 0.25)            # elbows out, palms under the shoulders
			fd = Vector3(side * 0.15, 0.35, 0.6)
		if not _bite and (_wind_pose > 0.0 or strike > 0.0) and lost == 0:
			d = d.lerp(Vector3(side * 0.2, 1.0, -0.35), _wind_pose).lerp(Vector3(side * 0.15, 1.0, 0.18), strike)
			fd = d
		if lost == 1:
			d = Vector3(side * 0.6, 0.3 * v, 0.55)
		r.aim(arm, d)
		r.aim(fore, fd)
		r.aim(hand, fd + Vector3(0.0, 0.4, 0.05))
	for i in range(2):
		var side := 1.0 if i == 0 else -1.0
		var wob := 0.08 * sin(gp * 2.0 + i * PI)
		# legs (or thigh stumps) trail flat behind on the ground, toes dug in
		r.aim(r.b("LeftUpLeg" if i == 0 else "RightUpLeg"), Vector3(side * (0.12 + wob), -1.0, 0.06))
		r.aim(r.b("LeftLeg" if i == 0 else "RightLeg"), Vector3(side * 0.1, -1.0, 0.1 if not getting_up else -0.15))
		r.aim(r.b("LeftFoot" if i == 0 else "RightFoot"), Vector3(side * 0.1, -0.6, 0.8))


## Dead: knees buckle, the body topples (driven by _death_pose on the pivot), limbs go slack.
## A headless body first staggers upright with its arms jerking up.
func _pose_dead(r: Rig, flat_t: float) -> void:
	var k := _fall
	var buckle := clampf(k * 2.5, 0.0, 1.0)
	var topple := clampf((k - 0.25) / 0.75, 0.0, 1.0)
	var side := 1.0 if variant_seed % 2 == 0 else -1.0
	r.hips_offset(Vector3.ZERO)
	if flat_t > 0.5:
		# a crawler just goes limp where it lies
		r.turn(r.b("Neck"), Quaternion(Vector3.RIGHT, 0.2 * k))
		for i in range(2):
			var s := 1.0 if i == 0 else -1.0
			r.aim(r.b("LeftArm" if i == 0 else "RightArm"), Vector3(s * 0.8, 0.3, 0.2))
			r.aim(r.b("LeftForeArm" if i == 0 else "RightForeArm"), Vector3(s * 0.6, 0.6, 0.25))
		return
	var stagger := clampf(_headless_t / 0.7, 0.0, 1.0) * (1.0 - k) if (severed & PART_HEAD) != 0 else 0.0
	# folding legs lift the feet: drop the hips by as much so the feet stay on the ground
	var fold_a := buckle * 0.9 * (1.0 - topple) + 0.1
	var fold_k := buckle * 1.3 * (1.0 - topple)
	r.hips_offset(Vector3(0.0, -0.27 * (2.0 - cos(fold_a) - cos(fold_a - fold_k)), 0.0))
	r.turn(r.b("Spine"), Quaternion(Vector3.RIGHT, 0.2 * buckle * (1.0 - topple) - 0.25 * stagger) * Quaternion(Vector3.BACK, side * 0.2 * topple + 0.15 * sin(_headless_t * 18.0) * stagger))
	r.turn(r.b("Neck"), Quaternion(Vector3.RIGHT, 0.6 * topple))
	r.turn(r.b("Head"), Quaternion(Vector3.BACK, side * 0.45 * topple))
	for i in range(2):
		var s := 1.0 if i == 0 else -1.0
		var a := buckle * 0.9 * (1.0 - topple) + 0.1
		r.aim(r.b("LeftUpLeg" if i == 0 else "RightUpLeg"), _limb_dir(s, 0.1 + 0.15 * topple, a + s * side * 0.15 * topple))
		r.aim(r.b("LeftLeg" if i == 0 else "RightLeg"), _limb_dir(s, 0.08, a - buckle * 1.3 * (1.0 - topple)))
		var el := lerpf(0.3, 1.4, topple) + 2.2 * stagger + 0.3 * sin(_headless_t * 14.0 + i) * stagger
		r.aim(r.b("LeftArm" if i == 0 else "RightArm"), _limb_dir(s, 0.3 + 0.7 * topple, el))
		r.aim(r.b("LeftForeArm" if i == 0 else "RightForeArm"), _limb_dir(s, 0.3 + 0.6 * topple, el + 0.3))


## Corpse hit: on top of the lying pose, the spine jerks and the limb (or neck) that was hit kicks, decaying over
## JOLT_TIME. Bone-local twists: any axis reads as a twitch.
func _apply_corpse_jolt() -> void:
	var e := sin(clampf(_jolt_t / JOLT_TIME, 0.0, 1.0) * PI) * _jolt
	var h := (_jolt_seed * 2654435761) & 0xffff
	var sx := 1.0 if (h & 1) == 0 else -1.0
	var sz := 1.0 if (h & 2) == 0 else -1.0
	var sp := _rig.b("Spine")
	if sp >= 0:
		_skel.set_bone_pose_rotation(sp, _skel.get_bone_pose_rotation(sp) * Quaternion(Vector3(1.0, 0.0, 0.4 * sz).normalized(), 0.16 * e * sx))
	var ch := _rig.b("Chest")
	if ch >= 0:
		_skel.set_bone_pose_rotation(ch, _skel.get_bone_pose_rotation(ch) * Quaternion(Vector3.RIGHT, 0.1 * e * sx))
	if _jolt_bone >= 0:
		var ax := Vector3(0.6 * sx, 0.25, 0.75 * sz).normalized()
		_skel.set_bone_pose_rotation(_jolt_bone, _skel.get_bone_pose_rotation(_jolt_bone) * Quaternion(ax, 0.55 * e))
	# the body bounces a touch off the ground and slews along the shot
	if _crawl_t < 0.5:   # _death_pose re-sets the pivot every frame (a dead crawler's is left alone)
		var ld := global_transform.basis.inverse() * _jolt_dir
		_body.position += Vector3(ld.x * 0.03, 0.035, ld.z * 0.03) * e


## Hit reaction: the whole body snaps back and twists to one side (on top of the clip).
func _apply_flinch() -> void:
	var f := sin(_flinch / FLINCH_TIME * PI)
	var weight := 0.5 if _heavy() else 1.0
	_body.rotation.x += 0.22 * f * weight
	_body.rotation.z += 0.1 * f * _flinch_side * weight
	_body.rotation.y += 0.15 * f * _flinch_side * weight


## Death: the body topples (forward or backward by variant) about the feet while the
## knees buckle (rig poses in _pose_dead). No sound.
func _death_pose() -> void:
	var k := _fall
	var buckle := clampf(k * 2.5, 0.0, 1.0)
	var topple := clampf((k - 0.25) / 0.75, 0.0, 1.0)
	topple = topple * topple * (3.0 - 2.0 * topple)
	var side := 1.0 if variant_seed % 2 == 0 else -1.0
	var dir := 1.0 if variant_seed % 3 == 0 else -1.0   # +1 falls backwards
	if (severed & PART_TORSO) != 0:
		dir = -1.0
	_body.rotation.x = dir * topple * PI * 0.5
	_body.rotation.z = side * topple * 0.2
	_body.position = Vector3(0.0, 0.1 * topple, 0.0)   # rig knees buckle in _pose_dead (hips drop there)
	_head.rotation.x = lerpf(0.25, dir * 0.8, topple)
	_head.rotation.z = side * 0.45 * topple
	if _arms.size() == 2:
		for i in range(2):
			var s := 1.0 if i == 0 else -1.0
			_arms[i].rotation.x = -0.2 + dir * 0.4 * topple
			_arms[i].rotation.z = s * (0.15 + 0.9 * topple)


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

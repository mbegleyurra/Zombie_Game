class_name Bullet
extends Node3D
## A real traveling bullet. Replaces the old instant hitscan: the round flies from the muzzle along
## its ballistic arc (muzzle velocity, gravity drop) one physics step at a time, so it has travel time.
## Each step sweeps a short ray segment from the last position to the new one, which keeps 900 m/s
## rounds from tunnelling through thin targets.
## The visible tracer is drawn separately, every RENDER frame (_process) from the analytic arc at the
## elapsed flight time, so it is smooth and its first frame always starts at the barrel: the first drawn
## streak runs from the muzzle to wherever the round is by then, later ones are a fading tail behind the
## head. A remote / third-person copy can start its tracer at a different gun (set_visual_start); that
## offset fades out over the first VIS_CONVERGE metres so the tracer joins the true flight line.
## Every peer can fly one: only the shooter's own bullets (damaging = true) deal damage, through
## WeaponController.apply_bullet_hit; remote copies are visual only. Add it to the scene root, not to
## a MultiplayerSpawner container (same rule as SkeletonBolt).

const WORLD_MASK := 1
const PLAYER_MASK := 2
const ZOMBIE_MASK := 4
const STREAK_MAX := 7.0          ## longest tracer tail after the first frame, metres
const STREAK_MIN := 0.6          ## shortest tail (slow rounds still read as a streak)
const STREAK_WIDTH := 0.02       ## tracer width near the gun, metres
const STREAK_PX := 0.0035        ## extra width per metre from the camera so a far tracer stays ~2 px wide
const CHORD_TOL := 0.00003      ## max angle (rad) a swept chord may cut under the true arc
const VIS_CONVERGE := 10.0       ## metres over which a set_visual_start offset blends into the true path
const BLOOD := Color(0.55, 0.05, 0.05)
const DUST := Color(0.6, 0.58, 0.5)

static var _streak_mat: StandardMaterial3D
static var tracers_enabled: bool = true   ## tests / settings may switch the visible tracer off
static var _impact_mats: Dictionary = {}
static var log_impacts: bool = false     ## tests: record every impact point in impact_log
static var impact_log: PackedVector3Array = PackedVector3Array()
const ImpactFx := preload("res://scripts/weapons/impact_fx.gd")

var damaging: bool = false
var wd: WeaponData                  ## damage, falloff, penetration source; null for visual-only copies
var controller: WeaponController    ## who gets hit_confirmed; may be freed mid-flight
var shot: Dictionary = {}           ## shared by the pellets of one trigger pull (one hit marker per target)
var mask: int = WORLD_MASK | ZOMBIE_MASK
var exclude: Array[RID] = []

var _origin: Vector3
var _v0: Vector3
var _gravity: float = 9.81
var _max_range: float = 300.0
var _t: float = 0.0
var _travelled: float = 0.0
var _damage: float = 0.0
var _pen_left: int = 0
var _life: float = 3.0
var _streak: MeshInstance3D
var _imesh: ImmediateMesh
var _vis_t: float = 0.0             ## flight time the tracer has been drawn up to (render clock)
var _vis_off: Vector3 = Vector3.ZERO
var _end_t: float = -1.0            ## flight time of the final impact (physics found it), -1 while flying
var _drawn: int = 0                 ## tracer frames drawn so far
var _follow: Node3D                 ## the gun muzzle the tracer leaves from (tracks recoil for the first frames)
var _done: bool = false             ## the impact frame has been drawn; free on the next frame
var _speed: float = 1.0


## Creates a bullet and parents it under the current scene (or the tree root in tests).
## `velocity` already contains aim, spread and the gravity-drop compensation (WeaponController.ballistic_velocity).
static func launch(ctx: Node, origin: Vector3, velocity: Vector3, gravity: float, max_range: float) -> Bullet:
	var b := Bullet.new()
	b._origin = origin
	b._v0 = velocity
	b._gravity = gravity
	b._max_range = max_range
	b._life = clampf(max_range / maxf(velocity.length(), 1.0) * 1.5 + 0.25, 0.3, 5.0)
	b._speed = maxf(velocity.length(), 1.0)
	var tree := ctx.get_tree()
	var parent: Node = tree.current_scene if tree.current_scene != null else tree.root
	parent.add_child(b)
	b.global_position = origin
	return b


## Arms the bullet with the weapon's damage model; without this it is a harmless visual copy.
func arm(p_wd: WeaponData, p_controller: WeaponController, p_shot: Dictionary, p_exclude: Array[RID], pvp: bool) -> void:
	damaging = true
	wd = p_wd
	controller = p_controller
	shot = p_shot
	exclude = p_exclude.duplicate()
	if pvp:
		mask |= PLAYER_MASK
	_damage = wd.damage
	_pen_left = wd.max_penetrations


## Starts the visible tracer at `pos` (e.g. a third-person gun's muzzle) instead of the launch origin.
func set_visual_start(pos: Vector3) -> void:
	_vis_off = pos - _origin


## Ties the tracer's start to a live muzzle node: recoil moves the gun (and the view) in the same frame the
## round leaves, so the near end of the streak follows the barrel for the first few frames.
func follow_muzzle(muzzle: Node3D) -> void:
	_follow = muzzle


## Builds the tracer mesh (a camera-facing tapered ribbon rebuilt each render frame).
func _ready() -> void:
	if _streak_mat == null:
		_streak_mat = StandardMaterial3D.new()
		_streak_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_streak_mat.vertex_color_use_as_albedo = true
		_streak_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_streak_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_imesh = ImmediateMesh.new()
	_streak = MeshInstance3D.new()
	_streak.mesh = _imesh
	_streak.material_override = _streak_mat
	_streak.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_streak.top_level = true            # drawn in world space; the node itself tracks the physics position
	_streak.visible = false
	add_child(_streak)
	_streak.global_transform = Transform3D.IDENTITY


## Position on the arc at flight time t (analytic, so step size never changes where it lands).
func _pos_at(t: float) -> Vector3:
	return _origin + _v0 * t + Vector3.DOWN * 0.5 * _gravity * t * t


## Advances one physics step: sweep the arc, resolve hits (with penetration), move.
## The step is swept as a few straight chords: one chord per step would cut under the curved arc by up to
## g*dt/(2v) radians (0.2 mrad for a pistol), enough to put close impacts off the crosshair point.
func _physics_process(delta: float) -> void:
	_life -= delta
	if _life <= 0.0 or _travelled >= _max_range:
		_finish(_t)
		return
	var n := clampi(ceili(_gravity * delta / (2.0 * _speed * CHORD_TOL)), 1, 8)
	var t0 := _t
	var a := global_position
	for k in range(n):
		var ta := t0 + delta * float(k) / float(n)
		var tb := t0 + delta * float(k + 1) / float(n)
		var b := _pos_at(tb)
		if _sweep(a, b, ta, tb):
			return
		a = b
	_t = t0 + delta
	global_position = a


## Sweeps one chord of the arc (flight times ta..tb). Returns true when the round stopped on it.
func _sweep(p0: Vector3, p1: Vector3, ta: float, tb: float) -> bool:
	var space := get_world_3d().direct_space_state
	var from := p0
	# a chord can cross several bodies when the round penetrates, so keep sweeping the rest of it
	for _i in range(8):
		var q := PhysicsRayQueryParameters3D.create(from, p1, mask, exclude)
		var res := space.intersect_ray(q)
		if res.is_empty():
			break
		var hit_pos: Vector3 = res["position"]
		_travelled += from.distance_to(hit_pos)
		var col: Object = res["collider"]
		var hit_n: Vector3 = res.get("normal", Vector3.ZERO)
		if col != null and col.has_method("request_damage"):
			_impact(self, hit_pos, BLOOD, hit_n, false)
			if damaging:
				_t = ta
				_hit_body(col, hit_pos)
			if col is CollisionObject3D:
				exclude.append((col as CollisionObject3D).get_rid())
			# an outstretched arm (limb hitbox) and the body behind it are one zombie: the second wound does not
			# use up a penetration or the round's energy (the pack's zombies reach forward at head height)
			var owner_id := _owner_id(col)
			if damaging and _owners.has(owner_id):
				from = hit_pos
				continue
			_owners.append(owner_id)
			if not damaging or _pen_left <= 0:
				_end_at(p0, p1, ta, tb, hit_pos)
				return true
			_pen_left -= 1
			_damage *= wd.penetration
			from = hit_pos
			continue
		_impact(self, hit_pos, DUST, hit_n, true, col)
		_end_at(p0, p1, ta, tb, hit_pos)
		return true
	_travelled += from.distance_to(p1)
	return false


var _owners: Array[int] = []   ## instance ids of the bodies (zombie = capsule + limb hitboxes) this round went through


static func _owner_id(col: Object) -> int:
	var z = col.get("zombie") if col is StaticBody3D else null
	if z != null and is_instance_valid(z):
		return (z as Object).get_instance_id()
	return col.get_instance_id()


## Damage for one body: falloff by distance flown, headshot multiplier, then the shooter's hit path.
func _hit_body(col: Object, hit_pos: Vector3) -> void:
	var d := _damage * WeaponController._falloff(wd, _travelled)
	var head := col.has_method("is_head_hit") and bool(col.call("is_head_hit", hit_pos))
	if head:
		d *= wd.headshot_mult
	var dir := (_v0 + Vector3.DOWN * _gravity * _t).normalized()
	if is_instance_valid(controller):
		controller.apply_bullet_hit(col, d, head, hit_pos, dir, shot)


## Impact: stop simulating; the tracer keeps flying (render clock) until it reaches the hit point.
func _end_at(p0: Vector3, p1: Vector3, ta: float, tb: float, hit_pos: Vector3) -> void:
	var seg := p0.distance_to(p1)
	var k := p0.distance_to(hit_pos) / seg if seg > 0.0001 else 1.0
	global_position = hit_pos
	_finish(lerpf(ta, tb, clampf(k, 0.0, 1.0)))


func _finish(t_end: float) -> void:
	_end_t = t_end
	set_physics_process(false)
	if not tracers_enabled or not is_inside_tree() or DisplayServer.get_name() == "headless":
		queue_free()


## Where the tracer is drawn at flight time t: the true arc plus the fading visual start offset.
func _vis_pos(t: float) -> Vector3:
	var p := _pos_at(t)
	if _vis_off != Vector3.ZERO:
		p += _vis_off * clampf(1.0 - _speed * t / VIS_CONVERGE, 0.0, 1.0)
	return p


## Render-frame tracer: the head advances by real elapsed time (never more than one physics step ahead of
## the swept path, never past the impact); the first frame's streak starts at the muzzle.
func _process(delta: float) -> void:
	if _done or _vis_t > 6.0:
		queue_free()
		return
	if not tracers_enabled:
		_streak.visible = false
		if _end_t >= 0.0:
			queue_free()
		return
	if _drawn < 4 and _follow != null:
		if is_instance_valid(_follow) and _follow.is_inside_tree():
			_vis_off = _follow.global_position - _origin
		else:
			_follow = null
	var prev_t := _vis_t
	_vis_t += delta
	var limit := _end_t if _end_t >= 0.0 else _t + 1.0 / float(Engine.physics_ticks_per_second)
	var head_t := minf(_vis_t, limit)
	var head := _vis_pos(head_t)
	var tail: Vector3
	if _drawn == 0:
		tail = _vis_pos(0.0)          # first frame: from the barrel itself
	else:
		var tail_len := clampf((head_t - prev_t) * _speed, STREAK_MIN, STREAK_MAX)
		var tail_t := maxf(head_t - tail_len / _speed, 0.0)
		tail = _vis_pos(tail_t)
	_draw_ribbon(tail, head)
	_drawn += 1
	if _end_t >= 0.0 and _vis_t >= _end_t:
		_done = true   # the streak now reaches the impact; this frame shows it, the next one frees the node


## A flat ribbon from tail to head facing the camera: bright hot head, fading to nothing at the tail.
func _draw_ribbon(tail: Vector3, head: Vector3) -> void:
	_imesh.clear_surfaces()
	var seg := head - tail
	if seg.length() < 0.02:
		_streak.visible = false
		return
	var cam := get_viewport().get_camera_3d()
	var eye := cam.global_position if cam != null else head + Vector3.UP
	var dir := seg.normalized()
	var w_head := STREAK_WIDTH + eye.distance_to(head) * STREAK_PX
	var w_tail := STREAK_WIDTH * 0.8 + eye.distance_to(tail) * STREAK_PX * 0.5
	var mid := tail.lerp(head, 0.35)
	var w_mid := lerpf(w_tail, w_head, 0.35)
	var hot := Color(1.0, 0.97, 0.72, 1.0)
	var warm := Color(1.0, 0.85, 0.45, 0.9)
	var cold := Color(1.0, 0.6, 0.2, 0.35)
	_imesh.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP)
	for k in range(3):
		var p: Vector3 = [tail, mid, head][k]
		var w: float = [w_tail, w_mid, w_head][k]
		var c: Color = [cold, warm, hot][k]
		var side := dir.cross(eye - p)
		if side.length_squared() < 1e-8:
			side = dir.cross(Vector3.UP if absf(dir.y) < 0.99 else Vector3.RIGHT)
		side = side.normalized() * w * 0.5
		_imesh.surface_set_color(c)
		_imesh.surface_add_vertex(p - side)
		_imesh.surface_set_color(c)
		_imesh.surface_add_vertex(p + side)
	_imesh.surface_end()
	_streak.visible = true


## Impact effects where a bullet struck (static so visual-only copies use it too): a small world-sized bullet hole, dust
## puff, chips and sparks on world surfaces, a blood mist on bodies; no screen-space hit marker (scripts/weapons/impact_fx.gd).
static func _impact(ctx: Node, pos: Vector3, color: Color, normal: Vector3 = Vector3.ZERO, world_surface: bool = false, attach: Object = null) -> void:
	if log_impacts:
		impact_log.append(pos)
	if DisplayServer.get_name() == "headless":
		return
	ImpactFx.spawn(ctx, pos, normal, color, world_surface, attach)

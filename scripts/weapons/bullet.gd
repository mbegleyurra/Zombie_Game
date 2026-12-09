class_name Bullet
extends Node3D
## A real traveling bullet. Replaces the old instant hitscan: the round flies from the muzzle along
## its ballistic arc (muzzle velocity, gravity drop) one physics step at a time, so it has travel time
## and a visible streak. Each step sweeps a short ray segment from the last position to the new one,
## which keeps 900 m/s rounds from tunnelling through thin targets.
## Every peer can fly one: only the shooter's own bullets (damaging = true) deal damage, through
## WeaponController.apply_bullet_hit; remote copies are visual only. Add it to the scene root, not to
## a MultiplayerSpawner container (same rule as SkeletonBolt).

const WORLD_MASK := 1
const PLAYER_MASK := 2
const ZOMBIE_MASK := 4
const STREAK_MAX := 6.0          ## longest visible streak, metres
const STREAK_WIDTH := 0.02
const BLOOD := Color(0.55, 0.05, 0.05)
const DUST := Color(0.6, 0.58, 0.5)

static var _streak_mat: StandardMaterial3D
static var _impact_mats: Dictionary = {}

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


## Creates a bullet and parents it under the current scene (or the tree root in tests).
## `velocity` already contains aim, spread and the zeroing lift.
static func launch(ctx: Node, origin: Vector3, velocity: Vector3, gravity: float, max_range: float) -> Bullet:
	var b := Bullet.new()
	b._origin = origin
	b._v0 = velocity
	b._gravity = gravity
	b._max_range = max_range
	b._life = clampf(max_range / maxf(velocity.length(), 1.0) * 1.5 + 0.25, 0.3, 5.0)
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


## Builds the streak mesh; it is stretched along the flight path every step.
func _ready() -> void:
	if _streak_mat == null:
		_streak_mat = StandardMaterial3D.new()
		_streak_mat.albedo_color = Color(1.0, 0.9, 0.55)
		_streak_mat.emission_enabled = true
		_streak_mat.emission = Color(1.0, 0.8, 0.4)
		_streak_mat.emission_energy_multiplier = 3.0
		_streak_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_streak = MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(STREAK_WIDTH, STREAK_WIDTH, 1.0)
	_streak.mesh = bm
	_streak.material_override = _streak_mat
	_streak.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_streak.visible = false
	add_child(_streak)


## Position on the arc at flight time t (analytic, so step size never changes where it lands).
func _pos_at(t: float) -> Vector3:
	return _origin + _v0 * t + Vector3.DOWN * 0.5 * _gravity * t * t


## Advances one physics step: sweep the segment, resolve hits (with penetration), move, redraw the streak.
func _physics_process(delta: float) -> void:
	_life -= delta
	if _life <= 0.0 or _travelled >= _max_range:
		queue_free()
		return
	var p0 := global_position
	var t1 := _t + delta
	var p1 := _pos_at(t1)
	var space := get_world_3d().direct_space_state
	var from := p0
	# a step can cross several bodies when the round penetrates, so keep sweeping the rest of it
	for _i in range(8):
		var q := PhysicsRayQueryParameters3D.create(from, p1, mask, exclude)
		var res := space.intersect_ray(q)
		if res.is_empty():
			break
		var hit_pos: Vector3 = res["position"]
		_travelled += from.distance_to(hit_pos)
		var col: Object = res["collider"]
		if col != null and col.has_method("request_damage"):
			_impact(self, hit_pos, BLOOD)
			if damaging:
				_hit_body(col, hit_pos)
			if col is CollisionObject3D:
				exclude.append((col as CollisionObject3D).get_rid())
			if not damaging or _pen_left <= 0:
				_end_at(p0, hit_pos)
				return
			_pen_left -= 1
			_damage *= wd.penetration
			from = hit_pos
			continue
		_impact(self, hit_pos, DUST)
		_end_at(p0, hit_pos)
		return
	_travelled += from.distance_to(p1)
	_t = t1
	global_position = p1
	_draw_streak(p0, p1)


## Damage for one body: falloff by distance flown, headshot multiplier, then the shooter's hit path.
func _hit_body(col: Object, hit_pos: Vector3) -> void:
	var d := _damage * WeaponController._falloff(wd, _travelled)
	var head := col.has_method("is_head_hit") and bool(col.call("is_head_hit", hit_pos))
	if head:
		d *= wd.headshot_mult
	var dir := (_v0 + Vector3.DOWN * _gravity * _t).normalized()
	if is_instance_valid(controller):
		controller.apply_bullet_hit(col, d, head, hit_pos, dir, shot)


## Last frame: show the streak up to the impact, then remove the bullet.
func _end_at(p0: Vector3, hit_pos: Vector3) -> void:
	global_position = hit_pos
	_draw_streak(p0, hit_pos)
	set_physics_process(false)
	get_tree().create_timer(0.03).timeout.connect(queue_free)


## Stretches the streak over the segment just flown, never reaching back behind the muzzle.
func _draw_streak(p0: Vector3, p1: Vector3) -> void:
	var seg := p1 - p0
	var length := minf(minf(seg.length(), STREAK_MAX), _origin.distance_to(p1))
	if length < 0.05:
		_streak.visible = false
		return
	var dir := seg.normalized()
	_streak.visible = true
	var centre := p1 - dir * length * 0.5
	var up := Vector3.UP if absf(dir.dot(Vector3.UP)) < 0.99 else Vector3.RIGHT
	_streak.global_transform = Transform3D(Basis.looking_at(dir, up) * Basis.from_scale(Vector3(1.0, 1.0, length)), centre)


## Small blood or dust puff where a bullet struck; static so visual-only copies can use it too.
static func _impact(ctx: Node, pos: Vector3, color: Color) -> void:
	var tree := ctx.get_tree()
	var scene: Node = tree.current_scene if tree.current_scene != null else tree.root
	var key := color.to_html()
	var mat: StandardMaterial3D = _impact_mats.get(key)
	if mat == null:
		mat = StandardMaterial3D.new()
		mat.albedo_color = color
		_impact_mats[key] = mat
	var mi := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 0.05
	sm.height = 0.1
	sm.radial_segments = 6
	sm.rings = 3
	mi.mesh = sm
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	scene.add_child(mi)
	mi.global_position = pos
	tree.create_timer(0.5).timeout.connect(mi.queue_free)

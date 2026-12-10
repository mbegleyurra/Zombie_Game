extends Node3D
## Bullet impact effects, kept realistic (owner: "I see a black circle with a white outline (miss) or a red outline
## (zombie hit) whenever I shoot. Get rid of that."). There is NO screen-space / fixed-size hit marker any more; every
## effect lives in the world at real size and shrinks with distance like the surface it is on:
##   - world surfaces: a small bullet hole (dark irregular core with a darker chipped surround, no light rim) flat on
##     the struck surface, HOLE_SIZE metres across, lit like the surface; a short dust puff (world-sized billboard that
##     grows and fades) plus a few flying chips and a brief spark flash.
##   - bodies (zombies / players): only a fine red mist puff here; the zombie itself sprays blood particles and leaves
##     floor splats (zombie.gd _hit_fx). Bodies move, so no hole is left on them.
## The Compatibility renderer has no Decal node, so the hole is a quad pushed SURFACE_OFFSET off the surface.
## Holes are parented to the struck body (when given) so they move with a car / door and vanish with a destroyed piece.
## API: ImpactFx.spawn(ctx, pos, normal, color, world_surface, attach = null)

const HOLE_LIFE := 30.0
const MAX_HOLES := 96
const SURFACE_OFFSET := 0.004
const HOLE_SIZE := 0.06          ## metres across including the spalled surround (the dark core is ~1.5 cm, like a rifle
                                 ## round through plaster / concrete)
const DUST_LIFE := 0.9
const DUST_START := 0.1          ## world-size puff diameter at the impact, metres
const DUST_END := 0.55           ## diameter it grows to before fading out
const MIST_LIFE := 0.45
const MIST_START := 0.08
const MIST_END := 0.35

static var _hole_tex: Texture2D
static var _soft_tex: Texture2D
static var _chip_mesh: Mesh
static var _spark_mat: StandardMaterial3D

var _items: Array = []   ## [{node, mat, t, life, a0, s0, s1}]
var _holes: Array = []


static func manager(ctx: Node) -> Node3D:
	var tree := ctx.get_tree()
	var scene: Node = tree.current_scene if tree.current_scene != null else tree.root
	var m := scene.get_node_or_null("ImpactFx") as Node3D
	if m == null:
		m = (load("res://scripts/weapons/impact_fx.gd") as GDScript).new()
		m.name = "ImpactFx"
		scene.add_child(m)
	return m


static func spawn(ctx: Node, pos: Vector3, normal: Vector3, color: Color, world_surface: bool, attach: Object = null) -> void:
	if ctx == null or not ctx.is_inside_tree():
		return
	var m := manager(ctx)
	m.call("_spawn", pos, normal, color, world_surface, attach)


func _spawn(pos: Vector3, normal: Vector3, color: Color, world_surface: bool, attach: Object = null) -> void:
	var n := normal.normalized() if normal.length_squared() > 1e-6 else Vector3.ZERO
	if world_surface:
		if n != Vector3.ZERO:
			_hole(pos, n, attach as Node3D if attach is Node3D and is_instance_valid(attach) else null)
		var dust := color.lerp(Color(0.78, 0.74, 0.66), 0.35)
		_puff(pos + n * 0.03, DUST_START, DUST_END, Color(dust.r, dust.g, dust.b, 0.75), DUST_LIFE)
		_chips(pos + n * 0.01, n, dust.darkened(0.3))
		_sparks(pos + n * 0.01, n)
	else:
		_puff(pos + n * 0.02, MIST_START, MIST_END, Color(0.45, 0.03, 0.03, 0.55), MIST_LIFE)


## Bullet hole flat on the surface (perspective-correct world quad, shaded like the wall).
func _hole(pos: Vector3, n: Vector3, attach: Node3D = null) -> void:
	var hole := MeshInstance3D.new()
	hole.name = "BulletHole"
	hole.set_meta("bullet_hole", true)   # sibling names get uniquified, so tests find holes by this meta
	var q := QuadMesh.new()
	q.size = Vector2.ONE * HOLE_SIZE
	hole.mesh = q
	var hm := StandardMaterial3D.new()
	hm.albedo_texture = _hole_texture()
	hm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	hm.albedo_color = Color(1, 1, 1, 1)
	hm.roughness = 1.0
	hm.render_priority = 2
	hole.material_override = hm
	hole.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if attach != null and attach.is_inside_tree():
		attach.add_child(hole)
	else:
		add_child(hole)
	var up := Vector3.UP if absf(n.y) < 0.95 else Vector3.FORWARD
	# QuadMesh faces +Z: point +Z along the surface normal, random spin so holes do not all look alike
	var b := Basis.looking_at(-n, up).rotated(n, randf() * TAU)
	var sc := randf_range(0.85, 1.15)
	hole.global_transform = Transform3D(b.scaled(Vector3.ONE * sc), pos + n * SURFACE_OFFSET)
	_track(hole, hm, HOLE_LIFE, 1.0, 1.0, 1.0)
	_holes.append(hole)
	while _holes.size() > MAX_HOLES:
		var old = _holes.pop_front()   # untyped: the hole may already be gone with the body it was on
		if is_instance_valid(old):
			(old as Node).queue_free()


## Soft camera-facing puff at real world size (NOT fixed_size): grows from s0 to s1 metres while fading.
func _puff(pos: Vector3, s0: float, s1: float, col: Color, life: float) -> void:
	var mi := MeshInstance3D.new()
	mi.name = "Puff"
	var q := QuadMesh.new()
	q.size = Vector2.ONE
	mi.mesh = q
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	m.billboard_keep_scale = true   # the node scale is the puff's size in metres (billboards drop it by default)
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.albedo_texture = _soft_texture()
	m.albedo_color = col
	m.render_priority = 3
	mi.material_override = m
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	mi.global_position = pos
	mi.scale = Vector3.ONE * s0
	_track(mi, m, life, col.a, s0, s1)


## A handful of tiny surface chips thrown out of the hole.
func _chips(pos: Vector3, n: Vector3, col: Color) -> void:
	var ps := _burst("Chips", pos, n, 8, 0.6, 35.0, 1.5, 4.0, 0.5, 1.0)
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.roughness = 1.0
	ps.material_override = m
	get_tree().create_timer(1.0).timeout.connect(ps.queue_free)


## Brief hot sparks (a few unshaded specks, ~0.15 s).
func _sparks(pos: Vector3, n: Vector3) -> void:
	var ps := _burst("Sparks", pos, n, 5, 0.15, 50.0, 4.0, 9.0, 0.3, 0.6)
	if _spark_mat == null:
		_spark_mat = StandardMaterial3D.new()
		_spark_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_spark_mat.albedo_color = Color(1.0, 0.8, 0.4)
	ps.material_override = _spark_mat
	get_tree().create_timer(0.5).timeout.connect(ps.queue_free)


func _burst(nm: String, pos: Vector3, n: Vector3, amount: int, life: float, spread: float, v0: float, v1: float,
		s0: float, s1: float) -> CPUParticles3D:
	var ps := CPUParticles3D.new()
	ps.name = nm
	ps.one_shot = true
	ps.amount = amount
	ps.lifetime = life
	ps.explosiveness = 1.0
	ps.direction = n if n != Vector3.ZERO else Vector3.UP
	ps.spread = spread
	ps.initial_velocity_min = v0
	ps.initial_velocity_max = v1
	ps.gravity = Vector3(0, -9.8, 0)
	ps.scale_amount_min = s0
	ps.scale_amount_max = s1
	ps.mesh = _chip()
	ps.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(ps)
	ps.global_position = pos
	ps.emitting = true
	return ps


static func _chip() -> Mesh:
	if _chip_mesh == null:
		var b := BoxMesh.new()
		b.size = Vector3.ONE * 0.008
		_chip_mesh = b
	return _chip_mesh


func _track(node: Node3D, mat: StandardMaterial3D, life: float, a0: float, s0: float, s1: float) -> void:
	_items.append({"node": node, "mat": mat, "t": 0.0, "life": life, "a0": a0, "s0": s0, "s1": s1})


func _process(delta: float) -> void:
	var keep: Array = []
	for it in _items:
		var nv = it["node"]   # untyped: holes are freed with the body they are on
		if not is_instance_valid(nv):
			_holes.erase(nv)
			continue
		var node := nv as Node3D
		it["t"] = float(it["t"]) + delta
		var k := float(it["t"]) / float(it["life"])
		if k >= 1.0:
			_holes.erase(node)
			node.queue_free()
			continue
		var mat: StandardMaterial3D = it["mat"]
		var c := mat.albedo_color
		var s0 := float(it["s0"])
		var s1 := float(it["s1"])
		if s0 != s1:
			# puff: eases out to full size, fades over its whole life
			node.scale = Vector3.ONE * lerpf(s0, s1, 1.0 - (1.0 - k) * (1.0 - k))
			c.a = float(it["a0"]) * (1.0 - k)
		else:
			# hole: full strength for most of the life, then fade out over the last 30 percent
			c.a = float(it["a0"]) * clampf((1.0 - k) / 0.3, 0.0, 1.0)
		mat.albedo_color = c
		keep.append(it)
	_items = keep


## Bullet hole: near-black irregular core, then a dark chipped / scorched surround that fades into the surface.
## No light rim. 64 px, built once.
static func _hole_texture() -> Texture2D:
	if _hole_tex == null:
		var s := 64
		var img := Image.create(s, s, false, Image.FORMAT_RGBA8)
		var noise := FastNoiseLite.new()
		noise.seed = 7
		noise.frequency = 0.15
		for y in s:
			for x in s:
				var d := Vector2(x - s * 0.5 + 0.5, y - s * 0.5 + 0.5).length() / (s * 0.5)
				var dd := d + noise.get_noise_2d(x, y) * 0.12
				var a := 0.0
				var c := Color(0.02, 0.018, 0.016)
				if dd < 0.22:
					a = 1.0
				elif dd < 0.3:
					a = 1.0
					c = Color(0.06, 0.055, 0.05)
				elif dd < 0.95:
					# spall crater: patchy, darker than the wall, fading out (never lighter than the surface)
					var patch := 0.65 + 0.35 * noise.get_noise_2d(x * 3.0, y * 3.0)
					a = lerpf(0.6, 0.0, (dd - 0.3) / 0.65) * patch
					c = Color(0.12, 0.11, 0.1)
				img.set_pixel(x, y, Color(c.r, c.g, c.b, clampf(a, 0.0, 1.0)))
		_hole_tex = ImageTexture.create_from_image(img)
	return _hole_tex


## Soft round blob (alpha falls off to the edge), tinted by the material colour.
static func _soft_texture() -> Texture2D:
	if _soft_tex == null:
		var s := 32
		var img := Image.create(s, s, false, Image.FORMAT_RGBA8)
		for y in s:
			for x in s:
				var d := Vector2(x - s * 0.5 + 0.5, y - s * 0.5 + 0.5).length() / (s * 0.5)
				img.set_pixel(x, y, Color(1, 1, 1, clampf(1.0 - d, 0.0, 1.0) ** 1.2))
		_soft_tex = ImageTexture.create_from_image(img)
	return _soft_tex

extends Node3D
## Bullet impact marks that stay long enough to SEE where a round landed (owner: "make the impact clearly visible so I
## can see the hit land on the crosshair"):
##   - a bullet hole: a dark, world-sized decal quad flat on the struck surface (lasts HOLE_LIFE s, newest MAX_HOLES kept)
##   - a dust puff: a soft billboard that keeps a fixed size on screen (readable at 60 m), fading over PUFF_LIFE s
##   - a hit marker: a small fixed-size billboard on the exact impact point, a dark dot with a light rim so it reads on
##     any surface (about 8 px at 720p whatever the range), fading over CORE_LIFE s
## Blood hits on bodies get only the puff (bodies move; a hole would float). The Compatibility renderer has no Decal
## node, so the hole is a quad pushed SURFACE_OFFSET off the surface along its normal.
## API: ImpactFx.spawn(ctx, pos, normal, color, world_surface)

const HOLE_LIFE := 30.0
const PUFF_LIFE := 2.5
const CORE_LIFE := 5.0
const MAX_HOLES := 96
const SURFACE_OFFSET := 0.006
const HOLE_SIZE := 0.05          ## metres (bigger than a real 9 mm hole so it reads at game distances)
const PUFF_SCREEN := 0.14        ## fixed-size billboard units (measured: ~0.15 px per 0.001 at 720p): about 20 px
const CORE_SCREEN := 0.07        ## about 10 px: bigger than the crosshair gap, so the mark shows round the centre

static var _hole_tex: Texture2D
static var _soft_tex: Texture2D
static var _mark_tex: Texture2D

var _items: Array = []   ## [{node, mat, t, life, a0}]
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


static func spawn(ctx: Node, pos: Vector3, normal: Vector3, color: Color, world_surface: bool) -> void:
	if ctx == null or not ctx.is_inside_tree():
		return
	var m := manager(ctx)
	m.call("_spawn", pos, normal, color, world_surface)


func _spawn(pos: Vector3, normal: Vector3, color: Color, world_surface: bool) -> void:
	var n := normal.normalized() if normal.length_squared() > 1e-6 else Vector3.ZERO
	if world_surface and n != Vector3.ZERO:
		var hole := MeshInstance3D.new()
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
		add_child(hole)
		var up := Vector3.UP if absf(n.y) < 0.95 else Vector3.FORWARD
		# QuadMesh faces +Z: point +Z along the surface normal, random spin so holes do not all look alike
		var b := Basis.looking_at(-n, up).rotated(n, randf() * TAU)
		hole.global_transform = Transform3D(b, pos + n * SURFACE_OFFSET)
		_track(hole, hm, HOLE_LIFE, 1.0)
		_holes.append(hole)
		while _holes.size() > MAX_HOLES:
			var old: Node = _holes.pop_front()
			if is_instance_valid(old):
				old.queue_free()
	var lift := n * 0.03 if n != Vector3.ZERO else Vector3.ZERO
	var dust := color.lerp(Color(0.95, 0.9, 0.78), 0.5) if world_surface else color
	_billboard(pos + lift, PUFF_SCREEN, Color(dust.r, dust.g, dust.b, 0.7), PUFF_LIFE, 3, _soft_texture())
	_billboard(pos + lift * 0.5, CORE_SCREEN, Color(1, 1, 1, 1) if world_surface else Color(1.0, 0.4, 0.4, 1), CORE_LIFE, 4, _mark_texture())


func _billboard(pos: Vector3, screen_size: float, col: Color, life: float, prio: int, tex: Texture2D) -> void:
	var mi := MeshInstance3D.new()
	var q := QuadMesh.new()
	q.size = Vector2.ONE * screen_size
	mi.mesh = q
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	m.fixed_size = true
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.albedo_texture = tex
	m.albedo_color = col
	m.render_priority = prio
	mi.material_override = m
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	mi.global_position = pos
	_track(mi, m, life, col.a)


func _track(node: Node3D, mat: StandardMaterial3D, life: float, a0: float) -> void:
	_items.append({"node": node, "mat": mat, "t": 0.0, "life": life, "a0": a0})


func _process(delta: float) -> void:
	var keep: Array = []
	for it in _items:
		var node: Node3D = it["node"]
		if not is_instance_valid(node):
			continue
		it["t"] = float(it["t"]) + delta
		var k := float(it["t"]) / float(it["life"])
		if k >= 1.0:
			_holes.erase(node)
			node.queue_free()
			continue
		# full strength for most of the life, then fade out over the last 30 percent
		var mat: StandardMaterial3D = it["mat"]
		var c := mat.albedo_color
		c.a = float(it["a0"]) * clampf((1.0 - k) / 0.3, 0.0, 1.0)
		mat.albedo_color = c
		keep.append(it)
	_items = keep


## Dark hole with a scorched, slightly lighter chipped ring (64 px, built once).
static func _hole_texture() -> Texture2D:
	if _hole_tex == null:
		var s := 64
		var img := Image.create(s, s, false, Image.FORMAT_RGBA8)
		var rng := RandomNumberGenerator.new()
		rng.seed = 7
		for y in s:
			for x in s:
				var d := Vector2(x - s * 0.5 + 0.5, y - s * 0.5 + 0.5).length() / (s * 0.5)
				var a := 0.0
				var c := Color(0.03, 0.03, 0.03)
				if d < 0.32:
					a = 1.0
				elif d < 0.7:
					a = lerpf(0.85, 0.0, (d - 0.32) / 0.38) * (0.8 + rng.randf() * 0.2)
					c = Color(0.12, 0.11, 0.1)
				img.set_pixel(x, y, Color(c.r, c.g, c.b, a))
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
				img.set_pixel(x, y, Color(1, 1, 1, clampf(1.0 - d, 0.0, 1.0) ** 0.6))
		_soft_tex = ImageTexture.create_from_image(img)
	return _soft_tex


## Hit marker: near-black dot with a light rim (readable on dark and light surfaces), soft outer edge.
static func _mark_texture() -> Texture2D:
	if _mark_tex == null:
		var s := 32
		var img := Image.create(s, s, false, Image.FORMAT_RGBA8)
		for y in s:
			for x in s:
				var d := Vector2(x - s * 0.5 + 0.5, y - s * 0.5 + 0.5).length() / (s * 0.5)
				var c := Color(0.04, 0.035, 0.03, 1.0)
				if d > 0.5:
					c = Color(0.95, 0.92, 0.85, 1.0)
				if d > 0.78:
					c.a = clampf((1.0 - d) / 0.22, 0.0, 1.0)
				img.set_pixel(x, y, c)
		_mark_tex = ImageTexture.create_from_image(img)
	return _mark_tex

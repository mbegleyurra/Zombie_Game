extends RefCounted
## Gore visuals shared by every zombie (all static, purely local per peer):
##   * blood decals from baked textures (assets/fx, tools/fx/make_blood_textures.py): floor splatter, directional
##     wall spray behind a hit, a puddle that spreads under a corpse;
##   * hit sprays: a red mist cloud plus streaking droplets that fly aligned to their velocity;
##   * irregular, glossy meat chunks and bone shards; the wet-meat shader that fills every wound and the inside
##     of gibs (inside_material: back faces, pushed in a centimetre) and stump caps (surface_material);
##   * torn stump caps with a marrow-capped bone, pulsing arterial spurts;
##   * the global caps that keep it cheap on the gl_compatibility renderer.
## Loaded with preload() from zombie.gd.

const MAX_DECALS := 64
const DECAL_LIFE := 90.0
const MAX_SPURTS := 10
const MAX_FRAGMENTS := 24     ## flying skin / meat fragments torn off by hits (oldest go first)
const MASK_WORLD := 1
const FX_DIR := "res://assets/fx/"

## Every random choice of the gore effects comes from here, never the global RNG: visuals must not shift the
## gameplay random stream (pellet spread, AI) or depend on how much gore a peer happened to draw.
static var rng := RandomNumberGenerator.new()
static var _decals: Array = []
static var _spurts: Array = []
static var _fragments: Array = []
static var _mats := {}
static var _tex := {}
static var _meshes := {}
static var _shaders := {}


# ------------------------------------------------------------------ materials

static func mat(key: String) -> Material:
	if _mats.has(key):
		return _mats[key]
	var m := StandardMaterial3D.new()
	match key:
		"blood":
			m.albedo_color = Color(0.5, 0.02, 0.02)
			m.roughness = 0.35
			m.metallic_specular = 0.4
		"pool":
			m.albedo_color = Color(0.3, 0.01, 0.01)
			m.roughness = 0.15
			m.metallic_specular = 0.8
		"flesh":
			_mats[key] = surface_material()
			return _mats[key]
		"flesh_dark":
			m.albedo_color = Color(0.2, 0.012, 0.012)
			m.roughness = 0.18
			m.metallic_specular = 0.8
		"bone":
			m.albedo_color = Color(0.88, 0.83, 0.7)
			m.roughness = 0.55
		"marrow":
			m.albedo_color = Color(0.3, 0.04, 0.04)
			m.roughness = 0.3
		"chunk":
			m.albedo_color = Color(0.42, 0.04, 0.035)
			m.roughness = 0.18
			m.metallic_specular = 0.85
		"brain":
			m.albedo_color = Color(0.78, 0.5, 0.5)
			m.roughness = 0.25
			m.metallic_specular = 0.7
		"mist":
			m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
			m.vertex_color_use_as_albedo = true
			m.albedo_texture = tex("blood_mist")
			m.cull_mode = BaseMaterial3D.CULL_DISABLED
		_:
			if key.begins_with("decal:"):
				var dm := ShaderMaterial.new()
				dm.shader = _decal_shader()
				dm.set_shader_parameter("tex", tex(key.substr(6)))
				dm.render_priority = -1
				_mats[key] = dm
				return dm
	_mats[key] = m
	return m


const DECAL_SHADER := """
shader_type spatial;
render_mode blend_mix, cull_disabled, depth_draw_never, diffuse_burley, specular_schlick_ggx;
uniform sampler2D tex : source_color, filter_linear_mipmap, repeat_disable;
// Road tiles, pavements and floors are drawn a few centimetres above the collision the decal is placed on:
// pull every vertex towards the camera along its own view ray (no shift on screen) so the blood lies on top.
uniform float bias = 0.09;
void vertex() {
	vec4 v = MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	float l = length(v.xyz);
	v.xyz *= max(l - bias, 0.02) / max(l, 0.0001);
	POSITION = PROJECTION_MATRIX * v;
}
void fragment() {
	vec4 t = texture(tex, UV);
	ALBEDO = t.rgb;
	ALPHA = t.a;
	ROUGHNESS = 0.18;
	SPECULAR = 0.6;
}
"""


static func _decal_shader() -> Shader:
	if not _shaders.has("decal"):
		var sh := Shader.new()
		sh.code = DECAL_SHADER
		_shaders["decal"] = sh
	return _shaders["decal"]


static func tex(name: String) -> Texture2D:
	if not _tex.has(name):
		var p := FX_DIR + name + ".png"
		_tex[name] = load(p) as Texture2D if ResourceLoader.exists(p) else null
	return _tex[name]


const MEAT_SHADER := """
shader_type spatial;
render_mode %s, diffuse_burley, specular_schlick_ggx;
uniform vec4 meat : source_color = vec4(0.55, 0.06, 0.05, 1.0);
uniform vec4 meat_dark : source_color = vec4(0.2, 0.012, 0.012, 1.0);
uniform vec4 fat : source_color = vec4(0.78, 0.6, 0.48, 1.0);
uniform float inset = %s;
varying vec3 wpos;
float h3(vec3 p) { p = fract(p * 0.3183099 + 0.1); p *= 17.0; return fract(p.x * p.y * p.z * (p.x + p.y + p.z)); }
float n3(vec3 x) {
	vec3 i = floor(x); vec3 f = fract(x); f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(h3(i), h3(i + vec3(1,0,0)), f.x), mix(h3(i + vec3(0,1,0)), h3(i + vec3(1,1,0)), f.x), f.y),
		mix(mix(h3(i + vec3(0,0,1)), h3(i + vec3(1,0,1)), f.x), mix(h3(i + vec3(0,1,1)), h3(i + vec3(1,1,1)), f.x), f.y), f.z);
}
void vertex() {
	// pattern in model space measured in metres (stable on a moving zombie). No inset on skinned bodies: the scale
	// the shader sees there does not match the skin, and pushing back faces in let them poke through thin parts.
	float m = length(MODEL_MATRIX[0].xyz);
	VERTEX -= NORMAL * inset / max(m, 1e-5);
	wpos = VERTEX * m;
}
void fragment() {
	vec3 p = wpos;
	float n = n3(p * 38.0) * 0.6 + n3(p * 95.0) * 0.4;
	float fib = n3(vec3(p.x * 26.0, p.y * 140.0, p.z * 26.0));
	vec3 c = mix(meat_dark.rgb, meat.rgb, smoothstep(0.2, 0.8, n));
	c = mix(c, fat.rgb, smoothstep(0.8, 0.93, fib) * 0.45);
	// the faces drawn here are usually back faces seen through a hole: light them as facing the viewer
	if (dot(NORMAL, VIEW) < 0.0) {
		NORMAL = -NORMAL;
	}
	ALBEDO = c;
	ROUGHNESS = 0.12 + 0.25 * n;
	SPECULAR = 0.75;
}
"""


## Wet meat seen through holes: back faces only, so a wound in a mesh reads as a cavity of glistening meat and a
## hollow gib shows meat inside. next_pass of the blood overlay (stain_material) on a body / gib material.
static func inside_material() -> ShaderMaterial:
	return _meat_shader("inside", "cull_front", "0.0")


## Wet blood soaked into skin and clothes around wounds: a glossy dark-red overlay drawn over the body with the
## coverage in the vertex alpha (zombie_rig.gd stain()), followed by the meat interior pass. next_pass of a wounded
## body / gib material (shared: everything per zombie lives in its mesh's colours).
static func stain_material() -> StandardMaterial3D:
	if not _mats.has("stain"):
		var m := StandardMaterial3D.new()
		m.albedo_color = Color(0.25, 0.008, 0.008)
		m.vertex_color_use_as_albedo = true
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.roughness = 0.3
		m.metallic_specular = 0.45
		m.next_pass = inside_material()
		_mats["stain"] = m
	return _mats["stain"]


## The same meat on an outward-facing surface (stump caps, chunks).
static func surface_material() -> ShaderMaterial:
	return _meat_shader("surface", "cull_back", "0.0")


static func _meat_shader(key: String, cull: String, inset: String) -> ShaderMaterial:
	if not _shaders.has(key):
		var sh := Shader.new()
		sh.code = MEAT_SHADER % [cull, inset]
		var sm := ShaderMaterial.new()
		sm.shader = sh
		_shaders[key] = sm
	return _shaders[key]


# ------------------------------------------------------------------ meshes

## One flat-shaded triangle whose front faces `outward` (Godot fronts are clockwise: normal = (c - a) x (b - a)).
static func tri_out(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, outward: Vector3) -> void:
	var n := (c - a).cross(b - a)
	if n.dot(outward) < 0.0:
		var t := b
		b = c
		c = t
		n = -n
	n = n.normalized()
	for v in [a, b, c]:
		st.set_normal(n)
		st.add_vertex(v)

## Irregular low-poly lump (a jittered octahedron, flat shaded) of about `r` metres; a few cached variants.
static func lump_mesh(r: float, variant: int = 0, stretch: Vector3 = Vector3.ONE) -> Mesh:
	var key := "lump%d_%.3f_%s" % [variant, r, str(stretch)]
	if _meshes.has(key):
		return _meshes[key]
	var rng := RandomNumberGenerator.new()
	rng.seed = 911 + variant * 37
	var pts := [Vector3.UP, Vector3.DOWN, Vector3.LEFT, Vector3.RIGHT, Vector3.FORWARD, Vector3.BACK]
	for i in range(pts.size()):
		pts[i] = (pts[i] as Vector3) * r * rng.randf_range(0.6, 1.25) * stretch
	var faces := [[0, 2, 4], [0, 4, 3], [0, 3, 5], [0, 5, 2], [1, 4, 2], [1, 3, 4], [1, 5, 3], [1, 2, 5]]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for f in faces:
		var a: Vector3 = pts[f[0]]
		var b: Vector3 = pts[f[1]]
		var c: Vector3 = pts[f[2]]
		# split each face once for a lumpier silhouette
		var m := (a + b + c) / 3.0
		m += m.normalized() * r * rng.randf_range(-0.15, 0.35)
		for tri in [[a, b, m], [b, c, m], [c, a, m]]:
			tri_out(st, tri[0], tri[1], tri[2], (tri[0] + tri[1] + tri[2]) / 3.0)
	var mesh := st.commit()
	_meshes[key] = mesh
	return mesh


## A drop of blood stretched along +Y (6-sided bipyramid): particles align it to their velocity, so a spray reads
## as streaks rather than marbles.
static func streak_mesh(length: float = 0.06, radius: float = 0.0065) -> Mesh:
	var key := "streak_%.3f_%.4f" % [length, radius]
	if _meshes.has(key):
		return _meshes[key]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var top := Vector3(0, length * 0.5, 0)
	var bot := Vector3(0, -length * 0.5, 0)
	var mid := Vector3(0, -length * 0.22, 0)   # fat end trails, thin tail leads
	var n := 6
	for i in range(n):
		var a0 := TAU * i / n
		var a1 := TAU * (i + 1) / n
		var p0 := mid + Vector3(cos(a0), 0, sin(a0)) * radius
		var p1 := mid + Vector3(cos(a1), 0, sin(a1)) * radius
		for tri in [[top, p1, p0], [bot, p0, p1]]:
			var cen: Vector3 = (tri[0] + tri[1] + tri[2]) / 3.0
			tri_out(st, tri[0], tri[1], tri[2], cen - Vector3(0, cen.y, 0) + Vector3(0, cen.y * 0.3, 0))
	var mesh := st.commit()
	_meshes[key] = mesh
	return mesh


static func _plane() -> PlaneMesh:
	if not _meshes.has("plane"):
		var pm := PlaneMesh.new()
		pm.size = Vector2(2.0, 2.0)
		_meshes["plane"] = pm
	return _meshes["plane"]


# ------------------------------------------------------------------ decals

## A textured decal lying on a surface with normal `n`, its texture +x along `along` (projected into the plane),
## half-sizes rx (along) and rz. Joins the global decal cap.
static func place_decal(scene: Node, pos: Vector3, n: Vector3, rx: float, rz: float, along: Vector3, key: String) -> MeshInstance3D:
	if scene == null:
		return null
	n = n.normalized()
	var x := along - n * along.dot(n)
	if x.length_squared() < 1e-6:
		x = n.cross(Vector3.FORWARD if absf(n.z) < 0.9 else Vector3.RIGHT)
	x = x.normalized()
	var z := x.cross(n).normalized()
	var mi := MeshInstance3D.new()
	mi.mesh = _plane()
	mi.material_override = mat("decal:" + key)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	scene.add_child(mi)
	mi.global_transform = Transform3D(Basis(x * rx, n, z * rz), pos + n * (0.008 + 0.0006 * (_decals.size() % 10)))
	while _decals.size() >= MAX_DECALS:
		var old = _decals.pop_front()
		if is_instance_valid(old):
			old.queue_free()
	_decals.append(mi)
	if scene.is_inside_tree():
		scene.get_tree().create_timer(DECAL_LIFE).timeout.connect(mi.queue_free)
	return mi


static func _random_splat() -> String:
	return "blood_splat_%d" % (rng.randi() % 4)


## Blood splatter of radius `r` on the floor under `pos` (ray down). Returns the node or null.
static func splat(scene: Node, space: PhysicsDirectSpaceState3D, pos: Vector3, r: float, exclude: Array[RID] = []) -> MeshInstance3D:
	if scene == null or space == null:
		return null
	var q := PhysicsRayQueryParameters3D.create(pos + Vector3.UP * 0.3, pos + Vector3.DOWN * 3.0, MASK_WORLD, exclude)
	var res := space.intersect_ray(q)
	if res.is_empty():
		return null
	var a := rng.randf() * TAU
	# the textures carry streaks and droplets around a core about half their size: scale up to keep the core at r
	return place_decal(scene, res["position"], res["normal"], r * 1.9, r * 1.9, Vector3(cos(a), 0.0, sin(a)), _random_splat())


## Directional spray where blood flying from `pos` along `dir` lands (a wall, a car, the road behind the zombie),
## within `reach` metres. Returns the decal or null when nothing is there.
static func spray_splat(scene: Node, space: PhysicsDirectSpaceState3D, pos: Vector3, dir: Vector3, r: float, exclude: Array[RID] = [], reach: float = 3.0) -> MeshInstance3D:
	if scene == null or space == null or dir.length_squared() < 1e-6:
		return null
	var d := dir.normalized()
	var q := PhysicsRayQueryParameters3D.create(pos, pos + d * reach, MASK_WORLD, exclude)
	var res := space.intersect_ray(q)
	if res.is_empty():
		return null
	var n: Vector3 = res["normal"]
	var along := d - n * d.dot(n)
	if along.length_squared() < 0.02:
		# hit square on: spray runs down the wall a little (or random on a floor)
		along = Vector3.DOWN - n * Vector3.DOWN.dot(n)
		if along.length_squared() < 0.02:
			along = Vector3(rng.randf_range(-1, 1), 0, rng.randf_range(-1, 1))
	along = along.normalized()
	var dist: float = pos.distance_to(res["position"])
	var rr := r * (1.0 + dist * 0.35)   # spreads with distance
	# the impact blob of blood_spray.png sits at 15 % of its width: shift so it lands on the hit point
	var p: Vector3 = (res["position"] as Vector3) + along * rr * 2.0 * 0.7
	return place_decal(scene, p, n, rr * 2.0, rr, along, "blood_spray")


## A puddle spreading under a corpse: grows from a spot to radius `r` over `secs`.
static func pool(scene: Node, space: PhysicsDirectSpaceState3D, pos: Vector3, r: float, secs: float, exclude: Array[RID] = []) -> MeshInstance3D:
	if scene == null or space == null:
		return null
	var q := PhysicsRayQueryParameters3D.create(pos + Vector3.UP * 0.5, pos + Vector3.DOWN * 3.0, MASK_WORLD, exclude)
	var res := space.intersect_ray(q)
	if res.is_empty():
		return null
	var a := rng.randf() * TAU
	var mi := place_decal(scene, res["position"], res["normal"], r, r, Vector3(cos(a), 0.0, sin(a)), "blood_pool")
	if mi != null and mi.is_inside_tree():
		var full := mi.transform
		mi.transform = Transform3D(full.basis.scaled_local(Vector3(0.12, 1.0, 0.12)), full.origin)
		var tw := mi.create_tween()
		tw.tween_property(mi, "transform", full, secs).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	return mi


# ------------------------------------------------------------------ sprays

## Streaking droplets from `pos` along `dir`: `n` drops, `speed` m/s (max), cone `spread` degrees. One-shot.
static func droplets(scene: Node, pos: Vector3, dir: Vector3, n: int, speed: float = 4.0, spread: float = 30.0, size: float = 1.0, life: float = 0.8) -> CPUParticles3D:
	if scene == null:
		return null
	var ps := CPUParticles3D.new()
	ps.name = "BloodDrops"
	ps.one_shot = true
	ps.amount = maxi(n, 1)
	ps.lifetime = life
	ps.explosiveness = 0.92
	ps.local_coords = false
	ps.direction = dir.normalized() if dir.length_squared() > 1e-6 else Vector3.UP
	ps.spread = spread
	ps.initial_velocity_min = speed * 0.3
	ps.initial_velocity_max = speed
	ps.gravity = Vector3(0.0, -9.8, 0.0)
	ps.particle_flag_align_y = true
	ps.scale_amount_min = 0.45 * size
	ps.scale_amount_max = 1.3 * size
	ps.mesh = streak_mesh()
	ps.material_override = mat("blood")
	ps.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	scene.add_child(ps)
	ps.global_position = pos
	ps.emitting = true
	if scene.is_inside_tree():
		scene.get_tree().create_timer(life + 0.6).timeout.connect(ps.queue_free)
	return ps


## A cloud of red mist at a wound, drifting along `dir`: `size` ~ metres across at full growth.
static func mist(scene: Node, pos: Vector3, dir: Vector3, size: float = 0.35, n: int = 8) -> CPUParticles3D:
	if scene == null:
		return null
	var ps := CPUParticles3D.new()
	ps.name = "BloodMist"
	ps.one_shot = true
	ps.amount = n
	ps.lifetime = 0.55
	ps.explosiveness = 0.95
	ps.local_coords = false
	ps.direction = dir.normalized() if dir.length_squared() > 1e-6 else Vector3.UP
	ps.spread = 50.0
	ps.initial_velocity_min = 0.3
	ps.initial_velocity_max = 1.4
	ps.damping_min = 2.0
	ps.damping_max = 4.0
	ps.gravity = Vector3(0.0, -0.6, 0.0)
	ps.angle_min = 0.0
	ps.angle_max = 360.0
	ps.scale_amount_min = 0.6
	ps.scale_amount_max = 1.2
	var grow := Curve.new()
	grow.add_point(Vector2(0.0, 0.35))
	grow.add_point(Vector2(0.35, 0.85))
	grow.add_point(Vector2(1.0, 1.0))
	ps.scale_amount_curve = grow
	var fade := Gradient.new()
	fade.set_color(0, Color(0.6, 0.04, 0.04, 1.0))
	fade.add_point(0.45, Color(0.45, 0.03, 0.03, 0.75))
	fade.set_color(fade.get_point_count() - 1, Color(0.3, 0.02, 0.02, 0.0))
	ps.color_ramp = fade
	var qm := QuadMesh.new()
	qm.size = Vector2(size, size)
	ps.mesh = qm
	ps.material_override = mat("mist")
	ps.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	scene.add_child(ps)
	ps.global_position = pos
	ps.emitting = true
	if scene.is_inside_tree():
		scene.get_tree().create_timer(1.0).timeout.connect(ps.queue_free)
	return ps


## Torn-flesh cap + bone stub, built along +Y (the cut faces +Y). `r` = limb radius in metres.
static func stump_node(r: float, bone_r: float = -1.0) -> Node3D:
	var root := Node3D.new()
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	# ragged meat: a low dome whose rim is torn into uneven tongues and whose top is lumpy
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var seg := 12
	var rings := 3
	var pts := []
	for ri in range(rings + 1):
		var row := []
		var t := float(ri) / rings          # 0 = rim, 1 = top
		var rr := r * cos(t * PI * 0.5) * (1.08 if ri == 0 else 1.0)
		var y := r * 0.42 * sin(t * PI * 0.5) - (0.3 * r if ri == 0 else 0.0)
		for si in range(seg):
			var a := TAU * si / seg
			var j := rng.randf_range(0.82, 1.18) if ri < rings else 1.0
			var dy := rng.randf_range(-0.14, 0.14) * r
			if ri == 0 and si % 2 == 0:
				dy -= rng.randf_range(0.05, 0.25) * r   # torn tongues hang lower
			row.append(Vector3(cos(a) * rr * j, y + dy, sin(a) * rr * j))
		pts.append(row)
	for ri in range(rings):
		for si in range(seg):
			var a: Vector3 = pts[ri][si]
			var b2: Vector3 = pts[ri][(si + 1) % seg]
			var c: Vector3 = pts[ri + 1][si]
			var d: Vector3 = pts[ri + 1][(si + 1) % seg]
			for tri in [[a, c, b2], [b2, c, d]]:
				tri_out(st, tri[0], tri[1], tri[2], (tri[0] + tri[1] + tri[2]) / 3.0 + Vector3(0, r * 0.6, 0))
	var dome := MeshInstance3D.new()
	dome.name = "Meat"
	dome.mesh = st.commit()
	dome.material_override = surface_material()
	root.add_child(dome)
	# dark wet centre where the vessels are
	var core := MeshInstance3D.new()
	core.mesh = lump_mesh(r * 0.5, 3, Vector3(1.0, 0.35, 1.0))
	core.position = Vector3(0.0, r * 0.3, 0.0)
	core.material_override = mat("flesh_dark")
	root.add_child(core)
	# splintered bone with marrow
	var br := bone_r if bone_r > 0.0 else r * 0.3
	var cm := CylinderMesh.new()
	cm.top_radius = br * 0.8
	cm.bottom_radius = br
	cm.height = r * 0.9
	cm.radial_segments = 7
	cm.rings = 1
	var bone := MeshInstance3D.new()
	bone.name = "Bone"
	bone.mesh = cm
	var tilt := Vector3(rng.randf_range(-0.25, 0.25), 0.0, rng.randf_range(-0.25, 0.25))
	bone.position = Vector3(rng.randf_range(-0.12, 0.12) * r, r * 0.55, rng.randf_range(-0.12, 0.12) * r)
	bone.rotation = tilt
	bone.material_override = mat("bone")
	root.add_child(bone)
	var marrow := MeshInstance3D.new()
	var mm := CylinderMesh.new()
	mm.top_radius = br * 0.5
	mm.bottom_radius = br * 0.5
	mm.height = 0.004
	mm.radial_segments = 7
	marrow.mesh = mm
	marrow.position = Vector3(0.0, r * 0.45 + 0.002, 0.0)
	marrow.material_override = mat("marrow")
	bone.add_child(marrow)
	# a splinter sticking up past the break
	var sp := MeshInstance3D.new()
	var sm := CylinderMesh.new()
	sm.top_radius = 0.0
	sm.bottom_radius = br * 0.35
	sm.height = r * 0.45
	sm.radial_segments = 4
	sp.mesh = sm
	sp.position = Vector3(br * 0.55, r * 0.6, 0.0)
	sp.rotation = Vector3(0.0, 0.0, -0.3)
	sp.material_override = mat("bone")
	bone.add_child(sp)
	for c in root.find_children("*", "GeometryInstance3D", true, false):
		(c as GeometryInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return root


## Pulsing arterial spurt along the parent's +Y. Emission pulses like a heartbeat for `secs`,
## then dribbles; the caller frees it. `power` scales speed and size (neck = 1.4).
static func spurt(parent: Node3D, power: float = 1.0) -> CPUParticles3D:
	var ps := CPUParticles3D.new()
	ps.name = "Spurt"
	ps.local_coords = false
	ps.amount = 56
	ps.lifetime = 0.8
	ps.explosiveness = 0.0
	ps.direction = Vector3.UP
	ps.spread = 9.0
	ps.initial_velocity_min = 1.6 * power
	ps.initial_velocity_max = 3.2 * power
	ps.gravity = Vector3(0.0, -9.8, 0.0)
	ps.particle_flag_align_y = true
	ps.scale_amount_min = 0.7
	ps.scale_amount_max = 1.25 * power
	ps.mesh = streak_mesh(0.065, 0.009)
	ps.material_override = mat("blood")
	ps.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(ps)
	ps.emitting = true
	while _spurts.size() >= MAX_SPURTS:
		var old = _spurts.pop_front()
		if is_instance_valid(old):
			(old as CPUParticles3D).emitting = false
	_spurts.append(ps)
	return ps


static func spurt_count() -> int:
	var n := 0
	for s in _spurts:
		if is_instance_valid(s) and (s as CPUParticles3D).emitting:
			n += 1
	return n


## One-shot burst of glistening meat chunks at `pos` along `dir` (a limb or a chunk of body blown off).
## bone_frac = share of white bone shards (skull / limb hits).
static func chunks(scene: Node, pos: Vector3, dir: Vector3, n: int = 10, speed: float = 1.0, bone_frac: float = 0.0) -> CPUParticles3D:
	if scene == null:
		return null
	var nb := int(round(n * clampf(bone_frac, 0.0, 1.0)))
	var meat := _chunk_emitter(scene, pos, dir, maxi(n - nb, 1), speed, lump_mesh(0.022, 1), mat("chunk"))
	if nb > 0:
		_chunk_emitter(scene, pos, dir, nb, speed * 1.1, lump_mesh(0.016, 2, Vector3(1.6, 0.5, 0.9)), mat("bone"))
	return meat


static func _chunk_emitter(scene: Node, pos: Vector3, dir: Vector3, n: int, speed: float, mesh: Mesh, m: Material) -> CPUParticles3D:
	var ps := CPUParticles3D.new()
	ps.name = "Chunks"
	ps.one_shot = true
	ps.amount = n
	ps.lifetime = 1.2
	ps.explosiveness = 0.95
	ps.local_coords = false
	ps.direction = (dir.normalized() + Vector3.UP * 0.5).normalized()
	ps.spread = 50.0
	ps.initial_velocity_min = 1.5 * speed
	ps.initial_velocity_max = 4.8 * speed
	ps.gravity = Vector3(0.0, -9.8, 0.0)
	ps.angular_velocity_min = -540.0
	ps.angular_velocity_max = 540.0
	ps.angle_min = 0.0
	ps.angle_max = 360.0
	ps.scale_amount_min = 0.5
	ps.scale_amount_max = 1.4
	ps.mesh = mesh
	ps.material_override = m
	ps.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	scene.add_child(ps)
	ps.global_position = pos
	ps.emitting = true
	if scene.is_inside_tree():
		scene.get_tree().create_timer(1.8).timeout.connect(ps.queue_free)
	return ps


## Registers a flying fragment (skin / meat torn off by a hit) under the global cap; it goes after `life` s.
static func add_fragment(scene: Node, rb: Node3D, life: float = 9.0) -> void:
	while _fragments.size() >= MAX_FRAGMENTS:
		var old = _fragments.pop_front()
		if is_instance_valid(old):
			old.queue_free()
	_fragments.append(rb)
	if scene != null and scene.is_inside_tree():
		scene.get_tree().create_timer(life).timeout.connect(func() -> void:
			if is_instance_valid(rb):
				rb.queue_free())

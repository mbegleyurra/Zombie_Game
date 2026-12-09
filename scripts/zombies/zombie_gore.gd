extends RefCounted
## Gore visuals shared by every zombie (all static, purely local per peer): blood materials,
## irregular blood-pool meshes, torn-flesh stump caps with a bone stub, pulsing arterial spurts,
## flesh-chunk bursts and the global caps that keep them cheap on the gl_compatibility renderer.
## Loaded with preload() from zombie.gd.

const MAX_DECALS := 64
const DECAL_LIFE := 90.0
const MAX_SPURTS := 10
const MASK_WORLD := 1

static var _decals: Array = []
static var _spurts: Array = []
static var _pool_meshes: Array = []
static var _mats := {}


static func mat(key: String) -> StandardMaterial3D:
	if _mats.has(key):
		return _mats[key]
	var m := StandardMaterial3D.new()
	match key:
		"blood":
			m.albedo_color = Color(0.42, 0.015, 0.015)
			m.roughness = 0.25
			m.metallic_specular = 0.7
		"pool":
			m.albedo_color = Color(0.3, 0.01, 0.01)
			m.roughness = 0.15
			m.metallic_specular = 0.8
		"flesh":
			m.albedo_color = Color(0.55, 0.06, 0.05)
			m.roughness = 0.35
			m.metallic_specular = 0.6
		"flesh_dark":
			m.albedo_color = Color(0.28, 0.02, 0.02)
			m.roughness = 0.3
		"bone":
			m.albedo_color = Color(0.9, 0.86, 0.74)
			m.roughness = 0.6
		"chunk":
			m.albedo_color = Color(0.32, 0.03, 0.03)
			m.roughness = 0.5
	_mats[key] = m
	return m


## Flat, irregular blood pool (unit radius, y = 0, facing up). A few cached variants.
static func pool_mesh() -> Mesh:
	if _pool_meshes.is_empty():
		var rng := RandomNumberGenerator.new()
		rng.seed = 7741
		for _v in range(6):
			var st := SurfaceTool.new()
			st.begin(Mesh.PRIMITIVE_TRIANGLES)
			st.set_normal(Vector3.UP)
			var n := 14
			var rad := []
			for i in range(n):
				rad.append(rng.randf_range(0.55, 1.0))
			for i in range(n):
				var a0 := TAU * i / n
				var a1 := TAU * (i + 1) / n
				var r0: float = rad[i]
				var r1: float = rad[(i + 1) % n]
				st.add_vertex(Vector3.ZERO)
				st.add_vertex(Vector3(cos(a1) * r1, 0.0, sin(a1) * r1))
				st.add_vertex(Vector3(cos(a0) * r0, 0.0, sin(a0) * r0))
			# a couple of satellite droplets
			for _d in range(3):
				var a := rng.randf() * TAU
				var dist := rng.randf_range(1.1, 1.5)
				var c := Vector3(cos(a) * dist, 0.0, sin(a) * dist)
				var dr := rng.randf_range(0.08, 0.18)
				for i in range(6):
					var b0 := TAU * i / 6.0
					var b1 := TAU * (i + 1) / 6.0
					st.add_vertex(c)
					st.add_vertex(c + Vector3(cos(b1), 0.0, sin(b1)) * dr)
					st.add_vertex(c + Vector3(cos(b0), 0.0, sin(b0)) * dr)
			_pool_meshes.append(st.commit())
	return _pool_meshes[randi() % _pool_meshes.size()]


## Drops a blood pool of radius `r` on the floor under `pos` (ray down). Returns the node or null.
static func splat(scene: Node, space: PhysicsDirectSpaceState3D, pos: Vector3, r: float, exclude: Array[RID] = []) -> MeshInstance3D:
	if scene == null or space == null:
		return null
	var q := PhysicsRayQueryParameters3D.create(pos + Vector3.UP * 0.3, pos + Vector3.DOWN * 3.0, MASK_WORLD, exclude)
	var res := space.intersect_ray(q)
	if res.is_empty():
		return null
	var mi := MeshInstance3D.new()
	mi.mesh = pool_mesh()
	mi.material_override = mat("pool")
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	scene.add_child(mi)
	var n: Vector3 = res["normal"]
	var x := n.cross(Vector3.FORWARD if absf(n.z) < 0.9 else Vector3.RIGHT).normalized()
	var z := x.cross(n).normalized()
	var b := Basis(x, n, z).rotated(n, randf() * TAU)
	mi.global_transform = Transform3D(b.scaled(Vector3(r, 1.0, r)), (res["position"] as Vector3) + n * (0.01 + 0.0005 * (_decals.size() % 8)))
	while _decals.size() >= MAX_DECALS:
		var old = _decals.pop_front()
		if is_instance_valid(old):
			old.queue_free()
	_decals.append(mi)
	if scene.is_inside_tree():
		scene.get_tree().create_timer(DECAL_LIFE).timeout.connect(mi.queue_free)
	return mi


## Torn-flesh cap + bone stub, built along +Y (the cut faces +Y). `r` = limb radius in metres.
static func stump_node(r: float, bone_r: float = -1.0) -> Node3D:
	var root := Node3D.new()
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	# ragged flesh dome: a low hemisphere whose rim and top are jittered
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var seg := 9
	var rings := 3
	var pts := []
	for ri in range(rings + 1):
		var row := []
		var t := float(ri) / rings          # 0 = rim, 1 = top
		var rr := r * cos(t * PI * 0.5) * (1.05 if ri == 0 else 1.0)
		var y := r * 0.55 * sin(t * PI * 0.5) - (0.25 * r if ri == 0 else 0.0)
		for si in range(seg):
			var a := TAU * si / seg
			var j := rng.randf_range(0.8, 1.2) if ri < rings else 1.0
			row.append(Vector3(cos(a) * rr * j, y + rng.randf_range(-0.12, 0.12) * r, sin(a) * rr * j))
		pts.append(row)
	for ri in range(rings):
		for si in range(seg):
			var a: Vector3 = pts[ri][si]
			var b2: Vector3 = pts[ri][(si + 1) % seg]
			var c: Vector3 = pts[ri + 1][si]
			var d: Vector3 = pts[ri + 1][(si + 1) % seg]
			for tri in [[a, c, b2], [b2, c, d]]:
				var nrm := ((tri[1] as Vector3) - (tri[0] as Vector3)).cross((tri[2] as Vector3) - (tri[0] as Vector3)).normalized()
				st.set_normal(nrm)
				for v in tri:
					st.add_vertex(v)
	var dome := MeshInstance3D.new()
	dome.mesh = st.commit()
	dome.material_override = mat("flesh")
	root.add_child(dome)
	# darker wet centre
	var core := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = r * 0.6
	sm.height = r * 0.5
	sm.radial_segments = 8
	sm.rings = 3
	core.mesh = sm
	core.position = Vector3(0.0, r * 0.32, 0.0)
	core.material_override = mat("flesh_dark")
	root.add_child(core)
	# splintered bone stub
	var br := bone_r if bone_r > 0.0 else r * 0.32
	var cm := CylinderMesh.new()
	cm.top_radius = br * 0.75
	cm.bottom_radius = br
	cm.height = r * 1.1
	cm.radial_segments = 6
	cm.rings = 1
	var bone := MeshInstance3D.new()
	bone.mesh = cm
	bone.position = Vector3(rng.randf_range(-0.1, 0.1) * r, r * 0.55, rng.randf_range(-0.1, 0.1) * r)
	bone.rotation = Vector3(rng.randf_range(-0.2, 0.2), 0.0, rng.randf_range(-0.2, 0.2))
	bone.material_override = mat("bone")
	root.add_child(bone)
	for c in root.get_children():
		(c as GeometryInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return root


## Pulsing arterial spurt along the parent's +Y. Emission pulses like a heartbeat for `secs`,
## then dribbles; the caller frees it. `power` scales speed and size (neck = 1.4).
static func spurt(parent: Node3D, power: float = 1.0) -> CPUParticles3D:
	var ps := CPUParticles3D.new()
	ps.name = "Spurt"
	ps.local_coords = false
	ps.amount = 48
	ps.lifetime = 0.75
	ps.explosiveness = 0.0
	ps.direction = Vector3.UP
	ps.spread = 11.0
	ps.initial_velocity_min = 1.6 * power
	ps.initial_velocity_max = 3.2 * power
	ps.gravity = Vector3(0.0, -9.8, 0.0)
	ps.scale_amount_min = 0.7
	ps.scale_amount_max = 1.2 * power
	var sm := SphereMesh.new()
	sm.radius = 0.013
	sm.height = 0.026
	sm.radial_segments = 4
	sm.rings = 2
	ps.mesh = sm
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


## One-shot burst of flesh chunks and blood at `pos` along `dir` (a limb being blown off).
static func chunks(scene: Node, pos: Vector3, dir: Vector3, n: int = 10, speed: float = 1.0) -> CPUParticles3D:
	if scene == null:
		return null
	var ps := CPUParticles3D.new()
	ps.one_shot = true
	ps.amount = n
	ps.lifetime = 1.1
	ps.explosiveness = 0.95
	ps.direction = (dir + Vector3.UP * 0.6).normalized()
	ps.spread = 55.0
	ps.initial_velocity_min = 1.5 * speed
	ps.initial_velocity_max = 4.5 * speed
	ps.gravity = Vector3(0.0, -9.8, 0.0)
	ps.angular_velocity_min = -400.0
	ps.angular_velocity_max = 400.0
	ps.scale_amount_min = 0.5
	ps.scale_amount_max = 1.3
	var bm := BoxMesh.new()
	bm.size = Vector3(0.03, 0.02, 0.025)
	ps.mesh = bm
	ps.material_override = mat("chunk")
	ps.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	scene.add_child(ps)
	ps.global_position = pos
	ps.emitting = true
	if scene.is_inside_tree():
		scene.get_tree().create_timer(1.6).timeout.connect(ps.queue_free)
	return ps

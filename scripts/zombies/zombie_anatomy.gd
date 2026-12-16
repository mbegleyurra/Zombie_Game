extends RefCounted
## Low-poly anatomy hidden inside a rig zombie, seen when hits tear the skin away (Deep Rock style chunking,
## bodycam-style faces shot off): a skull with eye sockets, eyeballs, nose cavity, cheekbones, jaw and two rows
## of teeth; a rib cage with spine and sternum; a coil of gut in the belly; the four long bones of each limb.
## All of it is modelled here from the model's own proportions (head box, torso cross-section, joint positions),
## in skeleton rest space, so it fits all 16 Polyy zombies. Built once per model (cached), instanced per zombie
## by zombie.gd (_enable_wounds) under BoneAttachment3Ds, and removed region by region as parts are severed.
## Loaded with preload() from zombie.gd.

const BONE_COL := Color(0.86, 0.8, 0.66)
const TOOTH_COL := Color(0.93, 0.89, 0.74)
const DARK := Color(0.06, 0.008, 0.008)
const BLOOD := Color(0.36, 0.03, 0.03)
const EYE := Color(0.88, 0.84, 0.72)
const IRIS := Color(0.2, 0.17, 0.08)
const GUT := Color(0.72, 0.32, 0.33)

static var _cache := {}
static var _mats := {}


static func material(kind: String) -> StandardMaterial3D:
	if _mats.has(kind):
		return _mats[kind]
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	if kind == "gut":
		m.roughness = 0.14
		m.metallic_specular = 0.85
	else:
		m.roughness = 0.5
		m.metallic_specular = 0.5
	_mats[kind] = m
	return m


## [{bone: int, mesh: Mesh, region: String, kind: "bone"|"gut"}] for the rig's model. Regions: head, torso, belly,
## arm_l_upper, arm_l_lower, arm_r_upper, arm_r_lower, leg_l_upper, leg_l_lower, leg_r_upper, leg_r_lower.
static func build(rig) -> Array:
	if _cache.has(rig.path):
		return _cache[rig.path]
	var out: Array = []
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(rig.path)
	_stain.seed = hash(rig.path) + 1
	stain_amount = 0.5
	var head: int = rig.b("Head")
	var wd: Array = rig.wound_data()
	var vpos: PackedVector3Array = wd[0]
	var up: Vector3 = (rig.C * Vector3.UP).normalized()
	if head >= 0:
		stain_amount = 0.35
		var skull := _skull(rig, rng)
		# shrink-wrapped into this model's head (hats, hair and odd proportions vary a lot between the 16)
		skull = fit_inside(skull, _subset(vpos, wd[5][1]), rig.head_center, Vector3.ZERO, 0.86)
		out.append({"bone": head, "mesh": skull, "region": "head", "kind": "bone"})
		stain_amount = 0.55
	var chest: int = rig.b("UpperChest")
	if chest < 0:
		chest = rig.b("Chest")
	var spine: int = rig.b("Spine")
	if chest >= 0 and spine >= 0:
		var torso_pts := _subset(vpos, wd[5][0])
		var axis_c: Vector3 = rig._rest_g[spine].origin
		var ribs := _ribcage(rig, chest, spine, rng)
		if ribs != null:
			out.append({"bone": chest, "mesh": fit_inside(ribs, torso_pts, axis_c, up, 0.84), "region": "torso", "kind": "bone"})
		var gut := _guts(rig, spine, rng)
		if gut != null:
			out.append({"bone": spine, "mesh": fit_inside(gut, torso_pts, axis_c, up, 0.82), "region": "belly", "kind": "gut"})
	for side in ["Left", "Right"]:
		var s := "l" if side == "Left" else "r"
		for e in [[side + "Arm", side + "ForeArm", 0.019, "arm_%s_upper" % s], [side + "ForeArm", side + "Hand", 0.014, "arm_%s_lower" % s],
				[side + "UpLeg", side + "Leg", 0.025, "leg_%s_upper" % s], [side + "Leg", side + "Foot", 0.021, "leg_%s_lower" % s]]:
			var b0: int = rig.b(e[0])
			var b1: int = rig.b(e[1])
			if b0 >= 0 and b1 >= 0:
				out.append({"bone": b0, "mesh": _long_bone(rig, b0, b1, float(e[2]), rng), "region": e[3], "kind": "bone"})
	_cache[rig.path] = out
	return out


static func _subset(vpos: PackedVector3Array, ids: PackedInt32Array) -> PackedVector3Array:
	var out := PackedVector3Array()
	out.resize(ids.size())
	for i in range(ids.size()):
		out[i] = vpos[ids[i]]
	return out


const FIT_A := 32   ## angular bins
const FIT_B := 20   ## polar (sphere) / height (cylinder) bins


## Pulls every vertex of `mesh` inside the surface sampled by `surf` (skeleton space) to `margin` of its depth:
## spherical bins around `centre` when `axis` is zero (a skull in a head), else cylindrical bins along `axis` through
## `centre` (ribs and gut in a torso). Directions the surface does not cover leave the vertex alone.
static func fit_inside(mesh: Mesh, surf: PackedVector3Array, centre: Vector3, axis: Vector3, margin: float) -> Mesh:
	if mesh == null or surf.is_empty():
		return mesh
	var cyl := axis.length_squared() > 0.0001
	var ax := axis.normalized() if cyl else Vector3.UP
	var ref := ax.cross(Vector3.RIGHT if absf(ax.x) < 0.9 else Vector3.FORWARD).normalized()
	var ref2 := ax.cross(ref)
	var hmin := INF
	var hmax := -INF
	if cyl:
		for p in surf:
			var h := (p - centre).dot(ax)
			hmin = minf(hmin, h)
			hmax = maxf(hmax, h)
	var bins := PackedFloat32Array()
	bins.resize(FIT_A * FIT_B)
	bins.fill(INF)
	var bin_of := func(v: Vector3) -> Vector2:
		# -> (bin index, radius)
		var d := v - centre
		var h := d.dot(ax)
		var radial := d - ax * h if cyl else d
		var rr := radial.length()
		if rr < 1e-6:
			return Vector2(-1, 0)
		var ang := atan2(radial.dot(ref2), radial.dot(ref))
		var ai := int(floor((ang + PI) / TAU * FIT_A)) % FIT_A
		var bi := 0
		if cyl:
			bi = clampi(int((h - hmin) / maxf(hmax - hmin, 1e-6) * FIT_B), 0, FIT_B - 1)
		else:
			bi = clampi(int(acos(clampf(d.normalized().dot(ax), -1.0, 1.0)) / PI * FIT_B), 0, FIT_B - 1)
		return Vector2(bi * FIT_A + ai, rr)
	for p in surf:
		var e: Vector2 = bin_of.call(p)
		if e.x >= 0:
			bins[int(e.x)] = minf(bins[int(e.x)], e.y)
	var arr := mesh.surface_get_arrays(0)
	var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	for i in range(verts.size()):
		var v := verts[i]
		var e: Vector2 = bin_of.call(v)
		if e.x < 0:
			continue
		var lim: float = bins[int(e.x)]
		# the neighbours too: a thin spot next door still counts
		var a := int(e.x) % FIT_A
		var bb := int(e.x) / FIT_A
		for da in [-1, 1]:
			lim = minf(lim, bins[bb * FIT_A + (a + da + FIT_A) % FIT_A])
		if lim == INF or e.y <= lim * margin:
			continue
		var d := v - centre
		var h := d.dot(ax) if cyl else 0.0
		var radial := d - ax * h if cyl else d
		verts[i] = centre + ax * h + radial * (lim * margin / e.y)
	arr[Mesh.ARRAY_VERTEX] = verts
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	return am


# ------------------------------------------------------------------ mesh helpers (metres, then T)

## One triangle whose front faces `outward` (Godot fronts are clockwise: the normal is (c - a) x (b - a)).
static var _stain := RandomNumberGenerator.new()
static var stain_amount := 0.0   ## share of blood mixed into every face (set per part)


static func tri_out(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, outward: Vector3, col: Color) -> void:
	if stain_amount > 0.0:
		col = col.lerp(BLOOD, _stain.randf_range(0.0, stain_amount))
	var n := (c - a).cross(b - a)
	if n.dot(outward) < 0.0:
		var t := b
		b = c
		c = t
		n = -n
	st.set_color(col)
	st.set_normal(n.normalized())
	st.add_vertex(a)
	st.set_normal(n.normalized())
	st.add_vertex(b)
	st.set_normal(n.normalized())
	st.add_vertex(c)


## Ellipsoid (UV sphere) at `c` with radii `r`, through transform T (metres -> skeleton space).
static func ellipsoid(st: SurfaceTool, T: Transform3D, c: Vector3, r: Vector3, col: Color, seg: int = 8, rings: int = 5, rng: RandomNumberGenerator = null, jitter: float = 0.0, blood_below: float = INF) -> void:
	var grid := []
	for ri in range(rings + 1):
		var row := []
		var phi := PI * ri / rings
		for si in range(seg):
			var th := TAU * si / seg
			var u := Vector3(sin(phi) * cos(th), cos(phi), sin(phi) * sin(th))
			var j := 1.0 + (rng.randf_range(-jitter, jitter) if rng != null and ri > 0 and ri < rings else 0.0)
			row.append(c + u * r * j)
		grid.append(row)
	var cw := T * c
	for ri in range(rings):
		for si in range(seg):
			var a: Vector3 = T * (grid[ri][si] as Vector3)
			var b: Vector3 = T * (grid[ri][(si + 1) % seg] as Vector3)
			var d: Vector3 = T * (grid[ri + 1][si] as Vector3)
			var e: Vector3 = T * (grid[ri + 1][(si + 1) % seg] as Vector3)
			var k := col
			if blood_below < INF and rng != null and (grid[ri][si] as Vector3).y < blood_below:
				k = col.lerp(BLOOD, rng.randf_range(0.2, 0.55))
			if ri > 0:
				tri_out(st, a, b, d, (a + b + d) / 3.0 - cw, k)
			if ri < rings - 1:
				tri_out(st, b, e, d, (b + e + d) / 3.0 - cw, k)


## Tube along `pts` (already in output space) of radius r (output units), `sides` sided, capped.
static func tube(st: SurfaceTool, pts: Array, r: float, col: Color, sides: int = 5, rng: RandomNumberGenerator = null, mottle: float = 0.0) -> void:
	if pts.size() < 2:
		return
	var rings := []
	var prev_side := Vector3.ZERO
	for i in range(pts.size()):
		var p: Vector3 = pts[i]
		var fwd: Vector3 = ((pts[mini(i + 1, pts.size() - 1)] as Vector3) - (pts[maxi(i - 1, 0)] as Vector3)).normalized()
		var side := prev_side
		if side == Vector3.ZERO or absf(side.dot(fwd)) > 0.95:
			side = fwd.cross(Vector3.UP if absf(fwd.y) < 0.9 else Vector3.RIGHT).normalized()
		side = (side - fwd * side.dot(fwd)).normalized()
		prev_side = side
		var up := fwd.cross(side).normalized()
		var ring := []
		for k in range(sides):
			var a := TAU * k / sides
			ring.append(p + (side * cos(a) + up * sin(a)) * r)
		rings.append(ring)
	for i in range(pts.size() - 1):
		var col_i := col
		if rng != null and mottle > 0.0:
			col_i = col.darkened(rng.randf_range(0.0, mottle))
		var c0: Vector3 = pts[i]
		var c1: Vector3 = pts[i + 1]
		for k in range(sides):
			var a: Vector3 = rings[i][k]
			var b: Vector3 = rings[i][(k + 1) % sides]
			var d: Vector3 = rings[i + 1][k]
			var e: Vector3 = rings[i + 1][(k + 1) % sides]
			tri_out(st, a, b, d, (a + b) * 0.5 - c0, col_i)
			tri_out(st, b, e, d, (b + e) * 0.5 - c1, col_i)
	for end in [0, pts.size() - 1]:
		var cc: Vector3 = pts[end]
		var out_dir: Vector3 = cc - (pts[1] as Vector3) if end == 0 else cc - (pts[end - 1] as Vector3)
		for k in range(sides):
			tri_out(st, cc, rings[end][k], rings[end][(k + 1) % sides], out_dir, col)


static func box(st: SurfaceTool, T: Transform3D, c: Vector3, h: Vector3, col: Color) -> void:
	var cw := T * c
	var v := []
	for i in range(8):
		v.append(T * (c + Vector3(h.x * (1 if i & 1 else -1), h.y * (1 if i & 2 else -1), h.z * (1 if i & 4 else -1))))
	for f in [[0, 1, 3, 2], [4, 5, 7, 6], [0, 1, 5, 4], [2, 3, 7, 6], [0, 2, 6, 4], [1, 3, 7, 5]]:
		var a: Vector3 = v[f[0]]
		var b: Vector3 = v[f[1]]
		var c2: Vector3 = v[f[2]]
		var d: Vector3 = v[f[3]]
		var o := (a + b + c2 + d) / 4.0 - cw
		tri_out(st, a, b, c2, o, col)
		tri_out(st, a, c2, d, o, col)


static func _begin() -> SurfaceTool:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	return st


## Metres in the character frame (x = left, y = up, z = forward) around `origin` (skeleton space) -> skeleton space.
static func _frame(rig, origin: Vector3) -> Transform3D:
	return Transform3D(rig.C * Basis.from_scale(Vector3.ONE / rig.unit), origin)


# ------------------------------------------------------------------ parts

static func _skull(rig, rng: RandomNumberGenerator) -> Mesh:
	var S: Vector3 = rig.head_aabb_m
	var W := S.x * 0.6
	var H := S.y * 0.6
	var D := S.z * 0.62
	var T := _frame(rig, rig.head_center + rig.C * (Vector3(0, 0.02, -0.025) / rig.unit))
	var st := _begin()
	# cranium and face
	ellipsoid(st, T, Vector3(0, 0.1 * H, -0.05 * D), Vector3(0.5 * W, 0.46 * H, 0.5 * D), BONE_COL, 10, 7, rng, 0.03)
	ellipsoid(st, T, Vector3(0, -0.15 * H, 0.16 * D), Vector3(0.34 * W, 0.22 * H, 0.3 * D), BONE_COL, 8, 5, rng, 0.04, -0.2 * H)
	for sx in [-1.0, 1.0]:
		ellipsoid(st, T, Vector3(sx * 0.29 * W, -0.05 * H, 0.22 * D), Vector3(0.13 * W, 0.09 * H, 0.14 * D), BONE_COL, 6, 4, rng, 0.05)
		# eye socket, eyeball, iris
		ellipsoid(st, T, Vector3(sx * 0.18 * W, 0.03 * H, 0.4 * D), Vector3(0.1 * W, 0.09 * H, 0.08 * D), DARK, 8, 5)
		# a bloodshot eyeball sunk in the socket, looking a little off
		var ec := Vector3(sx * 0.18 * W, 0.02 * H, 0.4 * D)
		ellipsoid(st, T, ec, Vector3.ONE * 0.07 * W, EYE.lerp(BLOOD, rng.randf_range(0.25, 0.5)), 8, 5)
		ellipsoid(st, T, ec + Vector3(rng.randf_range(-0.02, 0.02) * W, rng.randf_range(-0.015, 0.0) * W, 0.065 * W), Vector3(0.026 * W, 0.026 * W, 0.01 * W), IRIS, 6, 3)
	# nose cavity
	ellipsoid(st, T, Vector3(0, -0.1 * H, 0.43 * D), Vector3(0.06 * W, 0.085 * H, 0.05 * D), DARK, 6, 4)
	# upper teeth along the front of the maxilla
	for i in range(10):
		var a := lerpf(-1.0, 1.0, i / 9.0)
		if rng.randf() < 0.12:
			continue   # a gap
		var c := Vector3(sin(a) * 0.24 * W, -0.31 * H, 0.14 * D + cos(a) * 0.27 * D)
		var col := TOOTH_COL if rng.randf() > 0.25 else TOOTH_COL.lerp(Color(0.45, 0.35, 0.15), 0.6)
		box(st, T, c, Vector3(0.028 * W, 0.055 * H, 0.025 * D), col)
	# jaw: a U of bone hanging a little open, with its own teeth
	var jaw := []
	for i in range(9):
		var t := lerpf(-1.0, 1.0, i / 8.0)
		var x := t * 0.3 * W
		var z := 0.02 * D + (1.0 - t * t) * 0.38 * D
		var y := -0.2 * H - (1.0 - absf(t)) * 0.26 * H - absf(t) * 0.05 * H
		jaw.append(T * Vector3(x, y, z))
	tube(st, jaw, 0.06 * W / rig.unit, BONE_COL.lerp(BLOOD, 0.25), 5, rng, 0.15)
	for i in range(8):
		var a := lerpf(-0.85, 0.85, i / 7.0)
		if rng.randf() < 0.15:
			continue
		var c := Vector3(sin(a) * 0.21 * W, -0.39 * H, 0.12 * D + cos(a) * 0.24 * D)
		box(st, T, c, Vector3(0.025 * W, 0.045 * H, 0.022 * D), TOOTH_COL)
	return st.commit()


## Torso cross-section (metres, character frame, relative to `origin`) of the torso vertices between two heights.
static func _section(rig, origin: Vector3, y0: float, y1: float) -> Dictionary:
	var wd: Array = rig.wound_data()
	var vpos: PackedVector3Array = wd[0]
	var lo := Vector3(INF, INF, INF)
	var hi := -lo
	var n := 0
	for v in (wd[5][0] as PackedInt32Array):
		var q: Vector3 = (rig.Ci * (vpos[v] - origin)) * rig.unit
		if q.y < y0 or q.y > y1:
			continue
		lo = lo.min(q)
		hi = hi.max(q)
		n += 1
	if n < 12:
		return {}
	return {"lo": lo, "hi": hi}


static func _ribcage(rig, chest: int, spine: int, rng: RandomNumberGenerator) -> Mesh:
	var origin: Vector3 = rig._rest_g[chest].origin
	var y_spine: float = ((rig.Ci * (rig._rest_g[spine].origin - origin)) * rig.unit).y
	var neck: int = rig.b("Neck")
	var y_neck := 0.18
	if neck >= 0:
		y_neck = ((rig.Ci * (rig._rest_g[neck].origin - origin)) * rig.unit).y
	var sec := _section(rig, origin, y_spine + (0.0 - y_spine) * 0.3, y_neck * 0.6)
	if sec.is_empty():
		return null
	var lo: Vector3 = sec["lo"]
	var hi: Vector3 = sec["hi"]
	var cx := (lo.x + hi.x) * 0.5
	var cz := (lo.z + hi.z) * 0.5
	var a := (hi.x - lo.x) * 0.5 * 0.8
	var bz := (hi.z - lo.z) * 0.5 * 0.78
	var T := _frame(rig, origin)
	var st := _begin()
	var top := y_neck * 0.55
	var bottom := y_spine * 0.55
	var n_ribs := 7
	var step := (top - bottom) / n_ribs
	var r: float = 0.0065 / rig.unit
	for i in range(n_ribs):
		var y := top - i * step
		var th_max := 2.75 - i * 0.1 - (0.5 if i >= n_ribs - 2 else 0.0)   # the last two float short of the sternum
		var widen := 0.78 + 0.22 * sin(PI * (0.25 + 0.75 * float(i) / n_ribs))
		for sx in [-1.0, 1.0]:
			var pts := []
			for k in range(9):
				var th := lerpf(0.22, th_max, k / 8.0)
				pts.append(T * Vector3(cx + sx * a * widen * sin(th), y - 0.03 * (th / th_max), cz - bz * cos(th)))
			tube(st, pts, r, BONE_COL, 5, rng, 0.12)
	# sternum and spine
	box(st, T, Vector3(cx, top - step * 2.0, cz + bz * 0.95), Vector3(0.011, step * 2.3, 0.006), BONE_COL)
	var vy := top + step
	while vy > y_spine - 0.02:
		box(st, T, Vector3(cx, vy, cz - bz * 1.02), Vector3(0.02, 0.014, 0.02), BONE_COL.darkened(rng.randf_range(0.0, 0.15)))
		box(st, T, Vector3(cx, vy, cz - bz * 1.02 - 0.022), Vector3(0.006, 0.01, 0.014), BONE_COL)
		vy -= 0.04
	return st.commit()


static func _guts(rig, spine: int, rng: RandomNumberGenerator) -> Mesh:
	var hips: int = rig.b("Hips")
	if hips < 0:
		return null
	var origin: Vector3 = rig._rest_g[spine].origin
	var y_hips: float = ((rig.Ci * (rig._rest_g[hips].origin - origin)) * rig.unit).y
	var sec := _section(rig, origin, y_hips * 0.6, 0.06)
	if sec.is_empty():
		return null
	var lo: Vector3 = sec["lo"]
	var hi: Vector3 = sec["hi"]
	var cx := (lo.x + hi.x) * 0.5
	var cz := (lo.z + hi.z) * 0.5
	var hw := (hi.x - lo.x) * 0.5 * 0.62
	var hd := (hi.z - lo.z) * 0.5
	var T := _frame(rig, origin)
	var st := _begin()
	# small bowel: a coil packed into the front of the belly, two loops thick
	for layer in range(2):
		var pts := []
		var zf := cz + hd * (0.32 if layer == 0 else 0.05)
		var steps := 46
		for k in range(steps):
			var t := float(k) / (steps - 1)
			var ang := t * TAU * 3.3 + layer * 1.3
			var rr := hw * (0.35 + 0.6 * (0.5 + 0.5 * sin(t * PI * 2.6 + layer)))
			pts.append(T * Vector3(cx + cos(ang) * rr, lerpf(0.03, y_hips * 0.55, t) + sin(ang * 2.0) * 0.012, zf + sin(ang) * hd * 0.25))
		tube(st, pts, 0.021 / rig.unit, GUT, 6, rng, 0.25)
	return st.commit()


static func _long_bone(rig, b0: int, b1: int, r_m: float, rng: RandomNumberGenerator) -> Mesh:
	var p0: Vector3 = rig._rest_g[b0].origin
	var p1: Vector3 = rig._rest_g[b1].origin
	var a := p0.lerp(p1, 0.1)
	var c := p0.lerp(p1, 0.9)
	var r: float = r_m / rig.unit
	var st := _begin()
	var pts := []
	for k in range(5):
		var t := k / 4.0
		pts.append(a.lerp(c, t))
	tube(st, pts, r, BONE_COL, 6, rng, 0.1)
	var T := Transform3D(rig.C * Basis.from_scale(Vector3.ONE / rig.unit), Vector3.ZERO)
	for e in [a, c]:
		ellipsoid(st, Transform3D(Basis.IDENTITY, e) * T, Vector3.ZERO, Vector3.ONE * r_m * 1.55, BONE_COL, 7, 4, rng, 0.08)
	return st.commit()

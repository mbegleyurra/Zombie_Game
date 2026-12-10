extends RefCounted
## Mesh + texture helpers for the procedural armour models (tools/armor/build_armor_models.gd). Build-time only: the
## game loads the saved assets/armor/models/*.scn and never runs this.
##
## Everything is built into one ArrayMesh per material through Mesh builders (MB). Units are Kenney Mini character
## bone units (x ~2.38 = metres on the 1.8 m survivor): helmets in head-bone space, body armour in torso-bone space,
## +Z = front (face / chest), +Y = up.


## Accumulates triangles for one material (smooth normals per part, flat normals optional).
class MB:
	var st := SurfaceTool.new()
	var count := 0
	var mat: Material

	func _init(m: Material) -> void:
		mat = m
		st.begin(Mesh.PRIMITIVE_TRIANGLES)

	## One triangle with explicit normals and uvs (counter-clockwise seen from the normal side in Godot = clockwise
	## winding front face; we pass a, b, c in the order Godot treats as front: a, c, b reversed handled by caller).
	func tri(a: Vector3, b: Vector3, c: Vector3, na: Vector3, nb: Vector3, nc: Vector3,
			ua := Vector2.ZERO, ub := Vector2.ZERO, uc := Vector2.ZERO, col := Color.WHITE) -> void:
		st.set_color(col)
		st.set_normal(na)
		st.set_uv(ua)
		st.add_vertex(a)
		st.set_normal(nb)
		st.set_uv(ub)
		st.add_vertex(b)
		st.set_normal(nc)
		st.set_uv(uc)
		st.add_vertex(c)
		count += 3

	## Flat triangle, normal from the winding (front face = clockwise seen from outside, Godot convention).
	func ftri(a: Vector3, b: Vector3, c: Vector3, ua := Vector2.ZERO, ub := Vector2.ZERO, uc := Vector2.ZERO,
			col := Color.WHITE) -> void:
		var n := (c - a).cross(b - a).normalized()
		tri(a, b, c, n, n, n, ua, ub, uc, col)

	func quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3, ua := Vector2(0, 0), ub := Vector2(1, 0),
			uc := Vector2(1, 1), ud := Vector2(0, 1), col := Color.WHITE) -> void:
		# a b c d go round the quad; front face is the side from which a->b->c->d looks clockwise
		ftri(a, b, c, ua, ub, uc, col)
		ftri(a, c, d, ua, uc, ud, col)

	func commit_to(mesh: ArrayMesh) -> void:
		if count == 0:
			return
		mesh = st.commit(mesh)
		mesh.surface_set_material(mesh.get_surface_count() - 1, mat)


## Grid surface from a point function f(u, v) (u, v in 0..1). Smooth normals from the grid neighbours; `outward`
## flips the winding. uv = (u * uscale, v * vscale). `xf` transforms the points and normals.
static func grid(mb: MB, f: Callable, nu: int, nv: int, xf := Transform3D.IDENTITY, flip := false,
		uscale := 1.0, vscale := 1.0, wrap_u := false) -> void:
	var pts: Array = []
	for j in nv + 1:
		var row: Array = []
		for i in nu + 1:
			row.append(xf * (f.call(float(i) / nu, float(j) / nv) as Vector3))
		pts.append(row)
	var nrm: Array = []
	for j in nv + 1:
		var row: Array = []
		for i in nu + 1:
			var i0 := i - 1
			var i1 := i + 1
			if wrap_u:
				i0 = (i0 + nu) % nu if i0 < 0 else i0
				i1 = i1 % nu if i1 > nu else i1
			i0 = clampi(i0, 0, nu)
			i1 = clampi(i1, 0, nu)
			var j0 := clampi(j - 1, 0, nv)
			var j1 := clampi(j + 1, 0, nv)
			var du: Vector3 = pts[j][i1] - pts[j][i0]
			var dv: Vector3 = pts[j1][i] - pts[j0][i]
			var n := du.cross(dv)
			if n.length_squared() < 1e-14:
				n = Vector3.UP
			n = n.normalized()
			row.append(-n if flip else n)
		nrm.append(row)
	for j in nv:
		for i in nu:
			var a: Vector3 = pts[j][i]
			var b: Vector3 = pts[j][i + 1]
			var c: Vector3 = pts[j + 1][i + 1]
			var d: Vector3 = pts[j + 1][i]
			var na: Vector3 = nrm[j][i]
			var nb: Vector3 = nrm[j][i + 1]
			var nc: Vector3 = nrm[j + 1][i + 1]
			var nd: Vector3 = nrm[j + 1][i]
			var ua := Vector2(float(i) / nu * uscale, float(j) / nv * vscale)
			var ub := Vector2(float(i + 1) / nu * uscale, float(j) / nv * vscale)
			var uc := Vector2(float(i + 1) / nu * uscale, float(j + 1) / nv * vscale)
			var ud := Vector2(float(i) / nu * uscale, float(j + 1) / nv * vscale)
			# du x dv is the normal; Godot front faces are clockwise seen from the normal side
			if not flip:
				mb.tri(a, c, b, na, nc, nb, ua, uc, ub)
				mb.tri(a, d, c, na, nd, nc, ua, ud, uc)
			else:
				mb.tri(a, b, c, na, nb, nc, ua, ub, uc)
				mb.tri(a, c, d, na, nc, nd, ua, uc, ud)


## Tube swept along `path` with radius r (float or Array of floats per point), `sides` segments. Smooth.
static func tube(mb: MB, path: PackedVector3Array, r, sides := 8, closed := false, caps := true,
		flatten := 1.0, up_hint := Vector3.UP) -> void:
	var n := path.size()
	if n < 2:
		return
	var rings: Array = []
	var norms: Array = []
	for i in n:
		var t: Vector3
		if closed:
			t = (path[(i + 1) % n] - path[(i - 1 + n) % n]).normalized()
		else:
			t = (path[mini(i + 1, n - 1)] - path[maxi(i - 1, 0)]).normalized()
		var side := t.cross(up_hint)
		if side.length_squared() < 1e-6:
			side = t.cross(Vector3.RIGHT)
		side = side.normalized()
		var up := side.cross(t).normalized()
		var rad: float = float(r[i]) if r is Array else float(r)
		var ring: Array = []
		var nr: Array = []
		for k in sides:
			var a := TAU * float(k) / sides
			var d := side * cos(a) + up * sin(a) * flatten
			ring.append(path[i] + d * rad)
			nr.append((side * cos(a) + up * sin(a) / maxf(flatten, 0.05)).normalized())
		rings.append(ring)
		norms.append(nr)
	var segs := n if closed else n - 1
	for i in segs:
		var i2 := (i + 1) % n
		for k in sides:
			var k2 := (k + 1) % sides
			var a: Vector3 = rings[i][k]
			var b: Vector3 = rings[i][k2]
			var c: Vector3 = rings[i2][k2]
			var d: Vector3 = rings[i2][k]
			var uva := Vector2(float(k) / sides, float(i) / segs)
			var uvc := Vector2(float(k + 1) / sides, float(i + 1) / segs)
			mb.tri(a, b, c, norms[i][k], norms[i][k2], norms[i2][k2], uva, Vector2(uvc.x, uva.y), uvc)
			mb.tri(a, c, d, norms[i][k], norms[i2][k2], norms[i2][k], uva, uvc, Vector2(uva.x, uvc.y))
	if caps and not closed:
		for e in [0, n - 1]:
			var ctr: Vector3 = path[e]
			var t2 := (path[1] - path[0]).normalized() if e == 0 else (path[n - 1] - path[n - 2]).normalized()
			var nn := -t2 if e == 0 else t2
			for k in sides:
				var a: Vector3 = rings[e][k]
				var b: Vector3 = rings[e][(k + 1) % sides]
				if e == 0:
					mb.tri(ctr, b, a, nn, nn, nn)
				else:
					mb.tri(ctr, a, b, nn, nn, nn)


## Box with chamfered edges (bevel b), centred at xf origin. uv: planar per face (0..1).
static func bevel_box(mb: MB, size: Vector3, b: float, xf := Transform3D.IDENTITY, col := Color.WHITE) -> void:
	var h := size * 0.5
	b = minf(b, minf(h.x, minf(h.y, h.z)) * 0.95)
	# 6 main faces inset by b, 12 edge chamfers, 8 corner triangles
	var faces := [
		[Vector3.RIGHT, Vector3.UP, Vector3.BACK], [Vector3.LEFT, Vector3.UP, Vector3.FORWARD],
		[Vector3.UP, Vector3.BACK, Vector3.RIGHT], [Vector3.DOWN, Vector3.FORWARD, Vector3.RIGHT],
		[Vector3.BACK, Vector3.UP, Vector3.LEFT], [Vector3.FORWARD, Vector3.UP, Vector3.RIGHT],
	]
	var corner := func(sx: float, sy: float, sz: float, ax: int) -> Vector3:
		var p := Vector3(sx * h.x, sy * h.y, sz * h.z)
		var q := Vector3(sx * (h.x - b), sy * (h.y - b), sz * (h.z - b))
		q[ax] = p[ax]
		return q
	# main faces
	for ax in 3:
		for s in [-1.0, 1.0]:
			var pts: Array = []
			for c in [[-1, -1], [1, -1], [1, 1], [-1, 1]]:
				var v := Vector3.ZERO
				var o := [0, 1, 2]
				o.erase(ax)
				v[ax] = s
				v[o[0]] = c[0]
				v[o[1]] = c[1]
				pts.append(corner.call(v.x, v.y, v.z, ax))
			var n := Vector3.ZERO
			n[ax] = s
			_poly(mb, pts, n, xf, col)
	# edges: for each pair of axes
	for a1 in 3:
		for a2 in range(a1 + 1, 3):
			var a3 := 3 - a1 - a2
			for s1 in [-1.0, 1.0]:
				for s2 in [-1.0, 1.0]:
					var pts: Array = []
					for s3 in [-1.0, 1.0]:
						var v := Vector3.ZERO
						v[a1] = s1
						v[a2] = s2
						v[a3] = s3
						pts.append(corner.call(v.x, v.y, v.z, a1))
					for s3 in [1.0, -1.0]:
						var v := Vector3.ZERO
						v[a1] = s1
						v[a2] = s2
						v[a3] = s3
						pts.append(corner.call(v.x, v.y, v.z, a2))
					var n := Vector3.ZERO
					n[a1] = s1
					n[a2] = s2
					_poly(mb, pts, n.normalized(), xf, col)
	# corners
	for sx in [-1.0, 1.0]:
		for sy in [-1.0, 1.0]:
			for sz in [-1.0, 1.0]:
				var pts := [corner.call(sx, sy, sz, 0), corner.call(sx, sy, sz, 1), corner.call(sx, sy, sz, 2)]
				_poly(mb, pts, Vector3(sx, sy, sz).normalized(), xf, col)


## Convex polygon (any winding) facing normal n; fan triangulated, planar uv from the dominant axes.
static func _poly(mb: MB, pts: Array, n: Vector3, xf: Transform3D, col := Color.WHITE) -> void:
	var c := Vector3.ZERO
	for p in pts:
		c += p
	c /= pts.size()
	# sort around n
	var t: Vector3 = (pts[0] - c).normalized()
	var bt := n.cross(t)
	var arr: Array = []
	for p in pts:
		var d: Vector3 = p - c
		arr.append([atan2(d.dot(bt), d.dot(t)), p])
	arr.sort_custom(func(x, y) -> bool: return x[0] < y[0])
	var wn := (xf.basis * n).normalized()
	var ax_u := t
	var ax_v := bt
	for i in arr.size():
		var a: Vector3 = arr[i][1]
		var b2: Vector3 = arr[(i + 1) % arr.size()][1]
		var ua := Vector2(a.dot(ax_u), a.dot(ax_v)) * 4.0
		var ub := Vector2(b2.dot(ax_u), b2.dot(ax_v)) * 4.0
		var uc := Vector2(c.dot(ax_u), c.dot(ax_v)) * 4.0
		# counter-clockwise around n -> Godot front face needs clockwise from the normal side: c, b, a
		mb.tri(xf * c, xf * b2, xf * a, wn, wn, wn, uc, ub, ua, col)


## Small dome rivet / bolt head at p facing n.
static func rivet(mb: MB, p: Vector3, n: Vector3, r: float, sides := 7) -> void:
	n = n.normalized()
	var t := n.cross(Vector3.UP if absf(n.y) < 0.9 else Vector3.RIGHT).normalized()
	var bt := n.cross(t)
	var top := p + n * r * 0.6
	var ring: Array = []
	for k in sides:
		var a := TAU * k / sides
		ring.append(p + (t * cos(a) + bt * sin(a)) * r - n * r * 0.15)
	var mid: Array = []
	for k in sides:
		var a := TAU * (k + 0.5) / sides
		mid.append(p + (t * cos(a) + bt * sin(a)) * r * 0.7 + n * r * 0.4)
	for k in sides:
		var a: Vector3 = ring[k]
		var b: Vector3 = ring[(k + 1) % sides]
		var m: Vector3 = mid[k]
		var na := (a - p).normalized()
		var nb := (b - p).normalized()
		var nm := ((m - p).normalized() + n).normalized()
		mb.tri(a, m, b, na, nm, nb)
		var m2: Vector3 = mid[(k + 1) % sides]
		var nm2 := ((m2 - p).normalized() + n).normalized()
		mb.tri(b, m2, m, nb, nm2, nm)
		mb.tri(m, top, m2, nm, n, nm2)


## Flat extruded plate from a 2D outline (in the plate's u/v plane), bent: point(u, v, w) maps plate coordinates
## (w = 0 front face, w = -thickness back face) to 3D. Front gets planar uv from the outline bounds (decals).
static func plate(mb: MB, outline: PackedVector2Array, thickness: float, point: Callable, subdiv := 6,
		back_mb: MB = null, edge_mb: MB = null) -> void:
	var lo := outline[0]
	var hi := outline[0]
	for p in outline:
		lo = Vector2(minf(lo.x, p.x), minf(lo.y, p.y))
		hi = Vector2(maxf(hi.x, p.x), maxf(hi.y, p.y))
	var size := hi - lo
	# subdivide the outline edges so bending is smooth
	var ol := PackedVector2Array()
	for i in outline.size():
		var a := outline[i]
		var b := outline[(i + 1) % outline.size()]
		var segs := maxi(1, int(ceil(a.distance_to(b) / maxf(size.x, size.y) * subdiv)))
		for s in segs:
			ol.append(a.lerp(b, float(s) / segs))
	# interior grid points for a smooth bend: triangulate a grid clipped to the outline
	var pts := PackedVector2Array(ol)
	var gx := subdiv
	var gy := subdiv
	for i in range(1, gx):
		for j in range(1, gy):
			var q := lo + Vector2(size.x * i / gx, size.y * j / gy)
			if Geometry2D.is_point_in_polygon(q, outline):
				# keep away from the outline
				var near := false
				for o in ol:
					if o.distance_to(q) < minf(size.x, size.y) / subdiv * 0.45:
						near = true
						break
				if not near:
					pts.append(q)
	var tris := Geometry2D.triangulate_delaunay(pts)
	var fm: MB = mb
	var bm: MB = back_mb if back_mb != null else mb
	var em: MB = edge_mb if edge_mb != null else mb
	var eps := 0.002
	for k in range(0, tris.size(), 3):
		var a := pts[tris[k]]
		var b := pts[tris[k + 1]]
		var c := pts[tris[k + 2]]
		var cen := (a + b + c) / 3.0
		if not Geometry2D.is_point_in_polygon(cen, outline):
			continue
		var uva := Vector2((a.x - lo.x) / size.x, 1.0 - (a.y - lo.y) / size.y)
		var uvb := Vector2((b.x - lo.x) / size.x, 1.0 - (b.y - lo.y) / size.y)
		var uvc := Vector2((c.x - lo.x) / size.x, 1.0 - (c.y - lo.y) / size.y)
		var fa: Vector3 = point.call(a.x, a.y, 0.0)
		var fb: Vector3 = point.call(b.x, b.y, 0.0)
		var fc: Vector3 = point.call(c.x, c.y, 0.0)
		var na := _pn(point, a, eps)
		var nb := _pn(point, b, eps)
		var nc := _pn(point, c, eps)
		var ccw := (b - a).cross(c - a) > 0.0
		if ccw:
			fm.tri(fa, fc, fb, na, nc, nb, uva, uvc, uvb)
		else:
			fm.tri(fa, fb, fc, na, nb, nc, uva, uvb, uvc)
		var ba: Vector3 = point.call(a.x, a.y, -thickness)
		var bb: Vector3 = point.call(b.x, b.y, -thickness)
		var bc: Vector3 = point.call(c.x, c.y, -thickness)
		if ccw:
			bm.tri(ba, bb, bc, -na, -nb, -nc, uva, uvb, uvc)
		else:
			bm.tri(ba, bc, bb, -na, -nc, -nb, uva, uvc, uvb)
	# rim
	var ccw_outline := _signed_area(ol) > 0.0
	for i in ol.size():
		var a := ol[i]
		var b := ol[(i + 1) % ol.size()]
		var fa: Vector3 = point.call(a.x, a.y, 0.0)
		var fb: Vector3 = point.call(b.x, b.y, 0.0)
		var ba: Vector3 = point.call(a.x, a.y, -thickness)
		var bb: Vector3 = point.call(b.x, b.y, -thickness)
		if ccw_outline:
			em.quad(fa, fb, bb, ba, Vector2(0, 0), Vector2(0.3, 0), Vector2(0.3, 0.05), Vector2(0, 0.05))
		else:
			em.quad(fa, ba, bb, fb, Vector2(0, 0), Vector2(0, 0.05), Vector2(0.3, 0.05), Vector2(0.3, 0))


static func _pn(point: Callable, p: Vector2, eps: float) -> Vector3:
	var o: Vector3 = point.call(p.x, p.y, 0.0)
	var du: Vector3 = point.call(p.x + eps, p.y, 0.0) - o
	var dv: Vector3 = point.call(p.x, p.y + eps, 0.0) - o
	return du.cross(dv).normalized()


static func _signed_area(poly: PackedVector2Array) -> float:
	var a := 0.0
	for i in poly.size():
		var p := poly[i]
		var q := poly[(i + 1) % poly.size()]
		a += p.x * q.y - q.x * p.y
	return a * 0.5


## Rounded-rectangle outline (corner radius r) for plates.
static func rrect(w: float, h: float, r: float, seg := 4) -> PackedVector2Array:
	var out := PackedVector2Array()
	var cs := [Vector2(w * 0.5 - r, h * 0.5 - r), Vector2(-w * 0.5 + r, h * 0.5 - r), Vector2(-w * 0.5 + r, -h * 0.5 + r),
		Vector2(w * 0.5 - r, -h * 0.5 + r)]
	for ci in 4:
		for s in seg + 1:
			var a := PI * 0.5 * ci + PI * 0.5 * float(s) / seg
			out.append(cs[ci] + Vector2(cos(a), sin(a)) * r)
	return out


# ------------------------------------------------------------------ textures

static func noise(seed_: int, freq: float, octaves := 4, kind := FastNoiseLite.TYPE_SIMPLEX_SMOOTH) -> FastNoiseLite:
	var n := FastNoiseLite.new()
	n.seed = seed_
	n.frequency = freq
	n.noise_type = kind
	n.fractal_octaves = octaves
	return n


## Seamless 0..1 noise field as a float array w*h (tileable, for triplanar textures).
static func field(n: FastNoiseLite, w: int, h: int) -> PackedFloat32Array:
	var img := n.get_seamless_image(w, h, false, false, 0.15)
	var out := PackedFloat32Array()
	out.resize(w * h)
	for y in h:
		for x in w:
			out[y * w + x] = img.get_pixel(x, y).r
	return out


static func tex(img: Image) -> ImageTexture:
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


## Worn paint: base colour, scuffs that show `under`, dirt, fine scratches. Tileable.
static func paint_image(base: Color, under: Color, seed_: int, scuff := 0.5, dirt := 0.5, size := 256) -> Image:
	var img := Image.create(size, size, false, Image.FORMAT_RGB8)
	var f1 := field(noise(seed_, 0.02, 5), size, size)
	var f2 := field(noise(seed_ + 7, 0.06, 3), size, size)
	var f3 := field(noise(seed_ + 13, 0.2, 2, FastNoiseLite.TYPE_CELLULAR), size, size)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_
	for y in size:
		for x in size:
			var i := y * size + x
			var c := base.lerp(base * 0.85, f2[i])
			var s := smoothstep(0.7 - scuff * 0.06, 0.73 - scuff * 0.06, f1[i] * 0.75 + f3[i] * 0.25)
			c = c.lerp(under, s)
			var d := smoothstep(0.35, 0.8, f2[i]) * dirt
			c = c.lerp(Color(0.25, 0.2, 0.14), d * 0.55)
			img.set_pixel(x, y, Color(c.r, c.g, c.b))
	# scratches: short bright strokes
	for _k in int(40 * scuff):
		var p := Vector2(rng.randf() * size, rng.randf() * size)
		var a := rng.randf() * TAU
		var l := rng.randf_range(6, 26)
		for t in int(l):
			var q := p + Vector2(cos(a), sin(a)) * t
			var xx := posmod(int(q.x), size)
			var yy := posmod(int(q.y), size)
			img.set_pixel(xx, yy, img.get_pixel(xx, yy).lerp(under.lightened(0.25), 0.7))
	return img


static func rust_image(seed_: int, size := 256) -> Image:
	var img := Image.create(size, size, false, Image.FORMAT_RGB8)
	var f1 := field(noise(seed_, 0.025, 5), size, size)
	var f2 := field(noise(seed_ + 3, 0.09, 3), size, size)
	var f3 := field(noise(seed_ + 9, 0.3, 2), size, size)
	var steel := Color(0.42, 0.42, 0.42)
	var rust := Color(0.45, 0.22, 0.09)
	var dark := Color(0.22, 0.12, 0.06)
	for y in size:
		for x in size:
			var i := y * size + x
			var r := smoothstep(0.35, 0.6, f1[i] * 0.75 + f2[i] * 0.25)
			var c := steel.lerp(steel * 0.8, f3[i]).lerp(rust.lerp(dark, f2[i]), r)
			c = c.lerp(Color(0.6, 0.35, 0.15), smoothstep(0.7, 0.85, f3[i]) * r * 0.5)
			img.set_pixel(x, y, c)
	return img


static func fabric_image(base: Color, seed_: int, size := 256) -> Image:
	var img := Image.create(size, size, false, Image.FORMAT_RGB8)
	var f1 := field(noise(seed_, 0.03, 4), size, size)
	for y in size:
		for x in size:
			var weave := 0.92 + 0.08 * float(((x / 2) + (y / 2)) % 2)
			var c := base * weave
			c = c.lerp(Color(0.3, 0.26, 0.2), smoothstep(0.55, 0.85, f1[y * size + x]) * 0.5)
			img.set_pixel(x, y, Color(c.r, c.g, c.b))
	return img


static func leather_image(seed_: int, size := 256) -> Image:
	var img := Image.create(size, size, false, Image.FORMAT_RGB8)
	var f1 := field(noise(seed_, 0.04, 5), size, size)
	var f2 := field(noise(seed_ + 5, 0.15, 2, FastNoiseLite.TYPE_CELLULAR), size, size)
	var base := Color(0.33, 0.2, 0.11)
	for y in size:
		for x in size:
			var i := y * size + x
			var c := base.lerp(Color(0.2, 0.12, 0.07), f1[i]).lerp(Color(0.45, 0.32, 0.2), smoothstep(0.75, 0.9, f2[i]) * 0.6)
			img.set_pixel(x, y, c)
	return img


static func tape_image(seed_: int, size := 128) -> Image:
	var img := Image.create(size, size, false, Image.FORMAT_RGB8)
	var f1 := field(noise(seed_, 0.08, 3, FastNoiseLite.TYPE_CELLULAR), size, size)
	var f2 := field(noise(seed_ + 1, 0.03, 3), size, size)
	for y in size:
		for x in size:
			var i := y * size + x
			var v := 0.55 + 0.25 * f1[i] - 0.15 * smoothstep(0.6, 0.9, f2[i])
			var fibre := 0.97 + 0.03 * float(x % 3 == 0)
			img.set_pixel(x, y, Color(v * fibre, v * fibre, v * fibre * 1.02))
	return img


static func rubber_image(seed_: int, size := 128) -> Image:
	var img := Image.create(size, size, false, Image.FORMAT_RGB8)
	var f1 := field(noise(seed_, 0.05, 4), size, size)
	for y in size:
		for x in size:
			var v := 0.08 + 0.06 * f1[y * size + x]
			img.set_pixel(x, y, Color(v, v, v * 1.05).lerp(Color(0.3, 0.25, 0.18), smoothstep(0.65, 0.9, f1[y * size + x]) * 0.4))
	return img


static func mat(albedo: Texture2D, rough := 0.8, metal := 0.0, triplanar := true, scale := 3.0, tint := Color.WHITE) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_texture = albedo
	m.albedo_color = tint
	m.roughness = rough
	m.metallic = metal
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	if triplanar:
		m.uv1_triplanar = true
		m.uv1_scale = Vector3.ONE * scale
	return m


static func solid(c: Color, rough := 0.7, metal := 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	m.metallic = metal
	return m

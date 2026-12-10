extends SceneTree
## Builds the six armour models into assets/armor/models/<id>.scn (procedural geometry + generated textures, all
## original work, CC0 - see assets/armor/LICENSE.txt). Re-runnable; deterministic.
##   godot --headless --path . --script res://tools/armor/build_armor_models.gd
## Units: Kenney Mini bone units. Helmets in head-bone space (y = 0 at the jaw line, skull top 0.333, face +Z),
## body armour in torso-bone space (torso block x +-0.151, y 0..0.187, z -0.134..0.148, chest +Z).

const AM = preload("res://tools/armor/armor_mesh.gd")
const OUT := "res://assets/armor/models/"

## Canonical skull (PlayerModel.ARMOR_HEAD) and shell clearance.
const SKX := 0.215
const SKZ := 0.172
const SKTOP := 0.333


func _initialize() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	_save("helmet_riot", _helmet_riot())
	_save("helmet_scrap", _helmet_scrap())
	_save("helmet_moto", _helmet_moto())
	_save("armor_police_vest", _vest_police())
	_save("armor_scrap_plate", _vest_scrap())
	_save("armor_tire", _vest_tire())
	# ground pickups: the same vests lying flat (front panel up, back panel underneath, straps loose at the sides)
	_flat = true
	_save("armor_police_vest_ground", _vest_police())
	_save("armor_scrap_plate_ground", _vest_scrap())
	_save("armor_tire_ground", _vest_tire())
	_flat = false
	quit()


func _save(id: String, builders: Array) -> void:
	var mesh := ArrayMesh.new()
	for mb in builders:
		(mb as AM.MB).commit_to(mesh)
	var root := Node3D.new()
	root.name = id
	var mi := MeshInstance3D.new()
	mi.name = "Mesh"
	mi.mesh = mesh
	root.add_child(mi)
	mi.owner = root
	var ps := PackedScene.new()
	ps.pack(root)
	var err := ResourceSaver.save(ps, OUT + id + ".scn", ResourceSaver.FLAG_COMPRESS)
	print("saved %s (%d surfaces, aabb %s) err=%d" % [id, mesh.get_surface_count(), mesh.get_aabb(), err])
	root.free()


# ================================================================== shells

## Superellipse point for azimuth th (0 = +Z front, +PI/2 = +X).
static func _se(th: float, ax: float, az: float, n: float) -> Vector2:
	var s := sin(th)
	var c := cos(th)
	return Vector2(ax * signf(s) * pow(absf(s), 2.0 / n), az * signf(c) * pow(absf(c), 2.0 / n))


## Helmet shell point: azimuth th, row parameter v (0 = rim, 1 = crown). Wall from hmin(th) up to y_eq, then a
## superellipsoid dome to `top`. `grow` offsets everything outward (inner liner = negative).
static func _shell_pt(th: float, v: float, hmin: Callable, p: Dictionary, grow := 0.0) -> Vector3:
	var ax: float = p["ax"] + grow
	var az: float = p["az"] + grow
	var top: float = p["top"] + grow
	var yeq: float = p["yeq"]
	var wall_frac: float = p.get("wall_frac", 0.4)
	var h0: float = hmin.call(th)
	var y: float
	var f: float
	if v <= wall_frac and h0 < yeq:
		var t := v / wall_frac
		y = lerpf(h0, yeq, t)
		f = 1.0 + float(p.get("flare", 0.12)) * (yeq - y)
	else:
		var a := (v - wall_frac) / (1.0 - wall_frac) * PI * 0.5 if h0 < yeq else v * PI * 0.5
		var pe: float = p.get("dome_p", 2.4)
		var base_y := yeq if h0 < yeq else h0
		y = base_y + (top - base_y) * pow(sin(a), 2.0 / pe)
		f = pow(maxf(cos(a), 0.0), 2.0 / pe)
	var q := _se(th, ax, az, p.get("n", 3.0)) * f
	return Vector3(q.x, y, q.y + float(p.get("zoff", 0.0)))


## Grid over (th, v) with an optional hole mask(th_mid, v_mid) -> true = skip. th spans th0..th1.
static func _shell(mb: AM.MB, nu: int, rows: PackedFloat32Array, fn: Callable, flip := false,
		mask := Callable(), th0 := -PI, th1 := PI, uv_u := 4.0, uv_v := 2.0) -> void:
	var nv := rows.size() - 1
	var pts: Array = []
	for j in nv + 1:
		var row: Array = []
		for i in nu + 1:
			row.append(fn.call(lerpf(th0, th1, float(i) / nu), rows[j]))
		pts.append(row)
	var nrm: Array = []
	var full := is_equal_approx(th1 - th0, TAU)
	for j in nv + 1:
		var row: Array = []
		for i in nu + 1:
			var i0 := i - 1
			var i1 := i + 1
			if full:
				if i0 < 0:
					i0 = nu - 1
				if i1 > nu:
					i1 = 1
			i0 = clampi(i0, 0, nu)
			i1 = clampi(i1, 0, nu)
			var du: Vector3 = pts[j][i1] - pts[j][i0]
			var j0 := clampi(j - 1, 0, nv)
			var j1 := clampi(j + 1, 0, nv)
			var dv: Vector3 = pts[j1][i] - pts[j0][i]
			var n := du.cross(dv)
			if n.length_squared() < 1e-12 or j == nv:
				n = Vector3.UP
			n = n.normalized()
			row.append(-n if flip else n)
		nrm.append(row)
	for j in nv:
		for i in nu:
			var thm := lerpf(th0, th1, (i + 0.5) / nu)
			var vm := (rows[j] + rows[j + 1]) * 0.5
			if mask.is_valid() and bool(mask.call(thm, vm)):
				continue
			var a: Vector3 = pts[j][i]
			var b: Vector3 = pts[j][i + 1]
			var c: Vector3 = pts[j + 1][i + 1]
			var d: Vector3 = pts[j + 1][i]
			var ua := Vector2(float(i) / nu * uv_u, rows[j] * uv_v)
			var ub := Vector2(float(i + 1) / nu * uv_u, rows[j] * uv_v)
			var uc := Vector2(float(i + 1) / nu * uv_u, rows[j + 1] * uv_v)
			var ud := Vector2(float(i) / nu * uv_u, rows[j + 1] * uv_v)
			# outward normal = du x dv (u runs +X-wards from the front, v up); Godot front faces are clockwise
			if flip:
				mb.tri(a, b, c, nrm[j][i], nrm[j][i + 1], nrm[j + 1][i + 1], ua, ub, uc)
				mb.tri(a, c, d, nrm[j][i], nrm[j + 1][i + 1], nrm[j + 1][i], ua, uc, ud)
			else:
				mb.tri(a, c, b, nrm[j][i], nrm[j + 1][i + 1], nrm[j][i + 1], ua, uc, ub)
				mb.tri(a, d, c, nrm[j][i], nrm[j + 1][i], nrm[j + 1][i + 1], ua, ud, uc)


static func _rows(n_wall: int, n_dome: int, wall_frac := 0.4) -> PackedFloat32Array:
	var r := PackedFloat32Array()
	for k in n_wall:
		r.append(wall_frac * float(k) / n_wall)
	for k in n_dome + 1:
		r.append(wall_frac + (1.0 - wall_frac) * float(k) / n_dome)
	return r


static func _rim_path(fn: Callable, v: float, nu: int, th0 := -PI, th1 := PI, closed := true) -> PackedVector3Array:
	var out := PackedVector3Array()
	var n := nu if closed else nu + 1
	for i in n:
		out.append(fn.call(lerpf(th0, th1, float(i) / nu), v))
	return out


## Shell surface normal (approx) at (th, v).
static func _shell_n(fn: Callable, th: float, v: float) -> Vector3:
	var e := 0.002
	var p: Vector3 = fn.call(th, v)
	var du: Vector3 = fn.call(th + e, v) - p
	var dv: Vector3 = fn.call(th, minf(v + e, 1.0)) - fn.call(th, maxf(v - e, 0.0))
	return du.cross(dv).normalized()


# ================================================================== bitmap font (decals)

const FONT := {
	"P": ["1110", "1001", "1001", "1110", "1000", "1000", "1000"],
	"O": ["0110", "1001", "1001", "1001", "1001", "1001", "0110"],
	"L": ["1000", "1000", "1000", "1000", "1000", "1000", "1111"],
	"I": ["111", "010", "010", "010", "010", "010", "111"],
	"C": ["0111", "1000", "1000", "1000", "1000", "1000", "0111"],
	"E": ["1111", "1000", "1000", "1110", "1000", "1000", "1111"],
	"S": ["0111", "1000", "1000", "0110", "0001", "0001", "1110"],
	"T": ["11111", "00100", "00100", "00100", "00100", "00100", "00100"],
	"D": ["1110", "1001", "1001", "1001", "1001", "1001", "1110"],
	"A": ["0110", "1001", "1001", "1111", "1001", "1001", "1001"],
	"4": ["0010", "0110", "1010", "1111", "0010", "0010", "0010"],
	"X": ["1001", "1001", "0110", "0110", "0110", "1001", "1001"],
	"7": ["1111", "0001", "0010", "0010", "0100", "0100", "0100"],
	"R": ["1110", "1001", "1001", "1110", "1010", "1001", "1001"],
	"-": ["000", "000", "000", "111", "000", "000", "000"],
	" ": ["00", "00", "00", "00", "00", "00", "00"],
}


## Draws `text` centred in rect (pixels) of img with colour c; cell = pixel size of one font dot.
static func _text(img: Image, text: String, rect: Rect2i, c: Color, cell: int) -> void:
	var w := 0
	for ch in text:
		w += (FONT.get(ch, FONT[" "])[0] as String).length() + 1
	w -= 1
	var x0 := rect.position.x + (rect.size.x - w * cell) / 2
	var y0 := rect.position.y + (rect.size.y - 7 * cell) / 2
	for ch in text:
		var g: Array = FONT.get(ch, FONT[" "])
		for gy in 7:
			var row: String = g[gy]
			for gx in row.length():
				if row[gx] == "1":
					img.fill_rect(Rect2i(x0 + gx * cell, y0 + gy * cell, cell, cell), c)
		x0 += ((g[0] as String).length() + 1) * cell


## Grunge pass over a decal image: scratches, chips showing `under`, dirt.
static func _grunge(img: Image, seed_: int, under: Color, amount := 0.5) -> void:
	var w := img.get_width()
	var h := img.get_height()
	var n := AM.noise(seed_, 0.03, 5)
	var n2 := AM.noise(seed_ + 2, 0.12, 2, FastNoiseLite.TYPE_CELLULAR)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_
	for y in h:
		for x in w:
			var c := img.get_pixel(x, y)
			var a := n.get_noise_2d(x, y) * 0.5 + 0.5
			var b := n2.get_noise_2d(x, y) * 0.5 + 0.5
			if a * 0.7 + b * 0.3 > 0.78 - amount * 0.12:
				c = under.lerp(under * 0.7, b)
			c = c.lerp(Color(0.28, 0.22, 0.15), smoothstep(0.45, 0.85, a) * 0.35 * amount)
			img.set_pixel(x, y, c)
	for _k in int(60 * amount):
		var p := Vector2(rng.randf() * w, rng.randf() * h)
		var ang := rng.randf() * TAU
		var l := rng.randf_range(4, 30)
		for t in int(l):
			var q := p + Vector2(cos(ang), sin(ang)) * t
			if q.x >= 0 and q.y >= 0 and q.x < w and q.y < h:
				img.set_pixelv(Vector2i(q), img.get_pixelv(Vector2i(q)).lerp(under.lightened(0.3), 0.6))


# ================================================================== materials

static var _m: Dictionary = {}


static func _mat(key: String) -> StandardMaterial3D:
	if _m.has(key):
		return _m[key]
	var m: StandardMaterial3D
	match key:
		"riot_paint":
			m = AM.mat(AM.tex(AM.paint_image(Color(0.07, 0.085, 0.13), Color(0.42, 0.42, 0.44), 11, 0.3, 0.6)), 0.45, 0.0, false)
		"foam":
			m = AM.mat(AM.tex(AM.fabric_image(Color(0.08, 0.08, 0.08), 3)), 0.95, 0.0, true, 6.0)
			m.cull_mode = BaseMaterial3D.CULL_DISABLED
		"rubber":
			m = AM.mat(AM.tex(AM.rubber_image(5)), 0.85, 0.0, true, 4.0)
		"visor":
			m = StandardMaterial3D.new()
			var img := Image.create(256, 256, false, Image.FORMAT_RGBA8)
			img.fill(Color(0.55, 0.62, 0.66, 0.28))
			var rng := RandomNumberGenerator.new()
			rng.seed = 77
			for _k in 160:
				var p := Vector2(rng.randf() * 256, rng.randf() * 256)
				var a := rng.randf() * TAU
				for t in int(rng.randf_range(5, 40)):
					var q := Vector2i(p + Vector2(cos(a), sin(a)) * t)
					if q.x >= 0 and q.y >= 0 and q.x < 256 and q.y < 256:
						img.set_pixelv(q, Color(0.85, 0.88, 0.9, 0.6))
			# a crack radiating from an impact point
			var hit := Vector2(170, 150)
			for k in 7:
				var a := TAU * k / 7.0 + rng.randf() * 0.4
				var p := hit
				for t in 60:
					a += rng.randf_range(-0.25, 0.25)
					p += Vector2(cos(a), sin(a))
					var q := Vector2i(p)
					if q.x >= 0 and q.y >= 0 and q.x < 256 and q.y < 256:
						img.set_pixelv(q, Color(0.95, 0.97, 1.0, 0.85))
			m.albedo_texture = AM.tex(img)
			m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			m.cull_mode = BaseMaterial3D.CULL_DISABLED
			m.roughness = 0.08
			m.metallic_specular = 0.9
		"dark_visor":
			m = AM.solid(Color(0.05, 0.06, 0.07, 0.82), 0.06)
			m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			m.cull_mode = BaseMaterial3D.CULL_DISABLED
		"black_plastic":
			m = AM.mat(AM.tex(AM.paint_image(Color(0.06, 0.06, 0.065), Color(0.25, 0.25, 0.26), 21, 0.4, 0.4, 128)), 0.6, 0.0, true, 5.0)
		"steel":
			m = AM.mat(AM.tex(AM.paint_image(Color(0.5, 0.5, 0.52), Color(0.3, 0.28, 0.25), 31, 0.4, 0.6, 128)), 0.45, 0.8, true, 5.0)
		"rust":
			m = AM.mat(AM.tex(AM.rust_image(41)), 0.85, 0.3, true, 3.0)
		"rust2":
			m = AM.mat(AM.tex(AM.rust_image(43)), 0.8, 0.35, true, 4.5)
		"weld":
			m = AM.mat(AM.tex(AM.rust_image(47, 128)), 0.7, 0.4, true, 9.0, Color(0.75, 0.7, 0.68))
		"leather":
			m = AM.mat(AM.tex(AM.leather_image(51)), 0.75, 0.0, true, 3.5)
		"leather_dark":
			m = AM.mat(AM.tex(AM.leather_image(53)), 0.7, 0.0, true, 4.0, Color(0.6, 0.55, 0.55))
		"moto_paint":
			m = AM.mat(AM.tex(AM.paint_image(Color(0.62, 0.07, 0.05), Color(0.82, 0.8, 0.76), 61, 0.35, 0.55)), 0.35, 0.0, false)
		"navy_fabric":
			m = AM.mat(AM.tex(AM.fabric_image(Color(0.1, 0.12, 0.19), 71)), 0.95, 0.0, true, 7.0)
		"olive_fabric":
			m = AM.mat(AM.tex(AM.fabric_image(Color(0.26, 0.27, 0.17), 73)), 0.95, 0.0, true, 7.0)
		"webbing":
			m = AM.mat(AM.tex(AM.fabric_image(Color(0.12, 0.12, 0.11), 75, 128)), 0.9, 0.0, true, 12.0)
		"tape":
			m = AM.mat(AM.tex(AM.tape_image(81)), 0.45, 0.35, true, 8.0)
		"tire":
			m = AM.mat(AM.tex(AM.rubber_image(85)), 0.9, 0.0, true, 5.0)
		"police_patch":
			var img := Image.create(256, 96, false, Image.FORMAT_RGB8)
			img.fill(Color(0.06, 0.07, 0.11))
			_text(img, "POLICE", Rect2i(0, 0, 256, 96), Color(0.92, 0.92, 0.88), 9)
			_grunge(img, 91, Color(0.2, 0.2, 0.22), 0.45)
			m = AM.mat(AM.tex(img), 0.8, 0.0, false)
		"police_decal":
			var img := Image.create(256, 64, false, Image.FORMAT_RGBA8)
			img.fill(Color(0, 0, 0, 0))
			_text(img, "POLICE", Rect2i(0, 0, 256, 64), Color(0.9, 0.9, 0.86, 1.0), 7)
			_grunge(img, 93, Color(0, 0, 0, 0), 0.6)
			img.flip_y()   # the shell grid's v runs upwards
			m = AM.mat(AM.tex(img), 0.5, 0.0, false)
			m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
		"sign_yellow":
			var img := Image.create(256, 256, false, Image.FORMAT_RGB8)
			img.fill(Color(0.93, 0.72, 0.08))
			# the plate is cut from a diamond warning sign: black border along two diagonal edges + part of a symbol
			for y in 256:
				for x in 256:
					var d1 := absf(x - y) / 1.414
					var d2 := absf(x + y - 300) / 1.414
					if (d1 > 120.0 and d1 < 134.0) or (d2 > 118.0 and d2 < 132.0):
						img.set_pixel(x, y, Color(0.05, 0.05, 0.05))
			img.fill_rect(Rect2i(110, 70, 36, 110), Color(0.05, 0.05, 0.05))   # part of a "!" / arrow stem
			img.fill_rect(Rect2i(110, 196, 36, 30), Color(0.05, 0.05, 0.05))
			_grunge(img, 101, Color(0.55, 0.55, 0.56), 0.8)
			m = AM.mat(AM.tex(img), 0.5, 0.25, false)
		"stop_sign":
			var img := Image.create(256, 256, false, Image.FORMAT_RGB8)
			img.fill(Color(0.68, 0.06, 0.05))
			_text(img, "ST", Rect2i(10, 40, 256, 140), Color(0.95, 0.94, 0.9), 16)
			for y in 256:
				for x in 256:
					if x < 14 or y > 240:
						img.set_pixel(x, y, Color(0.95, 0.94, 0.9))
			_grunge(img, 103, Color(0.5, 0.48, 0.45), 0.8)
			m = AM.mat(AM.tex(img), 0.55, 0.2, false)
		"car_door":
			var img := Image.create(256, 256, false, Image.FORMAT_RGB8)
			img.fill(Color(0.36, 0.42, 0.5))
			img.fill_rect(Rect2i(0, 92, 256, 12), Color(0.75, 0.76, 0.78))   # chrome trim strip
			img.fill_rect(Rect2i(170, 60, 50, 16), Color(0.12, 0.12, 0.13))   # door handle recess
			_grunge(img, 105, Color(0.45, 0.3, 0.18), 0.9)
			m = AM.mat(AM.tex(img), 0.4, 0.3, false)
		"license":
			var img := Image.create(256, 128, false, Image.FORMAT_RGB8)
			img.fill(Color(0.9, 0.9, 0.85))
			img.fill_rect(Rect2i(0, 0, 256, 6), Color(0.1, 0.2, 0.5))
			img.fill_rect(Rect2i(0, 122, 256, 6), Color(0.1, 0.2, 0.5))
			_text(img, "DA-4X7", Rect2i(0, 10, 256, 110), Color(0.1, 0.18, 0.45), 9)
			for bx in [30, 226]:
				img.fill_rect(Rect2i(bx - 5, 14, 10, 10), Color(0.3, 0.3, 0.3))
			_grunge(img, 107, Color(0.55, 0.55, 0.55), 0.7)
			m = AM.mat(AM.tex(img), 0.5, 0.3, false)
		_:
			m = AM.solid(Color.MAGENTA)
	_m[key] = m
	return m


static func _mb(key: String) -> AM.MB:
	return AM.MB.new(_mat(key))


# ================================================================== helmets

## Police riot helmet: scuffed navy shell, half-raised scratched visor with a crack, pivot bosses, padded neck curtain,
## rubber edge trim, chin strap, POLICE on the back.
func _helmet_riot() -> Array:
	var shell := _mb("riot_paint")
	var liner := _mb("foam")
	var trim := _mb("rubber")
	var visor := _mb("visor")
	var plastic := _mb("black_plastic")
	var decal := _mb("police_decal")
	var strap := _mb("webbing")
	var p := {"ax": SKX + 0.034, "az": SKZ + 0.038, "top": SKTOP + 0.045, "yeq": 0.17, "n": 2.6, "flare": 0.1,
		"dome_p": 2.1, "wall_frac": 0.33}
	var hmin := func(th: float) -> float:
		return lerpf(0.06, 0.24, smoothstep(-0.15, 0.7, cos(th)))
	var fn := func(th: float, v: float) -> Vector3: return _shell_pt(th, v, hmin, p)
	var fin := func(th: float, v: float) -> Vector3: return _shell_pt(th, v, hmin, p, -0.016)
	var rows := _rows(5, 12, 0.35)
	_shell(shell, 48, rows, fn)
	_shell(liner, 48, rows, fin, true)
	AM.tube(trim, _rim_path(fn, 0.0, 48), 0.011, 6, true)
	# raised ridge round the crown (riot helmets have a moulded brow ridge)
	var ridge := PackedVector3Array()
	for i in 49:
		var th := lerpf(-PI, PI, i / 48.0)
		ridge.append(fn.call(th, 0.62) + _shell_n(fn, th, 0.62) * 0.004)
	AM.tube(shell, ridge, 0.008, 5, true)
	# visor: a bigger superellipse sheet in front, pivoting about X at the bosses, raised 38 degrees
	var vp := {"ax": p["ax"] + 0.028, "az": p["az"] + 0.03}
	var pivot := Vector3(0, 0.2, 0.0)
	var vxf := Transform3D(Basis(Vector3.RIGHT, deg_to_rad(-38.0)), Vector3.ZERO)
	vxf = Transform3D(Basis.IDENTITY, pivot) * vxf * Transform3D(Basis.IDENTITY, -pivot)
	var vf := func(u: float, v: float) -> Vector3:
		var th := lerpf(-1.25, 1.25, u)
		var q := _se(th, vp["ax"], vp["az"], 3.2) * (1.0 + 0.08 * (0.2 - lerpf(0.0, 0.29, v)))
		return vxf * Vector3(q.x, lerpf(0.0, 0.29, v), q.y)
	AM.grid(visor, vf, 24, 6)
	# visor frame: rubber seal along the top and rim along the bottom edge
	var vtop := PackedVector3Array()
	var vbot := PackedVector3Array()
	for i in 25:
		vtop.append(vf.call(i / 24.0, 1.0))
		vbot.append(vf.call(i / 24.0, 0.0))
	AM.tube(trim, vtop, 0.008, 6)
	AM.tube(plastic, vbot, 0.005, 5)
	# pivot bosses with screws
	for sx in [-1.0, 1.0]:
		var c := Vector3(sx * (float(vp["ax"]) + 0.006), 0.2, 0.0)
		var path := PackedVector3Array([c - Vector3(sx * 0.02, 0, 0), c + Vector3(sx * 0.004, 0, 0)])
		AM.tube(plastic, path, 0.038, 10)
		AM.rivet(shell if false else plastic, c + Vector3(sx * 0.006, 0, 0), Vector3(sx, 0, 0), 0.012)
	# padded neck curtain hanging from the back rim
	var curtain := func(u: float, v: float) -> Vector3:
		var th := lerpf(PI * 0.62, PI * 1.38, u)
		var pr: Vector3 = fn.call(th, 0.0)
		var outn := Vector3(pr.x, 0, pr.z).normalized()
		var quilt := 0.006 * absf(sin(u * PI * 7.0))
		return pr + outn * (0.002 + quilt + v * 0.006) + Vector3.DOWN * v * 0.075
	AM.grid(liner, curtain, 28, 4)
	AM.grid(liner, curtain, 28, 4, Transform3D.IDENTITY, true)
	# POLICE decal on the back of the shell
	var dfn := func(u: float, v: float) -> Vector3:
		var th := PI + lerpf(-0.55, 0.55, u)
		var vv := lerpf(0.36, 0.5, v)
		return fn.call(th, vv) + _shell_n(fn, th, vv) * 0.003
	AM.grid(decal, dfn, 12, 2)
	# chin strap: two webbing straps from the bosses hanging under the jaw, buckle
	var sp := PackedVector3Array()
	for i in 13:
		var t := i / 12.0
		var x := lerpf(-1.0, 1.0, t) * (float(vp["ax"]) - 0.01)
		var y := 0.18 - 0.22 * sin(t * PI) - 0.02
		sp.append(Vector3(x, y, 0.06 - 0.03 * sin(t * PI)))
	AM.tube(strap, sp, 0.012, 4, false, true, 0.3, Vector3.FORWARD)
	AM.bevel_box(plastic, Vector3(0.05, 0.03, 0.02), 0.005, Transform3D(Basis.IDENTITY, sp[6] + Vector3(0, 0, 0.004)))
	return [shell, liner, trim, visor, plastic, decal, strap]


## Welded scrap helmet: rusty plates welded into a skull cap (weld beads along the seams), riveted brow band, nasal
## bar, a patch cut from a stop sign, leather chin strap.
func _helmet_scrap() -> Array:
	var shell := _mb("rust")
	var band := _mb("rust2")
	var weld := _mb("weld")
	var liner := _mb("leather_dark")
	var steel := _mb("steel")
	var sign := _mb("stop_sign")
	var strap := _mb("leather")
	var p := {"ax": SKX + 0.026, "az": SKZ + 0.03, "top": SKTOP + 0.05, "yeq": 0.2, "n": 2.6, "flare": 0.05,
		"dome_p": 2.0, "wall_frac": 0.3}
	var hmin := func(th: float) -> float:
		return lerpf(0.12, 0.235, smoothstep(-0.3, 0.8, cos(th)))
	# plates: slightly faceted, each meridian segment is its own plate (flat-ish) -> use few columns
	var seams := [-PI, -2.3, -1.2, -0.35, 0.35, 1.2, 2.3, PI]
	var fn := func(th: float, v: float) -> Vector3:
		# each plate between two seams is flat across (a chord), slightly hammered outward, with dents
		var k := 0
		while k < seams.size() - 2 and th > float(seams[k + 1]):
			k += 1
		var a: float = seams[k]
		var b: float = seams[k + 1]
		var t := clampf((th - a) / (b - a), 0.0, 1.0)
		var pa: Vector3 = _shell_pt(a, v, hmin, p)
		var pb: Vector3 = _shell_pt(b, v, hmin, p)
		var q := pa.lerp(pb, t)
		var smooth_q := _shell_pt(th, v, hmin, p)
		q = q.lerp(smooth_q, 0.45)
		# lift the facets so the middle of each plate sits on the smooth shell and the seams stand proud
		var mid_gap := (_shell_pt((a + b) * 0.5, v, hmin, p) as Vector3).distance_to(pa.lerp(pb, 0.5)) * 0.55
		var radial := Vector3(q.x, 0, q.z)
		if radial.length() > 0.001:
			q += radial.normalized() * mid_gap
		var dent := 0.005 * sin(th * 5.0 + v * 9.0) * sin(v * 7.0)
		return q + Vector3(q.x, 0, q.z).normalized() * dent
	var fin := func(th: float, v: float) -> Vector3: return _shell_pt(th, v, hmin, p, -0.014)
	var rows := _rows(4, 9, 0.3)
	_shell(shell, 40, rows, fn)
	_shell(liner, 40, rows, fin, true)
	# weld beads along the plate seams (meridians) and round the crown
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	for th0 in [-2.3, -1.2, -0.35, 0.35, 1.2, 2.3, PI]:
		var path := PackedVector3Array()
		var rad: Array = []
		for k in 22:
			var v := lerpf(0.05, 0.93, k / 21.0)
			path.append(fn.call(th0, v) + _shell_n(fn, th0, v) * 0.002)
			rad.append(0.0045 + 0.0015 * sin(k * 2.7) + rng.randf() * 0.0012)
		AM.tube(weld, path, rad, 5, false, true)
	var crown := PackedVector3Array()
	var crad: Array = []
	for i in 40:
		var th := lerpf(-PI, PI, i / 40.0)
		crown.append(fn.call(th, 0.93) + Vector3.UP * 0.002)
		crad.append(0.0045 + 0.0012 * sin(i * 3.1))
	AM.tube(weld, crown, crad, 5, true)
	# brow band: a strap of flat bar round the rim, riveted every ~25 degrees
	var bfn := func(th: float, v: float) -> Vector3:
		var q: Vector3 = _shell_pt(th, v * 0.18, hmin, p)
		return q + Vector3(q.x, 0, q.z).normalized() * 0.008
	var brow_rows := PackedFloat32Array([0.0, 0.5, 1.0])
	_shell(band, 48, brow_rows, bfn)
	var bin := func(th: float, v: float) -> Vector3:
		var q: Vector3 = _shell_pt(th, v * 0.18, hmin, p)
		return q - Vector3(q.x, 0, q.z).normalized() * 0.004
	_shell(band, 48, brow_rows, bin, true)
	AM.tube(band, _rim_path(func(th: float, v: float) -> Vector3:
		var q: Vector3 = _shell_pt(th, 0.0, hmin, p)
		return q + Vector3(q.x, 0, q.z).normalized() * 0.002, 0.0, 48), 0.006, 4, true)
	for k in 15:
		var th := lerpf(-PI, PI, k / 15.0) + 0.1
		var q: Vector3 = bfn.call(th, 0.5)
		AM.rivet(steel, q + Vector3(q.x, 0, q.z).normalized() * 0.002, Vector3(q.x, 0, q.z), 0.011)
	# nasal bar down the front from the brow
	var top_pt: Vector3 = bfn.call(0.0, 1.0)
	var nb := PackedVector3Array([top_pt + Vector3(0, 0.015, 0.002), top_pt + Vector3(0, -0.06, 0.012),
		top_pt + Vector3(0, -0.11, 0.02)])
	AM.tube(band, nb, 0.016, 4, false, true, 0.35, Vector3.FORWARD)
	AM.rivet(steel, top_pt + Vector3(0, -0.005, 0.012), Vector3.FORWARD, 0.011)
	# stop-sign patch riveted on the left side of the dome
	var pfn := func(u: float, v: float, w: float) -> Vector3:
		var th := -1.2 + u * 3.2
		var vv := 0.42 + v * 1.4
		return fn.call(th, vv) + _shell_n(fn, th, vv) * (0.006 + w)
	var outline := AM.rrect(0.22, 0.17, 0.02)
	var shifted := PackedVector2Array()
	for q in outline:
		shifted.append(q * Vector2(0.5, 0.6))
	AM.plate(sign, shifted, 0.004, pfn, 6, band, band)
	for c in [Vector2(-0.045, -0.04), Vector2(0.045, -0.04), Vector2(-0.045, 0.04), Vector2(0.045, 0.04)]:
		var q: Vector3 = pfn.call(c.x, c.y, 0.0)
		AM.rivet(steel, q, q - Vector3(0, 0.2, 0), 0.009)
	# leather chin strap with a buckle
	var sp := PackedVector3Array()
	for i in 13:
		var t := i / 12.0
		var x := lerpf(-1.0, 1.0, t) * (float(p["ax"]) + 0.004)
		sp.append(Vector3(x, 0.15 - 0.2 * sin(t * PI), 0.03 - 0.02 * sin(t * PI)))
	AM.tube(strap, sp, 0.013, 4, false, true, 0.3, Vector3.FORWARD)
	AM.bevel_box(steel, Vector3(0.04, 0.035, 0.012), 0.004, Transform3D(Basis.IDENTITY, sp[4]))
	return [shell, band, weld, liner, steel, sign, strap]


## Full-face motorcycle helmet: chipped red shell with a face opening, dark visor flipped up, black chin bar vent,
## rubber trim round the opening, crown vents.
func _helmet_moto() -> Array:
	var shell := _mb("moto_paint")
	var liner := _mb("foam")
	var trim := _mb("rubber")
	var visor := _mb("dark_visor")
	var plastic := _mb("black_plastic")
	var p := {"ax": SKX + 0.038, "az": SKZ + 0.045, "top": SKTOP + 0.05, "yeq": 0.17, "n": 2.3, "flare": -0.12,
		"dome_p": 1.9, "wall_frac": 0.45, "zoff": 0.008}
	var hmin := func(th: float) -> float:
		return lerpf(-0.03, -0.01, smoothstep(-0.5, 0.9, cos(th)))
	var fn := func(th: float, v: float) -> Vector3: return _shell_pt(th, v, hmin, p)
	var fin := func(th: float, v: float) -> Vector3: return _shell_pt(th, v, hmin, p, -0.02)
	# rows chosen so the face opening edges land on row lines: v(0.075) .. v(0.27)
	var rows := PackedFloat32Array([0.0, 0.06, 0.12, 0.18, 0.24, 0.3, 0.36, 0.45])
	for k in range(1, 11):
		rows.append(0.45 + 0.55 * k / 10.0)
	var v_lo := 0.18
	var v_hi := 0.5
	var th_open := 0.92
	var mask := func(th: float, v: float) -> bool:
		return absf(th) < th_open and v > v_lo and v < v_hi
	_shell(shell, 40, rows, fn, false, mask)
	_shell(liner, 40, rows, fin, true, mask)
	AM.tube(trim, _rim_path(fn, 0.0, 40), 0.012, 6, true)
	# trim round the face opening (rounded rectangle on the shell)
	var loop := PackedVector3Array()
	var steps := 16
	for i in steps:
		loop.append(fn.call(lerpf(-th_open, th_open, i / float(steps)), v_hi))
	for i in 6:
		loop.append(fn.call(th_open, lerpf(v_hi, v_lo, i / 6.0)))
	for i in steps:
		loop.append(fn.call(lerpf(th_open, -th_open, i / float(steps)), v_lo))
	for i in 6:
		loop.append(fn.call(-th_open, lerpf(v_lo, v_hi, i / 6.0)))
	AM.tube(trim, loop, 0.013, 6, true)
	# side walls of the opening (shell thickness) so the cut does not look paper thin
	for th_s in [-th_open, th_open]:
		var wall := func(u: float, v: float) -> Vector3:
			var vv := lerpf(v_lo, v_hi, v)
			return (fn.call(th_s, vv) as Vector3).lerp(fin.call(th_s, vv), u)
		AM.grid(liner, wall, 1, 6, Transform3D.IDENTITY, th_s > 0.0)
	# chin bar vent grille
	for k in 4:
		var y := 0.03 + k * 0.022
		var q: Vector3 = fn.call(0.0, 0.03 + k * 0.03)
		AM.bevel_box(plastic, Vector3(0.11 - k * 0.012, 0.01, 0.012), 0.003, Transform3D(Basis.IDENTITY, q + Vector3(0, 0, 0.002)))
	# visor flipped up: tinted sheet hugging the forehead / crown, slightly proud of the shell, with pivot plates
	var vf := func(u: float, v: float) -> Vector3:
		var th := lerpf(-1.05, 1.05, u)
		var vv := lerpf(0.5, 0.74, v)
		return fn.call(th, vv) + _shell_n(fn, th, vv) * (0.014 + 0.004 * sin(u * PI))
	AM.grid(visor, vf, 24, 5)
	var vedge := PackedVector3Array()
	for i in 25:
		vedge.append(vf.call(i / 24.0, 0.0))
	AM.tube(plastic, vedge, 0.007, 5)
	for sx in [-1.0, 1.0]:
		var q: Vector3 = fn.call(sx * 1.45, 0.5)
		var n := _shell_n(fn, sx * 1.45, 0.5)
		AM.tube(plastic, PackedVector3Array([q - n * 0.004, q + n * 0.012]), 0.034, 10)
		AM.rivet(plastic, q + n * 0.012, n, 0.012)
	# crown vents: two raised scoops
	for sx in [-1.0, 1.0]:
		var q: Vector3 = fn.call(sx * 0.3, 0.86)
		var n := _shell_n(fn, sx * 0.3, 0.86)
		var b := Basis.looking_at(-n, Vector3.FORWARD)
		AM.bevel_box(plastic, Vector3(0.035, 0.07, 0.014), 0.006, Transform3D(b, q + n * 0.004))
	return [shell, liner, trim, visor, plastic]


# ================================================================== body armour

## Torso wrap: point on a vertical cylinder round the chest (front, zc = front surface, R = bend radius) or the back.
static var _flat := false


static func _front_pt(u: float, v: float, w: float, zc: float, r: float) -> Vector3:
	if _flat:   # lying face up on the ground, collar towards -Z, on top of the back panel
		return Vector3(u, 0.052 + w + 0.008 * cos(u / 0.17 * PI * 0.5), -(v - 0.085))
	var a := u / r
	return Vector3((r + w) * sin(a), v, zc - r + (r + w) * cos(a))


static func _back_pt(u: float, v: float, w: float, zc: float, r: float) -> Vector3:
	if _flat:   # face down underneath the front panel
		return Vector3(-u, 0.048 - w, -(v - 0.085))
	var a := u / r
	return Vector3(-(r + w) * sin(a), v, zc + r - (r + w) * cos(a))


## Local frame of a plate point function at (u, v): x along u, y along v, z = outward normal.
static func _frame(f: Callable, u: float, v: float) -> Basis:
	var o: Vector3 = f.call(u, v, 0.0)
	var x: Vector3 = (f.call(u + 0.002, v, 0.0) - o).normalized()
	var y: Vector3 = (f.call(u, v + 0.002, 0.0) - o).normalized()
	var z := x.cross(y).normalized()
	y = z.cross(x).normalized()
	return Basis(x, y, z)


const TOR_FRONT := 0.148
const TOR_BACK := -0.134
const TOR_X := 0.151


## Soft police vest: navy front / back panels with bound edges, POLICE patches, duct tape over the tears, side straps,
## radio pouch.
func _vest_police() -> Array:
	var fab := _mb("navy_fabric")
	var web := _mb("webbing")
	var tape := _mb("tape")
	var patch := _mb("police_patch")
	var plastic := _mb("black_plastic")
	var zf := TOR_FRONT + 0.014
	var zb := TOR_BACK - 0.014
	var r := 0.3
	var panel := AM.rrect(0.33, 0.17, 0.03)
	var vo := PackedVector2Array()
	for q in panel:
		vo.append(q + Vector2(0, 0.085))
	var thick := 0.03
	var ff := func(u: float, v: float, w: float) -> Vector3: return _front_pt(u, v, w + thick, zf, r)
	var bf := func(u: float, v: float, w: float) -> Vector3: return _back_pt(u, v, w + thick, zb, r)
	AM.plate(fab, vo, thick, ff, 8)
	AM.plate(fab, vo, thick, bf, 8)
	# edge binding (webbing piping) round both panels
	for f in [ff, bf]:
		var edge := PackedVector3Array()
		for q in vo:
			edge.append(f.call(q.x * 1.0, q.y, -thick * 0.5))
		AM.tube(web, edge, 0.017, 5, true)
	# side cummerbund straps under the arms (two per side) with plastic buckles
	for sx in [-1.0, 1.0]:
		for y in [0.03, 0.075]:
			var a: Vector3 = ff.call(sx * 0.165, y, -thick * 0.5)
			var b: Vector3 = bf.call(-sx * 0.165, y, -thick * 0.5)
			var mid := (a + b) * 0.5 + Vector3(sx * 0.016, 0, 0)
			var path := PackedVector3Array([a, a.lerp(mid, 0.6) + Vector3(sx * 0.01, 0, 0), mid, mid.lerp(b, 0.4) + Vector3(sx * 0.01, 0, 0), b])
			AM.tube(web, path, 0.016, 4, false, true, 0.25, Vector3(sx, 0, 0))
			AM.bevel_box(plastic, Vector3(0.012, 0.03, 0.04), 0.004, Transform3D(Basis.IDENTITY, mid + Vector3(sx * 0.006, 0, 0)))
	# POLICE patches: front chest, back (bigger)
	var pf := func(u: float, v: float, w: float) -> Vector3: return _front_pt(u, v, w + thick + 0.004, zf, r)
	var po := PackedVector2Array()
	for q in AM.rrect(0.15, 0.05, 0.008):
		po.append(q + Vector2(0.06, 0.13))
	AM.plate(patch, po, 0.003, pf, 4, fab, fab)
	var pb := func(u: float, v: float, w: float) -> Vector3: return _back_pt(u, v, w + thick + 0.004, zb, r)
	var pbo := PackedVector2Array()
	for q in AM.rrect(0.25, 0.075, 0.01):
		pbo.append(q + Vector2(0, 0.115))
	AM.plate(patch, pbo, 0.003, pb, 4, fab, fab)
	# duct tape: an X over a tear on the front, a long strip on the lower front, two strips on the back
	var strips := [[ff, Vector2(-0.07, 0.07), 0.6, 0.15], [ff, Vector2(-0.07, 0.07), -0.6, 0.15],
		[ff, Vector2(0.03, 0.03), 0.08, 0.26], [bf, Vector2(-0.05, 0.05), -0.3, 0.2], [bf, Vector2(0.06, 0.04), 0.5, 0.12]]
	var k := 0
	for s in strips:
		var f: Callable = s[0]
		var c: Vector2 = s[1]
		var ang: float = s[2]
		var length: float = s[3]
		var o := PackedVector2Array()
		var dir := Vector2(cos(ang), sin(ang))
		var nrm := Vector2(-dir.y, dir.x)
		var wdt := 0.026
		# slightly ragged torn ends
		o.append(c - dir * length * 0.5 - nrm * wdt * 0.5)
		o.append(c + dir * length * 0.5 - nrm * wdt * 0.5)
		o.append(c + dir * (length * 0.5 + 0.006) - nrm * wdt * 0.1)
		o.append(c + dir * (length * 0.5 - 0.003) + nrm * wdt * 0.2)
		o.append(c + dir * length * 0.5 + nrm * wdt * 0.5)
		o.append(c - dir * length * 0.5 + nrm * wdt * 0.5)
		o.append(c - dir * (length * 0.5 + 0.005) + nrm * wdt * 0.1)
		var lift := 0.002 + 0.0015 * k
		AM.plate(tape, o, 0.0015, func(u: float, v: float, w: float) -> Vector3: return f.call(u, v, w + lift), 5)
		k += 1
	# radio pouch on the left chest with antenna stub
	var pouch_pos: Vector3 = ff.call(-0.09, 0.115, 0.017)
	var pb2 := _frame(ff, -0.09, 0.115)
	AM.bevel_box(web, Vector3(0.05, 0.075, 0.035), 0.008, Transform3D(pb2, pouch_pos))
	AM.tube(plastic, PackedVector3Array([pouch_pos + pb2 * Vector3(0.012, 0.035, 0), pouch_pos + pb2 * Vector3(0.012, 0.085, -0.004)]), 0.006, 6)
	return [fab, web, tape, patch, plastic]


## Scrap plate carrier: olive canvas carrier, front plate cut from a yellow warning sign, a licence plate over the
## stomach, back plate from a car door, riveted, lashed with wire, webbing side straps with steel buckles.
func _vest_scrap() -> Array:
	var fab := _mb("olive_fabric")
	var web := _mb("webbing")
	var sign := _mb("sign_yellow")
	var door := _mb("car_door")
	var lic := _mb("license")
	var steel := _mb("steel")
	var rust := _mb("rust2")
	var zf := TOR_FRONT + 0.012
	var zb := TOR_BACK - 0.012
	var r := 0.32
	var thick := 0.018
	var carrier := PackedVector2Array()
	for q in AM.rrect(0.31, 0.165, 0.025):
		carrier.append(q + Vector2(0, 0.0825))
	var ff := func(u: float, v: float, w: float) -> Vector3: return _front_pt(u, v, w + thick, zf, r)
	var bf := func(u: float, v: float, w: float) -> Vector3: return _back_pt(u, v, w + thick, zb, r)
	AM.plate(fab, carrier, thick, ff, 8)
	AM.plate(fab, carrier, thick, bf, 8)
	for f in [ff, bf]:
		var edge := PackedVector3Array()
		for q in carrier:
			edge.append(f.call(q.x, q.y, -thick * 0.5))
		AM.tube(web, edge, 0.012, 5, true)
	# front plate: shooter's cut (corners clipped at the top) from the warning sign, bent, 8 mm, edges rusty
	var plate_ol := PackedVector2Array([Vector2(-0.12, 0.05), Vector2(0.12, 0.05), Vector2(0.12, 0.13), Vector2(0.075, 0.165),
		Vector2(-0.075, 0.165), Vector2(-0.12, 0.13)])
	var pf := func(u: float, v: float, w: float) -> Vector3: return _front_pt(u, v, w + thick + 0.011, zf, r)
	AM.plate(sign, plate_ol, 0.009, pf, 8, rust, rust)
	for c in [Vector2(-0.105, 0.065), Vector2(0.105, 0.065), Vector2(-0.105, 0.125), Vector2(0.105, 0.125), Vector2(-0.06, 0.15), Vector2(0.06, 0.15)]:
		var q: Vector3 = pf.call(c.x, c.y, 0.0)
		AM.rivet(steel, q, _front_pt(c.x, c.y, 1.0, zf, r) - _front_pt(c.x, c.y, 0.0, zf, r), 0.01)
	# licence plate over the stomach, bolted, slightly skewed
	var lic_ol := PackedVector2Array()
	for q in AM.rrect(0.16, 0.06, 0.008):
		lic_ol.append(q.rotated(0.06) + Vector2(0.01, 0.022))
	var lf := func(u: float, v: float, w: float) -> Vector3: return _front_pt(u, v, w + thick + 0.006, zf, r)
	AM.plate(lic, lic_ol, 0.003, lf, 6, steel, steel)
	for c in [Vector2(-0.055, 0.03), Vector2(0.075, 0.035)]:
		var q: Vector3 = lf.call(c.x, c.y, 0.0)
		AM.rivet(steel, q, Vector3.FORWARD, 0.008)
	# back plate: a car-door skin panel, bent to the back, rusty edges, riveted
	var door_ol := PackedVector2Array()
	for q in AM.rrect(0.27, 0.15, 0.015):
		door_ol.append(q + Vector2(0, 0.085))
	var dpf := func(u: float, v: float, w: float) -> Vector3: return _back_pt(u, v, w + thick + 0.009, zb, r)
	AM.plate(door, door_ol, 0.008, dpf, 8, rust, rust)
	for c in [Vector2(-0.12, 0.02), Vector2(0.12, 0.02), Vector2(-0.12, 0.15), Vector2(0.12, 0.15), Vector2(0.0, 0.155)]:
		var q: Vector3 = dpf.call(c.x, c.y, 0.0)
		AM.rivet(steel, q, Vector3.BACK, 0.01)
	# wire lashing across the front plate top corners and the back panel
	for sx in [-1.0, 1.0]:
		var a: Vector3 = pf.call(sx * 0.1, 0.14, 0.004)
		var b: Vector3 = ff.call(sx * 0.15, 0.12, 0.0)
		AM.tube(steel, PackedVector3Array([a, a.lerp(b, 0.5) + Vector3(0, 0.004, 0.004), b]), 0.0035, 4)
	# webbing side straps (two per side) with steel cam buckles
	for sx in [-1.0, 1.0]:
		for y in [0.035, 0.085]:
			var a: Vector3 = ff.call(sx * 0.15, y, -thick * 0.5)
			var b: Vector3 = bf.call(-sx * 0.15, y, -thick * 0.5)
			var mid := (a + b) * 0.5 + Vector3(sx * 0.018, 0, 0)
			var path := PackedVector3Array([a, a.lerp(mid, 0.6) + Vector3(sx * 0.012, 0, 0), mid, mid.lerp(b, 0.4) + Vector3(sx * 0.012, 0, 0), b])
			AM.tube(web, path, 0.017, 4, false, true, 0.25, Vector3(sx, 0, 0))
			AM.bevel_box(steel, Vector3(0.01, 0.034, 0.03), 0.003, Transform3D(Basis.IDENTITY, mid + Vector3(sx * 0.006, 0, 0)))
	# grab handle (webbing loop) on the back top
	var gh := PackedVector3Array()
	for i in 7:
		var t := i / 6.0
		gh.append(bf.call(lerpf(-0.04, 0.04, t), 0.155 + 0.02 * sin(t * PI), 0.012 + 0.012 * sin(t * PI)))
	AM.tube(web, gh, 0.01, 4, false, true, 0.35, Vector3.BACK)
	return [fab, web, sign, door, lic, steel, rust]


## Leather jerkin with tyre-tread strips: brown leather front / back, three overlapping tread bands on the chest, two
## on the back, riveted, buckled belts at the sides.
func _vest_tire() -> Array:
	var lea := _mb("leather")
	var lea2 := _mb("leather_dark")
	var tire := _mb("tire")
	var steel := _mb("steel")
	var zf := TOR_FRONT + 0.012
	var zb := TOR_BACK - 0.012
	var r := 0.3
	var thick := 0.014
	var jerk := PackedVector2Array()
	for q in AM.rrect(0.32, 0.17, 0.02):
		jerk.append(q + Vector2(0, 0.085))
	var ff := func(u: float, v: float, w: float) -> Vector3: return _front_pt(u, v, w + thick, zf, r)
	var bf := func(u: float, v: float, w: float) -> Vector3: return _back_pt(u, v, w + thick, zb, r)
	AM.plate(lea, jerk, thick, ff, 8)
	AM.plate(lea, jerk, thick, bf, 8)
	for f in [ff, bf]:
		var edge := PackedVector3Array()
		for q in jerk:
			edge.append(f.call(q.x, q.y, -thick * 0.5))
		AM.tube(lea2, edge, 0.009, 5, true)
	# tread bands: curved rubber strips with tread blocks, overlapping downward like lamellar
	var bands := [[ff, 0.135, 0.29], [ff, 0.09, 0.3], [ff, 0.045, 0.3], [bf, 0.12, 0.27], [bf, 0.06, 0.27]]
	var bi := 0
	for b in bands:
		var f: Callable = b[0]
		var y: float = b[1]
		var wdt: float = b[2]
		var lift := 0.006 + 0.008 * (bi % 3 if bi < 3 else bi - 3)
		var ol := PackedVector2Array()
		for q in AM.rrect(wdt, 0.05, 0.01):
			ol.append(q + Vector2(0, y))
		var bandf := func(u: float, v: float, w: float) -> Vector3:
			return f.call(u, v, w + lift + 0.012 + 0.004 * cos((v - y) / 0.025 * 1.3))
		AM.plate(tire, ol, 0.012, bandf, 8)
		# tread: two rows of wide angled lugs meeting in a chevron, narrow grooves between, a centre rib
		var nb := int(wdt / 0.027)
		for kk in nb:
			var u := lerpf(-wdt * 0.5 + 0.016, wdt * 0.5 - 0.016, kk / float(nb - 1))
			for row in [-1.0, 1.0]:
				var vv: float = y + row * 0.0125
				var q: Vector3 = bandf.call(u, vv, 0.002)
				var fr := _frame(bandf, u, vv) * Basis(Vector3.BACK, row * 0.45)
				AM.bevel_box(tire, Vector3(0.022, 0.017, 0.0065), 0.0025, Transform3D(fr, q))
		var rib := PackedVector3Array()
		for kk in 12:
			rib.append(bandf.call(lerpf(-wdt * 0.48, wdt * 0.48, kk / 11.0), y, 0.001))
		AM.tube(tire, rib, 0.004, 4, false, true, 0.6)
		for sx in [-1.0, 1.0]:
			var q: Vector3 = bandf.call(sx * (wdt * 0.5 - 0.012), y, 0.004)
			var n: Vector3 = (bandf.call(sx * (wdt * 0.5 - 0.012), y, 1.0) - bandf.call(sx * (wdt * 0.5 - 0.012), y, 0.0)).normalized()
			AM.rivet(steel, q, n, 0.009)
		bi += 1
	# side belts with buckles, and a strap over the shoulder line front-to-back on each side
	for sx in [-1.0, 1.0]:
		for y in [0.035, 0.09]:
			var a: Vector3 = ff.call(sx * 0.155, y, -thick * 0.5)
			var b: Vector3 = bf.call(-sx * 0.155, y, -thick * 0.5)
			var mid := (a + b) * 0.5 + Vector3(sx * 0.018, 0, 0)
			var path := PackedVector3Array([a, a.lerp(mid, 0.6) + Vector3(sx * 0.012, 0, 0), mid, mid.lerp(b, 0.4) + Vector3(sx * 0.012, 0, 0), b])
			AM.tube(lea2, path, 0.016, 4, false, true, 0.25, Vector3(sx, 0, 0))
			var bx := Transform3D(Basis.IDENTITY, mid + Vector3(sx * 0.008, 0, 0.01))
			# square buckle frame: four bars
			for e in [[Vector3(0, 0.017, 0), Vector3(0.006, 0.006, 0.034)], [Vector3(0, -0.017, 0), Vector3(0.006, 0.006, 0.034)],
					[Vector3(0, 0, 0.017), Vector3(0.006, 0.034, 0.006)], [Vector3(0, 0, -0.017), Vector3(0.006, 0.034, 0.006)]]:
				AM.bevel_box(steel, e[1], 0.002, bx * Transform3D(Basis.IDENTITY, e[0]))
	return [lea, lea2, tire, steel]

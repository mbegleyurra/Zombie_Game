extends "res://tools/worldgen2/w2_terrain.gd"
## Dead Acres 3 terrain designer (bake-only). Reuses the Dead Acres 2 solver (tools/worldgen2/w2_terrain.gd: level
## pads, ramps, Shepard banks, creek channel + box culverts, draping) with the layout-specific parts replaced:
##
##   natural(x, z)   gentle Iowa-style rolling prairie: level in the platted town centre (FLAT rects, h = 0), mild
##                   swells through the old town and the subdivisions, fuller relief in the farmland, a creek valley
##                   along Cedar Creek on the west side of town
##   road surface    one smooth field R = the natural ground blurred (~20 m), 0 on the level plat. Every road segment
##                   (straight, curved, grid street, rail) takes its profile from R, so segments of a curve and roads
##                   meeting at a junction always agree, without per-junction plateaus
##   creek           W3 polyline (CREEK3) with three square culvert crossings (CR-H, Hiteman Road, US-34)

const Layout = preload("res://tools/worldgen3/w3_layout.gd")

var _R := PackedFloat32Array()     # road surface field on the terrain grid (NV x NV)
var _creek: Array = []             # the creek polyline used by this world


# ------------------------------------------------------------------ natural ground

func _init() -> void:
	# the base _init seeds the noises; its creek build does not survive into this subclass, so build it here
	_creek_init()


func _creek_poly() -> Array:
	return Layout.CREEK


func natural(x: float, z: float) -> float:
	var h: float = _natural_base(x, z)
	if not _bed.is_empty():
		var cs: Vector2 = creek_closest(x, z)
		if cs.x < CH_TOP + 9.0:
			h = minf(h, channel_h(cs.x, cs.y))
	return h


func _natural_base(x: float, z: float) -> float:
	var fm: float = flat_mask(x, z)
	if fm >= 1.0:
		return 0.0
	var hills: float = n_hills.get_noise_2d(x, z)
	var med: float = n_med.get_noise_2d(x, z)
	var bump: float = n_bump.get_noise_2d(x, z)
	var dc: float = Vector2(x, z).distance_to(Layout.TC)
	var town: float = smoothstep(Layout.TOWN_R0, Layout.TOWN_R1, dc)          # 0 in town .. 1 out in the farmland
	var amp: float = lerpf(0.45, 1.0, town)
	var h: float = amp * (3.2 * hills + 0.9 * med) + 0.25 * bump * town
	# the land falls gently toward Cedar Creek (west) and rises a little to the east
	h += 0.0035 * (x - Layout.TC.x) * town
	h += creek_depth(x, z)
	return h * (1.0 - fm)


## 1 on the level plat (FLAT rects), easing to 0 over 12 .. 70 m outside them.
func flat_mask(x: float, z: float) -> float:
	var best := 0.0
	for sq in Layout.FLAT:
		var r: Rect2 = sq
		var dx: float = maxf(maxf(r.position.x - x, x - r.end.x), 0.0)
		var dz: float = maxf(maxf(r.position.y - z, z - r.end.y), 0.0)
		best = maxf(best, 1.0 - smoothstep(12.0, 70.0, sqrt(dx * dx + dz * dz)))
		if best >= 1.0:
			return 1.0
	return best


func in_flat(x: float, z: float, margin: float = 0.0) -> bool:
	for sq in Layout.FLAT:
		var r: Rect2 = sq
		if x >= r.position.x + margin and x <= r.end.x - margin and z >= r.position.y + margin and z <= r.end.y - margin:
			return true
	return false


## (distance to the raw creek polyline, station along it)
func creek_dist_s(x: float, z: float) -> Vector2:
	var p := Vector2(x, z)
	var best := INF
	var bs := 0.0
	var acc := 0.0
	var cr: Array = _creek_poly()
	for i in cr.size() - 1:
		var a: Vector2 = cr[i]
		var b: Vector2 = cr[i + 1]
		var q: Vector2 = Geometry2D.get_closest_point_to_segment(p, a, b)
		var d: float = p.distance_to(q)
		if d < best:
			best = d
			bs = acc + a.distance_to(q)
		acc += a.distance_to(b)
	return Vector2(best, bs)


func creek_depth(x: float, z: float) -> float:
	if x > Layout.CREEK_XMAX:
		return 0.0
	var ds: Vector2 = creek_dist_s(x, z)
	var d: float = ds.x
	if d > 60.0:
		return 0.0
	var h: float = -2.6 * exp(-d * d / (2.0 * 11.0 * 11.0))
	if not _vextra.is_empty():
		var f: float = clampf(ds.y / 2.0, 0.0, float(_vextra.size() - 1) - 0.001)
		var i: int = int(f)
		h -= lerpf(_vextra[i], _vextra[i + 1], f - float(i)) * exp(-d * d / (2.0 * 17.0 * 17.0))
	return h


## Same as the Dead Acres 2 creek builder, on this world's polyline and culvert points.
func _creek_init() -> void:
	var CR: Array = _creek_poly()
	var CV: Array = Layout.CULVERT_AT
	_vextra.clear()
	_bed.clear()
	var rc := PackedFloat32Array([0.0])
	for i in CR.size() - 1:
		rc.append(rc[i] + (CR[i] as Vector2).distance_to(CR[i + 1]))
	var nr: int = int(ceil(rc[rc.size() - 1] / 2.0)) + 1
	var fl := PackedFloat32Array()
	fl.resize(nr)
	for k in nr:
		var sk: float = minf(float(k) * 2.0, rc[rc.size() - 1])
		var seg := 0
		while seg < CR.size() - 2 and sk > rc[seg + 1]:
			seg += 1
		var pp: Vector2 = (CR[seg] as Vector2).lerp(CR[seg + 1], clampf((sk - rc[seg]) / maxf(rc[seg + 1] - rc[seg], 0.001), 0.0, 1.0))
		fl[k] = _natural_base(pp.x, pp.y)
	var f1 := fl.duplicate()
	var f2 := fl.duplicate()
	for k in range(1, nr):
		f1[k] = minf(f1[k], f1[k - 1])
	for k in range(nr - 2, -1, -1):
		f2[k] = minf(f2[k], f2[k + 1])
	var c1 := 0.0
	var c2 := 0.0
	for k in nr:
		c1 += fl[k] - f1[k]
		c2 += fl[k] - f2[k]
	var mono: PackedFloat32Array = f1 if c1 <= c2 else f2
	var ex := PackedFloat32Array()
	ex.resize(nr)
	for k in nr:
		ex[k] = fl[k] - mono[k]
	for _r in 3:
		ex = _blur(ex, 8)
	_vextra = ex
	stats["creek_valley_lowered_max"] = snappedf(Array(ex).max(), 0.01)
	var raw_len: float = rc[rc.size() - 1]
	_cpts.clear()
	var sr := 0.0
	while sr <= raw_len + 0.01:
		var seg := 0
		while seg < CR.size() - 2 and sr > rc[seg + 1]:
			seg += 1
		var a: Vector2 = CR[seg]
		var b: Vector2 = CR[seg + 1]
		var tt: float = clampf((sr - rc[seg]) / maxf(rc[seg + 1] - rc[seg], 0.001), 0.0, 1.0)
		var p: Vector2 = a.lerp(b, tt)
		var dirr: Vector2 = (b - a).normalized()
		var side := Vector2(-dirr.y, dirr.x)
		var fade: float = smoothstep(0.0, 30.0, sr) * smoothstep(0.0, 30.0, raw_len - sr)
		for ca in CV:
			fade *= smoothstep(16.0, 34.0, p.distance_to(ca))
		var off: float = (2.6 * sin(sr / 23.0) + 1.3 * sin(sr / 9.3 + 1.3)) * fade
		_cpts.append(p + side * off)
		sr += 2.0
	for _pass in 2:
		var sm := PackedVector2Array([_cpts[0]])
		for i in _cpts.size() - 1:
			sm.append(_cpts[i].lerp(_cpts[i + 1], 0.25))
			sm.append(_cpts[i].lerp(_cpts[i + 1], 0.75))
		sm.append(_cpts[_cpts.size() - 1])
		_cpts = sm
	_cum.clear()
	_cum.append(0.0)
	for i in _cpts.size() - 1:
		_cum.append(_cum[i] + _cpts[i].distance_to(_cpts[i + 1]))
	creek_len = _cum[_cum.size() - 1]
	_chash.clear()
	for i in _cpts.size() - 1:
		var lo: Vector2 = _cpts[i].min(_cpts[i + 1]) - Vector2(16, 16)
		var hi: Vector2 = _cpts[i].max(_cpts[i + 1]) + Vector2(16, 16)
		for cx in range(int(floor(lo.x / 16.0)), int(floor(hi.x / 16.0)) + 1):
			for cz in range(int(floor(lo.y / 16.0)), int(floor(hi.y / 16.0)) + 1):
				var key := Vector2i(cx, cz)
				if not _chash.has(key):
					_chash[key] = PackedInt32Array()
				var arr: PackedInt32Array = _chash[key]
				arr.append(i)
				_chash[key] = arr
	var n: int = int(ceil(creek_len / 2.0)) + 1
	var v := PackedFloat32Array()
	v.resize(n)
	for k in n:
		var p2: Vector2 = creek_point(minf(float(k) * 2.0, creek_len))
		v[k] = _natural_base(p2.x, p2.y)
	var fwd := v.duplicate()
	var bwd := v.duplicate()
	for k in range(1, n):
		fwd[k] = minf(fwd[k], fwd[k - 1])
	for k in range(n - 2, -1, -1):
		bwd[k] = minf(bwd[k], bwd[k + 1])
	var cut_f := 0.0
	var cut_b := 0.0
	for k in n:
		cut_f += v[k] - fwd[k]
		cut_b += v[k] - bwd[k]
	var bb: PackedFloat32Array = fwd if cut_f <= cut_b else bwd
	for _r in 3:
		bb = _blur(bb, 4)
	for k in n:
		bb[k] -= CH_DEPTH
	_bed = bb
	stats["creek_bed"] = [snappedf(bb[0], 0.01), snappedf(bb[n - 1], 0.01), "fwd" if cut_f <= cut_b else "bwd"]


# ------------------------------------------------------------------ roads

## Road surface field: the natural ground blurred (three box passes, ~20 m), forced to 0 on the level plat.
func _build_r() -> void:
	var nn: int = NV * NV
	var base := PackedFloat32Array()
	base.resize(nn)
	for j in NV:
		for i in NV:
			base[j * NV + i] = _natural_base(-HALF + float(i) * STEP, -HALF + float(j) * STEP)
	var r: PackedFloat32Array = base
	for _p in 3:
		r = _box_grid(r, 9)
	for j in NV:
		for i in NV:
			var x: float = -HALF + float(i) * STEP
			var z: float = -HALF + float(j) * STEP
			r[j * NV + i] *= 1.0 - flat_mask(x, z)
	var pin := PackedByteArray()
	pin.resize(NV * NV)
	for j in NV:
		for i in NV:
			pin[j * NV + i] = 1 if flat_mask(-HALF + float(i) * STEP, -HALF + float(j) * STEP) >= 0.999 else 0
	r = _limit_slope(r, R_SLOPE * 0.65, pin)
	# junction plateaus: the field is level round every road junction / crossing (JR0, easing out to JR1), so the
	# roads meeting there (each following the field along its own axis) agree on one height
	var hj: Array = []
	for c in junctions:
		hj.append(_sample(r, c))
	# junctions close together (one plateau reaching the next) share one height: the mean of their cluster
	var cl: Array = []
	cl.resize(junctions.size())
	cl.fill(-1)
	for n0 in junctions.size():
		if int(cl[n0]) >= 0:
			continue
		var members: Array = [n0]
		cl[n0] = n0
		var qi := 0
		while qi < members.size():
			var m: int = members[qi]
			qi += 1
			for n1 in junctions.size():
				if int(cl[n1]) < 0 and (junctions[m] as Vector2).distance_to(junctions[n1]) < 2.0 * JR1:
					cl[n1] = n0
					members.append(n1)
		var avg := 0.0
		for m2 in members:
			avg += float(hj[m2])
		avg /= float(members.size())
		for m3 in members:
			hj[m3] = avg
	# each cell follows the nearest junction's plateau only (two junctions close together must not undo each other)
	var bw := {}   # cell index -> [weight, height, distance]
	for n in junctions.size():
		var c2: Vector2 = junctions[n]
		var rg: Array = _range(c2 - Vector2(JR1, JR1), c2 + Vector2(JR1, JR1))
		for j in range(rg[2], rg[3] + 1):
			for i in range(rg[0], rg[1] + 1):
				var k: int = j * NV + i
				var d: float = Vector2(-HALF + float(i) * STEP, -HALF + float(j) * STEP).distance_to(c2)
				if d > JR1:
					continue
				if not bw.has(k) or d < float(bw[k][2]):
					bw[k] = [1.0 - smoothstep(JR0, JR1, d), float(hj[n]), d]
	for k in bw:
		if pin[k] == 1:
			continue   # level plat
		r[k] = lerpf(r[k], float(bw[k][1]), float(bw[k][0]))
		if float(bw[k][2]) <= JR0:
			pin[k] = 1
	_R = _limit_slope(r, R_SLOPE, pin)


const JR0 := 7.0
const JR1 := 20.0
## Road junctions / crossings (setup fills it from the layout before building the field).
var junctions: Array = []


func _sample(f: PackedFloat32Array, p: Vector2) -> float:
	var i: int = clampi(int(round((p.x + HALF) / STEP)), 0, NV - 1)
	var j: int = clampi(int(round((p.y + HALF) / STEP)), 0, NV - 1)
	return f[j * NV + i]


## Road grades: the field may rise at most `s` per metre between grid neighbours (x / z), so a road in any direction
## stays under s * sqrt(2). Cells on the level plats stay pinned at 0; the rest is clamped by forward / backward
## sweeps until nothing changes (a Lipschitz envelope of the blurred ground).
const R_SLOPE := 0.046


func _limit_slope(src: PackedFloat32Array, s: float, pin: PackedByteArray) -> PackedFloat32Array:
	var r := src.duplicate()
	var d: float = s * STEP
	for _it in 12:
		var changed := 0
		for pass_ in 2:
			var j0: int = 0 if pass_ == 0 else NV - 1
			var dj: int = 1 if pass_ == 0 else -1
			var j: int = j0
			while j >= 0 and j < NV:
				var i: int = j0
				while i >= 0 and i < NV:
					var k: int = j * NV + i
					if pin[k] == 0:
						var v: float = r[k]
						var lo := -INF
						var hi := INF
						if i - dj >= 0 and i - dj < NV:
							lo = maxf(lo, r[k - dj] - d)
							hi = minf(hi, r[k - dj] + d)
						if j - dj >= 0 and j - dj < NV:
							lo = maxf(lo, r[k - dj * NV] - d)
							hi = minf(hi, r[k - dj * NV] + d)
						var nv: float = v
						if lo <= hi:
							nv = clampf(v, lo, hi)
						else:
							nv = (lo + hi) * 0.5
						if absf(nv - v) > 0.0005:
							changed += 1
							r[k] = nv
					i += dj
				j += dj
		if changed == 0:
			break
	return r


static func _box_grid(src: PackedFloat32Array, r: int) -> PackedFloat32Array:
	var n: int = NV
	var tmp := PackedFloat32Array()
	tmp.resize(n * n)
	var out := PackedFloat32Array()
	out.resize(n * n)
	for j in n:
		var pre := PackedFloat64Array()
		pre.resize(n + 1)
		for i in n:
			pre[i + 1] = pre[i] + src[j * n + i]
		for i in n:
			var a: int = maxi(i - r, 0)
			var b: int = mini(i + r, n - 1)
			tmp[j * n + i] = (pre[b + 1] - pre[a]) / float(b - a + 1)
	for i in n:
		var pre2 := PackedFloat64Array()
		pre2.resize(n + 1)
		for j in n:
			pre2[j + 1] = pre2[j] + tmp[j * n + i]
		for j in n:
			var a2: int = maxi(j - r, 0)
			var b2: int = mini(j + r, n - 1)
			out[j * n + i] = (pre2[b2 + 1] - pre2[a2]) / float(b2 - a2 + 1)
	return out


## Road surface height at (x, z) (bilinear on the R field).
func road_h(x: float, z: float) -> float:
	var fx: float = clampf((x + HALF) / STEP, 0.0, float(NV - 1) - 0.0001)
	var fz: float = clampf((z + HALF) / STEP, 0.0, float(NV - 1) - 0.0001)
	var i: int = int(fx)
	var j: int = int(fz)
	var tx: float = fx - float(i)
	var tz: float = fz - float(j)
	var a: float = lerpf(_R[j * NV + i], _R[j * NV + i + 1], tx)
	var b: float = lerpf(_R[(j + 1) * NV + i], _R[(j + 1) * NV + i + 1], tx)
	return lerpf(a, b, tz)


## A straight road line whose profile is R sampled at ~1 m stations.
func add_r_line(name: String, a: Vector2, b: Vector2, core: float, kind: String, ext: float = 0.0) -> Dictionary:
	var L: Dictionary = _add_line(name, a, b, core, kind)
	var length: float = L["len"]
	var n: int = maxi(2, int(ceil(length)) + 1)
	var ds: float = length / float(n - 1)
	L["ds"] = ds
	L["ext"] = ext
	L["pins"] = []
	var prof := PackedFloat32Array()
	prof.resize(n)
	for k in n:
		var p: Vector2 = a + (L["dir"] as Vector2) * (ds * float(k))
		prof[k] = road_h(p.x, p.y)
	L["prof"] = prof
	return L


## Builds the road surface field and every road line from the layout (tools/worldgen3/w3_layout.gd). Called once
## before the generator's passes.
func setup(g) -> void:
	gen = g
	var net: Dictionary = Layout.network()
	junctions = _junction_points(net)
	_build_r()
	for e in net["grid_edges"]:
		var core: float = float(e["hw"]) + float(e["walk"]) + 0.3
		add_r_line(str(e["name"]), e["a"], e["b"], core, "suburb", core)
	for rd in net["roads"]:
		var pts: PackedVector2Array = rd["pts"]
		var core2: float = float(rd["core"])
		for k in pts.size() - 1:
			add_r_line("%s_%d" % [rd["name"], k], pts[k], pts[k + 1], core2, str(rd["tkind"]), core2)
		if rd.has("bulb"):
			var bc: Vector2 = rd["bulb"]
			var L: Dictionary = lines[lines.size() - 1]
			L["bulb"] = [bc, float(rd["bulb_r"]) + 1.0, road_h(bc.x, bc.y)]
	var rail: PackedVector2Array = net["rail"]
	for k in rail.size() - 1:
		add_r_line("rail_%d" % k, rail[k], rail[k + 1], Layout.RAIL_CORE, "rail", Layout.RAIL_CORE)
	_creek_crossings()
	_road_stats()


## Every place roads meet: grid nodes, the ends of free roads (on a grid node, a host road or a shared crossing)
## and where roads cross the railroad.
static func _junction_points(net: Dictionary) -> Array:
	var out: Array = []
	for k in net["nodes"]:
		out.append(Vector2(k))
	for rd in net["roads"]:
		var pts: PackedVector2Array = rd["pts"]
		for which in ["start", "end"]:
			if str(rd[which]) == "edge":
				continue
			var p: Vector2 = pts[0] if which == "start" else pts[pts.size() - 1]
			var dup := false
			for q in out:
				if (q as Vector2).distance_to(p) < 3.0:
					dup = true
					break
			if not dup:
				out.append(p)
	var rail: PackedVector2Array = net["rail"]
	for rd2 in net["roads"]:
		var rp: PackedVector2Array = rd2["pts"]
		for k in rp.size() - 1:
			for m in rail.size() - 1:
				var hit = Geometry2D.segment_intersects_segment(rp[k], rp[k + 1], rail[m], rail[m + 1])
				if hit != null:
					out.append(hit)
	return out


## Road height on line L at p: the road field at p's projection onto the line's axis (level across the road; past
## the line's ends the axis carries on, so extensions follow the field instead of a clamped end height).
func line_h(L: Dictionary, p: Vector2) -> float:
	var a: Vector2 = L["a"]
	var dir: Vector2 = L["dir"]
	var ext: float = float(L.get("ext", 0.0)) + 2.0
	var sv: float = clampf((p - a).dot(dir), -ext, float(L["len"]) + ext)
	var q: Vector2 = a + dir * sv
	return road_h(q.x, q.y)


func _raster_line(L: Dictionary) -> void:
	var a: Vector2 = L["a"]
	var b: Vector2 = L["b"]
	var dir: Vector2 = L["dir"]
	var length: float = L["len"]
	var core: float = L["core"]
	var ext: float = L.get("ext", 0.0)
	var prof: PackedFloat32Array = L["prof"]
	var country: bool = str(L.get("kind", "")) == "country"
	var hmin := INF
	var hmax := -INF
	for v in prof:
		hmin = minf(hmin, v)
		hmax = maxf(hmax, v)
	var lo: Vector2 = a.min(b) - Vector2(core, core)
	var hi: Vector2 = a.max(b) + Vector2(core, core)
	var reach: float = _reach(lo, hi, hmin, hmax, 4.0, 5.0)
	var rg: Array = _range(lo - Vector2(reach, reach), hi + Vector2(reach, reach))
	for j in range(rg[2], rg[3] + 1):
		for i in range(rg[0], rg[1] + 1):
			var p := Vector2(-HALF + float(i) * STEP, -HALF + float(j) * STEP)
			var rel: Vector2 = p - a
			var s: float = rel.dot(dir)
			var lat: float = absf(rel.cross(dir))
			var dl: float = maxf(lat - core, 0.0)
			var de: float = maxf(maxf(-s - ext, s - length - ext), 0.0)
			var d: float = sqrt(dl * dl + de * de)
			if d > reach:
				continue
			var q: Vector2 = a + dir * clampf(s, -ext, length + ext)
			var h: float = road_h(q.x, q.y)
			var sw0: float = _sw[j * NV + i]
			_accum(j * NV + i, d, h, 3, 4.0, 5.0)
			if country:
				_swr[j * NV + i] += _sw[j * NV + i] - sw0


## Culverts only where a road (not the rail) crosses the creek.
func _creek_crossings() -> void:
	culverts.clear()
	for i in _cpts.size() - 1:
		var a: Vector2 = _cpts[i]
		var b: Vector2 = _cpts[i + 1]
		for L in lines:
			if str(L["kind"]) == "rail":
				continue
			var hit = Geometry2D.segment_intersects_segment(a, b, L["a"], L["b"])
			if hit == null:
				continue
			var dup := false
			for cv in culverts:
				if (cv["c"] as Vector2).distance_to(hit) < 4.0:
					dup = true
			if not dup:
				var sh: float = _cum[i] + a.distance_to(hit)
				culverts.append({"c": hit, "d": (b - a).normalized(), "s": sh, "line": L["name"], "core": float(L["core"]), "t": [12.0, 12.0], "bed": bed_h(sh)})


func street_h(p: Vector2) -> float:
	if in_flat(p.x, p.y):
		return 0.0
	var best := INF
	var bh := 0.0
	for L in lines:
		var a: Vector2 = L["a"]
		var d: float = p.distance_to(Geometry2D.get_closest_point_to_segment(p, a, L["b"]))
		if d < best:
			best = d
			bh = line_h(L, p)
	return bh


## Farmstead level (same rules as Dead Acres 2): every W3 farm is a "custom" frame on its road's edge.
func farm_site(fi: int, f: Dictionary, fr: Dictionary, ext: Rect2) -> float:
	var inward: Vector2 = fr["inward"]
	var F: Vector2 = fr["F"]
	var yaw: float = fr["yaw"]
	var s: Vector2 = (fr["o"] as Vector2) + inward * 2.0
	var h_road: float = street_h(s - inward * 0.5)
	var v0: float = ext.position.y - 2.0
	var cl := Vector2(ext.get_center().x, v0 * 0.5)
	var half := Vector2(ext.size.x * 0.5 + 2.0, -v0 * 0.5)
	var c: Vector2 = gen.lp(F, yaw, cl.x, cl.y)
	var hm: float = mean_natural(c, half, yaw)
	var room: float = maxf(0.15, 0.07 * F.distance_to(s))
	var h: float = clampf(hm, h_road - room, h_road + room)
	for k in 24:
		var u: float = (float(k % 6) / 5.0 * 2.0 - 1.0) * (half.x + 2.0)
		var v: float = (float(k / 6) / 3.0 * 2.0 - 1.0) * (half.y + 2.0)
		if absf(u) < half.x + 1.9 and absf(v) < half.y + 1.9:
			continue
		var q: Vector2 = c + Vector2(cos(yaw) * u + sin(yaw) * v, -sin(yaw) * u + cos(yaw) * v)
		var cd: float = core_dist(q)
		if cd < 10.0 and q.distance_to(s) > 14.0:
			var hs: float = street_h(q)
			var allow: float = 0.15 + 0.3 * maxf(cd, 0.0)
			h = clampf(h, hs - allow, hs + allow)
	add_level(c, half, yaw, h, 1, 3.0, 5.0)
	add_street_ramp(s, F, 6.0, h)
	stats["farm_%d" % fi] = [snappedf(h, 0.01), snappedf(hm, 0.01), snappedf(h_road, 0.01)]
	return h


# ------------------------------------------------------------------ solve (level plat instead of the W2 downtown square)

func solve() -> void:
	var t0 := Time.get_ticks_msec()
	var nn: int = NV * NV
	_sw.resize(nn)
	_swr.resize(nn)
	_swr.fill(0.0)
	_swh.resize(nn)
	_cp.resize(nn)
	_ch.resize(nn)
	_base.resize(nn)
	_sw.fill(0.0)
	_swh.fill(0.0)
	_cp.fill(-1)
	_ch.fill(0.0)
	for j in NV:
		for i in NV:
			_base[j * NV + i] = natural(-HALF + float(i) * STEP, -HALF + float(j) * STEP)
	for sq in Layout.FLAT:
		var r: Rect2 = sq
		_raster({"t": 0, "c": r.get_center(), "half": r.size * 0.5, "yaw": 0.0, "h": 0.0, "pri": 0, "bmin": 4.0, "k": 5.0})
	for L in lines:
		_raster_line(L)
		if L.has("bulb"):
			var bl: Array = L["bulb"]
			_raster({"t": 2, "c": bl[0], "r": float(bl[1]), "h": float(bl[2]), "pri": 3, "bmin": 4.0, "k": 5.0})
	for c in cons:
		_raster(c)
	grid.resize(nn)
	var cores := 0
	for k in nn:
		if _cp[k] >= 0:
			grid[k] = _ch[k]
			cores += 1
		else:
			grid[k] = (W0 * _base[k] + _swh[k]) / (W0 + _sw[k])
	stats["country_banks"] = _country_banks()
	solved = true
	_carve_creek()
	var capped := 0
	for c in cons:
		var fp: Array = c.get("fp", [])
		if fp.is_empty():
			continue
		var fc: Vector2 = fp[0]
		var fh: Vector2 = fp[1]
		var yaw: float = c["yaw"]
		var cs: float = cos(yaw)
		var sn: float = sin(yaw)
		var cap: float = float(c["h"]) + 0.05
		var rg: Array = _range(fc - Vector2(1, 1) * (fh.length() + 3.0), fc + Vector2(1, 1) * (fh.length() + 3.0))
		for j in range(rg[2], rg[3] + 1):
			for i in range(rg[0], rg[1] + 1):
				var k2: int = j * NV + i
				if _cp[k2] >= 2 or grid[k2] <= cap:
					continue
				var dx: float = -HALF + float(i) * STEP - fc.x
				var dz: float = -HALF + float(j) * STEP - fc.y
				var u: float = dx * cs - dz * sn
				var v: float = dx * sn + dz * cs
				if absf(u) <= fh.x + 2.9 and absf(v) <= fh.y + 2.9:
					var nv: float = cap if _cp[k2] < 1 else maxf(cap, _ch[k2] - 0.55)
					if nv < grid[k2]:
						grid[k2] = nv
						capped += 1
	stats["capped_vertices"] = capped
	stats["cliff_relaxed"] = _relax_cliffs()
	solved = true
	stats["solve_ms"] = Time.get_ticks_msec() - t0
	stats["constraints"] = cons.size()
	stats["core_vertices"] = cores
	_sw = PackedFloat32Array()
	_swr = PackedFloat32Array()
	_swh = PackedFloat32Array()
	_cp = PackedInt32Array()
	_ch = PackedFloat32Array()


func _relax_cliffs() -> int:
	var prot := PackedByteArray()
	prot.resize(NV * NV)
	for c in cons:
		var fp: Array = c.get("fp", [])
		if fp.is_empty():
			continue
		var fc: Vector2 = fp[0]
		var fh: Vector2 = fp[1]
		var yaw: float = c["yaw"]
		var rg: Array = _range(fc - Vector2(1, 1) * (fh.length() + 1.0), fc + Vector2(1, 1) * (fh.length() + 1.0))
		for j in range(rg[2], rg[3] + 1):
			for i in range(rg[0], rg[1] + 1):
				var dx: float = -HALF + float(i) * STEP - fc.x
				var dz: float = -HALF + float(j) * STEP - fc.y
				var u: float = absf(dx * cos(yaw) - dz * sin(yaw))
				var v: float = absf(dx * sin(yaw) + dz * cos(yaw))
				if u <= fh.x + 0.45 and v <= fh.y + 0.45:
					prot[j * NV + i] = 1
	var moved := 0
	var lim := 1.15
	for _it in 4:
		var any := false
		for j in range(1, NV - 1):
			for i in range(1, NV - 1):
				var k: int = j * NV + i
				if prot[k] == 1 or _cp[k] >= 2:
					continue
				var x: float = -HALF + float(i) * STEP
				var z: float = -HALF + float(j) * STEP
				if in_flat(x, z) or in_culvert(Vector2(x, z), 4.0):
					continue
				var lo: float = minf(minf(grid[k - 1], grid[k + 1]), minf(grid[k - NV], grid[k + NV]))
				if grid[k] - lo > lim:
					grid[k] = lo + lim
					moved += 1
					any = true
		if not any:
			break
	return moved


## The Dead Acres 2 carve, without its east-of-town pre-test (Cedar Creek runs west of town).
func _carve_creek() -> void:
	holes.clear()
	nrm_h.clear()
	for cv in culverts:
		var L: Dictionary = line_by[cv["line"]]
		var c: Vector2 = cv["c"]
		var bed: float = bed_h(float(cv["s"]))
		var rh: float = line_h(L, c)
		var core: float = cv["core"]
		var a_max: float = core + EMB_SLOPE * (rh - bed - (CV_OPEN_H + 0.45))
		var a_f: float = maxf(floor(a_max / STEP) * STEP, ceil((core + 1.0) / STEP) * STEP)
		cv["t"] = [a_f, a_f]
		cv["face"] = [a_f, a_f]
		cv["rh"] = rh
		cv["top"] = rh - (a_f - core) / EMB_SLOPE
		cv["bed"] = bed
	var carved := 0
	for j in NV:
		var z: float = -HALF + float(j) * STEP
		for i in NV:
			var x: float = -HALF + float(i) * STEP
			if x > Layout.CREEK_XMAX:
				continue
			var cs2: Vector2 = creek_closest(x, z)
			if cs2.x > CH_TOP + 9.0:
				continue
			var p := Vector2(x, z)
			if in_culvert(p, 0.01) or core_dist(p) < 0.5:
				continue
			var hc: float = channel_h(cs2.x, cs2.y)
			var k2: int = j * NV + i
			if hc < grid[k2]:
				grid[k2] = hc
				carved += 1
	stats["creek_carved_vertices"] = carved
	for cv in culverts:
		var L2: Dictionary = line_by[cv["line"]]
		var c2: Vector2 = cv["c"]
		var d: Vector2 = cv["d"]
		var n: Vector2 = L2["dir"]
		var core2: float = cv["core"]
		var a_f2: float = cv["face"][0]
		var LREG := 30.0
		var AREG: float = a_f2 + 16.0
		var rg: Array = _range(c2 - Vector2(1, 1) * (LREG + AREG), c2 + Vector2(1, 1) * (LREG + AREG))
		for j in range(rg[2], rg[3] + 1):
			for i in range(rg[0], rg[1] + 1):
				var q := Vector2(-HALF + float(i) * STEP, -HALF + float(j) * STEP)
				var a: float = absf((q - c2).dot(d))
				var l: float = (q - c2).dot(n)
				if a > AREG or absf(l) > LREG or core_dist(q) < 0.5:
					continue
				var rh2: float = line_h(L2, c2 + n * l)
				var off: float = maxf(a - core2, 0.0) / EMB_SLOPE
				var nb: float = _natural_base(q.x, q.y)
				var fill: float = clampf(nb, rh2 - off, rh2 + off)
				var csq: Vector2 = creek_closest(q.x, q.y)
				var chan: float = channel_h(csq.x, csq.y) if csq.x < CH_TOP + 9.0 else INF
				var v: float
				if a <= a_f2 + 0.01:
					v = fill
					if a > a_f2 - 0.01 and absf(l) < 2.0:
						v = minf(fill, chan)
						nrm_h[Vector2i(i, j)] = fill
				else:
					var wl: float = CV_HALF + (a - a_f2) * tan(deg_to_rad(30.0))
					if a - a_f2 < CV_WING * cos(deg_to_rad(30.0)) + 0.3 and absf(l) > wl:
						v = maxf(rh2 - off, minf(fill, chan))
					else:
						v = minf(fill, chan)
				var w: float = (1.0 - smoothstep(LREG - 12.0, LREG, absf(l))) * (1.0 - smoothstep(AREG - 7.0, AREG, a))
				var k3: int = j * NV + i
				grid[k3] = lerpf(grid[k3], v, w)
		for sg in [-1.0, 1.0]:
			for ln in [-3.0, -1.0, 1.0]:
				var corner: Vector2 = c2 + d * sg * (a_f2 - 1.0) + n * (ln + 1.0)
				holes[Vector2i(int(floor((corner.x + HALF) / STEP)), int(floor((corner.y + HALF) / STEP)))] = true
	stats["culverts"] = culverts.map(func(cv): return [str(cv["line"]), snappedf(float(cv["face"][0]), 0.1), snappedf(float(cv["top"]) - float(cv["bed"]), 0.01)])

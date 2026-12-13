extends RefCounted
## Dead Acres 2 terrain designer (bake-only). Natural rolling ground + graded roads + level building pads, as one
## heightfield on the terrain grid (2 m, origin -480, 481 x 481), which is exactly what the baked terrain mesh,
## its collision and the runtime heightmap are made of.
##
##   natural(x, z)   layered noise: flat downtown, mild undulation in the suburbs, rolling farmland hills, a ridge
##                   across the south road and a creek valley across the east road
##   roads           every road is a straight line with its own longitudinal profile (1 m stations): smoothed natural
##                   ground, grade-limited (~5.5 %), level plateaus at every junction, no crossfall. The road "core"
##                   (carriageway + sidewalks + verge) is exactly at the profile height.
##   constraints     level pads (buildings, farmsteads, yards, squares), ramps (driveways, farm lanes) and discs (cul-
##                   de-sac bulb); recorded during the generator's planning pass.
##   solve()         rasterises everything onto the grid: inside a core the ground IS the constraint height; outside,
##                   an inverse-distance (Shepard) blend of the nearby constraints and the natural ground, whose
##                   banks get wider the more they cut or fill (B = max(Bmin, k * |dh|)), so no cliffs.
##   sample(x, z)    the grid, interpolated on the same two triangles per cell as the terrain mesh.
##   drape(...)      emits a surface that lies exactly on those triangles (+ offset): roads, sidewalks, pads, fields.

const HALF := 480.0
const STEP := 2.0
const NV := 481
const DOWNTOWN := 190.0          # |x|, |z| <= this: the city centre, level at h = 0
const FLAT := 188.0              # natural ground is level (0) within |x|, |z| <= this (the city + its edge sidewalks)
const CREEK_X := 280.0           # the creek valley lies east of this (cheap pre-test)
const SUB_RISE := 240.0          # suburban undulation reaches full strength here
const FARM0 := 284.0             # farmland relief starts just outside the ring road (282) ...
const FARM1 := 334.0             # ... and is full from here
const W0 := 2.0                  # weight of the natural ground in the Shepard blend
const GRADE := 0.055             # slope limit before smoothing
const GRADE_MAX := 0.062         # final max road grade (the limiter tightens until the smoothed profile meets it)
const SUB_CORE := 6.3            # suburban street core half width: 4 m lanes + 2 m sidewalk + 0.3 m verge
const COUNTRY_CORE := 6.0        # country road: 3.5 m lanes + 2.5 m gravel shoulder / verge
const FARM_ROAD_CORE := 4.6
const CDS_CORE := 5.0
const PLATEAU := 7.0             # junction plateau half length on each road
const RING_PLATEAU := 6.0        # ring junction plateau half length (longer free spans = gentler vertical curves)
const SUB_SWELL := 5.2           # amplitude of the suburban long-wave swell (noise ~+-0.5 -> about +-2.6 m)
const RING_NODE_MAX := 2.3       # ring junction heights (corners: RING_CORNER_MAX); cont roads must climb them at <= 6 %
const RING_CORNER_MAX := 3.0
const RING_NODE_STEP := 1.3      # max height difference of neighbouring ring junctions (vertical curve radius >= 400 m)
const CROSS_STEP := 0.8          # middle ring <-> ring road junctions on the same avenue (37 m apart)
const EDGE_STEP := 1.6           # middle ring junction height vs the level city edge (59 m away)
## Vertical curvature limits (1 / min crest-sag radius): fast roads keep a car on the ground at ~160 km/h
## (v^2 * k < g needs R > 200 m; 400 m leaves margin), town streets are slower.
const K_FAST := 1.0 / 400.0
const K_TOWN := 1.0 / 140.0
## Squares the generator builds as level corner lots at h = 0 (ball field, trailer park) with their streets.
const FLAT_SQUARES := [Rect2(180.0, -245.0, 65.0, 65.0), Rect2(180.0, 180.0, 65.0, 65.0)]
## Creek valley (dry creek bed with a trickle) crossing the east country road and the orchard road.
## Each road crossing is a straight run square to the road (a box culvert runs straight under it), centred 1 m off a
## grid line so the two grid vertices beside the culvert mouth sit in the flat creek bed (CULVERT_AT; the meander
## fades out near them).
const CREEK := [Vector2(306, -495), Vector2(309, -300), Vector2(315, -150), Vector2(317, -27), Vector2(317, 27),
	Vector2(333, 71), Vector2(375, 71), Vector2(399, 102), Vector2(495, 126)]
const CULVERT_AT := [Vector2(317, 0), Vector2(354, 71)]

var gen
var n_hills := FastNoiseLite.new()
var n_med := FastNoiseLite.new()
var n_bump := FastNoiseLite.new()
var n_sub := FastNoiseLite.new()   # long-wavelength swell across the suburbs (streets climb / dip <= 6 %)
var lines: Array = []            # {name, a, b, dir, len, core, ds, prof: PackedFloat32Array, kind}
var line_by: Dictionary = {}
var nodes: Dictionary = {}       # Vector2i -> ring junction height
var held_nodes: Dictionary = {}  # ring junctions the neighbour smoothing must not move (cul-de-sac avenues)
var cons: Array = []             # recorded constraints
var recording := false
var solved := false
var grid := PackedFloat32Array()
var farm_h: Array = []           # level height of each farmstead (Rural.FARMS order)
var pads_seen: Array = []        # building pads laid so far in this generator pass: {c, half, yaw, h} (both passes)
var farm_frames: Array = []
var stats: Dictionary = {}


func _init() -> void:
	n_hills.seed = 4242
	n_hills.frequency = 0.0055
	n_hills.fractal_octaves = 3
	n_med.seed = 777
	n_med.frequency = 0.02
	n_med.fractal_octaves = 2
	n_bump.seed = 1312
	n_bump.frequency = 0.07
	n_bump.fractal_octaves = 1
	n_sub.seed = 9031
	n_sub.frequency = 0.0042
	n_sub.fractal_octaves = 1
	_creek_init()


# ------------------------------------------------------------------ natural ground

func natural(x: float, z: float) -> float:
	var h: float = _natural_base(x, z)
	if x > CREEK_X and not _bed.is_empty():
		var cs: Vector2 = creek_closest(x, z)
		if cs.x < CH_TOP + 9.0:
			h = minf(h, channel_h(cs.x, cs.y))
	return h


func _natural_base(x: float, z: float) -> float:
	var m: float = maxf(absf(x), absf(z))
	if m <= FLAT:
		return 0.0
	var hills: float = n_hills.get_noise_2d(x, z)
	var med: float = n_med.get_noise_2d(x, z)
	var bump: float = n_bump.get_noise_2d(x, z)
	var a_sub: float = smoothstep(FLAT, SUB_RISE, m)
	var a_farm: float = smoothstep(FARM0, FARM1, m)
	var sub: float = SUB_SWELL * n_sub.get_noise_2d(x, z) + 1.1 * hills + 0.6 * med + 0.14 * bump
	var farm: float = 3.9 * hills + 1.5 * med + 0.5 * bump + 1.8 * smoothstep(FARM0 + 4.0, 450.0, m) + ridge(x, z)
	var h: float = a_sub * lerpf(sub, farm, a_farm) + creek_depth(x, z) * smoothstep(FARM0, FARM0 + 14.0, m)
	return h * (1.0 - flat_mask(x, z))


## East-west ridge across the south farmland (the south country road cuts through it).
func ridge(x: float, z: float) -> float:
	var zr: float = 428.0 + 6.0 * sin(x * 0.018 + 0.7)
	var d: float = z - zr
	return 4.6 * exp(-d * d / (2.0 * 12.5 * 12.5))


func creek_dist(x: float, z: float) -> float:
	return creek_dist_s(x, z).x


## (distance to the raw CREEK polyline, station along it)
func creek_dist_s(x: float, z: float) -> Vector2:
	var p := Vector2(x, z)
	var best := INF
	var bs := 0.0
	var acc := 0.0
	for i in CREEK.size() - 1:
		var a: Vector2 = CREEK[i]
		var b: Vector2 = CREEK[i + 1]
		var q: Vector2 = Geometry2D.get_closest_point_to_segment(p, a, b)
		var d: float = p.distance_to(q)
		if d < best:
			best = d
			bs = acc + a.distance_to(q)
		acc += a.distance_to(b)
	return Vector2(best, bs)


## Valley: broad 3.2 m deep swale (the creek channel is cut into its floor, see channel_h).
func creek_depth(x: float, z: float) -> float:
	if x < CREEK_X - 40.0:
		return 0.0
	var ds: Vector2 = creek_dist_s(x, z)
	var d: float = ds.x
	if d > 60.0:
		return 0.0
	var h: float = -3.2 * exp(-d * d / (2.0 * 10.5 * 10.5))   # the channel itself is carved by natural() / _carve_creek
	if not _vextra.is_empty():
		# the valley floor is lowered where it would rise downstream, as a broad trough (no trench)
		var f: float = clampf(ds.y / 2.0, 0.0, float(_vextra.size() - 1) - 0.001)
		var i: int = int(f)
		h -= lerpf(_vextra[i], _vextra[i + 1], f - float(i)) * exp(-d * d / (2.0 * 17.0 * 17.0))
	return h



## ---- creek channel: a carved bed (CH_BED half width) with sloped earthen banks up to CH_TOP, CH_DEPTH deep, on
## a bed profile that only falls downstream (water never runs uphill). Built in _creek_init from the valley
## ground (_natural_base) along the CREEK polyline at 2 m stations.
const CH_DEPTH := 1.05
const CH_BED := 0.9
const CH_TOP := 3.4
const CH_SIDE := 0.45            # slope of the ground beyond the bank top where the bed lies deeper (cuts)
const WATER_D := 0.32            # water depth over the bed
const HW_TOP := 1.9              # culvert headwall top above the bed
var _cum := PackedFloat32Array()  # cumulative length at each CREEK vertex
var _bed := PackedFloat32Array()  # bed height every 2 m along the creek
var _vextra := PackedFloat32Array()   # valley lowering every 2 m along the RAW polyline (monotone floor)
var creek_len := 0.0
var _cpts := PackedVector2Array()  # meandering creek centreline, ~0.5 m points
var _chash: Dictionary = {}       # Vector2i (16 m cell) -> segment indices
var culverts: Array = []          # {c, d, s, line, t: [upstream, downstream] headwall distances, bed}


func _creek_init() -> void:
	# valley floor along the raw polyline: lower it where it would climb downstream (running minimum in the
	# direction that needs least), spread as a broad trough by creek_depth
	_vextra.clear()
	var rc := PackedFloat32Array([0.0])
	for i in CREEK.size() - 1:
		rc.append(rc[i] + (CREEK[i] as Vector2).distance_to(CREEK[i + 1]))
	var nr: int = int(ceil(rc[rc.size() - 1] / 2.0)) + 1
	var fl := PackedFloat32Array()
	fl.resize(nr)
	for k in nr:
		var sk: float = minf(float(k) * 2.0, rc[rc.size() - 1])
		var seg := 0
		while seg < CREEK.size() - 2 and sk > rc[seg + 1]:
			seg += 1
		var pp: Vector2 = (CREEK[seg] as Vector2).lerp(CREEK[seg + 1], clampf((sk - rc[seg]) / maxf(rc[seg + 1] - rc[seg], 0.001), 0.0, 1.0))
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
	# meandering centreline: the CREEK polyline every 2 m with a lateral wander of up to ~4 m (two sine waves)
	var raw_cum := PackedFloat32Array([0.0])
	for i in CREEK.size() - 1:
		raw_cum.append(raw_cum[i] + (CREEK[i] as Vector2).distance_to(CREEK[i + 1]))
	var raw_len: float = raw_cum[raw_cum.size() - 1]
	_cpts.clear()
	var sr := 0.0
	while sr <= raw_len + 0.01:
		var seg := 0
		while seg < CREEK.size() - 2 and sr > raw_cum[seg + 1]:
			seg += 1
		var a: Vector2 = CREEK[seg]
		var b: Vector2 = CREEK[seg + 1]
		var tt: float = clampf((sr - raw_cum[seg]) / maxf(raw_cum[seg + 1] - raw_cum[seg], 0.001), 0.0, 1.0)
		# smooth the corners: blend the direction of neighbouring segments near the vertices
		var p: Vector2 = a.lerp(b, tt)
		var dirr: Vector2 = (b - a).normalized()
		var side := Vector2(-dirr.y, dirr.x)
		var fade: float = smoothstep(0.0, 30.0, sr) * smoothstep(0.0, 30.0, raw_len - sr)
		for ca in CULVERT_AT:
			fade *= smoothstep(16.0, 34.0, p0_dist(a.lerp(b, tt), ca))
		var off: float = (2.6 * sin(sr / 23.0) + 1.3 * sin(sr / 9.3 + 1.3)) * fade
		_cpts.append(p + side * off)
		sr += 2.0
	# chaikin-smooth the polyline corners twice (keeps the ends)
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
	# spatial hash of the segments (16 m cells, each segment registered in every cell within 16 m of it)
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
		var p: Vector2 = creek_point(minf(float(k) * 2.0, creek_len))
		v[k] = _natural_base(p.x, p.y)
	# running minimum in the direction that cuts least, then a monotone-preserving blur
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
	var b: PackedFloat32Array = fwd if cut_f <= cut_b else bwd
	for _r in 3:
		b = _blur(b, 4)
	for k in n:
		b[k] -= CH_DEPTH
	_bed = b
	stats["creek_bed"] = [snappedf(b[0], 0.01), snappedf(b[n - 1], 0.01), "fwd" if cut_f <= cut_b else "bwd"]


static func p0_dist(p: Vector2, q: Vector2) -> float:
	return p.distance_to(q)


func creek_point(s: float) -> Vector2:
	var sc: float = clampf(s, 0.0, creek_len)
	var lo := 0
	var hi: int = _cum.size() - 1
	while hi - lo > 1:
		var mid: int = (lo + hi) >> 1
		if _cum[mid] <= sc:
			lo = mid
		else:
			hi = mid
	var t: float = clampf((sc - _cum[lo]) / maxf(_cum[hi] - _cum[lo], 0.0001), 0.0, 1.0)
	return _cpts[lo].lerp(_cpts[hi], t)


func creek_pts() -> PackedVector2Array:
	return _cpts


func creek_dir(s: float) -> Vector2:
	return (creek_point(minf(s + 1.0, creek_len)) - creek_point(maxf(s - 1.0, 0.0))).normalized()


## (distance to the creek centreline, station along it); (INF, 0) farther than 16 m.
func creek_closest(x: float, z: float) -> Vector2:
	var p := Vector2(x, z)
	var key := Vector2i(int(floor(x / 16.0)), int(floor(z / 16.0)))
	if not _chash.has(key):
		return Vector2(INF, 0.0)
	var best := INF
	var bs := 0.0
	for i in (_chash[key] as PackedInt32Array):
		var a: Vector2 = _cpts[i]
		var q: Vector2 = Geometry2D.get_closest_point_to_segment(p, a, _cpts[i + 1])
		var d: float = p.distance_to(q)
		if d < best:
			best = d
			bs = _cum[i] + a.distance_to(q)
	return Vector2(best, bs)


func bed_h(s: float) -> float:
	var f: float = clampf(s / 2.0, 0.0, float(_bed.size() - 1) - 0.001)
	var i: int = int(f)
	return lerpf(_bed[i], _bed[i + 1], f - float(i))


func water_h(s: float) -> float:
	return bed_h(s) + WATER_D


## Channel surface at distance d from the centreline, station s: flat bed, smooth bank up to CH_TOP, then a
## CH_SIDE slope (only matters where the bed was cut below the valley floor).
func channel_h(d: float, s: float) -> float:
	return bed_h(s) + CH_DEPTH * smoothstep(CH_BED, CH_TOP, d) + maxf(d - CH_TOP, 0.0) * CH_SIDE


## Inside a culvert (between its two headwalls, under the road fill)?
func in_culvert(p: Vector2, margin: float = 0.0) -> bool:
	for cv in culverts:
		var c: Vector2 = cv["c"]
		var d: Vector2 = cv["d"]
		var along: float = (p - c).dot(d)
		var lat: float = absf((p - c).cross(d))
		var t: Array = cv["t"]
		if lat < 9.0 and along > -float(t[0]) - margin and along < float(t[1]) + margin:
			return true
	return false


## Road crossings of the creek: where each road line cuts the polyline (box culverts go there).
func _creek_crossings() -> void:
	culverts.clear()
	for i in _cpts.size() - 1:
		var a: Vector2 = _cpts[i]
		var b: Vector2 = _cpts[i + 1]
		for L in lines:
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


## Box culverts (w2_rural._culvert): the barrel runs straight under the road, square to it; each end is a headwall
## set flush into the road embankment, which comes down from the shoulder at 1:EMB_SLOPE to the headwall top.
const EMB_SLOPE := 2.0             # culvert embankment: 1 m down per 2 m out (26.6 deg), a real road fill
const CV_OPEN_W := 1.6             # barrel opening (inside), metres
const CV_OPEN_H := 1.2
const CV_HALF := 3.1               # headwall half width (covers the 3 grid cells of the terrain hole behind it)
const CV_WING := 2.8               # wing wall length (flared 30 deg)
var holes: Dictionary = {}         # Vector2i(i, j) grid cell -> true: no terrain triangles (the culvert covers it)
var nrm_h: Dictionary = {}         # Vector2i(i, j) -> height vertex_normal uses instead (carved culvert-mouth vertices)


## After the grade solve: shape each road embankment over the creek (1:EMB_SLOPE fill, crisp toe), place the
## headwalls on the grid lines where that fill has come down to the culvert top, carve the channel everywhere
## outside the culverts, and cut the terrain hole behind each headwall (the culvert's own cover slab, built
## from the same embankment plane, closes it).
func _carve_creek() -> void:
	holes.clear()
	nrm_h.clear()
	for cv in culverts:
		var L: Dictionary = line_by[cv["line"]]
		var c: Vector2 = cv["c"]
		var bed: float = bed_h(float(cv["s"]))
		var rh: float = line_h(L, c)
		var core: float = cv["core"]
		# headwall face: the last grid line out from the road where the embankment still stands over the lintel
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
			if x < CREEK_X:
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
	# embankments over each culvert (blended into the solved ground at the edges of the region)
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
				var fill: float = clampf(nb, rh2 - off, rh2 + off)   # planar 1:2 bank between road and natural ground
				var csq: Vector2 = creek_closest(q.x, q.y)
				var chan: float = channel_h(csq.x, csq.y) if csq.x < CH_TOP + 9.0 else INF
				var v: float
				if a <= a_f2 + 0.01:
					v = fill
					if a > a_f2 - 0.01 and absf(l) < 2.0:
						v = minf(fill, chan)   # the two vertices beside the opening: creek bed
						nrm_h[Vector2i(i, j)] = fill   # shade the ground round the hole as if uncarved
				else:
					var wl: float = CV_HALF + (a - a_f2) * tan(deg_to_rad(30.0))
					if a - a_f2 < CV_WING * cos(deg_to_rad(30.0)) + 0.3 and absf(l) > wl:
						v = maxf(rh2 - off, minf(fill, chan))   # behind a wing wall: the embankment it retains
					else:
						v = minf(fill, chan)
				var w: float = (1.0 - smoothstep(LREG - 12.0, LREG, absf(l))) * (1.0 - smoothstep(AREG - 7.0, AREG, a))
				var k3: int = j * NV + i
				grid[k3] = lerpf(grid[k3], v, w)
		# terrain hole: the 3 cells behind each headwall, between the face row and the row 2 m in
		for sg in [-1.0, 1.0]:
			for ln in [-3.0, -1.0, 1.0]:
				# cell spanning l in [ln, ln + 2] and a in [a_f - 2, a_f] (grid aligned: c sits on grid lines along d)
				var corner: Vector2 = c2 + d * sg * (a_f2 - 1.0) + n * (ln + 1.0)
				holes[Vector2i(int(floor((corner.x + HALF) / STEP)), int(floor((corner.y + HALF) / STEP)))] = true
	stats["culverts"] = culverts.map(func(cv): return [str(cv["line"]), snappedf(float(cv["face"][0]), 0.1), snappedf(float(cv["top"]) - float(cv["bed"]), 0.01)])


## Embankment height the culvert cover follows at grid vertex (i, j) (the uncarved fill: what the terrain would be
## without the hole), for the culvert's cover slab.
func culvert_fill_h(cv: Dictionary, q: Vector2) -> float:
	var L: Dictionary = line_by[cv["line"]]
	var c: Vector2 = cv["c"]
	var n: Vector2 = L["dir"]
	var a: float = absf((q - c).dot(cv["d"]))
	var l: float = (q - c).dot(n)
	var rh: float = line_h(L, c + n * l)
	var off: float = maxf(a - float(cv["core"]), 0.0) / EMB_SLOPE
	return clampf(_natural_base(q.x, q.y), rh - off, rh + off)


func flat_mask(x: float, z: float) -> float:
	var best := 0.0
	for sq in FLAT_SQUARES:
		var r: Rect2 = sq
		var dx: float = maxf(maxf(r.position.x - x, x - r.end.x), 0.0)
		var dz: float = maxf(maxf(r.position.y - z, z - r.end.y), 0.0)
		best = maxf(best, 1.0 - smoothstep(8.0, 34.0, sqrt(dx * dx + dz * dz)))
	return best


## Mean natural height over an oriented rectangle (5 x 5 samples).
func mean_natural(c: Vector2, half: Vector2, yaw: float) -> float:
	var s := 0.0
	for i in 5:
		for j in 5:
			var u: float = (float(i) / 4.0 * 2.0 - 1.0) * half.x
			var v: float = (float(j) / 4.0 * 2.0 - 1.0) * half.y
			var p: Vector2 = c + Vector2(cos(yaw) * u + sin(yaw) * v, -sin(yaw) * u + cos(yaw) * v)
			s += natural(p.x, p.y)
	return s / 25.0


# ------------------------------------------------------------------ roads

func _add_line(name: String, a: Vector2, b: Vector2, core: float, kind: String) -> Dictionary:
	var L := {"name": name, "a": a, "b": b, "dir": (b - a).normalized(), "len": a.distance_to(b), "core": core, "kind": kind}
	lines.append(L)
	line_by[name] = L
	return L


## Builds every road line and its profile. Called once before the generator's passes.
func setup(g) -> void:
	gen = g
	var Rural = load("res://tools/worldgen2/w2_rural.gd")
	var city: Array = gen.CITY
	var R: float = gen.RING
	var edge: float = float(city[city.size() - 1]) + gen.CW
	# ring junction heights (ring road and middle ring street): smoothed natural ground, small near the town, level 0
	# round the two flat corner squares
	var M: float = gen.MID
	for RR in [M, R]:
		var stops0: Array = [-RR] + city + [RR]
		for s in [-1.0, 1.0]:
			for p in stops0:
				for key in [Vector2i(int(p), int(s * RR)), Vector2i(int(s * RR), int(p))]:
					if nodes.has(key):
						continue
					var q := Vector2(key)
					var t := 0.0
					for k in 9:
						var o := Vector2.ZERO if k == 0 else Vector2(cos(k * TAU / 8.0), sin(k * TAU / 8.0)) * 22.0
						t += natural(q.x + o.x, q.y + o.y)
					t /= 9.0
					var corner: bool = absf(q.x) > RR - 1.0 and absf(q.y) > RR - 1.0
					t = clampf(t, -RING_CORNER_MAX, RING_CORNER_MAX) if corner else clampf(t, -RING_NODE_MAX, RING_NODE_MAX)
					nodes[key] = t
	# the avenues with a cul-de-sac T halfway along keep their middle-ring end gentle (the T is a level plateau)
	for c0 in Rural.CUL_DE_SACS:
		var vert0: bool = str(c0["band"]) == "w" or str(c0["band"]) == "e"
		var kc := Vector2i(int(signf(float(c0["x"])) * M), int(c0["entry"])) if vert0 else Vector2i(int(c0["entry"]), int(signf(float(c0["x"])) * M))
		if nodes.has(kc):
			nodes[kc] = clampf(float(nodes[kc]), -1.1, 1.1)
			held_nodes[kc] = true
	for sq in FLAT_SQUARES:
		var r: Rect2 = sq
		for key in nodes.keys():
			if Rect2(r.position - Vector2(1, 1), r.size + Vector2(2, 2)).has_point(Vector2(key)):
				nodes[key] = 0.0
	# neighbouring junctions along each ring (60-65 m apart) differ by <= RING_NODE_STEP; along each continuation the
	# middle-ring and ring-road junctions (37 m apart) by <= CROSS_STEP
	for _it in 60:
		for RR2 in [M, R]:
			var stops1: Array = [-RR2] + city + [RR2]
			for s in [-1.0, 1.0]:
				for i in stops1.size() - 1:
					for horiz in [true, false]:
						var ka := Vector2i(int(stops1[i]), int(s * RR2)) if horiz else Vector2i(int(s * RR2), int(stops1[i]))
						var kb := Vector2i(int(stops1[i + 1]), int(s * RR2)) if horiz else Vector2i(int(s * RR2), int(stops1[i + 1]))
						_step_limit(ka, kb, RING_NODE_STEP)
		for Lc0 in city:
			for s in [-1.0, 1.0]:
				_step_limit(Vector2i(int(Lc0), int(s * M)), Vector2i(int(Lc0), int(s * R)), CROSS_STEP)
				_step_limit(Vector2i(int(s * M), int(Lc0)), Vector2i(int(s * R), int(Lc0)), CROSS_STEP)
				# the city edge (level 0) to the middle ring: 59 m
				_step_limit_abs(Vector2i(int(Lc0), int(s * M)), EDGE_STEP)
				_step_limit_abs(Vector2i(int(s * M), int(Lc0)), EDGE_STEP)
	# ring sides (ring road and middle ring street)
	for RR3 in [M, R]:
		var stops3: Array = [-RR3] + city + [RR3]
		for s in [-1.0, 1.0]:
			for horiz in [true, false]:
				var a := Vector2(-RR3, s * RR3) if horiz else Vector2(s * RR3, -RR3)
				var b := Vector2(RR3, s * RR3) if horiz else Vector2(s * RR3, RR3)
				var L := _add_line("%s_%s_%d" % ["ring" if RR3 == R else "mid", "h" if horiz else "v", int(s)], a, b, SUB_CORE, "suburb")
				L["ext"] = SUB_CORE   # the core runs on past the corners (the corner junction squares)
				var pins: Array = []
				for p in stops3:
					var key := Vector2i(int(p), int(s * RR3)) if horiz else Vector2i(int(s * RR3), int(p))
					var sp: float = float(p) + RR3
					pins.append([sp - RING_PLATEAU, sp + RING_PLATEAU, float(nodes[key])])
				L["pins"] = pins
				L["prof"] = _profile(L, pins)
	# suburban continuations of the avenues: city edge -> middle ring, middle ring -> ring road
	for Lc in city:
		for s in [-1.0, 1.0]:
			for vert in [true, false]:
				var a2 := Vector2(float(Lc), s * edge) if vert else Vector2(s * edge, float(Lc))
				var m2 := Vector2(float(Lc), s * M) if vert else Vector2(s * M, float(Lc))
				var b2 := Vector2(float(Lc), s * R) if vert else Vector2(s * R, float(Lc))
				var hm: float = float(nodes[Vector2i(int(m2.x), int(m2.y))])
				var L2 := _add_line("cont_%s_%d_%d" % ["v" if vert else "h", int(Lc), int(s)], a2, m2, SUB_CORE, "suburb")
				L2["pins"] = [[0.0, 3.0, 0.0], [float(L2["len"]) - PLATEAU, float(L2["len"]), hm]]
				L2["prof"] = _profile(L2, L2["pins"])
				var L3b := _add_line("contout_%s_%d_%d" % ["v" if vert else "h", int(Lc), int(s)], m2, b2, SUB_CORE, "suburb")
				L3b["pins"] = [[0.0, PLATEAU, hm], [float(L3b["len"]) - PLATEAU, float(L3b["len"]), float(nodes[Vector2i(int(b2.x), int(b2.y))])]]
				L3b["prof"] = _profile(L3b, L3b["pins"])
	# country roads: level at the ring, gentler (2 %) past the farm frontages so farmsteads sit beside the road
	var frontage := {}
	farm_frames.clear()
	for f in Rural.FARMS:
		var fr: Dictionary = Rural.farm_frame(gen, f)
		farm_frames.append(fr)
		if str(f["road"]) != "custom" and float(f["lane"]) < 16.0:
			var ext: Rect2 = Rural.FARM_EXT[int(f["v"])]
			frontage[str(f["road"])] = [float(f["d"]), maxf(absf(ext.position.x), absf(ext.end.x)) + 6.0]
	for s in [-1.0, 1.0]:
		for vert in [true, false]:
			var a3 := Vector2(0, s * R) if vert else Vector2(s * R, 0)
			var b3 := Vector2(0, s * HALF) if vert else Vector2(s * HALF, 0)
			var road: String = ("s" if s > 0 else "n") if vert else ("e" if s > 0 else "w")
			var L3 := _add_line("country_" + road, a3, b3, COUNTRY_CORE, "country")
			var glim := PackedFloat32Array()
			if frontage.has(road):
				var fd: Array = frontage[road]
				glim = PackedFloat32Array([float(fd[0]) - R - float(fd[1]), float(fd[0]) - R + float(fd[1]), 0.02])
			L3["pins"] = [[0.0, PLATEAU, float(nodes[Vector2i(int(a3.x), int(a3.y))])]]
			L3["glim"] = glim
			L3["prof"] = _profile(L3, L3["pins"], glim)
	# orchard county road: a level T off the east road
	var fa: Vector2 = Rural.FARM_ROAD[0]
	var fb: Vector2 = Rural.FARM_ROAD[1]
	var east: Dictionary = line_by["country_e"]
	var hj: float = line_h(east, Vector2(fa.x, 0))
	(east["pins"] as Array).append([fa.x - R - 6.0, fa.x - R + 6.0, hj])
	east["prof"] = _profile(east, east["pins"], east["glim"])
	var LF := _add_line("farm_road", Vector2(fa.x, 0.0), fb, FARM_ROAD_CORE, "country")
	LF["prof"] = _profile(LF, [[0.0, 6.0, hj]])
	# cul-de-sacs: level T on their avenue, level turning circle
	for c in Rural.CUL_DE_SACS:
		var vertical: bool = str(c["band"]) == "w" or str(c["band"]) == "e"
		var sx: float = c["x"]
		var dir: float = c["dir"]
		var entry_c: float = float(c["entry"])
		var bulb_c: float = entry_c + dir * gen.SW + dir * 30.0 + dir * (7.5 - 1.5)
		var host: Dictionary = {}
		for L4 in lines:
			if str(L4["name"]).begins_with("cont"):
				var p0: Vector2 = Vector2(sx, entry_c) if vertical else Vector2(entry_c, sx)
				var lat: float = absf((p0 - (L4["a"] as Vector2)).cross(L4["dir"]))
				var along: float = (p0 - (L4["a"] as Vector2)).dot(L4["dir"])
				if lat < 0.5 and along > 0.0 and along < float(L4["len"]):
					host = L4
		var a5 := Vector2(sx, entry_c) if vertical else Vector2(entry_c, sx)
		var b5 := Vector2(sx, bulb_c) if vertical else Vector2(bulb_c, sx)
		var hc: float = 0.0
		if not host.is_empty():
			var sa: float = (a5 - (host["a"] as Vector2)).dot(host["dir"])
			# the T plateau sits on the straight line between the avenue's ends: both halves climb evenly
			var hp: PackedFloat32Array = host["prof"]
			hc = lerpf(hp[0], hp[hp.size() - 1], clampf(sa / float(host["len"]), 0.0, 1.0))
			(host["pins"] as Array).append([sa - 6.0, sa + 6.0, hc])
			host["prof"] = _profile(host, host["pins"])
		var L5 := _add_line("cds_" + str(c["band"]), a5, b5, CDS_CORE, "suburb")
		# a short dead-end street: level with its T (its four lots share one graded level)
		var hb: float = hc
		L5["prof"] = _profile(L5, [[0.0, float(L5["len"]), hc]])
		L5["bulb"] = [b5, 7.5 + 1.0, hb]
	_creek_crossings()
	_road_stats()


func _step_limit(ka: Vector2i, kb: Vector2i, lim: float) -> void:
	if not nodes.has(ka) or not nodes.has(kb):
		return
	var d: float = float(nodes[kb]) - float(nodes[ka])
	if absf(d) <= lim:
		return
	var fa: bool = _forced(ka)
	var fb: bool = _forced(kb)
	if fa and fb:
		return
	var fix: float = (absf(d) - lim) * signf(d) * (0.5 if not fa and not fb else 1.0)
	if not fa:
		nodes[ka] = float(nodes[ka]) + fix
	if not fb:
		nodes[kb] = float(nodes[kb]) - fix


func _step_limit_abs(k: Vector2i, lim: float) -> void:
	if nodes.has(k) and not _forced(k):
		nodes[k] = clampf(float(nodes[k]), -lim, lim)


func _forced(key: Vector2i) -> bool:
	if held_nodes.has(key):
		return true
	for sq in FLAT_SQUARES:
		var r: Rect2 = sq
		if Rect2(r.position - Vector2(1, 1), r.size + Vector2(2, 2)).has_point(Vector2(key)):
			return true
	return false


## Longitudinal profile at ~1 m stations: natural ground under the road (averaged across it), plateau pins
## [s0, s1, h], slope limiter (GRADE, or glim [s0, s1, g] for a gentler stretch), three box blurs (smooth vertical
## curves) and a smooth re-blend onto the pins (level junctions).
func _profile(L: Dictionary, pins: Array, glim: PackedFloat32Array = PackedFloat32Array()) -> PackedFloat32Array:
	var scale := 1.0
	var prof := PackedFloat32Array()
	for _attempt in 6:
		prof = _profile_once(L, pins, glim, scale)
		var gm := 0.0
		for i in prof.size() - 1:
			gm = maxf(gm, absf(prof[i + 1] - prof[i]) / float(L["ds"]))
		if gm <= GRADE_MAX:
			break
		scale *= 0.85
	return prof


func _profile_once(L: Dictionary, pins: Array, glim: PackedFloat32Array, scale: float) -> PackedFloat32Array:
	var length: float = L["len"]
	var n: int = int(ceil(length)) + 1
	var ds: float = length / float(n - 1)
	L["ds"] = ds
	var a: Vector2 = L["a"]
	var dir: Vector2 = L["dir"]
	var side := Vector2(-dir.y, dir.x)
	var t := PackedFloat32Array()
	t.resize(n)
	for i in n:
		var p: Vector2 = a + dir * (ds * float(i))
		var acc := 0.0
		for o in [-6.0, -3.0, 0.0, 3.0, 6.0]:
			var q: Vector2 = p + side * o
			acc += natural(q.x, q.y)
		t[i] = acc / 5.0
	var fixed := PackedByteArray()
	fixed.resize(n)
	for pin in pins:
		for i in n:
			var s: float = ds * float(i)
			if s >= float(pin[0]) - 0.01 and s <= float(pin[1]) + 0.01:
				t[i] = float(pin[2])
				fixed[i] = 1
	var g := PackedFloat32Array()
	g.resize(n)
	for i in n:
		var s2: float = ds * float(i)
		g[i] = GRADE * ds * scale
		if glim.size() == 3 and s2 >= glim[0] and s2 <= glim[1]:
			g[i] = glim[2] * ds * scale
	for i in range(1, n):
		if fixed[i] == 0:
			t[i] = clampf(t[i], t[i - 1] - g[i], t[i - 1] + g[i])
	for i in range(n - 2, -1, -1):
		if fixed[i] == 0:
			t[i] = clampf(t[i], t[i + 1] - g[i], t[i + 1] + g[i])
	var rad: int = maxi(1, int(round(9.0 / ds)))
	for _k in 3:
		t = _blur(t, rad)
	var T := 12.0
	for pin in pins:
		for i in n:
			var s3: float = ds * float(i)
			var d: float = maxf(maxf(float(pin[0]) - s3, s3 - float(pin[1])), 0.0)
			if d < T:
				t[i] = lerpf(t[i], float(pin[2]), 1.0 - smoothstep(0.0, T, d))
	# vertical curves: limit the profile's curvature (crest / sag radius) with the junction plateaus held level
	var nm: String = L["name"]
	var kmax: float = K_FAST if (nm.begins_with("ring") or nm.begins_with("country") or nm == "farm_road") else K_TOWN
	t = _curv_limit(t, fixed, ds, kmax)
	return t


## Vertical-curve limiter: rebuilds every free stretch of the profile from second differences clamped to
## kmax * ds^2 (crest / sag radius >= 1 / kmax). A stretch between two fixed (plateau) stations keeps the target's
## shape as far as the limit allows and is corrected to meet both ends with their grades (two linear constraints,
## least-norm correction over the unsaturated stations; the limit is relaxed only if the ends cannot be met). An
## open-ended stretch (road end at the map edge) tracks the target with a critically damped, curvature-bounded
## follower, so it never drifts off. Fixed stations never move.
static func _curv_limit(t: PackedFloat32Array, fixed: PackedByteArray, ds: float, kmax: float) -> PackedFloat32Array:
	var n := t.size()
	var out := t.duplicate()
	var lim: float = kmax * ds * ds
	var i := 0
	while i < n:
		if fixed[i] != 0:
			i += 1
			continue
		var j := i
		while j < n and fixed[j] == 0:
			j += 1
		if i > 0 and j < n:
			_seg_two(out, t, i - 1, j, lim)
		elif i > 0:
			_seg_track(out, t, i - 1, n - 1, 1, lim)
		elif j < n:
			_seg_track(out, t, j, 0, -1, lim)
		i = j
	return out


static func _seg_two(out: PackedFloat32Array, t: PackedFloat32Array, a: int, b: int, lim0: float) -> void:
	var n := out.size()
	var g_a: float = out[a] - out[a - 1] if a > 0 else 0.0
	var g_b: float = out[b + 1] - out[b] if b < n - 1 else 0.0
	var dh: float = out[b] - out[a]
	var m: int = b - a + 1
	var ct := PackedFloat32Array()
	ct.resize(m)
	for k in m:
		var q: int = a + k
		ct[k] = t[mini(q + 1, n - 1)] + t[maxi(q - 1, 0)] - 2.0 * t[q]
	var c := PackedFloat32Array()
	c.resize(m)
	var lim: float = lim0
	for _try in 12:
		# infeasible ends: first flatten the target's own bumps in this stretch, only then relax the limit
		if _try > 0 and _try <= 5:
			for k in m:
				ct[k] *= 0.5
		elif _try > 5:
			lim *= 1.15
		for k in m:
			c[k] = clampf(ct[k], -lim, lim)
		var ok := false
		for _it in 60:
			var s1 := 0.0
			var s2 := 0.0
			for k in m:
				s1 += c[k]
				s2 += c[k] * float(b - (a + k))
			var r1: float = (g_b - g_a) - s1
			var r2: float = dh - float(b - a) * g_a - s2
			if absf(r1) < 1e-7 and absf(r2) < 1e-5:
				ok = true
				break
			# least-norm correction delta_k = l1 + l2 * v_k over the stations not pinned at the limit
			var A := 0.0
			var B := 0.0
			var C := 0.0
			for k in m:
				var v: float = float(b - (a + k))
				if absf(c[k]) < lim * 0.999:
					A += 1.0
					B += v
					C += v * v
			var det: float = A * C - B * B
			if A < 2.0 or absf(det) < 1e-9:
				break
			var l1: float = (r1 * C - r2 * B) / det
			var l2: float = (A * r2 - B * r1) / det
			var moved := false
			for k in m:
				if absf(c[k]) < lim * 0.999:
					var nc: float = clampf(c[k] + l1 + l2 * float(b - (a + k)), -lim, lim)
					moved = moved or absf(nc - c[k]) > 1e-9
					c[k] = nc
			if not moved:
				# everything that could move is saturated: release the stations pushed back inward
				for k in m:
					if absf(c[k]) >= lim * 0.999:
						var want: float = c[k] + l1 + l2 * float(b - (a + k))
						if absf(want) < absf(c[k]):
							c[k] = want
		if ok:
			break
	var d: float = g_a
	var h: float = out[a]
	for k in range(0, m - 1):
		d += c[k]
		h += d
		if a + k + 1 < b:
			out[a + k + 1] = h


static func _seg_track(out: PackedFloat32Array, t: PackedFloat32Array, a: int, e: int, dir: int, lim: float) -> void:
	var n := out.size()
	var prev: int = a - dir
	var d: float = out[a] - out[prev] if prev >= 0 and prev < n else 0.0
	var h: float = out[a]
	var w := 0.06
	var k: int = a + dir
	while (dir > 0 and k <= e) or (dir < 0 and k >= e):
		var tp: float = t[k - dir]
		var dt: float = t[k] - tp
		var err: float = t[k] - (h + d)
		var c: float = clampf(w * w * err + 2.0 * w * (dt - d), -lim, lim)
		d += c
		h += d
		out[k] = h
		k += dir


static func _blur(t: PackedFloat32Array, r: int) -> PackedFloat32Array:
	var n := t.size()
	var out := PackedFloat32Array()
	out.resize(n)
	var pre := PackedFloat64Array()
	pre.resize(n + 1)
	for i in n:
		pre[i + 1] = pre[i] + t[i]
	for i in n:
		var lo: int = i - r
		var hi: int = i + r
		var s: float = 0.0
		# clamp-to-edge: missing samples take the end value
		var a: int = maxi(lo, 0)
		var b: int = mini(hi, n - 1)
		s = pre[b + 1] - pre[a]
		if lo < 0:
			s += t[0] * float(-lo)
		if hi > n - 1:
			s += t[n - 1] * float(hi - (n - 1))
		out[i] = s / float(2 * r + 1)
	return out


## Profile height of line L at the station nearest p.
func line_h(L: Dictionary, p: Vector2) -> float:
	var prof: PackedFloat32Array = L["prof"]
	var s: float = clampf((p - (L["a"] as Vector2)).dot(L["dir"]), 0.0, float(L["len"]))
	var f: float = s / float(L["ds"])
	var i: int = mini(int(f), prof.size() - 2)
	return lerpf(prof[i], prof[i + 1], f - float(i))


## Road surface height for a point beside / on a street: 0 downtown, else the profile of the nearest road line.
func street_h(p: Vector2) -> float:
	if maxf(absf(p.x), absf(p.y)) <= DOWNTOWN:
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


## Distance from p to the nearest road core edge (negative inside a core).
func core_dist(p: Vector2) -> float:
	var best := INF
	for L in lines:
		var a: Vector2 = L["a"]
		var dir: Vector2 = L["dir"]
		var rel: Vector2 = p - a
		var sv: float = rel.dot(dir)
		var ext: float = L.get("ext", 0.0)
		var lat: float = absf(rel.cross(dir)) - float(L["core"])
		var de: float = maxf(maxf(-sv - ext, sv - float(L["len"]) - ext), 0.0)
		var d: float = sqrt(maxf(lat, 0.0) * maxf(lat, 0.0) + de * de) if (lat > 0.0 or de > 0.0) else lat
		best = minf(best, d)
		if L.has("bulb"):
			var bl: Array = L["bulb"]
			best = minf(best, p.distance_to(bl[0]) - float(bl[1]))
	return best


## Room from p to the nearest building pad laid so far whose level differs from h (negative inside it), less
## 1.3 m per metre of level difference for the bank between them.
func pad_room(p: Vector2, h: float) -> float:
	var best := INF
	for q in pads_seen:
		if absf(float(q["h"]) - h) < 0.02:
			continue
		var c: Vector2 = q["c"]
		var yaw: float = q["yaw"]
		var dx: float = p.x - c.x
		var dz: float = p.y - c.y
		var u: float = dx * cos(yaw) - dz * sin(yaw)
		var v: float = dx * sin(yaw) + dz * cos(yaw)
		var hh: Vector2 = q["half"]
		var ox: float = absf(u) - hh.x
		var oz: float = absf(v) - hh.y
		var d: float = sqrt(maxf(ox, 0.0) * maxf(ox, 0.0) + maxf(oz, 0.0) * maxf(oz, 0.0)) if (ox > 0.0 or oz > 0.0) else maxf(ox, oz)
		# a neighbour on another level needs room for the bank between the pads (lots stepping down a street)
		best = minf(best, d - 1.3 * absf(float(q["h"]) - h))
	return best


func nearest_line(p: Vector2) -> Dictionary:
	var best := INF
	var out: Dictionary = {}
	for L in lines:
		var d: float = p.distance_to(Geometry2D.get_closest_point_to_segment(p, L["a"], L["b"]))
		if d < best:
			best = d
			out = L
	return out


func _road_stats() -> void:
	var gmax := 0.0
	var cut := 0.0
	var fill := 0.0
	for L in lines:
		var prof: PackedFloat32Array = L["prof"]
		var ds: float = L["ds"]
		var lg := 0.0
		for i in prof.size() - 1:
			lg = maxf(lg, absf(prof[i + 1] - prof[i]) / ds)
		L["max_grade"] = lg
		gmax = maxf(gmax, lg)
		for i in range(0, prof.size(), 4):
			var p: Vector2 = (L["a"] as Vector2) + (L["dir"] as Vector2) * (ds * float(i))
			var dn: float = natural(p.x, p.y) - prof[i]
			cut = maxf(cut, dn)
			fill = maxf(fill, -dn)
	stats["road_max_grade"] = gmax
	stats["road_max_cut"] = cut
	stats["road_max_fill"] = fill
	stats["ring_nodes"] = nodes.size()


# ------------------------------------------------------------------ constraints

## Level pad: oriented rectangle (centre, half size, yaw) whose ground is exactly h.
func add_level(c: Vector2, half: Vector2, yaw: float, h: float, pri: int = 1, bmin: float = 3.0, k: float = 5.0, footprint: Array = []) -> void:
	if recording:
		cons.append({"t": 0, "c": c, "half": half, "yaw": yaw, "h": h, "pri": pri, "bmin": bmin, "k": k, "fp": footprint})


## Ramp: rectangle from the centre of its start edge s to the centre of its end edge e, width w; height runs
## linearly from the start edge (h_l at its left end, h_r at its right end, looking from s to e) to h_e.
func add_ramp(s: Vector2, e: Vector2, w: float, h_l: float, h_r: float, h_e: float, pri: int = 2) -> void:
	if recording:
		var dir: Vector2 = (e - s).normalized()
		cons.append({"t": 1, "c": (s + e) * 0.5, "half": Vector2(w * 0.5, s.distance_to(e) * 0.5), "dir": dir,
			"s": s, "len": s.distance_to(e), "hl": h_l, "hr": h_r, "he": h_e, "pri": pri, "bmin": 3.0, "k": 5.0})


func add_disc(c: Vector2, r: float, h: float, pri: int = 3) -> void:
	if recording:
		cons.append({"t": 2, "c": c, "r": r, "h": h, "pri": pri, "bmin": 4.0, "k": 5.0})


## Farmstead fi (Rural.FARMS[fi], frame fr, extents ext in farm-local u / v): one level core over the yard and
## its buildings at the natural ground's mean, kept within a 7 % lane of the road, and the lane ramp from the road
## shoulder to the farmstead. Returns the farmstead level.
func farm_site(fi: int, f: Dictionary, fr: Dictionary, ext: Rect2) -> float:
	var Rural = load("res://tools/worldgen2/w2_rural.gd")
	var inward: Vector2 = fr["inward"]
	var F: Vector2 = fr["F"]
	var yaw: float = fr["yaw"]
	var s: Vector2
	if str(f["road"]) == "custom":
		s = Rural.FARM_ROAD[1]
	else:
		s = (fr["o"] as Vector2) + inward * (COUNTRY_CORE - (float(gen.COUNTRY) + 0.5))
	var h_road: float = street_h(s - inward * 0.5)
	var v0: float = ext.position.y - 2.0
	var cl := Vector2(ext.get_center().x, v0 * 0.5)
	var half := Vector2(ext.size.x * 0.5 + 2.0, -v0 * 0.5)
	var c: Vector2 = gen.lp(F, yaw, cl.x, cl.y)
	var hm: float = mean_natural(c, half, yaw)
	var room: float = maxf(0.15, 0.07 * F.distance_to(s))
	var h: float = clampf(hm, h_road - room, h_road + room)
	# another road running past the yard (e.g. the ring road beside the orchard): leave room for a bank to it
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


## Driveway-style ramp from a street (start heights read off the road profile) to a pad at h_e.
func add_street_ramp(s: Vector2, e: Vector2, w: float, h_e: float) -> void:
	var dir: Vector2 = (e - s).normalized()
	var left := Vector2(dir.y, -dir.x)
	add_ramp(s, e, w, street_h(s + left * w * 0.5), street_h(s - left * w * 0.5), h_e)


# ------------------------------------------------------------------ solve

var _sw := PackedFloat32Array()
var _swr := PackedFloat32Array()   # share of _sw from country roads (the planar-bank pass)
var _swh := PackedFloat32Array()
var _cp := PackedInt32Array()
var _ch := PackedFloat32Array()
var _base := PackedFloat32Array()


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
	# downtown: one level core at 0 (lowest priority)
	_raster({"t": 0, "c": Vector2.ZERO, "half": Vector2(DOWNTOWN, DOWNTOWN), "yaw": 0.0, "h": 0.0, "pri": 0, "bmin": 4.0, "k": 5.0})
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
	solved = true   # sample() reads the grid from here on (headwall search)
	_carve_creek()
	# no ground above a floor next to its walls: free ground within one grid cell (2.9 m) of a building footprint is
	# kept at most 5 cm over the pad (cut sides get a little swale at the wall instead of soil against the siding)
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
					# (this includes the fringe of a neighbouring higher pad: beside that neighbour the ground may sit up
					# to 0.55 m lower, its foundation band covers the drop; _relax_cliffs then smooths the step)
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


## Country roads get real earthworks: where the ground is shaped by a country road alone (no pad, lane or street
## blending in), the soft Shepard bank becomes a planar 1:BANK_SLOPE cut / fill bank between the road core and the
## natural ground, with a crisp top / toe (what a grader leaves; the shader shows its bare soil and stones).
const BANK_SLOPE := 2.0


func _country_banks() -> int:
	var cl: Array = []
	for L in lines:
		if str(L.get("kind", "")) == "country":
			cl.append(L)
	var moved := 0
	for j in NV:
		for i in NV:
			var k: int = j * NV + i
			if _cp[k] >= 0 or _swr[k] <= 0.0:
				continue
			var share: float = _swr[k] / maxf(_sw[k], 1e-6)
			var w: float = smoothstep(0.7, 0.98, share)
			if w <= 0.0:
				continue
			var p := Vector2(-HALF + float(i) * STEP, -HALF + float(j) * STEP)
			var best := INF
			var env := 0.0
			for L in cl:
				var rel: Vector2 = p - (L["a"] as Vector2)
				var sv: float = rel.dot(L["dir"])
				var dl: float = maxf(absf(rel.cross(L["dir"])) - float(L["core"]), 0.0)
				var de: float = maxf(maxf(-sv, sv - float(L["len"])), 0.0)
				var dd: float = sqrt(dl * dl + de * de)
				if dd < best:
					best = dd
					var rh: float = line_h(L, p)
					env = clampf(_base[k], rh - dd / BANK_SLOPE, rh + dd / BANK_SLOPE)
			var nv: float = lerpf(grid[k], env, w)
			if absf(nv - grid[k]) > 0.01:
				moved += 1
			grid[k] = nv
	return moved


## Where two level pads on different levels end up one grid cell apart (lots stepping down a street), lower the
## higher pad's fringe (never within 0.45 m of a building, never a road / ramp core) until no step between
## neighbouring vertices exceeds 1.15 m (30 deg over a cell).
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
				if maxf(absf(x), absf(z)) <= DOWNTOWN or (x > CREEK_X and in_culvert(Vector2(x, z), 4.0)):
					continue
				var lo: float = minf(minf(grid[k - 1], grid[k + 1]), minf(grid[k - NV], grid[k + NV]))
				if grid[k] - lo > lim:
					grid[k] = lo + lim
					moved += 1
					any = true
		if not any:
			break
	return moved


## Grid index range covering a world rect.
static func _range(lo: Vector2, hi: Vector2) -> Array:
	var i0: int = clampi(int(floor((lo.x + HALF) / STEP)), 0, NV - 1)
	var i1: int = clampi(int(ceil((hi.x + HALF) / STEP)), 0, NV - 1)
	var j0: int = clampi(int(floor((lo.y + HALF) / STEP)), 0, NV - 1)
	var j1: int = clampi(int(ceil((hi.y + HALF) / STEP)), 0, NV - 1)
	return [i0, i1, j0, j1]


## Largest |natural - h| around a constraint (sets how far its banks can reach).
func _reach(lo: Vector2, hi: Vector2, hmin: float, hmax: float, bmin: float, k: float) -> float:
	var dmax := 0.0
	for i in 7:
		for j in 7:
			var x: float = lerpf(lo.x - 20.0, hi.x + 20.0, float(i) / 6.0)
			var z: float = lerpf(lo.y - 20.0, hi.y + 20.0, float(j) / 6.0)
			var nv: float = natural(x, z)
			dmax = maxf(dmax, maxf(absf(nv - hmin), absf(nv - hmax)))
	return bmin + k * (dmax + 0.5) + 2.0


func _accum(idx: int, d: float, h: float, pri: int, bmin: float, k: float) -> void:
	if d <= 0.0:
		if pri > _cp[idx]:
			_cp[idx] = pri
			_ch[idx] = h
		return
	var B: float = maxf(bmin, k * absf(h - _base[idx]))
	if d >= B:
		return
	var u: float = d / B
	var f: float = 1.0 - u * u * (3.0 - 2.0 * u)
	var w: float = f / maxf(u * u, 1e-6)
	_sw[idx] += w
	_swh[idx] += w * h


func _raster_line(L: Dictionary) -> void:
	var a: Vector2 = L["a"]
	var b: Vector2 = L["b"]
	var dir: Vector2 = L["dir"]
	var length: float = L["len"]
	var core: float = L["core"]
	var ext: float = L.get("ext", 0.0)
	var prof: PackedFloat32Array = L["prof"]
	var ds: float = L["ds"]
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
			var sc: float = clampf(s, 0.0, length)
			var f: float = sc / ds
			var ii: int = mini(int(f), prof.size() - 2)
			var h: float = lerpf(prof[ii], prof[ii + 1], f - float(ii))
			var sw0: float = _sw[j * NV + i]
			_accum(j * NV + i, d, h, 3, 4.0, 5.0)
			if country:
				_swr[j * NV + i] += _sw[j * NV + i] - sw0


func _raster(c: Dictionary) -> void:
	var t: int = c["t"]
	var ctr: Vector2 = c["c"]
	var pri: int = c["pri"]
	var bmin: float = c["bmin"]
	var k: float = c["k"]
	var ext: float
	var hmin: float
	var hmax: float
	match t:
		0:
			ext = (c["half"] as Vector2).length()
			hmin = c["h"]
			hmax = c["h"]
		1:
			ext = (c["half"] as Vector2).length()
			hmin = minf(minf(float(c["hl"]), float(c["hr"])), float(c["he"]))
			hmax = maxf(maxf(float(c["hl"]), float(c["hr"])), float(c["he"]))
		_:
			ext = c["r"]
			hmin = c["h"]
			hmax = c["h"]
	var lo: Vector2 = ctr - Vector2(ext, ext)
	var hi: Vector2 = ctr + Vector2(ext, ext)
	var reach: float = _reach(lo, hi, hmin, hmax, bmin, k)
	var rg: Array = _range(lo - Vector2(reach, reach), hi + Vector2(reach, reach))
	var yaw: float = c.get("yaw", 0.0)
	var cs: float = cos(yaw)
	var sn: float = sin(yaw)
	for j in range(rg[2], rg[3] + 1):
		for i in range(rg[0], rg[1] + 1):
			var p := Vector2(-HALF + float(i) * STEP, -HALF + float(j) * STEP)
			var d: float
			var h: float
			match t:
				0:
					var dx: float = p.x - ctr.x
					var dz: float = p.y - ctr.y
					# world -> local for Basis(UP, yaw): local x axis = (cos, -sin), local z = (sin, cos)
					var u: float = dx * cs - dz * sn
					var v: float = dx * sn + dz * cs
					var hh: Vector2 = c["half"]
					var ox: float = maxf(absf(u) - hh.x, 0.0)
					var oz: float = maxf(absf(v) - hh.y, 0.0)
					d = sqrt(ox * ox + oz * oz)
					h = c["h"]
				1:
					var dir: Vector2 = c["dir"]
					var rel: Vector2 = p - (c["s"] as Vector2)
					var along: float = rel.dot(dir)
					var left := Vector2(dir.y, -dir.x)
					var lat: float = rel.dot(left)
					var hw: float = (c["half"] as Vector2).x
					var length: float = c["len"]
					var ox2: float = maxf(absf(lat) - hw, 0.0)
					var oz2: float = maxf(maxf(-along, along - length), 0.0)
					d = sqrt(ox2 * ox2 + oz2 * oz2)
					var tl: float = clampf((lat + hw) / (2.0 * hw), 0.0, 1.0)
					var h0: float = lerpf(float(c["hr"]), float(c["hl"]), tl)
					h = lerpf(h0, float(c["he"]), clampf(along / length, 0.0, 1.0))
				_:
					d = p.distance_to(ctr) - float(c["r"])
					h = c["h"]
			if d > reach:
				continue
			_accum(j * NV + i, d, h, pri, bmin, k)


# ------------------------------------------------------------------ queries

func vertex(i: int, j: int) -> float:
	return grid[clampi(j, 0, NV - 1) * NV + clampi(i, 0, NV - 1)]


## Ground height on the terrain mesh's own triangles (cell split along the b-c diagonal, see gen_world2._terrain).
func sample(x: float, z: float) -> float:
	if not solved:
		return natural(x, z)
	var fx: float = clampf((x + HALF) / STEP, 0.0, float(NV - 1) - 0.0001)
	var fz: float = clampf((z + HALF) / STEP, 0.0, float(NV - 1) - 0.0001)
	var i: int = int(fx)
	var j: int = int(fz)
	var tx: float = fx - float(i)
	var tz: float = fz - float(j)
	var a: float = grid[j * NV + i]
	var b: float = grid[j * NV + i + 1]
	var c: float = grid[(j + 1) * NV + i]
	var d: float = grid[(j + 1) * NV + i + 1]
	if tx + tz <= 1.0:
		return a + (b - a) * tx + (c - a) * tz
	return d + (c - d) * (1.0 - tx) + (b - d) * (1.0 - tz)


func normal(x: float, z: float) -> Vector3:
	var e := 1.0
	return Vector3(sample(x - e, z) - sample(x + e, z), 2.0 * e, sample(x, z - e) - sample(x, z + e)).normalized()


## Smooth vertex normal of grid vertex (i, j) (central differences).
func vertex_normal(i: int, j: int) -> Vector3:
	return Vector3(_vn(i - 1, j) - _vn(i + 1, j), 2.0 * STEP, _vn(i, j - 1) - _vn(i, j + 1)).normalized()


func _vn(i: int, j: int) -> float:
	return float(nrm_h.get(Vector2i(i, j), vertex(i, j)))


# ------------------------------------------------------------------ draping

## Emits the part of the terrain surface inside the convex polygon `poly` (world XZ), lifted by `off`, into acc
## under material `key`, in coordinates relative to `origin`. uv_fn(x, z) -> Vector2 for UV-mapped materials.
## The triangles are the terrain's own, clipped, so the surface never dips under or floats over the ground.
func drape(acc, key: String, poly: PackedVector2Array, off: float, origin: Vector3 = Vector3.ZERO, uv_fn: Callable = Callable()) -> void:
	if not solved or poly.size() < 3:
		return
	var area := 0.0
	for k in poly.size():
		area += poly[k].cross(poly[(k + 1) % poly.size()])
	if area < 0.0:
		poly.reverse()
	var lo := poly[0]
	var hi := poly[0]
	for q in poly:
		lo = lo.min(q)
		hi = hi.max(q)
	var i0: int = clampi(int(floor((lo.x + HALF) / STEP)), 0, NV - 2)
	var i1: int = clampi(int(floor((hi.x + HALF) / STEP)), 0, NV - 2)
	var j0: int = clampi(int(floor((lo.y + HALF) / STEP)), 0, NV - 2)
	var j1: int = clampi(int(floor((hi.y + HALF) / STEP)), 0, NV - 2)
	for j in range(j0, j1 + 1):
		for i in range(i0, i1 + 1):
			var x0: float = -HALF + float(i) * STEP
			var z0: float = -HALF + float(j) * STEP
			var A := Vector2(x0, z0)
			var B := Vector2(x0 + STEP, z0)
			var C := Vector2(x0, z0 + STEP)
			var D := Vector2(x0 + STEP, z0 + STEP)
			var all_in: bool = _inside(poly, A) and _inside(poly, B) and _inside(poly, C) and _inside(poly, D)
			for tri in [[A, B, C], [B, D, C]]:
				var pts: PackedVector2Array = PackedVector2Array(tri) if all_in else _clip(PackedVector2Array(tri), poly)
				if pts.size() < 3:
					continue
				var v: Array = []
				for q in pts:
					v.append(Vector3(q.x, sample(q.x, q.y) + off, q.y))
				for k in range(1, v.size() - 1):
					_emit(acc, key, v[0], v[k], v[k + 1], origin, uv_fn)


func _emit(acc, key: String, a: Vector3, b: Vector3, c: Vector3, origin: Vector3, uv_fn: Callable) -> void:
	# acc.tri wants (b - a) x (c - a) pointing to the visible side (up)
	if (b - a).cross(c - a).y < 0.0:
		var t := b
		b = c
		c = t
	if (b - a).cross(c - a).length_squared() < 1e-10:
		return
	if uv_fn.is_valid():
		acc.tri_uv(key, a - origin, b - origin, c - origin, uv_fn.call(a.x, a.z), uv_fn.call(b.x, b.z), uv_fn.call(c.x, c.z))
	else:
		acc.tri(key, a - origin, b - origin, c - origin)


static func _inside(poly: PackedVector2Array, p: Vector2) -> bool:
	for k in poly.size():
		var a: Vector2 = poly[k]
		var b: Vector2 = poly[(k + 1) % poly.size()]
		if (b - a).cross(p - a) < -1e-6:
			return false
	return true


## Sutherland-Hodgman: subject polygon clipped by a counter-clockwise (positive area) convex polygon.
static func _clip(subject: PackedVector2Array, clip: PackedVector2Array) -> PackedVector2Array:
	var out := subject
	for k in clip.size():
		if out.is_empty():
			break
		var a: Vector2 = clip[k]
		var b: Vector2 = clip[(k + 1) % clip.size()]
		var inp := out
		out = PackedVector2Array()
		for m in inp.size():
			var p: Vector2 = inp[m]
			var q: Vector2 = inp[(m + 1) % inp.size()]
			var dp: float = (b - a).cross(p - a)
			var dq: float = (b - a).cross(q - a)
			if dp >= 0.0:
				out.append(p)
			if (dp >= 0.0) != (dq >= 0.0):
				out.append(p + (q - p) * (dp / (dp - dq)))
	return out


## Points along a..b where it crosses the terrain's grid lines and cell diagonals (plus both ends), so a wall or
## kerb built through them follows the ground exactly.
func edge_points(a: Vector2, b: Vector2) -> PackedVector2Array:
	var ts: Array = [0.0, 1.0]
	var d: Vector2 = b - a
	for axis in 2:
		var p0: float = a.x if axis == 0 else a.y
		var dd: float = d.x if axis == 0 else d.y
		if absf(dd) > 1e-6:
			var g0: float = ceil((minf(p0, p0 + dd) + HALF) / STEP)
			var g1: float = floor((maxf(p0, p0 + dd) + HALF) / STEP)
			var gk: float = g0
			while gk <= g1:
				ts.append(((-HALF + gk * STEP) - p0) / dd)
				gk += 1.0
	# diagonals: x + z = -2 HALF + STEP * (k + 1)
	var s0: float = a.x + a.y
	var sd: float = d.x + d.y
	if absf(sd) > 1e-6:
		var k0: float = ceil((minf(s0, s0 + sd) + 2.0 * HALF) / STEP)
		var k1: float = floor((maxf(s0, s0 + sd) + 2.0 * HALF) / STEP)
		var kk: float = k0
		while kk <= k1:
			ts.append(((-2.0 * HALF + kk * STEP) - s0) / sd)
			kk += 1.0
	ts.sort()
	var out := PackedVector2Array()
	var last := -1.0
	for t in ts:
		var tt: float = clampf(t, 0.0, 1.0)
		if tt - last > 1e-4:
			out.append(a + d * tt)
			last = tt
	return out


## Vertical band along a..b from ground + y0 to ground + y1, facing `facing` (world XZ direction).
func drape_wall(acc, key: String, a: Vector2, b: Vector2, y0: float, y1: float, facing: Vector2, origin: Vector3 = Vector3.ZERO) -> void:
	if not solved:
		return
	var pts := edge_points(a, b)
	for k in pts.size() - 1:
		var p: Vector2 = pts[k]
		var q: Vector2 = pts[k + 1]
		var hp: float = sample(p.x, p.y)
		var hq: float = sample(q.x, q.y)
		var quad := [Vector3(p.x, hp + y0, p.y) - origin, Vector3(q.x, hq + y0, q.y) - origin, Vector3(q.x, hq + y1, q.y) - origin, Vector3(p.x, hp + y1, p.y) - origin]
		var n: Vector3 = ((quad[1] as Vector3) - (quad[0] as Vector3)).cross((quad[2] as Vector3) - (quad[0] as Vector3))
		if Vector2(n.x, n.z).dot(facing) < 0.0:
			quad = [quad[1], quad[0], quad[3], quad[2]]
		acc.quad(key, quad)

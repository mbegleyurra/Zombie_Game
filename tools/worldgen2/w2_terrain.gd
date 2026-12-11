extends RefCounted
## Dead Acres 2 terrain designer (bake-only). Natural rolling ground + graded roads + level building pads, as one
## heightfield on the terrain grid (2 m, origin -320, 321 x 321), which is exactly what the baked terrain mesh,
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

const HALF := 320.0
const STEP := 2.0
const NV := 321
const DOWNTOWN := 130.0          # |x|, |z| <= this: the city centre, level at h = 0
const W0 := 2.0                  # weight of the natural ground in the Shepard blend
const GRADE := 0.055             # slope limit before smoothing
const GRADE_MAX := 0.062         # final max road grade (the limiter tightens until the smoothed profile meets it)
const SUB_CORE := 6.3            # suburban street core half width: 4 m lanes + 2 m sidewalk + 0.3 m verge
const COUNTRY_CORE := 6.0        # country road: 3.5 m lanes + 2.5 m gravel shoulder / verge
const FARM_ROAD_CORE := 4.6
const CDS_CORE := 5.0
const PLATEAU := 7.0             # junction plateau half length on each road
## Squares the generator builds as level corner lots at h = 0 (ball field, trailer park) with their streets.
const FLAT_SQUARES := [Rect2(120.0, -185.0, 65.0, 65.0), Rect2(120.0, 120.0, 65.0, 65.0)]
## Creek valley (dry creek bed with a trickle) crossing the east country road and the orchard road.
const CREEK := [Vector2(204, -330), Vector2(206, -200), Vector2(210, -100), Vector2(213, 0), Vector2(226, 45),
	Vector2(262, 70), Vector2(330, 84)]

var gen
var n_hills := FastNoiseLite.new()
var n_med := FastNoiseLite.new()
var n_bump := FastNoiseLite.new()
var lines: Array = []            # {name, a, b, dir, len, core, ds, prof: PackedFloat32Array, kind}
var line_by: Dictionary = {}
var nodes: Dictionary = {}       # Vector2i -> ring junction height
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


# ------------------------------------------------------------------ natural ground

func natural(x: float, z: float) -> float:
	var m: float = maxf(absf(x), absf(z))
	if m <= 128.0:
		return 0.0
	var hills: float = n_hills.get_noise_2d(x, z)
	var med: float = n_med.get_noise_2d(x, z)
	var bump: float = n_bump.get_noise_2d(x, z)
	var a_sub: float = smoothstep(128.0, 168.0, m)
	var a_farm: float = smoothstep(186.0, 236.0, m)
	var sub: float = 1.3 * hills + 0.6 * med + 0.14 * bump
	var farm: float = 3.9 * hills + 1.5 * med + 0.5 * bump + 1.8 * smoothstep(190.0, 300.0, m) + ridge(x, z)
	var h: float = a_sub * lerpf(sub, farm, a_farm) + creek_depth(x, z) * smoothstep(186.0, 200.0, m)
	return h * (1.0 - flat_mask(x, z))


## East-west ridge across the south farmland (the south country road cuts through it).
func ridge(x: float, z: float) -> float:
	var zr: float = 283.0 + 6.0 * sin(x * 0.018 + 0.7)
	var d: float = z - zr
	return 4.6 * exp(-d * d / (2.0 * 12.5 * 12.5))


func creek_dist(x: float, z: float) -> float:
	var p := Vector2(x, z)
	var best := INF
	for i in CREEK.size() - 1:
		best = minf(best, p.distance_to(Geometry2D.get_closest_point_to_segment(p, CREEK[i], CREEK[i + 1])))
	return best


## Valley: broad 3.2 m deep swale with a narrow bed in the bottom.
func creek_depth(x: float, z: float) -> float:
	if x < 180.0:
		return 0.0
	var d: float = creek_dist(x, z)
	if d > 45.0:
		return 0.0
	return -3.2 * exp(-d * d / (2.0 * 10.5 * 10.5)) - 0.45 * exp(-d * d / (2.0 * 1.6 * 1.6))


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
	var edge: float = 120.0 + gen.CW
	# ring junction heights: smoothed natural ground, small near the town, level 0 round the two flat corner squares
	var stops: Array = [-R] + city + [R]
	for s in [-1.0, 1.0]:
		for p in stops:
			for key in [Vector2i(int(p), int(s * R)), Vector2i(int(s * R), int(p))]:
				if nodes.has(key):
					continue
				var q := Vector2(key)
				var t := 0.0
				for k in 9:
					var o := Vector2.ZERO if k == 0 else Vector2(cos(k * TAU / 8.0), sin(k * TAU / 8.0)) * 22.0
					t += natural(q.x + o.x, q.y + o.y)
				t /= 9.0
				var corner: bool = absf(q.x) > R - 1.0 and absf(q.y) > R - 1.0
				t = clampf(t, -2.0, 2.0) if corner else clampf(t, -1.3, 1.3)
				nodes[key] = t
	for sq in FLAT_SQUARES:
		var r: Rect2 = sq
		for key in nodes.keys():
			if Rect2(r.position - Vector2(1, 1), r.size + Vector2(2, 2)).has_point(Vector2(key)):
				nodes[key] = 0.0
	# neighbouring ring junctions (60-65 m apart) differ by <= 1.8 m
	for _it in 12:
		for s in [-1.0, 1.0]:
			for i in stops.size() - 1:
				for horiz in [true, false]:
					var ka := Vector2i(int(stops[i]), int(s * R)) if horiz else Vector2i(int(s * R), int(stops[i]))
					var kb := Vector2i(int(stops[i + 1]), int(s * R)) if horiz else Vector2i(int(s * R), int(stops[i + 1]))
					var d: float = float(nodes[kb]) - float(nodes[ka])
					if absf(d) > 1.8:
						var fix: float = (absf(d) - 1.8) * 0.5 * signf(d)
						if not _forced(ka):
							nodes[ka] = float(nodes[ka]) + fix
						if not _forced(kb):
							nodes[kb] = float(nodes[kb]) - fix
	# ring sides
	for s in [-1.0, 1.0]:
		for horiz in [true, false]:
			var a := Vector2(-R, s * R) if horiz else Vector2(s * R, -R)
			var b := Vector2(R, s * R) if horiz else Vector2(s * R, R)
			var L := _add_line("ring_%s_%d" % ["h" if horiz else "v", int(s)], a, b, SUB_CORE, "suburb")
			L["ext"] = SUB_CORE   # the core runs on past the corners (the corner junction squares)
			var pins: Array = []
			for p in stops:
				var key := Vector2i(int(p), int(s * R)) if horiz else Vector2i(int(s * R), int(p))
				var sp: float = float(p) + R
				pins.append([sp - PLATEAU, sp + PLATEAU, float(nodes[key])])
			L["prof"] = _profile(L, pins)
	# suburban continuations of the avenues (city edge -> ring)
	for Lc in city:
		for s in [-1.0, 1.0]:
			for vert in [true, false]:
				var a2 := Vector2(float(Lc), s * edge) if vert else Vector2(s * edge, float(Lc))
				var b2 := Vector2(float(Lc), s * R) if vert else Vector2(s * R, float(Lc))
				var L2 := _add_line("cont_%s_%d_%d" % ["v" if vert else "h", int(Lc), int(s)], a2, b2, SUB_CORE, "suburb")
				var key2 := Vector2i(int(b2.x), int(b2.y))
				L2["pins"] = [[0.0, 3.0, 0.0], [float(L2["len"]) - PLATEAU, float(L2["len"]), float(nodes[key2])]]
				L2["prof"] = _profile(L2, L2["pins"])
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
			hc = line_h(host, a5)
			(host["pins"] as Array).append([sa - 6.0, sa + 6.0, hc])
			host["prof"] = _profile(host, host["pins"])
		var L5 := _add_line("cds_" + str(c["band"]), a5, b5, CDS_CORE, "suburb")
		var p5 := _profile(L5, [[0.0, 6.0, hc]])
		var hb: float = p5[p5.size() - 1]
		L5["prof"] = _profile(L5, [[0.0, 6.0, hc], [float(L5["len"]) - 9.0, float(L5["len"]), hb]])
		L5["bulb"] = [b5, 7.5 + 1.0, hb]
	_road_stats()


func _forced(key: Vector2i) -> bool:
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
	return t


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


## Distance from p to the nearest building pad laid so far whose level differs from h (negative inside it).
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
		best = minf(best, d)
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
var _swh := PackedFloat32Array()
var _cp := PackedInt32Array()
var _ch := PackedFloat32Array()
var _base := PackedFloat32Array()


func solve() -> void:
	var t0 := Time.get_ticks_msec()
	var nn: int = NV * NV
	_sw.resize(nn)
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
				if _cp[k2] >= 1 or grid[k2] <= cap:
					continue
				var dx: float = -HALF + float(i) * STEP - fc.x
				var dz: float = -HALF + float(j) * STEP - fc.y
				var u: float = dx * cs - dz * sn
				var v: float = dx * sn + dz * cs
				if absf(u) <= fh.x + 2.9 and absf(v) <= fh.y + 2.9:
					grid[k2] = cap
					capped += 1
	stats["capped_vertices"] = capped
	solved = true
	stats["solve_ms"] = Time.get_ticks_msec() - t0
	stats["constraints"] = cons.size()
	stats["core_vertices"] = cores
	_sw = PackedFloat32Array()
	_swh = PackedFloat32Array()
	_cp = PackedInt32Array()
	_ch = PackedFloat32Array()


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
			_accum(j * NV + i, d, h, 3, 4.0, 5.0)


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
	return Vector3(vertex(i - 1, j) - vertex(i + 1, j), 2.0 * STEP, vertex(i, j - 1) - vertex(i, j + 1)).normalized()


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

extends RefCounted
## Dead Acres 2 generator, part 2 (bake-only): suburbs, farmland, woods and the site work around city landmarks
## (graveyard, town square, forecourt, yards, closed downtown towers). All functions take the generator `gen`
## (tools/worldgen2/gen_world2.gd) and write through gen.ctx.

const Kit = preload("res://tools/worldgen2/w2_kit.gd")
const Plans = preload("res://tools/worldgen2/w2_plans.gd")
const K := "res://assets/kenney/"
const KF := "res://assets/kaykit/forest/KayKit_Forest_Nature_Pack_1.0_FREE/Assets/gltf/"
const KR := "res://assets/kaykit/resources/KayKit_ResourceBits_1.0_FREE/Assets/gltf/"
## Quaternius Ultimate Nature Pack (CC0, assets/quaternius_nature): natural-looking broadleaf, birch, pine and willow
## trees with brown / white trunks (replaced the cartoon KayKit mushroom trees).
const QN := "res://assets/quaternius_nature/"
const TREES := ["CommonTree_1", "CommonTree_2", "CommonTree_3", "CommonTree_4", "CommonTree_5", "CommonTree_2", "CommonTree_4",
	"BirchTree_1", "BirchTree_3", "PineTree_2"]
const STREET_TREES := ["CommonTree_1", "CommonTree_3", "CommonTree_5", "BirchTree_2"]
const PINES := ["PineTree_1", "PineTree_2", "PineTree_3", "PineTree_4", "PineTree_5"]
const WOOD_TREES := ["CommonTree_1", "CommonTree_2", "CommonTree_3", "CommonTree_4", "CommonTree_5", "PineTree_1", "PineTree_3",
	"PineTree_4", "BirchTree_2", "BirchTree_4", "BirchTree_5", "CommonTree_2", "CommonTree_5"]
const WILLOWS := ["Willow_1", "Willow_2", "Willow_3"]
const BUSHES := ["Bush_1", "Bush_2", "BushBerries_1", "Bush_1"]

## Farmsteads (each a different layout, at different distances / sides along the four country roads, each skewed a
## little against its road like real farms): road n|e|s|w, d = distance from the town centre along it, side = which
## side of the road (+1 east / south), lane = gravel lane length from the road, skew = extra yaw, v = layout variant.
const FARMS := [
	{"name": "Miller Farm", "road": "n", "d": 332.0, "side": 1.0, "lane": 12.0, "skew": 0.0, "v": 0, "siding": "siding_white"},
	{"name": "Hollow Creek Farm", "road": "e", "d": 402.0, "side": -1.0, "lane": 30.0, "skew": 0.14, "v": 1, "siding": "siding_yellow"},
	{"name": "Johnson Dairy", "road": "s", "d": 326.0, "side": -1.0, "lane": 8.0, "skew": -0.09, "v": 2, "siding": "siding_white"},
	{"name": "Cedar Ridge Farm", "road": "w", "d": 386.0, "side": 1.0, "lane": 22.0, "skew": 0.06, "v": 3, "siding": "siding_grey"},
	# orchard farm at the end of its own gravel county road off the east road (breaks the four-roads pattern)
	{"name": "Bauer Orchard", "road": "custom", "o": Vector2(354.0, 147.0), "inward": Vector2(0, 1), "lane": 5.0, "skew": -0.2, "v": 4, "siding": "siding_red"},
	# outer farmland (agent/bigmap): a second farm on the north, south and west roads, long lanes
	{"name": "Pine Hill Farm", "road": "n", "d": 402.0, "side": -1.0, "lane": 26.0, "skew": -0.11, "v": 3, "siding": "siding_green"},
	{"name": "Walker Ranch", "road": "s", "d": 392.0, "side": 1.0, "lane": 20.0, "skew": 0.12, "v": 1, "siding": "siding_grey"},
	{"name": "Henderson Farm", "road": "w", "d": 330.0, "side": -1.0, "lane": 18.0, "skew": -0.05, "v": 0, "siding": "siding_blue"},
]
## The orchard farm's county road: from the east country road south to the farm gate.
const FARM_ROAD := [Vector2(354.0, 3.5), Vector2(354.0, 147.5)]
## Farmstead extents per variant in farm-local metres (u across, v from the lane end into the farm, negative)
const FARM_EXT := [Rect2(-31, -56, 62, 56), Rect2(-37, -60, 68, 60), Rect2(-30, -58, 62, 58), Rect2(-26, -44, 52, 44), Rect2(-32, -62, 64, 62)]
## Woods (bounding rects; trees grow where a noise mask is dense, so the edges are ragged, not rectangles)
const WOODS := [Rect2(-447, -447, 168, 126), Rect2(294, 318, 152, 128), Rect2(321, -267, 125, 90), Rect2(-447, 126, 108, 147),
	Rect2(-228, 354, 84, 60), Rect2(132, -447, 108, 63), Rect2(178, 300, 72, 62), Rect2(-210, -430, 76, 58), Rect2(-440, -230, 70, 80)]


## Farm frame: road-side origin o, inward unit vector (away from the road), farmstead origin F at the lane end and its
## yaw (local +Z faces back down the lane toward the road).
static func farm_frame(gen, f: Dictionary) -> Dictionary:
	var road: String = f["road"]
	var d: float = float(f.get("d", 0.0))
	var side: float = float(f.get("side", 1.0))
	var o: Vector2
	var inward: Vector2
	match road:
		"n":
			o = Vector2(side * (gen.COUNTRY + 0.5), -d); inward = Vector2(side, 0)
		"s":
			o = Vector2(side * (gen.COUNTRY + 0.5), d); inward = Vector2(side, 0)
		"e":
			o = Vector2(d, side * (gen.COUNTRY + 0.5)); inward = Vector2(0, side)
		"custom":
			o = f["o"]; inward = f["inward"]
		_:
			o = Vector2(-d, side * (gen.COUNTRY + 0.5)); inward = Vector2(0, side)
	var yaw0: float = atan2(-inward.x, -inward.y)
	var F: Vector2 = o + inward * float(f["lane"])
	return {"o": o, "inward": inward, "F": F, "yaw": yaw0 + float(f["skew"]), "yaw0": yaw0}


## Gravel-and-tar county road to the orchard farm (called from the generator's road pass).
static func farm_road(gen) -> void:
	var a: Vector2 = FARM_ROAD[0]
	var b: Vector2 = FARM_ROAD[1]
	gen._road_piece(gen.ctx.roots["Roads"], "FarmRoad", a, b, 2.6, "road_country", 9.0)
	gen._seg(a, b, 2.6, "country")
	gen.ctx.occ_add((a + b) * 0.5, Vector2(3.2, a.distance_to(b) * 0.5), 0.0, "street")
	gen.ctx.paint_rect((a + b) * 0.5, Vector2(5.2, a.distance_to(b)), 0.0, Color(0.36, 0.36, 0.37))


# ------------------------------------------------------------------ helpers

static func model_path(model: String) -> String:
	if model.ends_with("_Color1"):
		return KF + model + ".gltf"
	return QN + model + ".fbx"


static func tree(gen, parent: Node3D, p: Vector2, model: String, h: float, yaw: float, tag: String = "tree", half: float = 2.2) -> Node3D:
	var y: float = gen.height(p.x, p.y)
	# keep trunks off the map-edge boundary wall and at least 2.4 m from any other trunk
	if maxf(absf(p.x), absf(p.y)) > gen.WALL - 8.0:
		gen.ctx.stats["tree_reject_edge"] = int(gen.ctx.stats.get("tree_reject_edge", 0)) + 1
		return null
	for q in gen.ctx.trunks:
		if (q as Vector2).distance_squared_to(p) < 5.76:
			gen.ctx.stats["tree_reject_trunk"] = int(gen.ctx.stats.get("tree_reject_trunk", 0)) + 1
			return null
	var rect := {"c": p, "half": Vector2(half, half), "yaw": 0.0, "tag": "canopy"}
	var ign := ["pad", "z", "lawn", "canopy", "tree", "farmyard", "bush"]
	if not gen.ctx.occ_free(rect, ign):
		var hit: String = gen.ctx.occ_hit(rect, ign)
		gen.ctx.stats["tree_reject_" + hit] = int(gen.ctx.stats.get("tree_reject_" + hit, 0)) + 1
		return null
	var w: Node3D = gen.ctx.place(parent, model_path(model), Vector3(p.x, y - 0.1, p.y), yaw,
		{"h": h, "col": "box", "col_size": Vector3(0.5, 3.0, 0.5), "occ": tag, "pad": -1.0, "vis": 210.0, "keep_origin": true,
		"ignore": ["pad", "z", "field", "lawn", "canopy", "tree", "farmyard", "bush"],
		"name": model.replace("_Color1", "") + "_%d" % gen.ctx.stats.get("trees", 0)})
	if w != null:
		gen.ctx.trunks.append(p)
		w.set_meta("kind", "tree")
		gen.ctx.stats["trees"] = int(gen.ctx.stats.get("trees", 0)) + 1
	return w


static func bush(gen, parent: Node3D, p: Vector2, i: int) -> void:
	var model: String = BUSHES[i % BUSHES.size()]
	var w: Node3D = gen.ctx.place(parent, model_path(model), Vector3(p.x, gen.height(p.x, p.y) - 0.05, p.y), float(i) * 1.7,
		{"h": 1.0 + 0.3 * float(i % 3), "occ": "bush", "vis": 85.0, "name": model + "_%d" % i, "pad": -0.3,
		"ignore": ["pad", "z", "lawn", "canopy", "tree", "farmyard", "bush"]})
	if w != null:
		w.set_meta("kind", "bush")


## Wooden rail fence (posts every 2.4 m, two rails) from a to b following the ground; merged into acc, colliders into cols.
static func rail_fence(gen, acc, cols: Array, a0: Vector2, b0: Vector2, hgt: float = 1.15) -> void:
	# keep every fence 8 m inside the map-edge boundary wall
	var lim: float = gen.WALL - 8.0
	var a1 := a0.clamp(Vector2(-lim, -lim), Vector2(lim, lim))
	var b1 := b0.clamp(Vector2(-lim, -lim), Vector2(lim, lim))
	# no fence across a doorway: build only the spans outside the door approach strips
	for sp in gen.ctx.fence_spans(a1, b1):
		_rail_span(gen, acc, cols, sp[0], sp[1], hgt)


static func _rail_span(gen, acc, cols: Array, a: Vector2, b: Vector2, hgt: float) -> void:
	var length := a.distance_to(b)
	if length < 0.5:
		return
	var n: int = maxi(1, int(ceil(length / 2.4)))
	var dir := (b - a) / length
	var yaw: float = atan2(dir.x, dir.y)
	var basis := Basis(Vector3.UP, yaw)
	for i in n + 1:
		var p: Vector2 = a + dir * (length * float(i) / float(n))
		var y: float = gen.height(p.x, p.y)
		acc.box("boards_grey", Vector3(p.x, y + hgt * 0.5 - 0.1, p.y), Vector3(0.14, hgt + 0.2, 0.14), basis)
	for i in n:
		var p0: Vector2 = a + dir * (length * float(i) / float(n))
		var p1: Vector2 = a + dir * (length * float(i + 1) / float(n))
		var y0: float = gen.height(p0.x, p0.y)
		var y1: float = gen.height(p1.x, p1.y)
		var mid := (p0 + p1) * 0.5
		var seg: float = p0.distance_to(p1)
		var tilt: float = atan2(y1 - y0, seg)
		var rb := basis * Basis(Vector3.RIGHT, -tilt)
		for rh in [0.45, 0.9]:
			acc.box("boards_grey", Vector3(mid.x, (y0 + y1) * 0.5 + rh * hgt / 1.15, mid.y), Vector3(0.06, 0.12, sqrt(seg * seg + (y1 - y0) * (y1 - y0))), rb)
	var c := (a + b) * 0.5
	var ymid: float = (gen.height(a.x, a.y) + gen.height(b.x, b.y)) * 0.5
	cols.append([Vector3(c.x, ymid + hgt * 0.5, c.y), Vector3(0.2, hgt + 0.6, length), basis])


## Solid board privacy fence (backyards), 1.7 m: 2.4 m panels racked to follow the ground, posts at each joint.
static func panel_fence(gen, acc, cols: Array, a0: Vector2, b0: Vector2, mat: String = "boards_white") -> void:
	for sp in gen.ctx.fence_spans(a0, b0):
		_panel_span(gen, acc, cols, sp[0], sp[1], mat)


static func _panel_span(gen, acc, cols: Array, a: Vector2, b: Vector2, mat: String) -> void:
	var length := a.distance_to(b)
	if length < 0.3:
		return
	var dir := (b - a) / length
	var basis := Basis(Vector3.UP, atan2(dir.x, dir.y))
	var n: int = maxi(1, int(ceil(length / 2.4)))
	for i in n:
		var p0: Vector2 = a + dir * (length * float(i) / float(n))
		var p1: Vector2 = a + dir * (length * float(i + 1) / float(n))
		var y0: float = gen.height(p0.x, p0.y)
		var y1: float = gen.height(p1.x, p1.y)
		var seg: float = p0.distance_to(p1)
		var rb := basis * Basis(Vector3.RIGHT, -atan2(y1 - y0, seg))
		var m := (p0 + p1) * 0.5
		acc.box(mat, Vector3(m.x, (y0 + y1) * 0.5 + 0.85, m.y), Vector3(0.06, 1.7, sqrt(seg * seg + (y1 - y0) * (y1 - y0))), rb)
	for i in n + 1:
		var p: Vector2 = a + dir * (length * float(i) / float(n))
		var y: float = gen.height(p.x, p.y)
		acc.box("trim_dark", Vector3(p.x, y + 0.85, p.y), Vector3(0.12, 1.9, 0.12), basis)
	var c := (a + b) * 0.5
	var ya: float = gen.height(a.x, a.y)
	var yb: float = gen.height(b.x, b.y)
	var tilt := Basis(Vector3.RIGHT, -atan2(yb - ya, length))
	cols.append([Vector3(c.x, (ya + yb) * 0.5 + 0.9, c.y), Vector3(0.15, 2.0, length), basis * tilt])


static func node(parent: Node3D, name: String) -> Node3D:
	var n := Node3D.new()
	n.name = name
	parent.add_child(n)
	return n


# ------------------------------------------------------------------ suburbs

## Street-front lots: {front (xz on the lot's street edge), yaw (house front toward the street), row inner|outer
## (inner: the lot gets a back fence), kerb width, band n|s|w|e, seg (index of the avenue gap), rid A|B|C}.
## Three rows per band, two lots per avenue gap: A faces the city edge street, B (backing onto A) and C face the
## middle ring street from either side (C backs onto the ring road's sidewalk). Row C runs on into the outer corners
## (two lots each way) and one lot in each outermost corner faces the ring road.
static func _lots(gen) -> Array:
	var out: Array = []
	var city: Array = gen.CITY
	var ce_back: float = float(city[city.size() - 1]) + gen.CW + gen.CSW   # 189: back of the city edge sidewalk
	var b_front: float = gen.MID - gen.SW - gen.SSW                       # 239
	var c_front: float = gen.MID + gen.SW + gen.SSW                       # 251
	var ring_back: float = gen.RING - gen.SW - gen.SSW                    # 276
	var corner0: float = float(city[city.size() - 1]) + gen.SW + gen.SSW  # 186: back of the corner street's sidewalk
	var rows := [[ce_back, true, gen.CSW, "inner", "A"], [b_front, false, gen.SSW, "outer", "B"], [c_front, true, gen.SSW, "inner", "C"]]
	for i in city.size() - 1:
		var a: float = float(city[i]) + gen.SW + gen.SSW
		var b: float = float(city[i + 1]) - gen.SW - gen.SSW
		for k in 2:
			var u: float = a + (b - a) * (0.25 + 0.5 * float(k))
			for rw in rows:
				for band in ["n", "s", "w", "e"]:
					out.append(_lot_at(band, u, float(rw[0]), bool(rw[1]), float(rw[2]), str(rw[3]), i, str(rw[4])))
	for band in ["n", "s", "w", "e"]:
		for sg in [-1.0, 1.0]:
			for k in 2:
				out.append(_lot_at(band, sg * (corner0 + 12.5 + 25.0 * float(k)), c_front, true, gen.SSW, "inner", -1, "C"))
		if band == "n" or band == "s":
			for sg2 in [-1.0, 1.0]:
				out.append(_lot_at(band, sg2 * (c_front + 12.5), ring_back, false, gen.SSW, "inner", -1, "D"))
	return out


## One lot in band n|s|w|e at `u` along the band, front `d` from the town centre, facing the town (or away).
static func _lot_at(band: String, u: float, d: float, toward_town: bool, kerb: float, row: String, seg: int, rid: String) -> Dictionary:
	var front: Vector2
	var yaw_in: float
	match band:
		"n":
			front = Vector2(u, -d); yaw_in = 0.0
		"s":
			front = Vector2(u, d); yaw_in = PI
		"w":
			front = Vector2(-d, u); yaw_in = PI * 0.5
		_:
			front = Vector2(d, u); yaw_in = -PI * 0.5
	var yaw: float = yaw_in if toward_town else wrapf(yaw_in + PI, -PI, PI)
	return {"front": front, "yaw": yaw, "row": row, "kerb": kerb, "band": band, "seg": seg, "rid": rid}


## Cul-de-sacs replacing the street-front lots of one avenue gap: a dead-end street off a suburban avenue with a
## turning circle and four houses facing it. [band, seg, street x (or z), entry avenue coordinate, direction]
const CUL_DE_SACS := [
	{"band": "w", "seg": 2, "name": "Willow Court", "x": -214.0, "entry": -60.0, "dir": 1.0},
	{"band": "e", "seg": 3, "name": "Aspen Close", "x": 214.0, "entry": 60.0, "dir": -1.0},
	{"band": "n", "seg": 4, "name": "Birch Court", "x": -214.0, "entry": 60.0, "dir": 1.0},
	{"band": "s", "seg": 1, "name": "Maple Close", "x": 214.0, "entry": -120.0, "dir": 1.0},
]
const CDS_HW := 3.5   # cul-de-sac street half width


## Intervals [from, to] (distances from the town centre along a continuation street) its sidewalk on `side` keeps,
## cutting out the mouths of cul-de-sacs that branch off that side.
## along_x: the street runs along x (z = L; cul-de-sacs of the w / e bands branch off it).
static func _cds_split(gen, L: float, s: float, side: float, from: float, to: float, along_x: bool) -> Array:
	var out: Array = [[from, to]]
	for c in CUL_DE_SACS:
		if absf(float(c["entry"]) - L) > 0.5 or signf(float(c["dir"])) != side:
			continue
		var band: String = c["band"]
		if (band == "w" or band == "e") != along_x:
			continue
		if not ((band == "w" or band == "n") and s < 0.0 or (band == "e" or band == "s") and s > 0.0):
			continue
		var d: float = absf(float(c["x"]))
		var nxt: Array = []
		for iv in out:
			if d + CDS_HW <= iv[0] or d - CDS_HW >= iv[1]:
				nxt.append(iv)
				continue
			if d - CDS_HW > iv[0]:
				nxt.append([iv[0], d - CDS_HW])
			if d + CDS_HW < iv[1]:
				nxt.append([d + CDS_HW, iv[1]])
		out = nxt
	return out


const COLORS := ["siding_white", "siding_blue", "siding_yellow", "siding_green", "siding_grey", "siding_red", "brick_red",
	"plaster_cream", "brick_brown", "siding_white", "plaster_sand", "siding_blue"]
const ROOFS := ["shingles_dark", "shingles_brown", "shingles_red", "shingles_dark", "metal_roof_grey"]


static func suburbs(gen) -> void:
	var ctx = gen.ctx
	var root: Node3D = node(ctx.roots["Buildings"], "Suburbs")
	var yards: Node3D = node(ctx.roots["Props"], "Yards")
	# suburban sidewalks: both sides of every continuation street and of the middle ring street, inner side of the
	# ring road. Exactly one strip per street side, meeting cleanly: the continuation sidewalks run from the back of
	# the city-edge sidewalk (or, on the outer side of the corner streets, from the corner junction) to the back of
	# the middle ring's sidewalk and on from its outer side to the back of the ring road's inner sidewalk; ring
	# sidewalks run between the continuation road edges; cul-de-sac mouths cut the avenue sidewalk; square corner
	# pieces join the sidewalks round each outer city corner and each outer middle-ring corner
	# (checked by tools/worldgen2/w2_sidewalks.gd).
	var sw_parent: Node3D = ctx.roots["Sidewalks"]
	var city: Array = gen.CITY
	var ce: float = float(city[city.size() - 1])         # city edge street (180)
	var ce_road: float = ce + gen.CW                    # its outer road edge (186)
	var ce_back: float = ce_road + gen.CSW              # back of its outer sidewalk (189)
	var mid_in: float = gen.MID - gen.SW - gen.SSW      # back of the middle ring's inner sidewalk (239)
	var mid_out: float = gen.MID + gen.SW + gen.SSW     # back of its outer sidewalk (251)
	var ring_back: float = gen.RING - gen.SW - gen.SSW  # back of the ring road's inner sidewalk (276)
	var si := 0
	for L in city:
		for s in [-1.0, 1.0]:
			for side in [-1.0, 1.0]:
				# outer side of a corner street: no city-edge sidewalk to meet, start at the corner junction
				var start: float = ce_road if absf(float(L)) > ce - 0.5 and signf(float(L)) == side else ce_back
				var e: float = float(L) + side * gen.SW
				var x0: float = minf(e, e + side * gen.SSW)
				for leg in [[start, mid_in], [mid_out, ring_back]]:
					for iv in _cds_split(gen, float(L), s, side, float(leg[0]), float(leg[1]), false):
						var lo: float = minf(s * iv[0], s * iv[1])
						var hi: float = maxf(s * iv[0], s * iv[1])
						gen._sidewalk_strip(sw_parent, "Sub_%d" % si, Rect2(x0, lo, gen.SSW, hi - lo), "x", side, 0.06)
						si += 1
					for iv in _cds_split(gen, float(L), s, side, float(leg[0]), float(leg[1]), true):
						var lo2: float = minf(s * iv[0], s * iv[1])
						var hi2: float = maxf(s * iv[0], s * iv[1])
						gen._sidewalk_strip(sw_parent, "Sub_%d" % si, Rect2(lo2, x0, hi2 - lo2, gen.SSW), "z", side, 0.06)
						si += 1
	# ring road (town side) and middle ring street (both sides)
	for R in [gen.MID, gen.RING]:
		var stops: Array = [-R] + city + [R]
		var r_in: float = R - gen.SW
		for s in [-1.0, 1.0]:
			for i in stops.size() - 1:
				# between the continuation road edges; at the corners the x-running strip takes the corner square
				var a2: float = float(stops[i]) + gen.SW
				var b2: float = float(stops[i + 1]) - gen.SW
				var e2: float = s * r_in
				var z0: float = minf(e2, e2 - s * gen.SSW)
				gen._sidewalk_strip(sw_parent, "Sub_%d" % si, Rect2(a2, z0, b2 - a2, gen.SSW), "z", -s, 0.06)
				si += 1
				var a3: float = a2 + (gen.SSW if i == 0 else 0.0)
				var b3: float = b2 - (gen.SSW if i == stops.size() - 2 else 0.0)
				gen._sidewalk_strip(sw_parent, "Sub_%d" % si, Rect2(z0, a3, gen.SSW, b3 - a3), "x", -s, 0.06)
				si += 1
				if R == gen.RING:
					continue
				# outer side of the middle ring: round the corners (corner squares added below)
				var a4: float = float(stops[i]) + gen.SW if i > 0 else -R - gen.SW
				var b4: float = float(stops[i + 1]) - gen.SW if i < stops.size() - 2 else R + gen.SW
				var e4: float = s * (R + gen.SW)
				var z4: float = minf(e4, e4 + s * gen.SSW)
				gen._sidewalk_strip(sw_parent, "Sub_%d" % si, Rect2(a4, z4, b4 - a4, gen.SSW), "z", s, 0.06)
				si += 1
				gen._sidewalk_strip(sw_parent, "Sub_%d" % si, Rect2(z4, a4, gen.SSW, b4 - a4), "x", s, 0.06)
				si += 1
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			var mx: float = minf(sx * (gen.MID + gen.SW), sx * mid_out)
			var mz: float = minf(sz * (gen.MID + gen.SW), sz * mid_out)
			gen._sidewalk_strip(sw_parent, "MidCorner_%d_%d" % [int(sx), int(sz)], Rect2(mx, mz, gen.SSW, gen.SSW), "", 0.0, 0.06)
	# outer city corners: square piece between the two corner streets' outer sidewalks
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			var cx: float = minf(sx * ce_road, sx * ce_back)
			var cz: float = minf(sz * ce_road, sz * ce_back)
			gen._sidewalk_strip(sw_parent, "Corner_%d_%d" % [int(sx), int(sz)], Rect2(cx, cz, gen.CSW, gen.CSW), "", 0.0, 0.06)
	# houses on the street-front lots (varied plan, colour, roof, porch, setback, garage side)
	var r := RandomNumberGenerator.new()
	r.seed = 31
	var hi := 0
	for lt in _lots(gen):
		var skip := false
		for cds in CUL_DE_SACS:
			if str(lt["band"]) == str(cds["band"]) and int(lt["seg"]) == int(cds["seg"]) and str(lt["rid"]) != "C":
				skip = true
		if skip:
			continue
		# about a third of the houses have no detached garage (just the driveway)
		var has_garage: bool = r.randf() >= 0.33
		if house_lot(gen, root, yards, lt["front"], float(lt["yaw"]), str(lt["row"]), float(lt["kerb"]), 12.0, r, hi, -1, NAN, has_garage):
			hi += 1
	for cds in CUL_DE_SACS:
		hi = _cul_de_sac(gen, root, yards, cds, r, hi)
	ctx.stats["houses"] = hi
	# corner squares: park with the player spawn (south-west), Lincoln Park (north-west), ball field (north-east),
	# trailer park (south-east)
	var c0: float = float(city[city.size() - 1]) + gen.SW + gen.SSW   # 186: inner corner squares 186..239
	var cs: float = mid_in - c0
	_spawn_park(gen, Rect2(-mid_in, c0, cs, cs))
	_park(gen, Rect2(-mid_in, -mid_in, cs, cs), "Lincoln Park")
	_ball_field(gen, Rect2(c0, -mid_in, cs, cs))
	_trailer_park(gen, Rect2(c0, c0, cs, cs), r)


## One house on a lot: house (plan / colour / roof / porch / setback / garage side picked by rng), detached garage
## (the interiors library parks a car in it, baked drivable) with a driveway to the kerb, front walk, lawn, backyard
## fences and trees. front = lot centre on the street edge; lot_half = half the lot width along the street.
static func house_lot(gen, root: Node3D, yards: Node3D, front: Vector2, yaw: float, row: String, kerb: float, lot_half: float,
		r: RandomNumberGenerator, hi: int, force_plan: int, force_h: float = NAN, has_garage: bool = true) -> bool:
	var ctx = gen.ctx
	var forest: Node3D = ctx.roots["Forest"]
	var plan: int = force_plan if force_plan >= 0 else r.randi_range(0, 2)
	var gside: float = 1.0 if r.randf() < 0.5 else -1.0
	var ext: String = COLORS[r.randi() % COLORS.size()]
	var roof: String = ROOFS[r.randi() % ROOFS.size()]
	var opts := {"roof": "gable_z" if r.randf() < 0.3 else "gable_x", "porch": r.randf() < 0.4,
		"pitch": r.randf_range(0.45, 0.7), "trim": "trim_white" if r.randf() < 0.75 else "trim_dark"}
	var spec: Dictionary = Plans.house("House_%d" % hi, Vector2.ZERO, yaw, plan, ext, roof, opts)
	var w: float = spec["w"]
	var d: float = spec["d"]
	var depth: float = 25.0 if lot_half >= 11.0 else 19.0
	var setback: float = minf(6.5 + r.randf() * 2.5 + (2.0 if bool(opts["porch"]) else 0.0), depth - d - 2.5)
	var hu: float
	var gu: float
	if lot_half >= 11.0:
		hu = -gside * (lot_half - 3.0 - w * 0.5) + r.randf_range(-0.6, 0.6)
		gu = gside * (lot_half - 3.1)
	else:
		hu = -gside * (lot_half - 0.5 - w * 0.5)
		gu = gside * (lot_half - 2.8)
	var hv: float = -(setback + d * 0.5)
	spec["pos"] = gen.lp(front, yaw, hu, hv)
	var g := Node3D.new()
	g.name = "House_%d" % hi
	g.set_meta("location_type", "house")
	root.add_child(g)
	var gv: float = -(5.5 + 3.5) - (r.randf() * 1.5 if lot_half >= 11.0 else 0.0)
	var gspec: Dictionary = Plans.garage("Garage", gen.lp(front, yaw, gu, gv), yaw, ext, roof)
	var g_front: float = gv + 3.5
	# graded lot: house + garage share one level pad a little above the street (the natural ground's lean, within
	# what a short driveway can climb), the driveway ramps from the street verge up to the garage pad
	var verge: float = 0.3 if kerb >= 2.0 else 0.5
	var mouth: Vector2 = gen.lp(front, yaw, gu, -verge)
	var h_street: float = gen.terrain.street_h(gen.lp(front, yaw, gu, verge))
	var c_lot: Vector2 = gen.lp(front, yaw, 0.0, hv)
	var h_nat: float = gen.terrain.mean_natural(c_lot, Vector2(lot_half, d * 0.5 + 2.0), yaw)
	var ramp_len: float = -g_front - gen.PAD_MARGIN - verge
	var h_pad: float = clampf(h_nat, h_street - 0.05, h_street + minf(0.4, 0.11 * ramp_len))
	h_pad = maxf(h_pad, h_street + 0.08)
	if not is_nan(force_h):
		h_pad = force_h   # narrow lots sharing one graded level (cul-de-sac; the soil cap keeps walls clear)
	# a street behind the lot (row C backs onto the ring road) must not drop far below the floors either: the bank
	# down to it would undercut the back wall's foundation
	if is_nan(force_h):
		var cap := INF
		for k0 in 24:
			var ang0: float = TAU * float(k0) / 24.0
			var q0: Vector2 = (spec["pos"] as Vector2) + Vector2(cos(ang0), sin(ang0)) * (Vector2(w, d).length() * 0.5 + 7.0)
			if gen.terrain.core_dist(q0) < 0.0:
				cap = minf(cap, gen.terrain.street_h(q0) + 0.45)
		if cap < h_street - 0.4:
			# the lot falls away to the street behind it too steeply for a house: leave it an empty lot
			root.remove_child(g)
			g.free()
			return false
		h_pad = minf(h_pad, maxf(cap, h_street + 0.08))
	# a side street running past the house / garage within a few metres must not stand above the floors
	for bs in [[spec["pos"], Vector2(w, d)], [gspec["pos"], Vector2(4.6, 7.0)]]:
		for k in 16:
			var ang: float = TAU * float(k) / 16.0
			var q: Vector2 = (bs[0] as Vector2) + Vector2(cos(ang), sin(ang)) * ((bs[1] as Vector2).length() * 0.5 + 3.5)
			if is_nan(force_h) and gen.terrain.core_dist(q) < 0.0:
				h_pad = maxf(h_pad, gen.terrain.street_h(q) + 0.02)
	# neighbouring lots already graded on another level (a street climbing past the lots): stay within what a bank
	# between the two pads can take, so no soil heaps against either building (the earlier lot keeps its level)
	if is_nan(force_h):
		var lo_h := -INF
		var hi_h := INF
		for bs2 in [[spec["pos"], Vector2(w, d) * 0.5], [gspec["pos"], Vector2(2.3, 3.5)]]:
			for q in gen.terrain.pads_seen:
				var gap: float = _rect_gap(bs2[0], bs2[1], yaw, q["c"], q["half"], float(q["yaw"]))
				if gap > 8.0:
					continue
				var room2: float = 0.08 + 0.6 * maxf(gap - 0.35, 0.0)
				lo_h = maxf(lo_h, float(q["h"]) - room2)
				hi_h = minf(hi_h, float(q["h"]) + room2)
		if lo_h <= hi_h:
			h_pad = clampf(h_pad, lo_h, hi_h)
		elif lo_h > -INF:
			h_pad = (lo_h + hi_h) * 0.5
	gen.site_h = h_pad
	spec["pad_min"] = 1.5
	gspec["pad_min"] = 1.0   # the garage stands near the lot edge: keep its pad inside the lot
	if gside < 0.0:
		gspec = Plans.mirror_x(gspec)   # its side door opens toward the house, not over the lot line
	gen.building(g, spec)
	if has_garage:
		gen.building(g, gspec)
	gen.site_h = NAN
	gen.terrain.add_street_ramp(mouth, gen.lp(front, yaw, gu, g_front + gen.PAD_MARGIN), 4.4, h_pad)
	var dlen: float = -g_front + kerb
	var dpos: Vector2 = gen.lp(front, yaw, gu, g_front + dlen * 0.5 - 0.0)
	gen.pad(g, "Driveway", dpos, Vector2(3.4, dlen), yaw, "concrete", true)
	ctx.occ_add(dpos, Vector2(1.7, dlen * 0.5), yaw, "pad")
	var dd: Array = spec["ext_doors"]
	var door_u: float = hu + float(dd[0]["at"])
	var wlen: float = setback - (2.0 if bool(opts["porch"]) else 1.6)
	var wpos: Vector2 = gen.lp(front, yaw, door_u, -wlen * 0.5)
	gen.pad(g, "Walk", wpos, Vector2(1.2, wlen), yaw, "sidewalk", false)
	g.set_meta("pad_h", h_pad)
	ctx.occ_add(wpos, Vector2(0.6, wlen * 0.5), yaw, "pad")
	# lawn record (zombies / trees may use it), backyard fences
	ctx.occ_add(gen.lp(front, yaw, 0.0, -depth * 0.5), Vector2(lot_half, depth * 0.5), yaw, "lawn")
	var acc = Kit.Acc.new()
	var cols: Array = []
	var back_v := -depth
	var side_v: float = hv - d * 0.5 - 0.5
	var mats := ["boards_white", "boards_grey", "boards_grey"]
	var fm: String = mats[r.randi() % mats.size()]
	if row == "inner":
		panel_fence(gen, acc, cols, gen.lp(front, yaw, -lot_half, back_v), gen.lp(front, yaw, lot_half, back_v), fm)
	panel_fence(gen, acc, cols, gen.lp(front, yaw, -lot_half, side_v), gen.lp(front, yaw, -lot_half, back_v), fm)
	panel_fence(gen, acc, cols, gen.lp(front, yaw, lot_half, side_v), gen.lp(front, yaw, lot_half, back_v), fm)
	var fn := node(yards, "Yard_%d" % hi)
	ctx.mesh_node(fn, "Fence", acc, 160.0)
	ctx.collision_body(fn, "Collision", cols)
	# trees: maybe one in the front yard, one or two in the back yard; shrubs along the front wall
	if r.randf() < 0.7:
		tree(gen, forest, gen.lp(front, yaw, -gside * r.randf_range(3.0, lot_half - 3.0), -r.randf_range(2.2, 3.5)), TREES[r.randi() % TREES.size()], r.randf_range(6.0, 8.5), r.randf() * TAU)
	for k in r.randi_range(1, 2):
		tree(gen, forest, gen.lp(front, yaw, r.randf_range(-lot_half + 3.0, lot_half - 3.0), back_v + r.randf_range(2.5, 5.0)), TREES[r.randi() % TREES.size()], r.randf_range(6.5, 9.5), r.randf() * TAU)
	if r.randf() < 0.6:
		bush(gen, forest, gen.lp(front, yaw, hu - w * 0.5 + 0.8, hv + d * 0.5 + 0.9), hi)
	if r.randf() < 0.4:
		bush(gen, forest, gen.lp(front, yaw, hu + w * 0.5 - 0.8, hv + d * 0.5 + 0.9), hi + 7)
	return true


## Dead-end street with a turning circle in one avenue gap, four houses facing it (narrower lots, plan 1 bungalows).
static func _cul_de_sac(gen, root: Node3D, yards: Node3D, c: Dictionary, r: RandomNumberGenerator, hi: int) -> int:
	var ctx = gen.ctx
	var vertical: bool = str(c["band"]) == "w" or str(c["band"]) == "e"
	var sx: float = c["x"]               # street centreline (x for w/e bands)
	var dir: float = c["dir"]            # +1: runs toward +z from the entry avenue
	var entry: float = float(c["entry"]) + dir * gen.SW
	var length := 30.0
	var hw := CDS_HW
	var end_v: float = entry + dir * length
	var bulb_r := 7.5
	var bulb_c: float = end_v + dir * (bulb_r - 1.5)
	var roads: Node3D = ctx.roots["Roads"]
	var a := Vector2(sx, entry) if vertical else Vector2(entry, sx)
	var b := Vector2(sx, end_v) if vertical else Vector2(end_v, sx)
	gen._road_piece(roads, "CulDeSac_%s" % c["band"], a, b, hw, "road_suburb", 12.0)
	gen._seg(a, b, hw, "suburb")
	var bc := Vector2(sx, bulb_c) if vertical else Vector2(bulb_c, sx)
	var acc = Kit.Acc.new()
	var n := 28
	for i in n:
		var a0 := TAU * float(i) / n
		var a1 := TAU * float(i + 1) / n
		acc.tri("asphalt", Vector3(0, 0.024, 0), Vector3(cos(a1) * bulb_r, 0.024, sin(a1) * bulb_r), Vector3(cos(a0) * bulb_r, 0.024, sin(a0) * bulb_r))
	# planted island in the middle of the circle
	acc.cylinder("concrete", 0, 0, 0.0, 0.16, 2.2, 20, false)
	acc.cylinder("grass", 0, 0, 0.0, 0.17, 2.0, 20, true)
	var bn := node(roads, "CulDeSacCircle_%s" % c["band"])
	bn.position = Vector3(bc.x, gen.height(bc.x, bc.y), bc.y)   # the turning circle is a level plateau
	var mi: MeshInstance3D = ctx.mesh_node(bn, "Surface", acc, 0.0)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	gen._seg(bc, bc, bulb_r, "suburb")
	ctx.paint_rect(bc, Vector2(bulb_r * 1.6, bulb_r * 1.6), 0.0, Color(0.36, 0.36, 0.37))
	ctx.occ_add(bc, Vector2(bulb_r, bulb_r), 0.0, "street")
	ctx.occ_add((a + b) * 0.5, Vector2(hw, length * 0.5) if vertical else Vector2(length * 0.5, hw), 0.0, "street")
	tree(gen, ctx.roots["Forest"], bc, "CommonTree_3", 6.5, 0.4, "tree", 1.0)
	gen._lamp(ctx.roots["StreetLights"], (Vector2(sx + hw + 0.8, entry + dir * 14.0) if vertical else Vector2(entry + dir * 14.0, sx + hw + 0.8)),
		Vector2(-1, 0) if vertical else Vector2(0, -1), 900 + hi)
	var sign_p := Vector2(sx - hw - 0.8, entry + dir * 2.0) if vertical else Vector2(entry + dir * 2.0, sx - hw - 0.8)
	ctx.place(ctx.roots["Signs"], K + "city-kit-roads/road-sign-street.glb", Vector3(sign_p.x, gen.height(sign_p.x, sign_p.y), sign_p.y), 0.0,
		{"h": 2.6, "col": "box", "col_size": Vector3(0.2, 2.6, 0.2), "name": "StreetSign_%s" % c["name"].replace(" ", ""), "occ": "street"})
	# four lots: two each side of the straight part, on one common level (the narrow lots' houses and garages stand
	# half a metre apart across the lot lines): the street's level + 15 cm, leaning with the ground up to 25 cm more
	var h_cds: float = gen.terrain.street_h(bc) + 0.15
	var nat := 0.0
	for side2 in [-1.0, 1.0]:
		for k2 in 2:
			var al: float = entry + dir * (11.5 + 18.0 * float(k2))
			var fq := Vector2(sx + side2 * (hw + 10.0), al) if vertical else Vector2(al, sx + side2 * (hw + 10.0))
			nat += gen.terrain.natural(fq.x, fq.y) * 0.25
	h_cds = clampf(nat, h_cds, h_cds + 0.25)
	# never below the street in front of any of the four lots (+12 cm): driveways always fall away from the garages
	for side3 in [-1.0, 1.0]:
		for k3 in 2:
			var al3: float = entry + dir * (11.5 + 18.0 * float(k3))
			for off in [-4.0, 0.0, 4.0]:
				var sq := Vector2(sx + side3 * hw, al3 + off) if vertical else Vector2(al3 + off, sx + side3 * hw)
				h_cds = maxf(h_cds, gen.terrain.street_h(sq) + 0.12)
	# nor below the avenue running past the first two lots (side street within a few metres of their buildings)
	for side4 in [-1.0, 1.0]:
		for k4 in 2:
			var al4: float = entry + dir * (11.5 + 18.0 * float(k4))
			var lc4 := Vector2(sx + side4 * (hw + 10.0), al4) if vertical else Vector2(al4, sx + side4 * (hw + 10.0))
			for kk in 16:
				var ang4: float = TAU * float(kk) / 16.0
				var q4: Vector2 = lc4 + Vector2(cos(ang4), sin(ang4)) * 11.0
				if gen.terrain.core_dist(q4) < 0.0:
					h_cds = maxf(h_cds, gen.terrain.street_h(q4) + 0.02)
	for side in [-1.0, 1.0]:
		for k in 2:
			var along: float = entry + dir * (11.5 + 18.0 * float(k))   # first lot clear of the avenue sidewalk
			var front: Vector2
			var yaw: float
			if vertical:
				front = Vector2(sx + side * (hw + 1.0), along)
				yaw = -PI * 0.5 if side > 0 else PI * 0.5
			else:
				front = Vector2(along, sx + side * (hw + 1.0))
				yaw = PI if side > 0 else 0.0
			house_lot(gen, root, yards, front, yaw, "inner", 1.0, 9.0, r, hi, 1, h_cds)
			hi += 1
	return hi


## Smallest distance from the outline of oriented rect A (centre, half size, yaw) to oriented rect B (0 if inside).
static func _rect_gap(ca: Vector2, ha: Vector2, ya: float, cb: Vector2, hb: Vector2, yb: float) -> float:
	var best := INF
	for k in 20:
		var t: float = float(k % 5) / 4.0 * 2.0 - 1.0
		var e: Vector2
		match k / 5:
			0: e = Vector2(t * ha.x, ha.y)
			1: e = Vector2(t * ha.x, -ha.y)
			2: e = Vector2(ha.x, t * ha.y)
			_: e = Vector2(-ha.x, t * ha.y)
		var p: Vector2 = ca + Vector2(cos(ya) * e.x + sin(ya) * e.y, -sin(ya) * e.x + cos(ya) * e.y)
		var dx: float = p.x - cb.x
		var dz: float = p.y - cb.y
		var u: float = absf(dx * cos(yb) - dz * sin(yb)) - hb.x
		var v: float = absf(dx * sin(yb) + dz * cos(yb)) - hb.y
		best = minf(best, Vector2(maxf(u, 0.0), maxf(v, 0.0)).length())
	return best


static func _park(gen, r: Rect2, name: String) -> void:
	var ctx = gen.ctx
	var g: Node3D = gen.location("park", name, r.get_center(), 20.0)
	var c := r.get_center()
	gen.pad(g, "PathA", c, Vector2(r.size.x, 2.4), 0.0, "sidewalk", false)
	gen.pad(g, "PathB", c, Vector2(2.4, r.size.y), 0.0, "sidewalk", false)
	ctx.occ_add(c, Vector2(r.size.x * 0.5, 1.2), 0.0, "pad")
	ctx.occ_add(c, Vector2(1.2, r.size.y * 0.5), 0.0, "pad")
	var i := 0
	for q in [Vector2(-1, -1), Vector2(1, -1), Vector2(-1, 1), Vector2(1, 1)]:
		var b: Vector2 = c + q * Vector2(3.0, 3.0)
		gen.ctx.place(g, K + "graveyard/bench.glb", Vector3(b.x + q.x * 2.0, gen.height(b.x + q.x * 2.0, b.y), b.y), 0.0 if q.y > 0 else PI,
			{"h": 0.9, "col": "box", "occ": "prop", "name": "Bench_%d" % i})
		i += 1
		for k in 3:
			tree(gen, ctx.roots["Forest"], c + q * Vector2(8.0 + 6.0 * k, 9.0 + 5.0 * ((k + i) % 3)), TREES[(i + k) % TREES.size()], 7.5, float(k))


## The player spawn: an open lawn park at the south-west corner of the suburbs with a few benches and trees around
## the edge. 8 spawn points in two rows facing the city.
static func _spawn_park(gen, r: Rect2) -> void:
	var ctx = gen.ctx
	var g: Node3D = gen.location("park", "Willow Park", r.get_center(), 22.0)
	var c := r.get_center()
	# entry path from the street sidewalk in between the benches (a path along the edge would be a second sidewalk)
	var pc := Vector2(c.x - 6.0, r.position.y + 4.5)
	gen.pad(g, "Path", pc, Vector2(2.4, 9.0), 0.0, "sidewalk", false)
	ctx.occ_add(pc, Vector2(1.2, 4.5), 0.0, "pad")
	for i in 3:
		gen.ctx.place(g, K + "graveyard/bench.glb", Vector3(c.x - 12.0 + 12.0 * i, gen.height(c.x - 12.0 + 12.0 * i, r.position.y + 6.2), r.position.y + 6.2), PI,
			{"h": 0.9, "col": "box", "occ": "prop", "name": "Bench_%d" % i})
	for k in 10:
		var t: float = float(k) / 10.0
		var p := Vector2(r.position.x + 3.0, lerpf(r.position.y + 10.0, r.end.y - 3.0, t)) if k < 5 else Vector2(lerpf(r.position.x + 8.0, r.end.x - 3.0, t * 2.0 - 1.0), r.end.y - 3.0)
		tree(gen, ctx.roots["Forest"], p, TREES[k % TREES.size()], 8.0, float(k))
	# spawn points: 2 rows of 4, 2.5 m apart, facing north-east toward the city
	var base := Vector2(c.x + 4.0, c.y - 2.0)
	for i in 8:
		var p2: Vector2 = base + Vector2(float(i % 4) * 2.5 - 3.75, float(i / 4) * 2.5)
		ctx.player_spawns.append(Vector3(p2.x, gen.height(p2.x, p2.y) + 0.8, p2.y))
	ctx.occ_add(base, Vector2(6.0, 4.0), 0.0, "spawn")
	gen.spawn_center = base


## Little-league ball field in the north-east corner square: infield dirt + grass diamond, bases, backstop,
## chain-link outfield fence, two bleachers, a concession stand and a gravel car park.
static func _ball_field(gen, sq: Rect2) -> void:
	var ctx = gen.ctx
	var g: Node3D = gen.location("ballfield", "Ridgeway Ball Field", sq.get_center(), 24.0)
	gen.terrain.add_level(sq.get_center(), sq.size * 0.5 + Vector2(1, 1), 0.0, 0.0)   # graded level square
	gen.site_h = 0.0
	var H := Vector2(sq.position.x + 11.0, sq.end.y - 11.0)     # home plate (city corner); field opens to the NE
	var acc = Kit.Acc.new()
	var cols: Array = []
	var base := 18.3
	# infield: dirt square past the bases + grass square inside them, pitcher's mound, bases
	acc.aabb("field_infield", Vector3(H.x - 3.0, 0.0, H.y - base - 3.0), Vector3(H.x + base + 3.0, 0.035, H.y + 3.0), ["-y"])
	acc.aabb("field_green", Vector3(H.x + 1.2, 0.0, H.y - base + 1.2), Vector3(H.x + base - 1.2, 0.045, H.y - 1.2), ["-y"])
	acc.cylinder("field_infield", H.x + base * 0.5, H.y - base * 0.5, 0.0, 0.2, 2.6, 16, true)
	for bp in [Vector2(base, 0), Vector2(base, -base), Vector2(0, -base), Vector2(0, 0)]:
		acc.aabb("sign_white", Vector3(H.x + bp.x - 0.22, 0.03, H.y + bp.y - 0.22), Vector3(H.x + bp.x + 0.22, 0.09, H.y + bp.y + 0.22))
	# foul lines
	acc.aabb("paint_line", Vector3(H.x, 0.036, H.y - 0.05), Vector3(H.x + 38.0, 0.04, H.y + 0.05), ["-y"])
	acc.aabb("paint_line", Vector3(H.x - 0.05, 0.036, H.y - 38.0), Vector3(H.x + 0.05, 0.04, H.y), ["-y"])
	# backstop (chain-link on posts) behind home plate
	var D := Vector2(1, -1).normalized()
	var side := Vector2(1, 1).normalized()
	for k in [-1.0, 0.0, 1.0]:
		var c: Vector2 = H - D * 4.5 + side * k * 4.0
		var yaw: float = atan2(side.x, side.y)
		_chain_panel(acc, cols, c - side * 2.0, c + side * 2.0, 4.0)
		var _y := yaw
	# outfield fence: arc of chain-link panels at 38 m from home plate
	var R := 38.0
	var prev := Vector2.ZERO
	for i in 13:
		var ang: float = deg_to_rad(-90.0 + 90.0 * float(i) / 12.0)   # from +x (first base line) to -z (third base line)
		var p: Vector2 = H + Vector2(cos(ang), sin(ang)) * R
		if i > 0:
			_chain_panel(acc, cols, prev, p, 1.8)
		prev = p
	var fn := node(g, "Field")
	var mi: MeshInstance3D = ctx.mesh_node(fn, "Mesh", acc, 200.0)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ctx.collision_body(fn, "Collision", cols)
	ctx.occ_add(H + D * 20.0, Vector2(22, 22), PI * 0.25, "pad")
	ctx.paint_rect(H + Vector2(base, -base) * 0.5, Vector2(base + 6, base + 6), 0.0, Color(0.62, 0.48, 0.36))
	# bleachers along both base lines
	for bl in [[H + Vector2(10.0, 5.5), PI], [H + Vector2(-5.5, -10.0), PI * 0.5]]:
		_bleacher(gen, g, bl[0], float(bl[1]))
	# concession stand behind the backstop, counter facing the field
	gen.building(g, Plans.kiosk("Concession", H - D * 9.5, atan2(D.x, D.y), "SNACKS", "kiosk", "grocery"))
	gen.site_h = NAN
	# gravel car park in the far (north-east) corner outside the fence
	var cp := Vector2(sq.end.x - 9.0, sq.position.y + 7.0)
	var lotp: Node3D = gen.pad(g, "Parking", cp, Vector2(16.0, 12.0), 0.0, "gravel")
	ctx.occ_add(cp, Vector2(8.0, 6.0), 0.0, "pad")
	var bb: Array = gen.bays(lotp, -5.4, -2.0, 4, 0.0)
	gen.car("suv", bb[0][0], bb[0][1] + PI, ["pad"])
	gen.car("van", bb[2][0], bb[2][1] + PI, ["pad"])
	for k in 2:
		var lp2: Vector2 = H + Vector2(R + 3.0, 0).rotated(deg_to_rad(-20.0 - 50.0 * k))
		ctx.place(g, K + "city-kit-roads/light-square-double.glb", Vector3(lp2.x, 0.0, lp2.y), 0.0,
			{"h": 11.0, "col": "box", "col_size": Vector3(0.4, 11.0, 0.4), "name": "FloodLight_%d" % k, "occ": "prop"})


## Chain-link fence panel from a to b, height h (posts, top rail, translucent-looking mesh as thin grey slats).
static func _chain_panel(acc, cols: Array, a: Vector2, b: Vector2, h: float) -> void:
	var length := a.distance_to(b)
	if length < 0.2:
		return
	var dir := (b - a) / length
	var basis := Basis(Vector3.UP, atan2(dir.x, dir.y))
	var c := (a + b) * 0.5
	for p in [a, b]:
		acc.box("metal_light", Vector3(p.x, h * 0.5, p.y), Vector3(0.07, h, 0.07), basis)
	acc.box("metal_light", Vector3(c.x, h - 0.03, c.y), Vector3(0.05, 0.05, length), basis)
	var n: int = int(length / 0.12)
	for k in n:
		var q: Vector2 = a + dir * (length * (float(k) + 0.5) / float(n))
		acc.box("metal_light", Vector3(q.x, h * 0.5, q.y), Vector3(0.012, h - 0.1, 0.012), basis)
	cols.append([Vector3(c.x, h * 0.5, c.y), Vector3(0.12, h, length), basis])


## Aluminium bleacher: 4 stepped benches, 8 m long, facing local +Z.
static func _bleacher(gen, g: Node3D, c: Vector2, yaw: float) -> void:
	var acc = Kit.Acc.new()
	var cols: Array = []
	var b := Basis(Vector3.UP, yaw)
	for k in 4:
		var z: float = -float(k) * 0.75
		var y: float = 0.4 + float(k) * 0.42
		acc.box("metal_light", Vector3(c.x, 0, c.y) + b * Vector3(0, y, z), Vector3(8.0, 0.06, 0.4), b)
		acc.box("metal_light", Vector3(c.x, 0, c.y) + b * Vector3(0, y - 0.22, z + 0.25), Vector3(8.0, 0.04, 0.3), b)
	for x in [-3.8, 0.0, 3.8]:
		acc.box("metal_dark", Vector3(c.x, 0, c.y) + b * Vector3(x, 1.0, -1.1), Vector3(0.08, 2.0, 3.0), b)
	var n := node(g, "Bleacher_%d" % g.get_child_count())
	gen.ctx.mesh_node(n, "Mesh", acc, 160.0)
	cols.append([Vector3(c.x, 0, c.y) + b * Vector3(0, 0.9, -1.1), Vector3(8.0, 1.8, 3.0), b])
	gen.ctx.collision_body(n, "Collision", cols)
	gen.ctx.occ_add(c + Vector2(b.z.x, b.z.z) * -1.1, Vector2(4.0, 1.6), yaw, "prop")


## Trailer park in the south-east corner square: gravel lanes off the avenue, eight mobile homes with their cars.
static func _trailer_park(gen, sq: Rect2, r: RandomNumberGenerator) -> void:
	var ctx = gen.ctx
	var g: Node3D = gen.location("trailer_park", "Pine Hollow Trailer Park", sq.get_center(), 24.0)
	gen.terrain.add_level(sq.get_center(), sq.size * 0.5 + Vector2(1, 1), 0.0, 0.0)   # graded level square
	var lx: float = sq.get_center().x + 1.0
	gen.pad(g, "Lane", Vector2(lx, (sq.position.y - 2.0 + sq.end.y - 4.0) * 0.5), Vector2(6.0, sq.size.y - 2.0), 0.0, "gravel", true)
	ctx.occ_add(Vector2(lx, sq.get_center().y), Vector2(3.0, sq.size.y * 0.5), 0.0, "pad")
	var cz: float = sq.get_center().y + 1.0
	gen.pad(g, "LaneX", Vector2(sq.get_center().x, cz), Vector2(sq.size.x - 6.0, 5.0), 0.0, "gravel", true)
	ctx.occ_add(Vector2(sq.get_center().x, cz), Vector2((sq.size.x - 6.0) * 0.5, 2.5), 0.0, "pad")
	var cols := ["siding_white", "siding_blue", "siding_yellow", "siding_grey", "siding_green", "plaster_cream", "siding_white", "siding_red"]
	var cars := ["truck", "sedan", "van", "hatchback-sports", "suv", "sedan", "truck", "sedan"]
	var i := 0
	for sx in [-1.0, 1.0]:
		for zz in [sq.position.y + 7.5, cz - 9.5, cz + 9.0, sq.end.y - 7.0]:
			var cx: float = lx + sx * (3.0 + 1.2 + 7.25)
			var yaw: float = 0.0 if zz < cz else PI    # door side toward the cross lane
			var spec: Dictionary = Plans.trailer("Trailer_%d" % i, Vector2(cx, zz), yaw, cols[i % cols.size()])
			var t := node(g, "Lot_%d" % i)
			t.set_meta("location_type", "trailer")
			gen.site_h = 0.0
			gen.building(t, spec)
			gen.site_h = NAN
			# car on the trailer's door side, parked along it at the end away from the door (door zone stays clear)
			var cv: float = 4.7 if zz < cz else -4.7
			var away: float = 3.6 if yaw == 0.0 else -3.6
			if i % 4 != 3:
				car_on_pad(gen, t, cars[i], Vector2(cx + away, zz + cv), gen.yaw_to(Vector2(-sx, 0)))
			if r.randf() < 0.6:
				tree(gen, ctx.roots["Forest"], Vector2(cx + sx * 6.0, zz + (-5.0 if zz < cz else 5.0)), PINES[i % PINES.size()], r.randf_range(7.0, 10.0), r.randf() * TAU)
			i += 1
	# a sign at the entrance
	var sp := Vector2(lx - 4.5, sq.position.y + 1.5)
	var lab := Label3D.new()
	lab.name = "ParkSign"
	lab.text = "PINE HOLLOW\nMOBILE HOME PARK"
	lab.font_size = 48
	lab.pixel_size = 0.01
	lab.outline_size = 0
	lab.modulate = Color(0.95, 0.92, 0.8)
	var sacc = Kit.Acc.new()
	sacc.aabb("boards_grey", Vector3(-1.3, 0.9, -0.06), Vector3(1.3, 2.0, 0.06))
	sacc.aabb("trim_dark", Vector3(-1.2, 0.0, -0.05), Vector3(-1.08, 0.9, 0.05))
	sacc.aabb("trim_dark", Vector3(1.08, 0.0, -0.05), Vector3(1.2, 0.9, 0.05))
	var sn := Node3D.new()
	sn.name = "EntranceSign"
	sn.position = Vector3(sp.x, 0, sp.y)
	sn.rotation.y = PI
	g.add_child(sn)
	gen.ctx.mesh_node(sn, "Board", sacc, 120.0)
	lab.position = Vector3(0, 1.45, 0.07)
	sn.add_child(lab)


# ------------------------------------------------------------------ farms

static func farms(gen) -> void:
	var fi := 0
	for f in FARMS:
		_farmstead(gen, f, fi)
		fi += 1
	_fields(gen)


## Car parked on its own gravel pad (farm yards / trailer lots outside the paved yard). Returns whether it was placed.
static func car_on_pad(gen, g: Node3D, kind: String, p: Vector2, yaw: float) -> bool:
	if not gen.car(kind, p, yaw, ["pad", "lawn", "farmyard"]):
		return false
	var sz: Vector3 = gen.car_size(kind)
	gen.pad(g, "CarPad", p, Vector2(sz.x + 1.2, sz.z + 1.4), yaw, "gravel", true)
	return true


## Short corrugated grain bin / tall stave silo at p (farm-local frame already resolved to world).
static func _silo(gen, g: Node3D, nm: String, p: Vector2, radius: float, hgt: float, mat: String, cap: String) -> void:
	var ctx = gen.ctx
	var silo := Node3D.new()
	silo.name = nm
	var y: float = gen.height(p.x, p.y)
	silo.position = Vector3(p.x, y, p.y)
	g.add_child(silo)
	var acc = Kit.Acc.new()
	acc.cylinder(mat, 0, 0, -0.2, hgt, radius, 20, false)
	acc.cone(cap, 0, 0, hgt, hgt + radius * (0.35 if mat == "silo" else 0.7), radius + 0.15, 20)
	acc.cylinder("concrete", 0, 0, -0.3, 0.25, radius + 0.3, 20, true)
	ctx.mesh_node(silo, "Mesh", acc, 0.0)
	ctx.collision_body(silo, "Collision", [[Vector3(0, hgt * 0.5, 0), Vector3(radius * 1.6, hgt, radius * 1.6), Basis.IDENTITY]])
	ctx.occ_add(p, Vector2(radius + 0.4, radius + 0.4), 0.0, "building")
	ctx.footprints.append([p.x, p.y, radius * 2.0, radius * 2.0, 0.0, "tower", hgt])


static func _hay_stack(gen, g: Node3D, at: Vector2, yaw: float, n: int, tag: int) -> void:
	for i in n:
		var hpos: Vector2 = gen.lp(at, yaw, float(i % 3) * 1.7, -float(i / 3) * 1.4)
		gen.ctx.place(g, K + "graveyard/hay-bale.glb", Vector3(hpos.x, gen.height(hpos.x, hpos.y), hpos.y), yaw + PI * 0.5,
			{"h": 1.3, "col": "box", "occ": "prop", "name": "HayBale_%d_%d" % [tag, i]})


## One farmstead. Every variant has a gravel lane from the road, a yard, a farmhouse (front toward the lane/yard),
## a barn (the interiors library parks a tractor inside, baked drivable) and its own outbuildings; outdoor vehicles
## are parked >= 4 m clear of all doors (the generator's door zones refuse anything in front of a doorway).
static func _farmstead(gen, f: Dictionary, fi: int) -> void:
	var ctx = gen.ctx
	var fr := farm_frame(gen, f)
	var o: Vector2 = fr["o"]
	var F: Vector2 = fr["F"]
	var yaw: float = fr["yaw"]
	var inward: Vector2 = fr["inward"]
	var v: int = int(f["v"])
	var ext: Rect2 = FARM_EXT[v]
	var c: Vector2 = gen.lp(F, yaw, ext.get_center().x, ext.get_center().y)
	var g: Node3D = gen.location("farm", str(f["name"]), c, 30.0)
	var L := func(u: float, w: float) -> Vector2: return gen.lp(F, yaw, u, w)
	# the farmstead is graded level (yard, buildings, bins) close to its road; the lane ramps up / down to it
	var h_farm: float = gen.terrain.farm_site(fi, f, fr, ext)
	gen.site_h = h_farm
	g.set_meta("pad_h", h_farm)
	# gravel lane from the road edge to the farmstead (along the road normal), then the yard
	var lane_len: float = float(f["lane"]) + 2.0
	var lane_c: Vector2 = o + inward * (lane_len * 0.5 - 0.5)
	gen.pad(g, "Lane", lane_c, Vector2(4.0, lane_len + 1.0), fr["yaw0"], "gravel", true)
	ctx.occ_add(lane_c, Vector2(2.0, lane_len * 0.5 + 0.5), fr["yaw0"], "pad")
	ctx.paint_rect(lane_c, Vector2(4.0, lane_len), fr["yaw0"], Color(0.55, 0.5, 0.42))
	var siding: String = f["siding"]
	var trees: Array = []
	match v:
		0:   # Miller: house by the lane end, red barn behind across the yard, tall silo beside the barn
			gen.pad(g, "Yard", L.call(5.0, -17.0), Vector2(26.0, 18.0), yaw, "gravel", true)
			ctx.occ_add(L.call(5.0, -17.0), Vector2(13.0, 9.0), yaw, "pad")
			gen.building(g, Plans.farmhouse("Farmhouse", L.call(-16.0, -12.0), yaw, siding))
			gen.building(g, Plans.barn("Barn", L.call(10.0, -38.0), yaw))
			_silo(gen, g, "Silo", L.call(24.0, -47.0), 3.2, 13.0, "silo", "metal_roof_grey")
			car_on_pad(gen, g, "truck", L.call(-2.0, -15.0), yaw + PI * 0.5)
			_hay_stack(gen, g, L.call(20.0, -27.0), yaw, 6, fi)
			ctx.place(g, K + "city-kit-industrial/detail-tank.glb", Vector3(L.call(-5.0, -31.0).x, gen.height(L.call(-5.0, -31.0).x, L.call(-5.0, -31.0).y), L.call(-5.0, -31.0).y), yaw,
				{"h": 1.8, "col": "box", "occ": "prop", "name": "FuelTank"})
			trees = [[-27.0, -27.0], [-22.0, -29.0], [-17.0, -31.0], [-26.0, -6.0]]
		1:   # Hollow Creek: big barn side-on to the yard, machine shed, house set back with shade trees, grain bins
			gen.pad(g, "Yard", L.call(0.0, -14.0), Vector2(30.0, 20.0), yaw, "gravel", true)
			ctx.occ_add(L.call(0.0, -14.0), Vector2(15.0, 10.0), yaw, "pad")
			gen.building(g, Plans.barn("Barn", L.call(-23.0, -22.0), yaw + PI * 0.5, 16.0, 26.0, "boards_red", "metal_roof_red", false))
			gen.building(g, Plans.machine_shed("MachineShed", L.call(20.0, -12.0), yaw - PI * 0.5))
			gen.building(g, Plans.farmhouse("Farmhouse", L.call(10.0, -47.0), yaw, siding))
			_silo(gen, g, "GrainBin_0", L.call(-30.0, -50.0), 3.0, 7.0, "corrugated", "metal_roof_grey")
			_silo(gen, g, "GrainBin_1", L.call(-22.0, -53.0), 3.0, 7.0, "corrugated", "metal_roof_grey")
			car_on_pad(gen, g, "truck", L.call(-2.0, -42.0), yaw + PI * 0.5)
			gen.car("tractor-shovel", L.call(2.0, -22.0), yaw + PI * 0.5, ["pad"])
			_hay_stack(gen, g, L.call(-14.0, -38.0), yaw + PI * 0.5, 6, fi)
			trees = [[22.0, -40.0], [24.0, -52.0], [-2.0, -55.0], [14.0, -57.0], [26.0, -46.0]]
		2:   # Johnson Dairy: house side-on to the lane, long white dairy barn, twin tall silos, hay
			gen.pad(g, "Yard", L.call(-4.0, -16.0), Vector2(24.0, 16.0), yaw, "gravel", true)
			ctx.occ_add(L.call(-4.0, -16.0), Vector2(12.0, 8.0), yaw, "pad")
			gen.building(g, Plans.mirror_x(Plans.farmhouse("Farmhouse", L.call(19.0, -14.0), yaw - PI * 0.5, siding)))
			gen.building(g, Plans.barn("DairyBarn", L.call(-12.0, -40.0), yaw, 12.0, 30.0, "boards_white", "metal_roof_green", false))
			_silo(gen, g, "Silo_0", L.call(-24.0, -24.0), 2.6, 15.0, "silo", "metal_roof_grey")
			_silo(gen, g, "Silo_1", L.call(-24.0, -31.0), 2.6, 15.0, "silo", "metal_roof_grey")
			car_on_pad(gen, g, "truck", L.call(8.0, -24.0), yaw)
			gen.car("van", L.call(4.0, -9.0), yaw + PI * 0.5, ["pad"])
			_hay_stack(gen, g, L.call(2.0, -36.0), yaw, 9, fi)
			trees = [[26.0, -26.0], [28.0, -4.0], [12.0, -30.0]]
		4:   # Bauer Orchard: house and white barn by the gate, apple orchard rows behind, fruit stand by the road
			gen.pad(g, "Yard", L.call(2.0, -14.0), Vector2(22.0, 14.0), yaw, "gravel", true)
			ctx.occ_add(L.call(2.0, -14.0), Vector2(11.0, 7.0), yaw, "pad")
			gen.building(g, Plans.farmhouse("Farmhouse", L.call(-18.0, -11.0), yaw, siding))
			gen.building(g, Plans.barn("Barn", L.call(20.0, -22.0), yaw - PI * 0.5, 12.0, 16.0, "boards_white", "metal_roof_red", false))
			car_on_pad(gen, g, "truck", L.call(4.0, -9.0), yaw + PI * 0.5)
			_hay_stack(gen, g, L.call(-6.0, -24.0), yaw, 3, fi)
			for row in 4:
				for col in 8:
					var op: Vector2 = L.call(-26.0 + float(col) * 7.0 + (3.5 if row % 2 == 1 else 0.0), -34.0 - float(row) * 7.0)
					tree(gen, ctx.roots["Forest"], op, "CommonTree_%d" % [1 + (row * 8 + col) % 5], 4.2, float(row * 8 + col), "tree", 1.2)
			trees = [[-28.0, -4.0], [-26.0, -20.0]]
		_:   # Cedar Ridge: small homestead, house with porch, little grey barn, chicken coop, pasture
			gen.pad(g, "Yard", L.call(4.0, -12.0), Vector2(18.0, 12.0), yaw, "gravel", true)
			ctx.occ_add(L.call(4.0, -12.0), Vector2(9.0, 6.0), yaw, "pad")
			gen.building(g, Plans.farmhouse("Farmhouse", L.call(-11.0, -12.0), yaw, siding))
			gen.building(g, Plans.barn("Barn", L.call(14.0, -30.0), yaw - PI * 0.5, 10.0, 14.0, "boards_grey", "metal_roof_green", false))
			var coop = Kit.Acc.new()
			var cp: Vector2 = L.call(-6.0, -34.0)
			var cb := Basis(Vector3.UP, yaw)
			var cy: float = gen.height(cp.x, cp.y)
			coop.box("boards_red", Vector3(cp.x, cy + 0.9, cp.y), Vector3(3.0, 1.6, 2.2), cb)
			coop.box("metal_roof_grey", Vector3(cp.x, cy + 1.8, cp.y), Vector3(3.4, 0.12, 2.6), cb)
			var cn := node(g, "ChickenCoop")
			ctx.mesh_node(cn, "Mesh", coop, 160.0)
			ctx.collision_body(cn, "Collision", [[Vector3(cp.x, cy + 0.95, cp.y), Vector3(3.0, 1.9, 2.2), cb]])
			ctx.occ_add(cp, Vector2(1.8, 1.4), yaw, "prop")
			car_on_pad(gen, g, "truck", L.call(2.0, -10.0), yaw + PI * 0.5)
			_hay_stack(gen, g, L.call(-20.0, -30.0), yaw, 3, fi)
			trees = [[-22.0, -4.0], [-24.0, -20.0], [20.0, -6.0], [-14.0, -40.0], [6.0, -42.0]]
	# rail-fenced farmyard with a gate on the lane
	var facc = Kit.Acc.new()
	var cols: Array = []
	var u0: float = ext.position.x
	var u1: float = ext.end.x
	var v1: float = ext.position.y
	rail_fence(gen, facc, cols, L.call(u0, 1.0), L.call(-3.0, 1.0))
	rail_fence(gen, facc, cols, L.call(3.0, 1.0), L.call(u1, 1.0))
	rail_fence(gen, facc, cols, L.call(u0, 1.0), L.call(u0, v1))
	rail_fence(gen, facc, cols, L.call(u1, 1.0), L.call(u1, v1))
	rail_fence(gen, facc, cols, L.call(u0, v1), L.call(-6.0, v1))
	rail_fence(gen, facc, cols, L.call(6.0, v1), L.call(u1, v1))
	var fn := node(g, "Fence")
	ctx.mesh_node(fn, "Mesh", facc, 200.0)
	ctx.collision_body(fn, "Collision", cols)
	ctx.occ_add(c, ext.size * 0.5, yaw, "farmyard")
	gen.site_h = NAN
	var k := 0
	for t in trees:
		var tp: Vector2 = L.call(float(t[0]), float(t[1]))
		tree(gen, ctx.roots["Forest"], tp, TREES[(fi * 3 + k) % TREES.size()] if k % 3 != 2 else WILLOWS[(fi + k) % WILLOWS.size()], 8.0 + float(k % 3), float(k), "tree", 1.6)
		k += 1


## Fields over the farmland: each region is cut into strips and plots of random size (not a grid), some left as
## meadow, crops and row directions picked per field, a few windbreak tree lines along field edges.
static func _fields(gen) -> void:
	var ctx = gen.ctx
	var parent: Node3D = ctx.roots["Fields"]
	var crops := ["wheat", "corn", "plowed", "pasture", "wheat", "corn", "pasture", "wheat"]
	# farmland between the ring road (+ 8 m) and the wall (- 4 m), split by the two country roads (+- 7 m)
	var ri: float = gen.RING + 8.0
	var ro: float = gen.WALL - 4.0
	var regions := [Rect2(-ro, -ro, ro - 7.0, ro - ri), Rect2(7, -ro, ro - 7.0, ro - ri), Rect2(-ro, ri, ro - 7.0, ro - ri), Rect2(7, ri, ro - 7.0, ro - ri),
		Rect2(-ro, -ri, ro - ri, ri - 7.0), Rect2(-ro, 7, ro - ri, ri - 7.0), Rect2(ri, -ri, ro - ri, ri - 7.0), Rect2(ri, 7, ro - ri, ri - 7.0)]
	var r := RandomNumberGenerator.new()
	r.seed = 4711
	var fi := 0
	for reg in regions:
		var rr: Rect2 = reg
		var along_x: bool = rr.size.x >= rr.size.y
		var L: float = rr.size.x if along_x else rr.size.y
		var W: float = rr.size.y if along_x else rr.size.x
		var a := 0.0
		while a < L - 20.0:
			var sw: float = minf(r.randf_range(44.0, 92.0), L - a)
			if L - a - sw < 22.0:
				sw = L - a
			var b := 0.0
			while b < W - 18.0:
				var sd: float = minf(r.randf_range(36.0, 72.0), W - b)
				if W - b - sd < 20.0:
					sd = W - b
				var cell: Rect2 = Rect2(rr.position.x + a, rr.position.y + b, sw, sd) if along_x else Rect2(rr.position.x + b, rr.position.y + a, sd, sw)
				b += sd
				var f := cell.grow(-r.randf_range(2.5, 4.5))
				if f.size.x < 22.0 or f.size.y < 18.0:
					continue
				if r.randf() < 0.08:
					continue   # meadow / fallow
				var f2 := _fit_field(gen, f)
				if gen.terrain.solved:
					var f3: Rect2 = _off_banks(gen, f2)
					if f3.size.x >= 22.0 and f3.size.y >= 18.0:
						if f3 != f2:
							ctx.stats["field_off_banks"] = int(ctx.stats.get("field_off_banks", 0)) + 1
						f2 = f3
				if f2.size.x < 22.0 or f2.size.y < 18.0:
					ctx.stats["field_unfit"] = int(ctx.stats.get("field_unfit", 0)) + 1
					continue
				var crop: String = crops[r.randi() % crops.size()]
				_field(gen, parent, f2, crop, fi, r.randf() < 0.5)
				ctx.occ_add(f2.get_center(), f2.size * 0.5, 0.0, "field")
				fi += 1
				# windbreak: a row of pines along one long edge of some fields
				if r.randf() < 0.22:
					var e := f2.grow(3.0)
					var horiz: bool = f2.size.x >= f2.size.y
					var n: int = int((f2.size.x if horiz else f2.size.y) / 7.0)
					var zz: float = e.position.y if r.randf() < 0.5 else e.end.y
					var xx: float = e.position.x if r.randf() < 0.5 else e.end.x
					for k in n:
						var t: float = (float(k) + 0.5) / float(n)
						var tp := Vector2(lerpf(e.position.x, e.end.x, t), zz) if horiz else Vector2(xx, lerpf(e.position.y, e.end.y, t))
						if gen.road_edge_dist(tp.x, tp.y) > 4.0:
							tree(gen, ctx.roots["Forest"], tp, PINES[(fi + k) % PINES.size()], r.randf_range(8.0, 11.0), r.randf() * TAU, "tree", 1.4)
			a += sw
	ctx.stats["fields"] = fi


## Moves each side of a field in (<= 12 m, 1 m steps) while it runs over a steep bank (> ~15 deg: a road cut / fill,
## a creek bank): crops and their fence stay on the field, the graded bank stays bare beside the road.
static func _off_banks(gen, f: Rect2) -> Rect2:
	var lo: Vector2 = f.position
	var hi: Vector2 = f.end
	for side in 4:
		for _step in 12:
			var steep := false
			var a: Vector2 = Vector2(lo.x, lo.y) if side != 3 else Vector2(hi.x, lo.y)
			var b: Vector2 = Vector2(hi.x, lo.y)
			if side == 1:
				a = Vector2(lo.x, hi.y)
				b = Vector2(hi.x, hi.y)
			elif side == 2:
				b = Vector2(lo.x, hi.y)
			elif side == 3:
				b = Vector2(hi.x, hi.y)
			var n: int = maxi(2, int(a.distance_to(b) / 3.0))
			for i in n + 1:
				var q: Vector2 = a.lerp(b, float(i) / float(n))
				# the fence stands 1.2 m outside the crop: check there too
				for o in [0.0, 1.2]:
					var qo: Vector2 = q + [Vector2(0, -o), Vector2(0, o), Vector2(-o, 0), Vector2(o, 0)][side]
					if 1.0 - (gen.terrain.normal(qo.x, qo.y) as Vector3).y > 0.034:
						steep = true
			if not steep:
				break
			if side == 0:
				lo.y += 1.0
			elif side == 1:
				hi.y -= 1.0
			elif side == 2:
				lo.x += 1.0
			else:
				hi.x -= 1.0
	return Rect2(lo, hi - lo)


## Trims a candidate field away from woods, farmyards, lanes and buildings (keeps the biggest piece on the far side of
## each obstacle, a few rounds) and returns it, or an empty rect when too little is left.
static func _fit_field(gen, f: Rect2) -> Rect2:
	var lim: float = gen.WALL - 9.0
	var tr := f.intersection(Rect2(-lim, -lim, lim * 2.0, lim * 2.0))
	var ign := ["z", "canopy", "tree", "bush"]
	for _k in 6:
		if tr.size.x < 22.0 or tr.size.y < 18.0:
			return Rect2()
		var block := Rect2()
		for w in WOODS:
			if (w as Rect2).grow(4.0).intersects(tr):
				block = (w as Rect2).grow(4.0)
				break
		if block.size == Vector2.ZERO:
			var probe := {"c": tr.get_center(), "half": tr.size * 0.5 + Vector2(3, 3), "yaw": 0.0, "tag": "field"}
			var o: Dictionary = gen.ctx.occ_hit_entry(probe, ign)
			if o.is_empty():
				if gen.road_edge_dist(tr.get_center().x, tr.get_center().y) > minf(tr.size.x, tr.size.y) * 0.5 + 3.0:
					return tr
				return Rect2()
			block = gen.ctx.occ_bounds(o).grow(3.2)
		# the four pieces of tr outside `block`; keep the largest
		var pieces := [Rect2(tr.position, Vector2(block.position.x - tr.position.x, tr.size.y)),
			Rect2(Vector2(block.end.x, tr.position.y), Vector2(tr.end.x - block.end.x, tr.size.y)),
			Rect2(tr.position, Vector2(tr.size.x, block.position.y - tr.position.y)),
			Rect2(Vector2(tr.position.x, block.end.y), Vector2(tr.size.x, tr.end.y - block.end.y))]
		var best := Rect2()
		for pc in pieces:
			var pr: Rect2 = pc
			if pr.size.x > 0.0 and pr.size.y > 0.0 and pr.get_area() > best.get_area():
				best = pr
		tr = best
	return Rect2()


## Plowed furrows: low ridges (16 cm) following the ground, with their ends closed by a sloped cap so the field end
## is a neat bevel instead of open triangles.
static func _plowed_rows(gen, acc, f: Rect2, along_x: bool) -> void:
	var spacing := 0.8
	var hgt := 0.16
	var halfw := 0.3
	var across: float = f.size.y if along_x else f.size.x
	var rows: int = int(floor((across - 1.0) / spacing))
	var length: float = f.size.x if along_x else f.size.y
	var segs: int = maxi(1, int(ceil(length / 3.0)))
	for k in rows:
		var t: float = 0.5 + spacing * (k + 0.5)
		for sgi in segs:
			var a: float = 0.6 + (length - 1.2) * float(sgi) / segs
			var b: float = 0.6 + (length - 1.2) * float(sgi + 1) / segs
			var pa: Vector2
			var pb: Vector2
			var side: Vector2
			if along_x:
				pa = Vector2(f.position.x + a, f.position.y + t)
				pb = Vector2(f.position.x + b, f.position.y + t)
				side = Vector2(0, halfw)
			else:
				pa = Vector2(f.position.x + t, f.position.y + a)
				pb = Vector2(f.position.x + t, f.position.y + b)
				side = Vector2(halfw, 0)
			var ya: float = gen.height(pa.x, pa.y) + 0.04
			var yb: float = gen.height(pb.x, pb.y) + 0.04
			var la := Vector3(pa.x - side.x, ya, pa.y - side.y)
			var ra := Vector3(pa.x + side.x, ya, pa.y + side.y)
			var lb := Vector3(pb.x - side.x, yb, pb.y - side.y)
			var rb := Vector3(pb.x + side.x, yb, pb.y + side.y)
			var ta := Vector3(pa.x, ya + hgt, pa.y)
			var tb := Vector3(pb.x, yb + hgt, pb.y)
			if along_x:
				acc.quad("dirt", [ra, rb, tb, ta])
				acc.quad("dirt", [lb, la, ta, tb])
			else:
				acc.quad("dirt", [la, lb, tb, ta])
				acc.quad("dirt", [rb, ra, ta, tb])
			# end caps: the ridge tapers into the soil over 0.5 m (both windings: tiny, and always facing out)
			var dl := Vector3(pb.x - pa.x, 0, pb.y - pa.y).normalized()
			if sgi == 0:
				var ea := Vector3(pa.x, ya, pa.y) - dl * 0.5
				ea.y = gen.height(ea.x, ea.z) + 0.04
				for tri in [[ea, ta, la], [ea, la, ta], [ea, ra, ta], [ea, ta, ra]]:
					if ((tri[1] as Vector3) - (tri[0] as Vector3)).cross((tri[2] as Vector3) - (tri[0] as Vector3)).y > 0.0:
						acc.tri("dirt", tri[0], tri[1], tri[2])
			if sgi == segs - 1:
				var eb := Vector3(pb.x, yb, pb.y) + dl * 0.5
				eb.y = gen.height(eb.x, eb.z) + 0.04
				for tri in [[eb, tb, lb], [eb, lb, tb], [eb, rb, tb], [eb, tb, rb]]:
					if ((tri[1] as Vector3) - (tri[0] as Vector3)).cross((tri[2] as Vector3) - (tri[0] as Vector3)).y > 0.0:
						acc.tri("dirt", tri[0], tri[1], tri[2])


const WHEAT_CANOPY := 0.55        # canopy surface over the soil (the stalk cards' ears stand 0.5 .. 0.92 m)
const WHEAT_FIN_H := 0.95
const WHEAT_ROW := 0.55            # spacing of the crossed stalk-card rows
const WHEAT_FINS_RANGE := 85.0     # inner rows drawn within this distance (the canopy carries the look beyond)


## Crossed rows of vertical stalk cards over the field (rows along x and along z every WHEAT_ROW), each row split into
## <= 2 m pieces that follow the ground. The four outermost rows go to `edge_acc` (the always-drawn crop mesh: a clean,
## straight field edge of stalks); the rest to `inner_acc` (a distance-limited mesh).
static func _wheat_fins(gen, edge_acc, inner_acc, r: Rect2, fi: int) -> void:
	var rr := RandomNumberGenerator.new()
	rr.seed = 9000 + fi
	for along_x in [true, false]:
		var across0: float = r.position.y if along_x else r.position.x
		var across1: float = r.end.y if along_x else r.end.x
		var a0: float = r.position.x if along_x else r.position.y
		var a1: float = r.end.x if along_x else r.end.y
		var nrows: int = maxi(1, int(round((across1 - across0) / WHEAT_ROW)))
		for k in nrows + 1:
			var c: float = lerpf(across0, across1, float(k) / float(nrows))
			var edge: bool = k == 0 or k == nrows
			var acc = edge_acc if edge else inner_acc
			var uoff: float = rr.randf() * 7.0
			var segs: int = maxi(1, int(ceil((a1 - a0) / 2.0)))
			for sgi in segs:
				var s0: float = lerpf(a0, a1, float(sgi) / float(segs))
				var s1: float = lerpf(a0, a1, float(sgi + 1) / float(segs))
				var p0 := Vector2(s0, c) if along_x else Vector2(c, s0)
				var p1 := Vector2(s1, c) if along_x else Vector2(c, s1)
				var g0: float = gen.height(p0.x, p0.y) - 0.04
				var g1: float = gen.height(p1.x, p1.y) - 0.04
				var q := [Vector3(p0.x, g0, p0.y), Vector3(p1.x, g1, p1.y), Vector3(p1.x, g1 + WHEAT_FIN_H, p1.y), Vector3(p0.x, g0 + WHEAT_FIN_H, p0.y)]
				var uv := [Vector2(s0 + uoff, 1.0), Vector2(s1 + uoff, 1.0), Vector2(s1 + uoff, 0.0), Vector2(s0 + uoff, 0.0)]
				acc.quad("wheat_fin", q, uv)


static func _field(gen, parent: Node3D, f: Rect2, crop: String, fi: int, rows_x: bool = true) -> void:
	var ctx = gen.ctx
	var n := node(parent, "Field_%d_%s" % [fi, crop])
	var acc = Kit.Acc.new()
	var base_mat := "plowed" if crop != "pasture" else "grass"
	# the field follows the rolling ground: its soil layer is the terrain's own triangles lifted 4 cm
	gen.terrain.drape(acc, base_mat, gen._rect_poly(f), 0.04)
	if crop == "plowed":
		_plowed_rows(gen, acc, f, rows_x)
	elif crop != "pasture":
		# standing crop: one continuous canopy draped over the field at crop height and a straight vertical edge
		# all round (no row ridges whose triangular ends read as a sawtooth at the field ends); corn also gets
		# its rows as thin double-sided walls, so walking in you see rows, from outside a clean wall of plants
		var hgt: float = {"wheat": 0.75, "corn": 1.9}[crop]
		var inner: Rect2 = f.grow(-0.5)
		if crop == "wheat":
			# wheat: a lower canopy (the bulk of the crop seen from afar) under rows of alpha-cut stalk cards with
			# ears that sway; the outer rows (the field edge) are always drawn, the inner rows near the viewer only
			gen.terrain.drape(acc, crop, gen._rect_poly(inner.grow(-0.3)), WHEAT_CANOPY)
			var sacc = Kit.Acc.new()
			_wheat_fins(gen, acc, sacc, inner, fi)
			if not ctx.planning:
				var smi: MeshInstance3D = ctx.mesh_node(n, "Stalks", sacc, WHEAT_FINS_RANGE)
				if smi != null:
					smi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
					smi.visibility_range_end_margin = 12.0
					smi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		else:
			gen.terrain.drape(acc, crop, gen._rect_poly(inner), 0.04 + hgt)
			var cs4 := [inner.position, Vector2(inner.end.x, inner.position.y), inner.end, Vector2(inner.position.x, inner.end.y)]
			var cen4: Vector2 = inner.get_center()
			for k4 in 4:
				var e0: Vector2 = cs4[k4]
				var e1: Vector2 = cs4[(k4 + 1) % 4]
				var mid4: Vector2 = (e0 + e1) * 0.5
				gen.terrain.drape_wall(acc, crop + "_edge", e0, e1, 0.02, 0.04 + hgt, (mid4 - cen4).normalized())
		if crop == "corn":
			var across: float = inner.size.y if rows_x else inner.size.x
			var rows: int = int(floor(across / 1.0))
			for k in range(1, rows):
				var t: float = across * float(k) / float(rows)
				var r0: Vector2 = Vector2(inner.position.x, inner.position.y + t) if rows_x else Vector2(inner.position.x + t, inner.position.y)
				var r1: Vector2 = Vector2(inner.end.x, inner.position.y + t) if rows_x else Vector2(inner.position.x + t, inner.end.y)
				var nrm4 := Vector2(0, 1) if rows_x else Vector2(1, 0)
				gen.terrain.drape_wall(acc, "corn_row", r0, r1, 0.02, 0.04 + hgt - 0.05, nrm4)   # two-sided material
	var mi: MeshInstance3D = ctx.mesh_node(n, "Crop", acc, 0.0)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if crop != "corn" else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	var col: Color = {"wheat": Color(0.78, 0.68, 0.38), "corn": Color(0.36, 0.52, 0.22), "plowed": Color(0.45, 0.35, 0.25), "pasture": Color(0.42, 0.56, 0.27)}[crop]
	ctx.paint_rect(f.get_center(), f.size, 0.0, col)
	# fence around the field with a 5 m gate in the middle of the side nearest a road
	var facc = Kit.Acc.new()
	var cols: Array = []
	var e := f.grow(1.2)
	var corners := [e.position, Vector2(e.end.x, e.position.y), e.end, Vector2(e.position.x, e.end.y)]
	var c := e.get_center()
	var gate_side := 0
	var best := INF
	for s in 4:
		var mid: Vector2 = (corners[s] + corners[(s + 1) % 4]) * 0.5
		var dd: float = gen.road_edge_dist(mid.x, mid.y)
		if dd < best:
			best = dd
			gate_side = s
	for s in 4:
		var a2: Vector2 = corners[s]
		var b2: Vector2 = corners[(s + 1) % 4]
		if s == gate_side:
			var mid2 := (a2 + b2) * 0.5
			var dir := (b2 - a2).normalized()
			rail_fence(gen, facc, cols, a2, mid2 - dir * 2.5)
			rail_fence(gen, facc, cols, mid2 + dir * 2.5, b2)
		else:
			rail_fence(gen, facc, cols, a2, b2)
	var _c := c
	ctx.mesh_node(n, "Fence", facc, 220.0)
	ctx.collision_body(n, "Collision", cols)
	# pasture: round bales lying in the grass
	if crop == "pasture":
		var r := RandomNumberGenerator.new()
		r.seed = fi
		for i in 6:
			var p := Vector2(r.randf_range(f.position.x + 4.0, f.end.x - 4.0), r.randf_range(f.position.y + 4.0, f.end.y - 4.0))
			ctx.place(n, K + "graveyard/hay-bale.glb", Vector3(p.x, gen.height(p.x, p.y), p.y), r.randf() * TAU,
				{"h": 1.4, "col": "box", "occ": "prop", "name": "Bale_%d" % i, "vis": 220.0})


# ------------------------------------------------------------------ woods

static func woods(gen) -> void:
	var ctx = gen.ctx
	var forest: Node3D = ctx.roots["Forest"]
	var r := RandomNumberGenerator.new()
	r.seed = 5150
	var mask := FastNoiseLite.new()
	mask.seed = 9091
	mask.frequency = 0.035
	var bi := 0
	for w in WOODS:
		var rr: Rect2 = w
		var pts: Array = []
		var tries := 0
		var target: int = int(rr.get_area() / 80.0)
		var ctr := rr.get_center()
		while pts.size() < target and tries < target * 14:
			tries += 1
			var p := Vector2(r.randf_range(rr.position.x + 2.0, rr.end.x - 2.0), r.randf_range(rr.position.y + 2.0, rr.end.y - 2.0))
			# ragged edge: density falls off toward the rect border and follows a noise mask
			var edge: float = minf(minf(p.x - rr.position.x, rr.end.x - p.x), minf(p.y - rr.position.y, rr.end.y - p.y))
			var keep: float = mask.get_noise_2d(p.x, p.y) * 0.6 + clampf(edge / 14.0, 0.0, 1.0) - 0.35
			if keep < r.randf() * 0.6:
				continue
			var ok := true
			for q in pts:
				if (q as Vector2).distance_to(p) < 5.5:
					ok = false
					break
			if not ok or gen.road_edge_dist(p.x, p.y) < 4.0:
				continue
			pts.append(p)
			var model: String = WOOD_TREES[r.randi() % WOOD_TREES.size()]
			if p.distance_to(ctr) < 25.0 and r.randf() < 0.4:
				model = PINES[r.randi() % PINES.size()]
			if tree(gen, forest, p, model, r.randf_range(7.5, 12.0), r.randf() * TAU, "tree", 1.6) == null:
				pts.pop_back()
		for k in int(pts.size() / 3):
			var bp: Vector2 = (pts[r.randi() % pts.size()] as Vector2) + Vector2(r.randf_range(-3, 3), r.randf_range(-3, 3))
			if gen.road_edge_dist(bp.x, bp.y) > 2.0:
				bush(gen, forest, bp, bi)
				bi += 1
	# scattered hedgerow trees along the country roads (irregular gaps and set-backs, mixed species)
	for s in [-1.0, 1.0]:
		for side in [-1.0, 1.0]:
			for axis in [0, 1]:
				var d: float = gen.RING + 14.0 + r.randf() * 20.0
				while d < gen.WALL - 10.0:
					var off: float = r.randf_range(7.6, 9.6)
					var p2 := Vector2(side * off, s * d) if axis == 0 else Vector2(s * d, side * off)
					var model2: String = TREES[r.randi() % TREES.size()] if r.randf() < 0.7 else PINES[r.randi() % PINES.size()]
					tree(gen, forest, p2, model2, r.randf_range(7.5, 10.5), r.randf() * TAU, "tree", 1.6)
					if r.randf() < 0.35:
						tree(gen, forest, p2 + Vector2(r.randf_range(-4, 4), r.randf_range(-4, 4)), TREES[r.randi() % TREES.size()], r.randf_range(6.0, 8.0), r.randf() * TAU, "tree", 1.4)
					d += r.randf_range(18.0, 55.0)


# ------------------------------------------------------------------ city site work

static func graveyard(gen, g: Node3D, r: Rect2) -> void:
	var ctx = gen.ctx
	var gy := node(g, "Graveyard")
	var stones := ["gravestone-cross", "gravestone-round", "gravestone-bevel", "gravestone-wide", "gravestone-roof", "gravestone-cross-large"]
	var i := 0
	var rows: int = int(floor((r.size.y - 4.0) / 2.6))
	var per: int = int(floor((r.size.x - 6.0) / 1.9))
	for rj in rows:
		for ci in per:
			if ci == per / 2 or ci == per / 2 - 1:
				continue   # centre path
			var p := Vector2(r.position.x + 3.0 + ci * 1.9 + 0.95, r.position.y + 2.5 + rj * 2.6)
			var m: String = stones[(rj * 5 + ci * 3) % stones.size()]
			ctx.place(gy, K + "graveyard/" + m + ".glb", Vector3(p.x, 0.0, p.y), PI if (rj % 2) == 0 else PI,
				{"h": 0.95 if m != "gravestone-cross-large" else 1.5, "col": "box", "occ": "prop", "name": "Grave_%d" % i, "vis": 120.0})
			i += 1
	# iron fence around it (1 m segments as one merged mesh), gate gap at the north side towards the church path
	var acc = Kit.Acc.new()
	var cols: Array = []
	var pts := [r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y)]
	for s in 4:
		var a: Vector2 = pts[s]
		var b: Vector2 = pts[(s + 1) % 4]
		var segs: Array = [[a, b]]
		if s == 0:
			var mid := (a + b) * 0.5
			segs = [[a, mid - Vector2(1.6, 0)], [mid + Vector2(1.6, 0), b]]
		for sg in segs:
			var p0: Vector2 = sg[0]
			var p1: Vector2 = sg[1]
			var length := p0.distance_to(p1)
			var dir := (p1 - p0) / length
			var basis := Basis(Vector3.UP, atan2(dir.x, dir.y))
			var c := (p0 + p1) * 0.5
			acc.box("metal_dark", Vector3(c.x, 1.25, c.y), Vector3(0.05, 0.05, length), basis)
			acc.box("metal_dark", Vector3(c.x, 0.25, c.y), Vector3(0.05, 0.05, length), basis)
			var n: int = int(length / 0.15)
			for k in n + 1:
				var q: Vector2 = p0 + dir * (length * float(k) / maxf(n, 1))
				acc.box("metal_dark", Vector3(q.x, 0.7, q.y), Vector3(0.025, 1.4, 0.025), basis)
			cols.append([Vector3(c.x, 0.75, c.y), Vector3(0.1, 1.5, length), basis])
	ctx.mesh_node(gy, "Fence", acc, 140.0)
	ctx.collision_body(gy, "Collision", cols)
	tree(gen, ctx.roots["Forest"], Vector2(r.end.x - 2.5, r.end.y - 2.5), "Willow_2", 9.0, 0.3)
	tree(gen, ctx.roots["Forest"], Vector2(r.position.x + 2.5, r.end.y - 2.5), "PineTree_4", 9.5, 1.3)


static func hedge_row(gen, g: Node3D, a: Vector2, b: Vector2, _k: int) -> void:
	var acc = Kit.Acc.new()
	var c := (a + b) * 0.5
	var length := a.distance_to(b)
	var dir := (b - a) / length
	acc.box("hedge", Vector3(c.x, 0.55, c.y), Vector3(0.9, 1.1, length), Basis(Vector3.UP, atan2(dir.x, dir.y)))
	var n := node(g, "Hedge")
	gen.ctx.mesh_node(n, "Mesh", acc, 180.0)
	gen.ctx.collision_body(n, "Collision", [[Vector3(c.x, 0.55, c.y), Vector3(0.9, 1.1, length), Basis(Vector3.UP, atan2(dir.x, dir.y))]])
	gen.ctx.occ_add(c, Vector2(length * 0.5, 0.6), atan2(dir.x, dir.y) - PI * 0.5, "hedge")


static func cart_corral(gen, g: Node3D, lotp: Node3D) -> void:
	for i in 3:
		var p: Vector3 = lotp.transform * Vector3(-14.0 + i * 0.7, 0.03, 8.4)
		gen.ctx.place(g, K + "mini-shop/shopping-cart.glb", p, PI * 0.5, {"h": 1.05, "col": "box", "occ": "prop", "name": "Cart_%d" % i, "vis": 90.0})


static func town_square(gen, L: Rect2) -> void:
	var ctx = gen.ctx
	var g: Node3D = gen.location("park", "Town Square", L.get_center(), 22.0)
	var c := L.get_center()
	gen.pad(g, "Plaza", c, Vector2(14.0, 14.0), 0.0, "sidewalk", false)
	gen.pad(g, "WalkNS", c, Vector2(3.0, L.size.y), 0.0, "sidewalk", false)
	gen.pad(g, "WalkEW", c, Vector2(L.size.x, 3.0), 0.0, "sidewalk", false)
	ctx.occ_add(c, Vector2(7, 7), 0.0, "pad")
	ctx.occ_add(c, Vector2(1.5, L.size.y * 0.5), 0.0, "pad")
	ctx.occ_add(c, Vector2(L.size.x * 0.5, 1.5), 0.0, "pad")
	# war memorial: stone plinth + obelisk
	var acc = Kit.Acc.new()
	acc.aabb("stone", Vector3(c.x - 1.6, 0.0, c.y - 1.6), Vector3(c.x + 1.6, 0.6, c.y + 1.6))
	acc.aabb("stone", Vector3(c.x - 1.1, 0.6, c.y - 1.1), Vector3(c.x + 1.1, 1.1, c.y + 1.1))
	var mem := node(g, "Memorial")
	ctx.mesh_node(mem, "Plinth", acc, 0.0)
	ctx.collision_body(mem, "Collision", [[Vector3(c.x, 0.55, c.y), Vector3(3.2, 1.1, 3.2), Basis.IDENTITY]])
	ctx.place(mem, K + "graveyard/pillar-obelisk.glb", Vector3(c.x, 1.1, c.y), 0.0, {"h": 4.5, "col": "box", "name": "Obelisk"})
	ctx.occ_add(c, Vector2(1.8, 1.8), 0.0, "prop")
	var i := 0
	for q in [Vector2(-1, -1), Vector2(1, -1), Vector2(-1, 1), Vector2(1, 1)]:
		# benches facing the memorial along the plaza edge, trees in each lawn quarter
		var b: Vector2 = c + Vector2(q.x * 5.0, q.y * 7.6)
		ctx.place(g, K + "graveyard/bench.glb", Vector3(b.x, 0.03, b.y), 0.0 if q.y < 0 else PI,
			{"h": 0.9, "col": "box", "occ": "prop", "name": "Bench_%d" % i})
		i += 1
		for k in 2:
			tree(gen, ctx.roots["Forest"], c + q * Vector2(11.0 + 6.0 * k, 12.0 - 2.0 * k), TREES[(i * 2 + k) % TREES.size()], 8.0, float(k))
		ctx.place(g, K + "graveyard/lightpost-single.glb", Vector3(c.x + q.x * 7.6, 0.03, c.y + q.y * 2.4), 0.0,
			{"h": 3.4, "col": "box", "col_size": Vector3(0.3, 3.4, 0.3), "occ": "prop", "name": "Lamp_%d" % i})


static func dumpsters(gen, g: Node3D, pts: Array) -> void:
	var i := 0
	for p in pts:
		var v: Vector2 = p
		gen.ctx.place(g, K + "city-kit-roads/dumpster.glb", Vector3(v.x, 0.03, v.y), 0.0, {"h": 1.4, "col": "box", "occ": "prop", "name": "Dumpster_%d" % i})
		i += 1


## Low brick wall around a car park, open on `open_side` with a `gap` m wide entrance in the middle.
static func low_wall(gen, g: Node3D, r: Rect2, open_side: String, gap: float) -> void:
	var acc = Kit.Acc.new()
	var cols: Array = []
	var segs: Array = []
	var x0 := r.position.x + 0.3
	var x1 := r.end.x - 0.3
	var z0 := r.position.y + 0.3
	var z1 := r.end.y - 0.3
	var cx := (x0 + x1) * 0.5
	segs.append([Vector2(x0, z0), Vector2(x0, z1)])
	segs.append([Vector2(x1, z0), Vector2(x1, z1)])
	if open_side == "s":
		segs.append([Vector2(x0, z1), Vector2(cx - gap * 0.5, z1)])
		segs.append([Vector2(cx + gap * 0.5, z1), Vector2(x1, z1)])
	for s in segs:
		var a: Vector2 = s[0]
		var b: Vector2 = s[1]
		var lo := Vector3(minf(a.x, b.x) - 0.15, 0.0, minf(a.y, b.y) - 0.15)
		var hi := Vector3(maxf(a.x, b.x) + 0.15, 1.0, maxf(a.y, b.y) + 0.15)
		acc.aabb("brick_brown", lo, hi)
		acc.aabb("concrete", lo + Vector3(-0.03, 1.0, -0.03), hi + Vector3(0.03, 0.08, 0.03))
		cols.append([(lo + hi) * 0.5, hi - lo, Basis.IDENTITY])
		gen.ctx.occ_add(Vector2((lo.x + hi.x) * 0.5, (lo.z + hi.z) * 0.5), Vector2((hi.x - lo.x) * 0.5, (hi.z - lo.z) * 0.5), 0.0, "wall")
	var n := node(g, "LowWall")
	gen.ctx.mesh_node(n, "Mesh", acc, 200.0)
	gen.ctx.collision_body(n, "Collision", cols)


## Downtown blocks: storefronts and office buildings built right up to the sidewalk along both long street fronts
## (enterable shops from w2_plans.shop + closed Kenney commercial buildings, one office tower on its corner), a
## parking court in the middle reached through a gap in a row. Rows: [kind, width, ...]:
##   ["shop", w, name, interiors kind, ext, sign, loot table, floor]   ["k", model, scale]   ["gap", w]
const DOWNTOWN := [
	{"name": "Elm Street Shops", "n": [["shop", 12.0, "Cafe", "diner", "brick_brown", "CORNER CAFE", "diner", "checker"], ["k", "building-e", 10.0], ["k", "building-a", 10.0]],
		"s": [["k", "building-skyscraper-a", 9.0], ["gap", 8.0], ["k", "building-k", 10.0]]},
	{"name": "Mill Street Shops", "n": [["k", "building-j", 10.0], ["shop", 11.0, "Books", "bookstore", "plaster_sand", "BOOKS & GIFTS", "office", "wood_floor"], ["k", "building-d", 10.0]],
		"s": [["k", "building-skyscraper-c", 9.0], ["shop", 13.0, "Bank", "bank_hall", "stone", "FIRST NATIONAL BANK", "office", "tiles_white"], ["gap", 8.0], ["k", "building-h", 10.0]]},
	{"name": "Second Street Shops", "n": [["shop", 11.0, "Liquor", "liquor_store", "brick_red", "LIQUOR & DELI", "grocery", "lino_beige"], ["k", "building-l", 10.0], ["gap", 6.0], ["k", "building-c", 10.0]],
		"s": [["k", "building-n", 9.0], ["shop", 12.0, "Laundromat", "laundry", "plaster_peach", "LAUNDROMAT", "residential", "lino_grey"]]},
	# outer city blocks (agent/bigmap)
	{"name": "Market Street Shops", "n": [["shop", 12.0, "Grill", "diner", "brick_red", "MARKET GRILL", "diner", "checker"], ["k", "building-g", 10.0], ["k", "building-b", 10.0]],
		"s": [["k", "building-skyscraper-b", 9.0], ["gap", 8.0], ["shop", 12.0, "Drugstore", "hospital_pharmacy", "plaster_white", "CITY DRUG", "pharmacy", "lino_mint"]]},
	{"name": "Union Street Shops", "n": [["k", "building-f", 10.0], ["shop", 11.0, "Hardware", "hardware_store", "brick_brown", "UNION HARDWARE", "hardware", "concrete_floor"], ["k", "building-i", 10.0]],
		"s": [["k", "building-skyscraper-e", 9.0], ["shop", 12.0, "News", "bookstore", "plaster_sand", "NEWS & BOOKS", "office", "wood_floor"], ["gap", 6.0], ["k", "building-d", 10.0]]},
	{"name": "Canal Street Shops", "n": [["shop", 11.0, "Liquor", "liquor_store", "brick_red", "CORNER LIQUOR", "grocery", "lino_beige"], ["k", "building-m", 10.0], ["gap", 6.0], ["k", "building-a", 10.0]],
		"s": [["k", "building-skyscraper-d", 9.0], ["shop", 13.0, "Bank", "bank_hall", "stone", "MERCHANTS BANK", "office", "tiles_white"], ["k", "building-h", 10.0]]},
	{"name": "Harbor Street Shops", "n": [["k", "building-c", 10.0], ["shop", 12.0, "Laundromat", "laundry", "plaster_peach", "WASH & DRY", "residential", "lino_grey"], ["k", "building-k", 10.0]],
		"s": [["shop", 12.0, "Cafe", "diner", "brick_brown", "HARBOR CAFE", "diner", "checker"], ["gap", 8.0], ["k", "building-skyscraper-c", 9.0]]},
]


static func downtown_block(gen, L: Rect2, variant: int) -> void:
	var ctx = gen.ctx
	var spec: Dictionary = DOWNTOWN[variant]
	var g: Node3D = gen.location("shops", str(spec["name"]), L.get_center(), 24.0)
	gen.plaza(g, L)
	var closed := node(ctx.roots["Buildings"], "Downtown_%d" % variant)
	var depth := {"n": 0.0, "s": 0.0}
	for row in ["n", "s"]:
		var x: float = L.position.x
		var yaw: float = PI if row == "n" else 0.0
		for it in spec[row]:
			var kind: String = it[0]
			if kind == "gap":
				x += float(it[1])
				continue
			if kind == "shop":
				var w: float = it[1]
				var d := 13.0
				var z: float = L.position.y + d * 0.5 if row == "n" else L.end.y - d * 0.5
				gen.building(g, Plans.shop(str(it[2]), "shops", Vector2(x + w * 0.5, z), yaw, w, d, str(it[3]), str(it[4]), str(it[5]), str(it[6]), str(it[7])))
				depth[row] = maxf(depth[row], d)
				x += w
				continue
			# closed Kenney building (model front +Z), uniform scale so storeys match across the kit
			var model: String = K + "city-kit-commercial/" + str(it[1]) + ".glb"
			var bb: AABB = ctx.model_bounds(model)
			var s: float = it[2]
			var sz := bb.size * s
			var zc: float = L.position.y + sz.z * 0.5 if row == "n" else L.end.y - sz.z * 0.5
			var wn: Node3D = ctx.place(closed, model, Vector3(x + sz.x * 0.5, 0.0, zc), yaw, {"s": s, "col": "box", "occ": "building",
				"name": str(it[1]).capitalize().replace(" ", "")})
			if wn != null:
				wn.set_meta("closed", true)
				ctx.footprints.append([x + sz.x * 0.5, zc, sz.x, sz.z, yaw, "tower", sz.y])
				ctx.paint_rect(Vector2(x + sz.x * 0.5, zc), Vector2(sz.x, sz.z), yaw, Color(0.6, 0.6, 0.64))
				ctx.stats["closed_buildings"] = int(ctx.stats.get("closed_buildings", 0)) + 1
			depth[row] = maxf(depth[row], sz.z)
			x += sz.x
	# parking court between the rows (open to the side streets and through the row gaps)
	var z0: float = L.position.y + float(depth["n"]) + 0.6
	var z1: float = L.end.y - float(depth["s"]) - 0.6
	if z1 - z0 >= 8.0:
		var cc := Vector2(L.get_center().x, (z0 + z1) * 0.5)
		var lotp: Node3D = gen.pad(g, "Parking", cc, Vector2(L.size.x, z1 - z0), 0.0, "asphalt")
		ctx.occ_add(cc, Vector2(L.size.x * 0.5, (z1 - z0) * 0.5), 0.0, "pad")
		if z1 - z0 >= 11.0:
			var bb2: Array = gen.bays(lotp, -16.2, -(z1 - z0) * 0.5 + 2.9, 12, PI)
			var kinds := ["sedan", "suv", "hatchback-sports", "van"]
			var placed := 0
			for k in 12:
				var bi: int = (variant * 5 + k * 5 + 1) % 12
				if gen.car(kinds[(variant + placed) % kinds.size()], bb2[bi][0], bb2[bi][1] + PI, ["pad"]):
					placed += 1
					if placed >= 3:
						break
		dumpsters(gen, g, [Vector2(L.end.x - 3.0, z0 + 1.2)])


static func gas_forecourt(gen, g: Node3D, L: Rect2, brand: String = "QUIK GAS") -> void:
	var ctx = gen.ctx
	var c := Vector2(L.get_center().x, L.position.y + 13.0)
	gen.pad(g, "Forecourt", Vector2(L.get_center().x, L.position.y + 14.5), Vector2(L.size.x - 1.0, 29.0), 0.0, "asphalt")
	ctx.occ_add(Vector2(L.get_center().x, L.position.y + 14.5), Vector2(L.size.x * 0.5, 14.5), 0.0, "pad")
	# canopy on 6 columns over 3 pump islands
	var acc = Kit.Acc.new()
	var cols: Array = []
	var cw := 24.0
	var cd := 11.0
	acc.aabb("plaster_white", Vector3(c.x - cw * 0.5, 5.0, c.y - cd * 0.5), Vector3(c.x + cw * 0.5, 5.9, c.y + cd * 0.5))
	acc.aabb("sign_red", Vector3(c.x - cw * 0.5 - 0.02, 5.25, c.y - cd * 0.5 - 0.02), Vector3(c.x + cw * 0.5 + 0.02, 5.6, c.y + cd * 0.5 + 0.02))
	cols.append([Vector3(c.x, 5.45, c.y), Vector3(cw, 0.9, cd), Basis.IDENTITY])
	for k in 3:
		var px: float = c.x - 8.0 + 8.0 * k
		acc.aabb("concrete", Vector3(px - 0.8, 0.0, c.y - 3.2), Vector3(px + 0.8, 0.2, c.y + 3.2))
		acc.aabb("metal_light", Vector3(px - 0.25, 0.0, c.y - 3.0), Vector3(px + 0.25, 5.0, c.y - 2.5))
		acc.aabb("metal_light", Vector3(px - 0.25, 0.0, c.y + 2.5), Vector3(px + 0.25, 5.0, c.y + 3.0))
		for zz in [-1.0, 1.0]:
			acc.aabb("sign_white", Vector3(px - 0.45, 0.2, c.y + zz * 1.1 - 0.35), Vector3(px + 0.45, 1.75, c.y + zz * 1.1 + 0.35))
			acc.aabb("sign_red", Vector3(px - 0.47, 1.3, c.y + zz * 1.1 - 0.37), Vector3(px + 0.47, 1.75, c.y + zz * 1.1 + 0.37))
		cols.append([Vector3(px, 0.9, c.y), Vector3(1.6, 1.8, 6.4), Basis.IDENTITY])
		cols.append([Vector3(px, 2.5, c.y - 2.75), Vector3(0.5, 5.0, 0.5), Basis.IDENTITY])
		cols.append([Vector3(px, 2.5, c.y + 2.75), Vector3(0.5, 5.0, 0.5), Basis.IDENTITY])
		ctx.occ_add(Vector2(px, c.y), Vector2(0.9, 3.3), 0.0, "prop")
	var n := node(g, "Canopy")
	ctx.mesh_node(n, "Mesh", acc, 0.0)
	ctx.collision_body(n, "Collision", cols)
	var lab := Label3D.new()
	lab.name = "CanopySign"
	lab.text = brand
	lab.font_size = 110
	lab.pixel_size = 0.012
	lab.outline_size = 10
	lab.modulate = Color(1, 0.95, 0.85)
	lab.position = Vector3(c.x, 5.42, c.y - cd * 0.5 - 0.06)
	lab.rotation.y = PI
	n.add_child(lab)
	gen.car("sedan", Vector2(c.x - 4.0, c.y + 0.3), gen.yaw_to(Vector2(-1, 0)), ["pad"])
	gen.car("delivery-flat", Vector2(L.end.x - 4.0, L.position.y + 24.0), gen.yaw_to(Vector2(0, -1)), ["pad"])
	# air/water + ice chest by the shop wall
	ctx.place(g, KR + "Fuel_A_Jerrycan.gltf", Vector3(c.x + 6.5, 0.03, L.end.y - 13.0), 0.0, {"h": 0.45, "name": "Jerrycan"})


static func warehouse_yard(gen, g: Node3D, L: Rect2) -> void:
	var ctx = gen.ctx
	var yard := Vector2(L.get_center().x, (L.position.y + 21.6 + L.end.y) * 0.5)
	var yd: float = L.end.y - (L.position.y + 21.6)
	gen.pad(g, "Yard", yard, Vector2(L.size.x, yd), 0.0, "asphalt")
	ctx.occ_add(yard, Vector2(L.size.x * 0.5, yd * 0.5), 0.0, "pad")
	gen.pad(g, "SideLane", Vector2(L.position.x + 3.5, L.position.y + 11.0), Vector2(7.0, 22.0), 0.0, "asphalt")
	ctx.occ_add(Vector2(L.position.x + 3.5, L.position.y + 11.0), Vector2(3.5, 11.0), 0.0, "pad")
	var wx: float = L.get_center().x + 3.0
	var dock_z: float = L.position.y + 21.0
	# trucks parked out in the yard, noses toward the exit, clear of both dock doors (>= 4.5 m door zones)
	gen.car("truck", Vector2(wx - 13.0, dock_z + 13.0), gen.yaw_to(Vector2(0, 1)), ["pad"])
	gen.car("delivery", Vector2(wx + 2.0, dock_z + 14.0), gen.yaw_to(Vector2(0, 1)), ["pad"])
	gen.car("truck-flat", Vector2(L.position.x + 4.0, dock_z + 11.0), gen.yaw_to(Vector2(0, 1)), ["pad"])
	# shipping containers along the east edge, pallets by the dock
	for i in 2:
		var p := Vector2(L.end.x - 2.0, dock_z + 6.0 + i * 3.0)
		ctx.place(g, K + "city-kit-industrial/shipping-container-%s.glb" % ["a", "b"][i], Vector3(p.x, 0.03, p.y), PI * 0.5,
			{"h": 2.6, "col": "box", "occ": "prop", "name": "Container_%d" % i})
	for i in 3:
		var p2 := Vector2(wx + 0.8 + i * 1.7, dock_z + 1.4)
		ctx.place(g, KR + "Pallet_Wood_Covered_A.gltf", Vector3(p2.x, 0.03, p2.y), 0.0, {"h": 0.21, "col": "box", "occ": "prop", "name": "Pallet_%d" % i})
	gen.ctx.place(g, K + "city-kit-roads/dumpster.glb", Vector3(L.position.x + 9.0, 0.03, L.end.y - 2.0), 0.0, {"h": 1.4, "col": "box", "occ": "prop", "name": "Dumpster"})

# ------------------------------------------------------------------ creek

## The creek channel of the east valley (W2Terrain.CREEK) as short occupancy strips, so fields stop clear of its
## banks (call before the fields are laid out).
static func creek_occ(gen) -> void:
	var t = gen.terrain
	var s := 3.0
	while s < t.creek_len:
		var c: Vector2 = t.creek_point(s)
		var d: Vector2 = t.creek_dir(s)
		gen.ctx.occ_add(c, Vector2(5.5, 3.6), atan2(d.x, d.y), "creek")
		s += 6.0


const CREEK_STONES := ["Rock_2", "Rock_3", "Rock_5"]
const CREEK_BOULDERS := ["Rock_Moss_3", "Rock_3", "Rock_5"]
const CREEK_REEDS := ["Grass"]
const CREEK_TUFTS := ["Plant_3", "Grass_Short"]
const CREEK_TONES := {"Rock_2": Color(0.44, 0.42, 0.38), "Rock_3": Color(0.4, 0.38, 0.34), "Rock_5": Color(0.47, 0.45, 0.4),
	"Rock_Moss_3": Color(0.42, 0.4, 0.36), "Grass": Color(0.42, 0.48, 0.26), "Plant_3": Color(0.38, 0.46, 0.24), "Grass_Short": Color(0.45, 0.52, 0.28)}


## Creek: water surface in the carved channel (W2Terrain.channel_h: flat bed, earthen banks; the water plane is
## level across and the banks hide its edges), stones on the bed, mossy boulders and reeds / grass tufts along the
## banks (Quaternius CC0, MultiMesh per model and stretch), concrete box culverts set into the road fill where the
## east road and the orchard road cross it (headwall + wing walls + top slab + apron + riprap), willows nearby.
static func creek(gen) -> void:
	var ctx = gen.ctx
	var t = gen.terrain
	var root := node(ctx.roots["Props"], "Creek")
	var lim: float = gen.WALL - 2.0
	if not ctx.planning and t.solved:
		_creek_build(gen, root, lim)
	# willows and a few alders along the valley, clear of the banks (own RNG: identical in both generator passes)
	var r := RandomNumberGenerator.new()
	r.seed = 2718
	var forest: Node3D = ctx.roots["Forest"]
	var s2 := r.randf_range(4.0, 14.0)
	while s2 < t.creek_len:
		var c2: Vector2 = t.creek_point(s2)
		var d2: Vector2 = t.creek_dir(s2)
		var sd := Vector2(-d2.y, d2.x)
		var q2: Vector2 = c2 + sd * (r.randf_range(5.8, 8.5) * (1.0 if r.randf() < 0.5 else -1.0))
		if maxf(absf(q2.x), absf(q2.y)) < gen.WALL - 8.0 and gen.road_edge_dist(q2.x, q2.y) > 6.0 and not _near_culvert(t, q2, 17.0) \
				and t.creek_closest(q2.x, q2.y).x > 5.2:
			var model2: String = WILLOWS[r.randi() % WILLOWS.size()] if r.randf() < 0.7 else TREES[r.randi() % TREES.size()]
			tree(gen, forest, q2, model2, r.randf_range(7.0, 10.0), r.randf() * TAU, "tree", 1.5)
		s2 += r.randf_range(14.0, 30.0)


static func _creek_build(gen, root: Node3D, lim: float) -> void:
	var ctx = gen.ctx
	var t = gen.terrain
	# ---- water: 1 m stations, level across, falls with the bed (on through the culverts)
	var wacc = Kit.Acc.new()
	var prev := {}
	var s := 0.0
	var W := 2.5
	while s <= t.creek_len:
		var p: Vector2 = t.creek_point(s)
		var ok: bool = maxf(absf(p.x), absf(p.y)) < lim + 1.0   # (runs on through the culvert barrels)
		if ok:
			var dir: Vector2 = t.creek_dir(s)
			var sd := Vector2(-dir.y, dir.x)
			var y: float = t.water_h(s)
			var cur := {"l": Vector3(p.x - sd.x * W, y, p.y - sd.y * W), "r": Vector3(p.x + sd.x * W, y, p.y + sd.y * W), "s": s}
			if not prev.is_empty():
				var q := [prev["l"], cur["l"], cur["r"], prev["r"]]
				var uv := [Vector2(-1, prev["s"]), Vector2(-1, s), Vector2(1, s), Vector2(1, prev["s"])]
				if ((q[1] as Vector3) - (q[0] as Vector3)).cross((q[2] as Vector3) - (q[0] as Vector3)).y < 0.0:
					q = [q[0], q[3], q[2], q[1]]
					uv = [uv[0], uv[3], uv[2], uv[1]]
				wacc.quad("creek_water", q, uv)
			prev = cur
		else:
			prev = {}
		s += 1.0
	var wm: MeshInstance3D = ctx.mesh_node(root, "Water", wacc, 300.0)
	wm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# ---- culverts
	var ci := 0
	for cv in t.culverts:
		_culvert(gen, root, cv, ci)
		ci += 1
	ctx.stats["culverts"] = ci
	# ---- stones, boulders, reeds, tufts: transforms per model, split into ~120 m stretches
	var r := RandomNumberGenerator.new()
	r.seed = 4711
	var buckets := {}   # "model|stretch" -> [xforms...]
	s = 0.6
	while s < t.creek_len:
		var p2: Vector2 = t.creek_point(s)
		if maxf(absf(p2.x), absf(p2.y)) > lim - 3.0 or _in_culvert_faces(t, p2, 1.5):
			s += 0.7
			continue
		var dir2: Vector2 = t.creek_dir(s)
		var sd2 := Vector2(-dir2.y, dir2.x)
		var key_s: int = int(s / 120.0)
		# stones on the bed, half sunk
		for _k in (1 if r.randf() < 0.6 else 0) + (1 if r.randf() < 0.3 else 0):
			_creek_put(gen, buckets, CREEK_STONES[r.randi() % CREEK_STONES.size()], key_s, p2 + sd2 * r.randf_range(-1.3, 1.3) + dir2 * r.randf_range(-0.3, 0.3), r.randf_range(0.12, 0.34), r.randf() * TAU, 0.35)
		for sg in [-1.0, 1.0]:
			if r.randf() < 0.09:
				_creek_put(gen, buckets, CREEK_BOULDERS[r.randi() % CREEK_BOULDERS.size()], key_s, p2 + sd2 * sg * r.randf_range(1.6, 3.0), r.randf_range(0.35, 0.75), r.randf() * TAU, 0.3)
			# reeds grow in stands: a slow wave per bank gates them, 1-3 stems per station inside a stand
			var stand: float = sin(s / 6.1 + sg * 1.7) + 0.6 * sin(s / 2.3 + sg)
			if stand > 0.15:
				for _rr in 1 + r.randi() % 3:
					_creek_put(gen, buckets, "Grass", key_s, p2 + sd2 * sg * r.randf_range(1.5, 2.5) + dir2 * r.randf_range(-0.35, 0.35), r.randf_range(0.8, 1.45), r.randf() * TAU, 0.02)
			if r.randf() < 0.5:
				_creek_put(gen, buckets, CREEK_TUFTS[r.randi() % CREEK_TUFTS.size()], key_s, p2 + sd2 * sg * r.randf_range(2.6, 5.0), r.randf_range(0.4, 0.8), r.randf() * TAU, 0.03)
		s += 0.7
	# riprap round each culvert mouth
	for cv in t.culverts:
		for k in 2:
			var sg2: float = -1.0 if k == 0 else 1.0
			var d3: Vector2 = cv["d"]
			var face: Vector2 = (cv["c"] as Vector2) + d3 * sg2 * float(cv["face"][k])
			var sd3 := Vector2(-d3.y, d3.x)
			for m in 16:
				var off: Vector2 = d3 * sg2 * r.randf_range(0.6, 3.2) + sd3 * (r.randf_range(1.2, 3.0) * (1.0 if m % 2 == 0 else -1.0))
				_creek_put(gen, buckets, CREEK_STONES[m % CREEK_STONES.size()], int(float(cv["s"]) / 120.0), face + off, r.randf_range(0.3, 0.6), r.randf() * TAU, 0.3)
	# merge per stretch: one mesh for the stones / boulders, one for the reeds / tufts (plants end nearer)
	var placed := 0
	var groups := {}   # "rocks|stretch" / "plants|stretch" -> {model: entries}
	for key in buckets.keys():
		var parts: PackedStringArray = str(key).split("|")
		var cat: String = "plants" if (parts[0] in CREEK_REEDS or parts[0] in CREEK_TUFTS) else "rocks"
		var gk: String = cat + "|" + parts[1]
		if not groups.has(gk):
			groups[gk] = {}
		groups[gk][parts[0]] = buckets[key]
	for gk2 in groups.keys():
		var pr: PackedStringArray = str(gk2).split("|")
		placed += _creek_merged(gen, root, "%s_%s" % [pr[0].capitalize(), pr[1]], groups[gk2], 150.0 if pr[0] == "plants" else 220.0, pr[0] == "rocks")
	ctx.stats["creek_plants_rocks"] = placed
	# map: the creek as a water line (the map / minimap read the baked ground tint)
	s = 0.0
	while s < t.creek_len:
		var p4: Vector2 = t.creek_point(s)
		if not _in_culvert_faces(t, p4, 0.0):
			ctx.paint_rect(p4, Vector2(3.6, 2.4), atan2(t.creek_dir(s).x, t.creek_dir(s).y), Color(0.24, 0.36, 0.4))
		s += 1.5


static func _near_culvert(t, p: Vector2, r: float) -> bool:
	for cv in t.culverts:
		if (cv["c"] as Vector2).distance_to(p) < r:
			return true
	return false


## p between a culvert's two headwall faces (+ margin outward; negative margin = that far inside the opening)?
static func _in_culvert_faces(t, p: Vector2, margin: float) -> bool:
	for cv in t.culverts:
		var c: Vector2 = cv["c"]
		var d: Vector2 = cv["d"]
		var along: float = (p - c).dot(d)
		var lat: float = absf((p - c).cross(d))
		var f: Array = cv.get("face", cv["t"])
		if lat < 6.0 and along > -float(f[0]) - margin and along < float(f[1]) + margin:
			return true
	return false


static func _creek_put(gen, buckets: Dictionary, model: String, stretch: int, p: Vector2, size: float, yaw: float, sink: float) -> void:
	var key := "%s|%d" % [model, stretch]
	if not buckets.has(key):
		buckets[key] = []
	(buckets[key] as Array).append([Vector3(p.x, gen.height(p.x, p.y), p.y), size, yaw, sink])


static var _mm_cache: Dictionary = {}


## The first mesh of a Quaternius FBX with its node transform, and its bounds in that space (cached).
static func _model_mesh(model: String) -> Array:
	if not _mm_cache.has(model):
		var inst: Node3D = (load(model_path(model)) as PackedScene).instantiate()
		var mi: MeshInstance3D = null
		for c in inst.find_children("*", "MeshInstance3D", true, false):
			mi = c
			break
		var xf := Transform3D()
		var nd: Node = mi
		while nd != null and nd != inst:
			xf = (nd as Node3D).transform * xf
			nd = nd.get_parent()
		var mesh: Mesh = mi.mesh.duplicate()
		# the pack's flat colours are toy-bright: natural creek-side tones (grey-brown stone, sage reeds)
		var tone: Color = CREEK_TONES.get(model, Color(0, 0, 0, 0))
		for si in mesh.get_surface_count():
			var m0: Material = mesh.surface_get_material(si)
			if m0 is StandardMaterial3D and tone.a > 0.0:
				var m1: StandardMaterial3D = (m0 as StandardMaterial3D).duplicate()
				var is_moss: bool = str(m1.resource_name).to_lower().contains("moss") or m1.albedo_color.g > m1.albedo_color.r * 1.25
				m1.albedo_color = Color(0.36, 0.42, 0.24) if (is_moss and model.begins_with("Rock")) else tone
				m1.roughness = 0.95
				mesh.surface_set_material(si, m1)
		_mm_cache[model] = [mesh, xf, xf * mi.mesh.get_aabb()]
		inst.free()
	return _mm_cache[model]


## Merges the instances {model: [[ground point, size (largest extent), yaw, sink fraction], ...]} into one mesh
## (a surface per model surface / material) - baked geometry, no runtime cost beyond a few draw calls.
static func _creek_merged(gen, parent: Node3D, nm: String, by_model: Dictionary, vis: float, shadows: bool) -> int:
	if gen.ctx.planning:
		return 0
	var mesh := ArrayMesh.new()
	var count := 0
	for model in by_model.keys():
		var info: Array = _model_mesh(model)
		var src: Mesh = info[0]
		var lx: Transform3D = info[1]
		var bb: AABB = info[2]
		var ext: float = maxf(bb.size.x, maxf(bb.size.y, bb.size.z))
		for si in src.get_surface_count():
			var st := SurfaceTool.new()
			st.begin(Mesh.PRIMITIVE_TRIANGLES)
			for e in by_model[model]:
				var sc: float = float(e[1]) / ext
				var base: Vector3 = e[0]
				var bs := Basis(Vector3.UP, float(e[2])).scaled(Vector3.ONE * sc)
				var org: Vector3 = base - Vector3(0, (bb.position.y + bb.size.y * float(e[3])) * sc, 0)
				st.append_from(src, si, Transform3D(bs, org) * lx)
			var arr: Array = st.commit_to_arrays()
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
			mesh.surface_set_material(mesh.get_surface_count() - 1, src.surface_get_material(si))
		count += (by_model[model] as Array).size()
	var mi := MeshInstance3D.new()
	mi.name = nm
	mi.mesh = gen.ctx.save_mesh(mesh, "creek")
	mi.visibility_range_end = vis
	mi.visibility_range_end_margin = 10.0
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	return count


## Concrete box culvert under the road: one straight barrel (1.6 x 1.2 m inside) from headwall to headwall, square to
## the road, so you can see daylight through it. Each headwall stands flush in the 1:2 road embankment (W2Terrain.
## _carve_creek puts its face on the grid line where the fill comes down to the headwall top), wing walls flare out
## at 30 deg to retain the fill beside the channel, an apron and riprap protect the bed. Behind each headwall the
## terrain has a 3-cell hole (W2Terrain.holes); a cover of terrain-shaded ground on the uncarved embankment plane
## closes it (with a trimesh collider). Weathered grey concrete, dark stained barrel.
static func _culvert(gen, root: Node3D, cv: Dictionary, idx: int) -> void:
	var t = gen.terrain
	var acc = Kit.Acc.new()
	var cols: Array = []
	var tris := PackedVector3Array()
	var c: Vector2 = cv["c"]
	var d: Vector2 = cv["d"]
	var yaw: float = atan2(d.x, d.y)   # local +Z along the creek
	var OW: float = t.CV_OPEN_W
	var OH: float = t.CV_OPEN_H
	var HX: float = t.CV_HALF
	var TH := 0.3
	var a_f: float = float(cv["face"][0])
	var top: float = cv["top"]
	var nrd: Vector2 = (t.line_by[cv["line"]]["dir"] as Vector2)
	for k in 2:
		var sg: float = -1.0 if k == 0 else 1.0
		var e: Vector2 = c + d * sg * a_f
		var yb: float = t.bed_h(t.creek_closest(e.x, e.y).y)
		var b := Basis(Vector3.UP, yaw + (PI if sg < 0.0 else 0.0))   # local +Z = outward (face normal)
		var o := Vector3(e.x, 0, e.y)
		var L := func(x: float, y: float, z: float) -> Vector3: return o + b * Vector3(x, 0, z) + Vector3(0, y, 0)
		var y0: float = yb - 0.4
		# headwall: two piers and a lintel round the opening; outer face at local z = 0
		var pw: float = HX - OW * 0.5
		for sx in [-1.0, 1.0]:
			var cen: Vector3 = L.call(sx * (OW * 0.5 + pw * 0.5), (y0 + top) * 0.5, -TH * 0.5)
			acc.box("culvert_concrete", cen, Vector3(pw, top - y0, TH), b, ["-y"])
			cols.append([cen, Vector3(pw, top - y0, TH), b])
		var lc: Vector3 = L.call(0.0, (yb + OH + top) * 0.5, -TH * 0.5)
		acc.box("culvert_concrete", lc, Vector3(OW, top - yb - OH, TH), b, ["+y"])
		cols.append([lc, Vector3(OW, top - yb - OH, TH), b])
		# coping: a slightly proud, darker cap along the top edge
		acc.box("culvert_stain", L.call(0.0, top + 0.03, -TH * 0.5 + 0.03), Vector3(HX * 2.0 + 0.08, 0.1, TH + 0.08), b, ["-y"])
		# barrel half: floor, walls and roof from the headwall back to the middle of the road
		var D: float = a_f - TH + 0.05
		acc.box("culvert_stain", L.call(0.0, yb - 0.06, -TH - D * 0.5), Vector3(OW + 0.4, 0.12, D), b, ["-y", "-z"])
		acc.box("culvert_stain", L.call(0.0, yb + OH + 0.1, -TH - D * 0.5), Vector3(OW + 0.4, 0.2, D), b, ["+y", "-z"])
		for sx2 in [-1.0, 1.0]:
			acc.box("culvert_stain", L.call(sx2 * (OW * 0.5 + 0.1), yb + OH * 0.5, -TH - D * 0.5), Vector3(0.2, OH, D), b, ["-z"])
		# barrel walls as colliders (keep players / zombies in the barrel, out of the fill)
		for sx5 in [-1.0, 1.0]:
			cols.append([L.call(sx5 * (OW * 0.5 + 0.1), yb + OH * 0.5, -TH - D * 0.5), Vector3(0.2, OH, D), b])
		cols.append([L.call(0.0, yb + OH + 0.1, -TH - D * 0.5), Vector3(OW + 0.4, 0.2, D), b])
		cols.append([L.call(0.0, yb - 0.1, -TH - D * 0.5), Vector3(OW + 0.4, 0.2, D), b])   # barrel floor (no terrain under it)
		# wing walls flaring out at 30 deg; the top falls from the headwall top to just above the bank top
		for sx3 in [-1.0, 1.0]:
			var wl: float = t.CV_WING
			var ang: float = sx3 * deg_to_rad(30.0)
			var wb := b * Basis(Vector3.UP, ang)
			var hinge: Vector3 = L.call(sx3 * (HX - 0.15), 0.0, -0.02)
			var fwd: Vector3 = wb * Vector3(0, 0, 1)
			var lat: Vector3 = wb * Vector3(1, 0, 0) * 0.15
			var t_end: float = yb + t.CH_DEPTH + 0.25
			var p0: Vector3 = hinge
			var p1: Vector3 = hinge + fwd * wl
			var B0: Vector3 = p0 - lat + Vector3(0, y0 - p0.y, 0)
			var B1: Vector3 = p1 - lat + Vector3(0, y0 - p1.y, 0)
			var B2: Vector3 = p1 + lat + Vector3(0, y0 - p1.y, 0)
			var B3: Vector3 = p0 + lat + Vector3(0, y0 - p0.y, 0)
			var T0: Vector3 = Vector3(B0.x, top, B0.z)
			var T1: Vector3 = Vector3(B1.x, t_end, B1.z)
			var T2: Vector3 = Vector3(B2.x, t_end, B2.z)
			var T3: Vector3 = Vector3(B3.x, top, B3.z)
			for q in [[T0, T1, T2, T3], [B0, B1, T1, T0], [B2, B3, T3, T2], [B1, B2, T2, T1], [B3, B0, T0, T3]]:
				var qq: Array = q
				var cen4: Vector3 = (B0 + B2 + T0 + T2) * 0.25
				var qc: Vector3 = ((qq[0] as Vector3) + (qq[1] as Vector3) + (qq[2] as Vector3) + (qq[3] as Vector3)) * 0.25
				if ((qq[1] as Vector3) - (qq[0] as Vector3)).cross((qq[2] as Vector3) - (qq[0] as Vector3)).dot(qc - cen4) < 0.0:
					qq = [qq[0], qq[3], qq[2], qq[1]]
				acc.quad("culvert_concrete", qq)
			var wc: Vector3 = (p0 + p1) * 0.5
			var hmid: float = (top + t_end) * 0.5
			cols.append([Vector3(wc.x, (hmid + y0) * 0.5, wc.z), Vector3(0.3, hmid - y0, wl), wb])
		# apron on the bed in front of the opening (under the water)
		acc.box("culvert_stain", L.call(0.0, yb - 0.06, 1.0), Vector3(OW + 1.4, 0.12, 2.0), b, ["-y"])
		# cover over the terrain hole behind the wall: the uncarved embankment plane, terrain-shaded
		var pts: Array = []   # [row][col] row 0 = face line, row 1 = 2 m in; cols at l = -3, -1, 1, 3
		for row in 2:
			var rr: Array = []
			for ln in [-3.0, -1.0, 1.0, 3.0]:
				var q2: Vector2 = c + d * sg * (a_f - 2.0 * row) + nrd * ln
				var h2: float = t.sample(q2.x, q2.y)
				if row == 0 and absf(ln) < 2.0:
					h2 = t.culvert_fill_h(cv, q2)   # the two face vertices carved for the opening
				rr.append(Vector3(q2.x, h2, q2.y))
			pts.append(rr)
		for ci in 3:
			var A: Vector3 = pts[0][ci]
			var B: Vector3 = pts[0][ci + 1]
			var C: Vector3 = pts[1][ci + 1]
			var Dv: Vector3 = pts[1][ci]
			for tri in [[A, B, C], [A, C, Dv]]:
				var ta: Vector3 = tri[0]
				var tb: Vector3 = tri[1]
				var tc: Vector3 = tri[2]
				if (tb - ta).cross(tc - ta).y < 0.0:
					var tmp: Vector3 = tb
					tb = tc
					tc = tmp
				var nrm: Vector3 = (tb - ta).cross(tc - ta).normalized()
				var cen5: Vector3 = (ta + tb + tc) / 3.0
				var tint: Color = gen._ground_tint(cen5.x, cen5.z, nrm)
				var vn := func(v: Vector3) -> Vector3: return t.vertex_normal(int(round((v.x + t.HALF) / t.STEP)), int(round((v.z + t.HALF) / t.STEP)))
				acc.tri_n("terrain", ta, tb, tc, vn.call(ta), vn.call(tb), vn.call(tc), tint)
				tris.append_array([ta, tc, tb])
	var n := node(root, "Culvert_%d" % idx)
	n.set_meta("faces", cv["face"])
	n.set_meta("road", str(cv["line"]))
	n.set_meta("axis", [c, d])
	var mi: MeshInstance3D = gen.ctx.mesh_node(n, "Mesh", acc, 260.0)
	if mi != null:
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	gen.ctx.collision_body(n, "Collision", cols)
	if not gen.ctx.planning and tris.size() > 0:
		var body := StaticBody3D.new()
		body.name = "Cover"
		var shp := ConcavePolygonShape3D.new()
		shp.set_faces(tris)
		var csn := CollisionShape3D.new()
		csn.name = "Shape"
		csn.shape = gen.ctx.save_shape(shp, "culvert")
		body.add_child(csn)
		n.add_child(body)

extends RefCounted
## Dead Acres 3 countryside (bake-only): the railroad (ballast, ties, rails, crossbucks, a few freight cars), the
## farmsteads on lanes off the section roads and highways, fields packed into the farmland between the roads (sizes
## vary; trimmed round the town, farmsteads, woods, the creek and the roads), woodlots and hedgerow trees.

const Kit = preload("res://tools/worldgen2/w2_kit.gd")
const Rural = preload("res://tools/worldgen2/w2_rural.gd")
const Layout = preload("res://tools/worldgen3/w3_layout.gd")

## Farmsteads: o = point on the road edge (+0.5 m), inward = away from the road; v = Dead Acres 2 layout variant.
const FARMS := [
	{"name": "Miller Farm", "road": "custom", "o": Vector2(-44.5, -300.0), "inward": Vector2(-1, 0), "lane": 14.0, "skew": 0.05, "v": 0, "siding": "siding_white"},
	{"name": "Pine Hill Farm", "road": "custom", "o": Vector2(120.0, -374.0), "inward": Vector2(0, -1), "lane": 22.0, "skew": -0.1, "v": 3, "siding": "siding_green"},
	{"name": "Hollow Creek Farm", "road": "custom", "o": Vector2(-236.0, -374.0), "inward": Vector2(0, -1), "lane": 10.0, "skew": 0.08, "v": 3, "siding": "siding_yellow"},
	{"name": "Johnson Dairy", "road": "custom", "o": Vector2(334.0, -200.0), "inward": Vector2(1, 0), "lane": 10.0, "skew": -0.09, "v": 2, "siding": "siding_white"},
	{"name": "Walker Ranch", "road": "custom", "o": Vector2(334.0, 214.0), "inward": Vector2(1, 0), "lane": 18.0, "skew": 0.12, "v": 1, "siding": "siding_grey"},
	{"name": "Cedar Ridge Farm", "road": "custom", "o": Vector2(-262.0, 334.0), "inward": Vector2(0, 1), "lane": 12.0, "skew": 0.06, "v": 3, "siding": "siding_grey"},
	{"name": "Henderson Farm", "road": "custom", "o": Vector2(150.0, 334.0), "inward": Vector2(0, 1), "lane": 20.0, "skew": -0.05, "v": 0, "siding": "siding_blue"},
	{"name": "Bauer Orchard", "road": "custom", "o": Vector2(-200.0, 326.0), "inward": Vector2(0, -1), "lane": 8.0, "skew": -0.15, "v": 4, "siding": "siding_red"},
]
## Woodlots (bounding rects; ragged edges from a noise mask, as Dead Acres 2)
const WOODS := [Rect2(-446, -446, 62, 150), Rect2(300, -446, 146, 60), Rect2(384, 150, 62, 130), Rect2(-446, 250, 118, 196),
	Rect2(140, 392, 120, 54), Rect2(-232, -446, 88, 52), Rect2(60, 196, 96, 70), Rect2(-446, -150, 46, 110)]
## No fields inside the town (platted grid, subdivisions, strip, parks, rail yard)
const TOWN := [Rect2(-318, -238, 406, 346), Rect2(86, -342, 252, 304), Rect2(86, -24, 172, 130), Rect2(-376, 34, 128, 144),
	Rect2(-378, -18, 64, 54), Rect2(-174, 100, 136, 64), Rect2(-132, 176, 182, 82)]


static func farms(gen) -> void:
	var fi := 0
	for f in FARMS:
		Rural._farmstead(gen, f, fi)
		fi += 1
	_fields(gen)


# ------------------------------------------------------------------ rail

static func rail(gen) -> void:
	var ctx = gen.ctx
	var pts: PackedVector2Array = gen.net["rail"]
	var root: Node3D = ctx.roots["Rail"]
	for k in pts.size() - 1:
		var a: Vector2 = pts[k]
		var b: Vector2 = pts[k + 1]
		var d: Vector2 = (b - a).normalized()
		ctx.occ_add((a + b) * 0.5, Vector2(2.6, a.distance_to(b) * 0.5), atan2(d.x, d.y), "street")
		ctx.paint_rect((a + b) * 0.5, Vector2(3.6, a.distance_to(b)), atan2(d.x, d.y), Color(0.42, 0.38, 0.34))
	# road crossings (arc length along the rail, half width of the road there)
	var L: float = gen.poly_len(pts)
	var cross: Array = []
	for rd in gen.net["roads"]:
		var rp: PackedVector2Array = rd["pts"]
		for k in rp.size() - 1:
			for m in pts.size() - 1:
				var hit = Geometry2D.segment_intersects_segment(rp[k], rp[k + 1], pts[m], pts[m + 1])
				if hit != null:
					var s := 0.0
					for q in m:
						s += pts[q].distance_to(pts[q + 1])
					s += pts[m].distance_to(hit)
					cross.append({"s": s, "hw": float(rd["hw"]) + 1.2, "p": hit, "rd": rd})
	gen.ctx.stats["rail_crossings"] = cross.size()
	if ctx.planning:
		return
	# chunks of ~100 m: ballast (always drawn), ties + rails (drawn within 260 m)
	var s0 := 0.0
	var ci := 0
	while s0 < L - 0.5:
		var s1: float = minf(s0 + 100.0, L)
		var node := Node3D.new()
		node.name = "Track_%d" % ci
		root.add_child(node)
		var bacc = Kit.Acc.new()
		var tacc = Kit.Acc.new()
		# ballast pieces between crossings
		var cuts: Array = [[s0, s1]]
		for cr in cross:
			var nxt: Array = []
			for iv in cuts:
				var c0: float = float(cr["s"]) - float(cr["hw"])
				var c1: float = float(cr["s"]) + float(cr["hw"])
				if c1 <= iv[0] or c0 >= iv[1]:
					nxt.append(iv)
					continue
				if c0 > iv[0]:
					nxt.append([iv[0], c0])
				if c1 < iv[1]:
					nxt.append([c1, iv[1]])
			cuts = nxt
		for iv in cuts:
			if float(iv[1]) - float(iv[0]) < 0.5:
				continue
			var sp: PackedVector2Array = gen.sub_poly(pts, iv[0], iv[1])
			gen.strip(bacc, "gravel", sp, -1.9, 1.9, 0.07, 6.0)
			# ties every 0.7 m
			var s: float = float(iv[0]) + 0.35
			while s < float(iv[1]) - 0.3:
				var pa: Array = gen.poly_at(pts, s)
				var p: Vector2 = pa[0]
				var d: Vector2 = pa[1]
				var y: float = gen.height(p.x, p.y)
				tacc.box("boards_grey", Vector3(p.x, y + 0.13, p.y), Vector3(2.5, 0.15, 0.24), Basis(Vector3.UP, atan2(d.x, d.y)))
				s += 0.7
		# rails in 3 m pieces (embedded flush through the road crossings)
		var s2: float = s0
		while s2 < s1 - 0.01:
			var s3: float = minf(s2 + 3.0, s1)
			var pa2: Array = gen.poly_at(pts, (s2 + s3) * 0.5)
			var pm: Vector2 = pa2[0]
			var dm: Vector2 = pa2[1]
			var nl := Vector2(dm.y, -dm.x)
			var at_road := false
			for cr in cross:
				if absf((s2 + s3) * 0.5 - float(cr["s"])) < float(cr["hw"]) + 1.5:
					at_road = true
			var pA: Vector2 = gen.poly_at(pts, s2)[0]
			var pB: Vector2 = gen.poly_at(pts, s3)[0]
			for side in [-0.72, 0.72]:
				var a3: Vector2 = pA + nl * side
				var b3: Vector2 = pB + nl * side
				var ya: float = gen.height(a3.x, a3.y) + (0.035 if at_road else 0.27)
				var yb: float = gen.height(b3.x, b3.y) + (0.035 if at_road else 0.27)
				var A := Vector3(a3.x, ya, a3.y)
				var B := Vector3(b3.x, yb, b3.y)
				var dirv: Vector3 = (B - A).normalized()
				tacc.box("metal_dark" if not at_road else "metal_light", (A + B) * 0.5, Vector3(0.08, 0.13 if not at_road else 0.02, A.distance_to(B) + 0.02),
					Basis.looking_at(dirv, Vector3.UP))
			s2 = s3
		var bm: MeshInstance3D = ctx.mesh_node(node, "Ballast", bacc, 0.0)
		if bm != null:
			bm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		ctx.mesh_node(node, "Track", tacc, 260.0)
		s0 = s1
		ci += 1
	# crossbucks on both approaches of every road crossing
	var xi := 0
	for cr in cross:
		var rd: Dictionary = cr["rd"]
		var rp2: PackedVector2Array = rd["pts"]
		var best := INF
		var rdir := Vector2(0, 1)
		for k in rp2.size() - 1:
			var q: Vector2 = Geometry2D.get_closest_point_to_segment(cr["p"], rp2[k], rp2[k + 1])
			if q.distance_to(cr["p"]) < best:
				best = q.distance_to(cr["p"])
				rdir = (rp2[k + 1] - rp2[k]).normalized()
		for sg in [-1.0, 1.0]:
			var heading: Vector2 = rdir * sg            # traffic approaching the tracks heading this way
			var right := Vector2(-heading.y, heading.x)
			var pp: Vector2 = (cr["p"] as Vector2) - heading * 6.5 + right * (float(rd["hw"]) + 1.4)
			_crossbuck(gen, root, pp, atan2(-heading.x, -heading.y), xi)
			xi += 1
	# freight cars standing on the track west of the elevator
	var cars := [["boards_red", -205.0], ["corrugated", -189.5], ["metal_light", -174.0]]
	for k in cars.size():
		var x: float = cars[k][1]
		var p2 := Vector2(x, Layout.rail_z(x))
		_freight_car(gen, root, p2, str(cars[k][0]), k)


static func _crossbuck(gen, parent: Node3D, p: Vector2, yaw: float, i: int) -> void:
	var nd := Node3D.new()
	nd.name = "Crossbuck_%d" % i
	var y: float = gen.height(p.x, p.y)
	nd.transform = Transform3D(Basis(Vector3.UP, yaw), Vector3(p.x, y, p.y))
	parent.add_child(nd)
	var acc = Kit.Acc.new()
	acc.aabb("metal_light", Vector3(-0.06, -0.3, -0.06), Vector3(0.06, 3.6, 0.06))
	for ang in [PI * 0.25, -PI * 0.25]:
		acc.box("sign_white", Vector3(0, 3.1, 0.08), Vector3(1.25, 0.22, 0.03), Basis(Vector3(0, 0, 1), ang))
	acc.box("sign_red", Vector3(0, 2.25, 0.07), Vector3(0.36, 0.36, 0.04))
	gen.ctx.mesh_node(nd, "Mesh", acc, 180.0)
	gen.ctx.collision_body(nd, "Collision", [[Vector3(0, 1.6, 0), Vector3(0.2, 3.6, 0.2), Basis.IDENTITY]])
	gen.ctx.occ_add(p, Vector2(0.4, 0.4), yaw, "street")


static func _freight_car(gen, parent: Node3D, p: Vector2, mat: String, i: int) -> void:
	var d := (Layout.RAIL_B - Layout.RAIL_A).normalized()
	var yaw: float = atan2(d.x, d.y)
	var nd := Node3D.new()
	nd.name = "FreightCar_%d" % i
	var y: float = gen.height(p.x, p.y) + 0.27
	nd.transform = Transform3D(Basis(Vector3.UP, yaw), Vector3(p.x, y, p.y))
	parent.add_child(nd)
	var acc = Kit.Acc.new()
	# trucks + wheels
	for zz in [-5.2, 5.2]:
		acc.aabb("metal_dark", Vector3(-1.0, 0.05, zz - 1.2), Vector3(1.0, 0.85, zz + 1.2))
	acc.aabb("metal_dark", Vector3(-1.45, 0.85, -7.0), Vector3(1.45, 1.1, 7.0))
	if mat == "metal_light":
		# covered hopper: sloped bays under a long roof
		acc.aabb(mat, Vector3(-1.5, 1.1, -6.8), Vector3(1.5, 3.9, 6.8))
		acc.aabb("metal_dark", Vector3(-0.3, 3.9, -6.5), Vector3(0.3, 4.05, 6.5))
	else:
		acc.aabb(mat, Vector3(-1.5, 1.1, -6.9), Vector3(1.5, 4.2, 6.9))
		acc.aabb("roof_flat", Vector3(-1.55, 4.2, -7.0), Vector3(1.55, 4.3, 7.0))
		acc.aabb("metal_dark", Vector3(1.5, 1.4, -1.6), Vector3(1.56, 3.9, 1.6))
		acc.aabb("metal_dark", Vector3(-1.56, 1.4, -1.6), Vector3(-1.5, 3.9, 1.6))
	gen.ctx.mesh_node(nd, "Mesh", acc, 320.0)
	gen.ctx.collision_body(nd, "Collision", [[Vector3(0, 2.15, 0), Vector3(3.1, 4.3, 14.0), Basis.IDENTITY]])
	gen.ctx.occ_add(p, Vector2(1.6, 7.0), yaw, "building")
	gen.ctx.footprints.append([p.x, p.y, 3.1, 14.0, yaw, "house", 4.3])


# ------------------------------------------------------------------ fields

static func _fields(gen) -> void:
	var ctx = gen.ctx
	var parent: Node3D = ctx.roots["Fields"]
	var crops := ["wheat", "corn", "plowed", "pasture", "corn", "corn", "pasture", "wheat", "corn"]
	# the sections between the section roads / highways (IA-5 x -40, the x 330 road, CR-H z -370, South Rd z 330,
	# US-34): fields are packed along each section so their edges follow the roads, as surveyed farmland does
	var regions: Array = []
	for xb in [[-446.0, -46.0], [-34.0, 324.0], [336.0, 446.0]]:
		var zbs: Array = [[-446.0, -376.0], [-364.0, 26.0], [48.0, 324.0], [336.0, 446.0]]
		if xb[0] > 300.0:
			zbs = [[-446.0, -376.0], [-364.0, -8.0], [42.0, 324.0], [336.0, 446.0]]
		for zb in zbs:
			regions.append(Rect2(xb[0], zb[0], xb[1] - xb[0], zb[1] - zb[0]))
	var r := RandomNumberGenerator.new()
	r.seed = 4712
	var fi := 0
	for reg in regions:
		var rr: Rect2 = reg
		var along_x: bool = rr.size.x >= rr.size.y
		var L: float = rr.size.x if along_x else rr.size.y
		var W: float = rr.size.y if along_x else rr.size.x
		var a := 0.0
		while a < L - 20.0:
			var sw: float = minf(r.randf_range(50.0, 120.0), L - a)
			if L - a - sw < 22.0:
				sw = L - a
			var b := 0.0
			while b < W - 18.0:
				var sd: float = minf(r.randf_range(40.0, 100.0), W - b)
				if W - b - sd < 20.0:
					sd = W - b
				var cell: Rect2 = Rect2(rr.position.x + a, rr.position.y + b, sw, sd) if along_x else Rect2(rr.position.x + b, rr.position.y + a, sd, sw)
				b += sd
				var f := cell.grow(-r.randf_range(2.0, 3.5))
				if f.size.x < 22.0 or f.size.y < 18.0:
					continue
				if r.randf() < 0.05:
					continue
				for piece in _fit(gen, f):
					var f2: Rect2 = piece
					if gen.terrain.solved:
						var f3: Rect2 = Rural._off_banks(gen, f2)
						if f3.size.x >= 22.0 and f3.size.y >= 18.0:
							f2 = f3
					if f2.size.x < 22.0 or f2.size.y < 18.0:
						ctx.stats["field_unfit"] = int(ctx.stats.get("field_unfit", 0)) + 1
						continue
					fi = _place_field(gen, parent, f2, crops[r.randi() % crops.size()], fi, r)
			a += sw
	ctx.stats["fields"] = fi


## One field (crop drawn by Dead Acres 2's builder); now and then a windbreak of pines along one side.
static func _place_field(gen, parent: Node3D, f2: Rect2, crop: String, fi: int, r: RandomNumberGenerator) -> int:
	var ctx = gen.ctx
	Rural._field(gen, parent, f2, crop, fi, r.randf() < 0.5)
	ctx.occ_add(f2.get_center(), f2.size * 0.5, 0.0, "field")
	fi += 1
	if r.randf() < 0.2:
		var e := f2.grow(3.0)
		var horiz: bool = f2.size.x >= f2.size.y
		var n: int = int((f2.size.x if horiz else f2.size.y) / 7.0)
		var zz: float = e.position.y if r.randf() < 0.5 else e.end.y
		var xx: float = e.position.x if r.randf() < 0.5 else e.end.x
		for k in n:
			var t: float = (float(k) + 0.5) / float(n)
			var tp := Vector2(lerpf(e.position.x, e.end.x, t), zz) if horiz else Vector2(xx, lerpf(e.position.y, e.end.y, t))
			# (not in a neighbouring field / its fence, nor on a road)
			var spot := {"c": tp, "half": Vector2(1.6, 1.6), "yaw": 0.0, "tag": "tree"}
			if gen.road_edge_dist(tp.x, tp.y) > 4.0 and ctx.occ_free(spot, ["z", "canopy", "tree", "bush", "lawn"]):
				Rural.tree(gen, ctx.roots["Forest"], tp, Rural.PINES[(fi + k) % Rural.PINES.size()], r.randf_range(8.0, 11.0), r.randf() * TAU, "tree", 1.4)
	return fi


## Field fitting (as Dead Acres 2's, with this world's woods and town as extra obstacles): the cell is split round
## every obstacle (guillotine cuts: full-height strips left / right of it, then the pieces above / below it), so
## every leftover piece big enough for a field becomes one.
static func _fit(gen, f: Rect2) -> Array:
	var lim: float = gen.WALL - 9.0
	var queue: Array = [f.intersection(Rect2(-lim, -lim, lim * 2.0, lim * 2.0))]
	var out: Array = []
	var ign := ["z", "canopy", "tree", "bush"]
	var guard := 0
	while not queue.is_empty() and guard < 64:
		guard += 1
		var tr: Rect2 = queue.pop_back()
		if tr.size.x < 22.0 or tr.size.y < 18.0:
			continue
		var block := Rect2()
		for w in WOODS + TOWN:
			if (w as Rect2).grow(4.0).intersects(tr):
				block = (w as Rect2).grow(4.0)
				break
		if block.size == Vector2.ZERO:
			var probe := {"c": tr.get_center(), "half": tr.size * 0.5 + Vector2(3, 3), "yaw": 0.0, "tag": "field"}
			var o: Dictionary = gen.ctx.occ_hit_entry(probe, ign)
			if o.is_empty():
				out.append(tr)
				continue
			block = gen.ctx.occ_bounds(o).grow(3.2)
		var bx0: float = maxf(block.position.x, tr.position.x)
		var bx1: float = minf(block.end.x, tr.end.x)
		queue.append(Rect2(tr.position, Vector2(bx0 - tr.position.x, tr.size.y)))
		queue.append(Rect2(Vector2(bx1, tr.position.y), Vector2(tr.end.x - bx1, tr.size.y)))
		queue.append(Rect2(Vector2(bx0, tr.position.y), Vector2(bx1 - bx0, block.position.y - tr.position.y)))
		queue.append(Rect2(Vector2(bx0, block.end.y), Vector2(bx1 - bx0, tr.end.y - block.end.y)))
	return out


# ------------------------------------------------------------------ woods

static func woods(gen) -> void:
	var ctx = gen.ctx
	var forest: Node3D = ctx.roots["Forest"]
	var r := RandomNumberGenerator.new()
	r.seed = 5151
	var mask := FastNoiseLite.new()
	mask.seed = 9092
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
			if not ctx.occ_free({"c": p, "half": Vector2(1.4, 1.4), "yaw": 0.0, "tag": "tree"}, ["z", "canopy", "tree", "bush", "lawn"]):
				continue
			pts.append(p)
			var model: String = Rural.WOOD_TREES[r.randi() % Rural.WOOD_TREES.size()]
			if p.distance_to(ctr) < 25.0 and r.randf() < 0.4:
				model = Rural.PINES[r.randi() % Rural.PINES.size()]
			if Rural.tree(gen, forest, p, model, r.randf_range(7.5, 12.0), r.randf() * TAU, "tree", 1.6) == null:
				pts.pop_back()
		for k in int(pts.size() / 3):
			var bp: Vector2 = (pts[r.randi() % pts.size()] as Vector2) + Vector2(r.randf_range(-3, 3), r.randf_range(-3, 3))
			if gen.road_edge_dist(bp.x, bp.y) > 2.0:
				Rural.bush(gen, forest, bp, bi)
				bi += 1
	# hedgerow trees along the section roads and highways outside town (irregular gaps / set-backs)
	for rd in gen.net["roads"]:
		var kind: String = rd["kind"]
		if kind != "country" and kind != "highway":
			continue
		var rp: PackedVector2Array = rd["pts"]
		var L: float = gen.poly_len(rp)
		for side in [-1.0, 1.0]:
			var s: float = r.randf() * 20.0
			while s < L:
				var pa: Array = gen.poly_at(rp, s)
				var p2: Vector2 = pa[0]
				var dl := Vector2((pa[1] as Vector2).y, -(pa[1] as Vector2).x)
				var q2: Vector2 = p2 + dl * side * (float(rd["hw"]) + r.randf_range(4.2, 6.2))
				var spot2 := {"c": q2, "half": Vector2(1.6, 1.6), "yaw": 0.0, "tag": "tree"}
				if q2.distance_to(Layout.TC) > 260.0 and not gen.is_downtown(q2, -20.0) and gen.ctx.occ_free(spot2, ["z", "canopy", "tree", "bush", "lawn"]):
					var model2: String = Rural.TREES[r.randi() % Rural.TREES.size()] if r.randf() < 0.7 else Rural.PINES[r.randi() % Rural.PINES.size()]
					Rural.tree(gen, forest, q2, model2, r.randf_range(7.5, 10.5), r.randf() * TAU, "tree", 1.6)
				s += r.randf_range(18.0, 60.0)

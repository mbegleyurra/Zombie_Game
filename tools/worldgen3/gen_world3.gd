extends "res://tools/worldgen2/gen_world2.gd"
## Dead Acres 3 world generator (bake-only, deterministic): a real-town layout (Albia, Iowa: courthouse-square county
## seat) built with the Dead Acres 2 kits. Reuses gen_world2's builders (buildings + level pads, door steps / zones,
## pads, parking bays, cars, sidewalks, lamps, terrain mesh, invisible walls) and w2_rural's site work (houses, farmsteads,
## fields, creek + culverts, trees); the layout (tools/worldgen3/w3_layout.gd), roads of any direction and curvature,
## the rail line, the town blocks, subdivisions and farmland are this world's own.
## Bake: godot --headless --path . --script res://tools/bake_world3.gd  (see scenes/world3/BAKE_NOTES.md)

const Layout = preload("res://tools/worldgen3/w3_layout.gd")
const Terrain3 = preload("res://tools/worldgen3/w3_terrain.gd")
const Town = preload("res://tools/worldgen3/w3_town.gd")
const Homes = preload("res://tools/worldgen3/w3_homes.gd")
const Country = preload("res://tools/worldgen3/w3_country.gd")

var net: Dictionary = {}
var xnodes: Dictionary = {}      # Vector2i -> {c, r}: crossing nodes of free roads (junction discs)


func generate():
	net = Layout.network()
	terrain = Terrain3.new()
	terrain.setup(self)
	planning = true
	terrain.recording = true
	_layout()
	for n in ["Terrain", "Roads", "Buildings", "Vegetation", "Props", "Vehicles", "Markers"]:
		(ctx.roots[n] as Node).free()
	terrain.recording = false
	terrain.solve()
	print("[W3] terrain: %d constraints, solved in %d ms, road max grade %.1f %%, max cut %.2f m, max fill %.2f m" % [
		terrain.cons.size(), int(terrain.stats.get("solve_ms", 0)), float(terrain.stats["road_max_grade"]) * 100.0,
		float(terrain.stats["road_max_cut"]), float(terrain.stats["road_max_fill"])])
	planning = false
	_layout()
	_terrain()
	_zombie_spawns()
	for k in terrain.stats:
		ctx.stats["terrain_" + str(k)] = terrain.stats[k]
	return ctx


func _layout() -> void:
	ctx = Ctx.new()
	ctx.planning = planning
	ctx.height_fn = Callable(self, "height")
	road_segs = []
	sidewalk_log = []
	walk_log = []
	terrain.pads_seen = []
	loc_id = 0
	spawn_center = Vector2.ZERO
	car_count = 0
	site_h = NAN
	lens_acc = Kit.Acc.new()
	pool_acc = Kit.Acc.new()
	for n in ["Terrain", "Roads", "Buildings", "Vegetation", "Props", "Vehicles", "Markers"]:
		var r := Node3D.new()
		r.name = n
		ctx.roots[n] = r
	var forest := Node3D.new()
	forest.name = "KayKitForest"
	ctx.roots["Vegetation"].add_child(forest)
	ctx.roots["Forest"] = forest
	var cars := Node3D.new()
	cars.name = "Vehicles"
	ctx.roots["Vehicles"].add_child(cars)
	ctx.roots["Cars"] = cars
	for n in ["Sidewalks", "StreetLights", "TrafficLights", "Signs", "Parking", "Fences", "Fields", "Dressing", "Boundary", "Rail"]:
		var g := Node3D.new()
		g.name = n
		ctx.roots["Props"].add_child(g)
		ctx.roots[n] = g
	_roads3()
	_grid_sidewalks()
	Rural.creek_occ(self)
	Country.rail(self)
	Town.blocks(self)
	Homes.old_town(self)
	Homes.subdivisions(self)
	Town.edge_sites(self)
	Country.farms(self)
	_street_furniture3()
	Country.woods(self)
	Rural.creek(self)
	_boundary3()
	var swr: Node3D = ctx.roots["Sidewalks"]
	swr.set_meta("streets", road_segs.duplicate(true))
	swr.set_meta("walks", walk_log.map(func(w): return [w["name"], w["rect"]]))
	swr.set_meta("layout", {"wall": WALL, "town_centre": Layout.TC})


# ------------------------------------------------------------------ zones

func is_downtown(p: Vector2, margin: float = 0.0) -> bool:
	return terrain.in_flat(p.x, p.y, margin)


## Ground shader tint (as Dead Acres 2): lush in hollows / along the creek, drier on rises and in the farmland.
func _ground_tint(x: float, z: float, nrm: Vector3 = Vector3.UP) -> Color:
	var NV: int = terrain.NV
	if _hblur.is_empty():
		_hblur = terrain.grid.duplicate()
		for _pass in 2:
			_hblur = _box2d(_hblur, NV, 6)
	var gi: int = clampi(int(round((x + HALF) / STEP)), 0, NV - 1)
	var gj: int = clampi(int(round((z + HALF) / STEP)), 0, NV - 1)
	var h: float = terrain.grid[gj * NV + gi]
	var hrel: float = h - _hblur[gj * NV + gi]
	var v: float = 0.88 + 0.12 * terrain.n_med.get_noise_2d(x * 2.1, z * 2.1)
	var lush := Color(0.86, 0.95, 0.8)
	var dry := Color(1.1, 1.0, 0.7)
	var k: float = clampf(hrel / 0.8, -1.0, 1.0)
	var c := Color(1, 1, 0.95).lerp(lush if k < 0.0 else dry, absf(k) * 0.85)
	var farm: float = smoothstep(Layout.TOWN_R0 + 60.0, Layout.TOWN_R1, Vector2(x, z).distance_to(Layout.TC))
	c = c.lerp(c * Color(1.04, 1.0, 0.84), farm)
	c = c.lerp(dry, clampf((h - 3.0) / 6.0, 0.0, 0.5) * farm)
	var bare := 0.0
	if not terrain.in_flat(x, z):
		var sl: float = 1.0 - nrm.y
		bare = smoothstep(0.05, 0.14, sl) * 0.4
		var dn: float = terrain.natural(x, z) - h
		if dn > 0.15:
			bare = maxf(bare, smoothstep(0.15, 0.9, dn) * smoothstep(0.02, 0.08, sl) * 0.9)
		elif dn < -0.3:
			bare = maxf(bare, smoothstep(0.3, 1.5, -dn) * smoothstep(0.035, 0.1, sl) * 0.5)
		if x < Layout.CREEK_XMAX:
			var cs: Vector2 = terrain.creek_closest(x, z)
			if terrain.in_culvert(Vector2(x, z), -0.5):
				pass
			elif cs.x < terrain.CH_TOP:
				bare = maxf(bare, 0.95 * (1.0 - smoothstep(1.7, 2.9, cs.x)))
			elif cs.x < 14.0:
				c = c.lerp(lush, 0.5 * (1.0 - smoothstep(4.0, 14.0, cs.x)))
	return Color(c.r * v, c.g * v, c.b * v * 0.95, clampf(bare, 0.0, 1.0))


# ------------------------------------------------------------------ roads

## Every road: the platted grid (axis-aligned pieces between draped junction squares, crosswalks downtown) and the
## free roads (highways, section roads, subdivision streets: draped strips of any curvature, trimmed at their
## junctions; crossing nodes get a junction disc; cul-de-sacs a turning circle).
func _roads3() -> void:
	var roads: Node3D = ctx.roots["Roads"]
	var ri := 0
	var ji := 0
	var nodes: Dictionary = net["nodes"]
	# grid edges
	for e in net["grid_edges"]:
		var a: Vector2 = e["a"]
		var b: Vector2 = e["b"]
		var dir: Vector2 = (b - a).normalized()
		var ha: float = float(nodes[Vector2i(int(a.x), int(a.y))])
		var hb: float = float(nodes[Vector2i(int(b.x), int(b.y))])
		var hw: float = e["hw"]
		_road_piece(roads, "Road_%03d" % ri, a + dir * ha, b - dir * hb, hw, "road_city" if bool(e["city"]) else "road_suburb", 12.0)
		ri += 1
		_seg(a, b, hw, "city" if bool(e["city"]) else "suburb")
		# carriageway occupancy (cars parked at the kerb ignore it; sidewalks stay free for lamps / trees)
		ctx.occ_add((a + b) * 0.5, Vector2(hw, a.distance_to(b) * 0.5), atan2(dir.x, dir.y), "gridst")
		ctx.paint_rect((a + b) * 0.5, Vector2(hw * 2.0, a.distance_to(b)), atan2(dir.x, dir.y), Color(0.36, 0.36, 0.37))
	# grid junction squares (crosswalks on the downtown ones)
	for k in nodes:
		var key: Vector2i = k
		var c := Vector2(key)
		var half: float = nodes[k]
		var arms: Array = []
		for e in net["grid_edges"]:
			for pair in [[e["a"], e["b"]], [e["b"], e["a"]]]:
				if (pair[0] as Vector2).distance_to(c) < 0.5:
					var d: Vector2 = ((pair[1] as Vector2) - c).normalized()
					if bool(e["city"]):
						arms.append("e" if d.x > 0.5 else "w" if d.x < -0.5 else "s" if d.y > 0.5 else "n")
		_junction3(roads, "Junction_%03d" % ji, c, half, arms)
		ji += 1
	# free-road crossing nodes ("X" ends shared by several roads)
	xnodes.clear()
	for rd in net["roads"]:
		var pts: PackedVector2Array = rd["pts"]
		for which in ["start", "end"]:
			if str(rd[which]) != "X":
				continue
			var p: Vector2 = pts[0] if which == "start" else pts[pts.size() - 1]
			var kx := Vector2i(int(round(p.x)), int(round(p.y)))
			var rr: float = float(xnodes.get(kx, {"r": 0.0})["r"])
			xnodes[kx] = {"c": p, "r": maxf(rr, float(rd["hw"]) + 1.5)}
	for kx in xnodes:
		var xn: Dictionary = xnodes[kx]
		_junction_disc(roads, "Junction_%03d" % ji, xn["c"], float(xn["r"]) + 1.2)
		ji += 1
	for rd in net["roads"]:
		_free_road(roads, rd)
		ri += 1
	# map tint for free roads
	ctx.stats["road_pieces"] = ri
	ctx.stats["junctions"] = ji


## Trim distance at a free road's end.
func _trim(rd: Dictionary, which: String) -> float:
	var t: String = rd[which]
	var pts: PackedVector2Array = rd["pts"]
	var p: Vector2 = pts[0] if which == "start" else pts[pts.size() - 1]
	match t:
		"grid":
			return float(net["nodes"].get(Vector2i(int(p.x), int(p.y)), 4.0))
		"T":
			return float(rd.get(which + "_trim", 4.0)) - 0.05
		"X":
			var xn: Dictionary = xnodes.get(Vector2i(int(round(p.x)), int(round(p.y))), {"r": 6.0})
			return float(xn["r"])
	return 0.0


## Polyline from arc length s0 to s1.
static func sub_poly(pts: PackedVector2Array, s0: float, s1: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	var acc := 0.0
	for k in pts.size() - 1:
		var a: Vector2 = pts[k]
		var b: Vector2 = pts[k + 1]
		var l: float = a.distance_to(b)
		var t0: float = (s0 - acc) / l
		var t1: float = (s1 - acc) / l
		if t1 >= 0.0 and t0 <= 1.0:
			if out.is_empty():
				out.append(a.lerp(b, clampf(t0, 0.0, 1.0)))
			if t1 <= 1.0:
				out.append(a.lerp(b, t1))
				return out
			out.append(b)
		acc += l
	return out


static func poly_len(pts: PackedVector2Array) -> float:
	var l := 0.0
	for k in pts.size() - 1:
		l += pts[k].distance_to(pts[k + 1])
	return l


## Point and unit tangent at arc length s.
static func poly_at(pts: PackedVector2Array, s: float) -> Array:
	var acc := 0.0
	for k in pts.size() - 1:
		var a: Vector2 = pts[k]
		var b: Vector2 = pts[k + 1]
		var l: float = a.distance_to(b)
		if s <= acc + l or k == pts.size() - 2:
			var t: float = clampf((s - acc) / maxf(l, 0.001), 0.0, 1.0)
			return [a.lerp(b, t), (b - a).normalized()]
		acc += l
	return [pts[pts.size() - 1], (pts[pts.size() - 1] - pts[pts.size() - 2]).normalized()]


## Left / right offset outlines of a polyline (mitred joints), offsets measured to the left (+) of travel.
static func offset_poly(pts: PackedVector2Array, off: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	var n := pts.size()
	for i in n:
		var d0: Vector2 = (pts[i] - pts[i - 1]).normalized() if i > 0 else (pts[1] - pts[0]).normalized()
		var d1: Vector2 = (pts[i + 1] - pts[i]).normalized() if i < n - 1 else d0
		var n0 := Vector2(d0.y, -d0.x)
		var n1 := Vector2(d1.y, -d1.x)
		var m: Vector2 = (n0 + n1).normalized()
		var cosh: float = maxf(m.dot(n1), 0.5)
		out.append(pts[i] + m * (off / cosh))
	return out


## Draped strip along a polyline between lateral offsets o0 .. o1 (left positive), UV: x across, y along / span.
func strip(acc, mat: String, pts: PackedVector2Array, o0: float, o1: float, lift: float, span: float = 12.0) -> void:
	if pts.size() < 2:
		return
	var A := offset_poly(pts, o0)
	var B := offset_poly(pts, o1)
	var s := 0.0
	for k in pts.size() - 1:
		var p: Vector2 = pts[k]
		var d: Vector2 = (pts[k + 1] - p).normalized()
		var nl := Vector2(d.y, -d.x)
		var s0: float = s
		var w: float = o1 - o0
		var uv := func(x: float, z: float) -> Vector2:
			var q := Vector2(x, z) - p
			return Vector2((q.dot(nl) - o0) / w, (s0 + q.dot(d)) / span)
		terrain.drape(acc, mat, PackedVector2Array([A[k], A[k + 1], B[k + 1], B[k]]), lift, Vector3.ZERO, uv)
		s += p.distance_to(pts[k + 1])


func _free_road(parent: Node3D, rd: Dictionary) -> void:
	var pts: PackedVector2Array = rd["pts"]
	var L: float = poly_len(pts)
	var t0: float = _trim(rd, "start")
	var t1: float = _trim(rd, "end")
	var hw: float = rd["hw"]
	var core := sub_poly(pts, t0, L - t1)
	for k in pts.size() - 1:
		var a: Vector2 = pts[k]
		var b: Vector2 = pts[k + 1]
		# (subdivision streets are logged as "subdivision": no sidewalks, unlike the grid's "city" / "suburb" streets)
		_seg(a, b, hw, "subdivision" if str(rd["kind"]) in ["suburb", "cds"] else str(rd["kind"]))
		var d: Vector2 = (b - a).normalized()
		ctx.occ_add((a + b) * 0.5, Vector2(hw + 0.4, a.distance_to(b) * 0.5 + 0.5), atan2(d.x, d.y), "road")
		ctx.paint_rect((a + b) * 0.5, Vector2(hw * 2.0, a.distance_to(b) + 1.0), atan2(d.x, d.y),
			Color(0.5, 0.47, 0.42) if str(rd["kind"]) == "country" else Color(0.36, 0.36, 0.37))
	var node := Node3D.new()
	node.name = "Road_" + str(rd["name"])
	node.set_meta("label", str(rd["label"]))
	parent.add_child(node)
	if planning or core.size() < 2:
		return
	var acc = Kit.Acc.new()
	var curb = Kit.Acc.new()
	var kind: String = rd["kind"]
	if kind == "country":
		strip(acc, "gravel", core, -hw, hw, 0.025, 9.0)
	else:
		strip(acc, str(rd["mat"]), core, -hw, hw, 0.025, 12.0)
		if kind != "highway":
			# curb and gutter on subdivision streets
			strip(curb, "concrete", core, hw - 0.35, hw, 0.04, 4.0)
			strip(curb, "concrete", core, -hw, -hw + 0.35, 0.04, 4.0)
	if rd.has("bulb"):
		var bc: Vector2 = rd["bulb"]
		var br: float = rd["bulb_r"]
		var poly := PackedVector2Array()
		for i in 24:
			poly.append(bc + Vector2(cos(TAU * float(i) / 24.0), sin(TAU * float(i) / 24.0)) * br)
		terrain.drape(acc, "asphalt", poly, 0.03)
		var isl := PackedVector2Array()
		for i in 16:
			isl.append(bc + Vector2(cos(TAU * float(i) / 16.0), sin(TAU * float(i) / 16.0)) * 2.2)
		terrain.drape(curb, "grass", isl, 0.14)
		for i in 16:
			var a2: Vector2 = isl[i]
			var b2: Vector2 = isl[(i + 1) % 16]
			terrain.drape_wall(curb, "concrete", a2, b2, 0.0, 0.16, (a2 + b2) * 0.5 - bc)
	var mi: MeshInstance3D = ctx.mesh_node(node, "Surface", acc, 0.0)
	if mi != null:
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var cm: MeshInstance3D = ctx.mesh_node(node, "Curb", curb, 0.0)
	if cm != null:
		cm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func _junction3(parent: Node3D, name: String, c: Vector2, half: float, crosswalks: Array) -> void:
	var node := Node3D.new()
	node.name = name
	node.position = Vector3(c.x, 0, c.y)
	parent.add_child(node)
	if planning:
		return
	var acc = Kit.Acc.new()
	var o := Vector3(c.x, 0, c.y)
	terrain.drape(acc, "asphalt", PackedVector2Array([c + Vector2(-half, -half), c + Vector2(half, -half), c + Vector2(half, half), c + Vector2(-half, half)]), 0.03, o)
	for arm in crosswalks:
		var dir: Vector2 = {"n": Vector2(0, -1), "s": Vector2(0, 1), "e": Vector2(1, 0), "w": Vector2(-1, 0)}[arm]
		var side := Vector2(-dir.y, dir.x)
		var k := -half + 0.6
		while k < half - 0.6:
			_paint3(acc, c + dir * (half + 0.4) + side * k, c + dir * (half + 2.8) + side * (k + 0.5), o)
			k += 1.0
		_paint3(acc, c + dir * (half + 3.2) - side * 0.15, c + dir * (half + 3.6) - side * (half - 0.3), o)
	var mi: MeshInstance3D = ctx.mesh_node(node, "Surface", acc, 0.0)
	if mi != null:
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func _paint3(acc, p0: Vector2, p1: Vector2, o: Vector3) -> void:
	var lo := p0.min(p1)
	var hi := p0.max(p1)
	terrain.drape(acc, "paint_line", PackedVector2Array([lo, Vector2(hi.x, lo.y), hi, Vector2(lo.x, hi.y)]), 0.04, o)


func _junction_disc(parent: Node3D, name: String, c: Vector2, r: float) -> void:
	var node := Node3D.new()
	node.name = name
	node.position = Vector3(c.x, 0, c.y)
	parent.add_child(node)
	ctx.paint_rect(c, Vector2(r * 1.6, r * 1.6), 0.0, Color(0.36, 0.36, 0.37))
	if planning:
		return
	var acc = Kit.Acc.new()
	var poly := PackedVector2Array()
	for i in 20:
		poly.append(c + Vector2(cos(TAU * float(i) / 20.0), sin(TAU * float(i) / 20.0)) * r)
	terrain.drape(acc, "asphalt", poly, 0.032, Vector3(c.x, 0, c.y))
	var mi: MeshInstance3D = ctx.mesh_node(node, "Surface", acc, 0.0)
	if mi != null:
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


# ------------------------------------------------------------------ grid blocks + sidewalks

## Outer rect of grid cell (i, j) (between the road edges) and the sidewalk width on each side (n, s, w, e).
func cell_outer(cell: Vector2i) -> Rect2:
	var hw := _cell_hw(cell)
	var x0: float = float(Layout.GX[cell.x]) + float(hw["w"])
	var x1: float = float(Layout.GX[cell.x + 1]) - float(hw["e"])
	var z0: float = float(Layout.GZ[cell.y]) + float(hw["n"])
	var z1: float = float(Layout.GZ[cell.y + 1]) - float(hw["s"])
	return Rect2(x0, z0, x1 - x0, z1 - z0)


func _cell_hw(cell: Vector2i) -> Dictionary:
	var x0: float = Layout.GX[cell.x]
	var x1: float = Layout.GX[cell.x + 1]
	var z0: float = Layout.GZ[cell.y]
	var z1: float = Layout.GZ[cell.y + 1]
	var out := {}
	for side in ["n", "s", "w", "e"]:
		var mid: Vector2 = {"n": Vector2((x0 + x1) * 0.5, z0), "s": Vector2((x0 + x1) * 0.5, z1), "w": Vector2(x0, (z0 + z1) * 0.5), "e": Vector2(x1, (z0 + z1) * 0.5)}[side]
		var city: bool = Layout.is_city_edge(mid)
		out[side] = Layout.CW if city else Layout.SW
		out[side + "_walk"] = Layout.CSW if city else Layout.SSW
	return out


## Lot inside the sidewalks of cell (i, j).
func cell_lot(cell: Vector2i) -> Rect2:
	var o := cell_outer(cell)
	var hw := _cell_hw(cell)
	return Rect2(o.position.x + float(hw["w_walk"]), o.position.y + float(hw["n_walk"]),
		o.size.x - float(hw["w_walk"]) - float(hw["e_walk"]), o.size.y - float(hw["n_walk"]) - float(hw["s_walk"]))


func _grid_sidewalks() -> void:
	var parent: Node3D = ctx.roots["Sidewalks"]
	for c in Layout.CELLS:
		var cell: Vector2i = c
		var o := cell_outer(cell)
		var hw := _cell_hw(cell)
		var wn: float = hw["n_walk"]
		var ws: float = hw["s_walk"]
		var ww: float = hw["w_walk"]
		var we: float = hw["e_walk"]
		var nm := "Block_%d_%d" % [cell.x, cell.y]
		var rs := [["_n", Rect2(o.position.x, o.position.y, o.size.x, wn), "z", 1.0],
			["_s", Rect2(o.position.x, o.end.y - ws, o.size.x, ws), "z", -1.0],
			["_w", Rect2(o.position.x, o.position.y + wn, ww, o.size.y - wn - ws), "x", 1.0],
			["_e", Rect2(o.end.x - we, o.position.y + wn, we, o.size.y - wn - ws), "x", -1.0]]
		for e in rs:
			var r: Rect2 = e[1]
			# downtown (level plat): 8 cm kerbed slabs; elsewhere graded 6 cm strips named Sub_* as Dead Acres 2's
			var dt: bool = is_downtown(r.get_center()) and is_downtown(r.position) and is_downtown(r.end)
			_sidewalk_strip(parent, (nm if dt else "Sub_" + nm) + str(e[0]), r, str(e[2]), float(e[3]), SIDEWALK_H if dt else 0.06)


## Street trees in grates on a block's sidewalks (1 m in from the kerb) on the given sides (n s w e).
func street_trees3(cell: Vector2i, sides: String, k0: int = 0) -> void:
	var o := cell_outer(cell)
	var forest: Node3D = ctx.roots["Forest"]
	var k := k0
	for t in [0.12, 0.5, 0.88]:
		var pts: Array = []
		if sides.contains("n"): pts.append(Vector2(lerpf(o.position.x, o.end.x, t), o.position.y + 1.0))
		if sides.contains("s"): pts.append(Vector2(lerpf(o.position.x, o.end.x, t), o.end.y - 1.0))
		if sides.contains("w"): pts.append(Vector2(o.position.x + 1.0, lerpf(o.position.y, o.end.y, t)))
		if sides.contains("e"): pts.append(Vector2(o.end.x - 1.0, lerpf(o.position.y, o.end.y, t)))
		for q in pts:
			var w: Node3D = Rural.tree(self, forest, q, Rural.STREET_TREES[k % Rural.STREET_TREES.size()], 6.0 + float(k % 3) * 0.6, float(k) * 1.3, "tree", 1.3)
			if w != null and is_downtown(q):
				var acc = Kit.Acc.new()
				acc.aabb("metal_dark", Vector3(-0.6, SIDEWALK_H - 0.005, -0.6), Vector3(0.6, SIDEWALK_H + 0.01, 0.6))
				ctx.mesh_node(w, "Grate", acc, 90.0)
			k += 1


## Cars parked at the kerb of a block side (parking lane of the street outside it), facing traffic (right-hand).
func kerb_cars3(cell: Vector2i, side: String, kinds: Array, offsets: Array) -> void:
	var o := cell_outer(cell)
	for i in kinds.size():
		var t: float = float(offsets[i])
		var p: Vector2
		var dir: Vector2
		match side:
			"n":
				p = Vector2(lerpf(o.position.x + 6.0, o.end.x - 6.0, t), o.position.y - 1.25); dir = Vector2(1, 0)
			"s":
				p = Vector2(lerpf(o.position.x + 6.0, o.end.x - 6.0, t), o.end.y + 1.25); dir = Vector2(-1, 0)
			"w":
				p = Vector2(o.position.x - 1.25, lerpf(o.position.y + 6.0, o.end.y - 6.0, t)); dir = Vector2(0, -1)
			_:
				p = Vector2(o.end.x + 1.25, lerpf(o.position.y + 6.0, o.end.y - 6.0, t)); dir = Vector2(0, 1)
		car(str(kinds[i]), p, yaw_to(dir), ["gridst"])


# ------------------------------------------------------------------ street furniture

## Street lamp as Dead Acres 2's (gen_world2._lamp), except its arm may reach out over the carriageway (the grid's
## "gridst" and the free roads' "road" occupancy).
func _lamp(parent: Node3D, p: Vector2, to_road: Vector2, i: int) -> void:
	var yaw: float = atan2(-to_road.x, -to_road.y)
	var base_y: float = height(p.x, p.y) + (SIDEWALK_H if is_downtown(p) else 0.06)
	var w: Node3D = ctx.place(parent, K + "city-kit-roads/light-square.glb", Vector3(p.x, base_y, p.y), yaw,
		{"h": 7.0, "col": "box", "col_size": Vector3(0.3, 7.0, 0.3), "col_off": Vector3(0, 0, 0.0), "name": "Lamp_%d" % i, "occ": "street", "vis": 260.0,
		"ignore": ["gridst", "road"]})
	if w == null:
		return
	var head_local := Vector3(0, LAMP_HEAD_Y, LAMP_HEAD_Z)
	var head: Vector3 = w.transform * head_local
	var b := Basis(Vector3.UP, yaw)
	lens_acc.box("lamp_lens", head + Vector3(0, -0.06, 0), Vector3(0.32, 0.05, 0.62), b)
	var pc := Vector2(head.x, head.z)
	var r := 5.5
	terrain.drape(pool_acc, "lamp_pool", PackedVector2Array([Vector2(pc.x - r, pc.y - r), Vector2(pc.x + r, pc.y - r), Vector2(pc.x + r, pc.y + r), Vector2(pc.x - r, pc.y + r)]),
		0.11, Vector3.ZERO, func(x: float, z: float) -> Vector2: return Vector2((x - pc.x + r) / (2.0 * r), (z - pc.y + r) / (2.0 * r)))
	var sl := SpotLight3D.new()
	sl.name = "Light"
	sl.position = head_local + Vector3(0, -0.15, 0)
	sl.rotation = Vector3(-PI * 0.5, 0, 0)
	sl.spot_range = 13.0
	sl.spot_angle = 58.0
	sl.spot_attenuation = 0.9
	sl.light_energy = 3.2
	sl.light_color = Color(1.0, 0.82, 0.58)
	sl.light_specular = 0.2
	sl.shadow_enabled = false
	sl.visible = false
	sl.add_to_group("w2_street_light", true)
	w.add_child(sl)
	ctx.stats["street_light_nodes"] = int(ctx.stats.get("street_light_nodes", 0)) + 1


func _street_furniture3() -> void:
	var lights: Node3D = ctx.roots["StreetLights"]
	var tl: Node3D = ctx.roots["TrafficLights"]
	var signs: Node3D = ctx.roots["Signs"]
	var n := 0
	# grid: lamps on every block side, 0.7 m in from the kerb (two per side downtown, one in the old town)
	for c in Layout.CELLS:
		var cell: Vector2i = c
		var o := cell_outer(cell)
		var city: bool = is_downtown(o.get_center())
		var ts: Array = [0.25, 0.75] if city else [0.5]
		for t in ts:
			_lamp(lights, Vector2(lerpf(o.position.x, o.end.x, t), o.position.y + 0.7), Vector2(0, -1), n)
			n += 1
			_lamp(lights, Vector2(lerpf(o.position.x, o.end.x, 1.0 - t) + 1.5, o.end.y - 0.7), Vector2(0, 1), n)
			n += 1
			if city or cell.x == 0:
				_lamp(lights, Vector2(o.position.x + 0.7, lerpf(o.position.y, o.end.y, t) + 1.5), Vector2(-1, 0), n)
				n += 1
				_lamp(lights, Vector2(o.end.x - 0.7, lerpf(o.position.y, o.end.y, 1.0 - t)), Vector2(1, 0), n)
				n += 1
	# free roads in town: lamps along subdivision streets and the US-34 strip (alternating sides, ~46 m)
	for rd in net["roads"]:
		var kind: String = rd["kind"]
		var pts: PackedVector2Array = rd["pts"]
		var L: float = poly_len(pts)
		var step := 46.0
		var on_strip: bool = str(rd["name"]) == "US34_E"
		if kind != "suburb" and kind != "cds" and not on_strip:
			continue
		var s := 14.0
		var side := 1.0
		while s < L - 8.0:
			var pa: Array = poly_at(pts, s)
			var p: Vector2 = pa[0]
			if on_strip and p.x > Layout.STRIP.end.x + 20.0:
				break
			var dl := Vector2((pa[1] as Vector2).y, -(pa[1] as Vector2).x)
			var q: Vector2 = p + dl * side * (float(rd["hw"]) + 1.3)
			_lamp(lights, q, -dl * side, n)
			n += 1
			side = -side if not on_strip else side
			s += step if not on_strip else 32.0
			if on_strip and side > 0.0 and s >= L - 8.0:
				break
		if on_strip:
			var s2 := 30.0
			while s2 < L - 8.0:
				var pb: Array = poly_at(pts, s2)
				var p2: Vector2 = pb[0]
				if p2.x > Layout.STRIP.end.x + 20.0:
					break
				var dl2 := Vector2((pb[1] as Vector2).y, -(pb[1] as Vector2).x)
				_lamp(lights, p2 - dl2 * (float(rd["hw"]) + 1.3), dl2, n)
				n += 1
				s2 += 32.0
	# traffic lights at the four corners of the courthouse square and where US-34 crosses Iowa 5 (Clinton St)
	var ti := 0
	for cc in [Vector2(-100, -80), Vector2(-40, -80), Vector2(-100, -20), Vector2(-40, -20), Vector2(-40, 40)]:
		var c2: Vector2 = cc
		var half: float = float(net["nodes"].get(Vector2i(int(c2.x), int(c2.y)), 6.0))
		for d in [Vector2(0, -1), Vector2(0, 1), Vector2(1, 0), Vector2(-1, 0)]:
			var heading: Vector2 = -d
			var right := Vector2(-heading.y, heading.x)
			var pos: Vector2 = c2 + d * (half + 0.8) + right * (half + 0.8)
			ctx.place(tl, K + "city-kit-roads/traffic-light.glb", Vector3(pos.x, height(pos.x, pos.y) + SIDEWALK_H, pos.y), yaw_to(heading) + PI,
				{"h": 4.6, "col": "box", "col_size": Vector3(0.35, 4.6, 0.35), "name": "TrafficLight_%d" % ti, "occ": "street", "vis": 220.0, "ignore": ["gridst", "road"]})
			ti += 1
	# stop signs where side streets meet a through road (T ends) and on the section roads at the crossings
	var si := 0
	for rd in net["roads"]:
		var pts2: PackedVector2Array = rd["pts"]
		for which in ["start", "end"]:
			var t: String = rd[which]
			if t != "T" and t != "X" and t != "grid":
				continue
			if t == "grid" and str(rd["kind"]) == "highway":
				continue
			var p0: Vector2 = pts2[0] if which == "start" else pts2[pts2.size() - 1]
			var p1: Vector2 = pts2[1] if which == "start" else pts2[pts2.size() - 2]
			var heading2: Vector2 = (p0 - p1).normalized()
			var right2 := Vector2(-heading2.y, heading2.x)
			var back: float = _trim(rd, which) + 1.6
			var sp: Vector2 = p0 - heading2 * back + right2 * (float(rd["hw"]) + 1.0)
			var w: Node3D = ctx.place(signs, K + "city-kit-roads/road-sign-stop.glb", Vector3(sp.x, height(sp.x, sp.y) + 0.06, sp.y), yaw_to(heading2) + PI,
				{"h": 2.4, "col": "box", "col_size": Vector3(0.2, 2.4, 0.2), "name": "Stop_%d" % si, "occ": "street", "vis": 150.0, "ignore": ["gridst", "road"]})
			if w != null:
				si += 1
				# street name blade on the same corner
				_name_sign(signs, sp + heading2 * 0.0 - right2 * 0.0, str(rd["label"]), yaw_to(right2), si)
	# utility poles along the country roads and highways outside town
	for rd in net["roads"]:
		var kind2: String = rd["kind"]
		if kind2 != "country" and kind2 != "highway":
			continue
		_power_line(lights, rd)
	ctx.stats["street_lights"] = n
	ctx.stats["traffic_lights"] = ti
	ctx.stats["stop_signs"] = si
	_lamp_meshes()


func _name_sign(parent: Node3D, p: Vector2, text: String, yaw: float, i: int) -> void:
	if planning:
		return
	var lab := Label3D.new()
	lab.name = "StreetName_%d" % i
	lab.text = text
	lab.font_size = 40
	lab.pixel_size = 0.006
	lab.outline_size = 0
	lab.modulate = Color(0.95, 0.97, 0.95)
	lab.double_sided = true
	lab.position = Vector3(p.x, height(p.x, p.y) + 2.75, p.y)
	lab.rotation.y = yaw
	lab.visibility_range_end = 45.0
	var acc = Kit.Acc.new()
	var bw: float = 0.12 + 0.024 * float(text.length())
	acc.box("sign_green", Vector3(p.x, height(p.x, p.y) + 2.75, p.y), Vector3(bw, 0.2, 0.03), Basis(Vector3.UP, yaw))
	var nd := Node3D.new()
	nd.name = "NameBlade_%d" % i
	parent.add_child(nd)
	ctx.mesh_node(nd, "Mesh", acc, 60.0)
	nd.add_child(lab)


## Wooden utility poles (cross-arm, three wires) along a road outside the platted town, 3 m off the shoulder.
func _power_line(parent: Node3D, rd: Dictionary) -> void:
	var pts: PackedVector2Array = rd["pts"]
	var L: float = poly_len(pts)
	var acc = Kit.Acc.new()
	var cols: Array = []
	var prev: Array = []
	var s := 10.0
	var off: float = float(rd["hw"]) + 2.6
	var placed := 0
	while s < L - 4.0:
		var pa: Array = poly_at(pts, s)
		var p: Vector2 = pa[0]
		var d: Vector2 = pa[1]
		var dl := Vector2(d.y, -d.x)
		var q: Vector2 = p + dl * off
		var ok: bool = maxf(absf(q.x), absf(q.y)) < WALL - 2.0 and not is_downtown(q, -30.0) \
			and Vector2(q).distance_to(Layout.TC) > 230.0 and road_edge_dist(q.x, q.y) > 1.2
		if ok and ctx.occ_free({"c": q, "half": Vector2(0.4, 0.4), "yaw": 0.0, "tag": "pole"}, ["z", "lawn", "field", "canopy", "tree", "bush", "pad", "farmyard"]):
			var y: float = height(q.x, q.y)
			acc.cylinder("boards_grey", q.x, q.y, y - 0.3, y + 8.6, 0.13, 8, true)
			var arm := Vector3(dl.x, 0, dl.y)
			var top := Vector3(q.x, y + 8.0, q.y)
			acc.box("boards_grey", top, Vector3(0.12, 0.12, 1.8), Basis(Vector3.UP, atan2(arm.x, arm.z)))
			var ends: Array = [top - arm * 0.8 + Vector3(0, 0.12, 0), top + Vector3(0, 0.12, 0), top + arm * 0.8 + Vector3(0, 0.12, 0)]
			for e in ends:
				acc.box("sign_white", e, Vector3(0.07, 0.14, 0.07))
			if prev.size() == 3 and (prev[1] as Vector3).distance_to(ends[1]) < 45.0:
				for k in 3:
					var a: Vector3 = prev[k]
					var b: Vector3 = ends[k]
					var mid := (a + b) * 0.5 - Vector3(0, 0.35, 0)
					var length: float = a.distance_to(b)
					acc.box("metal_dark", (a + mid) * 0.5, Vector3(0.025, 0.025, length * 0.5), Basis.looking_at((mid - a).normalized(), Vector3.UP))
					acc.box("metal_dark", (mid + b) * 0.5, Vector3(0.025, 0.025, length * 0.5), Basis.looking_at((b - mid).normalized(), Vector3.UP))
			prev = ends
			cols.append([Vector3(q.x, y + 4.0, q.y), Vector3(0.3, 8.6, 0.3), Basis.IDENTITY])
			ctx.occ_add(q, Vector2(0.3, 0.3), 0.0, "street")
			placed += 1
		else:
			prev = []
		s += 34.0
	if placed == 0:
		return
	var line := Node3D.new()
	line.name = "PowerLine_" + str(rd["name"])
	parent.add_child(line)
	ctx.mesh_node(line, "Mesh", acc, 0.0)
	ctx.collision_body(line, "Collision", cols)


# ------------------------------------------------------------------ boundary

func _boundary3() -> void:
	var b: Node3D = ctx.roots["Boundary"]
	var hgt := 80.0
	var t := 4.0
	var specs := [["Wall_N", Vector3(0, hgt * 0.5 - 10.0, -WALL - t * 0.5), Vector3(2 * WALL + 2 * t, hgt, t)],
		["Wall_S", Vector3(0, hgt * 0.5 - 10.0, WALL + t * 0.5), Vector3(2 * WALL + 2 * t, hgt, t)],
		["Wall_W", Vector3(-WALL - t * 0.5, hgt * 0.5 - 10.0, 0), Vector3(t, hgt, 2 * WALL + 2 * t)],
		["Wall_E", Vector3(WALL + t * 0.5, hgt * 0.5 - 10.0, 0), Vector3(t, hgt, 2 * WALL + 2 * t)]]
	for sp in specs:
		var body := StaticBody3D.new()
		body.name = str(sp[0])
		body.position = sp[1]
		body.collision_layer = 1
		body.collision_mask = 0
		body.set_meta("boundary", true)
		var cs := CollisionShape3D.new()
		cs.name = "Shape"
		cs.shape = ctx.box_shape(sp[2])
		body.add_child(cs)
		b.add_child(body)
	# barricades across every road that runs off the map, 4 m inside the wall, and a ROAD CLOSED board
	var bi := 0
	for rd in net["roads"]:
		var pts: PackedVector2Array = rd["pts"]
		for which in ["start", "end"]:
			if str(rd[which]) != "edge":
				continue
			var pp: PackedVector2Array = pts if which == "end" else _rev(pts)
			# arc length where the road crosses WALL - 4
			var L: float = poly_len(pp)
			var s := 0.0
			while s < L and maxf(absf((poly_at(pp, s)[0] as Vector2).x), absf((poly_at(pp, s)[0] as Vector2).y)) < WALL - 4.0:
				s += 0.5
			var pa: Array = poly_at(pp, s)
			var p: Vector2 = pa[0]
			var d: Vector2 = pa[1]
			var dl := Vector2(d.y, -d.x)
			var yaw: float = atan2(d.x, d.y) + PI * 0.5
			for k in [-1.5, 1.5]:
				var q: Vector2 = p + dl * k
				ctx.place(b, K + "city-kit-roads/construction-barrier.glb", Vector3(q.x, height(q.x, q.y), q.y), yaw,
					{"h": 1.0, "col": "box", "name": "Barrier_%d" % bi})
				bi += 1
			var sp2: Vector2 = p - d * 2.0 + dl * (float(rd["hw"]) + 1.8)
			_closed_sign(b, "RoadClosed_%d" % bi, sp2, atan2(-d.x, -d.y))
			var lq: Vector2 = p - d * 2.0 - dl * (float(rd["hw"]) + 1.4)
			ctx.place(b, K + "city-kit-roads/construction-light.glb", Vector3(lq.x, height(lq.x, lq.y), lq.y), atan2(-d.x, -d.y),
				{"h": 1.3, "col": "box", "name": "BarrierLight_%d" % bi})


static func _rev(p: PackedVector2Array) -> PackedVector2Array:
	var o := p.duplicate()
	o.reverse()
	return o


# ------------------------------------------------------------------ zombies

func _zombie_spawns() -> void:
	var r := RandomNumberGenerator.new()
	r.seed = 99
	var pts: Array = []
	var tries := 0
	while pts.size() < ZOMBIE_MARKERS and tries < 80000:
		tries += 1
		var x := r.randf_range(-WALL + 8.0, WALL - 8.0)
		var z := r.randf_range(-WALL + 8.0, WALL - 8.0)
		var d: float = Vector2(x, z).distance_to(Layout.TC)
		# density: business district / strip dense, residential medium, farmland sparse
		var zone_ok: bool = is_downtown(Vector2(x, z)) or (d < 330.0 and r.randf() < 0.6) or (r.randf() < 0.22)
		if not zone_ok:
			continue
		if Vector2(x, z).distance_to(spawn_center) < 45.0:
			continue
		var rect := {"c": Vector2(x, z), "half": Vector2(1.2, 1.2), "yaw": 0.0, "tag": "z"}
		if not ctx.occ_free(rect, ["pad", "z", "field", "lawn", "gridst"]):
			continue
		var ok := true
		for p in pts:
			if (p as Vector2).distance_to(Vector2(x, z)) < 9.0:
				ok = false
				break
		if not ok:
			continue
		pts.append(Vector2(x, z))
	for i in pts.size():
		var p2: Vector2 = pts[i]
		ctx.zombie_spawns.append({"pos": Vector3(p2.x, height(p2.x, p2.y), p2.y), "yaw": r.randf() * TAU, "roll": r.randf(), "seed": r.randi() % 100000 + 1})

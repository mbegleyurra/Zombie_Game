extends RefCounted
## Dead Acres 2 world generator (bake-only, deterministic). Builds the whole world as plain nodes under seven
## sub-scene roots (Terrain, Roads, Buildings, Vegetation, Props, Vehicles, Markers); tools/bake_world2.gd saves them.
##
## Layout (metres, +X east, +Z south, map edge = invisible wall at +-450, terrain to +-480):
##   City centre   6 x 6 blocks between streets at x, z = -180 .. 180 every 60 m (12 m avenues, 3 m sidewalks); the
##                 original 4 x 4 landmark blocks in the middle (block offset BO = 1), 20 new blocks round them
##   Suburbs       186..286 m: avenues continue outward, a middle ring street at +-245 and the ring road at +-282,
##                 houses on 24 x 25 m lots in three rows (facing the city edge street, both sides of the middle ring)
##   Farmland      outside the ring: country roads (x = 0, z = 0) to the edge, 8 farmsteads, fields, woods, creek
## Landmarks per block (bx, bz from north-west): see _city_blocks / _city_ring_blocks.

const Kit = preload("res://tools/worldgen2/w2_kit.gd")
const Ctx = preload("res://tools/worldgen2/w2_ctx.gd")
const Plans = preload("res://tools/worldgen2/w2_plans.gd")
const Bld = preload("res://tools/worldgen2/w2_building.gd")
const Rural = preload("res://tools/worldgen2/w2_rural.gd")
const Terrain = preload("res://tools/worldgen2/w2_terrain.gd")
const VehicleScript = preload("res://scripts/vehicles/vehicle.gd")

const HALF := 480.0
const WALL := 450.0
const CITY := [-180.0, -120.0, -60.0, 0.0, 60.0, 120.0, 180.0]
const CITY_EDGE := 180.0   # the outermost avenues (city edge streets)
const BO := 1              # block offset of the original 4 x 4 landmark core inside the 6 x 6 grid
const CW := 6.0        # city avenue half width
const CSW := 3.0       # city sidewalk width
const MID := 245.0     # middle suburban ring street (houses on both sides)
const RING := 282.0
const SW := 4.0        # suburban street half width
const SSW := 2.0       # suburban sidewalk width
const COUNTRY := 3.5   # country road half width
const SIDEWALK_H := 0.08
const K := "res://assets/kenney/"
const KF := "res://assets/kaykit/forest/KayKit_Forest_Nature_Pack_1.0_FREE/Assets/gltf/"

var ctx
var terrain                    # W2Terrain: natural ground, road profiles, pads -> the graded heightfield
var planning := false          # first pass: lay the world out only to record the pads / ramps the ground needs
var site_h := NAN              # level of the pad the next buildings stand on (house lot, farmstead, corner square)
var road_segs: Array = []      # [ax, az, bx, bz, half_width, type]
var loc_id: int = 0
var spawn_center := Vector2.ZERO
var car_count: int = 0
var sidewalk_log: Array = []   # every sidewalk strip laid: {name, rect: Rect2, road: Vector2 (unit, toward its street)}
var walk_log: Array = []       # sidewalk-paved pads (house walks, park paths ...): {name, rect: Rect2 (bounds)}
const PAD_MARGIN := 2.0        # level ground kept round every building (doors open onto it)


## Two passes over the same deterministic layout: the planning pass records every building pad, farmstead, driveway
## and lane; the terrain designer then grades the ground for them (and for the road profiles), and the real pass
## builds everything on that ground.
func generate():
	terrain = Terrain.new()
	terrain.setup(self)
	planning = true
	terrain.recording = true
	_layout()
	for n in ["Terrain", "Roads", "Buildings", "Vegetation", "Props", "Vehicles", "Markers"]:
		(ctx.roots[n] as Node).free()
	terrain.recording = false
	terrain.solve()
	print("[W2] terrain: %d constraints, solved in %d ms, road max grade %.1f %%, max cut %.2f m, max fill %.2f m" % [
		terrain.cons.size(), int(terrain.stats.get("solve_ms", 0)), float(terrain.stats["road_max_grade"]) * 100.0,
		float(terrain.stats["road_max_cut"]), float(terrain.stats["road_max_fill"])])
	planning = false
	_layout()
	_terrain()
	_zombie_spawns()
	_markers()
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
	for n in ["Sidewalks", "StreetLights", "TrafficLights", "Signs", "Parking", "Fences", "Fields", "Dressing", "Boundary"]:
		var g := Node3D.new()
		g.name = n
		ctx.roots["Props"].add_child(g)
		ctx.roots[n] = g
	_roads()
	_city_sidewalks()
	_city_blocks()
	Rural.suburbs(self)
	Rural.creek_occ(self)
	Rural.farms(self)
	_street_furniture()
	Rural.woods(self)
	Rural.creek(self)
	_boundary()
	# sidewalk layout record for the checks (tests/t_world2.gd, tools/worldgen2/w2_sidewalks.gd)
	var swr: Node3D = ctx.roots["Sidewalks"]
	swr.set_meta("streets", road_segs.duplicate(true))
	swr.set_meta("walks", walk_log.map(func(w): return [w["name"], w["rect"]]))
	swr.set_meta("layout", {"ring": RING, "city_edge": float(CITY[CITY.size() - 1]), "wall": WALL})


# ------------------------------------------------------------------ terrain

## Ground height: the graded heightfield (tools/worldgen2/w2_terrain.gd) on the terrain mesh's own triangles, so
## anything placed with it sits exactly on the baked ground. Downtown is level at 0; roads follow their profiles.
func height(x: float, z: float) -> float:
	return terrain.sample(x, z)


static func in_downtown(p: Vector2, margin: float = 0.0) -> bool:
	return maxf(absf(p.x), absf(p.y)) <= Terrain.DOWNTOWN - margin


## Level, graded-at-0 town centre test the builders use (virtual: tools/worldgen3/gen_world3.gd has its own plat).
func is_downtown(p: Vector2, margin: float = 0.0) -> bool:
	return in_downtown(p, margin)


const CHUNK := 64.0
const STEP := 2.0


func _terrain() -> void:
	var root: Node3D = ctx.roots["Terrain"]
	var n_chunks: int = int(HALF * 2.0 / CHUNK)
	var cells: int = int(CHUNK / STEP)
	var mat: Material = Kit.mat("terrain")
	for cz in n_chunks:
		for cx in n_chunks:
			var ox: float = -HALF + float(cx) * CHUNK
			var oz: float = -HALF + float(cz) * CHUNK
			var gi0: int = cx * cells
			var gj0: int = cz * cells
			var verts := PackedVector3Array()
			var norms := PackedVector3Array()
			var cols := PackedColorArray()
			var uvs := PackedVector2Array()
			var uv2s := PackedVector2Array()   # x = how deep a cut this vertex is (shader: stones on cut faces)
			var idx := PackedInt32Array()
			for j in cells + 1:
				for i in cells + 1:
					var x: float = ox + float(i) * STEP
					var z: float = oz + float(j) * STEP
					var y: float = terrain.vertex(gi0 + i, gj0 + j)
					var nrm: Vector3 = terrain.vertex_normal(gi0 + i, gj0 + j)
					norms.append(nrm)
					cols.append(_ground_tint(x, z, nrm))
					uvs.append(Vector2(x, z) / 4.0)
					uv2s.append(Vector2(clampf((terrain.natural(x, z) - y) / 1.5, 0.0, 1.0) if maxf(absf(x), absf(z)) > Terrain.FLAT else 0.0, 0.0))
					verts.append(Vector3(x - ox - CHUNK * 0.5, y, z - oz - CHUNK * 0.5))
			for j in cells:
				for i in cells:
					var a: int = j * (cells + 1) + i
					var b: int = a + 1
					var c: int = a + cells + 1
					var d: int = c + 1
					if terrain.holes.has(Vector2i(gi0 + i, gj0 + j)):
						continue   # behind a culvert headwall: its cover slab closes the hole (w2_rural._culvert)
					# clockwise as seen from above (Godot front face); split along b-c (W2Terrain.sample matches)
					idx.append_array([a, b, c, b, d, c])
			var arrays := []
			arrays.resize(Mesh.ARRAY_MAX)
			arrays[Mesh.ARRAY_VERTEX] = verts
			arrays[Mesh.ARRAY_NORMAL] = norms
			arrays[Mesh.ARRAY_COLOR] = cols
			arrays[Mesh.ARRAY_TEX_UV] = uvs
			arrays[Mesh.ARRAY_TEX_UV2] = uv2s
			arrays[Mesh.ARRAY_INDEX] = idx
			var plain := ArrayMesh.new()
			plain.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
			# LODs for distant chunks (same vertices, simplified index lists)
			var im := ImporterMesh.new()
			im.add_surface(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, mat)
			im.generate_lods(25.0, 60.0, [])
			var mesh: ArrayMesh = im.get_mesh()
			if mesh == null or mesh.get_surface_count() == 0:
				mesh = plain
			mesh.surface_set_material(0, mat)
			var mi := MeshInstance3D.new()
			mi.name = "Chunk_%d_%d" % [cx, cz]
			mi.mesh = ctx.save_mesh(mesh, "terrain")
			mi.position = Vector3(ox + CHUNK * 0.5, 0, oz + CHUNK * 0.5)
			root.add_child(mi)
			var body := StaticBody3D.new()
			body.name = "Collision"
			var cs := CollisionShape3D.new()
			cs.name = "Shape"
			var shape: Shape3D = plain.create_trimesh_shape()
			DirAccess.make_dir_recursive_absolute(Ctx.RES + "shapes")
			var sp: String = Ctx.RES + "shapes/terrain_%d_%d.res" % [cx, cz]
			ResourceSaver.save(shape, sp, ResourceSaver.FLAG_COMPRESS)
			cs.shape = load(sp)
			body.add_child(cs)
			mi.add_child(body)


## Vertex colour for the ground shader (assets/world2/terrain2.gdshader): RGB tints the grass (lush, greener in
## hollows and along the creek, drier / yellower on rises, ridge tops and the farmland), A = bare earth weight
## (steep banks, fresh cuts / fills along roads and pads, the creek's muddy banks). The shader adds slope-based
## dirt / rock on top, per pixel.
var _hblur := PackedFloat32Array()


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
	var m: float = maxf(absf(x), absf(z))
	var lush := Color(0.86, 0.95, 0.8)
	var dry := Color(1.1, 1.0, 0.7)
	var k: float = clampf(hrel / 0.8, -1.0, 1.0)
	var c := Color(1, 1, 0.95).lerp(lush if k < 0.0 else dry, absf(k) * 0.85)
	if m > RING + 7.0:
		c = c * Color(1.04, 1.0, 0.84)                                # drier farmland grass
		c = c.lerp(dry, clampf((h - 3.0) / 6.0, 0.0, 0.5))            # higher = drier
	var bare := 0.0
	if m > Terrain.FLAT:
		var sl: float = 1.0 - nrm.y
		bare = smoothstep(0.05, 0.14, sl) * 0.4
		var dn: float = terrain.natural(x, z) - h
		# earthworks: cut faces (road / pad cuts) are raw soil and broken stone; fills have turf back on them with
		# worn bare patches (the shader breaks both up with noise)
		if dn > 0.15:
			bare = maxf(bare, smoothstep(0.15, 0.9, dn) * smoothstep(0.02, 0.08, sl) * 0.9)
		elif dn < -0.3:
			bare = maxf(bare, smoothstep(0.3, 1.5, -dn) * smoothstep(0.035, 0.1, sl) * 0.5)
		if x > Terrain.CREEK_X:
			var cs: Vector2 = terrain.creek_closest(x, z)
			if terrain.in_culvert(Vector2(x, z), -0.5):
				pass   # over a culvert barrel: road embankment, no creek mud
			elif cs.x < terrain.CH_TOP:
				bare = maxf(bare, 0.95 * (1.0 - smoothstep(1.7, 2.9, cs.x)))   # mud at the waterline, grass up the bank
			elif cs.x < 14.0:
				c = c.lerp(lush, 0.5 * (1.0 - smoothstep(4.0, 14.0, cs.x)))
	return Color(c.r * v, c.g * v, c.b * v * 0.95, clampf(bare, 0.0, 1.0))


static func _box2d(src: PackedFloat32Array, n: int, r: int) -> PackedFloat32Array:
	var tmp := PackedFloat32Array()
	tmp.resize(n * n)
	var out := PackedFloat32Array()
	out.resize(n * n)
	for j in n:
		var acc := 0.0
		var cnt := 0
		for i in range(-r, r + 1):
			if i >= 0 and i < n:
				acc += src[j * n + i]
				cnt += 1
		for i in n:
			tmp[j * n + i] = acc / float(cnt)
			var lo: int = i - r
			var hi: int = i + r + 1
			if lo >= 0:
				acc -= src[j * n + lo]
				cnt -= 1
			if hi < n:
				acc += src[j * n + hi]
				cnt += 1
	for i in n:
		var acc2 := 0.0
		var cnt2 := 0
		for j in range(-r, r + 1):
			if j >= 0 and j < n:
				acc2 += tmp[j * n + i]
				cnt2 += 1
		for j in n:
			out[j * n + i] = acc2 / float(cnt2)
			var lo2: int = j - r
			var hi2: int = j + r + 1
			if lo2 >= 0:
				acc2 -= tmp[lo2 * n + i]
				cnt2 -= 1
			if hi2 < n:
				acc2 += tmp[hi2 * n + i]
				cnt2 += 1
	return out


# ------------------------------------------------------------------ roads

func _seg(a: Vector2, b: Vector2, hw: float, type: String) -> void:
	road_segs.append([a.x, a.y, b.x, b.y, hw, type])


## Axis-aligned road piece from a to b (centreline), half width hw, UV-mapped texture, draped on the graded ground
## (the road's own longitudinal profile; level across). Downtown the ground is level, so it is a flat strip there.
func _road_piece(parent: Node3D, name: String, a: Vector2, b: Vector2, hw: float, mat: String, span: float) -> void:
	var acc = Kit.Acc.new()
	var along_x: bool = absf(b.y - a.y) < 0.01
	var c := (a + b) * 0.5
	var node := Node3D.new()
	node.name = name
	node.position = Vector3(c.x, 0, c.y)
	parent.add_child(node)
	var lo := Vector2(minf(a.x, b.x), minf(a.y, b.y))
	var hi := Vector2(maxf(a.x, b.x), maxf(a.y, b.y))
	var poly: PackedVector2Array
	var uv: Callable
	if along_x:
		poly = PackedVector2Array([Vector2(lo.x, c.y - hw), Vector2(hi.x, c.y - hw), Vector2(hi.x, c.y + hw), Vector2(lo.x, c.y + hw)])
		uv = func(x: float, z: float) -> Vector2: return Vector2((z - c.y + hw) / (2.0 * hw), x / span)
	else:
		poly = PackedVector2Array([Vector2(c.x - hw, lo.y), Vector2(c.x + hw, lo.y), Vector2(c.x + hw, hi.y), Vector2(c.x - hw, hi.y)])
		uv = func(x: float, z: float) -> Vector2: return Vector2((x - c.x + hw) / (2.0 * hw), z / span)
	terrain.drape(acc, mat, poly, 0.025, Vector3(c.x, 0, c.y), uv)
	var mi: MeshInstance3D = ctx.mesh_node(node, "Surface", acc, 0.0)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func _junction(parent: Node3D, name: String, c: Vector2, half: float, crosswalks: Array, mat: String = "asphalt") -> void:
	var acc = Kit.Acc.new()
	var y := 0.026
	acc.quad(mat, [Vector3(-half, y, half), Vector3(half, y, half), Vector3(half, y, -half), Vector3(-half, y, -half)])
	# crosswalks on the arms ("n", "s", "e", "w"): zebra stripes across the arm just outside the square + stop line
	for arm in crosswalks:
		var dir: Vector2 = {"n": Vector2(0, -1), "s": Vector2(0, 1), "e": Vector2(1, 0), "w": Vector2(-1, 0)}[arm]
		var side := Vector2(-dir.y, dir.x)
		var y2 := 0.032
		var k := -half + 0.6
		while k < half - 0.6:
			var p0: Vector2 = dir * (half + 0.4) + side * k
			var p1: Vector2 = dir * (half + 2.8) + side * (k + 0.5)
			_paint_rect(acc, p0, p1, y2)
			k += 1.0
		# stop line on the approach lane (right-hand traffic: lane on the left of the inbound direction)
		var lane_side: Vector2 = -side
		var s0: Vector2 = dir * (half + 3.2) + lane_side * 0.15
		var s1: Vector2 = dir * (half + 3.6) + lane_side * (half - 0.3)
		_paint_rect(acc, s0, s1, y2)
	var node := Node3D.new()
	node.name = name
	node.position = Vector3(c.x, height(c.x, c.y), c.y)   # junctions sit on their level plateau
	parent.add_child(node)
	var mi: MeshInstance3D = ctx.mesh_node(node, "Surface", acc, 0.0)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func _paint_rect(acc, p0: Vector2, p1: Vector2, y: float) -> void:
	var lo := Vector2(minf(p0.x, p1.x), minf(p0.y, p1.y))
	var hi := Vector2(maxf(p0.x, p1.x), maxf(p0.y, p1.y))
	acc.quad("paint_line", [Vector3(lo.x, y, hi.y), Vector3(hi.x, y, hi.y), Vector3(hi.x, y, lo.y), Vector3(lo.x, y, lo.y)])


func _roads() -> void:
	var roads: Node3D = ctx.roots["Roads"]
	var ri := 0
	var ji := 0
	# city avenues
	for L in CITY:
		for i in CITY.size() - 1:
			var a: float = float(CITY[i]) + CW
			var b: float = float(CITY[i + 1]) - CW
			_road_piece(roads, "Road_%03d" % ri, Vector2(a, L), Vector2(b, L), CW, "road_city", 12.0)
			ri += 1
			_road_piece(roads, "Road_%03d" % ri, Vector2(L, a), Vector2(L, b), CW, "road_city", 12.0)
			ri += 1
		_seg(Vector2(-CITY_EDGE - CW, L), Vector2(CITY_EDGE + CW, L), CW, "city")
		_seg(Vector2(L, -CITY_EDGE - CW), Vector2(L, CITY_EDGE + CW), CW, "city")
	for x in CITY:
		for z in CITY:
			var arms: Array = []
			if z > -CITY_EDGE: arms.append("n")
			if z < CITY_EDGE: arms.append("s")
			if x < CITY_EDGE: arms.append("e")
			if x > -CITY_EDGE: arms.append("w")
			_junction(roads, "Junction_%03d" % ji, Vector2(x, z), CW, arms)
			ji += 1
	# suburban continuations of every avenue (city edge -> middle ring -> ring road)
	for L in CITY:
		for s in [-1.0, 1.0]:
			for leg in [[CITY_EDGE + CW, MID - SW], [MID + SW, RING - SW]]:
				var a: float = s * float(leg[0])
				var b: float = s * float(leg[1])
				_road_piece(roads, "Road_%03d" % ri, Vector2(L, a), Vector2(L, b), SW, "road_suburb", 12.0)
				ri += 1
				_road_piece(roads, "Road_%03d" % ri, Vector2(a, L), Vector2(b, L), SW, "road_suburb", 12.0)
				ri += 1
			var a0: float = s * (CITY_EDGE + CW)
			_seg(Vector2(L, a0), Vector2(L, s * RING), SW, "suburb")
			_seg(Vector2(a0, L), Vector2(s * RING, L), SW, "suburb")
	# middle ring street and ring road (junction squares at every crossing and corner)
	for R in [MID, RING]:
		var ring_stops: Array = [-R] + CITY + [R]
		for s in [-1.0, 1.0]:
			for i in ring_stops.size() - 1:
				var a: float = float(ring_stops[i]) + SW
				var b: float = float(ring_stops[i + 1]) - SW
				_road_piece(roads, "Road_%03d" % ri, Vector2(a, s * R), Vector2(b, s * R), SW, "road_suburb", 12.0)
				ri += 1
				_road_piece(roads, "Road_%03d" % ri, Vector2(s * R, a), Vector2(s * R, b), SW, "road_suburb", 12.0)
				ri += 1
			_seg(Vector2(-R - SW, s * R), Vector2(R + SW, s * R), SW, "suburb")   # incl. the corner junction squares
			_seg(Vector2(s * R, -R - SW), Vector2(s * R, R + SW), SW, "suburb")
			for p in ring_stops:
				_junction(roads, "Junction_%03d" % ji, Vector2(float(p), s * R), SW, [])
				ji += 1
				if absf(float(p)) < R - 1.0:
					_junction(roads, "Junction_%03d" % ji, Vector2(s * R, float(p)), SW, [])
					ji += 1
	# country roads to (and past) the edge
	for s in [-1.0, 1.0]:
		_road_piece(roads, "Road_%03d" % ri, Vector2(0, s * (RING + SW)), Vector2(0, s * (HALF - 1.0)), COUNTRY, "road_country", 9.0)
		ri += 1
		_road_piece(roads, "Road_%03d" % ri, Vector2(s * (RING + SW), 0), Vector2(s * (HALF - 1.0), 0), COUNTRY, "road_country", 9.0)
		ri += 1
		_seg(Vector2(0, s * RING), Vector2(0, s * WALL), COUNTRY, "country")
		_seg(Vector2(s * RING, 0), Vector2(s * WALL, 0), COUNTRY, "country")
	Rural.farm_road(self)
	# map tint: roads
	for r in road_segs:
		var a := Vector2(float(r[0]), float(r[1]))
		var b := Vector2(float(r[2]), float(r[3]))
		var hw: float = float(r[4])
		var c := (a + b) * 0.5
		var size := Vector2(absf(b.x - a.x) + hw * 2.0, absf(b.y - a.y) + hw * 2.0)
		ctx.paint_rect(c, size, 0.0, Color(0.36, 0.36, 0.37))
	ctx.stats["road_pieces"] = ri
	ctx.stats["junctions"] = ji


## Distance from (x, z) to the nearest road edge (negative = on the carriageway).
func road_edge_dist(x: float, z: float) -> float:
	var best := INF
	var p := Vector2(x, z)
	for r in road_segs:
		var a := Vector2(float(r[0]), float(r[1]))
		var b := Vector2(float(r[2]), float(r[3]))
		var d: float = p.distance_to(Geometry2D.get_closest_point_to_segment(p, a, b)) - float(r[4])
		best = minf(best, d)
	return best


# ------------------------------------------------------------------ sidewalks

func _city_sidewalks() -> void:
	var parent: Node3D = ctx.roots["Sidewalks"]
	var idx := 0
	for bz in CITY.size() - 1:
		for bx in CITY.size() - 1:
			var x0: float = float(CITY[bx]) + CW
			var x1: float = float(CITY[bx + 1]) - CW
			var z0: float = float(CITY[bz]) + CW
			var z1: float = float(CITY[bz + 1]) - CW
			_sidewalk_ring(parent, "Block_%d_%d" % [bx, bz], x0, z0, x1, z1, CSW)
			idx += 1
	# outer sidewalks of the city edge streets (suburb side), between the suburban continuations
	for s in [-1.0, 1.0]:
		for i in CITY.size() - 1:
			var a: float = float(CITY[i]) + SW
			var b: float = float(CITY[i + 1]) - SW
			var e: float = s * (CITY_EDGE + CW)
			_sidewalk_strip(parent, "Edge_%d_%d_x" % [i, int(s)], Rect2(a, minf(e, e + s * CSW), b - a, CSW), "z", s)
			_sidewalk_strip(parent, "Edge_%d_%d_z" % [i, int(s)], Rect2(minf(e, e + s * CSW), a, CSW, b - a), "x", s)


## Sidewalk ring inside a block outline (outer edge at the road edge), with a kerb along the road.
func _sidewalk_ring(parent: Node3D, name: String, x0: float, z0: float, x1: float, z1: float, w: float) -> void:
	var acc = Kit.Acc.new()
	var cols: Array = []
	var hgt := SIDEWALK_H
	var rects := [Rect2(x0, z0, x1 - x0, w), Rect2(x0, z1 - w, x1 - x0, w), Rect2(x0, z0 + w, w, z1 - z0 - 2 * w), Rect2(x1 - w, z0 + w, w, z1 - z0 - 2 * w)]
	var dirs := [Vector2(0, -1), Vector2(0, 1), Vector2(-1, 0), Vector2(1, 0)]
	var logged: Array = []
	for k in 4:
		logged.append(_sw_log(name, rects[k], dirs[k]))
	for r in rects:
		var rr: Rect2 = r
		acc.aabb("sidewalk", Vector3(rr.position.x, -0.1, rr.position.y), Vector3(rr.end.x, hgt, rr.end.y), ["-y"])
		cols.append([Vector3(rr.get_center().x, (hgt - 0.1) * 0.5, rr.get_center().y), Vector3(rr.size.x, hgt + 0.1, rr.size.y), Basis.IDENTITY])
	# kerb stones along the road edges
	var kw := 0.2
	acc.aabb("concrete", Vector3(x0, -0.1, z0), Vector3(x1, hgt + 0.004, z0 + kw), ["-y"])
	acc.aabb("concrete", Vector3(x0, -0.1, z1 - kw), Vector3(x1, hgt + 0.004, z1), ["-y"])
	acc.aabb("concrete", Vector3(x0, -0.1, z0), Vector3(x0 + kw, hgt + 0.004, z1), ["-y"])
	acc.aabb("concrete", Vector3(x1 - kw, -0.1, z0), Vector3(x1, hgt + 0.004, z1), ["-y"])
	var node := Node3D.new()
	node.name = name
	node.set_meta("sidewalk", logged)
	parent.add_child(node)
	var mi: MeshInstance3D = ctx.mesh_node(node, "Surface", acc, 0.0)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ctx.collision_body(node, "Collision", cols)
	for r in rects:
		var rr2: Rect2 = r
		ctx.paint_rect(rr2.get_center(), rr2.size, 0.0, Color(0.62, 0.61, 0.58))


## Record a sidewalk rect (tools/worldgen2/w2_sidewalks.gd checks them; baked as node meta `sidewalk`).
func _sw_log(name: String, r: Rect2, road: Vector2) -> Array:
	sidewalk_log.append({"name": name, "rect": r, "road": road})
	return [r, road]


## Straight sidewalk strip (kerb on the side facing the road: kerb_axis/kerb_sign say where the road is).
## Outside downtown the strip follows its street's profile: top, kerb and faces draped on the graded ground
## (level across), collision as short tilted boxes.
func _sidewalk_strip(parent: Node3D, name: String, r: Rect2, kerb_axis: String, kerb_sign: float, hgt: float = SIDEWALK_H, collide: bool = true) -> void:
	var road_dir := Vector2.ZERO if kerb_axis == "" else (Vector2(0, -1) if kerb_sign > 0 else Vector2(0, 1)) if kerb_axis == "z" else (Vector2(-1, 0) if kerb_sign > 0 else Vector2(1, 0))
	var logged: Array = [_sw_log(name, r, road_dir)]
	if not is_downtown(r.get_center()) or not is_downtown(r.position) or not is_downtown(r.end):
		_sidewalk_strip_graded(parent, name, r, kerb_axis, kerb_sign, hgt, collide)
		parent.get_child(parent.get_child_count() - 1).set_meta("sidewalk", logged)
		return
	var acc = Kit.Acc.new()
	acc.aabb("sidewalk", Vector3(r.position.x, -0.1, r.position.y), Vector3(r.end.x, hgt, r.end.y), ["-y"])
	var kw := 0.2
	if kerb_axis == "":
		pass   # corner fill between two strips: no kerb
	elif kerb_axis == "z":
		var zk: float = r.position.y if kerb_sign > 0 else r.end.y - kw
		acc.aabb("concrete", Vector3(r.position.x, -0.1, zk), Vector3(r.end.x, hgt + 0.004, zk + kw), ["-y"])
	else:
		var xk: float = r.position.x if kerb_sign > 0 else r.end.x - kw
		acc.aabb("concrete", Vector3(xk, -0.1, r.position.y), Vector3(xk + kw, hgt + 0.004, r.end.y), ["-y"])
	var node := Node3D.new()
	node.name = name
	node.set_meta("sidewalk", logged)
	parent.add_child(node)
	var mi: MeshInstance3D = ctx.mesh_node(node, "Surface", acc, 0.0)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if collide:
		ctx.collision_body(node, "Collision", [[Vector3(r.get_center().x, (hgt - 0.1) * 0.5, r.get_center().y), Vector3(r.size.x, hgt + 0.1, r.size.y), Basis.IDENTITY]])
	ctx.paint_rect(r.get_center(), r.size, 0.0, Color(0.62, 0.61, 0.58))


func _sidewalk_strip_graded(parent: Node3D, name: String, r: Rect2, kerb_axis: String, kerb_sign: float, hgt: float, collide: bool) -> void:
	var node := Node3D.new()
	node.name = name
	parent.add_child(node)
	ctx.paint_rect(r.get_center(), r.size, 0.0, Color(0.62, 0.61, 0.58))
	if planning:
		return
	var acc = Kit.Acc.new()
	var kw := 0.2
	var along_x: bool = kerb_axis == "z"
	# kerb strip (road side) and walking surface
	var kr: Rect2
	var wr: Rect2
	if kerb_axis == "":
		wr = r   # corner fill between two strips: no kerb
	elif along_x:
		var zk: float = r.position.y if kerb_sign > 0 else r.end.y - kw
		kr = Rect2(r.position.x, zk, r.size.x, kw)
		wr = Rect2(r.position.x, r.position.y + (kw if kerb_sign > 0 else 0.0), r.size.x, r.size.y - kw)
	else:
		var xk: float = r.position.x if kerb_sign > 0 else r.end.x - kw
		kr = Rect2(xk, r.position.y, kw, r.size.y)
		wr = Rect2(r.position.x + (kw if kerb_sign > 0 else 0.0), r.position.y, r.size.x - kw, r.size.y)
	terrain.drape(acc, "sidewalk", _rect_poly(wr), hgt)
	if kerb_axis != "":
		terrain.drape(acc, "concrete", _rect_poly(kr), hgt + 0.004)
	# faces: kerb face toward the road, back edge toward the lawn, both ends
	var rp := _rect_poly(r)   # (x0,z0) (x1,z0) (x1,z1) (x0,z1)
	var road_dir := Vector2.ZERO if kerb_axis == "" else Vector2(0, -1) if along_x and kerb_sign > 0 else Vector2(0, 1) if along_x else Vector2(-1, 0) if kerb_sign > 0 else Vector2(1, 0)
	var edges := [[rp[0], rp[1], Vector2(0, -1)], [rp[2], rp[3], Vector2(0, 1)], [rp[3], rp[0], Vector2(-1, 0)], [rp[1], rp[2], Vector2(1, 0)]]
	for e in edges:
		var face: Vector2 = e[2]
		var top: float = hgt + (0.004 if face == road_dir else 0.0)
		terrain.drape_wall(acc, "concrete" if face == road_dir else "sidewalk", e[0], e[1], -0.06, top, face)
	var mi: MeshInstance3D = ctx.mesh_node(node, "Surface", acc, 0.0)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if collide:
		ctx.collision_body(node, "Collision", _graded_boxes(r, along_x, -0.1, hgt))


## Collision for a strip that follows the ground along its length: boxes of <= 6 m, each tilted to the ground
## between its ends (level across).
func _graded_boxes(r: Rect2, along_x: bool, y0: float, y1: float) -> Array:
	var cols: Array = []
	var length: float = r.size.x if along_x else r.size.y
	var n: int = maxi(1, int(ceil(length / 6.0)))
	for k in n:
		var t0: float = float(k) / float(n)
		var t1: float = float(k + 1) / float(n)
		var p0: Vector2
		var p1: Vector2
		if along_x:
			p0 = Vector2(lerpf(r.position.x, r.end.x, t0), r.get_center().y)
			p1 = Vector2(lerpf(r.position.x, r.end.x, t1), r.get_center().y)
		else:
			p0 = Vector2(r.get_center().x, lerpf(r.position.y, r.end.y, t0))
			p1 = Vector2(r.get_center().x, lerpf(r.position.y, r.end.y, t1))
		var h0: float = height(p0.x, p0.y)
		var h1: float = height(p1.x, p1.y)
		var seg: float = p0.distance_to(p1)
		var tilt: float = atan2(h1 - h0, seg)
		var b: Basis
		if along_x:
			b = Basis(Vector3(0, 0, 1), tilt)
		else:
			b = Basis(Vector3(1, 0, 0), -tilt)
		var mid := (p0 + p1) * 0.5
		var w: float = r.size.y if along_x else r.size.x
		var size := Vector3(sqrt(seg * seg + (h1 - h0) * (h1 - h0)) + 0.02, y1 - y0, w) if along_x else Vector3(w, y1 - y0, sqrt(seg * seg + (h1 - h0) * (h1 - h0)) + 0.02)
		cols.append([Vector3(mid.x, (h0 + h1) * 0.5 + (y0 + y1) * 0.5, mid.y), size, b])
	return cols


static func _rect_poly(r: Rect2) -> PackedVector2Array:
	return PackedVector2Array([r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y)])


## Corners of an oriented rectangle (world XZ) for draping.
static func _obb_poly(c: Vector2, size: Vector2, yaw: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	for q in [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]:
		out.append(lp(c, yaw, q.x * size.x * 0.5, q.y * size.y * 0.5))
	return out


# ------------------------------------------------------------------ city blocks

## Block lot (inside the sidewalk ring): centre and half size.
static func lot(bx: int, bz: int) -> Rect2:
	var x0: float = float(CITY[bx]) + CW + CSW
	var z0: float = float(CITY[bz]) + CW + CSW
	return Rect2(x0, z0, 60.0 - 2.0 * (CW + CSW), 60.0 - 2.0 * (CW + CSW))


## New location group node (identity transform) + location record. Returns the group.
func location(type: String, name: String, pos: Vector2, radius: float) -> Node3D:
	loc_id += 1
	var g := Node3D.new()
	g.name = "%s_%d" % [type, loc_id]
	g.set_meta("loc_id", loc_id)
	g.set_meta("location_type", type)
	g.set_meta("location_name", name)
	ctx.roots["Buildings"].add_child(g)
	ctx.locations.append({"id": loc_id, "type": type, "name": name, "pos": Vector3(pos.x, height(pos.x, pos.y), pos.y), "rot": 0.0, "radius": radius})
	return g


## Builds a spec into `group`, registers its footprint (occupancy, map) and returns the node.
func building(group: Node3D, spec: Dictionary) -> Node3D:
	var p: Vector2 = spec["pos"]
	var yaw: float = float(spec.get("yaw", 0.0))
	var w: float = float(spec["w"])
	var d: float = float(spec["d"])
	# level pad: the site's level (house lot, farmstead, corner square), 0 downtown, else the mean natural ground;
	# the ground is graded level PAD_MARGIN round the footprint so every door opens onto it
	var half := Vector2(w, d) * 0.5
	var dt: bool = true
	for q in _obb_poly(p, Vector2(w, d), yaw):
		dt = dt and is_downtown(q)
	var h: float = 0.0
	if not is_nan(site_h):
		h = site_h
	elif not dt:
		h = terrain.mean_natural(p, half, yaw)
	if not dt:
		# pad = footprint + PAD_MARGIN on every side with a ground-floor door, spec pad_min (default PAD_MARGIN)
		# on the others (buildings near a lot edge keep their pad inside the lot)
		var mn: float = float(spec.get("pad_min", PAD_MARGIN))
		var m := {"front": mn, "back": mn, "left": mn, "right": mn}
		for e in spec.get("ext_doors", []):
			if int(e.get("f", 0)) == 0:
				m[str(e["side"])] = maxf(float(m.get(str(e["side"]), mn)), PAD_MARGIN)
		# a pad never reaches into a street's core: shrink that side's margin to keep 0.4 m of bank before the verge
		var sides := {"front": [Vector2(0, 1), Vector2(1, 0), half.y, half.x], "back": [Vector2(0, -1), Vector2(1, 0), half.y, half.x],
			"left": [Vector2(-1, 0), Vector2(0, 1), half.x, half.y], "right": [Vector2(1, 0), Vector2(0, 1), half.x, half.y]}
		for sd in sides:
			var info: Array = sides[sd]
			var nrm: Vector2 = info[0]
			var tan: Vector2 = info[1]
			var room := INF
			for k in 5:
				var tt: float = (float(k) / 4.0 * 2.0 - 1.0) * float(info[3])
				var edge: Vector2 = nrm * float(info[2]) + tan * tt
				var wp: Vector2 = lp(p, yaw, edge.x, edge.y)
				room = minf(room, minf(terrain.core_dist(wp), terrain.pad_room(wp, h) - 0.2))
			m[sd] = clampf(minf(float(m[sd]), room - 0.4), 0.4, float(m[sd]))
		var off_u: float = (float(m["right"]) - float(m["left"])) * 0.5
		var off_v: float = (float(m["front"]) - float(m["back"])) * 0.5
		var pc: Vector2 = lp(p, yaw, off_u, off_v)
		var ph := half + Vector2((float(m["left"]) + float(m["right"])) * 0.5, (float(m["front"]) + float(m["back"])) * 0.5)
		terrain.add_level(pc, ph, yaw, h, 1, 3.0, 5.0, [p, half])
		terrain.pads_seen.append({"c": pc, "half": ph, "yaw": yaw, "h": h})
		spec["plinth"] = true   # concrete foundation band down to 1 m below the floor (shows where the ground falls away)
	spec["base_y"] = float(spec.get("base_y", 0.0)) + h
	spec["pad_h"] = h
	var n: Node3D = Bld.build(ctx, spec)
	n.set_meta("pad_h", h)
	group.add_child(n)
	if not dt and not planning:
		_door_steps(n, spec)
	ctx.occ_add(p, Vector2(w, d) * 0.5 + Vector2(0.3, 0.3), yaw, "building")
	var tall: float = Bld.top_y(spec)
	_door_zones(spec)
	ctx.footprints.append([p.x, p.y, w, d, yaw, "tower" if tall > 9.0 else "house", tall])
	ctx.paint_rect(p, Vector2(w, d), yaw, Color(0.5, 0.42, 0.38) if tall <= 9.0 else Color(0.6, 0.6, 0.64))
	ctx.stats["buildings"] = int(ctx.stats.get("buildings", 0)) + 1
	return n


## Steps down from every ground-floor door whose landing (the house doorstep slab, else the threshold slab) stands
## more than STEP_OK above the ground in front of it (a pad squeezed by a street or a neighbour's lot). Visual
## concrete steps (risers <= 17 cm, 32 cm treads) over ONE tilted ramp collider through their nosings: the real
## player (a capsule CharacterBody without step-up logic) climbs <= ~8 cm lips only, so every step it must climb is
## a <= 28 deg slope instead. Merged into one "Steps" node per building.
const STEP_OK := 0.085
const STEP_RISE := 0.17
const STEP_TREAD := 0.32


func _door_steps(n: Node3D, spec: Dictionary) -> void:
	var acc = Kit.Acc.new()
	var cols: Array = []
	var hw: float = float(spec["w"]) * 0.5
	var hd: float = float(spec["d"]) * 0.5
	var base: float = n.transform.origin.y
	for e in spec.get("ext_doors", []):
		if int(e.get("f", 0)) != 0:
			continue
		var at: float = float(e["at"])
		var dwid: float = float(e.get("w", 1.0))
		var p0: Vector3
		var nrm: Vector3
		match str(e["side"]):
			"front": p0 = Vector3(at, 0, hd); nrm = Vector3(0, 0, 1)
			"back": p0 = Vector3(at, 0, -hd); nrm = Vector3(0, 0, -1)
			"left": p0 = Vector3(-hw, 0, at); nrm = Vector3(-1, 0, 0)
			_: p0 = Vector3(hw, 0, at); nrm = Vector3(1, 0, 0)
		var side := Vector3(absf(nrm.z), 0, absf(nrm.x))
		# landing: a collidable ground-level extra (house doorstep slab) in front of the door, else the threshold slab
		var top: float = Bld.FLOOR0 - 0.005
		var depth := 1.2
		var lwid: float = dwid + 1.0
		var has_slab := false
		for x in spec.get("extras", []):
			if str(x.get("t", "box")) != "box" or not x.get("col", true):
				continue
			var lo: Vector3 = x["lo"]
			var hi: Vector3 = x["hi"]
			if hi.y > Bld.FLOOR0 + 0.01 or hi.y < -0.05 or lo.y > 0.0:
				continue
			var q: Vector3 = p0 + nrm * 0.3
			if q.x < lo.x or q.x > hi.x or q.z < lo.z or q.z > hi.z:
				continue
			var dd := 0.0
			for k in 80:
				var r: Vector3 = p0 + nrm * (0.05 * float(k))
				if r.x >= lo.x - 0.001 and r.x <= hi.x + 0.001 and r.z >= lo.z - 0.001 and r.z <= hi.z + 0.001:
					dd = 0.05 * float(k)
			top = hi.y
			depth = dd
			lwid = (hi - lo).dot(side)
			has_slab = true
		# ground in front of the landing (lowest of three samples across the door); the run grows with the drop
		var drop := 0.0
		var k_r := 0
		for _it in 4:
			var dist: float = depth + float(maxi(k_r, 1)) * STEP_TREAD + 0.1
			var g := INF
			for o in [-0.5, 0.0, 0.5]:
				var wq: Vector3 = n.transform * (p0 + nrm * dist + side * (o * dwid))
				g = minf(g, height(wq.x, wq.z))
			drop = base + top - g
			k_r = int(ceil(drop / STEP_RISE))
		if drop <= STEP_OK:
			continue
		var rise: float = drop / float(k_r)
		var edge: Vector3 = p0 + nrm * depth
		var swid: float = minf(lwid, dwid + 1.0)
		if not has_slab:
			# the threshold slab becomes solid (it is the top step)
			var tc: Vector3 = p0 + nrm * (depth * 0.5) + Vector3(0, (top + (top - 0.3)) * 0.5, 0)
			var tsz: Vector3 = side * lwid + nrm.abs() * depth + Vector3(0, 0.3, 0)
			cols.append([tc, tsz, Basis.IDENTITY])
		# visual treads: k_r - 1 steps between the landing and the ground, each down to the ground
		for i in range(1, k_r):
			var ttop: float = top - rise * float(i)
			var bot: float = top - drop - 0.3
			var cen: Vector3 = edge + nrm * (STEP_TREAD * (float(i) - 0.5))
			var size: Vector3 = side * swid + nrm.abs() * STEP_TREAD + Vector3(0, ttop - bot, 0)
			acc.box("concrete", Vector3(cen.x, (ttop + bot) * 0.5, cen.z), size, Basis.IDENTITY, ["-y"])
		# ramp collider through the nosings: from the landing edge to the ground one tread past the last step
		var run: float = STEP_TREAD * float(maxi(k_r - 1, 0)) + STEP_TREAD
		var a3: Vector3 = edge + Vector3(0, top, 0)
		var b3: Vector3 = edge + nrm * run + Vector3(0, top - drop - 0.02, 0)
		var along: Vector3 = b3 - a3
		var ln: float = along.length()
		var fwd: Vector3 = along / ln
		var up: Vector3 = fwd.cross(side).normalized()
		if up.y < 0.0:
			up = -up
		var thick := 0.25
		var basis := Basis(side, up, side.cross(up)).orthonormalized()
		# local z of the basis = side x up (parallel to +-fwd); size along it = ramp length
		var rc: Vector3 = (a3 + b3) * 0.5 - up * (thick * 0.5)
		cols.append([rc, Vector3(swid, thick, ln + 0.02), basis])
		ctx.stats["door_steps"] = int(ctx.stats.get("door_steps", 0)) + 1
		ctx.stats["door_step_max_drop"] = maxf(float(ctx.stats.get("door_step_max_drop", 0.0)), snappedf(drop, 0.01))
	if not cols.is_empty():
		var sn := Node3D.new()
		sn.name = "Steps"
		n.add_child(sn)
		if not acc.is_empty():
			ctx.mesh_node(sn, "Mesh", acc, 120.0)
		ctx.collision_body(sn, "Collision", cols)


const DOOR_ZONE_DEPTH := 4.5   # m kept free of parked cars, trees and props in front of every exterior door


## Registers a clear zone in front of every exterior door (occupancy tag "door"): cars, trees and street props are
## refused there, so nothing stands in a doorway (car parks / paths use the "pad" tag and are allowed).
func _door_zones(spec: Dictionary) -> void:
	var p: Vector2 = spec["pos"]
	var yaw: float = float(spec.get("yaw", 0.0))
	var hw: float = float(spec["w"]) * 0.5
	var hd: float = float(spec["d"]) * 0.5
	for e in spec.get("ext_doors", []):
		if int(e.get("f", 0)) != 0:
			continue
		var at: float = float(e["at"])
		var dw: float = float(e.get("w", 1.2))
		var u: float
		var v: float
		var zyaw: float = yaw
		match str(e["side"]):
			"front":
				u = at; v = hd + DOOR_ZONE_DEPTH * 0.5
			"back":
				u = at; v = -hd - DOOR_ZONE_DEPTH * 0.5
			"left":
				u = -hw - DOOR_ZONE_DEPTH * 0.5; v = at; zyaw = yaw + PI * 0.5
			_:
				u = hw + DOOR_ZONE_DEPTH * 0.5; v = at; zyaw = yaw + PI * 0.5
		var c := lp(p, yaw, u, v)
		ctx.occ_add(c, Vector2(dw * 0.5 + 0.8, DOOR_ZONE_DEPTH * 0.5), zyaw, "door")
		ctx.door_zones.append({"c": c, "half": Vector2(dw * 0.5 + 0.8, DOOR_ZONE_DEPTH * 0.5), "yaw": zyaw, "building": str(spec["name"])})


## Local (u, v) in a frame centred at c with yaw -> world xz.
static func lp(c: Vector2, yaw: float, u: float, v: float) -> Vector2:
	return c + Vector2(cos(yaw) * u + sin(yaw) * v, -sin(yaw) * u + cos(yaw) * v)


## Paved pad (asphalt / concrete / gravel) with optional collision, 3 cm proud of the ground. On level ground (a
## graded pad) it is a flat slab whose node sits at the pad height (bays / lines are pad-local); elsewhere (driveway
## and lane ramps, paths over a lawn) it is draped on the ground with trimesh collision.
func pad(parent: Node3D, name: String, c: Vector2, size: Vector2, yaw: float, mat: String, collide: bool = true, top: float = 0.03) -> Node3D:
	var node := Node3D.new()
	node.name = name
	var col := Color(0.3, 0.3, 0.31) if mat == "asphalt" else Color(0.6, 0.6, 0.58)
	ctx.paint_rect(c, size, yaw, col)
	var poly := _obb_poly(c, size, yaw)
	if mat == "sidewalk":
		var bb := Rect2(poly[0], Vector2.ZERO)
		for q in poly:
			bb = bb.expand(q)
		walk_log.append({"name": "%s/%s" % [parent.name, name], "rect": bb})
	var hs: Array = [height(c.x, c.y)]
	for k in 4:
		hs.append(height(poly[k].x, poly[k].y))
		var m: Vector2 = (poly[k] + poly[(k + 1) % 4]) * 0.5
		hs.append(height(m.x, m.y))
	var level: bool = hs.max() - hs.min() < 0.004
	if planning or level:
		node.transform = Transform3D(Basis(Vector3.UP, yaw), Vector3(c.x, float(hs[0]) if level else 0.0, c.y))
		parent.add_child(node)
		if planning:
			return node
		var acc = Kit.Acc.new()
		acc.aabb(mat, Vector3(-size.x * 0.5, -0.12, -size.y * 0.5), Vector3(size.x * 0.5, top, size.y * 0.5), ["-y"])
		var mi: MeshInstance3D = ctx.mesh_node(node, "Surface", acc, 0.0)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		if collide:
			ctx.collision_body(node, "Collision", [[Vector3(0, -0.045, 0), Vector3(size.x, 0.15, size.y), Basis.IDENTITY]])
		return node
	node.position = Vector3(c.x, 0, c.y)
	node.set_meta("yaw", yaw)
	node.set_meta("graded", true)
	parent.add_child(node)
	var acc2 = Kit.Acc.new()
	var o := Vector3(c.x, 0, c.y)
	terrain.drape(acc2, mat, poly, top, o)
	for k in 4:
		var a: Vector2 = poly[k]
		var b: Vector2 = poly[(k + 1) % 4]
		var e: Vector2 = b - a
		terrain.drape_wall(acc2, mat, a, b, -0.06, top, Vector2(e.y, -e.x), o)
	var mi2: MeshInstance3D = ctx.mesh_node(node, "Surface", acc2, 0.0)
	mi2.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if collide and mi2.mesh != null:
		var body := StaticBody3D.new()
		body.name = "Collision"
		var cs := CollisionShape3D.new()
		cs.name = "Shape"
		cs.shape = ctx.save_shape(mi2.mesh.create_trimesh_shape(), "pad")
		body.add_child(cs)
		node.add_child(body)
	return node


## Parking bays: n bays of 2.7 x 5.5 m in a row along local u, lines painted on `pad_node` space.
## Returns the bay centres (world xz) and the yaw a car must have to sit nose-out (facing local +v).
func bays(pad_node: Node3D, u0: float, v: float, n: int, facing: float) -> Array:
	var acc = Kit.Acc.new()
	var out: Array = []
	for i in n + 1:
		var u: float = u0 + float(i) * 2.7
		acc.aabb("paint_line", Vector3(u - 0.06, 0.031, v - 2.75), Vector3(u + 0.06, 0.035, v + 2.75))
	for i in n:
		var uc: float = u0 + 1.35 + float(i) * 2.7
		var wp: Vector3 = pad_node.transform * Vector3(uc, 0, v)
		out.append([Vector2(wp.x, wp.z), pad_node.rotation.y + facing])
	ctx.mesh_node(pad_node, "Lines", acc, 160.0)
	return out


## Drivable car (vehicle.gd) at a spot if its footprint is free. yaw = heading (the car drives toward local -Z).
func car(kind: String, p: Vector2, yaw: float, pad_tags: Array = []) -> bool:
	var size := car_size(kind)
	var rect := {"c": p, "half": Vector2(size.x, size.z) * 0.5 + Vector2(0.35, 0.35), "yaw": yaw, "tag": "car"}
	if not ctx.occ_free(rect, pad_tags):
		ctx.stats["cars_rejected"] = int(ctx.stats.get("cars_rejected", 0)) + 1
		var hit: String = ctx.occ_hit(rect, pad_tags)
		ctx.stats["car_reject_" + hit] = int(ctx.stats.get("car_reject_" + hit, 0)) + 1
		ctx.car_rejects.append("%s at (%.1f, %.1f): %s" % [kind, p.x, p.y, hit])
		return false
	ctx.occ.append(rect)
	var y: float = height(p.x, p.y)
	for q in _obb_poly(p, Vector2(size.x, size.z), yaw):
		y = maxf(y, height(q.x, q.y))
	y += 0.06
	ctx.vehicles.append({"kind": kind, "pos": Vector3(p.x, y, p.y), "yaw": yaw})
	return true


static var _car_sizes := {}


static func car_size(kind: String) -> Vector3:
	if _car_sizes.has(kind):
		return _car_sizes[kind]
	var path: String = VehicleScript.CARS + kind + ".glb"
	var inst: Node3D = (load(path) as PackedScene).instantiate()
	var bb: AABB = preload("res://scripts/world/model_util.gd").bounds(inst)
	inst.free()
	var hgt: float = float(VehicleScript.CAR_H.get(kind, 1.6))
	var s: float = hgt / maxf(bb.size.y, 0.001)
	_car_sizes[kind] = bb.size * s
	return _car_sizes[kind]


## Heading that faces direction d (xz) for a car (drives toward local -Z).
static func yaw_to(d: Vector2) -> float:
	return atan2(-d.x, -d.y)


## Kerbside parking along a city block side: cars in the parking strip of the avenue, facing the traffic direction
## (right-hand traffic). side: "n" | "s" | "e" | "w" edge of block (bx, bz).
func kerb_cars(bx: int, bz: int, side: String, kinds: Array, offsets: Array) -> void:
	var x0: float = float(CITY[bx]) + CW
	var x1: float = float(CITY[bx + 1]) - CW
	var z0: float = float(CITY[bz]) + CW
	var z1: float = float(CITY[bz + 1]) - CW
	for i in kinds.size():
		var t: float = float(offsets[i])
		var p: Vector2
		var dir: Vector2
		match side:
			"n":   # cars on the south half of the avenue north of the block drive east (+x)
				p = Vector2(lerpf(x0 + 6.0, x1 - 6.0, t), z0 - 1.25)
				dir = Vector2(1, 0)
			"s":
				p = Vector2(lerpf(x0 + 6.0, x1 - 6.0, t), z1 + 1.25)
				dir = Vector2(-1, 0)
			"w":   # cars on the east half of the avenue west of the block drive north (-z)
				p = Vector2(x0 - 1.25, lerpf(z0 + 6.0, z1 - 6.0, t))
				dir = Vector2(0, -1)
			_:
				p = Vector2(x1 + 1.25, lerpf(z0 + 6.0, z1 - 6.0, t))
				dir = Vector2(0, 1)
		car(str(kinds[i]), p, yaw_to(dir))


## Paved forecourt over a whole city lot (flush pavers 1.5 cm proud; car parks at 3 cm sit on top), so city
## buildings stand on pavement instead of lawns.
func plaza(g: Node3D, L: Rect2, mat: String = "pavers") -> void:
	pad(g, "Plaza", L.get_center(), L.size, 0.0, mat, false, 0.015)



# ------------------------------------------------------------------ outer city blocks (6 x 6 grid ring)

## The 20 blocks round the original landmark core: apartments, storefront blocks, offices, shop rows, a motel, a
## second grocery and a gas station. Every building is enterable (Interiors2 rooms, furniture containers, loot).
func _city_ring_blocks() -> void:
	_apartment_block(0, 0, "Elmwood Apartments", "ELMWOOD", "brick_brown", 3, "s")
	Rural.downtown_block(self, lot(1, 0), 3)
	_office_block(2, 0, "Ridgeview Offices", "RIDGEVIEW", "n", ["Pawn", "hardware_store", "brick_red", "PAWN & GUN", "hardware", "concrete_floor"])
	_shop_row(3, 0, "North Side Shops", "n", [["Pizza", "diner", "brick_red", "TONY'S PIZZA", "diner", "checker"],
		["Drugstore", "hospital_pharmacy", "plaster_white", "DRUGSTORE", "pharmacy", "lino_mint"],
		["Books", "bookstore", "plaster_sand", "USED BOOKS", "office", "wood_floor"]])
	_apartment_block(4, 0, "Birchwood Apartments", "BIRCHWOOD", "brick_red", 2, "s")
	_motel_block(5, 0, "Starlite Motor Inn", "STARLITE MOTOR INN")
	_shop_row(0, 5, "South Side Shops", "s", [["Tools", "hardware_store", "brick_brown", "TOOL & SUPPLY", "hardware", "concrete_floor"],
		["Package", "liquor_store", "brick_red", "PACKAGE STORE", "grocery", "lino_beige"],
		["Laundry", "laundry", "plaster_peach", "SUDS LAUNDRY", "residential", "lino_grey"]])
	_apartment_block(1, 5, "Cedar Grove Apartments", "CEDAR GROVE", "brick_brown", 2, "n")
	Rural.downtown_block(self, lot(2, 5), 4)
	_office_block(3, 5, "Lakeside Offices", "LAKESIDE", "s", ["Insurance", "office", "stone", "STATE INSURANCE", "office", "carpet_grey"])
	_apartment_block(4, 5, "Willow Terrace", "WILLOW TERRACE", "brick_red", 3, "n")
	_grocery_block(5, 5, "Valu Foods", "VALU FOODS")
	Rural.downtown_block(self, lot(0, 1), 5)
	_apartment_block(0, 2, "Riverside Apartments", "RIVERSIDE", "brick_red", 2, "s")
	_shop_row(0, 3, "West End Shops", "s", [["Diner", "diner", "brick_red", "WEST END DINER", "diner", "checker"],
		["Pharmacy", "hospital_pharmacy", "plaster_white", "WEST END PHARMACY", "pharmacy", "lino_mint"],
		["Savings", "bank_hall", "stone", "SAVINGS & LOAN", "office", "tiles_white"]])
	_office_block(0, 4, "County Offices", "COUNTY OFFICES", "n", ["Records", "bookstore", "plaster_sand", "MAPS & RECORDS", "office", "wood_floor"])
	_apartment_block(5, 1, "Hillcrest Apartments", "HILLCREST", "brick_brown", 2, "n")
	Rural.downtown_block(self, lot(5, 2), 6)
	_gas_block(5, 3, "Speedy Gas", "SPEEDY GAS")
	_shop_row(5, 4, "East End Shops", "s", [["Coffee", "diner", "brick_brown", "BEAN CAFE", "diner", "checker"],
		["Hardware", "hardware_store", "brick_brown", "EAST END HARDWARE", "hardware", "concrete_floor"],
		["Liquor", "liquor_store", "brick_red", "EAST END LIQUOR", "grocery", "lino_beige"]])
	# kerbside parking on a few of the outer avenues
	kerb_cars(0, 2, "w", ["sedan", "van"], [0.2, 0.75])
	kerb_cars(3, 0, "n", ["suv"], [0.5])
	kerb_cars(5, 4, "e", ["hatchback-sports", "sedan"], [0.3, 0.8])
	kerb_cars(2, 5, "s", ["taxi"], [0.6])


## Apartment block: the building along the `front` street (n | s), a car park behind it, a hedge along the back.
func _apartment_block(bx: int, bz: int, name: String, label: String, ext: String, floors: int, front: String) -> void:
	var L := lot(bx, bz)
	var g := location("apartments", name, L.get_center(), 24.0)
	plaza(g, L)
	var north: bool = front == "n"
	building(g, Plans.apartments("Apartments", Vector2(L.get_center().x, L.position.y + 9.0 if north else L.end.y - 9.0), PI if north else 0.0, floors, ext, label))
	var pc := Vector2(L.get_center().x, L.end.y - 10.0 if north else L.position.y + 10.0)
	var lotp: Node3D = pad(g, "Parking", pc, Vector2(36.0, 15.0), 0.0, "asphalt")
	ctx.occ_add(pc, Vector2(18, 7.5), 0.0, "pad")
	var bb := bays(lotp, -16.2, -3.2 if north else 3.2, 12, 0.0 if north else PI)
	var kinds := ["sedan", "suv", "van", "hatchback-sports", "truck"]
	var k := 0
	for i in [(bx * 3 + bz) % 4, 5 + (bx + bz) % 3, 10]:
		car(kinds[(bx + bz + k) % kinds.size()], bb[i][0], bb[i][1] + PI, ["pad"])
		k += 1
	var hz: float = L.end.y - 1.0 if north else L.position.y + 1.0
	Rural.hedge_row(self, g, Vector2(L.position.x + 1, hz), Vector2(L.end.x - 1, hz), bx + bz)
	street_trees(bx, bz, front)


## Row of three 13 x 14 m shops along the `front` street, a service alley behind with a delivery truck.
func _shop_row(bx: int, bz: int, name: String, front: String, shops: Array) -> void:
	var L := lot(bx, bz)
	var g := location("shops", name, L.get_center(), 24.0)
	plaza(g, L)
	var north: bool = front == "n"
	var sy: float = L.position.y + 7.0 if north else L.end.y - 7.0
	for i in shops.size():
		var sp: Array = shops[i]
		building(g, Plans.shop(str(sp[0]), "shops", Vector2(L.position.x + 7.0 + 14.0 * i, sy), PI if north else 0.0, 13.0, 14.0,
			str(sp[1]), str(sp[2]), str(sp[3]), str(sp[4]), str(sp[5])))
	var ay: float = L.end.y - 9.0 if north else L.position.y + 9.0
	pad(g, "Alley", Vector2(L.get_center().x, ay), Vector2(42.0, 18.0), 0.0, "asphalt")
	ctx.occ_add(Vector2(L.get_center().x, ay), Vector2(21, 9), 0.0, "pad")
	var dz: float = L.end.y - 18.5 if north else L.position.y + 18.5
	Rural.dumpsters(self, g, [Vector2(L.position.x + 4.0, dz), Vector2(L.position.x + 27.0, dz)])
	car("delivery-flat" if (bx + bz) % 2 == 0 else "delivery", Vector2(L.position.x + 21.0, L.end.y - 7.0 if north else L.position.y + 7.0), yaw_to(Vector2(1, 0)), ["pad"])
	street_trees(bx, bz, front)


## Office building (2 floors) and a small shop along the `front` street, staff car park behind.
func _office_block(bx: int, bz: int, name: String, label: String, front: String, shop: Array) -> void:
	var L := lot(bx, bz)
	var g := location("office", name, L.get_center(), 24.0)
	plaza(g, L, "concrete_plaza")
	var north: bool = front == "n"
	var yaw: float = PI if north else 0.0
	building(g, Plans.office("Offices", Vector2(L.position.x + 13.0, L.position.y + 8.5 if north else L.end.y - 8.5), yaw, label))
	building(g, Plans.shop(str(shop[0]), "shops", Vector2(L.position.x + 34.0, L.position.y + 7.0 if north else L.end.y - 7.0), yaw, 13.0, 14.0,
		str(shop[1]), str(shop[2]), str(shop[3]), str(shop[4]), str(shop[5])))
	var pc := Vector2(L.get_center().x, L.end.y - 9.0 if north else L.position.y + 9.0)
	var lotp: Node3D = pad(g, "Parking", pc, Vector2(36.0, 14.0), 0.0, "asphalt")
	ctx.occ_add(pc, Vector2(18, 7), 0.0, "pad")
	var bb := bays(lotp, -16.2, -2.8 if north else 2.8, 12, 0.0 if north else PI)
	car("sedan", bb[2][0], bb[2][1] + PI, ["pad"])
	car("suv-luxury" if bx % 2 == 0 else "suv", bb[7][0], bb[7][1] + PI, ["pad"])
	street_trees(bx, bz, front)


## Two-storey motel facing the street, car park in front of the rooms' back wing.
func _motel_block(bx: int, bz: int, name: String, label: String) -> void:
	var L := lot(bx, bz)
	var g := location("hotel", name, L.get_center(), 24.0)
	plaza(g, L, "concrete_plaza")
	var spec: Dictionary = Plans.hotel("Motel", Vector2(L.get_center().x, L.end.y - 10.0), 0.0, 2)
	(spec["label"] as Dictionary)["text"] = label
	building(g, spec)
	var pc := Vector2(L.get_center().x, L.position.y + 9.5)
	var lotp: Node3D = pad(g, "Parking", pc, Vector2(36.0, 14.0), 0.0, "asphalt")
	ctx.occ_add(pc, Vector2(18, 7), 0.0, "pad")
	var bb := bays(lotp, -16.2, 3.0, 12, PI)
	for i in [1, 4, 8]:
		car(["truck", "sedan", "van"][[1, 4, 8].find(i)], bb[i][0], bb[i][1] + PI, ["pad"])
	street_trees(bx, bz, "s")


func _grocery_block(bx: int, bz: int, name: String, label: String) -> void:
	var L := lot(bx, bz)
	var g := location("grocery", name, L.get_center(), 24.0)
	plaza(g, L)
	var spec: Dictionary = Plans.grocery("Grocery", Vector2(L.get_center().x, L.position.y + 10.5), 0.0)
	(spec["label"] as Dictionary)["text"] = label
	building(g, spec)
	var lotp: Node3D = pad(g, "Parking", Vector2(L.get_center().x, L.end.y - 10.0), Vector2(40.0, 18.0), 0.0, "asphalt")
	ctx.occ_add(Vector2(L.get_center().x, L.end.y - 10.0), Vector2(20, 9), 0.0, "pad")
	var bb := bays(lotp, -16.2, -5.0, 12, 0.0)
	var bb2 := bays(lotp, -16.2, 3.8, 12, PI)
	car("sedan", bb[3][0], bb[3][1] + PI, ["pad"])
	car("suv", bb2[7][0], bb2[7][1] + PI, ["pad"])
	Rural.cart_corral(self, g, lotp)
	street_trees(bx, bz, "e")


func _gas_block(bx: int, bz: int, name: String, brand: String) -> void:
	var L := lot(bx, bz)
	var g := location("gas_station", name, L.get_center(), 22.0)
	var spec: Dictionary = Plans.gas_shop("GasShop", Vector2(L.get_center().x, L.end.y - 7.0), PI)
	(spec["label"] as Dictionary)["text"] = brand
	building(g, spec)
	Rural.gas_forecourt(self, g, L, brand)

## Street trees in pits on a block's sidewalk ring (1 m in from the kerb), between the lamps.
func street_trees(bx: int, bz: int, sides: String) -> void:
	var x0: float = float(CITY[bx]) + CW
	var x1: float = float(CITY[bx + 1]) - CW
	var z0: float = float(CITY[bz]) + CW
	var z1: float = float(CITY[bz + 1]) - CW
	var forest: Node3D = ctx.roots["Forest"]
	var k := 0
	for t in [0.1, 0.5, 0.9]:
		var pts: Array = []
		if sides.contains("n"): pts.append(Vector2(lerpf(x0, x1, t), z0 + 1.0))
		if sides.contains("s"): pts.append(Vector2(lerpf(x0, x1, t), z1 - 1.0))
		if sides.contains("w"): pts.append(Vector2(x0 + 1.0, lerpf(z0, z1, t)))
		if sides.contains("e"): pts.append(Vector2(x1 - 1.0, lerpf(z0, z1, t)))
		for q in pts:
			var w: Node3D = Rural.tree(self, forest, q, Rural.STREET_TREES[(bx * 7 + bz * 3 + k) % Rural.STREET_TREES.size()], 6.0 + float(k % 3) * 0.6, float(k) * 1.3, "tree", 1.3)
			if w != null:
				# cast-iron tree grate round the trunk
				var acc = Kit.Acc.new()
				acc.aabb("metal_dark", Vector3(-0.6, SIDEWALK_H - 0.005, -0.6), Vector3(0.6, SIDEWALK_H + 0.01, 0.6))
				ctx.mesh_node(w, "Grate", acc, 90.0)
			k += 1


func _city_blocks() -> void:
	# the original 4 x 4 landmark core (block indices below are core-local; + BO in the 6 x 6 grid)
	# (0,0) church + graveyard (churchyard lawn kept)
	var L := lot(0 + BO, 0 + BO)
	var g := location("church", "Saint Brigid's Church", Vector2(-86, -92), 26.0)
	building(g, Plans.church("Church", Vector2(-84.5, -98.0), PI * 0.5))   # front faces east (x = -60 avenue)
	Rural.graveyard(self, g, Rect2(L.position.x + 1.0, L.position.y + 27.0, L.size.x - 2.0, L.size.y - 28.0))
	pad(g, "Path", Vector2(-70.25, -98.0), Vector2(2.5, 3.0), 0.0, "sidewalk")
	pad(g, "Forecourt", Vector2(-71.5, -98.0), Vector2(5.0, 12.0), 0.0, "pavers_warm", false, 0.015)
	kerb_cars(0 + BO, 0 + BO, "e", ["sedan"], [0.15])
	# (1,0) apartments A
	L = lot(1 + BO, 0 + BO)
	g = location("apartments", "Maple Court Apartments", L.get_center(), 24.0)
	plaza(g, L)
	building(g, Plans.apartments("Apartments", Vector2(L.get_center().x, L.position.y + 9.0), 0.0, 4, "brick_red", "MAPLE COURT"))
	var lotp: Node3D = pad(g, "Parking", Vector2(L.get_center().x, L.end.y - 10.0), Vector2(36.0, 15.0), 0.0, "asphalt")
	ctx.occ_add(Vector2(L.get_center().x, L.end.y - 10.0), Vector2(18, 7.5), 0.0, "pad")
	var bb := bays(lotp, -16.2, -3.2, 12, 0.0)
	for i in [0, 4, 10]:
		car(["sedan", "suv", "van"][[0, 4, 10].find(i)], bb[i][0], bb[i][1] + PI, ["pad"])
	Rural.hedge_row(self, g, Vector2(L.position.x + 1, L.end.y - 1.0), Vector2(L.end.x - 1, L.end.y - 1.0), 1)
	street_trees(1 + BO, 0 + BO, "n")
	# (2,0) hotel
	L = lot(2 + BO, 0 + BO)
	g = location("hotel", "Grand Hotel", L.get_center(), 24.0)
	plaza(g, L, "concrete_plaza")
	building(g, Plans.hotel("Hotel", Vector2(L.get_center().x, L.position.y + 10.0), 0.0, 3))
	lotp = pad(g, "Parking", Vector2(L.get_center().x, L.end.y - 9.5), Vector2(36.0, 14.0), 0.0, "asphalt")
	ctx.occ_add(Vector2(L.get_center().x, L.end.y - 9.5), Vector2(18, 7), 0.0, "pad")
	bb = bays(lotp, -16.2, -3.0, 12, 0.0)
	car("taxi", bb[5][0], bb[5][1] + PI, ["pad"])
	car("suv-luxury", bb[6][0], bb[6][1] + PI, ["pad"])
	car("sedan-sports", bb[9][0], bb[9][1] + PI, ["pad"])
	street_trees(2 + BO, 0 + BO, "ns")
	# (3,0) fire station
	L = lot(3 + BO, 0 + BO)
	g = location("fire_station", "Fire Station No. 1", L.get_center(), 22.0)
	plaza(g, L, "concrete_plaza")
	building(g, Plans.fire_station("FireStation", Vector2(L.get_center().x, L.position.y + 14.0), 0.0))
	var front_z: float = L.position.y + 22.0
	pad(g, "Apron", Vector2(L.get_center().x - 4.3, (front_z + L.end.y) * 0.5), Vector2(12.0, L.end.y - front_z), 0.0, "concrete")
	ctx.occ_add(Vector2(L.get_center().x - 4.3, (front_z + L.end.y) * 0.5), Vector2(6, (L.end.y - front_z) * 0.5), 0.0, "pad")
	# both engines are parked inside the bays (drivable, from the interiors library); the apron in front stays clear
	var staff := Vector2((L.get_center().x + 3.5 + L.end.x) * 0.5, front_z + 7.0)
	var sp_node: Node3D = pad(g, "StaffParking", staff, Vector2(L.end.x - L.get_center().x - 3.5, 10.0), 0.0, "asphalt")
	ctx.occ_add(staff, Vector2((L.end.x - L.get_center().x - 3.5) * 0.5, 5.0), 0.0, "pad")
	var sb := bays(sp_node, -5.4, 0.0, 4, 0.0)
	car("suv", sb[1][0], sb[1][1] + PI, ["pad"])
	# (0,1) grocery + car park
	L = lot(0 + BO, 1 + BO)
	g = location("grocery", "Fresh Mart Grocery", L.get_center(), 24.0)
	plaza(g, L)
	building(g, Plans.grocery("Grocery", Vector2(L.get_center().x, L.position.y + 10.5), 0.0))
	lotp = pad(g, "Parking", Vector2(L.get_center().x, L.end.y - 10.0), Vector2(40.0, 18.0), 0.0, "asphalt")
	ctx.occ_add(Vector2(L.get_center().x, L.end.y - 10.0), Vector2(20, 9), 0.0, "pad")
	bb = bays(lotp, -16.2, -5.0, 12, 0.0)
	var bb2 := bays(lotp, -16.2, 3.8, 12, PI)
	for i in [2, 9]:
		car(["suv", "hatchback-sports"][[2, 9].find(i)], bb[i][0], bb[i][1] + PI, ["pad"])
	car("delivery", bb2[4][0], bb2[4][1] + PI, ["pad"])
	car("sedan", bb2[10][0], bb2[10][1] + PI, ["pad"])
	Rural.cart_corral(self, g, lotp)
	street_trees(0 + BO, 1 + BO, "w")
	# (1,1) town square
	Rural.town_square(self, lot(1 + BO, 1 + BO))
	# (2,1) shops: diner, pharmacy, hardware, built up to the Main Street (south) sidewalk; service alley behind
	L = lot(2 + BO, 1 + BO)
	g = location("shops", "Main Street Shops", L.get_center(), 24.0)
	plaza(g, L)
	var sy: float = L.end.y - 7.0
	building(g, Plans.shop("Diner", "diner", Vector2(L.position.x + 7.0, sy), 0.0, 13.0, 14.0, "diner", "brick_red", "ROSIE'S DINER", "diner", "checker"))
	building(g, Plans.shop("Pharmacy", "pharmacy", Vector2(L.position.x + 21.0, sy), 0.0, 13.0, 14.0, "hospital_pharmacy", "plaster_white", "PHARMACY", "pharmacy", "lino_mint"))
	building(g, Plans.shop("Hardware", "hardware", Vector2(L.position.x + 35.0, sy), 0.0, 13.0, 14.0, "hardware_store", "brick_brown", "HARDWARE", "hardware", "concrete_floor"))
	pad(g, "Alley", Vector2(L.get_center().x, L.position.y + 9.0), Vector2(42.0, 18.0), 0.0, "asphalt")
	ctx.occ_add(Vector2(L.get_center().x, L.position.y + 9.0), Vector2(21, 9), 0.0, "pad")
	Rural.dumpsters(self, g, [Vector2(L.position.x + 4.0, L.position.y + 18.5), Vector2(L.position.x + 27.0, L.position.y + 18.5)])
	car("delivery-flat", Vector2(L.position.x + 21.0, L.position.y + 7.0), yaw_to(Vector2(1, 0)), ["pad"])
	street_trees(2 + BO, 1 + BO, "s")
	# (3,1) police station
	L = lot(3 + BO, 1 + BO)
	g = location("police_station", "Police Department", L.get_center(), 24.0)
	plaza(g, L, "concrete_plaza")
	building(g, Plans.police("PoliceStation", Vector2(L.get_center().x, L.position.y + 9.0), 0.0))
	lotp = pad(g, "Parking", Vector2(L.get_center().x, L.end.y - 11.0), Vector2(40.0, 20.0), 0.0, "asphalt")
	ctx.occ_add(Vector2(L.get_center().x, L.end.y - 11.0), Vector2(20, 10), 0.0, "pad")
	bb = bays(lotp, -16.2, -6.0, 12, 0.0)
	for i in [1, 2, 3, 4, 5]:
		car("police", bb[i][0], bb[i][1] + PI, ["pad"])   # nose out toward the street (backed into the bays)
	car("police", bb[7][0], bb[7][1] + PI, ["pad"])
	car("van", bb[10][0], bb[10][1] + PI, ["pad"])
	Rural.low_wall(self, g, Rect2(L.position.x, L.end.y - 21.0, L.size.x, 21.0), "s", 8.0)
	street_trees(3 + BO, 1 + BO, "n")
	# (0,2) apartments B (front faces north onto z = 0)
	L = lot(0 + BO, 2 + BO)
	g = location("apartments", "Oakwood Apartments", L.get_center(), 24.0)
	plaza(g, L)
	building(g, Plans.apartments("Apartments", Vector2(L.get_center().x, L.position.y + 9.0), PI, 4, "brick_brown", "OAKWOOD"))
	lotp = pad(g, "Parking", Vector2(L.get_center().x, L.end.y - 9.0), Vector2(36.0, 14.0), 0.0, "asphalt")
	ctx.occ_add(Vector2(L.get_center().x, L.end.y - 9.0), Vector2(18, 7), 0.0, "pad")
	bb = bays(lotp, -16.2, 3.0, 12, PI)
	car("suv", bb[2][0], bb[2][1] + PI, ["pad"])
	car("sedan", bb[7][0], bb[7][1] + PI, ["pad"])
	car("truck", bb[10][0], bb[10][1] + PI, ["pad"])
	street_trees(0 + BO, 2 + BO, "n")
	# (1,2) hospital (front faces north onto z = 0; ER on the east side)
	L = lot(1 + BO, 2 + BO)
	g = location("hospital", "St. Mary's Hospital", L.get_center(), 28.0)
	plaza(g, L, "concrete_plaza")
	var hp := Vector2(L.position.x + 18.5, L.position.y + 11.0)
	# mirrored plan + yaw PI: front faces north (z = 0 avenue), ER and its ambulance canopy on the east side
	building(g, Plans.mirror_x(Plans.hospital("Hospital", hp, PI)))
	var ex: float = hp.x + 18.0
	pad(g, "AmbulanceBay", Vector2((ex + L.end.x) * 0.5, hp.y + 4.0), Vector2(L.end.x - ex, 24.0), 0.0, "concrete")
	ctx.occ_add(Vector2((ex + L.end.x) * 0.5, hp.y + 4.0), Vector2((L.end.x - ex) * 0.5, 12.0), 0.0, "pad")
	# ER door at (ex, hp.y - 2): ambulances in the bay beside it (south, under / past the canopy), noses north
	car("ambulance", Vector2(ex + 2.4, hp.y + 6.0), yaw_to(Vector2(0, -1)), ["pad"])
	car("ambulance", Vector2(ex + 2.4, hp.y + 12.8), yaw_to(Vector2(0, -1)), ["pad"])
	lotp = pad(g, "Parking", Vector2(L.position.x + 18.0, L.end.y - 8.0), Vector2(34.0, 14.0), 0.0, "asphalt")
	ctx.occ_add(Vector2(L.position.x + 18.0, L.end.y - 8.0), Vector2(17, 7), 0.0, "pad")
	bb = bays(lotp, -14.85, -2.8, 11, 0.0)
	car("sedan", bb[1][0], bb[1][1] + PI, ["pad"])
	car("suv", bb[8][0], bb[8][1] + PI, ["pad"])
	street_trees(1 + BO, 2 + BO, "n")
	# (2,2) downtown: storefronts + offices built up to the sidewalks, parking court behind
	Rural.downtown_block(self, lot(2 + BO, 2 + BO), 0)
	# (3,2) gas station
	L = lot(3 + BO, 2 + BO)
	g = location("gas_station", "Quik Gas", L.get_center(), 22.0)
	building(g, Plans.gas_shop("GasShop", Vector2(L.get_center().x, L.end.y - 7.0), PI))
	Rural.gas_forecourt(self, g, L)
	# (0,3) downtown
	Rural.downtown_block(self, lot(0 + BO, 3 + BO), 1)
	# (1,3) town hall on a paved civic plaza
	L = lot(1 + BO, 3 + BO)
	g = location("office", "Town Hall", L.get_center(), 22.0)
	plaza(g, L, "concrete_plaza")
	building(g, Plans.town_hall("TownHall", Vector2(L.get_center().x, L.position.y + 10.0), PI, "TOWN HALL"))
	lotp = pad(g, "Parking", Vector2(L.get_center().x, L.end.y - 9.0), Vector2(36.0, 14.0), 0.0, "asphalt")
	ctx.occ_add(Vector2(L.get_center().x, L.end.y - 9.0), Vector2(18, 7), 0.0, "pad")
	bb = bays(lotp, -16.2, -2.8, 12, 0.0)
	car("sedan", bb[3][0], bb[3][1] + PI, ["pad"])
	car("suv-luxury", bb[6][0], bb[6][1] + PI, ["pad"])
	street_trees(1 + BO, 3 + BO, "n")
	# (2,3) downtown
	Rural.downtown_block(self, lot(2 + BO, 3 + BO), 2)
	# (3,3) warehouse with yard and loading dock
	L = lot(3 + BO, 3 + BO)
	g = location("warehouse", "Riverside Logistics Warehouse", L.get_center(), 26.0)
	building(g, Plans.warehouse("Warehouse", Vector2(L.get_center().x + 3.0, L.position.y + 11.0), 0.0))
	Rural.warehouse_yard(self, g, L)
	# kerbside parking on a few avenues
	kerb_cars(1 + BO, 1 + BO, "n", ["sedan", "suv"], [0.15, 0.7])
	kerb_cars(2 + BO, 1 + BO, "s", ["van"], [0.43])
	kerb_cars(0 + BO, 2 + BO, "e", ["hatchback-sports", "taxi"], [0.3, 0.8])
	kerb_cars(2 + BO, 2 + BO, "w", ["sedan", "suv"], [0.25, 0.75])
	kerb_cars(0 + BO, 3 + BO, "e", ["sedan-sports"], [0.5])


# ------------------------------------------------------------------ street furniture
	_city_ring_blocks()


func _street_furniture() -> void:
	var lights: Node3D = ctx.roots["StreetLights"]
	var tl: Node3D = ctx.roots["TrafficLights"]
	var signs: Node3D = ctx.roots["Signs"]
	var n := 0
	# city: lamps along every block side, 1 m in from the kerb, arm over the road, every ~20 m
	for bz in CITY.size() - 1:
		for bx in CITY.size() - 1:
			var x0: float = float(CITY[bx]) + CW
			var x1: float = float(CITY[bx + 1]) - CW
			var z0: float = float(CITY[bz]) + CW
			var z1: float = float(CITY[bz + 1]) - CW
			for t in [0.25, 0.75]:
				_lamp(lights, Vector2(lerpf(x0, x1, t), z0 + 0.7), Vector2(0, -1), n)
				n += 1
				_lamp(lights, Vector2(lerpf(x0, x1, 1.0 - t) + 1.5, z1 - 0.7), Vector2(0, 1), n)
				n += 1
				_lamp(lights, Vector2(x0 + 0.7, lerpf(z0, z1, t) + 1.5), Vector2(-1, 0), n)
				n += 1
				_lamp(lights, Vector2(x1 - 0.7, lerpf(z0, z1, 1.0 - t)), Vector2(1, 0), n)
				n += 1
	# suburbs: one lamp per block side on the inner side of the ring road and of the middle ring street
	for R in [MID, RING]:
		for s in [-1.0, 1.0]:
			var stops: Array = [-R] + CITY + [R]
			for i in stops.size() - 1:
				var mid: float = (float(stops[i]) + float(stops[i + 1])) * 0.5
				_lamp(lights, Vector2(mid, s * (R - SW - 0.6)), Vector2(0, s), n)
				n += 1
				_lamp(lights, Vector2(s * (R - SW - 0.6), mid), Vector2(s, 0), n)
				n += 1
	# traffic lights on the 9 inner junctions: one per approach, on the near-right corner
	var ti := 0
	for xi in range(1, CITY.size() - 1):
		for zi in range(1, CITY.size() - 1):
			var c := Vector2(float(CITY[xi]), float(CITY[zi]))
			for d in [Vector2(0, -1), Vector2(0, 1), Vector2(1, 0), Vector2(-1, 0)]:
				# approach from direction d: traffic comes in heading -d, its right-hand kerb corner
				var heading: Vector2 = -d
				var right := Vector2(-heading.y, heading.x)
				var pos: Vector2 = c + d * (CW + 0.8) + right * (CW + 0.8)
				var w: Node3D = ctx.place(tl, K + "city-kit-roads/traffic-light.glb", Vector3(pos.x, SIDEWALK_H, pos.y), yaw_to(heading) + PI,
					{"h": 4.6, "col": "box", "col_size": Vector3(0.35, 4.6, 0.35), "name": "TrafficLight_%d" % ti, "occ": "street", "vis": 220.0})
				ti += 1
				var _w := w
	# stop signs where suburban streets meet the ring road and at the country road ends
	var si := 0
	# (and where they cross the middle ring street: all-way stops, a sign on each continuation approach)
	for R in [MID, RING]:
		for s in [-1.0, 1.0]:
			for L in CITY:
				var c1 := Vector2(float(L), s * R)
				var heading := Vector2(0, s)
				var right := Vector2(-heading.y, heading.x)
				var p: Vector2 = c1 - heading * (SW + 1.2) + right * (SW + 1.0)
				ctx.place(signs, K + "city-kit-roads/road-sign-stop.glb", Vector3(p.x, height(p.x, p.y) + 0.06, p.y), yaw_to(heading) + PI,
					{"h": 2.4, "col": "box", "col_size": Vector3(0.2, 2.4, 0.2), "name": "Stop_%d" % si, "occ": "street", "vis": 150.0})
				si += 1
				var c2 := Vector2(s * R, float(L))
				heading = Vector2(s, 0)
				right = Vector2(-heading.y, heading.x)
				p = c2 - heading * (SW + 1.2) + right * (SW + 1.0)
				ctx.place(signs, K + "city-kit-roads/road-sign-stop.glb", Vector3(p.x, height(p.x, p.y) + 0.06, p.y), yaw_to(heading) + PI,
					{"h": 2.4, "col": "box", "col_size": Vector3(0.2, 2.4, 0.2), "name": "Stop_%d" % si, "occ": "street", "vis": 150.0})
				si += 1
	# wooden utility poles with a cross-arm and three wires along each country road (one merged line per road)
	var pi := 0
	for s in [-1.0, 1.0]:
		for axis in [0, 1]:
			var acc = Kit.Acc.new()
			var cols: Array = []
			var prev: Array = []
			var d := RING + 14.0
			while d < HALF - 2.0:
				var p2 := Vector2(COUNTRY + 2.5, s * d) if axis == 0 else Vector2(s * d, COUNTRY + 2.5)
				var y: float = height(p2.x, p2.y)
				acc.cylinder("boards_grey", p2.x, p2.y, y - 0.3, y + 8.6, 0.13, 8, true)
				var arm := Vector3(1.0, 0, 0) if axis == 0 else Vector3(0, 0, 1.0)
				var top := Vector3(p2.x, y + 8.0, p2.y)
				acc.box("boards_grey", top, Vector3(0.12, 0.12, 0.12) + arm.abs() * 1.8)
				var ends: Array = [top - arm * 0.8 + Vector3(0, 0.12, 0), top + Vector3(0, 0.12, 0), top + arm * 0.8 + Vector3(0, 0.12, 0)]
				for e in ends:
					acc.box("sign_white", e, Vector3(0.07, 0.14, 0.07))
				if prev.size() == 3:
					for k in 3:
						var a: Vector3 = prev[k]
						var b: Vector3 = ends[k]
						var mid := (a + b) * 0.5 - Vector3(0, 0.35, 0)
						var length: float = a.distance_to(b)
						var dir: Vector3 = (b - a).normalized()
						var bas := Basis.looking_at(dir, Vector3.UP)
						acc.box("metal_dark", (a + mid) * 0.5, Vector3(0.025, 0.025, length * 0.5), Basis.looking_at((mid - a).normalized(), Vector3.UP))
						acc.box("metal_dark", (mid + b) * 0.5, Vector3(0.025, 0.025, length * 0.5), Basis.looking_at((b - mid).normalized(), Vector3.UP))
						var _b := bas
				prev = ends
				if d < WALL - 3.0:
					cols.append([Vector3(p2.x, y + 4.0, p2.y), Vector3(0.3, 8.6, 0.3), Basis.IDENTITY])
					ctx.occ_add(p2, Vector2(0.3, 0.3), 0.0, "street")
				pi += 1
				d += 32.0
			var line := Node3D.new()
			line.name = "PowerLine_%d_%d" % [int(s), axis]
			lights.add_child(line)
			ctx.mesh_node(line, "Mesh", acc, 0.0)
			ctx.collision_body(line, "Collision", cols)
	ctx.stats["street_lights"] = n
	ctx.stats["traffic_lights"] = ti
	_lamp_meshes()


## Street lamp at p (xz) with its arm reaching toward `to_road` (unit xz). Model arm points along -Z.
## Lit at night: an emissive lens under the head (merged into StreetLights/LampLenses), a fake light pool on the ground
## (StreetLights/LampPools, shown at night) and a hidden SpotLight3D that scripts/world2/lights2.gd switches on for the
## few lamps nearest the camera.
func _lamp(parent: Node3D, p: Vector2, to_road: Vector2, i: int) -> void:
	var yaw: float = atan2(-to_road.x, -to_road.y)
	var base_y: float = height(p.x, p.y) + (SIDEWALK_H if is_downtown(p) else 0.06)
	var w: Node3D = ctx.place(parent, K + "city-kit-roads/light-square.glb", Vector3(p.x, base_y, p.y), yaw,
		{"h": 7.0, "col": "box", "col_size": Vector3(0.3, 7.0, 0.3), "col_off": Vector3(0, 0, 0.0), "name": "Lamp_%d" % i, "occ": "street", "vis": 260.0})
	if w == null:
		return
	# light-square.glb (scaled to 7 m): pole at local z ~ +1.39, lamp head at the arm end, local (0, ~6.85, -1.25)
	var head_local := Vector3(0, LAMP_HEAD_Y, LAMP_HEAD_Z)
	var head: Vector3 = w.transform * head_local
	var b := Basis(Vector3.UP, yaw)
	lens_acc.box("lamp_lens", head + Vector3(0, -0.06, 0), Vector3(0.32, 0.05, 0.62), b)
	var pc := Vector2(head.x, head.z)
	var r := 5.5
	# light pool draped on the ground under the lamp head (11 cm up, over kerbs and sidewalk)
	terrain.drape(pool_acc, "lamp_pool", PackedVector2Array([Vector2(pc.x - r, pc.y - r), Vector2(pc.x + r, pc.y - r), Vector2(pc.x + r, pc.y + r), Vector2(pc.x - r, pc.y + r)]),
		0.11, Vector3.ZERO, func(x: float, z: float) -> Vector2: return Vector2((x - pc.x + r) / (2.0 * r), (z - pc.y + r) / (2.0 * r)))
	var sl := SpotLight3D.new()
	sl.name = "Light"
	sl.position = head_local + Vector3(0, -0.15, 0)
	sl.rotation = Vector3(-PI * 0.5, 0, 0)   # straight down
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


const LAMP_HEAD_Y := 6.82
const LAMP_HEAD_Z := -1.25
var lens_acc = Kit.Acc.new()
var pool_acc = Kit.Acc.new()


## Merged lamp lenses (always drawn, emissive at night) and light pools (shown at night only) for every street lamp.
func _lamp_meshes() -> void:
	var lights: Node3D = ctx.roots["StreetLights"]
	var ln: MeshInstance3D = ctx.mesh_node(lights, "LampLenses", lens_acc, 2000.0)
	if ln != null:
		ln.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var pn: MeshInstance3D = ctx.mesh_node(lights, "LampPools", pool_acc, 2000.0)
	if pn != null:
		pn.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		pn.visible = false
		pn.add_to_group("w2_lamp_pool", true)


# ------------------------------------------------------------------ boundary

## Invisible walls on the map edge (collision only) + road-closed barricades where the country roads leave.
func _boundary() -> void:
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
	# barricades: concrete barriers across the road 4 m inside the wall
	var bi := 0
	for s in [-1.0, 1.0]:
		for axis in [0, 1]:
			for k in [-1.5, 1.5]:
				var p := Vector2(k, s * (WALL - 4.0)) if axis == 0 else Vector2(s * (WALL - 4.0), k)
				var yaw: float = PI * 0.5 if axis == 0 else 0.0
				ctx.place(b, K + "city-kit-roads/construction-barrier.glb", Vector3(p.x, height(p.x, p.y), p.y), yaw,
					{"h": 1.0, "col": "box", "name": "Barrier_%d" % bi})
				bi += 1
			var sp2 := Vector2(COUNTRY + 1.8, s * (WALL - 6.0)) if axis == 0 else Vector2(s * (WALL - 6.0), COUNTRY + 1.8)
			var ry: float = (0.0 if s < 0 else PI) if axis == 0 else (PI * 0.5 if s < 0 else -PI * 0.5)
			_closed_sign(b, "RoadClosed_%d" % bi, sp2, ry)
			ctx.place(b, K + "city-kit-roads/construction-light.glb", Vector3(-sp2.x if axis == 0 else sp2.x, height(sp2.x, sp2.y), sp2.y if axis == 0 else -sp2.y), ry,
				{"h": 1.3, "col": "box", "name": "BarrierLight_%d" % bi})


## "ROAD CLOSED" sign: a reflective board with an orange/white striped rail on two steel posts (merged mesh + collider),
## lettering on the board face (facing the way you arrive, i.e. toward the town).
func _closed_sign(parent: Node3D, nm: String, p: Vector2, ry: float) -> void:
	var node := Node3D.new()
	node.name = nm
	var y: float = height(p.x, p.y)
	node.transform = Transform3D(Basis(Vector3.UP, ry), Vector3(p.x, y, p.y))
	parent.add_child(node)
	var acc = Kit.Acc.new()
	for x in [-1.05, 1.05]:
		acc.aabb("metal_light", Vector3(x - 0.04, -0.3, -0.04), Vector3(x + 0.04, 2.25, 0.04))
	# board 2.6 x 0.9 m, red frame, white face
	acc.aabb("sign_red", Vector3(-1.3, 1.25, -0.03), Vector3(1.3, 2.2, 0.02))
	acc.aabb("sign_white", Vector3(-1.22, 1.32, 0.02), Vector3(1.22, 2.13, 0.035))
	# striped barricade rail under the board
	for k in 8:
		var x0: float = -1.3 + float(k) * 2.6 / 8.0
		acc.aabb("sign_orange" if k % 2 == 0 else "sign_white", Vector3(x0, 0.75, -0.05), Vector3(x0 + 2.6 / 8.0, 1.0, 0.05))
	ctx.mesh_node(node, "Board", acc, 160.0)
	ctx.collision_body(node, "Collision", [[Vector3(0, 1.0, 0), Vector3(2.6, 2.0, 0.15), Basis.IDENTITY]])
	var lab := Label3D.new()
	lab.name = "Text"
	lab.text = "ROAD CLOSED"
	lab.font_size = 72
	# fit the lettering inside the 2.44 m white face (2.2 m of text, side margins), whatever the font's advance widths
	var font: Font = lab.font if lab.font != null else ThemeDB.fallback_font
	var text_px: float = font.get_string_size(lab.text, HORIZONTAL_ALIGNMENT_LEFT, -1, lab.font_size).x
	lab.pixel_size = minf(0.0068, 2.2 / maxf(text_px, 1.0))
	lab.set_meta("text_width_m", text_px * lab.pixel_size)
	lab.outline_size = 0
	lab.modulate = Color(0.75, 0.05, 0.05)
	lab.double_sided = false
	lab.position = Vector3(0, 1.73, 0.04)
	lab.visibility_range_end = 90.0
	node.add_child(lab)
	ctx.occ_add(p, Vector2(1.4, 0.3), ry, "street")


# ------------------------------------------------------------------ zombies / markers

## Zombie spawn points: sidewalks, car parks, yards, farmyards and fields; outdoors only (the spawner seats them on
## the highest ground under the point). Kept off buildings and cars.
const ZOMBIE_MARKERS := 650   # 300 on the 600 m map; ~2.2x the area


func _zombie_spawns() -> void:
	var r := RandomNumberGenerator.new()
	r.seed = 99
	var pts: Array = []
	var tries := 0
	while pts.size() < ZOMBIE_MARKERS and tries < 60000:
		tries += 1
		var x := r.randf_range(-WALL + 8.0, WALL - 8.0)
		var z := r.randf_range(-WALL + 8.0, WALL - 8.0)
		var m: float = maxf(absf(x), absf(z))
		# density: city ~45 %, suburbs ~30 %, farmland ~25 % (by marker count)
		var zone_ok := (m < CITY_EDGE + 10.0) or (m < RING + 5.0 and r.randf() < 0.65) or (r.randf() < 0.3)
		if not zone_ok:
			continue
		if Vector2(x, z).distance_to(spawn_center) < 45.0:
			continue   # keep the player spawn park clear
		var rect := {"c": Vector2(x, z), "half": Vector2(1.2, 1.2), "yaw": 0.0, "tag": "z"}
		if not ctx.occ_free(rect, ["pad", "z", "field", "lawn"]):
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


func _markers() -> void:
	pass   # markers are written by bake_world2.gd from ctx records (so they can be typed nodes)

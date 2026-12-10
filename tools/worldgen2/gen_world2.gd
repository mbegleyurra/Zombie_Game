extends RefCounted
## Dead Acres 2 world generator (bake-only, deterministic). Builds the whole world as plain nodes under seven
## sub-scene roots (Terrain, Roads, Buildings, Vegetation, Props, Vehicles, Markers); tools/bake_world2.gd saves them.
##
## Layout (metres, +X east, +Z south, map edge = invisible wall at +-300, terrain to +-320):
##   City centre   4 x 4 blocks between streets at x, z = -120, -60, 0, 60, 120 (12 m avenues, 3 m sidewalks)
##   Suburbs       ring 126..185 m: streets continue outward, ring road at +-185, houses on 24 x 25 m lots
##   Farmland      outside the ring: country roads (x = 0, z = 0) to the edge, 4 farmsteads, fields, woods
## Landmarks per block (bx, bz from north-west): see BLOCKS.

const Kit = preload("res://tools/worldgen2/w2_kit.gd")
const Ctx = preload("res://tools/worldgen2/w2_ctx.gd")
const Plans = preload("res://tools/worldgen2/w2_plans.gd")
const Bld = preload("res://tools/worldgen2/w2_building.gd")
const Rural = preload("res://tools/worldgen2/w2_rural.gd")
const VehicleScript = preload("res://scripts/vehicles/vehicle.gd")

const HALF := 320.0
const WALL := 300.0
const CITY := [-120.0, -60.0, 0.0, 60.0, 120.0]
const CW := 6.0        # city avenue half width
const CSW := 3.0       # city sidewalk width
const RING := 185.0
const SW := 4.0        # suburban street half width
const SSW := 2.0       # suburban sidewalk width
const COUNTRY := 3.5   # country road half width
const SIDEWALK_H := 0.08
const K := "res://assets/kenney/"
const KF := "res://assets/kaykit/forest/KayKit_Forest_Nature_Pack_1.0_FREE/Assets/gltf/"

var ctx
var noise := FastNoiseLite.new()
var noise2 := FastNoiseLite.new()
var flats: Array = []          # [x0, z0, x1, z1, blend] rectangles forced flat (h = 0) in the farmland
var road_segs: Array = []      # [ax, az, bx, bz, half_width, type]
var loc_id: int = 0
var spawn_center := Vector2.ZERO
var car_count: int = 0


func generate():
	ctx = Ctx.new()
	noise.seed = 4242
	noise.frequency = 0.0065
	noise.fractal_octaves = 3
	noise2.seed = 777
	noise2.frequency = 0.03
	ctx.height_fn = Callable(self, "height")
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
	Rural.setup_flats(self)
	_roads()
	_city_sidewalks()
	_city_blocks()
	Rural.suburbs(self)
	Rural.farms(self)
	_street_furniture()
	Rural.woods(self)
	_boundary()
	_terrain()
	_zombie_spawns()
	_markers()
	return ctx


# ------------------------------------------------------------------ terrain

## Ground height: exactly 0 in the city and suburbs (|x|, |z| <= 192), gentle rolling farmland outside
## (+-2.5 m), flattened along country roads, farm lanes and farmsteads.
func height(x: float, z: float) -> float:
	var m: float = maxf(absf(x), absf(z))
	if m <= 192.0:
		return 0.0
	var t: float = smoothstep(192.0, 222.0, m)
	# country roads along x = 0 and z = 0
	var dr := INF
	if absf(z) > 185.0:
		dr = minf(dr, absf(x))
	if absf(x) > 185.0:
		dr = minf(dr, absf(z))
	t *= smoothstep(COUNTRY + 3.0, COUNTRY + 16.0, dr)
	for f in flats:
		var dx: float = maxf(maxf(float(f[0]) - x, x - float(f[2])), 0.0)
		var dz: float = maxf(maxf(float(f[1]) - z, z - float(f[3])), 0.0)
		var d: float = sqrt(dx * dx + dz * dz)
		t *= smoothstep(0.0, float(f[4]), d)
		if t <= 0.0:
			return 0.0
	var n: float = noise.get_noise_2d(x, z) * 2.4 + noise2.get_noise_2d(x, z) * 0.35 + 0.5
	return n * t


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
			var st := SurfaceTool.new()
			st.begin(Mesh.PRIMITIVE_TRIANGLES)
			for j in cells + 1:
				for i in cells + 1:
					var x: float = ox + float(i) * STEP
					var z: float = oz + float(j) * STEP
					var y: float = height(x, z)
					var nrm := _normal(x, z)
					st.set_normal(nrm)
					st.set_color(_ground_tint(x, z))
					st.set_uv(Vector2(x, z) / 4.0)
					st.add_vertex(Vector3(x - ox - CHUNK * 0.5, y, z - oz - CHUNK * 0.5))
			for j in cells:
				for i in cells:
					var a: int = j * (cells + 1) + i
					var b: int = a + 1
					var c: int = a + cells + 1
					var d: int = c + 1
					# clockwise as seen from above (Godot front face)
					st.add_index(a)
					st.add_index(b)
					st.add_index(c)
					st.add_index(b)
					st.add_index(d)
					st.add_index(c)
			var mesh := st.commit()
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
			var shape: Shape3D = mesh.create_trimesh_shape()
			DirAccess.make_dir_recursive_absolute(Ctx.RES + "shapes")
			var sp: String = Ctx.RES + "shapes/terrain_%d_%d.res" % [cx, cz]
			ResourceSaver.save(shape, sp, ResourceSaver.FLAG_COMPRESS)
			cs.shape = load(sp)
			body.add_child(cs)
			mi.add_child(body)


func _normal(x: float, z: float) -> Vector3:
	var e := 1.0
	return Vector3(height(x - e, z) - height(x + e, z), 2.0 * e, height(x, z - e) - height(x, z + e)).normalized()


func _ground_tint(x: float, z: float) -> Color:
	var v: float = 0.88 + 0.12 * noise2.get_noise_2d(x * 0.7, z * 0.7)
	var m: float = maxf(absf(x), absf(z))
	var c := Color(v, v, v * 0.95)
	if m > 192.0:
		c = Color(v * 1.04, v, v * 0.82)   # drier farmland grass
	return c


# ------------------------------------------------------------------ roads

func _seg(a: Vector2, b: Vector2, hw: float, type: String) -> void:
	road_segs.append([a.x, a.y, b.x, b.y, hw, type])


## Axis-aligned road piece from a to b (centreline), half width hw, UV-mapped texture.
func _road_piece(parent: Node3D, name: String, a: Vector2, b: Vector2, hw: float, mat: String, span: float) -> void:
	var acc = Kit.Acc.new()
	var along_x: bool = absf(b.y - a.y) < 0.01
	var length: float = absf(b.x - a.x) if along_x else absf(b.y - a.y)
	var c := (a + b) * 0.5
	var y := 0.025
	var p: Array
	if along_x:
		var x0: float = minf(a.x, b.x) - c.x
		var x1: float = maxf(a.x, b.x) - c.x
		p = [Vector3(x0, y, hw), Vector3(x1, y, hw), Vector3(x1, y, -hw), Vector3(x0, y, -hw)]
		var v0: float = minf(a.x, b.x) / span
		var v1: float = maxf(a.x, b.x) / span
		acc.quad(mat, p, [Vector2(1, v0), Vector2(1, v1), Vector2(0, v1), Vector2(0, v0)])
	else:
		var z0: float = minf(a.y, b.y) - c.y
		var z1: float = maxf(a.y, b.y) - c.y
		p = [Vector3(-hw, y, z1), Vector3(hw, y, z1), Vector3(hw, y, z0), Vector3(-hw, y, z0)]
		var v0: float = minf(a.y, b.y) / span
		var v1: float = maxf(a.y, b.y) / span
		acc.quad(mat, p, [Vector2(0, v1), Vector2(1, v1), Vector2(1, v0), Vector2(0, v0)])
	var _l := length
	var node := Node3D.new()
	node.name = name
	node.position = Vector3(c.x, 0, c.y)
	parent.add_child(node)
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
	node.position = Vector3(c.x, 0, c.y)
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
		_seg(Vector2(-120 - CW, L), Vector2(120 + CW, L), CW, "city")
		_seg(Vector2(L, -120 - CW), Vector2(L, 120 + CW), CW, "city")
	for x in CITY:
		for z in CITY:
			var arms: Array = []
			if z > -120.0: arms.append("n")
			if z < 120.0: arms.append("s")
			if x < 120.0: arms.append("e")
			if x > -120.0: arms.append("w")
			_junction(roads, "Junction_%03d" % ji, Vector2(x, z), CW, arms)
			ji += 1
	# suburban continuations of every avenue (city edge -> ring road)
	for L in CITY:
		for s in [-1.0, 1.0]:
			var a: float = s * (120.0 + CW)
			var b: float = s * (RING - SW)
			_road_piece(roads, "Road_%03d" % ri, Vector2(L, a), Vector2(L, b), SW, "road_suburb", 12.0)
			ri += 1
			_road_piece(roads, "Road_%03d" % ri, Vector2(a, L), Vector2(b, L), SW, "road_suburb", 12.0)
			ri += 1
			_seg(Vector2(L, a), Vector2(L, s * RING), SW, "suburb")
			_seg(Vector2(a, L), Vector2(s * RING, L), SW, "suburb")
	# ring road
	var ring_stops: Array = [-RING] + CITY + [RING]
	for s in [-1.0, 1.0]:
		for i in ring_stops.size() - 1:
			var a: float = float(ring_stops[i]) + SW
			var b: float = float(ring_stops[i + 1]) - SW
			_road_piece(roads, "Road_%03d" % ri, Vector2(a, s * RING), Vector2(b, s * RING), SW, "road_suburb", 12.0)
			ri += 1
			_road_piece(roads, "Road_%03d" % ri, Vector2(s * RING, a), Vector2(s * RING, b), SW, "road_suburb", 12.0)
			ri += 1
		_seg(Vector2(-RING, s * RING), Vector2(RING, s * RING), SW, "suburb")
		_seg(Vector2(s * RING, -RING), Vector2(s * RING, RING), SW, "suburb")
		for p in ring_stops:
			_junction(roads, "Junction_%03d" % ji, Vector2(float(p), s * RING), SW, [])
			ji += 1
			if absf(float(p)) < RING - 1.0:
				_junction(roads, "Junction_%03d" % ji, Vector2(s * RING, float(p)), SW, [])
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
	for bz in 4:
		for bx in 4:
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
			var e: float = s * (120.0 + CW)
			_sidewalk_strip(parent, "Edge_%d_%d_x" % [i, int(s)], Rect2(a, minf(e, e + s * CSW), b - a, CSW), "z", s)
			_sidewalk_strip(parent, "Edge_%d_%d_z" % [i, int(s)], Rect2(minf(e, e + s * CSW), a, CSW, b - a), "x", s)


## Sidewalk ring inside a block outline (outer edge at the road edge), with a kerb along the road.
func _sidewalk_ring(parent: Node3D, name: String, x0: float, z0: float, x1: float, z1: float, w: float) -> void:
	var acc = Kit.Acc.new()
	var cols: Array = []
	var hgt := SIDEWALK_H
	var rects := [Rect2(x0, z0, x1 - x0, w), Rect2(x0, z1 - w, x1 - x0, w), Rect2(x0, z0 + w, w, z1 - z0 - 2 * w), Rect2(x1 - w, z0 + w, w, z1 - z0 - 2 * w)]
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
	parent.add_child(node)
	var mi: MeshInstance3D = ctx.mesh_node(node, "Surface", acc, 0.0)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ctx.collision_body(node, "Collision", cols)
	for r in rects:
		var rr2: Rect2 = r
		ctx.paint_rect(rr2.get_center(), rr2.size, 0.0, Color(0.62, 0.61, 0.58))


## Straight sidewalk strip (kerb on the side facing the road: kerb_axis/kerb_sign say where the road is).
func _sidewalk_strip(parent: Node3D, name: String, r: Rect2, kerb_axis: String, kerb_sign: float, hgt: float = SIDEWALK_H, collide: bool = true) -> void:
	var acc = Kit.Acc.new()
	acc.aabb("sidewalk", Vector3(r.position.x, -0.1, r.position.y), Vector3(r.end.x, hgt, r.end.y), ["-y"])
	var kw := 0.2
	if kerb_axis == "z":
		var zk: float = r.position.y if kerb_sign > 0 else r.end.y - kw
		acc.aabb("concrete", Vector3(r.position.x, -0.1, zk), Vector3(r.end.x, hgt + 0.004, zk + kw), ["-y"])
	else:
		var xk: float = r.position.x if kerb_sign > 0 else r.end.x - kw
		acc.aabb("concrete", Vector3(xk, -0.1, r.position.y), Vector3(xk + kw, hgt + 0.004, r.end.y), ["-y"])
	var node := Node3D.new()
	node.name = name
	parent.add_child(node)
	var mi: MeshInstance3D = ctx.mesh_node(node, "Surface", acc, 0.0)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if collide:
		ctx.collision_body(node, "Collision", [[Vector3(r.get_center().x, (hgt - 0.1) * 0.5, r.get_center().y), Vector3(r.size.x, hgt + 0.1, r.size.y), Basis.IDENTITY]])
	ctx.paint_rect(r.get_center(), r.size, 0.0, Color(0.62, 0.61, 0.58))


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
	var n: Node3D = Bld.build(ctx, spec)
	group.add_child(n)
	var p: Vector2 = spec["pos"]
	var yaw: float = float(spec.get("yaw", 0.0))
	var w: float = float(spec["w"])
	var d: float = float(spec["d"])
	ctx.occ_add(p, Vector2(w, d) * 0.5 + Vector2(0.3, 0.3), yaw, "building")
	var tall: float = Bld.top_y(spec)
	_door_zones(spec)
	ctx.footprints.append([p.x, p.y, w, d, yaw, "tower" if tall > 9.0 else "house", tall])
	ctx.paint_rect(p, Vector2(w, d), yaw, Color(0.5, 0.42, 0.38) if tall <= 9.0 else Color(0.6, 0.6, 0.64))
	ctx.stats["buildings"] = int(ctx.stats.get("buildings", 0)) + 1
	return n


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


## Flat paved pad (asphalt / concrete / gravel) with optional collision, 3 cm proud of the ground.
func pad(parent: Node3D, name: String, c: Vector2, size: Vector2, yaw: float, mat: String, collide: bool = true, top: float = 0.03) -> Node3D:
	var node := Node3D.new()
	node.name = name
	node.transform = Transform3D(Basis(Vector3.UP, yaw), Vector3(c.x, 0, c.y))
	parent.add_child(node)
	var acc = Kit.Acc.new()
	acc.aabb(mat, Vector3(-size.x * 0.5, -0.12, -size.y * 0.5), Vector3(size.x * 0.5, top, size.y * 0.5), ["-y"])
	var mi: MeshInstance3D = ctx.mesh_node(node, "Surface", acc, 0.0)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if collide:
		ctx.collision_body(node, "Collision", [[Vector3(0, -0.045, 0), Vector3(size.x, 0.15, size.y), Basis.IDENTITY]])
	var col := Color(0.3, 0.3, 0.31) if mat == "asphalt" else Color(0.6, 0.6, 0.58)
	ctx.paint_rect(c, size, yaw, col)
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
	var y: float = height(p.x, p.y) + 0.06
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
	# (0,0) church + graveyard (churchyard lawn kept)
	var L := lot(0, 0)
	var g := location("church", "Saint Brigid's Church", Vector2(-86, -92), 26.0)
	building(g, Plans.church("Church", Vector2(-84.5, -98.0), PI * 0.5))   # front faces east (x = -60 avenue)
	Rural.graveyard(self, g, Rect2(L.position.x + 1.0, L.position.y + 27.0, L.size.x - 2.0, L.size.y - 28.0))
	pad(g, "Path", Vector2(-70.25, -98.0), Vector2(2.5, 3.0), 0.0, "sidewalk")
	pad(g, "Forecourt", Vector2(-71.5, -98.0), Vector2(5.0, 12.0), 0.0, "pavers_warm", false, 0.015)
	kerb_cars(0, 0, "e", ["sedan"], [0.15])
	# (1,0) apartments A
	L = lot(1, 0)
	g = location("apartments", "Maple Court Apartments", L.get_center(), 24.0)
	plaza(g, L)
	building(g, Plans.apartments("Apartments", Vector2(L.get_center().x, L.position.y + 9.0), 0.0, 4, "brick_red", "MAPLE COURT"))
	var lotp: Node3D = pad(g, "Parking", Vector2(L.get_center().x, L.end.y - 10.0), Vector2(36.0, 15.0), 0.0, "asphalt")
	ctx.occ_add(Vector2(L.get_center().x, L.end.y - 10.0), Vector2(18, 7.5), 0.0, "pad")
	var bb := bays(lotp, -16.2, -3.2, 12, 0.0)
	for i in [0, 4, 10]:
		car(["sedan", "suv", "van"][[0, 4, 10].find(i)], bb[i][0], bb[i][1] + PI, ["pad"])
	Rural.hedge_row(self, g, Vector2(L.position.x + 1, L.end.y - 1.0), Vector2(L.end.x - 1, L.end.y - 1.0), 1)
	street_trees(1, 0, "n")
	# (2,0) hotel
	L = lot(2, 0)
	g = location("hotel", "Grand Hotel", L.get_center(), 24.0)
	plaza(g, L, "concrete_plaza")
	building(g, Plans.hotel("Hotel", Vector2(L.get_center().x, L.position.y + 10.0), 0.0, 3))
	lotp = pad(g, "Parking", Vector2(L.get_center().x, L.end.y - 9.5), Vector2(36.0, 14.0), 0.0, "asphalt")
	ctx.occ_add(Vector2(L.get_center().x, L.end.y - 9.5), Vector2(18, 7), 0.0, "pad")
	bb = bays(lotp, -16.2, -3.0, 12, 0.0)
	car("taxi", bb[5][0], bb[5][1] + PI, ["pad"])
	car("suv-luxury", bb[6][0], bb[6][1] + PI, ["pad"])
	car("sedan-sports", bb[9][0], bb[9][1] + PI, ["pad"])
	street_trees(2, 0, "ns")
	# (3,0) fire station
	L = lot(3, 0)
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
	L = lot(0, 1)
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
	street_trees(0, 1, "w")
	# (1,1) town square
	Rural.town_square(self, lot(1, 1))
	# (2,1) shops: diner, pharmacy, hardware, built up to the Main Street (south) sidewalk; service alley behind
	L = lot(2, 1)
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
	street_trees(2, 1, "s")
	# (3,1) police station
	L = lot(3, 1)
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
	street_trees(3, 1, "n")
	# (0,2) apartments B (front faces north onto z = 0)
	L = lot(0, 2)
	g = location("apartments", "Oakwood Apartments", L.get_center(), 24.0)
	plaza(g, L)
	building(g, Plans.apartments("Apartments", Vector2(L.get_center().x, L.position.y + 9.0), PI, 4, "brick_brown", "OAKWOOD"))
	lotp = pad(g, "Parking", Vector2(L.get_center().x, L.end.y - 9.0), Vector2(36.0, 14.0), 0.0, "asphalt")
	ctx.occ_add(Vector2(L.get_center().x, L.end.y - 9.0), Vector2(18, 7), 0.0, "pad")
	bb = bays(lotp, -16.2, 3.0, 12, PI)
	car("suv", bb[2][0], bb[2][1] + PI, ["pad"])
	car("sedan", bb[7][0], bb[7][1] + PI, ["pad"])
	car("truck", bb[10][0], bb[10][1] + PI, ["pad"])
	street_trees(0, 2, "n")
	# (1,2) hospital (front faces north onto z = 0; ER on the east side)
	L = lot(1, 2)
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
	street_trees(1, 2, "n")
	# (2,2) downtown: storefronts + offices built up to the sidewalks, parking court behind
	Rural.downtown_block(self, lot(2, 2), 0)
	# (3,2) gas station
	L = lot(3, 2)
	g = location("gas_station", "Quik Gas", L.get_center(), 22.0)
	building(g, Plans.gas_shop("GasShop", Vector2(L.get_center().x, L.end.y - 7.0), PI))
	Rural.gas_forecourt(self, g, L)
	# (0,3) downtown
	Rural.downtown_block(self, lot(0, 3), 1)
	# (1,3) town hall on a paved civic plaza
	L = lot(1, 3)
	g = location("office", "Town Hall", L.get_center(), 22.0)
	plaza(g, L, "concrete_plaza")
	building(g, Plans.town_hall("TownHall", Vector2(L.get_center().x, L.position.y + 10.0), PI, "TOWN HALL"))
	lotp = pad(g, "Parking", Vector2(L.get_center().x, L.end.y - 9.0), Vector2(36.0, 14.0), 0.0, "asphalt")
	ctx.occ_add(Vector2(L.get_center().x, L.end.y - 9.0), Vector2(18, 7), 0.0, "pad")
	bb = bays(lotp, -16.2, -2.8, 12, 0.0)
	car("sedan", bb[3][0], bb[3][1] + PI, ["pad"])
	car("suv-luxury", bb[6][0], bb[6][1] + PI, ["pad"])
	street_trees(1, 3, "n")
	# (2,3) downtown
	Rural.downtown_block(self, lot(2, 3), 2)
	# (3,3) warehouse with yard and loading dock
	L = lot(3, 3)
	g = location("warehouse", "Riverside Logistics Warehouse", L.get_center(), 26.0)
	building(g, Plans.warehouse("Warehouse", Vector2(L.get_center().x + 3.0, L.position.y + 11.0), 0.0))
	Rural.warehouse_yard(self, g, L)
	# kerbside parking on a few avenues
	kerb_cars(1, 1, "n", ["sedan", "suv"], [0.15, 0.7])
	kerb_cars(2, 1, "s", ["van"], [0.43])
	kerb_cars(0, 2, "e", ["hatchback-sports", "taxi"], [0.3, 0.8])
	kerb_cars(2, 2, "w", ["sedan", "suv"], [0.25, 0.75])
	kerb_cars(0, 3, "e", ["sedan-sports"], [0.5])


# ------------------------------------------------------------------ street furniture

func _street_furniture() -> void:
	var lights: Node3D = ctx.roots["StreetLights"]
	var tl: Node3D = ctx.roots["TrafficLights"]
	var signs: Node3D = ctx.roots["Signs"]
	var n := 0
	# city: lamps along every block side, 1 m in from the kerb, arm over the road, every ~20 m
	for bz in 4:
		for bx in 4:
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
	# suburbs: one lamp every ~40 m on the inner side of the ring road and continuations
	for s in [-1.0, 1.0]:
		var stops: Array = [-RING] + CITY + [RING]
		for i in stops.size() - 1:
			var mid: float = (float(stops[i]) + float(stops[i + 1])) * 0.5
			_lamp(lights, Vector2(mid, s * (RING - SW - 0.6)), Vector2(0, s), n)
			n += 1
			_lamp(lights, Vector2(s * (RING - SW - 0.6), mid), Vector2(s, 0), n)
			n += 1
	# traffic lights on the 9 inner junctions: one per approach, on the near-right corner
	var ti := 0
	for xi in range(1, 4):
		for zi in range(1, 4):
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
	for s in [-1.0, 1.0]:
		for L in CITY:
			var c1 := Vector2(float(L), s * RING)
			var heading := Vector2(0, s)
			var right := Vector2(-heading.y, heading.x)
			var p: Vector2 = c1 - heading * (SW + 1.2) + right * (SW + 1.0)
			ctx.place(signs, K + "city-kit-roads/road-sign-stop.glb", Vector3(p.x, 0.0, p.y), yaw_to(heading) + PI,
				{"h": 2.4, "col": "box", "col_size": Vector3(0.2, 2.4, 0.2), "name": "Stop_%d" % si, "occ": "street", "vis": 150.0})
			si += 1
			var c2 := Vector2(s * RING, float(L))
			heading = Vector2(s, 0)
			right = Vector2(-heading.y, heading.x)
			p = c2 - heading * (SW + 1.2) + right * (SW + 1.0)
			ctx.place(signs, K + "city-kit-roads/road-sign-stop.glb", Vector3(p.x, 0.0, p.y), yaw_to(heading) + PI,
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
	var w: Node3D = ctx.place(parent, K + "city-kit-roads/light-square.glb", Vector3(p.x, SIDEWALK_H, p.y), yaw,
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
	pool_acc.quad("lamp_pool", [Vector3(pc.x - r, 0.11, pc.y + r), Vector3(pc.x + r, 0.11, pc.y + r), Vector3(pc.x + r, 0.11, pc.y - r), Vector3(pc.x - r, 0.11, pc.y - r)],
		[Vector2(0, 1), Vector2(1, 1), Vector2(1, 0), Vector2(0, 0)])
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
func _zombie_spawns() -> void:
	var r := RandomNumberGenerator.new()
	r.seed = 99
	var pts: Array = []
	var tries := 0
	while pts.size() < 300 and tries < 20000:
		tries += 1
		var x := r.randf_range(-WALL + 8.0, WALL - 8.0)
		var z := r.randf_range(-WALL + 8.0, WALL - 8.0)
		var m: float = maxf(absf(x), absf(z))
		# density: city 50 %, suburbs 30 %, farmland 20 %
		var zone_ok := (m < 130.0) or (m < 190.0 and r.randf() < 0.65) or (r.randf() < 0.3)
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

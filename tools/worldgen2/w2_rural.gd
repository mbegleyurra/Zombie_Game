extends RefCounted
## Dead Acres 2 generator, part 2 (bake-only): suburbs, farmland, woods and the site work around city landmarks
## (graveyard, town square, forecourt, yards, closed downtown towers). All functions take the generator `gen`
## (tools/worldgen2/gen_world2.gd) and write through gen.ctx.

const Kit = preload("res://tools/worldgen2/w2_kit.gd")
const Plans = preload("res://tools/worldgen2/w2_plans.gd")
const K := "res://assets/kenney/"
const KF := "res://assets/kaykit/forest/KayKit_Forest_Nature_Pack_1.0_FREE/Assets/gltf/"
const KR := "res://assets/kaykit/resources/KayKit_ResourceBits_1.0_FREE/Assets/gltf/"
const TREES := ["Tree_1_A_Color1", "Tree_1_B_Color1", "Tree_2_A_Color1", "Tree_2_B_Color1", "Tree_2_C_Color1", "Tree_3_A_Color1", "Tree_3_B_Color1", "Tree_4_A_Color1", "Tree_4_B_Color1"]
const BUSHES := ["Bush_1_A_Color1", "Bush_1_B_Color1", "Bush_2_A_Color1", "Bush_2_B_Color1", "Bush_4_A_Color1"]

## Farmsteads: [name, road-side origin (xz), yaw (local +Z faces the road), house siding]
const FARMS := [
	["Miller Farm", Vector2(9.5, -238.0), -PI * 0.5, "siding_white"],
	["Hollow Creek Farm", Vector2(238.0, 9.5), PI, "siding_yellow"],
	["Johnson Farm", Vector2(-9.5, 238.0), PI * 0.5, "siding_white"],
	["Cedar Ridge Farm", Vector2(-238.0, -9.5), 0.0, "siding_grey"],
]
## Woods (x0, z0, x1, z1)
const WOODS := [Rect2(-296, -296, 92, 92), Rect2(204, 204, 92, 92), Rect2(206, -168, 90, 70), Rect2(-296, 98, 90, 70),
	Rect2(130, -176, 46, 48), Rect2(132, 132, 46, 46)]


static func setup_flats(gen) -> void:
	for f in FARMS:
		var o: Vector2 = f[1]
		var yaw: float = f[2]
		var c: Vector2 = gen.lp(o, yaw, 0.0, -25.0)
		var ext := Vector2(66.0, 56.0)
		var a := absf(cos(yaw))
		var size := Vector2(ext.x * a + ext.y * (1.0 - a), ext.x * (1.0 - a) + ext.y * a)
		gen.flats.append([c.x - size.x * 0.5, c.y - size.y * 0.5, c.x + size.x * 0.5, c.y + size.y * 0.5, 18.0])


# ------------------------------------------------------------------ helpers

static func tree(gen, parent: Node3D, p: Vector2, model: String, h: float, yaw: float, tag: String = "tree") -> Node3D:
	var y: float = gen.height(p.x, p.y)
	var rect := {"c": p, "half": Vector2(2.2, 2.2), "yaw": 0.0, "tag": "canopy"}
	if not gen.ctx.occ_free(rect, ["pad", "z", "field", "lawn", "canopy", "tree"]):
		return null
	var w: Node3D = gen.ctx.place(parent, KF + model + ".gltf", Vector3(p.x, y - 0.15, p.y), yaw,
		{"h": h, "col": "box", "col_size": Vector3(0.6, 3.0, 0.6), "occ": tag, "pad": 0.2, "vis": 320.0, "name": model.replace("_Color1", "") + "_%d" % gen.ctx.stats.get("trees", 0)})
	if w != null:
		w.set_meta("kind", "tree")
		gen.ctx.stats["trees"] = int(gen.ctx.stats.get("trees", 0)) + 1
	return w


static func bush(gen, parent: Node3D, p: Vector2, i: int) -> void:
	var model: String = BUSHES[i % BUSHES.size()]
	var w: Node3D = gen.ctx.place(parent, KF + model + ".gltf", Vector3(p.x, gen.height(p.x, p.y) - 0.05, p.y), float(i) * 1.7,
		{"h": 1.1 + 0.3 * float(i % 3), "occ": "bush", "vis": 140.0, "name": model.replace("_Color1", "") + "_%d" % i})
	if w != null:
		w.set_meta("kind", "bush")


## Wooden rail fence (posts every 2.4 m, two rails) from a to b following the ground; merged into acc, colliders into cols.
static func rail_fence(gen, acc, cols: Array, a: Vector2, b: Vector2, hgt: float = 1.15) -> void:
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


## Solid board privacy fence (backyards), 1.7 m.
static func panel_fence(gen, acc, cols: Array, a: Vector2, b: Vector2, mat: String = "boards_white") -> void:
	var length := a.distance_to(b)
	if length < 0.3:
		return
	var dir := (b - a) / length
	var basis := Basis(Vector3.UP, atan2(dir.x, dir.y))
	var c := (a + b) * 0.5
	acc.box(mat, Vector3(c.x, 0.85, c.y), Vector3(0.06, 1.7, length), basis)
	var n: int = maxi(1, int(ceil(length / 2.4)))
	for i in n + 1:
		var p: Vector2 = a + dir * (length * float(i) / float(n))
		acc.box("trim_dark", Vector3(p.x, 0.9, p.y), Vector3(0.12, 1.8, 0.12), basis)
	cols.append([Vector3(c.x, 0.9, c.y), Vector3(0.15, 1.8, length), basis])


static func node(parent: Node3D, name: String) -> Node3D:
	var n := Node3D.new()
	n.name = name
	parent.add_child(n)
	return n


# ------------------------------------------------------------------ suburbs

## Lots: [front-centre xz, yaw (house front toward the street), row ("inner"/"outer"), kerb width]
static func _lots(gen) -> Array:
	var out: Array = []
	var city: Array = gen.CITY
	var inner_front: float = 120.0 + gen.CW + gen.CSW     # 129
	var outer_front: float = gen.RING - gen.SW - gen.SSW   # 179
	for i in city.size() - 1:
		var a: float = float(city[i]) + gen.SW + gen.SSW
		var b: float = float(city[i + 1]) - gen.SW - gen.SSW
		for k in 2:
			var u: float = a + (b - a) * (0.25 + 0.5 * float(k))
			# north / south bands (along x)
			out.append([Vector2(u, -inner_front), 0.0, "inner", gen.CSW])
			out.append([Vector2(u, -outer_front), PI, "outer", gen.SSW])
			out.append([Vector2(u, inner_front), PI, "inner", gen.CSW])
			out.append([Vector2(u, outer_front), 0.0, "outer", gen.SSW])
			# west / east bands (along z)
			out.append([Vector2(-inner_front, u), PI * 0.5, "inner", gen.CSW])
			out.append([Vector2(-outer_front, u), -PI * 0.5, "outer", gen.SSW])
			out.append([Vector2(inner_front, u), -PI * 0.5, "inner", gen.CSW])
			out.append([Vector2(outer_front, u), PI * 0.5, "outer", gen.SSW])
	return out


static func suburbs(gen) -> void:
	var ctx = gen.ctx
	var root: Node3D = node(ctx.roots["Buildings"], "Suburbs")
	var yards: Node3D = node(ctx.roots["Props"], "Yards")
	var forest: Node3D = ctx.roots["Forest"]
	# suburban sidewalks: both sides of every continuation street, inner side of the ring road
	var sw_parent: Node3D = ctx.roots["Sidewalks"]
	var city: Array = gen.CITY
	var si := 0
	for L in city:
		for s in [-1.0, 1.0]:
			var a: float = s * (120.0 + gen.CW + gen.CSW)
			var b: float = s * (gen.RING - gen.SW - gen.SSW)
			var lo: float = minf(a, b)
			var hi: float = maxf(a, b)
			for side in [-1.0, 1.0]:
				var e: float = float(L) + side * gen.SW
				var x0: float = minf(e, e + side * gen.SSW)
				gen._sidewalk_strip(sw_parent, "Sub_%d" % si, Rect2(x0, lo, gen.SSW, hi - lo), "x", side, 0.06)
				si += 1
				gen._sidewalk_strip(sw_parent, "Sub_%d" % si, Rect2(lo, x0, hi - lo, gen.SSW), "z", side, 0.06)
				si += 1
	var stops: Array = [-gen.RING] + city + [gen.RING]
	for s in [-1.0, 1.0]:
		for i in stops.size() - 1:
			var a2: float = float(stops[i]) + gen.SW + (gen.SSW if i > 0 else 0.0)
			var b2: float = float(stops[i + 1]) - gen.SW - (gen.SSW if i < stops.size() - 2 else 0.0)
			var e2: float = s * (gen.RING - gen.SW)
			var z0: float = minf(e2, e2 - s * gen.SSW)
			gen._sidewalk_strip(sw_parent, "Sub_%d" % si, Rect2(a2, z0, b2 - a2, gen.SSW), "z", -s, 0.06)
			si += 1
			gen._sidewalk_strip(sw_parent, "Sub_%d" % si, Rect2(z0, a2, gen.SSW, b2 - a2), "x", -s, 0.06)
			si += 1
	# houses
	var lots := _lots(gen)
	var colors := ["siding_white", "siding_blue", "siding_yellow", "siding_green", "siding_grey", "siding_red", "brick_red", "plaster_cream"]
	var roofs := ["shingles_dark", "shingles_brown", "shingles_red", "shingles_dark"]
	var cars := ["sedan", "suv", "hatchback-sports", "van", "suv-luxury", "sedan", "truck", "sedan-sports"]
	var r := RandomNumberGenerator.new()
	r.seed = 31
	var hi := 0
	for lt in lots:
		var front: Vector2 = lt[0]
		var yaw: float = lt[1]
		var kerb: float = lt[3]
		var plan: int = hi % 3
		var gside: float = 1.0 if (hi / 3) % 2 == 0 else -1.0
		var ext: String = colors[(hi * 5 + 3) % colors.size()]
		var roof: String = roofs[hi % roofs.size()]
		var spec: Dictionary = Plans.house("House_%d" % hi, Vector2.ZERO, yaw, plan, ext, roof)
		var w: float = spec["w"]
		var d: float = spec["d"]
		var hu: float = -gside * (12.0 - 3.0 - w * 0.5)
		var hv: float = -(6.5 + d * 0.5)
		spec["pos"] = gen.lp(front, yaw, hu, hv)
		var g := Node3D.new()
		g.name = "House_%d" % hi
		g.set_meta("location_type", "house")
		root.add_child(g)
		gen.building(g, spec)
		# garage + driveway + car
		var gu: float = gside * 8.9
		var gv: float = -(5.5 + 3.5)
		var gspec: Dictionary = Plans.garage("Garage", gen.lp(front, yaw, gu, gv), yaw, ext, roof)
		gen.building(g, gspec)
		var dpos: Vector2 = gen.lp(front, yaw, gu, (kerb - 5.5) * 0.5)
		gen.pad(g, "Driveway", dpos, Vector2(3.4, 5.5 + kerb), yaw, "concrete", true)
		ctx.occ_add(dpos, Vector2(1.7, (5.5 + kerb) * 0.5), yaw, "pad")
		var dd: Array = spec["ext_doors"]
		var door_u: float = hu + float(dd[0]["at"])
		var wpos: Vector2 = gen.lp(front, yaw, door_u, -3.1)
		gen.pad(g, "Walk", wpos, Vector2(1.2, 6.2), yaw, "sidewalk", false)
		ctx.occ_add(wpos, Vector2(0.6, 3.1), yaw, "pad")
		if hi % 5 == 2:
			var ck: String = cars[(hi * 3) % cars.size()]
			var cl: float = gen.car_size(ck).z
			gen.car(ck, gen.lp(front, yaw, gu, -4.7 + cl * 0.5), yaw + PI, ["pad", "lawn"])
		# lawn record (zombies / trees may use it), backyard fences
		ctx.occ_add(gen.lp(front, yaw, 0.0, -12.5), Vector2(12.0, 12.5), yaw, "lawn")
		var acc = Kit.Acc.new()
		var cols: Array = []
		var back_v := -25.0
		var side_v: float = -(6.5 + d) - 0.5
		var mats := ["boards_white", "boards_grey"]
		var fm: String = mats[hi % 2]
		if str(lt[2]) == "inner":
			panel_fence(gen, acc, cols, gen.lp(front, yaw, -12.0, back_v), gen.lp(front, yaw, 12.0, back_v), fm)
		panel_fence(gen, acc, cols, gen.lp(front, yaw, -12.0, side_v), gen.lp(front, yaw, -12.0, back_v), fm)
		panel_fence(gen, acc, cols, gen.lp(front, yaw, 12.0, side_v), gen.lp(front, yaw, 12.0, back_v), fm)
		var fn := node(yards, "Yard_%d" % hi)
		ctx.mesh_node(fn, "Fence", acc, 160.0)
		ctx.collision_body(fn, "Collision", cols)
		# trees: one in the front yard, one or two in the back yard
		var tu: float = -gside * 8.5
		tree(gen, forest, gen.lp(front, yaw, -gside * 4.0, -2.8) if plan == 1 else gen.lp(front, yaw, tu, -3.0), TREES[hi % TREES.size()], 6.5 + r.randf() * 1.5, r.randf() * TAU)
		tree(gen, forest, gen.lp(front, yaw, r.randf_range(-9.0, 9.0), -22.0), TREES[(hi + 4) % TREES.size()], 7.0 + r.randf() * 2.0, r.randf() * TAU)
		if hi % 2 == 0:
			bush(gen, forest, gen.lp(front, yaw, hu - w * 0.5 + 0.8, hv + d * 0.5 + 0.9), hi)
		hi += 1
	ctx.stats["houses"] = hi
	# corner squares: park with the player spawn (south-west), small parks / woods elsewhere
	_spawn_park(gen, Rect2(-179.0, 126.0, 53.0, 53.0))
	_park(gen, Rect2(-179.0, -179.0, 53.0, 53.0), "Lincoln Park")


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
		gen.ctx.place(g, K + "graveyard/bench.glb", Vector3(b.x + q.x * 2.0, 0.0, b.y), 0.0 if q.y > 0 else PI,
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
	gen.pad(g, "Path", Vector2(c.x, r.position.y + 4.0), Vector2(r.size.x - 4.0, 2.4), 0.0, "sidewalk", false)
	ctx.occ_add(Vector2(c.x, r.position.y + 4.0), Vector2((r.size.x - 4.0) * 0.5, 1.2), 0.0, "pad")
	for i in 3:
		gen.ctx.place(g, K + "graveyard/bench.glb", Vector3(c.x - 12.0 + 12.0 * i, 0.0, r.position.y + 6.2), PI,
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


# ------------------------------------------------------------------ farms

static func farms(gen) -> void:
	var ctx = gen.ctx
	var fi := 0
	for f in FARMS:
		_farmstead(gen, str(f[0]), f[1], float(f[2]), str(f[3]), fi)
		fi += 1
	_fields(gen)


static func _farmstead(gen, name: String, o: Vector2, yaw: float, siding: String, fi: int) -> void:
	var ctx = gen.ctx
	var c: Vector2 = gen.lp(o, yaw, 0.0, -25.0)
	var g: Node3D = gen.location("farm", name, c, 30.0)
	# gravel lane from the road, yard apron in front of the barn, house parking
	var lane: Vector2 = gen.lp(o, yaw, 0.0, -2.5)
	gen.pad(g, "Lane", gen.lp(o, yaw, 0.0, 0.5), Vector2(4.0, 13.0), yaw, "gravel", true)
	ctx.occ_add(gen.lp(o, yaw, 0.0, 0.5), Vector2(2.0, 6.5), yaw, "pad")
	var _l := lane
	gen.pad(g, "Yard", gen.lp(o, yaw, 6.0, -16.0), Vector2(26.0, 18.0), yaw, "gravel", true)
	ctx.occ_add(gen.lp(o, yaw, 6.0, -16.0), Vector2(13.0, 9.0), yaw, "pad")
	# farmhouse (front to the road), barn behind, silo, outbuildings
	gen.building(g, Plans.farmhouse("Farmhouse", gen.lp(o, yaw, -16.0, -14.0), yaw, siding))
	gen.building(g, Plans.barn("Barn", gen.lp(o, yaw, 10.0, -37.0), yaw))
	var sp: Vector2 = gen.lp(o, yaw, 23.0, -46.0)
	var silo := Node3D.new()
	silo.name = "Silo"
	silo.position = Vector3(sp.x, 0, sp.y)
	g.add_child(silo)
	var acc = Kit.Acc.new()
	acc.cylinder("silo", 0, 0, -0.2, 13.0, 3.2, 20, false)
	acc.cone("metal_roof_grey", 0, 0, 13.0, 15.0, 3.35, 20)
	acc.cylinder("concrete", 0, 0, -0.3, 0.25, 3.5, 20, true)
	ctx.mesh_node(silo, "Mesh", acc, 0.0)
	ctx.collision_body(silo, "Collision", [[Vector3(0, 6.5, 0), Vector3(5.2, 13.0, 5.2), Basis.IDENTITY]])
	ctx.occ_add(sp, Vector2(3.6, 3.6), 0.0, "building")
	ctx.footprints.append([sp.x, sp.y, 6.4, 6.4, 0.0, "tower", 15.0])
	# vehicles: tractor by the barn doors, pickup by the house
	gen.car("tractor", gen.lp(o, yaw, 4.0, -20.0), yaw + PI, ["pad"])
	gen.car("truck", gen.lp(o, yaw, -3.0, -11.0), yaw + PI, ["pad"])
	# hay bales stacked beside the barn, a fuel tank, a water trough
	for i in 6:
		var hpos: Vector2 = gen.lp(o, yaw, 19.5 + float(i % 3) * 1.7, -28.0 - float(i / 3) * 1.4)
		ctx.place(g, K + "graveyard/hay-bale.glb", Vector3(hpos.x, gen.height(hpos.x, hpos.y), hpos.y), yaw + PI * 0.5,
			{"h": 1.3, "col": "box", "occ": "prop", "name": "HayBale_%d" % i})
	var tpos: Vector2 = gen.lp(o, yaw, -4.0, -30.0)
	ctx.place(g, K + "city-kit-industrial/detail-tank.glb", Vector3(tpos.x, gen.height(tpos.x, tpos.y), tpos.y), yaw,
		{"h": 1.8, "col": "box", "occ": "prop", "name": "FuelTank"})
	# yard fence (rail), gap for the lane
	var facc = Kit.Acc.new()
	var cols: Array = []
	var u0 := -30.0
	var u1 := 30.0
	var v1 := -54.0
	rail_fence(gen, facc, cols, gen.lp(o, yaw, u0, -1.0), gen.lp(o, yaw, -3.0, -1.0))
	rail_fence(gen, facc, cols, gen.lp(o, yaw, 3.0, -1.0), gen.lp(o, yaw, u1, -1.0))
	rail_fence(gen, facc, cols, gen.lp(o, yaw, u0, -1.0), gen.lp(o, yaw, u0, v1))
	rail_fence(gen, facc, cols, gen.lp(o, yaw, u1, -1.0), gen.lp(o, yaw, u1, v1))
	rail_fence(gen, facc, cols, gen.lp(o, yaw, u0, v1), gen.lp(o, yaw, -6.0, v1))
	rail_fence(gen, facc, cols, gen.lp(o, yaw, 6.0, v1), gen.lp(o, yaw, u1, v1))
	var fn := node(g, "Fence")
	ctx.mesh_node(fn, "Mesh", facc, 200.0)
	ctx.collision_body(fn, "Collision", cols)
	ctx.occ_add(c, Vector2(30.0, 27.0), yaw, "farmyard")
	# a few shade trees round the house
	for k in 3:
		tree(gen, ctx.roots["Forest"], gen.lp(o, yaw, -27.0 + 5.0 * k, -26.0 - 2.0 * k), TREES[(fi + k) % TREES.size()], 8.5, float(k))


## Field rectangles over the farmland (avoid farmyards, woods, roads), each with crop rows and a rail fence along
## its edges (gate gap toward the nearest road).
static func _fields(gen) -> void:
	var ctx = gen.ctx
	var parent: Node3D = ctx.roots["Fields"]
	var crops := ["wheat", "corn", "plowed", "pasture", "wheat", "corn"]
	var regions := [Rect2(-296, -296, 289, 103), Rect2(7, -296, 289, 103), Rect2(-296, 193, 289, 103), Rect2(7, 193, 289, 103),
		Rect2(-296, -193, 103, 186), Rect2(-296, 7, 103, 186), Rect2(193, -193, 103, 186), Rect2(193, 7, 103, 186)]
	var fi := 0
	for reg in regions:
		var rr: Rect2 = reg
		var cols_n: int = maxi(1, int(round(rr.size.x / 72.0)))
		var rows_n: int = maxi(1, int(round(rr.size.y / 52.0)))
		var cw: float = rr.size.x / cols_n
		var rh: float = rr.size.y / rows_n
		for i in cols_n:
			for j in rows_n:
				var f := Rect2(rr.position.x + cw * i + 5.0, rr.position.y + rh * j + 5.0, cw - 10.0, rh - 10.0)
				if f.size.x < 24.0 or f.size.y < 20.0:
					continue
				var blocked := false
				for w in WOODS:
					if (w as Rect2).grow(4.0).intersects(f):
						blocked = true
				var probe := {"c": f.get_center(), "half": f.size * 0.5 + Vector2(3, 3), "yaw": 0.0, "tag": "field"}
				if not ctx.occ_free(probe, ["z", "canopy", "tree", "bush"]):
					# shrink once away from the obstacle: try the half nearest the region corner
					blocked = true
				if blocked:
					continue
				var crop: String = crops[(fi * 7 + 3) % crops.size()]
				_field(gen, parent, f, crop, fi)
				ctx.occ_add(f.get_center(), f.size * 0.5, 0.0, "field")
				fi += 1
	ctx.stats["fields"] = fi


static func _field(gen, parent: Node3D, f: Rect2, crop: String, fi: int) -> void:
	var ctx = gen.ctx
	var n := node(parent, "Field_%d_%s" % [fi, crop])
	var acc = Kit.Acc.new()
	var base_mat := "plowed" if crop != "pasture" else "grass"
	var step := 4.0
	var nx: int = maxi(1, int(ceil(f.size.x / step)))
	var nz: int = maxi(1, int(ceil(f.size.y / step)))
	for i in nx:
		for j in nz:
			var x0: float = f.position.x + f.size.x * float(i) / nx
			var x1: float = f.position.x + f.size.x * float(i + 1) / nx
			var z0: float = f.position.y + f.size.y * float(j) / nz
			var z1: float = f.position.y + f.size.y * float(j + 1) / nz
			var off := 0.04
			acc.quad(base_mat, [Vector3(x0, gen.height(x0, z1) + off, z1), Vector3(x1, gen.height(x1, z1) + off, z1),
				Vector3(x1, gen.height(x1, z0) + off, z0), Vector3(x0, gen.height(x0, z0) + off, z0)])
	if crop != "pasture":
		var along_x: bool = f.size.x >= f.size.y
		var spacing: float = {"wheat": 0.9, "corn": 1.0, "plowed": 0.8}[crop]
		var hgt: float = {"wheat": 0.75, "corn": 1.9, "plowed": 0.16}[crop]
		var halfw: float = {"wheat": 0.32, "corn": 0.12, "plowed": 0.3}[crop]
		var mat: String = crop if crop != "plowed" else "dirt"
		var across: float = f.size.y if along_x else f.size.x
		var rows: int = int(floor((across - 1.0) / spacing))
		var length: float = f.size.x if along_x else f.size.y
		var segs: int = maxi(1, int(ceil(length / 6.0)))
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
				# two sloped faces (a ridge); corn rows get thin double-sided walls the same way
				if along_x:
					acc.quad(mat, [ra, rb, tb, ta])
					acc.quad(mat, [lb, la, ta, tb])
				else:
					acc.quad(mat, [la, lb, tb, ta])
					acc.quad(mat, [rb, ra, ta, tb])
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
	var bi := 0
	for w in WOODS:
		var rr: Rect2 = w
		var pts: Array = []
		var tries := 0
		var target: int = int(rr.get_area() / 95.0)
		while pts.size() < target and tries < target * 12:
			tries += 1
			var p := Vector2(r.randf_range(rr.position.x + 2.0, rr.end.x - 2.0), r.randf_range(rr.position.y + 2.0, rr.end.y - 2.0))
			var ok := true
			for q in pts:
				if (q as Vector2).distance_to(p) < 6.5:
					ok = false
					break
			if not ok or gen.road_edge_dist(p.x, p.y) < 4.0:
				continue
			pts.append(p)
			if tree(gen, forest, p, TREES[r.randi() % TREES.size()], r.randf_range(7.0, 11.0), r.randf() * TAU) == null:
				pts.pop_back()
		for k in int(pts.size() / 4):
			var bp := Vector2(r.randf_range(rr.position.x + 1.0, rr.end.x - 1.0), r.randf_range(rr.position.y + 1.0, rr.end.y - 1.0))
			if gen.road_edge_dist(bp.x, bp.y) > 2.0:
				bush(gen, forest, bp, bi)
				bi += 1
	# hedgerow trees along the country roads, between fields (every ~30 m, both sides, set back 9 m)
	for s in [-1.0, 1.0]:
		var d: float = gen.RING + 20.0
		while d < gen.WALL - 10.0:
			for side in [-1.0, 1.0]:
				tree(gen, forest, Vector2(side * 9.5, s * d), TREES[int(d) % TREES.size()], 8.0, d)
				tree(gen, forest, Vector2(s * d + 5.0, side * 9.5), TREES[int(d + 3) % TREES.size()], 8.0, d)
			d += 31.0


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
	tree(gen, ctx.roots["Forest"], Vector2(r.end.x - 2.5, r.end.y - 2.5), "Tree_4_A_Color1", 9.0, 0.3)
	tree(gen, ctx.roots["Forest"], Vector2(r.position.x + 2.5, r.end.y - 2.5), "Tree_4_B_Color1", 8.5, 1.3)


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


## Closed downtown buildings (Kenney commercial kit, not enterable) along the street fronts of a block, with a
## small plaza or car park behind.
static func downtown(gen, L: Rect2, variant: int) -> void:
	var ctx = gen.ctx
	var g := node(ctx.roots["Buildings"], "Downtown_%d" % variant)
	var sets := [
		[["building-skyscraper-a", 26.0, Vector2(-10.5, -9.0)], ["building-c", 13.0, Vector2(10.5, -10.0)], ["building-f", 12.0, Vector2(10.5, 10.0)]],
		[["building-d", 13.0, Vector2(-11.0, -10.0)], ["building-skyscraper-b", 30.0, Vector2(10.0, -9.0)], ["building-h", 12.0, Vector2(-11.0, 10.0)]],
		[["building-skyscraper-c", 34.0, Vector2(0.0, -9.0)], ["building-b", 12.0, Vector2(-12.0, 10.0)], ["building-g", 12.0, Vector2(12.0, 10.0)]],
	]
	var c := L.get_center()
	var i := 0
	for b in sets[variant]:
		var model: String = K + "city-kit-commercial/" + str(b[0]) + ".glb"
		var off: Vector2 = b[2]
		var p: Vector2 = c + off
		# face the nearest avenue (model front = +Z)
		var yaw: float = PI if off.y < 0.0 else 0.0
		var bb: AABB = ctx.model_bounds(model)
		var s: float = float(b[1]) / maxf(bb.size.y, 0.001)
		var fp := Vector2(bb.size.x, bb.size.z) * s
		var lim: float = 19.0
		if fp.x > lim or fp.y > lim:
			s *= lim / maxf(fp.x, fp.y)
			fp = Vector2(bb.size.x, bb.size.z) * s
		var w: Node3D = ctx.place(g, model, Vector3(p.x, 0.0, p.y), yaw, {"s": s, "col": "box", "occ": "building", "name": str(b[0]).capitalize().replace(" ", "")})
		if w != null:
			w.set_meta("closed", true)
			var sz: Vector3 = w.get_meta("size")
			ctx.footprints.append([p.x, p.y, sz.x, sz.z, yaw, "tower", sz.y])
			ctx.paint_rect(p, Vector2(sz.x, sz.z), yaw, Color(0.6, 0.6, 0.64))
			ctx.stats["closed_buildings"] = int(ctx.stats.get("closed_buildings", 0)) + 1
		i += 1


static func gas_forecourt(gen, g: Node3D, L: Rect2) -> void:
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
	lab.text = "QUIK GAS"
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
	# trucks backed up to the two dock doors (nose out toward the street)
	gen.car("truck", Vector2(wx - 4.0, dock_z + 4.2), gen.yaw_to(Vector2(0, 1)), ["pad"])
	gen.car("delivery", Vector2(wx + 6.0, dock_z + 3.6), gen.yaw_to(Vector2(0, 1)), ["pad"])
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

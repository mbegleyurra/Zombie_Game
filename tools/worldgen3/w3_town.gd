extends RefCounted
## Dead Acres 3 town sites (bake-only): the courthouse square and the business blocks facing it, the civic / old-town
## landmark blocks, the US-34 commercial strip, the depot + grain elevator by the tracks, City Park ball field, the
## trailer park and Washington Park (player spawn). Builders work in a lot frame: u along the street front, v toward
## the street (front edge at v = +D/2), so one builder serves a lot facing any side.

const Kit = preload("res://tools/worldgen2/w2_kit.gd")
const Plans = preload("res://tools/worldgen2/w2_plans.gd")
const Rural = preload("res://tools/worldgen2/w2_rural.gd")
const Layout = preload("res://tools/worldgen3/w3_layout.gd")
const K := "res://assets/kenney/"
const KR := "res://assets/kaykit/resources/KayKit_ResourceBits_1.0_FREE/Assets/gltf/"

const FRONT_YAW := {"s": 0.0, "n": PI, "e": PI * 0.5, "w": -PI * 0.5}


## Lot frame: {c, yaw, W (along the front), D (depth)}.
static func frame(L: Rect2, front: String) -> Dictionary:
	var ns: bool = front == "n" or front == "s"
	return {"c": L.get_center(), "yaw": float(FRONT_YAW[front]), "W": L.size.x if ns else L.size.y, "D": L.size.y if ns else L.size.x}


static func at(gen, fr: Dictionary, u: float, v: float) -> Vector2:
	return gen.lp(fr["c"], fr["yaw"], u, v)


## World direction of the frame's +u axis.
static func udir(fr: Dictionary) -> Vector2:
	var y: float = fr["yaw"]
	return Vector2(cos(y), -sin(y))


static func lot_pad(gen, g: Node3D, fr: Dictionary, nm: String, u: float, v: float, su: float, sv: float, mat: String) -> Node3D:
	var c: Vector2 = at(gen, fr, u, v)
	var n: Node3D = gen.pad(g, nm, c, Vector2(su, sv), fr["yaw"], mat)
	gen.ctx.occ_add(c, Vector2(su, sv) * 0.5, fr["yaw"], "pad")
	return n


## Cars nose-out in a bay row (world2 convention: bays(... facing) + PI).
static func park(gen, bb: Array, picks: Array, kinds: Array) -> void:
	for i in picks.size():
		var k: int = picks[i]
		if k < bb.size():
			gen.car(str(kinds[i % kinds.size()]), bb[k][0], bb[k][1] + PI, ["pad"])


# ------------------------------------------------------------------ builders (lot frame)

static func apartments(gen, L: Rect2, front: String, name: String, label: String, ext: String, floors: int, seed: int) -> void:
	var fr := frame(L, front)
	var D: float = fr["D"]
	var g: Node3D = gen.location("apartments", name, L.get_center(), 24.0)
	if gen.is_downtown(L.get_center()):
		gen.plaza(g, L)
	gen.building(g, Plans.apartments("Apartments", at(gen, fr, 0.0, D * 0.5 - 9.0), fr["yaw"], floors, ext, label))
	var lotp: Node3D = lot_pad(gen, g, fr, "Parking", 0.0, -D * 0.5 + 10.0, 36.0, 15.0, "asphalt")
	var bb: Array = gen.bays(lotp, -16.2, 3.2, 12, PI)
	park(gen, bb, [seed % 4, 5 + seed % 3, 10], ["sedan", "suv", "van", "hatchback-sports", "truck"].slice(seed % 3))
	Rural.hedge_row(gen, g, at(gen, fr, -fr["W"] * 0.5 + 1.0, -D * 0.5 + 1.0), at(gen, fr, fr["W"] * 0.5 - 1.0, -D * 0.5 + 1.0), seed)


## Three 13 x 14 m shops along the front, a service alley behind with a delivery truck.
static func shop_row(gen, L: Rect2, front: String, name: String, shops: Array, seed: int) -> void:
	var fr := frame(L, front)
	var D: float = fr["D"]
	var g: Node3D = gen.location("shops", name, L.get_center(), 24.0)
	gen.plaza(g, L)
	for i in shops.size():
		var sp: Array = shops[i]
		gen.building(g, Plans.shop(str(sp[0]), "shops", at(gen, fr, -14.0 + 14.0 * i, D * 0.5 - 7.0), fr["yaw"], 13.0, 14.0,
			str(sp[1]), str(sp[2]), str(sp[3]), str(sp[4]), str(sp[5])))
	lot_pad(gen, g, fr, "Alley", 0.0, -D * 0.5 + 9.0, 42.0, 18.0, "asphalt")
	for k in 2:
		var dp: Vector2 = at(gen, fr, -17.0 + 23.0 * k, -D * 0.5 + 18.5)
		gen.ctx.place(g, K + "city-kit-roads/dumpster.glb", Vector3(dp.x, gen.height(dp.x, dp.y) + 0.03, dp.y), fr["yaw"],
			{"h": 1.4, "col": "box", "occ": "prop", "name": "Dumpster_%d" % k})
	gen.car("delivery-flat" if seed % 2 == 0 else "delivery", at(gen, fr, 0.0, -D * 0.5 + 7.0), gen.yaw_to(udir(fr)), ["pad"])


static func office(gen, L: Rect2, front: String, name: String, label: String, shop: Array) -> void:
	var fr := frame(L, front)
	var D: float = fr["D"]
	var W: float = fr["W"]
	var g: Node3D = gen.location("office", name, L.get_center(), 24.0)
	if gen.is_downtown(L.get_center()):
		gen.plaza(g, L, "concrete_plaza")
	gen.building(g, Plans.office("Offices", at(gen, fr, -W * 0.5 + 13.0, D * 0.5 - 8.5), fr["yaw"], label))
	gen.building(g, Plans.shop(str(shop[0]), "shops", at(gen, fr, -W * 0.5 + 34.0, D * 0.5 - 7.0), fr["yaw"], 13.0, 14.0,
		str(shop[1]), str(shop[2]), str(shop[3]), str(shop[4]), str(shop[5])))
	var lotp: Node3D = lot_pad(gen, g, fr, "Parking", 0.0, -D * 0.5 + 9.0, 36.0, 14.0, "asphalt")
	park(gen, gen.bays(lotp, -16.2, 2.8, 12, PI), [2, 7], ["sedan", "suv-luxury"])


## Motel: two-storey wing set back across the lot, its car park in front toward the highway (strip motel).
static func motel(gen, L: Rect2, front: String, name: String, label: String) -> void:
	var fr := frame(L, front)
	var D: float = fr["D"]
	var g: Node3D = gen.location("hotel", name, L.get_center(), 24.0)
	gen.plaza(g, L, "concrete_plaza")
	var spec: Dictionary = Plans.hotel("Motel", at(gen, fr, 0.0, -D * 0.5 + 9.5), fr["yaw"], 2)
	(spec["label"] as Dictionary)["text"] = label
	gen.building(g, spec)
	var lotp: Node3D = lot_pad(gen, g, fr, "Parking", 0.0, D * 0.5 - 12.0, 38.0, 16.0, "asphalt")
	var bb: Array = gen.bays(lotp, -16.2, -4.5, 12, 0.0)
	park(gen, bb, [1, 4, 8], ["truck", "sedan", "van"])
	_pole_sign(gen, g, at(gen, fr, fr["W"] * 0.5 - 3.0, D * 0.5 - 2.0), fr["yaw"], label, "sign_blue")


## Supermarket set back with its car park in front (front edge toward the street).
static func grocery(gen, L: Rect2, front: String, name: String, label: String) -> void:
	var fr := frame(L, front)
	var D: float = fr["D"]
	var g: Node3D = gen.location("grocery", name, L.get_center(), 24.0)
	gen.plaza(g, L)
	var spec: Dictionary = Plans.grocery("Grocery", at(gen, fr, 0.0, -D * 0.5 + 10.5), fr["yaw"])
	(spec["label"] as Dictionary)["text"] = label
	gen.building(g, spec)
	var lotp: Node3D = lot_pad(gen, g, fr, "Parking", 0.0, D * 0.5 - 10.0, 40.0, 18.0, "asphalt")
	park(gen, gen.bays(lotp, -16.2, -5.0, 12, 0.0), [3, 9], ["sedan", "hatchback-sports"])
	park(gen, gen.bays(lotp, -16.2, 3.8, 12, PI), [4, 7], ["suv", "delivery"])
	Rural.cart_corral(gen, g, lotp)


static func _pole_sign(gen, g: Node3D, p: Vector2, yaw: float, text: String, mat: String) -> void:
	var nd := Node3D.new()
	nd.name = "PoleSign"
	var y: float = gen.height(p.x, p.y)
	nd.transform = Transform3D(Basis(Vector3.UP, yaw), Vector3(p.x, y, p.y))
	g.add_child(nd)
	var acc = Kit.Acc.new()
	acc.aabb("metal_light", Vector3(-0.12, -0.3, -0.12), Vector3(0.12, 6.0, 0.12))
	acc.aabb(mat, Vector3(-2.2, 6.0, -0.15), Vector3(2.2, 7.6, 0.15))
	gen.ctx.mesh_node(nd, "Mesh", acc, 260.0)
	gen.ctx.collision_body(nd, "Collision", [[Vector3(0, 3.0, 0), Vector3(0.3, 6.0, 0.3), Basis.IDENTITY]])
	gen.ctx.occ_add(p, Vector2(0.4, 0.4), yaw, "prop")
	for sgn in [1.0, -1.0]:
		var lab := Label3D.new()
		lab.name = "Text" if sgn > 0 else "TextBack"
		lab.text = text
		lab.font_size = 64
		lab.pixel_size = minf(0.01, 4.0 / maxf(1.0, 40.0 * float(text.length())))
		lab.outline_size = 0
		lab.modulate = Color(1, 0.97, 0.9)
		lab.position = Vector3(0, 6.8, 0.17 * sgn)
		lab.rotation.y = 0.0 if sgn > 0 else PI
		lab.visibility_range_end = 160.0
		nd.add_child(lab)


# ------------------------------------------------------------------ grid blocks

static func blocks(gen) -> void:
	for c in Layout.CELLS:
		var cell: Vector2i = c
		var what: String = Layout.CELLS[c]
		var L: Rect2 = gen.cell_lot(cell)
		match what:
			"square":
				_courthouse_square(gen, L)
			"north_shops":
				shop_row(gen, L, "s", "North Square Shops", [["Diner", "diner", "brick_red", "ROSIE'S DINER", "diner", "checker"],
					["Pharmacy", "hospital_pharmacy", "plaster_white", "PHARMACY", "pharmacy", "lino_mint"],
					["Hardware", "hardware_store", "brick_brown", "HARDWARE", "hardware", "concrete_floor"]], 0)
				gen.street_trees3(cell, "s")
				gen.kerb_cars3(cell, "s", ["sedan", "suv", "van"], [0.1, 0.5, 0.9])
			"west_shops":
				shop_row(gen, L, "e", "West Square Shops", [["Cafe", "diner", "brick_brown", "SQUARE CAFE", "diner", "checker"],
					["Savings", "bank_hall", "stone", "SAVINGS & LOAN", "office", "tiles_white"],
					["Books", "bookstore", "plaster_sand", "BOOKS & GIFTS", "office", "wood_floor"]], 1)
				gen.street_trees3(cell, "e")
				gen.kerb_cars3(cell, "e", ["hatchback-sports", "sedan"], [0.25, 0.8])
			"east_shops":
				shop_row(gen, L, "w", "Clinton Street Shops", [["Tools", "hardware_store", "brick_red", "TOOL & SUPPLY", "hardware", "concrete_floor"],
					["Drugstore", "hospital_pharmacy", "plaster_white", "CITY DRUG", "pharmacy", "lino_mint"],
					["Package", "liquor_store", "brick_red", "PACKAGE STORE", "grocery", "lino_beige"]], 2)
				gen.street_trees3(cell, "w")
				gen.kerb_cars3(cell, "w", ["suv", "taxi"], [0.3, 0.75])
			"downtown_0":
				Rural.downtown_block(gen, L, 0)
				gen.street_trees3(cell, "n")
				gen.kerb_cars3(cell, "n", ["sedan", "van"], [0.2, 0.7])
			"downtown_1":
				Rural.downtown_block(gen, L, 1)
				gen.street_trees3(cell, "n")
			"hotel":
				_hotel(gen, L)
				gen.street_trees3(cell, "ne")
			"police":
				_police(gen, L)
				gen.street_trees3(cell, "w")
			"fire_station":
				_fire_station(gen, L)
			"hospital":
				_hospital(gen, L)
			"church":
				_church(gen, L)
			"apartments_a":
				apartments(gen, L, "w", "Oakwood Apartments", "OAKWOOD", "brick_brown", 3, 1)
				gen.street_trees3(cell, "w")
			"apartments_b":
				apartments(gen, L, "w", "Maple Court Apartments", "MAPLE COURT", "brick_red", 4, 2)
				gen.street_trees3(cell, "w")
			"grocery":
				grocery(gen, L, "s", "Fresh Mart Grocery", "FRESH MART")
			"county_offices":
				office(gen, L, "n", "County Offices", "COUNTY OFFICES", ["Records", "bookstore", "plaster_sand", "ABSTRACT & TITLE", "office", "wood_floor"])
				gen.street_trees3(cell, "n")
			"quik_gas":
				var g: Node3D = gen.location("gas_station", "Quik Gas", L.get_center(), 22.0)
				var spec: Dictionary = Plans.gas_shop("GasShop", Vector2(L.get_center().x, L.end.y - 7.0), PI)
				gen.building(g, spec)
				Rural.gas_forecourt(gen, g, L)
			_:
				pass


## The courthouse square: the county courthouse in the middle of a lawn, diagonal and cross walks, a war memorial,
## benches, a bandstand-like flag plaza and shade trees; the four streets round it are the business district.
static func _courthouse_square(gen, L: Rect2) -> void:
	var ctx = gen.ctx
	var c := L.get_center()
	var g: Node3D = gen.location("office", "Acres County Courthouse", c, 26.0)
	gen.building(g, Plans.town_hall("Courthouse", c + Vector2(0, -2.0), PI, "ACRES COUNTY COURTHOUSE"))
	# walks from each side to the doors / round the building
	gen.pad(g, "WalkN", Vector2(c.x, L.position.y + (c.y - 9.5 - L.position.y) * 0.5), Vector2(3.0, c.y - 9.5 - L.position.y), 0.0, "sidewalk", false)
	gen.pad(g, "WalkS", Vector2(c.x, L.end.y - (L.end.y - c.y - 5.5) * 0.5), Vector2(3.0, L.end.y - c.y - 5.5), 0.0, "sidewalk", false)
	gen.pad(g, "WalkW", Vector2(L.position.x + (c.x - 12.0 - L.position.x) * 0.5, c.y), Vector2(c.x - 12.0 - L.position.x, 2.4), 0.0, "sidewalk", false)
	gen.pad(g, "WalkE", Vector2(L.end.x - (L.end.x - c.x - 12.0) * 0.5, c.y), Vector2(L.end.x - c.x - 12.0, 2.4), 0.0, "sidewalk", false)
	gen.pad(g, "Apron", c + Vector2(0, -11.5), Vector2(28.0, 4.0), 0.0, "concrete_plaza", false)
	ctx.occ_add(c + Vector2(0, -11.5), Vector2(14.0, 2.0), 0.0, "pad")
	for nm in ["n", "s"]:
		var zz: float = (L.position.y + c.y - 9.5) * 0.5 if nm == "n" else (L.end.y + c.y + 5.5) * 0.5
		ctx.occ_add(Vector2(c.x, zz), Vector2(1.5, 8.0), 0.0, "pad")
	# war memorial + flagpole on the north lawn (the courthouse faces north onto the square's main street)
	var mp := Vector2(c.x - 9.0, L.position.y + 7.0)
	var acc = Kit.Acc.new()
	acc.aabb("stone", Vector3(mp.x - 1.6, 0.0, mp.y - 1.6), Vector3(mp.x + 1.6, 0.6, mp.y + 1.6))
	acc.aabb("stone", Vector3(mp.x - 1.1, 0.6, mp.y - 1.1), Vector3(mp.x + 1.1, 1.1, mp.y + 1.1))
	var fp := Vector2(c.x + 9.0, L.position.y + 7.0)
	acc.cylinder("metal_light", fp.x, fp.y, 0.0, 11.0, 0.08, 8, true)
	acc.aabb("concrete", Vector3(fp.x - 0.8, 0.0, fp.y - 0.8), Vector3(fp.x + 0.8, 0.25, fp.y + 0.8))
	acc.aabb("sign_red", Vector3(fp.x + 0.08, 9.4, fp.y - 0.02), Vector3(fp.x + 2.2, 10.0, fp.y + 0.02))
	acc.aabb("sign_white", Vector3(fp.x + 0.08, 9.8, fp.y - 0.02), Vector3(fp.x + 2.2, 10.0, fp.y + 0.03))
	acc.aabb("sign_blue", Vector3(fp.x + 0.08, 10.0, fp.y - 0.025), Vector3(fp.x + 1.0, 10.6, fp.y + 0.025))
	var mem := Rural.node(g, "Memorial")
	ctx.mesh_node(mem, "Plinth", acc, 0.0)
	ctx.collision_body(mem, "Collision", [[Vector3(mp.x, 0.55, mp.y), Vector3(3.2, 1.1, 3.2), Basis.IDENTITY],
		[Vector3(fp.x, 5.5, fp.y), Vector3(0.3, 11.0, 0.3), Basis.IDENTITY]])
	ctx.place(mem, K + "graveyard/pillar-obelisk.glb", Vector3(mp.x, 1.1, mp.y), 0.0, {"h": 4.5, "col": "box", "name": "Obelisk"})
	ctx.occ_add(mp, Vector2(1.8, 1.8), 0.0, "prop")
	ctx.occ_add(fp, Vector2(0.9, 0.9), 0.0, "prop")
	# benches along the walks, shade trees in the lawn quarters
	var i := 0
	for q in [Vector2(-1, -1), Vector2(1, -1), Vector2(-1, 1), Vector2(1, 1)]:
		var b: Vector2 = c + Vector2(q.x * 3.0, q.y * 15.5)
		ctx.place(g, K + "graveyard/bench.glb", Vector3(b.x, 0.0, b.y), PI * 0.5 if q.x < 0 else -PI * 0.5,
			{"h": 0.9, "col": "box", "occ": "prop", "name": "Bench_%d" % i})
		i += 1
		for k in 3:
			var tp: Vector2 = c + Vector2(q.x * (L.size.x * 0.5 - 4.0 - 7.0 * float(k % 2)), q.y * (L.size.y * 0.5 - 4.0 - 8.0 * float(k / 2) - 3.0 * float(k % 2)))
			Rural.tree(gen, ctx.roots["Forest"], tp, Rural.TREES[(i * 3 + k) % Rural.TREES.size()], 9.0 + float(k), float(k + i))
		ctx.place(g, K + "graveyard/lightpost-single.glb", Vector3(c.x + q.x * 2.6, 0.0, c.y + q.y * 19.0), 0.0,
			{"h": 3.4, "col": "box", "col_size": Vector3(0.3, 3.4, 0.3), "occ": "prop", "name": "Lamp_%d" % i})
	var sq: Node3D = gen.location("park", "Courthouse Square", c + Vector2(0, -16.0), 18.0)
	sq.set_meta("square", true)


static func _hotel(gen, L: Rect2) -> void:
	var g: Node3D = gen.location("hotel", "Grand Hotel", L.get_center(), 24.0)
	gen.plaza(g, L, "concrete_plaza")
	# faces the square's north-west corner: front onto the east street (the square side)
	var fr := frame(L, "e")
	var D: float = fr["D"]
	gen.building(g, Plans.hotel("Hotel", at(gen, fr, 0.0, D * 0.5 - 8.5), fr["yaw"], 3))
	var lotp: Node3D = lot_pad(gen, g, fr, "Parking", 0.0, -D * 0.5 + 9.5, 36.0, 14.0, "asphalt")
	park(gen, gen.bays(lotp, -16.2, 3.0, 12, PI), [5, 6, 9], ["taxi", "suv-luxury", "sedan-sports"])


static func _police(gen, L: Rect2) -> void:
	var g: Node3D = gen.location("police_station", "Police Department", L.get_center(), 24.0)
	gen.plaza(g, L, "concrete_plaza")
	var fr := frame(L, "w")
	var D: float = fr["D"]
	gen.building(g, Plans.police("PoliceStation", at(gen, fr, 0.0, D * 0.5 - 9.0), fr["yaw"]))
	var lotp: Node3D = lot_pad(gen, g, fr, "Parking", 0.0, -D * 0.5 + 11.0, 40.0, 20.0, "asphalt")
	var bb: Array = gen.bays(lotp, -16.2, 6.0, 12, PI)
	park(gen, bb, [1, 2, 3, 4, 5, 7], ["police"])
	park(gen, bb, [10], ["van"])


static func _fire_station(gen, L: Rect2) -> void:
	var g: Node3D = gen.location("fire_station", "Fire Station No. 1", L.get_center(), 22.0)
	gen.plaza(g, L, "concrete_plaza")
	# bays open south onto US-34 (Benton Ave)
	gen.building(g, Plans.fire_station("FireStation", Vector2(L.get_center().x, L.position.y + 14.0), 0.0))
	var front_z: float = L.position.y + 22.0
	gen.pad(g, "Apron", Vector2(L.get_center().x - 4.3, (front_z + L.end.y) * 0.5), Vector2(12.0, L.end.y - front_z), 0.0, "concrete")
	gen.ctx.occ_add(Vector2(L.get_center().x - 4.3, (front_z + L.end.y) * 0.5), Vector2(6, (L.end.y - front_z) * 0.5), 0.0, "pad")
	var staff := Vector2((L.get_center().x + 3.5 + L.end.x) * 0.5, front_z + 7.0)
	var sp: Node3D = gen.pad(g, "StaffParking", staff, Vector2(L.end.x - L.get_center().x - 3.5, 10.0), 0.0, "asphalt")
	gen.ctx.occ_add(staff, Vector2((L.end.x - L.get_center().x - 3.5) * 0.5, 5.0), 0.0, "pad")
	var sb: Array = gen.bays(sp, -5.4, 0.0, 4, 0.0)
	gen.car("suv", sb[1][0], sb[1][1] + PI, ["pad"])


static func _hospital(gen, L: Rect2) -> void:
	var g: Node3D = gen.location("hospital", "St. Mary's Hospital", L.get_center(), 28.0)
	gen.plaza(g, L, "concrete_plaza")
	var hp := Vector2(L.position.x + 18.5, L.position.y + 11.0)
	gen.building(g, Plans.mirror_x(Plans.hospital("Hospital", hp, PI)))
	var ex: float = hp.x + 18.0
	gen.pad(g, "AmbulanceBay", Vector2((ex + L.end.x) * 0.5, hp.y + 4.0), Vector2(L.end.x - ex, 24.0), 0.0, "concrete")
	gen.ctx.occ_add(Vector2((ex + L.end.x) * 0.5, hp.y + 4.0), Vector2((L.end.x - ex) * 0.5, 12.0), 0.0, "pad")
	gen.car("ambulance", Vector2(ex + 2.4, hp.y + 6.0), gen.yaw_to(Vector2(0, -1)), ["pad"])
	gen.car("ambulance", Vector2(ex + 2.4, hp.y + 12.8), gen.yaw_to(Vector2(0, -1)), ["pad"])
	var lotp: Node3D = gen.pad(g, "Parking", Vector2(L.position.x + 18.0, L.end.y - 8.0), Vector2(34.0, 14.0), 0.0, "asphalt")
	gen.ctx.occ_add(Vector2(L.position.x + 18.0, L.end.y - 8.0), Vector2(17, 7), 0.0, "pad")
	var bb: Array = gen.bays(lotp, -14.85, -2.8, 11, 0.0)
	gen.car("sedan", bb[1][0], bb[1][1] + PI, ["pad"])
	gen.car("suv", bb[8][0], bb[8][1] + PI, ["pad"])


static func _church(gen, L: Rect2) -> void:
	var g: Node3D = gen.location("church", "Saint Brigid's Church", L.get_center() + Vector2(0, -8.0), 26.0)
	var cp := Vector2(L.end.x - 15.5, L.position.y + 13.0)
	gen.building(g, Plans.church("Church", cp, PI * 0.5))   # front faces east (toward the square)
	Rural.graveyard(gen, g, Rect2(L.position.x + 1.0, L.position.y + 27.0, L.size.x - 2.0, L.size.y - 28.0))
	gen.pad(g, "Path", Vector2(L.end.x - 1.25, cp.y), Vector2(2.5, 3.0), 0.0, "sidewalk", false)
	gen.pad(g, "Forecourt", Vector2(L.end.x - 2.5, cp.y), Vector2(5.0, 12.0), 0.0, "pavers_warm", false, 0.015)
	gen.ctx.occ_add(Vector2(L.end.x - 2.5, cp.y), Vector2(2.5, 6.0), 0.0, "pad")


# ------------------------------------------------------------------ sites outside the grid

static func edge_sites(gen) -> void:
	_strip(gen)
	_rail_yard(gen)
	_city_park(gen)
	_trailer_park(gen)
	_washington_park(gen)


## US-34 commercial strip east of town: big lots off the highway, parking in front.
static func _strip(gen) -> void:
	var S: Rect2 = Layout.STRIP
	var n0: float = S.position.y + 1.0        # north lots: z from here to the highway's north edge (+ setback)
	var n1: float = 40.0 - Layout.SW - 2.5
	var s0: float = 40.0 + Layout.SW + 2.5
	var s1: float = S.end.y - 1.0
	grocery(gen, Rect2(92, n0, 46, n1 - n0), "s", "Valu Foods", "VALU FOODS")
	shop_row(gen, Rect2(146, n0 + 10.0, 44, n1 - n0 - 10.0), "s", "Prairie Plaza", [["Pizza", "diner", "brick_red", "TONY'S PIZZA", "diner", "checker"],
		["Dollar", "liquor_store", "plaster_peach", "DOLLAR STORE", "grocery", "lino_beige"],
		["Feed", "hardware_store", "corrugated", "FARM & FEED", "hardware", "concrete_floor"]], 3)
	var wl := Rect2(198, n0, 48, n1 - n0)
	var g: Node3D = gen.location("warehouse", "Riverside Logistics Warehouse", wl.get_center(), 26.0)
	gen.building(g, Plans.warehouse("Warehouse", Vector2(wl.get_center().x + 3.0, wl.position.y + 11.0), 0.0))
	Rural.warehouse_yard(gen, g, wl)
	var gl := Rect2(94, s0, 44, s1 - s0)
	var g2: Node3D = gen.location("gas_station", "Speedy Gas", gl.get_center(), 22.0)
	var spec: Dictionary = Plans.gas_shop("GasShop", Vector2(gl.get_center().x, gl.end.y - 7.0), PI)
	(spec["label"] as Dictionary)["text"] = "SPEEDY GAS"
	gen.building(g2, spec)
	Rural.gas_forecourt(gen, g2, gl, "SPEEDY GAS")
	motel(gen, Rect2(148, s0, 50, s1 - s0), "n", "Starlite Motor Inn", "STARLITE MOTOR INN")
	office(gen, Rect2(204, s0, 46, s1 - s0), "n", "Lakeside Offices", "LAKESIDE", ["Insurance", "office", "stone", "STATE INSURANCE", "office", "carpet_grey"])
	# driveway aprons across the verge from the highway into each lot
	var di := 0
	for dx in [104.0, 126.0, 160.0, 184.0, 214.0, 104.0, 128.0, 162.0, 186.0, 216.0, 238.0]:
		var north: bool = di < 5
		var z0: float = n1 - 1.0 if north else 40.0 + Layout.SW - 0.2
		var z1: float = 40.0 - Layout.SW + 0.2 if north else s0 + 1.0
		var dc := Vector2(dx, (z0 + z1) * 0.5)
		gen.pad(gen.ctx.roots["Parking"], "Drive_%d" % di, dc, Vector2(8.0, z1 - z0), 0.0, "asphalt", false)
		gen.ctx.occ_add(dc, Vector2(4.0, (z1 - z0) * 0.5), 0.0, "pad")
		di += 1


## The depot at Clinton St and the Farmers Co-op grain elevator (tall bins, head house) and freight shed by the tracks.
static func _rail_yard(gen) -> void:
	var ctx = gen.ctx
	var dg: Node3D = gen.location("shops", "Dead Acres Depot", Vector2(-66, 140), 16.0)
	var dz: float = Layout.rail_z(-66.0) - 13.0
	gen.building(dg, Plans.shop("Depot", "shops", Vector2(-66.0, dz), 0.0, 16.0, 9.0, "office", "brick_red", "DEAD ACRES", "office", "wood_floor"))
	gen.pad(dg, "Platform", Vector2(-66.0, dz + 7.0), Vector2(26.0, 4.6), 0.0, "concrete", true)
	ctx.occ_add(Vector2(-66.0, dz + 7.0), Vector2(13.0, 2.3), 0.0, "pad")
	gen.pad(dg, "Parking", Vector2(-66.0, dz - 11.0), Vector2(26.0, 9.0), 0.0, "gravel", true)
	ctx.occ_add(Vector2(-66.0, dz - 11.0), Vector2(13.0, 4.5), 0.0, "pad")
	gen.car("sedan", Vector2(-60.0, dz - 11.0), gen.yaw_to(Vector2(1, 0)), ["pad"])
	var eg: Node3D = gen.location("warehouse", "Farmers Co-op Elevator", Vector2(-125, 130), 30.0)
	gen.pad(eg, "Yard", Vector2(-122.0, 128.0), Vector2(84.0, 36.0), 0.0, "gravel", true)
	ctx.occ_add(Vector2(-122.0, 128.0), Vector2(42.0, 18.0), 0.0, "pad")
	gen.building(eg, Plans.warehouse("FreightShed", Vector2(-146.0, 124.0), PI))
	for k in 4:
		Rural._silo(gen, eg, "Bin_%d" % k, Vector2(-112.0 + 8.2 * float(k), 121.0), 3.8, 21.0, "silo", "metal_roof_grey")
	# head house: tall concrete tower over the bins with a leg and spouts
	var acc = Kit.Acc.new()
	var hx := -94.0
	acc.aabb("concrete", Vector3(hx - 3.0, 0.0, 117.0), Vector3(hx + 3.0, 30.0, 125.0))
	acc.aabb("metal_roof_grey", Vector3(hx - 3.3, 30.0, 116.7), Vector3(hx + 3.3, 30.4, 125.3))
	acc.aabb("corrugated", Vector3(hx - 2.0, 30.4, 118.0), Vector3(hx + 2.0, 33.0, 124.0))
	for k in 4:
		var sx: float = -112.0 + 8.2 * float(k)
		acc.box("metal_dark", Vector3((sx + hx) * 0.5, 26.0 - float(k) * 0.4, 121.0), Vector3(absf(hx - sx), 0.35, 0.35), Basis(Vector3(0, 0, 1), -0.12))
	var hh := Rural.node(eg, "HeadHouse")
	ctx.mesh_node(hh, "Mesh", acc, 0.0)
	ctx.collision_body(hh, "Collision", [[Vector3(hx, 15.0, 121.0), Vector3(6.0, 30.0, 8.0), Basis.IDENTITY]])
	ctx.occ_add(Vector2(hx, 121.0), Vector2(3.4, 4.4), 0.0, "building")
	ctx.footprints.append([hx, 121.0, 6.0, 8.0, 0.0, "tower", 33.0])
	ctx.paint_rect(Vector2(hx, 121.0), Vector2(6, 8), 0.0, Color(0.6, 0.6, 0.64))
	gen.car("truck", Vector2(-128.0, 138.0), gen.yaw_to(Vector2(1, 0)), ["pad"])
	gen.car("tractor", Vector2(-158.0, 139.0), gen.yaw_to(Vector2(1, 0)), ["pad"])


## City Park: Little League field south of the tracks by Iowa 5 (level square; same build as Dead Acres 2's).
static func _city_park(gen) -> void:
	var sq: Rect2 = Layout.FLAT[4].grow(-3.0)
	Rural._ball_field(gen, Rect2(sq.position, Vector2(sq.size.x, sq.size.x)))


static func _trailer_park(gen) -> void:
	var sq: Rect2 = Layout.FLAT[5].grow(-3.0)
	var r := RandomNumberGenerator.new()
	r.seed = 77
	Rural._trailer_park(gen, Rect2(sq.position, Vector2(sq.size.x, sq.size.x)), r)


## Washington Park (player spawn): a lawn park on US-34 at the west end of town, by Cedar Creek.
static func _washington_park(gen) -> void:
	var r := Rect2(-372.0, -12.0, 52.0, 44.0)
	Rural._spawn_park(gen, r)
	# (Rural._spawn_park names it Willow Park: this world's park keeps that location name)

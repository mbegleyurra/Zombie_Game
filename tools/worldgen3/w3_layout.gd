extends RefCounted
## Dead Acres 3 layout (bake-only data): a Midwestern county-seat town modelled on Albia, Iowa (Monroe County seat):
##   * a compass-aligned gridiron plat round a central courthouse square (Albia was platted in 1845 with one central
##     block reserved for the courthouse; two-storey brick commercial blocks face the square on all four sides)
##   * a railroad (1866) crossing south of the business district, with "Clinton Street" running from the square to
##     the depot; grain elevator and freight warehouse along the tracks
##   * two highways meeting in town: US-34 east-west along the south edge of downtown (a commercial strip - grocery,
##     gas, motel, warehouse - where it leaves town to the east, bending north-east into the country) and Iowa 5
##     north-south through the square's east side (bending as it heads south)
##   * older blocks of houses round the core with mixed block sizes (60 m and deep 90 m blocks, an irregular edge),
##     a diagonal old county road (Hiteman Road) leaving to the north-west
##   * post-war curvilinear subdivisions grown along those roads (Prairie View north-east, Willow Creek Addition
##     south-west) with collector loops, crescents and cul-de-sacs
##   * section-line gravel roads (County Road H north, South Road, the 330 m east road), farmsteads on lanes off them,
##     fields of mixed sizes, woodlots, and Cedar Creek with its riparian trees down the west side of town
## Map: +X east, +Z south, walls at +-450 (as Dead Acres 2); the town is not centred: farmland is widest to the east.

const WALL := 450.0
const HALF := 480.0

## Courthouse (town centre)
const TC := Vector2(-70.0, -50.0)
## Relief: town (gentle) inside TOWN_R0, full farmland relief beyond TOWN_R1 (distance from TC)
const TOWN_R0 := 170.0
const TOWN_R1 := 330.0

## Platted grid (street centrelines). Mixed block sizes: 90 m columns / rows at the west and north edges.
const GX := [-310.0, -220.0, -160.0, -100.0, -40.0, 20.0, 80.0]
const GZ := [-230.0, -140.0, -80.0, -20.0, 40.0, 100.0]
## Grid cells (i over GX gaps, j over GZ gaps) that exist, with what is built on them. Missing cells are open land,
## so the platted edge is ragged, not a ring.
const CELLS := {
	Vector2i(1, 0): "houses", Vector2i(2, 0): "houses", Vector2i(3, 0): "houses", Vector2i(4, 0): "houses", Vector2i(5, 0): "houses",
	Vector2i(0, 1): "houses", Vector2i(1, 1): "hospital", Vector2i(2, 1): "hotel", Vector2i(3, 1): "north_shops", Vector2i(4, 1): "police", Vector2i(5, 1): "apartments_a",
	Vector2i(0, 2): "houses", Vector2i(1, 2): "church", Vector2i(2, 2): "west_shops", Vector2i(3, 2): "square", Vector2i(4, 2): "east_shops", Vector2i(5, 2): "apartments_b",
	Vector2i(0, 3): "houses", Vector2i(1, 3): "houses", Vector2i(2, 3): "fire_station", Vector2i(3, 3): "downtown_0", Vector2i(4, 3): "downtown_1", Vector2i(5, 3): "grocery",
	Vector2i(1, 4): "houses", Vector2i(2, 4): "houses", Vector2i(3, 4): "county_offices", Vector2i(4, 4): "quik_gas", Vector2i(5, 4): "houses",
}
## Level plat (h = 0): the business district round the square, the US-34 strip east of town, the Quik Gas lot, the
## depot / elevator yard, the City Park ball field and the trailer park.
const FLAT := [Rect2(-166, -146, 252, 192), Rect2(86, -16, 168, 118), Rect2(-46, 40, 72, 66), Rect2(-170, 106, 126, 52),
	Rect2(-128, 182, 71, 71), Rect2(-28, 178, 72, 70),
	Rect2(-222, -82, 64, 64)]   # St. Brigid's church + churchyard block (graveyard on level ground)
const STRIP := Rect2(86, -16, 168, 118)

const CW := 6.0          # downtown street half width (12 m, parking lanes)
const CSW := 3.0         # downtown sidewalk
const SW := 4.0          # residential street / highway half width
const SSW := 2.0         # residential sidewalk
const COUNTRY := 3.5     # gravel section road half width
const CDS_HW := 3.5
const RAIL_CORE := 4.0

## Railroad (straight, east-north-east): z = 150 - 0.1333 x
const RAIL_A := Vector2(-479.0, 213.87)
const RAIL_B := Vector2(479.0, 86.13)

## Cedar Creek: from the north edge down the west side of town, out of the west edge. Each road crossing is a straight
## run square to the road, centred 1 m off a grid line (box culverts, like Dead Acres 2).
const CREEK := [Vector2(-371, -495), Vector2(-371, -398), Vector2(-371, -342), Vector2(-384, -292), Vector2(-391, -212),
	Vector2(-391, -148), Vector2(-379, -96), Vector2(-389, -36), Vector2(-391, 10), Vector2(-391, 70), Vector2(-412, 112),
	Vector2(-495, 136)]
const CULVERT_AT := [Vector2(-371, -370), Vector2(-391, -180), Vector2(-391, 40)]
const CREEK_XMAX := -300.0   # the creek valley lies west of this (cheap pre-test)


static func rail_z(x: float) -> float:
	return 150.0 - x * 0.13333


static func is_city_edge(mid: Vector2) -> bool:
	var r: Rect2 = FLAT[0]
	return mid.x > r.position.x and mid.x < r.end.x and mid.y > r.position.y and mid.y < r.end.y


## Chaikin-smoothed polyline (keeps the ends), then resampled to <= seg m pieces.
static func smooth(ctrl: Array, passes: int = 3, seg: float = 7.0) -> PackedVector2Array:
	var p := PackedVector2Array(ctrl)
	for _k in passes:
		if p.size() < 3:
			break
		var sm := PackedVector2Array([p[0]])
		for i in p.size() - 1:
			sm.append(p[i].lerp(p[i + 1], 0.25))
			sm.append(p[i].lerp(p[i + 1], 0.75))
		sm.append(p[p.size() - 1])
		p = sm
	var out := PackedVector2Array([p[0]])
	for i in p.size() - 1:
		var a: Vector2 = p[i]
		var b: Vector2 = p[i + 1]
		var n: int = maxi(1, int(ceil(a.distance_to(b) / seg)))
		for k in range(1, n + 1):
			out.append(a.lerp(b, float(k) / float(n)))
	# drop near-duplicates
	var clean := PackedVector2Array([out[0]])
	for q in out:
		if q.distance_to(clean[clean.size() - 1]) > 1.5:
			clean.append(q)
	if clean[clean.size() - 1] != out[out.size() - 1]:
		clean[clean.size() - 1] = out[out.size() - 1]
	return clean


## Straight polyline a -> b in <= seg m pieces.
static func straight(a: Vector2, b: Vector2, seg: float = 40.0) -> PackedVector2Array:
	var out := PackedVector2Array([a])
	var n: int = maxi(1, int(ceil(a.distance_to(b) / seg)))
	for k in range(1, n + 1):
		out.append(a.lerp(b, float(k) / float(n)))
	return out


static func _road(name: String, label: String, pts: PackedVector2Array, hw: float, kind: String, s0: String, s1: String, extra: Dictionary = {}) -> Dictionary:
	# kind: highway (paved, shoulders) | country (gravel-and-tar section road) | suburb (subdivision street, curbs) | cds
	var mat: String = "road_suburb" if kind == "suburb" or kind == "cds" else "road_country"
	var core: float = hw + 2.0 if kind == "highway" or kind == "country" else hw + 1.5
	var tkind: String = "country" if kind == "highway" or kind == "country" else "suburb"
	var d := {"name": name, "label": label, "pts": pts, "hw": hw, "kind": kind, "mat": mat, "core": core, "tkind": tkind,
		"start": s0, "end": s1}
	d.merge(extra, true)
	return d


## The road network: grid edges (with their widths / sidewalks) and the free roads (polylines).
## Free road ends: "grid" (at a grid junction square), "T" (meets another road's side), "X" (a shared crossing node:
## drawn as a junction disc), "edge" (runs off the map), "bulb" (cul-de-sac turning circle), "free" (plain end).
static var _net: Dictionary = {}


static func network() -> Dictionary:
	if not _net.is_empty():
		return _net
	var edges: Array = []
	var seen := {}
	for c in CELLS:
		var cell: Vector2i = c
		var x0: float = GX[cell.x]
		var x1: float = GX[cell.x + 1]
		var z0: float = GZ[cell.y]
		var z1: float = GZ[cell.y + 1]
		for e in [[Vector2(x0, z0), Vector2(x1, z0)], [Vector2(x0, z1), Vector2(x1, z1)], [Vector2(x0, z0), Vector2(x0, z1)], [Vector2(x1, z0), Vector2(x1, z1)]]:
			var key: String = "%d_%d_%d_%d" % [int(e[0].x), int(e[0].y), int(e[1].x), int(e[1].y)]
			if seen.has(key):
				continue
			seen[key] = true
			var mid: Vector2 = ((e[0] as Vector2) + (e[1] as Vector2)) * 0.5
			var city: bool = is_city_edge(mid)
			edges.append({"name": "grid_" + key, "a": e[0], "b": e[1], "hw": CW if city else SW, "walk": CSW if city else SSW,
				"city": city, "horiz": absf((e[0] as Vector2).y - (e[1] as Vector2).y) < 0.01})
	# junction nodes: half size = widest incident street
	var nodes := {}
	for e in edges:
		for p in [e["a"], e["b"]]:
			var k := Vector2i(int((p as Vector2).x), int((p as Vector2).y))
			nodes[k] = maxf(float(nodes.get(k, 0.0)), float(e["hw"]))
	var roads: Array = []
	# --- highways
	roads.append(_road("US34_W", "US 34", straight(Vector2(-310, 40), Vector2(-HALF + 1.0, 40)), SW, "highway", "grid", "edge"))
	roads.append(_road("US34_E", "US 34", smooth([Vector2(80, 40), Vector2(250, 40), Vector2(292, 38), Vector2(330, 30)], 3, 10.0), SW, "highway", "grid", "X"))
	roads.append(_road("US34_E2", "US 34", smooth([Vector2(330, 30), Vector2(372, 20), Vector2(420, 10), Vector2(HALF - 1.0, 4)], 2, 12.0), SW, "highway", "X", "edge"))
	roads.append(_road("IA5_N", "IOWA 5", straight(Vector2(-40, -230), Vector2(-40, -370)), SW, "highway", "grid", "X"))
	roads.append(_road("IA5_N2", "IOWA 5", straight(Vector2(-40, -370), Vector2(-40, -HALF + 1.0)), SW, "highway", "X", "edge"))
	roads.append(_road("IA5_S", "IOWA 5", straight(Vector2(-40, 100), Vector2(-40, 330)), SW, "highway", "grid", "X"))
	roads.append(_road("IA5_S2", "IOWA 5", smooth([Vector2(-40, 330), Vector2(-40, 372), Vector2(-30, 410), Vector2(-14, HALF - 1.0)], 3, 10.0), SW, "highway", "X", "edge"))
	# --- section-line gravel roads
	roads.append(_road("CRH_W", "COUNTY RD H", straight(Vector2(-HALF + 1.0, -370), Vector2(-40, -370)), COUNTRY, "country", "edge", "X"))
	roads.append(_road("CRH_E", "COUNTY RD H", straight(Vector2(-40, -370), Vector2(HALF - 1.0, -370)), COUNTRY, "country", "X", "edge"))
	roads.append(_road("SEC330_N", "330TH AVE", straight(Vector2(330, -370), Vector2(330, 30)), COUNTRY, "country", "T", "X"))
	roads.append(_road("SEC330_S", "330TH AVE", straight(Vector2(330, 30), Vector2(330, HALF - 1.0)), COUNTRY, "country", "X", "edge"))
	roads.append(_road("SOUTH_W", "SOUTH RD", straight(Vector2(-HALF + 1.0, 330), Vector2(-40, 330)), COUNTRY, "country", "edge", "X"))
	roads.append(_road("SOUTH_E", "SOUTH RD", straight(Vector2(-40, 330), Vector2(330, 330)), COUNTRY, "country", "X", "T"))
	# old diagonal county road leaving the north-west corner of the plat, then on the section line west
	roads.append(_road("HITEMAN", "HITEMAN RD", smooth([Vector2(-310, -140), Vector2(-338, -168), Vector2(-356, -180), Vector2(-400, -180), Vector2(-HALF + 1.0, -180)], 2, 8.0), COUNTRY, "country", "grid", "edge"))
	# --- Prairie View (north-east subdivision): collector from the plat's north-east corner to 330th Ave
	roads.append(_road("PRAIRIE_DR", "PRAIRIE VIEW DR", smooth([Vector2(80, -140), Vector2(112, -140), Vector2(150, -160), Vector2(178, -205),
		Vector2(214, -252), Vector2(262, -276), Vector2(330, -280)], 3, 7.0), SW, "suburb", "grid", "T"))
	roads.append(_road("ASPEN_CIR", "ASPEN CIR", smooth([Vector2(163, -181), Vector2(205, -170), Vector2(258, -186), Vector2(280, -222), Vector2(262, -268)], 3, 7.0), SW, "suburb", "T", "T"))
	roads.append(_road("BIRCH_CT", "BIRCH CT", smooth([Vector2(196, -229), Vector2(170, -262), Vector2(160, -298)], 2, 7.0), CDS_HW, "cds", "T", "bulb"))
	roads.append(_road("OAK_CT", "OAK CT", smooth([Vector2(272, -279), Vector2(268, -318)], 1, 7.0), CDS_HW, "cds", "T", "bulb"))
	roads.append(_road("SUNSET_LN", "SUNSET LN", smooth([Vector2(330, -100), Vector2(282, -104), Vector2(236, -82), Vector2(186, -62), Vector2(140, -70), Vector2(118, -92)], 3, 7.0), SW, "suburb", "T", "bulb"))
	# --- Willow Creek Addition (south-west subdivision): a U-loop off US-34 with a cul-de-sac toward the tracks
	roads.append(_road("WILLOW_DR", "WILLOW DR", smooth([Vector2(-262, 40), Vector2(-262, 92), Vector2(-280, 130), Vector2(-318, 146),
		Vector2(-352, 128), Vector2(-362, 88), Vector2(-356, 40)], 3, 7.0), SW, "suburb", "T", "T"))
	roads.append(_road("ELM_CT", "ELM CT", smooth([Vector2(-300, 143), Vector2(-296, 165)], 1, 7.0), CDS_HW, "cds", "T", "bulb"))
	roads.append(_road("MEADOW_LN", "MEADOW LN", smooth([Vector2(-262, 70), Vector2(-292, 74), Vector2(-322, 96)], 2, 7.0), SW, "suburb", "T", "bulb"))
	# T ends: snap onto the host road's actual (smoothed) centreline; remember the host's half width (trim)
	for rd in roads:
		for which in ["start", "end"]:
			if str(rd[which]) != "T":
				continue
			var pts0: PackedVector2Array = rd["pts"]
			var idx: int = 0 if which == "start" else pts0.size() - 1
			var p: Vector2 = pts0[idx]
			var best := INF
			var bq := p
			var bhw := SW
			var bname := ""
			for other in roads:
				if other == rd:
					continue
				var op: PackedVector2Array = other["pts"]
				for k in op.size() - 1:
					var q: Vector2 = Geometry2D.get_closest_point_to_segment(p, op[k], op[k + 1])
					if q.distance_to(p) < best:
						best = q.distance_to(p)
						bq = q
						bhw = float(other["hw"])
						bname = str(other["name"])
			for e in edges:
				var q2: Vector2 = Geometry2D.get_closest_point_to_segment(p, e["a"], e["b"])
				if q2.distance_to(p) < best:
					best = q2.distance_to(p)
					bq = q2
					bhw = float(e["hw"])
					bname = str(e["name"])
			pts0[idx] = bq
			# keep the first piece square-ish to the host: nudge the neighbour vertex if it got too close
			var nb: int = 1 if which == "start" else pts0.size() - 2
			if pts0[nb].distance_to(bq) < 3.0 and pts0.size() > 2:
				pts0.remove_at(nb)
			rd["pts"] = pts0
			rd[which + "_host"] = bname
			rd[which + "_trim"] = bhw
	for rd in roads:
		if str(rd["end"]) == "bulb":
			var pts: PackedVector2Array = rd["pts"]
			var dir: Vector2 = (pts[pts.size() - 1] - pts[pts.size() - 2]).normalized()
			rd["bulb"] = pts[pts.size() - 1] + dir * 6.0
			rd["bulb_r"] = 8.0
	var rail := straight(RAIL_A, RAIL_B, 30.0)
	_net = {"grid_edges": edges, "nodes": nodes, "roads": roads, "rail": rail}
	return _net


static func road_by(name: String) -> Dictionary:
	for rd in network()["roads"]:
		if str(rd["name"]) == name:
			return rd
	return {}

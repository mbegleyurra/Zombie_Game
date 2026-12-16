extends "res://tests/t_world2.gd"
## Dead Acres 3 world check (headless):
##   godot --headless --path . --script res://tests/t_world3.gd
## The Dead Acres 2 checks (tests/t_world2.gd: identity, landmarks, boundary, terrain + creek + culverts, graded roads,
## sidewalks, level pads, doors, cars, props, stairs, spawns, loot, zombies, lights, map) run on world_id 3 with this
## world's expectations, plus the real-town layout checks below (courthouse square, grid + subdivisions + strip,
## country roads, railroad, character homes in the three zones).

const Layout = preload("res://tools/worldgen3/w3_layout.gd")


func _init() -> void:
	WID = 3
	PORT = 31473
	TEST_NAME = "t_world3"
	WANT = {"police_station": 1, "hospital": 1, "apartments": 2, "hotel": 2, "warehouse": 2, "gas_station": 2,
		"grocery": 2, "church": 1, "fire_station": 1, "farm": 8, "shops": 6, "office": 3, "ballfield": 1, "trailer_park": 1, "park": 2}
	MIN_HOUSES = 100
	CARS_RANGE = [150, 320]
	MIN_INDOOR = [60, 50]
	MIN_DZONES = 150
	MIN_BUILDINGS = 100
	MIN_LOOT = [80, 60]
	MIN_ZROWS = 200
	MIN_ROOM_LIGHTS = 600
	MIN_PADS = [150, 200]
	N_CULVERTS = 3
	STAIR_BUILDINGS = ["Apartments", "Hotel", "Hospital", "Courthouse"]
	TERRAIN_SCRIPT = "res://tools/worldgen3/w3_terrain.gd"


func _in_flat(x: float, z: float, margin: float) -> bool:
	for r in Layout.FLAT:
		if (r as Rect2).grow(margin).has_point(Vector2(x, z)):
			return true
	return false


func outside_downtown(x: float, z: float) -> bool:
	return not _in_flat(x, z, 70.0)


func downtown_point() -> Vector2:
	var r: Rect2 = Layout.FLAT[randi() % Layout.FLAT.size()].grow(-4.0)
	return Vector2(randf_range(r.position.x, r.end.x), randf_range(r.position.y, r.end.y))


func zone_of(x: float, z: float) -> String:
	if _in_flat(x, z, 0.0):
		return "city"
	return "suburb" if Vector2(x, z).distance_to(Layout.TC) < 330.0 else "farm"


## Sidewalks line the platted grid's streets (subdivision streets, highways and section roads have none, as in a
## real Iowa town). The Dead Acres 2 rules apply to the grid streets; a perimeter street's outer side (no block
## there) needs none.
func sidewalk_analyze(entries: Array, streets: Array, _ring: float, walks: Array) -> Dictionary:
	var segs: Array = streets.filter(func(r): return str(r[5]) == "city" or str(r[5]) == "suburb")
	var res: Dictionary = SidewalkCheck.analyze(entries, segs, -1.0, walks)
	var blocks: Array = []
	for c in Layout.CELLS:
		var cell: Vector2i = c
		blocks.append(Rect2(float(Layout.GX[cell.x]), float(Layout.GZ[cell.y]), float(Layout.GX[cell.x + 1] - Layout.GX[cell.x]), float(Layout.GZ[cell.y + 1] - Layout.GZ[cell.y])))
	var gaps: Array = []
	var sides := 0
	for r in segs:
		var hw: float = float(r[4])
		var a2 := Vector2(float(r[0]), float(r[1]))
		var b2 := Vector2(float(r[2]), float(r[3]))
		var length2: float = a2.distance_to(b2)
		if length2 < 1.0:
			continue
		var dir: Vector2 = (b2 - a2) / length2
		var nrm := Vector2(-dir.y, dir.x)
		for sg in [-1.0, 1.0]:
			var off: Vector2 = nrm * sg * (hw + 1.0)
			var mid: Vector2 = (a2 + b2) * 0.5 + off
			if not blocks.any(func(bk): return (bk as Rect2).has_point(mid)):
				continue   # perimeter street: no block on this side
			sides += 1
			var run := 0.0
			var run_start := Vector2.ZERO
			var d := 0.25
			while d <= length2:
				var p2: Vector2 = a2 + dir * d + off
				var hole: bool = not SidewalkCheck.on_road(p2, segs) and not SidewalkCheck._covered(p2, entries)
				if hole:
					if run == 0.0:
						run_start = p2
					run += 0.5
				if (not hole or d + 0.5 > length2) and run > 0.0:
					if run >= SidewalkCheck.GAP_RUN:
						gaps.append("street (%.0f, %.0f)-(%.0f, %.0f) side %+d: %.1f m without sidewalk from (%.1f, %.1f)" % [a2.x, a2.y, b2.x, b2.y, int(sg), run, run_start.x, run_start.y])
					run = 0.0
				d += 0.5
	res["gaps"] = gaps
	res["sides"] = sides
	return res


## The real-town layout checks (after the common Dead Acres 2 checks).
func extra_checks() -> void:
	var locs: Dictionary = {}
	for l in world.locations:
		locs[str(l["name"])] = l
	# courthouse square: the county courthouse in the middle of the square, business blocks facing it on four sides
	var ch: Dictionary = locs.get("Acres County Courthouse", {})
	var sq := Rect2(float(Layout.GX[3]), float(Layout.GZ[2]), float(Layout.GX[4] - Layout.GX[3]), float(Layout.GZ[3] - Layout.GZ[2]))
	check(not ch.is_empty() and sq.has_point(Vector2((ch["pos"] as Vector3).x, (ch["pos"] as Vector3).z)), "the county courthouse stands in the courthouse square")
	var facing := 0
	for nm in ["North Square Shops", "West Square Shops", "Clinton Street Shops", "Downtown"]:
		for k in locs:
			if str(k).begins_with(nm):
				var p: Vector3 = locs[k]["pos"]
				if sq.grow(70.0).has_point(Vector2(p.x, p.z)):
					facing += 1
					break
	check(facing >= 3, "business blocks face the square (%d sides)" % facing)
	# street network: a non-uniform grid (mixed block sizes), curving subdivision streets, cul-de-sacs, country roads
	var widths := {}
	for i in Layout.GX.size() - 1:
		widths[int(Layout.GX[i + 1] - Layout.GX[i])] = true
	var net: Dictionary = Layout.network()
	var curved := 0
	var cds := 0
	var country := 0.0
	for rd in net["roads"]:
		var pts: PackedVector2Array = rd["pts"]
		var turn := 0.0
		for k in range(1, pts.size() - 1):
			turn += absf((pts[k] - pts[k - 1]).angle_to(pts[k + 1] - pts[k]))
		if str(rd["kind"]) in ["suburb", "cds"] and turn > 0.5:
			curved += 1
		if rd.has("bulb"):
			cds += 1
		if str(rd["kind"]) == "country":
			for k in pts.size() - 1:
				country += pts[k].distance_to(pts[k + 1])
	check(widths.size() >= 2, "the platted grid has mixed block sizes (%s)" % str(widths.keys()))
	check(curved >= 4 and cds >= 3, "curving subdivision streets (%d) and cul-de-sacs (%d)" % [curved, cds])
	check(country > 1500.0, "gravel section roads run out into the farmland (%.0f m)" % country)
	# the railroad crosses the map with its grade crossings, the depot and the grain elevator by it
	var tracks: int = world.find_children("Track_*", "Node3D", true, false).size()
	var bucks: int = world.find_children("Crossbuck_*", "Node3D", true, false).size()
	check(tracks >= 8 and bucks >= 4, "railroad across the map (%d track chunks, %d crossbucks)" % [tracks, bucks])
	check(locs.has("Farmers Co-op Elevator") and locs.has("Dead Acres Depot"), "depot and co-op grain elevator by the tracks")
	# town -> suburbs -> countryside: business district at the centre, houses round it, farms outside
	var houses: Array = []
	for n in world.find_children("House_*", "Node3D", true, false):
		if str(n.get_meta("location_type", "")) == "house" and String(n.get_parent().name) == "Suburbs":
			var hb: Node3D = n.get_node_or_null(String(n.name)) as Node3D   # the house itself (the lot group sits at the origin)
			if hb != null:
				houses.append(Vector2(hb.global_position.x, hb.global_position.z))
	var farm_d := INF
	for k in locs:
		if str(locs[k]["type"]) == "farm":
			farm_d = minf(farm_d, Vector2((locs[k]["pos"] as Vector3).x, (locs[k]["pos"] as Vector3).z).distance_to(Layout.TC))
	# the town (grid + subdivisions) stays inside the section roads round it (CR-H z -370, the x 330 road, South Rd
	# z 330) and the creek bottoms to the west; farms lie beyond
	var town := Rect2(-400.0, -370.0, 730.0, 700.0)
	var outside: Array = houses.filter(func(h): return not town.has_point(h))
	check(houses.size() >= 100 and outside.is_empty() and farm_d > 200.0,
		"houses inside the town's section roads (%d, %d outside), farms outside town (nearest %.0f m from the square)" % [houses.size(), outside.size(), farm_d])
	# character homes land in their zones
	var CS = load("res://scripts/world/character_spawns.gd")
	var hs: Dictionary = CS.homes(world)
	for c in ["city", "suburbs", "hillbilly"]:
		check(hs.has(c), "character home %s: %s" % [c, str(hs.get(c, {}).get("place", "-"))])
	if hs.has("city") and hs.has("hillbilly"):
		var cp: Vector3 = hs["city"]["pos"]
		var hp: Vector3 = hs["hillbilly"]["pos"]
		check(_in_flat(cp.x, cp.z, 10.0), "city home is downtown (%s)" % str(cp.snapped(Vector3.ONE)))
		check(Vector2(hp.x, hp.z).distance_to(Layout.TC) > 300.0, "hillbilly home is out in the country (%s)" % str(hp.snapped(Vector3.ONE)))
	# gun spots run in this world too
	var GS = load("res://scripts/world/gun_spots.gd")
	var rep: Dictionary = GS.last_report
	print("INFO  gun spots ", {"moved": rep.get("moved"), "removed": rep.get("removed"), "added": rep.get("added"), "ammo": rep.get("ammo")})
	check(int(rep.get("added", 0)) + int(rep.get("moved", 0)) > 0, "gun spots placed guns in this world")
	var sp = get_first_node_in_group("spawner")
	if sp != null and sp.has_method("population_target"):
		check(int(sp.population_target(3)) == 500, "zombie population for world 3 is 500 (%d)" % int(sp.population_target(3)))

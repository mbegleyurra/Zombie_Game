extends RefCounted
## Home spawn of each playable character (scripts/player/characters.gd) in the loaded world. Computed once per world
## from its baked data (map wall, locations, roads, suburban houses, loot, vehicles), identical on every peer, cached
## as world meta "character_homes" (the zone measures as "character_zones"). Used for the first spawn
## (Main._net_spawn_position for the local peer), every respawn (DeathUI.spawn_position) and the zombie start
## population's safe radius (ZombieSpawner._spawn_points).
##
## Nothing is a hard-coded coordinate: every measure is relative to the world, so a bigger map (wall +-300 -> +-450,
## same zone order city -> suburbs -> farms -> edge) moves the homes with it. Zones (zones()):
##   cen         town centroid = mean of every non-farm location
##   downtown_r  the inner cluster of non-farm locations (sorted by distance from cen, split at the largest gap if it
##               is >= GAP_MIN; classic world: no gap, the whole town) - its farthest member's distance
##   farm_r      where the farmland starts: the nearest farm location's distance minus its radius; the suburban ring
##               is downtown_r .. farm_r
##   wall        the map's invisible wall (Markers meta "boundary"; else the terrain's +-HALF)
##
##   city      - "the middle of the city, next to the most loot": downtown locations in the central part
##               (<= CENTRAL_FRAC * downtown_r from cen) scored by the loot (container entries + ground piles) within
##               LOOT_RADIUS; the best one wins.
##   suburbs   - "between the city and the farms": the suburban house (nodes with meta location_type "house", e.g.
##               World/Suburbs/House_N; classic world: the "house" rows of the hand_footprints meta) in the ring whose
##               distance from cen is closest to the ring's middle, clear of farms.
##   hillbilly - "out in the far countryside near the map edge": the road point farthest from cen that is still
##               EDGE_MARGIN inside the wall, on walkable ground, clear of vehicles, preferring points by a farm.
## The spawn itself is a point on a road (the street in front of the place, clear of parked vehicles), so nobody
## starts inside a building; co-op players with the same character stand SLOT_STEP m apart along the road.

const LOOT_RADIUS := 60.0
const CENTRAL_FRAC := 0.5   ## city candidates: within this fraction of the downtown radius from the town centroid
const GAP_MIN := 40.0       ## a gap this wide in the distances of the town locations ends downtown
const ROAD_MAX := 70.0      ## a road point farther than this from the place is not "in front of it": use the place's edge
const SLOT_STEP := 2.5
const VEHICLE_CLEAR := 5.0
const FARM_NEAR := 60.0     ## hillbilly: road points within farm radius + this of a farm are preferred
const RING_MIN := 30.0      ## the suburban ring is at least this wide
const SUBURB_TRY := 12     ## suburbs: houses nearest the ring's middle whose street spot is evaluated
const MIN_UP := 0.93        ## walkable: terrain normal.y at least this (about 21 degrees)


## Home of `character` for spawn slot `slot` (0..3), on the ground (+0.6 m).
static func point(world: Node, character: String, slot: int = 0) -> Vector3:
	var h: Dictionary = homes(world).get(character, homes(world).get("city", {}))
	if h.is_empty():
		return world.get_spawn_point(slot) if world.has_method("get_spawn_point") else Vector3.ZERO
	var base: Vector3 = h["pos"]
	var dir: Vector3 = h["dir"]
	var off := float((slot + 1) / 2) * SLOT_STEP * (1.0 if slot % 2 == 1 else -1.0)
	var p := base + dir * off
	return Vector3(p.x, _ground(world, p.x, p.z) + 0.6, p.z)


## character -> {pos, dir (along the road), place (name), source}
static func homes(world: Node) -> Dictionary:
	if world.has_meta("character_homes"):
		return world.get_meta("character_homes")
	var out := _compute(world)
	world.set_meta("character_homes", out)
	return out


## All homes (slot 0..3 of every character), for keeping zombies away from them.
static func all_points(world: Node) -> Array:
	var out: Array = []
	for c in homes(world):
		for s in 4:
			out.append(point(world, str(c), s))
	return out


## Zone measures of the world (see the header): {cen: Vector2, downtown_r, farm_r, wall: Rect2, half (wall half
## size), downtown: Array (location dicts), houses: Array[Vector2] (suburban house fronts, every house found)}.
static func zones(world: Node) -> Dictionary:
	if world.has_meta("character_zones"):
		return world.get_meta("character_zones")
	var z := _zones(world)
	world.set_meta("character_zones", z)
	return z


## True when p (world position) lies in the central downtown / the suburban ring of `world`.
static func in_downtown(world: Node, p: Vector3) -> bool:
	var z := zones(world)
	return _flat(p).distance_to(z["cen"]) <= float(z["downtown_r"])


static func in_suburbs(world: Node, p: Vector3) -> bool:
	var z := zones(world)
	var d := _flat(p).distance_to(z["cen"])
	return d > float(z["downtown_r"]) and d < float(z["farm_r"])


## Distance from p to the map wall (positive inside).
static func edge_distance(world: Node, p: Vector3) -> float:
	var r: Rect2 = zones(world)["wall"]
	return minf(minf(p.x - r.position.x, r.end.x - p.x), minf(p.z - r.position.y, r.end.y - p.z))


static func edge_margin(world: Node) -> float:
	return maxf(20.0, 0.08 * float(zones(world)["half"]))


static func _zones(world: Node) -> Dictionary:
	var locs: Array = world.get_locations() if world.has_method("get_locations") else []
	var cen := Vector2.ZERO
	var town: Array = []
	for l in locs:
		if str(l["type"]) != "farm":
			cen += _flat(l["pos"])
			town.append(l)
	cen /= maxf(1.0, float(town.size()))
	# downtown: the inner cluster of the town locations
	town.sort_custom(func(a, b): return _flat(a["pos"]).distance_to(cen) < _flat(b["pos"]).distance_to(cen))
	var cut := town.size()
	var best_gap := GAP_MIN
	for i in range(1, town.size()):
		var gap: float = _flat(town[i]["pos"]).distance_to(cen) - _flat(town[i - 1]["pos"]).distance_to(cen)
		if gap >= best_gap:
			best_gap = gap
			cut = i
	var downtown: Array = town.slice(0, cut)
	var downtown_r := 0.0
	for l in downtown:
		downtown_r = maxf(downtown_r, _flat(l["pos"]).distance_to(cen))
	# the map wall
	var wall := Rect2()
	if world.has_meta("boundary") and world.get_meta("boundary") is Rect2:
		wall = world.get_meta("boundary")
	else:
		var t = world.get("terrain")
		var half: float = float(t.HALF) if t != null and "HALF" in t else 256.0
		wall = Rect2(-half, -half, 2.0 * half, 2.0 * half)
	var farm_r := INF
	for l in locs:
		if str(l["type"]) == "farm":
			farm_r = minf(farm_r, _flat(l["pos"]).distance_to(cen) - float(l.get("radius", 30.0)))
	if farm_r == INF:
		farm_r = lerpf(downtown_r, minf(wall.size.x, wall.size.y) * 0.5, 0.6)
	farm_r = maxf(farm_r, downtown_r + RING_MIN)   # a town whose farms crowd in still gets a ring to stand in
	# suburban houses: nodes with meta location_type "house" up to 3 levels under the world (World/Suburbs/House_N/
	# House_N), the front walk when there is one; else the "house" rows of the hand_footprints meta
	var houses: Array = []
	for a in world.get_children():
		for b in a.get_children():
			for c in b.get_children():
				if c is Node3D and str(c.get_meta("location_type", "")) == "house":
					var walk := b.get_node_or_null("Walk") as Node3D
					houses.append(_flat(_gpos(world, walk if walk != null else c)))
	if houses.is_empty():
		for row in world.get_meta("hand_footprints", []):
			if row is Array and (row as Array).size() > 5 and str(row[5]) == "house":
				houses.append(Vector2(float(row[0]), float(row[1])))
	return {"cen": cen, "downtown_r": downtown_r, "farm_r": farm_r, "wall": wall,
		"half": minf(wall.size.x, wall.size.y) * 0.5, "downtown": downtown, "houses": houses}


static func _compute(world: Node) -> Dictionary:
	var locs: Array = world.get_locations() if world.has_method("get_locations") else []
	var out := {}
	var z := zones(world)
	var cen: Vector2 = z["cen"]
	var downtown_r: float = z["downtown_r"]
	var farm_r: float = z["farm_r"]
	var farms: Array = []
	for l in locs:
		if str(l["type"]) == "farm":
			farms.append(l)
	# ---- city: the central downtown location with the most loot round it
	var loot: Array = []   # [pos, entries]
	for c in world.get_tree().get_nodes_in_group("loot_container") if world.is_inside_tree() else []:
		if world.is_ancestor_of(c):
			loot.append([(c as Node3D).global_position, maxi(1, (c.get("contents") as Array).size())])
	for li in world.get_tree().get_nodes_in_group("loot_item") if world.is_inside_tree() else []:
		if world.is_ancestor_of(li):
			loot.append([(li as Node3D).global_position, 1])
	var central: Array = []
	for l in z["downtown"]:
		if _flat(l["pos"]).distance_to(cen) <= CENTRAL_FRAC * downtown_r + 1.0:
			central.append(l)
	if central.is_empty():
		central = z["downtown"]
	var best_city: Dictionary = {}
	var best_score := -1
	for l in central:
		var score := 0
		for e in loot:
			if _flat(e[0]).distance_to(_flat(l["pos"])) <= LOOT_RADIUS:
				score += int(e[1])
		if score > best_score:
			best_score = score
			best_city = l
	if not best_city.is_empty():
		out["city"] = _home(world, _flat(best_city["pos"]), str(best_city["name"]),
			"most loot in the city centre (%d within %.0f m, %.0f m from the centre)" % [best_score, LOOT_RADIUS, _flat(best_city["pos"]).distance_to(cen)],
			float(best_city.get("radius", 20.0)), cen)
	else:
		var sp: Vector3 = world.get_spawn_point(0) if world.has_method("get_spawn_point") else Vector3.ZERO
		out["city"] = {"pos": sp, "dir": Vector3.RIGHT, "place": "player spawn", "source": "no town locations"}
	# ---- suburbs: the house in the suburban ring closest to its middle (judged by the street spot in front of it:
	# the SUBURB_TRY houses nearest the middle are tried, the one whose spawn is nearest the middle wins)
	var mid := (downtown_r + farm_r) * 0.5
	var ring: Array = []
	for h in z["houses"]:
		var hp: Vector2 = h
		var d := hp.distance_to(cen)
		if d > downtown_r and d < farm_r and not _near_farm(hp, farms, 10.0):
			ring.append(hp)
	ring.sort_custom(func(a, b): return absf(a.distance_to(cen) - mid) < absf(b.distance_to(cen) - mid))
	var best_home: Dictionary = {}
	var best_hd := INF
	for hp in ring.slice(0, SUBURB_TRY):
		var hh := _home(world, hp, "Suburban house near %s" % _near_name(world, hp),
			"house in the suburban ring (%.0f m from the centre; downtown %.0f m, farms %.0f m)" % [hp.distance_to(cen), downtown_r, farm_r])
		var sd: float = _flat(hh["pos"]).distance_to(cen)
		if sd > downtown_r and sd < farm_r and absf(sd - mid) < best_hd - 0.01:
			best_hd = absf(sd - mid)
			best_home = hh
	if not best_home.is_empty():
		out["suburbs"] = best_home
	else:
		# no houses: a non-farm location in the ring, else a road point at the ring's middle
		var ring_locs: Array = []
		for l in locs:
			var d: float = _flat(l["pos"]).distance_to(cen)
			if str(l["type"]) != "farm" and d > downtown_r and d < farm_r:
				ring_locs.append(l)
		ring_locs.sort_custom(func(a, b): return absf(_flat(a["pos"]).distance_to(cen) - mid) < absf(_flat(b["pos"]).distance_to(cen) - mid))
		for l in ring_locs:
			var hh := _home(world, _flat(l["pos"]), str(l["name"]), "location in the suburban ring (no houses there)")
			var sd: float = _flat(hh["pos"]).distance_to(cen)
			if sd > downtown_r and sd < farm_r:
				out["suburbs"] = hh
				break
		if not out.has("suburbs"):
			var rp := _road_at_radius(world, cen, mid)
			out["suburbs"] = _home(world, rp, "Suburbs road", "road at the ring's middle (no houses / locations there)")
	# ---- hillbilly: the farthest-out walkable road point inside the wall, by a farm when possible
	var hb := _far_road(world, cen, farms)
	if not hb.is_empty():
		out["hillbilly"] = hb
	elif not farms.is_empty():
		var far_farm: Dictionary = farms[0]
		for l in farms:
			if _flat(l["pos"]).distance_to(cen) > _flat(far_farm["pos"]).distance_to(cen):
				far_farm = l
		out["hillbilly"] = _home(world, _flat(far_farm["pos"]), str(far_farm["name"]), "farm farthest from town (no road near the edge)")
	else:
		out["hillbilly"] = out["suburbs"].duplicate()
		out["hillbilly"]["source"] = "fallback (no roads or farms)"
	return out


## The hillbilly home: road points (every 4 m along every road) at least edge_margin inside the wall, on walkable
## ground, clear of vehicles; those near a farm first; the one farthest from the town centroid wins.
static func _far_road(world: Node, cen: Vector2, farms: Array) -> Dictionary:
	var t = world.get("terrain")
	if t == null or not "road_a" in t:
		return {}
	var inner: Rect2 = (zones(world)["wall"] as Rect2).grow(-edge_margin(world))
	var veh := _vehicles(world)
	var ra: PackedVector2Array = t.road_a
	var rb: PackedVector2Array = t.road_b
	var best := {}
	var best_key := -INF
	for i in ra.size():
		var a := ra[i]
		var b := rb[i]
		var seg_len := a.distance_to(b)
		if seg_len < 0.5:
			continue
		var dir := (b - a) / seg_len
		var n := int(seg_len / 4.0)
		for k in n + 1:
			var q := a + dir * minf(seg_len, 4.0 * float(k))
			# every co-op slot (+-5 m along the road) inside the margin
			if not (inner.has_point(q + dir * SLOT_STEP * 2.0) and inner.has_point(q - dir * SLOT_STEP * 2.0)):
				continue
			if not _walkable(world, q) or not _clear(q, veh):
				continue
			var key := q.distance_to(cen) + (10000.0 if _near_farm(q, farms, FARM_NEAR) else 0.0)
			if key > best_key + 0.01:
				best_key = key
				best = {"q": q, "dir": dir}
	if best.is_empty():
		return {}
	var q: Vector2 = best["q"]
	var d: Vector2 = best["dir"]
	var farm := _nearest(farms, q)
	var place := "Country road past %s" % str(farm["name"]) if not farm.is_empty() else "Country road"
	return {"pos": Vector3(q.x, 0.0, q.y), "dir": Vector3(d.x, 0.0, d.y), "place": place,
		"source": "farthest-out road point (%.0f m from the centre, %.0f m inside the wall)" % [q.distance_to(cen), edge_distance(world, Vector3(q.x, 0, q.y))]}


static func _walkable(world: Node, q: Vector2) -> bool:
	var t = world.get("terrain")
	if t != null and t.has_method("height_at") and is_nan(float(t.height_at(q.x, q.y))):
		return false
	if t != null and t.has_method("normal_at"):
		var nrm: Vector3 = t.normal_at(q.x, q.y)
		if nrm.y < MIN_UP:
			return false
	return true


static func _near_farm(q: Vector2, farms: Array, extra: float) -> bool:
	for l in farms:
		if q.distance_to(_flat(l["pos"])) <= float(l.get("radius", 30.0)) + extra:
			return true
	return false


static func _nearest(locs: Array, q: Vector2) -> Dictionary:
	var best: Dictionary = {}
	var bd := INF
	for l in locs:
		var d := q.distance_to(_flat(l["pos"]))
		if d < bd:
			bd = d
			best = l
	return best


static func _near_name(world: Node, q: Vector2) -> String:
	var l := _nearest(world.get_locations() if world.has_method("get_locations") else [], q)
	return str(l.get("name", "town"))


## A road point about `r` from cen (fallback for worlds without suburban houses).
static func _road_at_radius(world: Node, cen: Vector2, r: float) -> Vector2:
	var t = world.get("terrain")
	var best := cen + Vector2(r, 0)
	if t == null or not "road_a" in t:
		return best
	var bd := INF
	for i in (t.road_a as PackedVector2Array).size():
		for f in [0.0, 0.25, 0.5, 0.75, 1.0]:
			var q: Vector2 = (t.road_a[i] as Vector2).lerp(t.road_b[i], f)
			if absf(q.distance_to(cen) - r) < bd:
				bd = absf(q.distance_to(cen) - r)
				best = q
	return best


static func _flat(p: Vector3) -> Vector2:
	return Vector2(p.x, p.z)


static func _gpos(world: Node, n: Node3D) -> Vector3:
	return n.global_position if n.is_inside_tree() else world.local_xf(n).origin


static func _ground(world: Node, x: float, z: float) -> float:
	return float(world.get_height(x, z)) if world.has_method("get_height") else 0.0


static func _vehicles(world: Node) -> Array:
	var veh: Array = []
	for v in world.find_children("*", "VehicleBody3D", true, false):
		veh.append(_flat(_gpos(world, v as Node3D)))
	return veh


## Room for 4 co-op players along the road, no vehicle on any of them.
static func _clear(q: Vector2, veh: Array) -> bool:
	for v in veh:
		if (v as Vector2).distance_to(q) < VEHICLE_CLEAR + SLOT_STEP * 1.5:
			return false
	return true


## Spawn on the road in front of a place: the nearest road point (clear of vehicles, walkable) within ROAD_MAX,
## else the place's edge facing away from the map centre.
## toward (not INF): among road points, half of the distance to `toward` counts too (the city spawn leans to the
## middle of town).
static func _home(world: Node, p2: Vector2, place: String, why: String, radius: float = 20.0, toward := Vector2.INF) -> Dictionary:
	var t = world.get("terrain")
	var veh := _vehicles(world)
	var best := Vector2.INF
	var best_dir := Vector2.RIGHT
	if t != null and "road_a" in t:
		var ra: PackedVector2Array = t.road_a
		var rb: PackedVector2Array = t.road_b
		# candidates: closest point on each segment plus points along it every 4 m, nearest clear one wins
		var cands: Array = []
		for i in ra.size():
			var a := ra[i]
			var b := rb[i]
			if a.distance_to(b) < 0.5:
				continue
			var c := Geometry2D.get_closest_point_to_segment(p2, a, b)
			if c.distance_to(p2) > ROAD_MAX:
				continue
			var dir := (b - a).normalized()
			for k in range(-8, 9):
				var q := c + dir * 4.0 * float(k)
				if Geometry2D.get_closest_point_to_segment(q, a, b).distance_to(q) < 0.01:
					var key := q.distance_to(p2) + (0.5 * q.distance_to(toward) if toward != Vector2.INF else 0.0)
					cands.append([key, q, dir])
		cands.sort_custom(func(x, y): return float(x[0]) < float(y[0]))
		for cnd in cands:
			var q: Vector2 = cnd[1]
			if _clear(q, veh) and _walkable(world, q):
				best = q
				best_dir = cnd[2]
				break
	if best == Vector2.INF:
		var away := p2.normalized() if p2.length() > 1.0 else Vector2.RIGHT
		best = p2 + away * (radius + 6.0)
		best_dir = Vector2(-away.y, away.x)
	return {"pos": Vector3(best.x, 0.0, best.y), "dir": Vector3(best_dir.x, 0.0, best_dir.y), "place": place,
		"source": why}

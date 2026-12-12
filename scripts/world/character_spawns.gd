extends RefCounted
## Home spawn of each playable character (scripts/player/characters.gd) in the loaded world. Computed once per world
## from its baked data (locations, roads, loot containers, vehicles), identical on every peer, cached as world meta
## "character_homes". Used for the first spawn (Main._net_spawn_position for the local peer), every respawn
## (DeathUI.spawn_position) and the zombie start population's safe radius (ZombieSpawner._spawn_points).
##
##   city    - "Downtown, next to the most loot": town locations (not farms, within TOWN_RADIUS of the town centroid)
##             scored by the loot (container entries + ground piles) within LOOT_RADIUS; the best one wins.
##   farmer  - the farm location farthest from the town centroid.
##   soldier - the military base: a Node3D in group "spawn_soldier" (or location type "military_base"); world 2 gets
##             the base from a later bake (contract: scenes/world2/BAKE_NOTES.md "Character spawns"). Until a world
##             has one: a TEMPORARY outskirts spot - the non-farm location outside town farthest from both other
##             homes (classic world: the old player spawn) - with a warning.
## The spawn itself is the nearest point on a road (the street in front of the place, clear of parked vehicles), so
## nobody starts inside a building; co-op players with the same character stand SLOT_STEP m apart along the road.

const TOWN_RADIUS := 140.0
const LOOT_RADIUS := 60.0
const ROAD_MAX := 70.0      ## a road point farther than this from the place is not "in front of it": use the place's edge
const SLOT_STEP := 2.5
const VEHICLE_CLEAR := 5.0
const OUTSKIRT_TYPES := ["park", "ballfield", "trailer_park"]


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


static func _compute(world: Node) -> Dictionary:
	var locs: Array = world.get_locations() if world.has_method("get_locations") else []
	var out := {}
	if locs.is_empty():
		return out
	# town centroid: every non-farm location
	var cen := Vector3.ZERO
	var n := 0
	for l in locs:
		if str(l["type"]) != "farm":
			cen += l["pos"]
			n += 1
	cen = cen / maxf(1.0, float(n))
	cen.y = 0.0
	# ---- city: the town location with the most loot round it
	var loot: Array = []   # [pos, entries]
	for c in world.get_tree().get_nodes_in_group("loot_container") if world.is_inside_tree() else []:
		if world.is_ancestor_of(c):
			loot.append([(c as Node3D).global_position, maxi(1, (c.get("contents") as Array).size())])
	for li in world.get_tree().get_nodes_in_group("loot_item") if world.is_inside_tree() else []:
		if world.is_ancestor_of(li):
			loot.append([(li as Node3D).global_position, 1])
	var best_city: Dictionary = {}
	var best_score := -1
	for l in locs:
		if str(l["type"]) == "farm" or _flat(l["pos"]).distance_to(_flat(cen)) > TOWN_RADIUS:
			continue
		var score := 0
		for e in loot:
			if _flat(e[0]).distance_to(_flat(l["pos"])) <= LOOT_RADIUS:
				score += int(e[1])
		if score > best_score:
			best_score = score
			best_city = l
	if not best_city.is_empty():
		out["city"] = _home(world, best_city, "most loot downtown (%d within %.0f m)" % [best_score, LOOT_RADIUS])
	# ---- farmer: the farm farthest from town
	var far_farm: Dictionary = {}
	var far_d := -1.0
	for l in locs:
		if str(l["type"]) == "farm":
			var d: float = _flat(l["pos"]).distance_to(_flat(cen))
			if d > far_d:
				far_d = d
				far_farm = l
	if not far_farm.is_empty():
		out["farmer"] = _home(world, far_farm, "farm farthest from town (%.0f m)" % far_d)
	# ---- soldier: the military base marker, else a temporary outskirts spot
	var base_node: Node3D = null
	if world.is_inside_tree():
		for m in world.get_tree().get_nodes_in_group("spawn_soldier"):
			if m is Node3D and world.is_ancestor_of(m):
				base_node = m
				break
	var base_loc: Dictionary = {}
	for l in locs:
		if str(l["type"]) == "military_base":
			base_loc = l
	if base_node != null:
		var bp := base_node.global_position
		out["soldier"] = {"pos": bp, "dir": base_node.global_transform.basis.x.normalized(),
			"place": str(base_node.get_meta("name", "Military Base")), "source": "spawn_soldier marker"}
	elif not base_loc.is_empty():
		out["soldier"] = _home(world, base_loc, "military_base location")
	else:
		var others: Array = []
		for k in ["city", "farmer"]:
			if out.has(k):
				others.append(out[k]["pos"])
		var cands: Array = []
		for l in locs:
			if OUTSKIRT_TYPES.has(str(l["type"])) and _flat(l["pos"]).distance_to(_flat(cen)) > TOWN_RADIUS:
				cands.append(l)
		var pick: Dictionary = {}
		var pick_d := -1.0
		for l in cands:
			var dmin := INF
			for o in others:
				dmin = minf(dmin, _flat(l["pos"]).distance_to(_flat(o)))
			if dmin > pick_d:
				pick_d = dmin
				pick = l
		if not pick.is_empty():
			out["soldier"] = _home(world, pick, "TEMPORARY (no military base in this world yet)")
		else:
			var sp: Vector3 = world.get_spawn_point(0)
			out["soldier"] = {"pos": sp, "dir": Vector3.RIGHT, "place": "outskirts (player spawn)",
				"source": "TEMPORARY (no military base in this world yet)"}
		push_warning("[CharacterSpawns] no military base (group spawn_soldier / location military_base) in this world: soldiers start at %s (temporary)" % str(out["soldier"]["place"]))
	return out


static func _flat(p: Vector3) -> Vector2:
	return Vector2(p.x, p.z)


static func _ground(world: Node, x: float, z: float) -> float:
	return float(world.get_height(x, z)) if world.has_method("get_height") else 0.0


## Spawn on the road in front of a location: the nearest road point (clear of vehicles) within ROAD_MAX, else the
## location's edge facing the town.
static func _home(world: Node, l: Dictionary, why: String) -> Dictionary:
	var lp: Vector3 = l["pos"]
	var p2 := _flat(lp)
	var t = world.get("terrain")
	var veh: Array = []
	for v in world.find_children("*", "VehicleBody3D", true, false):
		veh.append(_flat((v as Node3D).global_position if (v as Node3D).is_inside_tree() else world.local_xf(v).origin))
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
			var c := Geometry2D.get_closest_point_to_segment(p2, a, b)
			if c.distance_to(p2) > ROAD_MAX:
				continue
			var dir := (b - a).normalized()
			for k in range(-8, 9):
				var q := c + dir * 4.0 * float(k)
				if Geometry2D.get_closest_point_to_segment(q, a, b).distance_to(q) < 0.01:
					cands.append([q.distance_to(p2), q, dir])
		cands.sort_custom(func(x, y): return float(x[0]) < float(y[0]))
		for cnd in cands:
			var q: Vector2 = cnd[1]
			var clear := true
			for v in veh:
				# room for 4 co-op players along the road
				if (v as Vector2).distance_to(q) < VEHICLE_CLEAR + SLOT_STEP * 1.5:
					clear = false
					break
			if clear:
				best = q
				best_dir = cnd[2]
				break
	if best == Vector2.INF:
		var away := (p2 - Vector2.ZERO).normalized() if p2.length() > 1.0 else Vector2.RIGHT
		best = p2 + away * (float(l.get("radius", 20.0)) + 6.0)
		best_dir = Vector2(-away.y, away.x)
	return {"pos": Vector3(best.x, 0.0, best.y), "dir": Vector3(best_dir.x, 0.0, best_dir.y), "place": str(l["name"]),
		"source": why}

extends SceneTree
## Dead Acres 2 world check (headless):
##   godot --headless --path . --script res://tests/t_world2.gd [-- --fast]
## Loads main.tscn with Net.world_id = 2 and checks: world identity + no dungeon / skeletons, landmark counts,
## invisible boundary walls (rays + a CharacterBody3D and a car pushed at every edge), gentle terrain, drivable cars
## (vehicle.gd, unique, no footprint overlap, settle upright), placed-prop audit (floating / clipping into walls /
## overlapping), every building door walkable from outside, stairs climbable (apartments, hotel, hospital, town hall),
## player spawns safe, loot markers + tables, zombies spawn and approach, map UI data, no MultiMesh.

const Vehicle = preload("res://scripts/vehicles/vehicle.gd")
const MapUI = preload("res://scripts/ui/map_ui.gd")
const SidewalkCheck = preload("res://tools/worldgen2/w2_sidewalks.gd")
const WALL := 450.0
## World under test and its expectations (tests/t_world3.gd extends this script and overrides them in _init).
var WID := 2
var PORT := 31470
var TEST_NAME := "t_world2"
var WANT := {"police_station": 1, "hospital": 1, "apartments": 8, "hotel": 2, "warehouse": 1, "gas_station": 2,
	"grocery": 2, "church": 1, "fire_station": 1, "farm": 8, "shops": 12, "office": 4, "ballfield": 1, "trailer_park": 1}
var MIN_HOUSES := 140
var CARS_RANGE := [200, 320]
var MIN_INDOOR := [70, 60]          # indoor cars, of them in garages
var MIN_DZONES := 150
var MIN_BUILDINGS := 100
var MIN_LOOT := [80, 60]            # containers, ground items
var MIN_ZROWS := 200
var MIN_ROOM_LIGHTS := 600
var MIN_PADS := [150, 200]          # buildings on pads, ground-floor doors
var N_CULVERTS := 2
var STAIR_BUILDINGS := ["Apartments", "Hotel", "Hospital", "TownHall"]
var TERRAIN_SCRIPT := "res://tools/worldgen2/w2_terrain.gd"


## Outside the level downtown (terrain relief sample)?
func outside_downtown(x: float, z: float) -> bool:
	return maxf(absf(x), absf(z)) > 195.0


## A random point that must be level (h = 0) downtown.
func downtown_point() -> Vector2:
	return Vector2(randf_range(-185, 185), randf_range(-185, 185))


## Sidewalk layout analysis (tools/worldgen2/w2_sidewalks.gd rules).
func sidewalk_analyze(entries: Array, streets: Array, ring: float, walks: Array) -> Dictionary:
	return SidewalkCheck.analyze(entries, streets, ring, walks)


## World-specific checks run after the common ones (none for Dead Acres 2).
func extra_checks() -> void:
	pass


## Zombie spawn zone of a marker position: city / suburb / farm.
func zone_of(x: float, z: float) -> String:
	var m2: float = maxf(absf(x), absf(z))
	return "city" if m2 < 126.0 else ("suburb" if m2 < 190.0 else "farm")

var fails := 0
var world: Node3D
var main: Node


func check(cond: bool, label: String) -> void:
	if cond:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label)


func _initialize() -> void:
	_run.call_deferred()


func _frames(n: int) -> void:
	for _i in n:
		await physics_frame


func _all(n: Node, out: Array) -> void:
	out.append(n)
	for c in n.get_children():
		_all(c, out)


func _run() -> void:
	var net: Node = root.get_node("Net")
	net.world_id = WID
	check(net.host_solo(PORT) == OK, "Net.host_solo ok")
	main = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	current_scene = main
	await _frames(20)
	world = main.get("world")
	var sp = get_first_node_in_group("spawner")
	if sp != null:
		sp.enabled = false
		sp.kill_all()
	var p = net.get_local_player()
	check(world != null and int(world.world_id) == WID, "main.tscn loaded Dead Acres %d (world_id %s)" % [WID, str(world.world_id if world else -1)])
	if world == null:
		quit(1)
		return
	var nodes: Array = []
	_all(world, nodes)
	print("INFO  world nodes: ", nodes.size())

	# ---- no dungeon / skeletons / MultiMesh
	var dungeon := 0
	var mm := 0
	for n in nodes:
		var s: Script = n.get_script()
		if String(n.name) == "Dungeon" or (s != null and str(s.resource_path).contains("dungeon")):
			dungeon += 1
		if n is MultiMeshInstance3D:
			mm += 1
	check(dungeon == 0, "no dungeon nodes (%d)" % dungeon)
	check(get_nodes_in_group("skeleton_spawn").is_empty() and get_nodes_in_group("dungeon_skeleton_spawn").is_empty(), "no skeleton spawn markers")
	check(mm == 0, "no MultiMesh in the world (%d)" % mm)
	var SpawnMarkers = load("res://scripts/world/spawn_markers.gd")
	check(SpawnMarkers.rows(self, "SKELETON_SPAWNS").is_empty(), "skeleton rows empty (no fallback to the classic markers)")
	check(not SpawnMarkers.rows(self, "ZOMBIE_SPAWNS").is_empty(), "zombie rows come from world2 markers (%d)" % SpawnMarkers.rows(self, "ZOMBIE_SPAWNS").size())

	# ---- landmarks
	var types := {}
	for l in world.locations:
		types[str(l["type"])] = int(types.get(str(l["type"]), 0)) + 1
	print("INFO  location types ", types)
	var want: Dictionary = WANT
	for t in want:
		check(int(types.get(t, 0)) >= int(want[t]), "landmark %s x%d (%d)" % [t, want[t], int(types.get(t, 0))])
	var missing_nodes: Array = []
	for l in world.locations:
		if l["node"] == null:
			missing_nodes.append(str(l["name"]))
	check(missing_nodes.is_empty(), "every location marker has its building group node %s" % str(missing_nodes))
	var houses := 0
	for n in nodes:
		if str(n.get_meta("location_type", "")) == "house" and n.has_meta("footprint"):
			houses += 1
	check(houses >= MIN_HOUSES, "suburban houses (%d)" % houses)

	# ---- boundary
	var space := world.get_world_3d().direct_space_state
	var ray_ok := 0
	var ray_n := 0
	for side in 4:
		for k in 9:
			var t: float = -WALL + 20.0 + k * (2.0 * WALL - 40.0) / 8.0
			for hgt in [1.0, 6.0, 40.0]:
				var inside: Vector3
				var outside: Vector3
				match side:
					0: inside = Vector3(t, hgt, -WALL + 6.0); outside = Vector3(t, hgt, -WALL - 10.0)
					1: inside = Vector3(t, hgt, WALL - 6.0); outside = Vector3(t, hgt, WALL + 10.0)
					2: inside = Vector3(-WALL + 6.0, hgt, t); outside = Vector3(-WALL - 10.0, hgt, t)
					_: inside = Vector3(WALL - 6.0, hgt, t); outside = Vector3(WALL + 10.0, hgt, t)
				# rays clear the (now rolling) ground between the two ends: start hgt over the highest ground on the way
				var g: float = -INF
				for k2 in 9:
					var q2: Vector3 = inside.lerp(outside, float(k2) / 8.0)
					g = maxf(g, world.get_height(clampf(q2.x, -WALL - 19.0, WALL + 19.0), clampf(q2.z, -WALL - 19.0, WALL + 19.0)))
				inside.y += g
				outside.y += g
				var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(inside, outside, 1))
				ray_n += 1
				if not hit.is_empty() and (hit["collider"] as Node).has_meta("boundary"):
					ray_ok += 1
				else:
					print("INFO  edge ray blocked at %s by %s" % [inside.snapped(Vector3.ONE * 0.1), "nothing" if hit.is_empty() else str(world.get_path_to(hit["collider"]))])
	check(ray_ok == ray_n, "boundary walls stop rays all round the edge at 1/6/40 m (%d/%d)" % [ray_ok, ray_n])
	var body := CharacterBody3D.new()
	var cs := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.35
	cap.height = 1.8
	cs.shape = cap
	body.add_child(cs)
	world.add_child(body)
	var escaped := 0
	for d in [Vector3(0, 0, -1), Vector3(0, 0, 1), Vector3(-1, 0, 0), Vector3(1, 0, 0)]:
		var start: Vector3 = d * (WALL - 3.0) + Vector3(d.z, 0, d.x) * 40.0
		start.y = world.get_height(start.x, start.z) + 1.2
		body.global_position = start
		for i in 120:
			body.velocity = d * 8.0 + Vector3.DOWN * 2.0
			body.move_and_slide()
			await physics_frame
		var reach: float = body.global_position.dot(d)
		if reach > WALL - 0.3:
			escaped += 1
	check(escaped == 0, "a walking character cannot cross the edge on any side (%d escaped)" % escaped)
	body.queue_free()
	var car := VehicleBody3D.new()
	car.set_script(Vehicle)
	car.set("kind", "suv")
	car.position = Vector3(40.0, world.get_height(40.0, -WALL + 12.0) + 0.3, -WALL + 12.0)
	car.rotation.y = 0.0   # nose -Z = toward the north edge
	world.add_child(car)
	await _frames(10)
	car.freeze = false
	for i in 150:
		car.linear_velocity = Vector3(0, car.linear_velocity.y, -18.0)
		await physics_frame
	check(car.global_position.z > -WALL + 0.5, "a car driven at 18 m/s into the north edge stays inside (z %.2f)" % car.global_position.z)
	world.remove_child(car)
	car.free()
	await _frames(2)

	# ---- terrain: realistic relief, graded roads, level pads (scripts/world2/terrain2.gd heightmap = mesh triangles)
	await _terrain_checks()

	# ---- cars
	var cars: Array = []
	for c in get_nodes_in_group("vehicles"):
		if world.is_ancestor_of(c):
			cars.append(c)
	check(cars.size() >= int(CARS_RANGE[0]) and cars.size() <= int(CARS_RANGE[1]), "%d-%d drivable cars (%d)" % [CARS_RANGE[0], CARS_RANGE[1], cars.size()])
	var indoor_cars: Array = cars.filter(func(c): return (c as Node).has_meta("indoor"))
	var indoor_by := {}
	for c in indoor_cars:
		indoor_by[str(c.get_meta("indoor"))] = int(indoor_by.get(str(c.get_meta("indoor")), 0)) + 1
	print("INFO  drivable cars parked inside buildings ", indoor_by)
	check(indoor_cars.size() >= int(MIN_INDOOR[0]) and int(indoor_by.get("Garage", 0)) >= int(MIN_INDOOR[1]) and int(indoor_by.get("FireStation", 0)) == 2,
		"garage / fire bay / barn vehicles are drivable vehicle.gd cars (%d: %s)" % [indoor_cars.size(), str(indoor_by)])
	# no vehicle prop is left in any furnished room (the library's parked cars were converted)
	var veh_props: Array = []
	for n in nodes:
		if n is Node3D and str(n.get_meta("piece", "")) in ["car", "car_suv", "firetruck", "tractor"]:
			veh_props.append(str(world.get_path_to(n)))
	check(veh_props.is_empty(), "no static vehicle props left in rooms %s" % str(veh_props.slice(0, 6)))
	# door-clear probe: no parked car, tree or prop stands in the clear zone in front of an exterior door
	var dzones: Array = world.markers.get_meta("door_zones", []) if world.markers != null else []
	check(dzones.size() >= MIN_DZONES, "door clear zones recorded (%d)" % dzones.size())
	var in_door: Array = []
	for c in cars:
		if (c as Node).has_meta("indoor"):
			continue
		var cx: Transform3D = (c as Node3D).global_transform
		for zn in dzones:
			var zc: Vector2 = zn["c"]
			if Vector2(cx.origin.x, cx.origin.z).distance_to(zc) > 12.0:
				continue
			var zx := Transform3D(Basis(Vector3.UP, float(zn["yaw"])), Vector3(zc.x, 0, zc.y))
			var zh: Vector2 = zn["half"]
			if _obb(cx, (c as VehicleBody3D).size, zx, Vector3(zh.x * 2.0, 1, zh.y * 2.0)):
				in_door.append("%s(%s) at %s door" % [c.name, c.kind, zn["building"]])
	check(in_door.is_empty(), "no outdoor car parked in front of a doorway (>= 4.5 m clear) %s" % str(in_door.slice(0, 8)))
	var tree_door: Array = []
	for tr in world.find_children("*", "Node3D", true, false):
		if str(tr.get_meta("kind", "")) != "tree":
			continue
		var tp: Vector3 = (tr as Node3D).global_position
		for zn in dzones:
			var zc2: Vector2 = zn["c"]
			if Vector2(tp.x, tp.z).distance_to(zc2) > 6.0:
				continue
			var lq: Vector3 = Transform3D(Basis(Vector3.UP, float(zn["yaw"])), Vector3(zc2.x, 0, zc2.y)).affine_inverse() * tp
			if absf(lq.x) < float(zn["half"].x) and absf(lq.z) < float(zn["half"].y):
				tree_door.append(String(tr.name))
	check(tree_door.is_empty(), "no tree trunk in a door clear zone %s" % str(tree_door.slice(0, 6)))
	var bad := 0
	var kinds := {}
	for c in cars:
		if not (c is VehicleBody3D) or c.get_script() != Vehicle:
			bad += 1
		else:
			kinds[str(c.kind)] = int(kinds.get(str(c.kind), 0)) + 1
	check(bad == 0, "every car is a VehicleBody3D with vehicle.gd")
	print("INFO  car kinds ", kinds)
	for k in ["police", "ambulance", "firetruck", "tractor", "truck", "delivery", "van", "sedan", "suv", "taxi"]:
		check(kinds.has(k), "car kind %s present" % k)
	var spawn := {}
	for c in cars:
		spawn[c] = (c as Node3D).global_transform
	var overlaps: Array = []
	for i in cars.size():
		var a: VehicleBody3D = cars[i]
		for j in range(i + 1, cars.size()):
			var b: VehicleBody3D = cars[j]
			if a.global_position.distance_to(b.global_position) > 14.0:
				continue
			if _obb(spawn[a], a.size, spawn[b], b.size):
				overlaps.append("%s/%s" % [a.name, b.name])
	check(overlaps.is_empty(), "no two car footprints overlap %s" % str(overlaps))
	var lawn: Array = []
	for c in cars:
		var o: Vector3 = (spawn[c] as Transform3D).origin
		var hit2 := space.intersect_ray(PhysicsRayQueryParameters3D.create(o + Vector3(0, 0.6, 0), o + Vector3(0, -2, 0), 1, [c.get_rid()]))
		var on_ground: bool = not hit2.is_empty()
		var col_name: String = str((hit2["collider"] as Node).name) if on_ground else ""
		var parent_name: String = str((hit2["collider"] as Node).get_parent().name) if on_ground else ""
		var paved: bool = parent_name in ["Parking", "Driveway", "Apron", "AmbulanceBay", "Forecourt", "Yard", "Alley", "StaffParking", "SideLane", "Lane", "LaneX", "CarPad"] or _on_road(Vector2(o.x, o.z)) \
			or (c as Node).has_meta("indoor")
		if not paved and not str(c.kind).begins_with("tractor"):
			lawn.append("%s:%s(%s/%s)" % [c.name, c.kind, parent_name, col_name])
	check(lawn.is_empty(), "every car stands on a road, lot, driveway or yard (tractors excepted) %s" % str(lawn))
	# parked cars were baked resting on the ground: the baked spot (VehicleSpawns marker) is 3-10 cm over the highest
	# ground under the car's footprint corners and centre (no corner in the ground, none hanging in the air)
	var car_gap: Array = []
	var vsp: Node = world.markers.get_node_or_null("VehicleSpawns") if world.markers != null else null
	if vsp == null:
		for nn in world.find_children("VehicleSpawns", "Node3D", true, false):
			vsp = nn
	var n_vs := 0
	for c in cars:
		if (c as Node).has_meta("indoor") or vsp == null:
			continue
		var mk: Node3D = vsp.get_node_or_null(String(c.name)) as Node3D
		if mk == null:
			continue
		n_vs += 1
		var mx := Transform3D(Basis(Vector3.UP, mk.rotation.y), mk.global_position)
		var gmax: float = world.get_height(mk.global_position.x, mk.global_position.z)
		for q in _corners(mx, Vector2((c as VehicleBody3D).size.x, (c as VehicleBody3D).size.z) * 0.5):
			gmax = maxf(gmax, world.get_height(q.x, q.y))
		var gap: float = mk.global_position.y - gmax
		if gap < 0.02 or gap > 0.12:
			car_gap.append("%s(%s gap %.2f)" % [c.name, c.kind, gap])
	check(car_gap.is_empty() and n_vs >= 50, "every outdoor car was parked resting on the ground (%d: 3-10 cm over its highest corner) %s" % [n_vs, str(car_gap.slice(0, 8))])
	await _frames(200)
	var tipped: Array = []
	for c in cars:
		var car2: VehicleBody3D = c
		var s: Transform3D = spawn[c]
		if car2.global_transform.basis.y.y < 0.95 or car2.global_position.distance_to(s.origin) > 0.8:
			tipped.append("%s(up %.2f, moved %.2f)" % [car2.name, car2.global_transform.basis.y.y, car2.global_position.distance_to(s.origin)])
	check(tipped.is_empty(), "every car settles upright where it was parked %s" % str(tipped))

	# ---- placed props: floating / clipping
	var terrain_rids: Array = []
	for ch in world.terrain.get_children():
		var tc: Node = ch.get_node_or_null("Collision")
		if tc is CollisionObject3D:
			terrain_rids.append((tc as CollisionObject3D).get_rid())
	var floating: Array = []
	var clipping: Array = []
	var checked := 0
	# Interior furniture from the interiors library (meta "piece") follows its own contract (tests/t_interiors2.gd):
	# only the piece wrappers are props (not their ModelRoot / shelf clutter), pieces standing ON another piece or
	# mounted on a wall (catalog "y": wall cabinets, mirrors, crosses) are off the floor by design, and a chair TUCKED
	# under its table/desk overlaps it deliberately. Everything else gets the same floating / clipping checks.
	var InteriorsLib = load("res://tools/worldgen2/interiors.gd")
	var lib_cat: Dictionary = InteriorsLib.CAT
	var lib_skipped := 0
	for n in nodes:
		if not (n is Node3D) or not n.has_meta("size") or n is VehicleBody3D:
			continue
		var lib_piece: bool = n.has_meta("piece")
		var nested := false
		var up: Node = n.get_parent()
		for _k in 3:
			if up == null:
				break
			if up.has_meta("piece"):
				nested = true
			up = up.get_parent()
		if nested:
			lib_skipped += 1
			continue
		var off_floor: bool = lib_piece and (n.has_meta("on") or (lib_cat.get(str(n.get_meta("piece")), {}) as Dictionary).has("y"))
		var nb: Node = n if n is CollisionObject3D else n.get_node_or_null("Body")
		var sz: Vector3 = n.get_meta("size")
		var gp: Vector3 = (n as Node3D).global_position
		checked += 1
		var excl: Array = []
		if nb is CollisionObject3D:
			excl.append((nb as CollisionObject3D).get_rid())
		var down := space.intersect_ray(PhysicsRayQueryParameters3D.create(gp + Vector3(0, 0.3, 0), gp + Vector3(0, -3.0, 0), 1, excl))
		if not off_floor and (down.is_empty() or gp.y - (down["position"] as Vector3).y > 0.25):
			# a pickup the interiors library put ON a piece (rack shelf, counter): the ray starts inside that piece's box
			var rq := PhysicsRayQueryParameters3D.create(gp + Vector3(0, 0.3, 0), gp + Vector3(0, -0.3, 0), 1, excl)
			rq.hit_from_inside = true
			var on_piece := space.intersect_ray(rq)
			if not on_piece.is_empty():
				var pc: Node = on_piece["collider"]
				if pc.has_meta("piece") or (pc.get_parent() != null and pc.get_parent().has_meta("piece")):
					down = {"position": gp}
		if not off_floor and (down.is_empty() or gp.y - (down["position"] as Vector3).y > 0.25):
			floating.append("%s(%s)" % [world.get_path_to(n), "none" if down.is_empty() else "%.2f" % (gp.y - (down["position"] as Vector3).y)])
		if lib_piece:
			# deliberate overlaps: the piece this one is tucked under / stands on, and pieces tucked under / standing on it
			for o in n.get_parent().get_children():
				if o == n:
					continue
				var pair: bool = str(n.get_meta("tucked", "")) == str(o.name) or str(n.get_meta("on", "")) == str(o.name) \
					or str(o.get_meta("tucked", "")) == str(n.name) or str(o.get_meta("on", "")) == str(n.name)
				if pair:
					var ob: Node = o if o is CollisionObject3D else o.get_node_or_null("Body")
					if ob is CollisionObject3D:
						excl.append((ob as CollisionObject3D).get_rid())
		var bshape: CollisionShape3D = nb.get_node_or_null("Shape") as CollisionShape3D if nb != null else null
		if bshape != null and bshape.shape is BoxShape3D and sz.x > 0.3 and sz.z > 0.3:
			var bs: Vector3 = (bshape.shape as BoxShape3D).size
			var box := BoxShape3D.new()
			box.size = Vector3(bs.x * 0.85, maxf(bs.y * 0.7, 0.1), bs.z * 0.85)
			var q := PhysicsShapeQueryParameters3D.new()
			q.shape = box
			q.collision_mask = 1
			var sx: Transform3D = bshape.global_transform.orthonormalized()
			q.transform = Transform3D(sx.basis, sx.origin + Vector3(0, 0.1 + (bs.y - box.size.y) * 0.0, 0))
			q.exclude = excl + terrain_rids
			var hits := space.intersect_shape(q, 4)
			for hh in hits:
				var col: Node = hh["collider"]
				if col is VehicleBody3D or col.is_in_group("loot_item"):
					continue
				clipping.append("%s<->%s" % [world.get_path_to(n), world.get_path_to(col)])
				break
	print("INFO  props checked: %d (+%d interior clutter nested in furniture)" % [checked, lib_skipped])
	check(floating.size() <= 2, "no floating props (%d) %s" % [floating.size(), str(floating.slice(0, 12))])
	check(clipping.size() <= 2, "no prop clips into walls / other props (%d) %s" % [clipping.size(), str(clipping.slice(0, 12))])
	# outdoor props / trees on the new terrain: base within 0.1 m of the ground under it (trees are sunk 0.1 m)
	var off_ground: Array = []
	var outdoor := 0
	for n in nodes:
		if not (n is Node3D) or not n.has_meta("size") or n is VehicleBody3D or n.has_meta("piece"):
			continue
		var inside := false
		var up2: Node = n.get_parent()
		while up2 != null and up2 != world:
			if up2.has_meta("rooms") or up2.has_meta("piece"):
				inside = true
				break
			up2 = up2.get_parent()
		if inside or str(world.get_path_to(n)).begins_with("Markers"):
			continue   # loot visuals / containers lie in buildings (their own checks)
		outdoor += 1
		var gp2: Vector3 = (n as Node3D).global_position
		var nb2: Node = n.get_node_or_null("Body")
		var ex2: Array = [(nb2 as CollisionObject3D).get_rid()] if nb2 is CollisionObject3D else []
		var dn2 := space.intersect_ray(PhysicsRayQueryParameters3D.create(gp2 + Vector3(0, 0.4, 0), gp2 + Vector3(0, -3.0, 0), 1, ex2))
		var gy: float = (dn2["position"] as Vector3).y if not dn2.is_empty() else world.get_height(gp2.x, gp2.z)
		var gap2: float = gp2.y - gy
		var is_tree: bool = str(n.get_meta("kind", "")) in ["tree", "bush"]
		if (is_tree and (gap2 < -0.2 or gap2 > 0.02)) or (not is_tree and absf(gap2) > 0.1):
			off_ground.append("%s(%.2f)" % [world.get_path_to(n), gap2])
	check(off_ground.size() <= 2, "outdoor props and trees sit on the terrain, no floating / buried (%d of %d) %s" % [off_ground.size(), outdoor, str(off_ground.slice(0, 10))])

	# ---- doors: walk in through every exterior door
	var blocked: Array = []
	var doors := 0
	var walker := CharacterBody3D.new()
	walker.floor_constant_speed = true
	var wcs := CollisionShape3D.new()
	var wcap := CapsuleShape3D.new()
	wcap.radius = 0.3
	wcap.height = 1.75
	wcs.shape = wcap
	walker.add_child(wcs)
	world.add_child(walker)
	# parked cars (garage bays) are driven out, not walked through: the door probe looks at the building, t_w2_driveout
	# checks that every indoor car can leave
	for c in get_nodes_in_group("vehicles"):
		walker.add_collision_exception_with(c)
	var buildings: Array = []
	for n in nodes:
		if n is Node3D and n.has_meta("entrances"):
			buildings.append(n)
	for bnode in buildings:
		var ok_any := false
		for e in bnode.get_meta("entrances"):
			doors += 1
			var a3: Vector3 = e[0]
			var b3: Vector3 = e[1]
			walker.global_position = a3 + Vector3(0, 0.95, 0)
			walker.velocity = Vector3.ZERO
			await physics_frame
			var dirv: Vector3 = (b3 - a3)
			dirv.y = 0
			dirv = dirv.normalized()
			for i in 70:
				walker.velocity = dirv * 3.0 + (Vector3.ZERO if walker.is_on_floor() else Vector3.DOWN * 4.0)
				walker.move_and_slide()
				await physics_frame
			var got: float = (walker.global_position - a3).dot(dirv)
			if got > 2.2:
				ok_any = true
			else:
				blocked.append("%s door at %s (%.1f m)" % [bnode.name, str(a3.snapped(Vector3.ONE * 0.1)), got])
		if not ok_any:
			blocked.append("%s: NO walkable door" % bnode.name)
	walker.queue_free()
	check(buildings.size() >= MIN_BUILDINGS, "enterable buildings (%d with %d doors)" % [buildings.size(), doors])
	var no_door: Array = blocked.filter(func(s): return str(s).contains("NO walkable"))
	check(no_door.is_empty(), "every enterable building has a walkable door %s" % str(no_door))
	check(blocked.size() <= int(doors * 0.03) + 1, "nearly every exterior door is walkable (%d blocked of %d) %s" % [blocked.size(), doors, str(blocked.slice(0, 8))])

	# ---- stairs: climb from floor 0 to floor 1 in the stairwells
	for bn in STAIR_BUILDINGS:
		var bld: Node3D = null
		for n in buildings:
			if String(n.name) == bn:
				bld = n
				break
		if bld == null:
			check(false, "stair building %s exists" % bn)
			continue
		var res: float = await _climb(bld)
		check(res > 2.8, "%s: walk up the stairs to the next floor (rose %.2f m)" % [bn, res])

	# ---- player spawns
	var spawns := get_nodes_in_group("player_spawn").filter(func(m): return world.is_ancestor_of(m))
	check(spawns.size() == 8, "8 player spawns (%d)" % spawns.size())
	var unsafe: Array = []
	for m in spawns:
		var mp: Vector3 = (m as Node3D).global_position
		var q2 := PhysicsShapeQueryParameters3D.new()
		var c2 := CapsuleShape3D.new()
		c2.radius = 0.4
		c2.height = 1.7
		q2.shape = c2
		q2.collision_mask = 1
		q2.transform = Transform3D(Basis.IDENTITY, mp + Vector3(0, 0.3, 0))
		var gnd := space.intersect_ray(PhysicsRayQueryParameters3D.create(mp, mp + Vector3(0, -3, 0), 1))
		if not space.intersect_shape(q2, 1).is_empty() or gnd.is_empty() or mp.y - (gnd["position"] as Vector3).y > 1.2:
			unsafe.append(str(m.name))
		for z in get_nodes_in_group("zombie_spawn"):
			if (z as Node3D).global_position.distance_to(mp) < 25.0:
				unsafe.append("%s near %s" % [m.name, z.name])
				break
	check(unsafe.is_empty(), "player spawns are clear, grounded and >= 25 m from zombie spawns %s" % str(unsafe))
	if p != null:
		# players start at their character's home (scripts/world/character_spawns.gd), not the old spawn park
		var ch: String = str(p.get("character")) if p.get("character") != null else "suburbs"
		var home: Vector3 = (load("res://scripts/world/character_spawns.gd")).point(world, ch, 0)
		check((p as Node3D).global_position.distance_to(home) < 30.0, "local player spawned at its character home (%s, %.1f m off)" % [ch, (p as Node3D).global_position.distance_to(home)])

	# ---- loot
	var containers := get_nodes_in_group("loot_container").filter(func(c): return world.is_ancestor_of(c))
	var items := get_nodes_in_group("loot_item").filter(func(c): return world.is_ancestor_of(c))
	check(containers.size() >= int(MIN_LOOT[0]), "loot containers (%d)" % containers.size())
	check(items.size() >= int(MIN_LOOT[1]), "ground loot items (%d)" % items.size())
	var ids := {}
	var dup := 0
	for c in containers + items:
		if ids.has(int(c.loot_id)):
			dup += 1
		ids[int(c.loot_id)] = true
	check(dup == 0 and world.loot_by_id.size() == ids.size(), "loot ids unique and all registered (%d, dup %d)" % [ids.size(), dup])
	var by_loc := {}
	var empty := 0
	for c in containers:
		if (c.contents as Array).is_empty():
			empty += 1
		var loc: String = str(c.get_meta("location", ""))
		for it in c.contents:
			var key := loc.get_slice("_", 0)
			by_loc[key + ":" + str(it["id"])] = true
	check(empty == 0, "every container has baked contents (%d empty)" % empty)
	var police_guns := false
	var hosp_med := false
	for k in by_loc:
		if str(k).begins_with("PoliceStation:") and (str(k).contains("weapon_") or str(k).contains("ammo_")):
			police_guns = true
		if str(k).begins_with("Hospital:") and str(k).contains("medkit"):
			hosp_med = true
	check(police_guns, "police station containers hold weapons / ammo")
	check(hosp_med, "hospital containers hold medkits")

	# ---- zombies spawn and close in
	if sp != null and p != null:
		var pp: Vector3 = (p as Node3D).global_position
		var zpos := pp + Vector3(14, 0, 0)
		zpos.y = world.get_height(zpos.x, zpos.z) + 0.2
		var zb = sp.spawn_zombie_at(zpos, false, 0)
		check(zb != null, "spawner spawns a zombie in world%d" % WID)
		if zb != null:
			await _frames(5)
			if zb.has_method("alert_to"):
				zb.alert_to(p)
			var d0: float = zb.global_position.distance_to(pp)
			await _frames(240)
			var d1: float = zb.global_position.distance_to((p as Node3D).global_position)
			check(d1 < d0 - 3.0, "zombie paths toward the player (%.1f -> %.1f m)" % [d0, d1])
		var rows: Array = sp.spawn_rows("ZOMBIE_SPAWNS") if sp.has_method("spawn_rows") else []
		check(rows.size() >= MIN_ZROWS, "zombie spawn markers spread over the map (%d)" % rows.size())
		var zones := {"city": 0, "suburb": 0, "farm": 0}
		for r in rows:
			zones[zone_of(float(r[0]), float(r[1]))] += 1
		check(int(zones["city"]) > 40 and int(zones["suburb"]) > 30 and int(zones["farm"]) > 20, "zombie spawns in city, suburbs and farmland %s" % str(zones))
	var zoff: Array = []
	for z in get_nodes_in_group("zombie_spawn"):
		if world.is_ancestor_of(z):
			var zp: Vector3 = (z as Node3D).global_position
			if absf(zp.y - world.get_height(zp.x, zp.z)) > 0.1:
				zoff.append(String(z.name))
	check(zoff.is_empty(), "zombie spawn markers lie on the terrain %s" % str(zoff.slice(0, 8)))

	# ---- interior lighting (no camera light in play: ceiling fixtures + Lights2 manager)
	var lm: Node = world.get_node_or_null("Lights2")
	check(lm != null and lm.has_method("update_for"), "world2 has the Lights2 light manager")
	var room_lights := get_nodes_in_group("w2_light").filter(func(l): return world.is_ancestor_of(l))
	var street_lights := get_nodes_in_group("w2_street_light").filter(func(l): return world.is_ancestor_of(l))
	check(room_lights.size() >= MIN_ROOM_LIGHTS, "ceiling lights baked in the buildings (%d OmniLight3D)" % room_lights.size())
	check(street_lights.size() >= 100, "street lamps have a light (%d SpotLight3D)" % street_lights.size())
	var unlit: Array = []
	var lit_rooms := 0
	for bnode in buildings:
		var lnode: Node = bnode.get_node_or_null("Lights")
		var names: Array = []
		if lnode != null:
			for l in lnode.get_children():
				names.append(String(l.name))
		for rm in bnode.get_meta("rooms", []):
			if str(rm["kind"]) in ["porch", "void"]:
				continue
			var pre := "L%d_%s_" % [int(rm["f"]), str(rm["name"]).replace(" ", "_")]
			var has := false
			for nm in names:
				if str(nm).begins_with(pre):
					has = true
					break
			if has:
				lit_rooms += 1
			else:
				unlit.append("%s/%s f%d" % [bnode.name, rm["name"], rm["f"]])
	check(unlit.is_empty(), "every room / corridor / stairwell has a ceiling light (%d lit) %s" % [lit_rooms, str(unlit.slice(0, 8))])
	if lm != null:
		# camera inside a windowless top-floor apartment corridor: its own lights come on, nothing from other storeys
		var apt: Node3D = null
		for bnode in buildings:
			if String(bnode.name) == "Apartments":
				apt = bnode
				break
		if apt != null:
			for rm in apt.get_meta("rooms"):
				if str(rm["name"]) == "corridor" and int(rm["f"]) == 3:
					var cp: Vector3 = apt.global_transform * ((rm["aabb"] as AABB).get_center() + Vector3(0, -0.2, 0))
					lm.update_for(cp)
					var on: Array = room_lights.filter(func(l): return (l as Node3D).visible)
					var foreign: Array = on.filter(func(l): return (l as Node).get_parent().get_parent() != apt or int(l.get_meta("f", -1)) != 3)
					check(on.size() >= 3 and on.size() <= 8 and foreign.is_empty(), "lights on near a camera in the top-floor apartment corridor: %d (own storey only, foreign %d)" % [on.size(), foreign.size()])
					var near_on := on.filter(func(l): return (l as Node3D).global_position.distance_to(cp) < 8.0)
					check(not near_on.is_empty(), "a ceiling light within 8 m of the corridor camera is on")
					break

	# ---- map UI
	var hud: Node = root.get_node_or_null("Hud")
	var map: Node = null
	if hud != null:
		for c in hud.get_children():
			if c.get_script() != null and str(c.get_script().resource_path).ends_with("map_ui.gd"):
				map = c
	check(map != null, "Hud owns a map_ui")
	if map != null:
		if map.has_method("bind"):
			map.bind(world, p)
		var d: Dictionary = map.data()
		check(is_equal_approx(float(d.get("half", 0)), 480.0), "map covers the 960 m world (half %.0f)" % float(d.get("half", 0)))
		check(int(d.get("roads", 0)) > 30, "map has the roads (%d)" % int(d.get("roads", 0)))
		check(int(d.get("locations", 0)) == world.locations.size(), "map lists every location (%d)" % int(d.get("locations", 0)))
		check(not d.has("dungeon"), "map shows no dungeon")
		var unstyled: Array = []
		for ty in types:
			if not MapUI.TYPE_STYLE.has(ty):
				unstyled.append(ty)
		check(unstyled.is_empty(), "every location type has a map style %s" % str(unstyled))
		var tex: ImageTexture = MapUI.make_height_texture(world, 64)
		check(tex != null and tex.get_width() == 64, "map texture builds from the world2 terrain")

	await extra_checks()
	print("RESULT  %s failures=%d" % [TEST_NAME, fails])
	quit(1 if fails > 0 else 0)


func _terrain_checks() -> void:
	var t2 = world.terrain
	var space := world.get_world_3d().direct_space_state
	# relief: non-trivial outside downtown, level downtown, mostly gentle slopes, no cliffs
	var hmin := INF
	var hmax := -INF
	var s1 := 0.0
	var s2 := 0.0
	var n := 0
	var steep := 0
	var slope_max := 0.0
	var total := 0
	# the creek channel (earthen banks, culvert headwalls) is checked on its own below
	var tc = load(TERRAIN_SCRIPT).new()
	var x := -WALL
	while x <= WALL:
		var z := -WALL
		while z <= WALL:
			var h: float = t2.height_at(x, z)
			hmin = minf(hmin, h)
			hmax = maxf(hmax, h)
			if outside_downtown(x, z):
				s1 += h
				s2 += h * h
				n += 1
			var sl: float = maxf(absf(t2.height_at(x + 2.0, z) - h), absf(t2.height_at(x, z + 2.0) - h)) / 2.0
			if tc.creek_closest(x, z).x > 7.5 and tc.creek_closest(x + 2.0, z + 2.0).x > 7.5:
				slope_max = maxf(slope_max, sl)
				total += 1
				if sl > 0.27:
					steep += 1
			z += 4.0
		x += 4.0
	# creek: a carved channel (bed >= 0.7 m under the bank tops 4.5 m out), water surface over the bed, culverts
	var ch_n := 0
	var ch_bad: Array = []
	var sc := 10.0
	while sc < tc.creek_len - 10.0:
		var cp: Vector2 = tc.creek_point(sc)
		if maxf(absf(cp.x), absf(cp.y)) < WALL - 6.0:
			var cd: Vector2 = tc.creek_dir(sc)
			var sd := Vector2(-cd.y, cd.x)
			var hb: float = t2.height_at(cp.x, cp.y)
			var hl: float = t2.height_at(cp.x + sd.x * 4.5, cp.y + sd.y * 4.5)
			var hr: float = t2.height_at(cp.x - sd.x * 4.5, cp.y - sd.y * 4.5)
			var road := false
			for cvn in world.find_children("Culvert_*", "Node3D", true, false):
				var cm: MeshInstance3D = cvn.get_node_or_null("Mesh")
				if cm != null:
					var ab: AABB = cm.global_transform * cm.get_aabb()
					if ab.grow(3.0).has_point(Vector3(cp.x, ab.get_center().y, cp.y)):
						road = true
			if not road and tc.creek_closest(cp.x, cp.y).x < 1.0:
				var near_road: bool = false
				var wq := PhysicsRayQueryParameters3D.create(Vector3(cp.x, hb + 30.0, cp.y), Vector3(cp.x, hb - 1.0, cp.y), 1)
				var hit := space.intersect_ray(wq)
				if not hit.is_empty() and (hit["position"] as Vector3).y > hb + 0.5:
					near_road = true   # under the road fill / culvert
				if not near_road:
					ch_n += 1
					if minf(hl, hr) - hb < 0.7:
						ch_bad.append("(%.0f, %.0f) bank %.2f" % [cp.x, cp.y, minf(hl, hr) - hb])
		sc += 6.0
	var creek_node: Node = world.find_child("Creek", true, false)
	var water: MeshInstance3D = creek_node.get_node_or_null("Water") if creek_node != null else null
	var n_culv: int = world.find_children("Culvert_*", "Node3D", true, false).size()
	check(ch_n > 40 and ch_bad.size() <= 2 and water != null and water.mesh != null and n_culv == N_CULVERTS,
		"creek runs in a carved channel with banks (%d stations, %d shallow %s), water surface, %d culverts" % [ch_n, ch_bad.size(), str(ch_bad.slice(0, 4)), n_culv])
	# culverts (tester run 8: a box standing alone in the lawn): every culvert is a barrel UNDER a road with the creek
	# running through it - its axis crosses a road centreline, both headwalls within 12 m of it (in the embankment),
	# the road stands >= 1.5 m over the bed there, the creek line passes through, open channel in front of each
	# face, and the barrel is open end to end (a ray along it at mid height hits nothing); and every place where a
	# road crosses the creek has a culvert
	var cv_bad: Array = []
	var cv_nodes: Array = world.find_children("Culvert_*", "Node3D", true, false)
	for cvn in cv_nodes:
		var ax: Array = cvn.get_meta("axis", [])
		var fc: Array = cvn.get_meta("faces", [])
		if ax.size() != 2 or fc.size() != 2:
			cv_bad.append("%s: no axis / faces meta" % cvn.name)
			continue
		var c0: Vector2 = ax[0]
		var dd: Vector2 = ax[1]
		var e0: Vector2 = c0 - dd * float(fc[0])
		var e1: Vector2 = c0 + dd * float(fc[1])
		var bed0: float = tc.bed_h(tc.creek_closest(c0.x, c0.y).y)
		if t2.road_distance(c0.x, c0.y) > 2.0:
			cv_bad.append("%s: axis not under a road (%.1f m off)" % [cvn.name, t2.road_distance(c0.x, c0.y)])
		if float(fc[0]) > 12.0 or float(fc[1]) > 12.0:
			cv_bad.append("%s: headwall %.1f / %.1f m from the road centre" % [cvn.name, float(fc[0]), float(fc[1])])
		if t2.height_at(c0.x, c0.y) - bed0 < 1.5:
			cv_bad.append("%s: road only %.2f m over the bed" % [cvn.name, t2.height_at(c0.x, c0.y) - bed0])
		if tc.creek_closest(c0.x, c0.y).x > 1.0 or tc.creek_closest(e0.x, e0.y).x > 1.0 or tc.creek_closest(e1.x, e1.y).x > 1.0:
			cv_bad.append("%s: the creek does not run through it" % cvn.name)
		for k in 2:
			var e: Vector2 = e0 if k == 0 else e1
			var o: Vector2 = e + dd * (3.0 if k == 1 else -3.0)
			if t2.height_at(o.x, o.y) > bed0 + 0.6:
				cv_bad.append("%s: no open channel in front of face %d (ground %.2f over the bed)" % [cvn.name, k, t2.height_at(o.x, o.y) - bed0])
		var ya: float = tc.bed_h(tc.creek_closest(e0.x, e0.y).y) + 0.6
		var yb2: float = tc.bed_h(tc.creek_closest(e1.x, e1.y).y) + 0.6
		var a3 := Vector3(e0.x - dd.x * 2.0, ya, e0.y - dd.y * 2.0)
		var b3 := Vector3(e1.x + dd.x * 2.0, yb2, e1.y + dd.y * 2.0)
		var hit2 := space.intersect_ray(PhysicsRayQueryParameters3D.create(a3, b3, 1))
		if not hit2.is_empty():
			cv_bad.append("%s: barrel blocked at %s (%s)" % [cvn.name, (hit2["position"] as Vector3).snapped(Vector3.ONE * 0.1), hit2["collider"].name])
	var crossings := 0
	var cpts: PackedVector2Array = tc.creek_pts()
	for i in range(t2.road_a.size()):
		for k in cpts.size() - 1:
			var hit3 = Geometry2D.segment_intersects_segment(cpts[k], cpts[k + 1], t2.road_a[i], t2.road_b[i])
			if hit3 == null or maxf(absf(hit3.x), absf(hit3.y)) > WALL:
				continue
			crossings += 1
			var near := false
			for cvn2 in cv_nodes:
				var ax2: Array = cvn2.get_meta("axis", [])
				if ax2.size() == 2 and (ax2[0] as Vector2).distance_to(hit3) < 3.0:
					near = true
			if not near:
				cv_bad.append("road crossing at %s has no culvert" % hit3)
	check(cv_bad.is_empty() and cv_nodes.size() == crossings and crossings > 0,
		"every culvert runs under a road with the creek through it, open end to end; every creek-road crossing has one (%d culverts, %d crossings) %s" % [cv_nodes.size(), crossings, str(cv_bad.slice(0, 4))])
	var mean: float = s1 / n
	var sd: float = sqrt(maxf(s2 / n - mean * mean, 0.0))
	print("INFO  terrain: range %.2f .. %.2f m, std dev outside downtown %.2f m, steepest %.0f %%, %.1f %% of samples over 15 deg" % [hmin, hmax, sd, slope_max * 100.0, 100.0 * steep / total])
	check(sd > 1.0, "terrain has real relief outside downtown (std dev %.2f m > 1)" % sd)
	check(hmax - hmin > 4.0 and hmax - hmin < 20.0, "terrain height range %.2f m (4..20: hills, no mountains)" % (hmax - hmin))
	# (< 5 %: the country roads' cut / fill banks are planar 1:2 earthworks since polish2, about 0.4 % of the map)
	check(float(steep) / float(total) < 0.05 and slope_max < 0.6, "slopes mostly under 15 deg (%.1f %% steeper), no cliffs (steepest %.0f %%)" % [100.0 * steep / total, slope_max * 100.0])
	var dt_level := true
	for i in 60:
		var q := downtown_point()
		if absf(t2.height_at(q.x, q.y)) > 0.001:
			dt_level = false
	check(dt_level, "downtown is level (h = 0)")
	# roads: smooth longitudinal profile, no bumps, no crossfall, along every centreline
	var gmax := 0.0
	var bump := 0.0
	var cross := 0.0
	var gat := Vector2.ZERO
	var bat := Vector2.ZERO
	var samples := 0
	for r in world.markers.get_meta("roads", []):
		var a := Vector2(float(r[0]), float(r[1]))
		var b := Vector2(float(r[2]), float(r[3]))
		var length: float = a.distance_to(b)
		if length < 2.0:
			continue
		var dir: Vector2 = (b - a) / length
		var side := Vector2(-dir.y, dir.x)
		var s := 1.0
		while s < length - 1.0:
			var c: Vector2 = a + dir * s
			if maxf(absf(c.x), absf(c.y)) < WALL - 1.0:
				var hm: float = t2.height_at(c.x - dir.x, c.y - dir.y)
				var h0: float = t2.height_at(c.x, c.y)
				var hp: float = t2.height_at(c.x + dir.x, c.y + dir.y)
				var g: float = absf(hp - hm) / 2.0
				if g > gmax:
					gmax = g
					gat = c
				var bm: float = absf(h0 - (hm + hp) * 0.5)
				if bm > bump:
					bump = bm
					bat = c
				cross = maxf(cross, absf(t2.height_at(c.x + side.x * 2.4, c.y + side.y * 2.4) - t2.height_at(c.x - side.x * 2.4, c.y - side.y * 2.4)) / 4.8)
				samples += 1
			s += 1.0
	print("INFO  roads: %d centreline samples, max grade %.1f %% at %s, max bump %.3f m at %s, max crossfall %.2f %%" % [samples, gmax * 100.0, gat, bump, bat, cross * 100.0])
	check(gmax < 0.07, "road grades <= 7 %% everywhere (max %.1f %% at %s)" % [gmax * 100.0, gat])
	check(bump < 0.05, "roads have no bumps (max deviation over 2 m %.3f m < 0.05)" % bump)
	check(cross < 0.01, "roads are level across (max crossfall %.2f %%)" % (cross * 100.0))
	# road surfaces and sidewalks lie on the graded ground: no terrain above them, no floating
	var road_bad: Array = []
	var road_verts := 0
	for rn in world.find_children("*", "Node3D", true, false):
		var nm := String(rn.name)
		if not (nm.begins_with("Road_") or nm == "FarmRoad" or nm.begins_with("CulDeSac_") or nm.begins_with("Junction_")):
			continue
		var mi: MeshInstance3D = rn.get_node_or_null("Surface") as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var xf: Transform3D = mi.global_transform
		for si in mi.mesh.get_surface_count():
			for v in (mi.mesh.surface_get_arrays(si)[Mesh.ARRAY_VERTEX] as PackedVector3Array):
				var wv: Vector3 = xf * v
				var dy: float = wv.y - t2.height_at(wv.x, wv.z)
				road_verts += 1
				if dy < 0.015 or dy > (0.04 if not nm.begins_with("Junction_") else 0.045):
					road_bad.append("%s %s dy %.3f" % [nm, wv.snapped(Vector3.ONE * 0.1), dy])
	check(road_bad.is_empty() and road_verts > 5000, "road surfaces lie 2.5 cm over the graded ground, no terrain above them (%d vertices) %s" % [road_verts, str(road_bad.slice(0, 5))])
	var sw_bad: Array = []
	var sw_n := 0
	for sn in world.find_children("Sub_*", "Node3D", true, false):
		var col: Node = sn.get_node_or_null("Collision")
		var smi: MeshInstance3D = sn.get_node_or_null("Surface") as MeshInstance3D
		if col == null or smi == null or smi.mesh == null:
			continue
		var bb: AABB = smi.global_transform * smi.mesh.get_aabb()
		for k in 6:
			var px: float = lerpf(bb.position.x + 0.4, bb.end.x - 0.4, (float(k) + 0.5) / 6.0)
			var pz: float = lerpf(bb.position.z + 0.4, bb.end.z - 0.4, (float(k) + 0.5) / 6.0)
			var gh: float = t2.height_at(px, pz)
			var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(px, gh + 2.0, pz), Vector3(px, gh - 1.0, pz), 1))
			sw_n += 1
			# a driveway crossing the sidewalk to the kerb (its slab top 3 cm over the ground) is walkable too
			var on_drive: bool = not hit.is_empty() and str((hit["collider"] as Node).get_parent().name) == "Driveway" and absf((hit["position"] as Vector3).y - gh - 0.03) <= 0.02
			if hit.is_empty() or (hit["collider"] != col and not on_drive) or (not on_drive and absf((hit["position"] as Vector3).y - gh - 0.06) > 0.03):
				sw_bad.append("%s (%.1f, %.1f) %s" % [sn.name, px, pz, "none" if hit.is_empty() else "%s dy %.3f" % [str((hit["collider"] as Node).get_parent().name), (hit["position"] as Vector3).y - gh]])
	# sidewalk layout: exactly one strip per street side, no overlaps / stacked strips / walks alongside, nothing
	# on a carriageway, kerbs on the road edge, no gaps (rules: tools/worldgen2/w2_sidewalks.gd)
	var swroot: Node = world.find_child("Sidewalks", true, false)
	var sw_entries: Array = []
	if swroot != null:
		for swn in swroot.get_children():
			for rec in swn.get_meta("sidewalk", []):
				sw_entries.append({"name": String(swn.name), "rect": rec[0], "road": rec[1]})
	var sw_walks: Array = []
	if swroot != null:
		for wk in swroot.get_meta("walks", []):
			sw_walks.append({"name": wk[0], "rect": wk[1]})
	var lay: Dictionary = swroot.get_meta("layout", {}) if swroot != null else {}
	var swres: Dictionary = sidewalk_analyze(sw_entries, swroot.get_meta("streets", []) if swroot != null else [], float(lay.get("ring", -1.0)), sw_walks)
	print(SidewalkCheck.report(swres, 5))
	check(sw_entries.size() > 100 and SidewalkCheck.clean(swres), "sidewalks: one continuous strip per street side, no overlaps / stacked strips / parallel walks, none on a carriageway, kerbs on the road edge, no gaps (%d strips, %d street sides)" % [sw_entries.size(), int(swres["sides"])])
	check(sw_bad.size() <= maxi(2, sw_n / 300) and sw_n > 300, "suburban sidewalks follow their street: walkable top 6 cm over the ground, no terrain through them (%d probes) %s" % [sw_n, str(sw_bad.slice(0, 5))])
	# every building on a level pad; ground at its doors meets the threshold
	var pads_bad: Array = []
	var doors_bad: Array = []
	var n_b := 0
	var n_d := 0
	var n_level := 0
	var not_level: Array = []
	for bnode in world.find_children("*", "Node3D", true, false):
		if not bnode.has_meta("footprint") or not bnode.has_meta("pad_h"):
			continue
		n_b += 1
		var ph: float = float(bnode.get_meta("pad_h"))
		var fp: Vector2 = bnode.get_meta("footprint")
		var bx: Transform3D = (bnode as Node3D).global_transform
		# under the footprint: level (soil never pokes through the 6 cm floor slab); round the walls: no soil above the
		# floor, and never lower than the 1 m foundation band (plinth) reaches
		var worst := 0.0
		var bad_k := ""
		for k in 25:
			var lq0 := Vector3((float(k % 5) / 4.0 * 2.0 - 1.0) * (fp.x * 0.5 - 0.3), 0, (float(k / 5) / 4.0 * 2.0 - 1.0) * (fp.y * 0.5 - 0.3))
			var wq0: Vector3 = bx * lq0
			var dh0: float = t2.height_at(wq0.x, wq0.z) - ph
			if dh0 > 0.06:
				worst = maxf(worst, dh0)
				bad_k = "soil through the floor"
		for k in 16:
			var side_k: int = k % 4
			var tt: float = (float(k / 4) + 0.5) / 4.0 * 2.0 - 1.0
			var lq: Vector3
			match side_k:
				0: lq = Vector3(tt * fp.x * 0.5, 0, fp.y * 0.5 + 0.35)
				1: lq = Vector3(tt * fp.x * 0.5, 0, -fp.y * 0.5 - 0.35)
				2: lq = Vector3(fp.x * 0.5 + 0.35, 0, tt * fp.y * 0.5)
				_: lq = Vector3(-fp.x * 0.5 - 0.35, 0, tt * fp.y * 0.5)
			var wq: Vector3 = bx * lq
			var dh: float = t2.height_at(wq.x, wq.z) - ph
			if dh > 0.08 or (dh < -0.9 and ph > 0.001):
				worst = maxf(worst, absf(dh))
				bad_k = "soil above the floor" if dh > 0 else "below the foundation"
		var ring_ok := true
		for k in 16:
			var tt2: float = (float(k / 4) + 0.5) / 4.0 * 2.0 - 1.0
			var lq2: Vector3 = [Vector3(tt2 * fp.x * 0.5, 0, fp.y * 0.5 + 0.35), Vector3(tt2 * fp.x * 0.5, 0, -fp.y * 0.5 - 0.35),
				Vector3(fp.x * 0.5 + 0.35, 0, tt2 * fp.y * 0.5), Vector3(-fp.x * 0.5 - 0.35, 0, tt2 * fp.y * 0.5)][k % 4]
			var wq2: Vector3 = bx * lq2
			if absf(t2.height_at(wq2.x, wq2.z) - ph) > 0.03:
				ring_ok = false
		if ring_ok:
			n_level += 1
		else:
			not_level.append("%s/%s" % [bnode.get_parent().name, bnode.name])
		if bad_k != "":
			pads_bad.append("%s/%s (%s %.2f)" % [bnode.get_parent().name, bnode.name, bad_k, worst])
		var has_steps: bool = bnode.get_node_or_null("Steps") != null
		for e in bnode.get_meta("entrances", []):
			var op: Vector3 = e[0]
			if op.y - bx.origin.y > 0.5:
				continue   # upper-floor door
			n_d += 1
			var gap: float = op.y - t2.height_at(op.x, op.z)
			if gap < -0.02 or gap > (0.9 if has_steps else 0.25):
				doors_bad.append("%s/%s %.2f" % [bnode.get_parent().name, bnode.name, gap])
	check(pads_bad.is_empty() and n_b >= int(MIN_PADS[0]), "every building stands on a level pad: no soil through its floor or above it at the walls, foundation band covers any fall (%d buildings) %s" % [n_b, str(pads_bad.slice(0, 6))])
	print("INFO  buildings with the ground level (3 cm) all round 0.35 m from the walls: %d of %d" % [n_level, n_b])
	# the rest are garages / houses with one side banked down within a metre or two (a lower neighbour's driveway):
	# the foundation band shows there, which the pad check above bounds (never more than 0.9 m of fall)
	# (terrain3: the suburbs got real relief - lots step with the streets - so more garages have one side banked)
	check(n_level >= int(n_b * 0.68), "most buildings stand on fully level ground (%d of %d; one side banked down: %s)" % [n_level, n_b, str(not_level)])
	check(doors_bad.is_empty() and n_d >= int(MIN_PADS[1]), "every ground-floor door opens onto the ground (threshold 0..0.25 m above it, or steps down, %d doors) %s" % [n_d, str(doors_bad.slice(0, 6))])
	# player spawns on the ground
	var sp_bad: Array = []
	for m in get_nodes_in_group("player_spawn"):
		if world.is_ancestor_of(m):
			var mp: Vector3 = (m as Node3D).global_position
			if absf(mp.y - t2.height_at(mp.x, mp.z) - 0.8) > 0.05:
				sp_bad.append(String(m.name))
	check(sp_bad.is_empty(), "player spawns 0.8 m over the terrain %s" % str(sp_bad))
	await physics_frame


func _on_road(p: Vector2) -> bool:
	var t = world.terrain
	return t.road_distance(p.x, p.y) < 6.5


static func _obb(xa: Transform3D, sa: Vector3, xb: Transform3D, sb: Vector3) -> bool:
	var ca := _corners(xa, Vector2(sa.x, sa.z) * 0.5)
	var cb := _corners(xb, Vector2(sb.x, sb.z) * 0.5)
	for poly in [ca, cb]:
		for i in 4:
			var e: Vector2 = poly[(i + 1) % 4] - poly[i]
			var n := Vector2(-e.y, e.x)
			var amin := INF
			var amax := -INF
			var bmin := INF
			var bmax := -INF
			for q in ca:
				amin = minf(amin, n.dot(q))
				amax = maxf(amax, n.dot(q))
			for q in cb:
				bmin = minf(bmin, n.dot(q))
				bmax = maxf(bmax, n.dot(q))
			if amax <= bmin or bmax <= amin:
				return false
	return true


static func _corners(xf: Transform3D, half: Vector2) -> Array:
	var out: Array = []
	for s in [Vector2(1, 1), Vector2(-1, 1), Vector2(-1, -1), Vector2(1, -1)]:
		var q: Vector3 = xf * Vector3(half.x * s.x, 0.0, half.y * s.y)
		out.append(Vector2(q.x, q.z))
	return out


## Walks a capsule up the first stairwell of `bld` (rooms meta: the stairwell room) along the scissor stair path:
## strip -> flight 1 (-x half, canonical) -> landing -> flight 2 (+x half) -> next floor strip. Returns metres risen.
func _climb(bld: Node3D) -> float:
	var stair: Dictionary = {}
	for r in bld.get_meta("rooms", []):
		if str(r["kind"]) == "stairwell" and int(r["f"]) == 0:
			stair = r
			break
	if stair.is_empty():
		return 0.0
	# the stair transform: building-local canonical frame. Read it back from the spec convention: entry strip toward
	# the corridor; we reconstruct from the room AABB and its doors (door = entry side).
	var aabb: AABB = stair["aabb"]
	var doors: Array = stair["doors"]
	if doors.is_empty():
		return 0.0
	var c := aabb.get_center()
	var door: Vector3 = doors[0]
	var fwd := Vector3(c.x - door.x, 0, c.z - door.z)
	if absf(fwd.x) > absf(fwd.z):
		fwd = Vector3(signf(fwd.x), 0, 0)
	else:
		fwd = Vector3(0, 0, signf(fwd.z))
	var side := Vector3(-fwd.z, 0, fwd.x)   # canonical +x? try both halves
	var best := 0.0
	for sgn in [1.0, -1.0]:
		var walker := CharacterBody3D.new()
		walker.floor_constant_speed = true
		var wcs := CollisionShape3D.new()
		var wcap := CapsuleShape3D.new()
		wcap.radius = 0.28
		wcap.height = 1.7
		wcs.shape = wcap
		walker.add_child(wcs)
		world.add_child(walker)
		var half_len: float = 3.6
		var y0: float = aabb.position.y
		var x0 := bld.transform
		var pts: Array = []
		var s2: Vector3 = side * sgn
		pts.append(c - fwd * (half_len - 0.8) - s2 * 0.75)    # entry strip, flight-1 half
		pts.append(c + fwd * (half_len - 0.8) - s2 * 0.75)    # top of flight 1 (landing)
		pts.append(c + fwd * (half_len - 0.8) + s2 * 0.75)    # across the landing
		pts.append(c - fwd * (half_len - 0.5) + s2 * 0.75)    # top of flight 2 (next floor strip)
		walker.global_position = x0 * Vector3(pts[0].x, y0 + 0.95, pts[0].z)
		await physics_frame
		for k in range(1, pts.size()):
			var target: Vector3 = x0 * Vector3(pts[k].x, 0, pts[k].z)
			for i in 160:
				var dv: Vector3 = target - walker.global_position
				dv.y = 0
				if dv.length() < 0.25:
					break
				walker.velocity = dv.normalized() * 2.5 + (Vector3.ZERO if walker.is_on_floor() else Vector3.DOWN * 4.0)
				walker.move_and_slide()
				await physics_frame
		best = maxf(best, walker.global_position.y - (y0 + 0.95))
		walker.queue_free()
		if best > 2.8:
			break
	return best

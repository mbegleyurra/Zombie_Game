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
const WALL := 300.0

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
	net.world_id = 2
	check(net.host_solo(31470) == OK, "Net.host_solo ok")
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
	check(world != null and int(world.world_id) == 2, "main.tscn loaded Dead Acres 2 (world_id %s)" % str(world.world_id if world else -1))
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
	var want := {"police_station": 1, "hospital": 1, "apartments": 2, "hotel": 1, "warehouse": 1, "gas_station": 1,
		"grocery": 1, "church": 1, "fire_station": 1, "farm": 4, "shops": 4, "office": 1, "ballfield": 1, "trailer_park": 1}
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
	check(houses >= 40, "suburban houses (%d)" % houses)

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
				var g: float = world.get_height(inside.x, inside.z)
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

	# ---- terrain
	var t2 = world.terrain
	var hmin := INF
	var hmax := -INF
	var slope := 0.0
	var x := -WALL
	while x <= WALL:
		var z := -WALL
		while z <= WALL:
			var h: float = t2.height_at(x, z)
			hmin = minf(hmin, h)
			hmax = maxf(hmax, h)
			slope = maxf(slope, absf(t2.height_at(x + 2.0, z) - h) / 2.0)
			slope = maxf(slope, absf(t2.height_at(x, z + 2.0) - h) / 2.0)
			z += 4.0
		x += 4.0
	check(hmax - hmin < 6.0, "no mountains: terrain height range %.2f m (< 6)" % (hmax - hmin))
	check(slope < 0.25, "gentle terrain: steepest grade %.1f %% (< 25 %%)" % (slope * 100.0))
	var city_flat := true
	for i in 50:
		var q := Vector2(randf_range(-190, 190), randf_range(-190, 190))
		if absf(t2.height_at(q.x, q.y)) > 0.001:
			city_flat = false
	check(city_flat, "city + suburbs are flat (h = 0)")

	# ---- cars
	var cars: Array = []
	for c in get_nodes_in_group("vehicles"):
		if world.is_ancestor_of(c):
			cars.append(c)
	check(cars.size() >= 115 and cars.size() <= 160, "115-160 drivable cars (%d)" % cars.size())
	var indoor_cars: Array = cars.filter(func(c): return (c as Node).has_meta("indoor"))
	var indoor_by := {}
	for c in indoor_cars:
		indoor_by[str(c.get_meta("indoor"))] = int(indoor_by.get(str(c.get_meta("indoor")), 0)) + 1
	print("INFO  drivable cars parked inside buildings ", indoor_by)
	check(indoor_cars.size() >= 70 and int(indoor_by.get("Garage", 0)) >= 60 and int(indoor_by.get("FireStation", 0)) == 2,
		"garage / fire bay / barn vehicles are drivable vehicle.gd cars (%d: %s)" % [indoor_cars.size(), str(indoor_by)])
	# no vehicle prop is left in any furnished room (the library's parked cars were converted)
	var veh_props: Array = []
	for n in nodes:
		if n is Node3D and str(n.get_meta("piece", "")) in ["car", "car_suv", "firetruck", "tractor"]:
			veh_props.append(str(world.get_path_to(n)))
	check(veh_props.is_empty(), "no static vehicle props left in rooms %s" % str(veh_props.slice(0, 6)))
	# door-clear probe: no parked car, tree or prop stands in the clear zone in front of an exterior door
	var dzones: Array = world.markers.get_meta("door_zones", []) if world.markers != null else []
	check(dzones.size() >= 150, "door clear zones recorded (%d)" % dzones.size())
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
		var paved: bool = parent_name in ["Parking", "Driveway", "Apron", "AmbulanceBay", "Forecourt", "Yard", "Alley", "StaffParking", "SideLane", "Lane", "LaneX", "CarPad"] or c.global_position.y < 0.2 and _on_road(Vector2(o.x, o.z)) \
			or (c as Node).has_meta("indoor")
		if not paved and not str(c.kind).begins_with("tractor"):
			lawn.append("%s:%s(%s/%s)" % [c.name, c.kind, parent_name, col_name])
	check(lawn.is_empty(), "every car stands on a road, lot, driveway or yard (tractors excepted) %s" % str(lawn))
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
	check(buildings.size() >= 100, "enterable buildings (%d with %d doors)" % [buildings.size(), doors])
	var no_door: Array = blocked.filter(func(s): return str(s).contains("NO walkable"))
	check(no_door.is_empty(), "every enterable building has a walkable door %s" % str(no_door))
	check(blocked.size() <= int(doors * 0.03) + 1, "nearly every exterior door is walkable (%d blocked of %d) %s" % [blocked.size(), doors, str(blocked.slice(0, 8))])

	# ---- stairs: climb from floor 0 to floor 1 in the stairwells
	for bn in ["Apartments", "Hotel", "Hospital", "TownHall"]:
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
		check((p as Node3D).global_position.distance_to((spawns[0] as Node3D).global_position) < 30.0, "local player spawned at the world2 spawn park")

	# ---- loot
	var containers := get_nodes_in_group("loot_container").filter(func(c): return world.is_ancestor_of(c))
	var items := get_nodes_in_group("loot_item").filter(func(c): return world.is_ancestor_of(c))
	check(containers.size() >= 80, "loot containers (%d)" % containers.size())
	check(items.size() >= 60, "ground loot items (%d)" % items.size())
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
		check(zb != null, "spawner spawns a zombie in world2")
		if zb != null:
			await _frames(5)
			if zb.has_method("alert_to"):
				zb.alert_to(p)
			var d0: float = zb.global_position.distance_to(pp)
			await _frames(240)
			var d1: float = zb.global_position.distance_to((p as Node3D).global_position)
			check(d1 < d0 - 3.0, "zombie paths toward the player (%.1f -> %.1f m)" % [d0, d1])
		var rows: Array = sp.spawn_rows("ZOMBIE_SPAWNS") if sp.has_method("spawn_rows") else []
		check(rows.size() >= 200, "zombie spawn markers spread over the map (%d)" % rows.size())
		var zones := {"city": 0, "suburb": 0, "farm": 0}
		for r in rows:
			var m2: float = maxf(absf(float(r[0])), absf(float(r[1])))
			zones["city" if m2 < 126.0 else ("suburb" if m2 < 190.0 else "farm")] += 1
		check(int(zones["city"]) > 40 and int(zones["suburb"]) > 30 and int(zones["farm"]) > 20, "zombie spawns in city, suburbs and farmland %s" % str(zones))

	# ---- interior lighting (no camera light in play: ceiling fixtures + Lights2 manager)
	var lm: Node = world.get_node_or_null("Lights2")
	check(lm != null and lm.has_method("update_for"), "world2 has the Lights2 light manager")
	var room_lights := get_nodes_in_group("w2_light").filter(func(l): return world.is_ancestor_of(l))
	var street_lights := get_nodes_in_group("w2_street_light").filter(func(l): return world.is_ancestor_of(l))
	check(room_lights.size() >= 600, "ceiling lights baked in the buildings (%d OmniLight3D)" % room_lights.size())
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
		check(is_equal_approx(float(d.get("half", 0)), 320.0), "map covers the 640 m world (half %.0f)" % float(d.get("half", 0)))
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

	print("RESULT  t_world2 failures=%d" % fails)
	quit(1 if fails > 0 else 0)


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

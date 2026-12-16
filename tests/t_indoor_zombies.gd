extends SceneTree
## Indoor zombie population on Dead Acres 3 (headless):
##   godot --headless --path . --script res://tests/t_indoor_zombies.gd
## Most of the start population stands inside ground-floor rooms, dressed for the place (cops in the police station,
## chefs in restaurant kitchens, overalls on farms), each with a way out through the doors; a gunshot outside draws
## indoor zombies out of their buildings toward it.

const PORT := 31481
var fails := 0


func check(c: bool, msg: String) -> void:
	if c:
		print("PASS  ", msg)
	else:
		fails += 1
		print("FAIL  ", msg)


func info(msg: String) -> void:
	print("INFO  ", msg)


func _initialize() -> void:
	_run.call_deferred()


func _frames(n: int) -> void:
	for _i in n:
		await physics_frame


func _run() -> void:
	await physics_frame
	var net: Node = root.get_node("Net")
	net.world_id = 3
	check(net.host_solo(PORT) == OK, "Net.host_solo ok")
	var main = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	current_scene = main
	await _frames(60)
	var sp: ZombieSpawner = get_first_node_in_group("spawner")
	var zs: Array = []
	for z in get_nodes_in_group("zombies"):
		if z is Zombie and z.state_id != Zombie.State.DEAD:
			zs.append(z)
	var total := zs.size()
	var indoor: Array = zs.filter(func(z): return (z as Zombie).exit_path.size() > 0)
	info("population %d, indoors %d (spawner says %d)" % [total, indoor.size(), sp.indoor_count])
	check(total >= 380, "world 3 is populated (%d zombies)" % total)
	check(float(indoor.size()) >= 0.65 * total, "most zombies start indoors (%d of %d)" % [indoor.size(), total])
	# every indoor zombie stands inside its building and its room, on the floor
	var in_room := 0
	for z in indoor:
		var zz := z as Zombie
		if zz.in_home_building(zz.global_position) and zz.indoor_room.grow(0.3).has_point(zz.global_position + Vector3.UP * 0.5):
			in_room += 1
		else:
			info("out of room: %s at %s room %s fp-in %s exit %s state %d" % [zz.model_name(), str(zz.global_position), str(zz.indoor_room), str(zz.in_home_building(zz.global_position)), str(zz.exit_path), zz.state_id])
	check(in_room == indoor.size(), "every indoor zombie starts inside its room (%d of %d)" % [in_room, indoor.size()])
	# themes: what is worn where
	var blds: Array = sp._buildings(main.get("world") if main.get("world") != null else main)
	var by_lt := {}
	for z in indoor:
		var zz := z as Zombie
		var lt := ""
		for b in blds:
			var l: Vector3 = (b as Node3D).global_transform.affine_inverse() * zz.global_position
			for r in b.get_meta("rooms"):
				if (r["aabb"] as AABB).grow(0.3).has_point(Vector3(l.x, (r["aabb"] as AABB).get_center().y, l.z)):
					lt = str(b.get_meta("location_type"))
					break
			if lt != "":
				break
		if not by_lt.has(lt):
			by_lt[lt] = {}
		var m := zz.model_name()
		by_lt[lt][m] = int(by_lt[lt].get(m, 0)) + 1
	for lt in by_lt:
		info("%-15s %s" % [lt, str(by_lt[lt])])
	var cops: Dictionary = by_lt.get("police_station", {})
	check(not cops.is_empty() and cops.keys().all(func(m): return m == "zombie_cop" or m == "zombie_bloater" or m == "zombie_brute"),
		"the police station holds cops (%s)" % str(cops))
	var farm := {}
	for lt in ["farmhouse", "barn"]:
		for m in by_lt.get(lt, {}):
			farm[m] = int(farm.get(m, 0)) + int(by_lt[lt][m])
	farm.erase("zombie_bloater")
	farm.erase("zombie_brute")
	check(int(farm.get("zombie_overalls", 0)) * 2 > farm.values().reduce(func(a, b): return a + b, 0),
		"farmhouses and barns are mostly overalls (%s)" % str(farm))
	var house: Dictionary = by_lt.get("house", {})
	check(not house.has("zombie_cop") and not house.has("zombie_chef"), "no cops or chefs loafing in houses (%s)" % str(house))
	var chefs := 0
	for z in indoor:
		var zz := z as Zombie
		if zz.model_name() == "zombie_chef":
			chefs += 1
	check(chefs > 0, "chefs are found (in restaurant kitchens / diners): %d" % chefs)
	# ---- a gunshot outside pulls indoor zombies out through the doors
	var samples: Array = []
	var used := {}
	for z in indoor:
		var zz := z as Zombie
		var key := str(zz.exit_path[zz.exit_path.size() - 1])
		if used.has(key) or zz.exit_path.size() < 2:
			continue
		used[key] = true
		samples.append(zz)
		if samples.size() >= 12:
			break
	var p = net.players.get(1)
	var shots := {}
	for zz in samples:
		var out_pt: Vector3 = zz.exit_path[zz.exit_path.size() - 1]
		var away: Vector3 = (out_pt - (zz as Zombie).global_position)
		away.y = 0.0
		shots[zz] = out_pt + away.normalized() * 12.0
	var left := 0
	for zz in samples:
		if not is_instance_valid(zz):
			continue
		p.emit_noise(shots[zz], 40.0)
	for _t in 30:
		for zz in samples:
			if is_instance_valid(zz) and zz.state_id != Zombie.State.INVESTIGATE and zz.in_home_building(zz.global_position):
				p.emit_noise(shots[zz], 40.0)   # keep shooting
		await _frames(30)
	for zz in samples:
		if is_instance_valid(zz) and not zz.in_home_building(zz.global_position) and zz.exit_path.size() >= 0:
			var b0: Vector3 = shots[zz]
			if (zz as Zombie).global_position.distance_to(b0) < 30.0:
				left += 1
	info("gunshots outside: %d of %d sampled indoor zombies walked out of their building toward the shot" % [left, samples.size()])
	check(samples.size() >= 8, "found indoor zombies in %d buildings to test" % samples.size())
	check(left * 4 >= samples.size() * 3, "indoor zombies come out through the doors toward a gunshot (%d/%d)" % [left, samples.size()])
	print("RESULT failures=%d" % fails)
	quit(1 if fails > 0 else 0)

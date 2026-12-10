extends SceneTree
## Dead Acres 2: every vehicle parked INSIDE a building (garages, fire station bay, barns, machine shed) can drive out
## of its door. Headless, physics; run unthrottled:
##   godot --headless --fixed-fps 60 --path . --script res://tests/t_w2_driveout.gd
## Loads the baked world like the game (world.tscn + world2.tscn), then drives every indoor car straight ahead (they
## are parked nose toward the door) at part throttle, all at once, and checks each one travelled its own length +
## 2.5 m (= left the building), stayed upright and did not end inside any building footprint.

const Vehicle = preload("res://scripts/vehicles/vehicle.gd")

var fails := 0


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


func _run() -> void:
	var w: Node3D = (load("res://scenes/world/world.tscn") as PackedScene).instantiate()
	w.baked_scene = w.WORLD2_SCENE
	root.add_child(w)
	w.build(0)
	await _frames(30)
	var indoor: Array = []
	var total := 0
	for car in get_nodes_in_group("vehicles"):
		if car is VehicleBody3D:
			total += 1
			if (car as Node).has_meta("indoor"):
				indoor.append(car)
	check(total >= 120, "drivable vehicles in world 2: %d (>= 120)" % total)
	check(indoor.size() >= 70, "vehicles parked inside buildings are drivable vehicle.gd cars: %d (>= 70: 64 garages, 2 fire bay, barns)" % indoor.size())
	# building footprints (world-space OBBs) to check the cars end up outside
	var blds: Array = []
	for b in w.find_children("*", "Node3D", true, false):
		if b.has_meta("rooms") and b.has_meta("footprint"):
			blds.append(b)
	var start := {}
	for car in indoor:
		var c := car as VehicleBody3D
		start[c] = [c.global_position, -c.global_transform.basis.z]
		c.driver_id = 99
		c.scripted = true
		c.throttle_in = 0.55
		c.steer_in = 0.0
		c.sleeping = false
	await _frames(420)
	var by_kind := {}
	for car in indoor:
		var c := car as VehicleBody3D
		var s: Array = start[c]
		var moved: float = (c.global_position - (s[0] as Vector3)).dot(s[1] as Vector3)
		var need: float = float((c.get("size") as Vector3).z) + 2.5
		var inside := ""
		for b in blds:
			var lp: Vector3 = (b as Node3D).global_transform.affine_inverse() * c.global_position
			var fp: Vector2 = b.get_meta("footprint")
			if absf(lp.x) < fp.x * 0.5 and absf(lp.z) < fp.y * 0.5 and lp.y > -1.0 and lp.y < 4.0:
				inside = String(b.name)
				break
		var ok: bool = moved >= need and inside == "" and c.global_transform.basis.y.y > 0.8
		var k := str(c.get("kind"))
		by_kind[k] = int(by_kind.get(k, 0)) + 1
		check(ok, "%s (%s in %s/%s) drove out: %.1f m of %.1f, upright %.2f, ends inside: '%s'" % [c.name, k, c.get_meta("indoor"), c.get_meta("room", ""), moved, need, c.global_transform.basis.y.y, inside])
		c.throttle_in = 0.0
		c.scripted = false
		c.driver_id = 0
	print("indoor kinds: ", by_kind)
	print("---- t_w2_driveout: %d FAIL" % fails)
	quit(1 if fails > 0 else 0)

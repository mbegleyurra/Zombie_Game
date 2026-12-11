extends SceneTree
## Dead Acres 2 terrain drive probe (headless physics; run unthrottled):
##   godot --headless --fixed-fps 60 --path . --script res://tests/t_w2_terrain_drive.gd
## Drives a vehicle.gd SUV (scripted lane-keeping) the full length of the country roads (west, south through the
## ridge cut, east over the creek fill), then off-road across open farmland hills on a route picked clear of fences /
## trees by a box sweep. Each run must cover its distance without stalling, flipping or leaving the ground for long.

const Vehicle = preload("res://scripts/vehicles/vehicle.gd")

var fails := 0
var world: Node3D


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


func _car(pos: Vector2, heading: Vector2, kind: String = "suv") -> VehicleBody3D:
	var car := VehicleBody3D.new()
	car.set_script(Vehicle)
	car.set("kind", kind)
	car.center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	car.center_of_mass = Vector3(0, 0.25, 0)
	car.position = Vector3(pos.x, world.get_height(pos.x, pos.y) + 0.6, pos.y)
	car.rotation.y = atan2(-heading.x, -heading.y)
	world.add_child(car)
	return car


## Drives `car` toward `goal` along the line a->goal (lane-keeping on the line), at most `secs` seconds.
## Returns {dist, stall, upright_min, air}.
func _drive(car: VehicleBody3D, a: Vector2, goal: Vector2, secs: float, throttle: float, v0: float = 0.0) -> Dictionary:
	await _frames(20)
	car.freeze = false
	car.driver_id = 99
	car.scripted = true
	car.sleeping = false
	var dir: Vector2 = (goal - a).normalized()
	var side := Vector2(-dir.y, dir.x)
	if v0 > 0.0:
		car.linear_velocity = Vector3(dir.x, 0, dir.y) * v0
	var start := Vector2(car.global_position.x, car.global_position.z)
	var stall := 0.0
	var worst_stall := 0.0
	var up_min := 1.0
	var air := 0.0
	var worst_air := 0.0
	var steps: int = int(secs * 60.0)
	var last := start
	var vmax := 0.0
	for i in steps:
		var p := Vector2(car.global_position.x, car.global_position.z)
		if (goal - p).dot(dir) < 3.0:
			break
		var fwd3: Vector3 = -car.global_transform.basis.z
		var fwd := Vector2(fwd3.x, fwd3.z).normalized()
		var lat: float = (p - a).dot(side)
		var target: Vector2 = (dir - side * clampf(lat * 0.15, -0.5, 0.5)).normalized()
		var err: float = fwd.angle_to(target)   # + = target is clockwise (to the right, +x when looking -z)
		car.steer_in = clampf(-err * 2.5, -1.0, 1.0)
		car.throttle_in = throttle
		await physics_frame
		var spd: float = car.linear_velocity.length()
		vmax = maxf(vmax, spd)
		if i > 120 and spd < 0.8:
			stall += 1.0 / 60.0
			worst_stall = maxf(worst_stall, stall)
		else:
			stall = 0.0
		up_min = minf(up_min, car.global_transform.basis.y.y)
		var on_ground := false
		for w in car.get_children():
			if w is VehicleWheel3D and (w as VehicleWheel3D).is_in_contact():
				on_ground = true
		if not on_ground and (i > 60 or (v0 > 0.0 and i > 20)):
			air += 1.0 / 60.0
			worst_air = maxf(worst_air, air)
		else:
			air = 0.0
		last = p
	var dist: float = (last - start).dot(dir)
	car.throttle_in = 0.0
	car.scripted = false
	car.driver_id = 0
	return {"dist": dist, "stall": worst_stall, "up": up_min, "air": worst_air, "vmax": vmax}


func _run() -> void:
	var w: Node3D = (load("res://scenes/world/world.tscn") as PackedScene).instantiate()
	w.baked_scene = w.WORLD2_SCENE
	root.add_child(w)
	w.build(0)
	world = w
	await _frames(30)
	# country roads: start just outside the ring, drive to the road-closed barriers (z / x = +-296)
	var runs := [["west road", Vector2(-194, -1.6), Vector2(-288, -1.6)], ["south road (ridge cut)", Vector2(1.6, 194), Vector2(1.6, 288)],
		["east road (creek fill)", Vector2(194, 1.6), Vector2(288, 1.6)], ["north road", Vector2(-1.6, -194), Vector2(-1.6, -288)]]
	for r in runs:
		var a: Vector2 = r[1]
		var b: Vector2 = r[2]
		var car := _car(a, (b - a).normalized())
		var res: Dictionary = await _drive(car, a, b, 40.0, 0.8)
		var need: float = a.distance_to(b) - 6.0
		print("INFO  %s: %.1f m of %.1f, longest stall %.1f s, min upright %.2f, longest airborne %.2f s" % [r[0], res["dist"], need, res["stall"], res["up"], res["air"]])
		check(float(res["dist"]) >= need and float(res["stall"]) < 1.0 and float(res["up"]) > 0.85 and float(res["air"]) < 0.4,
			"car drives the %s end to end (%.0f m, stall %.1f s, upright %.2f, air %.2f s)" % [r[0], res["dist"], res["stall"], res["up"], res["air"]])
		world.remove_child(car)
		car.free()
	# ring roads at the sports sedan's top speed (it reaches ~157 km/h there): the crests / sags must keep all four
	# wheels on the road (tester run 7: 0.22-0.30 s of airtime). Launched at 42 m/s along the outer lane.
	var ring_runs := [["east ring", Vector2(186.6, -178), Vector2(186.6, 178)], ["west ring", Vector2(-186.6, 178), Vector2(-186.6, -178)],
		["north ring", Vector2(178, -186.6), Vector2(-178, -186.6)], ["south ring", Vector2(-178, 186.6), Vector2(178, 186.6)]]
	for r in ring_runs:
		var a3: Vector2 = r[1]
		var b3: Vector2 = r[2]
		var d3: Vector2 = (b3 - a3).normalized()
		var car3 := _car(a3, d3, "sedan-sports")
		var res3: Dictionary = await _drive(car3, a3, b3, 20.0, 1.0, 42.0)
		print("INFO  sports sedan %s: %.1f m, top %.0f km/h, longest airborne %.2f s, min upright %.2f" % [r[0], res3["dist"], float(res3.get("vmax", 0.0)) * 3.6, res3["air"], res3["up"]])
		check(float(res3["air"]) < 0.05 and float(res3["dist"]) > 300.0 and float(res3.get("vmax", 0.0)) > 40.0,
			"sports sedan stays on the %s at top speed (%.0f km/h, airborne %.2f s)" % [r[0], float(res3.get("vmax", 0.0)) * 3.6, res3["air"]])
		world.remove_child(car3)
		car3.free()
	# off-road: open farmland lines (box sweep clear of fences / trees / buildings) with the most relief
	var space := world.get_world_3d().direct_space_state
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var cands: Array = []
	for i in 1500:
		var a2 := Vector2(rng.randf_range(-285, 285), rng.randf_range(-285, 285))
		if maxf(absf(a2.x), absf(a2.y)) < 200.0:
			continue
		var ang: float = rng.randf() * TAU
		var d2 := Vector2(cos(ang), sin(ang))
		var b2: Vector2 = a2 + d2 * 70.0
		if maxf(absf(b2.x), absf(b2.y)) > 290.0:
			continue
		var clear := true
		var hlo := INF
		var hhi := -INF
		var s := 0.0
		while s <= 70.0:
			var q: Vector2 = a2 + d2 * s
			var gh: float = world.get_height(q.x, q.y)
			hlo = minf(hlo, gh)
			hhi = maxf(hhi, gh)
			var sq := PhysicsShapeQueryParameters3D.new()
			var bx := BoxShape3D.new()
			bx.size = Vector3(3.4, 1.4, 3.4)
			sq.shape = bx
			sq.collision_mask = 1
			sq.transform = Transform3D(Basis(Vector3.UP, ang), Vector3(q.x, gh + 1.0, q.y))
			for hh in space.intersect_shape(sq, 8):
				if not String((hh["collider"] as Node).get_parent().name).begins_with("Chunk_"):
					clear = false
			if not clear:
				break
			s += 2.0
		if clear:
			cands.append([hhi - hlo, a2, b2])
	cands.sort_custom(func(x, y): return x[0] > y[0])
	check(cands.size() >= 2, "found open off-road lines over the farmland (%d)" % cands.size())
	for k in mini(2, cands.size()):
		var c: Array = cands[k]
		var car2 := _car(c[1], ((c[2] as Vector2) - (c[1] as Vector2)).normalized())
		var res2: Dictionary = await _drive(car2, c[1], c[2], 30.0, 0.7)
		print("INFO  off-road %s -> %s (relief %.1f m): %.1f m, stall %.1f s, upright %.2f, air %.2f s" % [c[1], c[2], c[0], res2["dist"], res2["stall"], res2["up"], res2["air"]])
		check(float(res2["dist"]) >= 60.0 and float(res2["stall"]) < 1.0 and float(res2["up"]) > 0.7,
			"car crosses %.1f m of hill relief off-road (%.0f m, stall %.1f s, upright %.2f)" % [c[0], res2["dist"], res2["stall"], res2["up"]])
		world.remove_child(car2)
		car2.free()
	print("---- t_w2_terrain_drive: %d FAIL" % fails)
	quit(1 if fails > 0 else 0)

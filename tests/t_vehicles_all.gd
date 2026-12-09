extends SceneTree
## Every car on the map is drivable and nothing overlaps. Run:
##   godot --headless --path . --script res://tests/t_vehicles_all.gd
## (1) no static Kenney car model is left outside a drivable vehicle; (2) every car is a vehicle.gd VehicleBody3D in
## group "vehicles", has a matching VehicleSpawns marker, and shows its own kind's model; (3) no two car footprints
## (oriented model boxes) intersect and no car body intersects a static collider other than the ground; (4) after 3 s
## of physics every car rests upright on its wheels near its spawn; (5) one car of every kind can be targeted with the
## player's hover ray, entered with E (interact) and driven a few metres, then exited.

const Vehicle = preload("res://scripts/vehicles/vehicle.gd")
const CAR_DIR := "res://assets/kenney/cars/"
const NOT_CARS := ["cone", "box", "debris", "wheel"]
const MIN_CARS := 51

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


static func is_car_model(path: String) -> bool:
	if not path.begins_with(CAR_DIR):
		return false
	var f := path.get_file().get_basename()
	for n in NOT_CARS:
		if f.begins_with(n):
			return false
	return true


static func corners(xf: Transform3D, half: Vector2) -> Array:
	var out: Array = []
	for s in [Vector2(1, 1), Vector2(-1, 1), Vector2(-1, -1), Vector2(1, -1)]:
		var p: Vector3 = xf * Vector3(half.x * s.x, 0.0, half.y * s.y)
		out.append(Vector2(p.x, p.z))
	return out


static func obb_overlap(a: Array, b: Array) -> bool:
	for poly in [a, b]:
		for i in 4:
			var e: Vector2 = poly[(i + 1) % 4] - poly[i]
			var n := Vector2(-e.y, e.x)
			var amin := INF
			var amax := -INF
			var bmin := INF
			var bmax := -INF
			for p in a:
				amin = minf(amin, n.dot(p))
				amax = maxf(amax, n.dot(p))
			for p in b:
				bmin = minf(bmin, n.dot(p))
				bmax = maxf(bmax, n.dot(p))
			if amax <= bmin or bmax <= amin:
				return false
	return true


func _model_path(car: Node) -> String:
	var stack: Array = car.get_children()
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n.scene_file_path != "":
			return n.scene_file_path
		stack.append_array(n.get_children())
	return ""


func _run() -> void:
	var w: Node3D = (load("res://scenes/world/world.tscn") as PackedScene).instantiate()
	root.add_child(w)
	w.build(1)
	await _frames(2)

	# ---- (1) no static car models left
	var statics: Array = []
	var stack: Array = [w]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is VehicleBody3D:
			continue
		if is_car_model(n.scene_file_path):
			statics.append(str(w.get_path_to(n)))
			continue
		stack.append_array(n.get_children())
	check(statics.is_empty(), "no static car model outside a drivable vehicle (%d: %s)" % [statics.size(), str(statics.slice(0, 5))])

	# ---- (2) every car is a vehicle.gd body with a marker and its own model
	var cars: Array = []
	for c in get_nodes_in_group("vehicles"):
		if w.is_ancestor_of(c):
			cars.append(c)
	check(cars.size() >= MIN_CARS, "at least %d drivable cars (%d)" % [MIN_CARS, cars.size()])
	var bad_type := 0
	var bad_model: Array = []
	var kinds := {}
	for c in cars:
		if not (c is VehicleBody3D) or c.get_script() != Vehicle:
			bad_type += 1
			continue
		kinds[str(c.kind)] = kinds.get(str(c.kind), 0) + 1
		if _model_path(c) != CAR_DIR + str(c.kind) + ".glb":
			bad_model.append("%s:%s" % [c.name, _model_path(c)])
	check(bad_type == 0, "every car is a VehicleBody3D running vehicle.gd (%d bad)" % bad_type)
	check(bad_model.is_empty(), "every car shows its own kind's Kenney model (%s)" % str(bad_model))
	print("INFO  kinds ", kinds)
	for k in ["police", "ambulance", "van", "delivery", "garbage-truck", "tractor", "taxi", "sedan", "suv", "sedan-sports", "hatchback-sports"]:
		check(kinds.has(k), "kind %s is drivable somewhere on the map" % k)
	var markers := {}
	for m in get_nodes_in_group("vehicle_spawn"):
		if w.is_ancestor_of(m):
			markers[str(m.name)] = m
	var bad_marker := 0
	for c in cars:
		var m: Node3D = markers.get(str(c.name))
		if m == null or str(m.get_meta("kind", "")) != str(c.kind) or m.global_position.distance_to(c.global_position) > 0.2:
			bad_marker += 1
	check(markers.size() == cars.size() and bad_marker == 0, "one matching VehicleSpawns marker per car (%d markers, %d bad)" % [markers.size(), bad_marker])
	var names := {}
	for c in cars:
		names[str(c.name)] = true
	check(names.size() == cars.size(), "car names are unique")

	# ---- (3) footprints and static colliders at spawn
	var spawn := {}
	for c in cars:
		spawn[c] = (c as Node3D).global_transform
	var overlaps: Array = []
	for i in cars.size():
		var a: Node3D = cars[i]
		var ca := corners(spawn[a], Vector2(a.size.x, a.size.z) * 0.5)
		for j in range(i + 1, cars.size()):
			var b: Node3D = cars[j]
			if (spawn[a] as Transform3D).origin.distance_to((spawn[b] as Transform3D).origin) > 15.0:
				continue
			if obb_overlap(ca, corners(spawn[b], Vector2(b.size.x, b.size.z) * 0.5)):
				overlaps.append("%s/%s" % [a.name, b.name])
	check(overlaps.is_empty(), "no two car footprints intersect (%s)" % str(overlaps))
	var terrain_rids: Array = []
	for ch in w.get_node("Terrain").get_children():
		var col := ch.get_node_or_null("Collision")
		if col is CollisionObject3D:
			terrain_rids.append((col as CollisionObject3D).get_rid())
	var space := w.get_world_3d().direct_space_state
	var blocked: Array = []
	for c in cars:
		var car: VehicleBody3D = c
		var box := BoxShape3D.new()
		var bh: float = maxf(car.size.y - 0.6, 0.4)
		box.size = Vector3(car.size.x, bh, car.size.z)
		var q := PhysicsShapeQueryParameters3D.new()
		q.shape = box
		q.collision_mask = 1
		q.transform = Transform3D((spawn[c] as Transform3D).basis, (spawn[c] as Transform3D).origin + Vector3.UP * (0.55 + bh * 0.5))
		var ex: Array = terrain_rids.duplicate()
		for o in cars:
			ex.append((o as CollisionObject3D).get_rid())
		q.exclude = ex
		var hits := space.intersect_shape(q, 1)
		if not hits.is_empty():
			blocked.append("%s<->%s" % [car.name, (hits[0]["collider"] as Node).get_parent().name])
	check(blocked.is_empty(), "no car body intersects a building / wall / prop collider (%s)" % str(blocked))

	# ---- (4) settle: upright, on the wheels, near the spawn
	await _frames(180)
	var not_upright: Array = []
	var drifted: Array = []
	var moving: Array = []
	var off_wheels: Array = []
	var sunk: Array = []
	for c in cars:
		var car: VehicleBody3D = c
		var s: Transform3D = spawn[c]
		if car.global_transform.basis.y.y < 0.94:
			not_upright.append("%s(%.2f)" % [car.name, car.global_transform.basis.y.y])
		var d := Vector2(car.global_position.x - s.origin.x, car.global_position.z - s.origin.z).length()
		if d > 0.6 or car.global_position.y > s.origin.y + 0.1 or car.global_position.y < s.origin.y - 1.2:
			drifted.append("%s(%.2f m, dy %.2f)" % [car.name, d, car.global_position.y - s.origin.y])
		if car.linear_velocity.length() > 0.3:
			moving.append("%s(%.2f)" % [car.name, car.linear_velocity.length()])
		var contact := 0
		var wheels := car.find_children("*", "VehicleWheel3D", false, false)
		for vw in wheels:
			if (vw as VehicleWheel3D).is_in_contact():
				contact += 1
		if contact < wheels.size() or wheels.size() < 4:
			off_wheels.append("%s(%d/%d)" % [car.name, contact, wheels.size()])
		var r := space.intersect_ray(PhysicsRayQueryParameters3D.create(car.global_position + Vector3.UP * 1.0, car.global_position + Vector3.DOWN * 3.0, 1, [car.get_rid()]))
		if r.is_empty() or (r["position"] as Vector3).y > car.global_position.y + 0.2:
			sunk.append(str(car.name))
	check(not_upright.is_empty(), "every car is upright after 3 s (%s)" % str(not_upright))
	check(drifted.is_empty(), "every car stays at its spawn and drops at most 1.2 m (%s)" % str(drifted))
	check(moving.is_empty(), "every car is at rest after 3 s (%s)" % str(moving))
	check(off_wheels.is_empty(), "every car rests on all of its wheels (%s)" % str(off_wheels))
	check(sunk.is_empty(), "no car body is sunk into the ground (%s)" % str(sunk))

	# ---- (5) one of every kind: hover ray, E to enter, drive, E to exit
	var player = (load("res://scenes/player/player.tscn") as PackedScene).instantiate()
	player.name = "1"
	w.add_child(player)
	await _frames(2)
	var seen := {}
	for c in cars:
		var car: VehicleBody3D = c
		if seen.has(str(car.kind)):
			continue
		seen[str(car.kind)] = true
		var side: Vector3 = car.global_transform.basis.x.normalized()
		var target: Vector3 = car.global_position + Vector3.UP * (car.size.y * 0.55)
		var stand: Vector3 = car.global_position + side * (car.size.x * 0.5 + 1.0)
		var r := space.intersect_ray(PhysicsRayQueryParameters3D.create(stand + Vector3.UP * 3.0, stand + Vector3.DOWN * 5.0, 1, [car.get_rid(), player.get_rid()]))
		if not r.is_empty():
			stand.y = (r["position"] as Vector3).y + 0.05
		player.global_position = stand
		player.velocity = Vector3.ZERO
		await _frames(2)
		player.global_position = stand
		var eye: Vector3 = player.camera.global_position
		var flat := Vector3(target.x - eye.x, 0.0, target.z - eye.z)
		player.rotation.y = atan2(-flat.x, -flat.z)
		player.look_pitch = rad_to_deg(atan2(target.y - eye.y, flat.length()))
		player.head.rotation_degrees.x = player.look_pitch
		await _frames(1)
		var hov = player._hover_target()
		check(hov == car, "%s (%s): hover ray targets the car, prompt '%s'" % [car.name, car.kind, car.get_prompt() if hov == car else str(hov)])
		car._last_toggle = -100000
		player._interact()
		await _frames(2)
		check(car.driver_id == 1 and player.vehicle == car, "%s (%s): E enters" % [car.name, car.kind])
		car.scripted = true
		car.throttle_in = 1.0
		var start := car.global_position
		var fwd := -car.global_transform.basis.z
		await _frames(150)
		var moved := (car.global_position - start).dot(fwd)
		if moved < 3.0:   # parked nose-in against something: reverse out instead
			car.throttle_in = -1.0
			var s2 := car.global_position
			await _frames(150)
			moved = maxf(moved, absf((car.global_position - s2).dot(fwd)))
		check(moved > 3.0, "%s (%s): drives %.1f m (mass %.0f, top %.0f m/s)" % [car.name, car.kind, moved, car.mass, float(car.spec["speed"])])
		check(car.global_transform.basis.y.y > 0.8, "%s (%s): still upright while driving" % [car.name, car.kind])
		car.throttle_in = 0.0
		car.handbrake_in = 1.0
		await _frames(60)
		car.scripted = false
		car.handbrake_in = 0.0
		car._last_toggle = -100000
		player._interact()
		await _frames(2)
		check(car.driver_id == 0 and player.vehicle == null and player.visible, "%s (%s): E exits" % [car.name, car.kind])
		# park it back where it was
		car.global_transform = spawn[c]
		car.linear_velocity = Vector3.ZERO
		car.angular_velocity = Vector3.ZERO
	print("INFO  drove %d kinds" % seen.size())
	print("RESULT  fails=%d" % fails)
	quit(1 if fails > 0 else 0)

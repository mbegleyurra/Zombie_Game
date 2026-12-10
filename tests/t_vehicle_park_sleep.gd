extends SceneTree
## Parked cars go to sleep (no physics cost, no creeping, no position sync) and still react. Run:
##   godot --headless --fixed-fps 60 --path . --script res://tests/t_vehicle_park_sleep.gd
## (1) a driverless car on flat ground is asleep after ~2 s and has stopped creeping; (2) another car driven into it
## wakes it and shoves it; (3) a driver (scripted) wakes a sleeping car and it drives off.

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


func _car(kind: String, pos: Vector3, yaw: float) -> VehicleBody3D:
	var car := VehicleBody3D.new()
	car.set_script(Vehicle)
	car.set("kind", kind)
	car.transform = Transform3D(Basis(Vector3.UP, yaw), pos)
	root.add_child(car)
	return car


func _run() -> void:
	var floor_body := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(200, 1, 200)
	cs.shape = box
	cs.position = Vector3(0, -0.5, 0)
	floor_body.add_child(cs)
	root.add_child(floor_body)
	# A parked at the origin facing -Z; B 9 m behind it (+Z), facing -Z (toward A)
	var a := _car("sedan", Vector3(0, 0.1, 0), 0.0)
	var b := _car("suv", Vector3(0, 0.1, 9.0), 0.0)
	await _frames(150)
	check(a.sleeping and b.sleeping, "driverless parked cars are asleep after 2.5 s (A %s, B %s)" % [a.sleeping, b.sleeping])
	var p0 := a.global_position
	await _frames(300)
	check(a.global_position.distance_to(p0) < 0.005, "asleep car does not creep: %.4f m in 5 s" % a.global_position.distance_to(p0))
	# ram A with B
	b.driver_id = 99
	b.scripted = true
	b.throttle_in = 1.0
	b.steer_in = 0.0
	var woke := false
	for i in 240:
		await physics_frame
		if not a.sleeping:
			woke = true
	var shoved := p0.distance_to(a.global_position)
	check(woke, "the parked car wakes when another car hits it")
	check(shoved > 0.3, "and is shoved by it: %.2f m" % shoved)
	b.throttle_in = 0.0
	b.driver_id = 0
	b.scripted = false
	await _frames(240)
	check(a.sleeping, "after the hit it settles and sleeps again")
	# drive A away: a driver wakes it
	var p1 := a.global_position
	a.driver_id = 99
	a.scripted = true
	a.throttle_in = 0.6
	await _frames(180)
	var fwd := -a.global_transform.basis.z
	var moved := (a.global_position - p1).dot(fwd)
	check(not a.sleeping and moved > 3.0, "a driver wakes the sleeping car and it drives off: %.1f m" % moved)
	print("---- t_vehicle_park_sleep: %d FAIL" % fails)
	quit(1 if fails > 0 else 0)

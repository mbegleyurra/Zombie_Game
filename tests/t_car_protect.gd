extends SceneTree
## A closed car protects whoever sits in it from zombie melee (tester run 8 D3: the driver was killed inside the car).
##   godot --headless --fixed-fps 60 --path . --script res://tests/t_car_protect.gd
## (1) on foot: a chasing zombie next to the player hurts him (control);
## (2) seated in a sedan: zombies at the driver door, at the bonnet and at the far side reach the car, swing at it
##     (ATTACK state, blows land on the car: vehicle.zombie_hits rises) and the occupant's health never drops;
##     a zombie standing at the door still sees the driver through the windows (keeps chasing, no "lost target");
## (3) after getting out, the same zombies hurt him again.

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


func _zombie(pos: Vector3) -> Node:
	var z = (load("res://scenes/zombies/zombie.tscn") as PackedScene).instantiate()
	z.position = pos
	root.add_child(z)
	return z


func _aggro(zs: Array, player: Node) -> void:
	for z in zs:
		z._target = player
		z._last_known = player.global_position
		z._set_state(z.State.CHASE)


func _run() -> void:
	var floor_body := StaticBody3D.new()
	floor_body.collision_layer = 1
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(400, 1, 400)
	cs.shape = box
	floor_body.add_child(cs)
	floor_body.position = Vector3(0, -0.5, 0)
	root.add_child(floor_body)
	var player = (load("res://scenes/player/player.tscn") as PackedScene).instantiate()
	player.name = "1"
	player.position = Vector3(30, 0.2, 0)
	root.add_child(player)
	await _frames(10)
	# ---- (1) on foot
	var z0 = _zombie(Vector3(30, 0.05, -3))
	await _frames(5)
	_aggro([z0], player)
	var hp0: float = player.health
	var hurt := false
	for _i in 60 * 12:
		await physics_frame
		if player.health < hp0:
			hurt = true
			break
	check(hurt, "on foot: a zombie next to the player hurts him (%.0f -> %.0f)" % [hp0, player.health])
	z0.request_damage(500.0, true, 1)
	await _frames(5)
	player.respawn(Vector3(0, 0.2, 6.0))
	await _frames(5)
	# ---- (2) seated in a sedan
	var car := VehicleBody3D.new()
	car.set_script(Vehicle)
	car.set("kind", "sedan")
	car.transform = Transform3D(Basis.IDENTITY, Vector3(0, 0.1, 0))
	root.add_child(car)
	await _frames(60)
	car.interact(player)
	await _frames(10)
	check(player.vehicle == car, "the player sits in the car")
	var sz: Vector3 = car.size
	# driver door (driver sits on -x), bonnet (-z is the front), passenger side
	var zs: Array = [_zombie(Vector3(-sz.x * 0.5 - 1.2, 0.05, -0.2)), _zombie(Vector3(0.3, 0.05, -sz.z * 0.5 - 1.5)),
		_zombie(Vector3(sz.x * 0.5 + 1.5, 0.05, 0.4))]
	await _frames(5)
	_aggro(zs, player)
	player.health = player.max_health
	var hp1: float = player.health
	var min_hp: float = hp1
	var attacked := [false, false, false]
	var lost := false
	for _i in 60 * 20:
		await physics_frame
		min_hp = minf(min_hp, player.health)
		for k in zs.size():
			if zs[k].state_id == zs[k].State.ATTACK:
				attacked[k] = true
			if zs[k]._target == null:
				lost = true
		player.set("hunger", 100.0)
		player.set("thirst", 100.0)
	var hits: int = int(car.get("zombie_hits"))
	check(attacked[0] and attacked[1] and attacked[2], "zombies at the door, the bonnet and the far side attack the car %s" % str(attacked))
	check(hits >= 6, "their blows land on the car (%d hits in 20 s)" % hits)
	check(min_hp >= hp1 - 0.001, "the occupant is never hurt (health %.0f, lowest %.0f)" % [hp1, min_hp])
	check(not lost, "the zombies keep seeing the driver through the car (none lost its target)")
	# ---- (3) out of the car: exposed again
	car.interact(player)
	await _frames(10)
	check(player.vehicle == null, "the player got out")
	_aggro(zs, player)
	var hp2: float = player.health
	var hurt2 := false
	for _i in 60 * 12:
		await physics_frame
		if player.health < hp2:
			hurt2 = true
			break
	check(hurt2, "out of the car the zombies hurt him again (%.0f -> %.0f)" % [hp2, player.health])
	print("---- t_car_protect: %d FAIL" % fails)
	quit(1 if fails > 0 else 0)

extends SceneTree
## Realistic handling (WeaponController): free aim, wall handling, fire selector, visual recoil springs, fatigue.
##  1. Free aim tells the truth: with the barrel off the screen centre (lag + breathing), a no-spread round lands on
##     the barrel line and the crosshair is drawn exactly there.
##  2. Weapon on a wall: up against a wall the gun is pulled back, cannot fire and cannot aim.
##  3. Fire selector: X flips an automatic between AUTO and SEMI; a pistol has no selector.
##  4. Visual recoil: a shot shoves the arms back on a spring that settles again; FOV punch decays.
##  5. Sprinting builds fatigue (more sway) and the gun needs a moment to come up after a sprint.
## Run: godot --headless --path . --script res://tests/t_handling.gd

var fails := 0
var player: Player
var w: WeaponController
var wall: StaticBody3D


func check(cond: bool, label: String) -> void:
	if cond:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label)


func _initialize() -> void:
	_run.call_deferred()


func _phys(n: int) -> void:
	for _i in n:
		await physics_frame


func _box(size: Vector3, pos: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.collision_layer = 1
	var cs := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	cs.shape = shape
	body.add_child(cs)
	body.position = pos
	root.add_child(body)
	return body


func _place_wall(d: float) -> void:
	wall.global_position = Vector3(0, 0, player.head.global_position.z - d - 0.5)


func _equip(id: String) -> WeaponData:
	player.give_weapon(id)
	w.equip(w._find_slot(id))
	await _phys(50)
	return w.weapon_data()


func _ready_gun(wd: WeaponData) -> void:
	var s: Dictionary = w.slots[w.current_slot]
	s["mag"] = wd.mag_size
	s["chambered"] = true
	w.state = WeaponController.State.READY
	w._cooldown = 0.0
	w._sprint_lock = 0.0


func _run() -> void:
	Bullet.log_impacts = true
	Bullet.tracers_enabled = false
	_box(Vector3(600, 1, 600), Vector3(0, -0.5, 0))
	wall = _box(Vector3(3000, 3000, 1), Vector3(0, 0, -50))
	player = (load("res://scenes/player/player.tscn") as PackedScene).instantiate() as Player
	player.name = "1"
	player.position = Vector3(0, 0.2, 0)
	root.add_child(player)
	await _phys(20)
	w = player.weapons
	check(w.has_method("aim_offset_deg") and w.has_method("toggle_fire_mode"), "controller has free aim and a fire selector")

	# ---- 1. free aim
	var wd: WeaponData = await _equip("m4")
	var keep := [wd.spread_deg, wd.move_spread_deg]
	wd.spread_deg = 0.0
	wd.move_spread_deg = 0.0
	var worst := 0.0
	var worst_px := 0.0
	var xh: Control = player._crosshair
	for off in [Vector2(1.5, -0.8), Vector2(-2.0, 0.6), Vector2(0.3, 1.2)]:
		_place_wall(10.0)
		player.rotation.y = 0.0
		player.look_pitch = 0.0
		player.head.rotation_degrees.x = 0.0
		w._recoil_target = Vector2.ZERO
		w._recoil_cur = Vector2.ZERO
		await _phys(3)
		_ready_gun(wd)
		w._lag = off
		w._lag_v = Vector2.ZERO
		w._breath = Vector2.ZERO
		var o: Vector2 = w.aim_offset_deg()
		var view := w.view_transform()
		var cross_px: Vector2 = xh.aim_offset_px()
		Bullet.impact_log.clear()
		w._try_fire(wd)
		for _i in 60:
			if not Bullet.impact_log.is_empty():
				break
			await physics_frame
		if Bullet.impact_log.is_empty():
			worst = INF
			continue
		var p: Vector3 = Bullet.impact_log[0]
		var barrel := view.basis * Basis.from_euler(Vector3(deg_to_rad(o.y), deg_to_rad(-o.x), 0.0))
		worst = maxf(worst, (-barrel.z).angle_to(p - view.origin) * 1000.0)
		# where the impact is on screen vs where the cross is drawn
		var l := view.basis.inverse() * (p - view.origin)
		var cam := player.camera
		var half := xh.size.y * 0.5
		var scr := Vector2(l.x / -l.z, -l.y / -l.z) / tan(deg_to_rad(cam.fov) * 0.5) * half
		worst_px = maxf(worst_px, scr.distance_to(cross_px))
	wd.spread_deg = keep[0]
	wd.move_spread_deg = keep[1]
	check(worst < 0.3, "free aim: rounds leave along the barrel, not the screen centre (worst %.3f mrad)" % worst)
	check(worst_px < 1.0, "free aim: the crosshair is drawn where the round lands (worst %.2f px)" % worst_px)

	# ---- 2. weapon on a wall
	_place_wall(0.25)
	await _phys(30)
	check(w._obstruct >= WeaponController.OBSTRUCT_BLOCK, "against a wall the gun is pulled back (obstruct %.2f)" % w._obstruct)
	_ready_gun(wd)
	var mag0: int = int(w.slots[w.current_slot]["mag"])
	w._try_fire(wd)
	check(int(w.slots[w.current_slot]["mag"]) == mag0, "a gun shoved into a wall does not fire")
	_place_wall(10.0)
	await _phys(30)
	check(w._obstruct < 0.05, "away from the wall the gun comes back up (obstruct %.2f)" % w._obstruct)

	# ---- 3. fire selector
	check(w.is_full_auto(), "the M4 starts on full auto")
	check(not w.toggle_fire_mode() and not w.is_full_auto() and not bool(w.status()["auto"]), "X puts it on semi")
	check(w.toggle_fire_mode() and w.is_full_auto(), "X again: back to auto")
	await _equip("pistol")
	check(not w.toggle_fire_mode() and not w.is_full_auto(), "the pistol has no selector")

	# ---- 4. visual recoil springs
	wd = await _equip("shotgun")
	_ready_gun(wd)
	w._try_fire(wd)
	var peak := 0.0
	var fov_peak := 0.0
	for _i in 10:
		await process_frame
		peak = maxf(peak, w._vm_kick_pos.z)
		fov_peak = maxf(fov_peak, w._fov_punch)
	check(peak > 0.01, "a shot shoves the arms back (%.3f m)" % peak)
	check(fov_peak > 0.1, "a shot punches the FOV (%.2f deg)" % fov_peak)
	for _i in 90:
		await process_frame
	check(absf(w._vm_kick_pos.z) < 0.004 and absf(w._vm_kick_rot.x) < 0.01, "the recoil spring settles (%.4f m, %.4f rad)" % [w._vm_kick_pos.z, w._vm_kick_rot.x])

	# ---- 5. fatigue and the sprint-out lock
	player.is_sprinting = true
	w._update_handling(1.0, wd)
	check(w._fatigue > 0.2 and w._sprint_lock > 0.1, "sprinting tires the shooter (fatigue %.2f) and the gun is down (lock %.2f s)" % [w._fatigue, w._sprint_lock])
	player.is_sprinting = false

	print("RESULT: %s (%d failures)" % ["OK" if fails == 0 else "FAILED", fails])
	quit(1 if fails > 0 else 0)

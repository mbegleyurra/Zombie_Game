extends SceneTree
## Gun swing during the fire clips, per gun, hip and ADS: the largest rotation of the gun (any axis) away from its
## pre-shot pose relative to the camera over the whole fire clip, before (the pack's raw clip) and after FireTame.
## Owner/tester requirement: the shotgun's pump clip must not throw the muzzle at the sky (raw 43 deg); target < 8 deg.
## Run: godot --headless --path . --script res://tests/a_gun_swing.gd

const GUNS := ["pistol", "smg", "m4", "shotgun"]
const LIMIT_DEG := 8.0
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
	var floor_body := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(100, 1, 100)
	cs.shape = box
	floor_body.add_child(cs)
	floor_body.position = Vector3(0, -0.5, 0)
	root.add_child(floor_body)
	var player = (load("res://scenes/player/player.tscn") as PackedScene).instantiate()
	player.name = "1"
	player.position = Vector3(0, 0.2, 0)
	root.add_child(player)
	await _frames(10)
	var w: WeaponController = player.weapons
	for id in GUNS:
		var wd: WeaponData = WeaponDB.get_weapon(id)
		w.equip(w._find_slot(id))
		await _frames(90)
		var h = w._hands
		w.set_process(false)
		for aim in [false, true]:
			# settle in the hip / aiming idle
			for k in 60:
				h.set_motion(aim, 1.0 if aim else 0.0, 0.0, false, false)
				h.advance(1.0 / 60.0)
			var q0: Quaternion = h._model_in_corr().basis.get_rotation_quaternion()
			var r0: Quaternion = h._model_in_tame().basis.get_rotation_quaternion()
			var raw := 0.0
			var tamed := 0.0
			var muzzle_up := 0.0
			h.fire_swing_max = 0.0
			h.play_fire(false, wd.seconds_between_shots())
			var clip: String = h.current_arms_anim()
			for k in 90:
				h.set_motion(aim, 1.0 if aim else 0.0, 0.0, false, false)
				h.advance(1.0 / 60.0)
				var mc: Transform3D = h._model_in_corr()
				tamed = maxf(tamed, rad_to_deg(q0.angle_to(mc.basis.get_rotation_quaternion())))
				raw = maxf(raw, rad_to_deg(r0.angle_to(h._model_in_tame().basis.get_rotation_quaternion())))
				var d: Vector3 = (mc.basis * h._sight_dir).normalized()
				muzzle_up = maxf(muzzle_up, rad_to_deg(asin(clampf(d.y, -1.0, 1.0))))
			var tag := "%s %s" % [id, "ADS" if aim else "hip"]
			print("SWING %-12s clip %-9s pack clip %5.1f deg -> tamed %5.1f deg (bore at most %.1f deg above level)" % [tag, clip, raw, tamed, muzzle_up])
			check(tamed < LIMIT_DEG, "%s fire keeps the gun within %.0f deg of its aim (%.1f, pack clip %.1f)" % [tag, LIMIT_DEG, tamed, raw])
		w.set_process(true)
	print("---- a_gun_swing: %d FAIL" % fails)
	quit(1 if fails > 0 else 0)

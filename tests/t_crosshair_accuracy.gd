extends SceneTree
## The crosshair shows where bullets go.
##  1. No spread: for every weapon in WeaponDB, a round fired at a wall 0.5 / 1 / 3 / 10 / 50 / 150 m away
##     (capped at the weapon's range) lands on the crosshair centre: the impact direction seen from the view
##     camera is within 0.25 mrad of the centre ray (level, aiming up and aiming down), first and third person.
##  2. Spread: over N trigger pulls every pellet lands inside the drawn crosshair gap/ring
##     (Crosshair.spread_radius_px), at hip spread and with a wide forced cone.
##  3. The drawn radius follows the cone and the camera FOV (ADS zoom shrinks it in pixels as well).
## Run: godot --headless --path . --script res://tests/t_crosshair_accuracy.gd

const MAX_MRAD := 0.25
const DISTANCES := [0.5, 1.0, 3.0, 10.0, 50.0, 150.0]
const PITCHES := [0.0, 6.0, -4.0]
const SPREAD_TRIALS := 12

var fails := 0
var player: Player
var w: WeaponController
var wall: StaticBody3D
var worst := {}


func check(cond: bool, label: String) -> void:
	if cond:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label)


func info(msg: String) -> void:
	print("INFO  ", msg)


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


func _view() -> Transform3D:
	if w.has_method("view_transform"):
		return w.view_transform()
	return w.camera.global_transform


func _view_cam() -> Camera3D:
	return player._tp_camera if player.third_person else player.camera


## Puts the wall face `d` metres in front of the head (the view looks down -Z).
func _place_wall(d: float) -> void:
	var head_z: float = player.head.global_position.z
	wall.global_position = Vector3(0, 0, head_z - d - 0.5)   # 1 m thick box: front face at head_z - d


func _reset_aim(pitch: float) -> void:
	w._recoil_target = Vector2.ZERO
	w._recoil_cur = Vector2.ZERO
	player.rotation.y = 0.0
	player.look_pitch = pitch
	player.head.rotation_degrees.x = pitch


## Fires one trigger pull; returns [view transform at the shot, impact points].
func _fire(wd: WeaponData) -> Array:
	var s: Dictionary = w.slots[w.current_slot]
	s["mag"] = wd.mag_size
	s["chambered"] = true
	w.state = WeaponController.State.READY
	w._cooldown = 0.0
	Bullet.impact_log.clear()
	var view := _view()
	w._try_fire(wd)
	for _i in 90:
		if Bullet.impact_log.size() >= wd.pellets:
			break
		await physics_frame
	return [view, Array(Bullet.impact_log)]


## Angle (mrad) between the view camera's centre ray and the direction to `p`.
static func _err_mrad(view: Transform3D, p: Vector3) -> float:
	return (-view.basis.z).angle_to(p - view.origin) * 1000.0


## Pixel distance from the screen centre of `p`, projected with the view at shot time.
func _px_from_centre(view: Transform3D, p: Vector3, cam: Camera3D, screen: Vector2) -> float:
	var l := view.basis.inverse() * (p - view.origin)
	if l.z >= 0.0:
		return INF
	var tan_off := Vector2(l.x, l.y).length() / -l.z
	var half := screen.y * 0.5 if cam.keep_aspect == Camera3D.KEEP_HEIGHT else screen.x * 0.5
	return tan_off / tan(deg_to_rad(cam.fov) * 0.5) * half


func _equip(id: String) -> WeaponData:
	player.give_weapon(id)
	w.equip(w._find_slot(id))
	await _phys(40)
	return w.weapon_data()


func _accuracy_pass(ids: Array, label: String, distances: Array, pitches: Array) -> void:
	for id in ids:
		var wd: WeaponData = await _equip(id)
		var keep := [wd.spread_deg, wd.move_spread_deg]
		wd.spread_deg = 0.0
		wd.move_spread_deg = 0.0
		var max_err := 0.0
		var where := ""
		var missing := 0
		for pitch in pitches:
			for d in distances:
				var dd: float = d
				if dd > wd.max_range * 0.95:
					dd = wd.max_range * 0.9
				_reset_aim(pitch)
				_place_wall(dd)
				await _phys(2)
				var r: Array = await _fire(wd)
				var view: Transform3D = r[0]
				var pts: Array = r[1]
				if pts.is_empty():
					missing += 1
					continue
				for p in pts:
					var e := _err_mrad(view, p)
					if e > max_err:
						max_err = e
						where = "%.1f m, pitch %.0f" % [dd, pitch]
		wd.spread_deg = keep[0]
		wd.move_spread_deg = keep[1]
		worst["%s %s" % [label, id]] = max_err
		check(missing == 0 and max_err <= MAX_MRAD,
			"%s %-8s no spread: every impact on the crosshair centre (worst %.4f mrad at %s, %d missing)" % [label, id, max_err, where, missing])


func _spread_pass(ids: Array) -> void:
	var xh: Control = player._crosshair
	for id in ids:
		var wd: WeaponData = await _equip(id)
		var keep := wd.spread_deg
		for cone in [keep, 6.0]:
			wd.spread_deg = cone
			var worst_ratio := 0.0
			var n := 0
			var rad := 0.0
			for t in SPREAD_TRIALS:
				_reset_aim(0.0)
				_place_wall([3.0, 10.0, 30.0][t % 3])
				await _phys(2)
				rad = xh.spread_radius_px()
				var cone_now: float = w.current_spread_deg()
				var r: Array = await _fire(wd)
				for p in (r[1] as Array):
					var px := _px_from_centre(r[0], p, _view_cam(), xh.size)
					worst_ratio = maxf(worst_ratio, px / maxf(rad, 0.001))
					n += 1
				if absf(cone_now - cone) > 0.001:
					info("%s cone %.3f differs from base %.3f (player state)" % [id, cone_now, cone])
			check(n >= SPREAD_TRIALS * wd.pellets and worst_ratio <= 1.0 + 1e-3 and rad > 0.0,
				"%-8s cone %.2f deg: %d shots all inside the drawn %.1f px crosshair (worst at %.0f%% of the radius)" % [id, cone, n, rad, worst_ratio * 100.0])
		wd.spread_deg = keep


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
	w.realism_enabled = false   # sight / impact geometry against the exact screen centre (free aim: t_handling)
	var ids: Array = WeaponDB.ids()
	info("weapons: %s" % str(ids))
	check(player._crosshair != null and player._crosshair.has_method("spread_radius_px"), "HUD has the dynamic spread crosshair")

	# ---- 1. no spread, first person
	await _accuracy_pass(ids, "1P", DISTANCES, PITCHES)

	# ---- 2. spread: every pellet inside the drawn crosshair
	await _spread_pass(ids)

	# ---- 3. drawn radius follows cone and FOV
	var xh: Control = player._crosshair
	var cam := Camera3D.new()
	cam.fov = 75.0
	var scr := Vector2(1280, 720)
	var r_hip: float = xh.cone_to_pixels(2.0, cam, scr)
	var expect := tan(deg_to_rad(2.0)) / tan(deg_to_rad(37.5)) * 360.0
	check(absf(r_hip - expect) < 0.01, "2 deg cone at 75 deg FOV on 720 p = %.2f px (expected %.2f)" % [r_hip, expect])
	cam.fov = 50.0
	var r_ads: float = xh.cone_to_pixels(2.0, cam, scr)
	check(r_ads > r_hip * 1.4, "ADS zoom (50 deg FOV) draws the same cone bigger in pixels (%.1f vs %.1f px)" % [r_ads, r_hip])
	cam.free()
	var ar := WeaponDB.get_weapon("m4")
	w.equip(w._find_slot("m4"))
	await _phys(40)
	var hip_cone: float = w.current_spread_deg()
	w.aiming = true
	var ads_cone: float = w._current_spread(ar)
	w.aiming = false
	check(absf(ads_cone - hip_cone * ar.ads_spread_mult) < 1e-4, "ADS cone %.3f = hip %.3f x ads_spread_mult" % [ads_cone, hip_cone])
	player.crouching = true
	var crouch_cone: float = w._current_spread(ar)
	player.crouching = false
	check(crouch_cone < hip_cone, "crouching tightens the cone (%.3f < %.3f)" % [crouch_cone, hip_cone])

	# ---- 4. third person: the shoulder camera's crosshair
	player.set_third_person(true)
	await _phys(6)
	check(player.third_person, "third person on")
	await _accuracy_pass(["pistol", "shotgun", "m4", "smg"], "3P", [3.0, 10.0, 50.0, 150.0], [0.0, 5.0])

	var keys := worst.keys()
	keys.sort()
	for k in keys:
		info("worst %-14s %.5f mrad" % [k, worst[k]])
	print("RESULT  failures=%d" % fails)
	quit(1 if fails > 0 else 0)

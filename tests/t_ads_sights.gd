extends SceneTree
## Aim-down-sights truth, for every gun in WeaponDB (Kuptchi pack: M1911 notch, Micro Uzi aperture, M4 aperture,
## Remington 870 bead):
##  1. Sight picture: at full ADS the REAR sight point (aperture centre / notch blade tops / bead line over the
##     receiver, GunMesh meta "sight_rear"), the FRONT post tip ("sight_front") and the screen centre are collinear:
##     both project within MAX_PX of the centre at 1280x720 and 1920x1080, at the gun's ADS FOV and at 40 / 75 deg.
##     (M4: the aperture centre is 7.8 mm above the front post tip; a sight line drawn parallel to the bore through
##     the front tip put the aperture high above the post and the eye on the solid sight base.)
##  2. Impact truth: with spread zeroed, a round fired in ADS at a wall 10 / 25 / 50 / 100 m away lands on the screen
##     centre (= on the front post, in the aperture) within MAX_PX and within 1 cm at 25 m; hip fire lands on the
##     crosshair centre too.
##  3. Muzzle truth: every Bullet starts at the visible gun's muzzle (<= 2 cm, hip and ADS) and its tracer leaves
##     from that muzzle (follow_muzzle).
##  4. Crosshair: fully visible at the hip, gone at full ADS (Crosshair.ads_alpha), back after leaving ADS.
## Headless: numeric checks only. Under xvfb it also saves renders (ADS sight picture at 25 m with the impact ringed
## in green and the screen centre ticked in magenta, plus the hip view with the crosshair):
##   xvfb-run -a -s '-screen 0 1920x1080x24' godot --path . --script res://tests/t_ads_sights.gd -- /abs/out [WxH] [ids...]

const MAX_PX := 2.0
const DISTANCES := [10.0, 25.0, 50.0, 100.0]
const SIZES := [Vector2(1280, 720), Vector2(1920, 1080)]
const EYE_Y := 1.62

var fails := 0
var out_dir := ""
var player: Player
var w: WeaponController
var wall: StaticBody3D
var results: Array = []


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


func _frames(n: int) -> void:
	for _i in n:
		await process_frame


func _phys(n: int) -> void:
	for _i in n:
		await physics_frame


func _rendering() -> bool:
	return DisplayServer.get_name() != "headless" and out_dir != ""


## Pixel offset of world point p from the screen centre for camera transform ct, vertical fov, screen size.
static func px_off(ct: Transform3D, fov: float, size: Vector2, p: Vector3) -> Vector2:
	var lp := ct.affine_inverse() * p
	var depth := -lp.z
	if depth <= 0.0:
		return Vector2(INF, INF)
	var k := (size.y * 0.5) / tan(deg_to_rad(fov) * 0.5)
	return Vector2(lp.x, -lp.y) / depth * k


func _scene() -> void:
	var floor_body := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(400, 1, 400)
	cs.shape = box
	floor_body.add_child(cs)
	floor_body.position = Vector3(0, -0.5, 0)
	root.add_child(floor_body)
	var ground := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(400, 400)
	ground.mesh = pm
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.35, 0.5, 0.25)
	ground.material_override = gm
	root.add_child(ground)
	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-50, 30, 0)
	root.add_child(light)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.62, 0.72, 0.85)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.7, 0.7, 0.72)
	env.ambient_light_energy = 0.9
	var we := WorldEnvironment.new()
	we.environment = env
	root.add_child(we)
	# target wall: a pale board with a black bullseye, moved to each test distance
	wall = StaticBody3D.new()
	wall.collision_layer = 1
	var wcs := CollisionShape3D.new()
	var wbox := BoxShape3D.new()
	wbox.size = Vector3(8.0, 8.0, 0.2)
	wcs.shape = wbox
	wall.add_child(wcs)
	var board := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(8.0, 8.0, 0.2)
	board.mesh = bm
	var bmat := StandardMaterial3D.new()
	bmat.albedo_color = Color(0.86, 0.84, 0.78)
	board.material_override = bmat
	wall.add_child(board)
	for r in [[1.2, Color(0.1, 0.1, 0.1)], [0.8, Color(0.86, 0.84, 0.78)], [0.45, Color(0.1, 0.1, 0.1)], [0.12, Color(0.85, 0.1, 0.1)]]:
		var disc := MeshInstance3D.new()
		var cm := CylinderMesh.new()
		cm.top_radius = float(r[0])
		cm.bottom_radius = float(r[0])
		cm.height = 0.01
		disc.mesh = cm
		var dm := StandardMaterial3D.new()
		dm.albedo_color = r[1]
		disc.material_override = dm
		disc.rotation_degrees.x = 90.0
		disc.position = Vector3(0, 0, 0.1 + 0.005 + 0.002 * float(r[0] < 1.0) + 0.002 * float(r[0] < 0.6) + 0.002 * float(r[0] < 0.2))
		wall.add_child(disc)
	root.add_child(wall)


func _place_wall(dist: float) -> void:
	var cam_t := player.camera.global_transform
	wall.global_position = Vector3(cam_t.origin.x, cam_t.origin.y, cam_t.origin.z - dist - 0.1)


## Holds the view level and drives the controller by hand (headless has no mouse capture): aim = ADS on/off.
func _hold(aim: bool, frames: int) -> void:
	var wd := w.weapon_data()
	for _i in frames:
		player.look_pitch = 0.0
		player.head.rotation_degrees.x = 0.0
		player.rotation.y = 0.0
		w.aiming = aim
		w._mouse_rel = Vector2.ZERO
		w._update_timers(1.0 / 60.0, wd)   # muzzle flash off, cooldowns
		w._update_viewmodel(1.0 / 60.0, wd)
		w._update_recoil(1.0 / 60.0, wd)
		await process_frame


## Holds the arms clip still for two frames so the gun (a BoneAttachment3D, which follows the hand bone a frame
## late) and the ADS correction describe the same pose when measured; the rendered frame is consistent anyway.
func _freeze() -> void:
	if w._hands != null:
		w._hands.set_process(false)
	await process_frame
	await process_frame


func _unfreeze() -> void:
	if w._hands != null:
		w._hands.set_process(true)


## [front, rear] sight points in the world as the gun is posed now (live gun bones when the viewmodel offers it).
func _sight_pts(g: Node3D, model: Node3D) -> Array:
	if w._hands != null and w._hands.has_method("sight_points_global"):
		var d: Dictionary = w._hands.sight_points_global()
		return [d["front"], d["rear"]]
	return [model.global_transform * (g.get_meta("sight_front") as Vector3),
		model.global_transform * (g.get_meta("sight_rear", g.get_meta("sight_front")) as Vector3)]


func _new_bullets(before: Dictionary) -> Array:
	var out: Array = []
	var parent: Node = current_scene if current_scene != null else root
	for c in parent.get_children():
		if c is Bullet and not before.has(c.get_instance_id()):
			out.append(c)
	return out


func _bullet_ids() -> Dictionary:
	var d := {}
	var parent: Node = current_scene if current_scene != null else root
	for c in parent.get_children():
		if c is Bullet:
			d[c.get_instance_id()] = true
	return d


## One shot; returns {ct, fov, muzzle, bullets, impact} (camera at the moment of the shot, recoil comes after).
func _shoot(wd: WeaponData) -> Dictionary:
	var ct := player.camera.global_transform
	var fov := player.camera.fov
	var muzzle := w._muzzle.global_position if w._muzzle != null else Vector3.INF
	var before := _bullet_ids()
	Bullet.impact_log.clear()
	w._fire_shot(wd)
	var bullets := _new_bullets(before)
	var origins: Array = []
	var follows := true
	for b in bullets:
		origins.append((b as Bullet)._origin)
		follows = follows and (b as Bullet)._follow == w._muzzle
	var guard := 0
	while Bullet.impact_log.size() < wd.pellets and guard < 120:
		await physics_frame
		guard += 1
	var impact := Vector3.INF
	if Bullet.impact_log.size() > 0:
		impact = Bullet.impact_log[0]
	return {"ct": ct, "fov": fov, "muzzle": muzzle, "origins": origins, "follows": follows, "impact": impact}


## Render only: a shot frozen right after it leaves (slow motion), so the tracer is seen starting at the barrel.
func _tracer_frame(wd: WeaponData, name: String) -> void:
	if not _rendering():
		return
	Bullet.impact_log.clear()
	Engine.time_scale = 0.02
	w._fire_shot(wd)
	await process_frame
	await process_frame
	await _save(name, [])
	Engine.time_scale = 1.0
	var guard := 0
	while Bullet.impact_log.size() < wd.pellets and guard < 120:
		await physics_frame
		guard += 1


func _save(name: String, marks: Array) -> void:
	if not _rendering():
		return
	await RenderingServer.frame_post_draw
	var img := root.get_viewport().get_texture().get_image()
	var c := img.get_size() / 2
	# clean close-up of the sight picture (no marks): +-48 px around the centre, 8x
	var close := img.get_region(Rect2i(c - Vector2i(48, 48), Vector2i(96, 96)))
	close.resize(768, 768, Image.INTERPOLATE_NEAREST)
	close.save_png("%s/%s_close.png" % [out_dir, name])
	for m in marks:
		var p: Vector2 = m[0]
		var col: Color = m[1]
		var rad: int = int(m[2])
		if not is_finite(p.x):
			continue
		var q := Vector2i(c) + Vector2i(roundi(p.x), roundi(p.y))
		if rad <= 0:   # tick cross
			for d in range(-12, 13):
				if absi(d) < 4:
					continue
				for img_p in [Vector2i(q.x + d, q.y), Vector2i(q.x, q.y + d)]:
					if Rect2i(Vector2i.ZERO, img.get_size()).has_point(img_p):
						img.set_pixelv(img_p, col)
		else:   # ring
			for a in 96:
				var t := TAU * a / 96.0
				var img_p := q + Vector2i(roundi(cos(t) * rad), roundi(sin(t) * rad))
				if Rect2i(Vector2i.ZERO, img.get_size()).has_point(img_p):
					img.set_pixelv(img_p, col)
	img.save_png("%s/%s.png" % [out_dir, name])
	var half := img.get_size().y / 6
	var crop := img.get_region(Rect2i(c - Vector2i(half, half), Vector2i(half * 2, half * 2)))
	crop.resize(720, 720, Image.INTERPOLATE_NEAREST)
	crop.save_png("%s/%s_zoom.png" % [out_dir, name])
	print("SAVED %s/%s.png" % [out_dir, name])


func _run() -> void:
	var a := OS.get_cmdline_user_args()
	var ids: Array = WeaponDB.ids()
	var tag := ""
	if a.size() > 0:
		out_dir = a[0]
		DirAccess.make_dir_recursive_absolute(out_dir)
	if a.size() > 1 and "x" in a[1]:
		var wh := a[1].split("x")
		if DisplayServer.get_name() != "headless":
			root.size = Vector2i(int(wh[0]), int(wh[1]))
			tag = "_" + a[1]
		a = a.slice(2)
	else:
		a = a.slice(1)
	if a.size() > 0:
		ids = a
	Bullet.log_impacts = true
	_scene()
	player = (load("res://scenes/player/player.tscn") as PackedScene).instantiate()
	player.name = "1"
	player.position = Vector3(0, 0.2, 0)
	root.add_child(player)
	await _frames(20)
	w = player.weapons
	w.realism_enabled = false   # sight / impact geometry against the exact screen centre (free aim: t_handling)
	var xh: Control = player.get("_crosshair")
	for id in ids:
		w.give_weapon(str(id))
	for id in ids:
		var sid := str(id)
		var wd: WeaponData = WeaponDB.get_weapon(sid)
		w.equip(w.weapon_ids().find(sid))
		var guard := 0
		while w.state != WeaponController.State.READY and guard < 600:
			await process_frame
			guard += 1
		w.set_process(false)
		player.inventory[wd.caliber] = 999
		var keep := [wd.spread_deg, wd.move_spread_deg]
		wd.spread_deg = 0.0
		wd.move_spread_deg = 0.0
		var g := w._gun
		var model := g.get_node("Model") as Node3D
		var has_rear := g.has_meta("sight_rear")
		check(has_rear, "[%s] gun carries its rear sight point (kind %s)" % [sid, str(g.get_meta("sight_kind", "-"))])

		# ---------------- hip: crosshair shown, round from the muzzle onto the crosshair centre
		await _hold(false, 40)
		check(xh != null and xh.visible and xh.has_method("ads_alpha") and float(xh.ads_alpha()) > 0.99,
			"[%s] hip: crosshair shown (alpha %.2f)" % [sid, float(xh.ads_alpha()) if xh != null and xh.has_method("ads_alpha") else -1.0])
		_place_wall(25.0)
		await _phys(2)
		var hs := await _shoot(wd)
		var hip_ok := not (hs["origins"] as Array).is_empty()
		for o in hs["origins"]:
			hip_ok = hip_ok and (o as Vector3).distance_to(hs["muzzle"]) <= 0.02
		check(hip_ok, "[%s] hip: every bullet starts at the gun's muzzle (%s vs muzzle %s)" % [sid, str(hs["origins"].slice(0, 1)), str(hs["muzzle"])])
		check(bool(hs["follows"]), "[%s] hip: the tracer leaves from the muzzle (follows it)" % sid)
		var hoff := px_off(hs["ct"], hs["fov"], Vector2(1280, 720), hs["impact"])
		check(hoff.length() <= MAX_PX, "[%s] hip: 25 m impact on the crosshair centre (%.2f px at 720p)" % [sid, hoff.length()])
		var muzzle_px := px_off(hs["ct"], hs["fov"], Vector2(1280, 720), hs["muzzle"])
		info("[%s] hip muzzle on screen at %s px from centre (720p), %.3f m from the eye" % [sid, str(muzzle_px.round()), (hs["muzzle"] as Vector3).distance_to((hs["ct"] as Transform3D).origin)])
		if _rendering():
			await _hold(false, 60)
			if sid == str(ids[0]):
				await _save("%s_hip_crosshair%s" % [sid, tag], [])
			await _tracer_frame(wd, "%s_hip_tracer%s" % [sid, tag])
		await _hold(false, 60)

		# ---------------- ADS
		await _hold(true, 60)
		check(w.ads_amount() >= 0.999, "[%s] fully aimed (ads %.2f)" % [sid, w.ads_amount()])
		check(xh != null and xh.has_method("ads_alpha") and float(xh.ads_alpha()) <= 0.0,
			"[%s] ADS: crosshair hidden (alpha %.2f)" % [sid, float(xh.ads_alpha()) if xh != null and xh.has_method("ads_alpha") else -1.0])
		await _freeze()
		var ct := player.camera.global_transform
		var pts := _sight_pts(g, model)
		_unfreeze()
		var front: Vector3 = pts[0]
		var rear: Vector3 = pts[1]
		var eye_rear := -(ct.affine_inverse() * rear).z
		var eye_front := -(ct.affine_inverse() * front).z
		info("[%s] ADS: rear sight %.3f m and front tip %.3f m in front of the eye (ADS fov %.0f)" % [sid, eye_rear, eye_front, player.camera.fov])
		check(eye_rear > player.camera.near + 0.01 and eye_front > eye_rear, "[%s] ADS: rear sight in front of the eye and behind the front sight" % sid)
		var rec := {"id": sid, "kind": str(g.get_meta("sight_kind", "-"))}
		for fov in [player.camera.fov, 40.0, 75.0]:
			for size in SIZES:
				var ro := px_off(ct, fov, size, rear)
				var fo := px_off(ct, fov, size, front)
				var lim: float = MAX_PX * size.y / 720.0   # 2 px at 720p = the same angle at 1080p
				check(ro.length() <= lim and fo.length() <= lim,
					"[%s] ADS %dx%d fov %.0f: rear sight %.2f px, front tip %.2f px from the screen centre" % [sid, size.x, size.y, fov, ro.length(), fo.length()])
				if fov == player.camera.fov and size == SIZES[0]:
					rec["rear_px"] = ro
					rec["front_px"] = fo
		for dist in DISTANCES:
			if dist > wd.max_range:
				info("[%s] %d m is past the gun's range (%.0f m): no impact expected" % [sid, int(dist), wd.max_range])
				continue
			_place_wall(dist)
			await _hold(true, 30)
			var s := await _shoot(wd)
			var ok := not (s["origins"] as Array).is_empty()
			for o in s["origins"]:
				ok = ok and (o as Vector3).distance_to(s["muzzle"]) <= 0.02
			check(ok and bool(s["follows"]), "[%s] ADS %d m: bullet starts at the muzzle, tracer follows it" % [sid, int(dist)])
			var cto: Transform3D = s["ct"]
			var io := px_off(cto, s["fov"], Vector2(1280, 720), s["impact"])
			var io2 := px_off(cto, s["fov"], Vector2(1920, 1080), s["impact"])
			# metres between the impact and the point under the sights (the centre ray at the impact's depth)
			var lp := cto.affine_inverse() * (s["impact"] as Vector3)
			var miss_m := Vector2(lp.x, lp.y).length()
			check(io.length() <= MAX_PX and io2.length() <= MAX_PX * 1.5 and (dist != 25.0 or miss_m <= 0.01),
				"[%s] ADS %d m: impact on the sights (%.2f px @720p, %.2f px @1080p, %.1f mm off the sight line)" % [sid, int(dist), io.length(), io2.length(), miss_m * 1000.0])
			rec["impact_%d" % int(dist)] = [io.length(), miss_m * 1000.0]
			if dist == 25.0:
				# re-settle after the shot (recoil, the gun's own fire clip), then the sights must still be on the
				# centre: the 870 Fire clip leaves the gun's Main bone a few mm off its rest pose
				await _hold(true, 90)
				var settle := 0
				while w._hands != null and str(w._hands.current_arms_anim()).begins_with("fire") and settle < 400:
					await _hold(true, 10)
					settle += 10
				await _hold(true, 20)
				await _freeze()
				var ct2 := player.camera.global_transform
				var pts2 := _sight_pts(g, model)
				_unfreeze()
				var fo2 := px_off(ct2, player.camera.fov, Vector2(1280, 720), pts2[0])
				var ro2 := px_off(ct2, player.camera.fov, Vector2(1280, 720), pts2[1])
				check(fo2.length() <= MAX_PX and ro2.length() <= MAX_PX, "[%s] ADS after a shot: sights still on the centre (rear %.2f px, front %.2f px)" % [sid, ro2.length(), fo2.length()])
				if _rendering():
					# the sight picture with the hole the round just made (green ring) and the screen centre (magenta)
					var ip := px_off(ct2, player.camera.fov, Vector2(root.size), s["impact"])
					await _save("%s_ads_25m%s" % [sid, tag], [[Vector2.ZERO, Color(1, 0, 1), 0], [ip, Color(0.1, 1.0, 0.2), 9]])
					await _hold(true, 60)
					await _tracer_frame(wd, "%s_ads_tracer%s" % [sid, tag])
		results.append(rec)

		# ---------------- leave ADS: the crosshair returns
		await _hold(false, 60)
		check(float(xh.ads_alpha()) > 0.99 if xh != null and xh.has_method("ads_alpha") else false, "[%s] back at the hip: crosshair shown again" % sid)
		wd.spread_deg = keep[0]
		wd.move_spread_deg = keep[1]
		w.set_process(true)
	print("---- summary (720p, ADS fov): rear / front px from centre, impact px / mm off at 10/25/50/100 m")
	for r in results:
		var line := "  %-8s %-9s rear %5.2f px  front %5.2f px  impacts" % [r["id"], r["kind"], (r.get("rear_px", Vector2.INF) as Vector2).length(), (r.get("front_px", Vector2.INF) as Vector2).length()]
		for d in DISTANCES:
			var k := "impact_%d" % int(d)
			if r.has(k):
				line += "  %dm %.2fpx/%.1fmm" % [int(d), float(r[k][0]), float(r[k][1])]
		print(line)
	print("---- t_ads_sights: %d FAIL" % fails)
	quit(1 if fails > 0 else 0)

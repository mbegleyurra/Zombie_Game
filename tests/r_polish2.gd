extends SceneTree
## Polish-2 renders (tester run 8: culverts, slope shading, creek water, wheat) - needs a renderer:
##   xvfb-run -a -s '-screen 0 1280x720x24' godot --path . --script res://tests/r_polish2.gd -- /abs/outdir [names...]
## Day = 10:30, dusk = 17:40 (DayNight paused), player eye height 1.7 m unless named aerial.

var out := "/tmp/polish2"
var only: Array = []
var world: Node3D
var cam: Camera3D
var dn: Node
var t2


func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	if a.size() > 0:
		out = a[0]
	for i in range(1, a.size()):
		only.append(a[i])
	DirAccess.make_dir_recursive_absolute(out)
	_run.call_deferred()


func H(x: float, z: float) -> float:
	return float(world.get_height(x, z))


func _shot_abs(name: String, pos: Vector3, look: Vector3, fov: float = 70.0) -> void:
	if not only.is_empty() and not only.has(name):
		return
	cam.fov = fov
	cam.global_position = pos
	cam.look_at(look, Vector3.UP)
	for i in 6:
		await process_frame
	root.get_viewport().get_texture().get_image().save_png("%s/%s.png" % [out, name])
	print("SAVED %s cam %s -> %s" % [name, pos.snapped(Vector3.ONE * 0.1), look.snapped(Vector3.ONE * 0.1)])


func _shot(name: String, x: float, z: float, up: float, lx: float, lz: float, look_up: float, fov: float = 70.0) -> void:
	await _shot_abs(name, Vector3(x, H(x, z) + up, z), Vector3(lx, H(lx, lz) + look_up, lz), fov)


func _time(h: float) -> void:
	if dn != null:
		if dn.has_method("set_time"):
			dn.call("set_time", h)
		else:
			dn.set("time_hours", h)
		dn.set("paused", true)
	for i in 4:
		await process_frame


func _run() -> void:
	var w: Node3D = (load("res://scenes/world/world.tscn") as PackedScene).instantiate()
	w.baked_scene = w.WORLD2_SCENE
	w.name = "World"
	root.add_child(w)
	w.build(0)
	world = w
	t2 = load("res://tools/worldgen2/w2_terrain.gd").new()
	cam = Camera3D.new()
	cam.far = 1500.0
	root.add_child(cam)
	cam.current = true
	dn = w.get_node_or_null("DayNight")
	await _time(10.5)
	for i in 10:
		await physics_frame
	# ---- culverts (east road x = 211 crossing, faces 8 m either side; orchard road crossing at (236, 47))
	var cul: Array = w.find_children("Culvert_*", "Node3D", true, false)
	for cv in cul:
		var ax: Array = cv.get_meta("axis", [])
		var faces: Array = cv.get_meta("faces", [8.0, 8.0])
		if ax.is_empty():
			continue
		var c: Vector2 = ax[0]
		var d: Vector2 = ax[1]
		var nrm := Vector2(-d.y, d.x)
		var tag: String = str(cv.get_meta("road", cv.name))
		var e: Vector2 = c + d * float(faces[1])
		var yb: float = H(e.x + d.x * 1.5, e.y + d.y * 1.5)
		# in the creek bed downstream, looking at the headwall (eye height over the bed)
		var fp: Vector2 = e + d * 11.0 + nrm * 1.2
		await _shot_abs("c_%s_front" % tag, Vector3(fp.x, yb + 1.7, fp.y), Vector3(e.x, yb + 1.0, e.y), 65.0)
		# from the road shoulder, looking down over the embankment at the headwall and the creek
		var sp: Vector2 = c + nrm * 5.5 + d * 4.0
		await _shot("c_%s_from_road" % tag, sp.x, sp.y, 1.7, e.x + d.x * 6.0, e.y + d.y * 6.0, -1.0, 70.0)
		# from the valley beside the creek, looking along the embankment
		var vp: Vector2 = c + d * 20.0 + nrm * 16.0
		await _shot("c_%s_side" % tag, vp.x, vp.y, 1.7, c.x, c.y, -1.0, 65.0)
		# aerial
		var ap: Vector2 = c + d * 24.0 + nrm * 18.0
		await _shot_abs("c_%s_aerial" % tag, Vector3(ap.x, H(c.x, c.y) + 22.0, ap.y), Vector3(c.x, H(c.x, c.y) - 1.5, c.y), 60.0)
	# ---- slopes: the south road ridge cut (deepest cut ~3.8 m at z ~ 285) and the creek fill on the east road
	for tm in [[10.5, "day"], [17.6, "dusk"]]:
		await _time(float(tm[0]))
		var sfx: String = tm[1]
		await _shot("s_ridge_cut_road_%s" % sfx, 2.0, 262.0, 1.7, 0.0, 300.0, 0.6, 70.0)
		await _shot("s_ridge_cut_bank_%s" % sfx, 3.0, 284.0, 1.7, -14.0, 287.0, 1.2, 70.0)
		await _shot("s_creek_fill_road_%s" % sfx, 198.0, 3.5, 1.7, 226.0, 9.0, -2.0, 70.0)
		await _shot("s_creek_fill_valley_%s" % sfx, 226.0, 22.0, 1.7, 211.0, 4.0, 0.0, 70.0)
	await _time(10.5)
	# ---- creek water close (a stretch away from the roads)
	var s0 := 95.0
	var p0: Vector2 = t2.creek_point(s0)
	var d0: Vector2 = t2.creek_dir(s0)
	var sd0 := Vector2(-d0.y, d0.x)
	var lpos: Vector2 = p0 + sd0 * 2.6 - d0 * 4.0
	await _shot_abs("w_creek_close", Vector3(lpos.x, t2.water_h(s0) + 1.6, lpos.y), Vector3(p0.x + d0.x * 8.0, t2.water_h(s0) - 0.1, p0.y + d0.y * 8.0), 70.0)
	var bpos: Vector2 = p0 + sd0 * 6.0 - d0 * 6.0
	await _shot("w_creek_bank", bpos.x, bpos.y, 1.7, p0.x + d0.x * 12.0, p0.y + d0.y * 12.0, -0.6, 70.0)
	await _time(17.6)
	await _shot_abs("w_creek_close_dusk", Vector3(lpos.x, t2.water_h(s0) + 1.6, lpos.y), Vector3(p0.x + d0.x * 8.0, t2.water_h(s0) - 0.1, p0.y + d0.y * 8.0), 70.0)
	await _time(10.5)
	# ---- wheat (the field nearest the north road)
	var best := INF
	var fab := AABB()
	for f in w.find_children("Field_*_wheat", "Node3D", true, false):
		var cm: MeshInstance3D = f.get_node_or_null("Crop")
		if cm != null and cm.mesh != null:
			var ab: AABB = cm.global_transform * cm.get_aabb()
			var dd: float = Vector2(ab.get_center().x, ab.get_center().z).distance_to(Vector2(30, -240))
			if dd < best:
				best = dd
				fab = ab
	var fc := fab.get_center()
	var co := Vector2(fab.position.x, fab.position.z)
	await _shot("f_wheat_eye_corner", co.x - 3.0, co.y - 3.0, 1.7, fc.x, fc.z, 0.4, 70.0)
	await _shot("f_wheat_eye_edge", co.x - 1.6, co.y + 6.0, 1.7, co.x + 0.4, co.y + 30.0, 0.3, 70.0)
	await _shot("f_wheat_eye_close", co.x - 1.4, co.y + 10.0, 1.7, co.x + 6.0, co.y + 12.0, 0.0, 70.0)
	await _shot_abs("f_wheat_aerial_edge", Vector3(co.x - 16.0, H(co.x, co.y) + 20.0, co.y - 10.0), Vector3(co.x + 10.0, H(co.x, co.y), co.y + 14.0), 60.0)
	await _time(17.6)
	await _shot("f_wheat_eye_corner_dusk", co.x - 3.0, co.y - 3.0, 1.7, fc.x, fc.z, 0.4, 70.0)
	print("R_POLISH2 DONE")
	quit(0)

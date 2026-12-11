extends SceneTree
## Dead Acres 2 terrain-3 renders (needs a renderer: xvfb-run, NOT --headless; no camera light, sun at 10:30):
##   xvfb-run -a -s '-screen 0 1280x720x24' godot --path . --script res://tests/r_w2_terrain3.gd -- /abs/outdir [names...]
## Creek channel + culverts (close and from the road), a suburban street climbing a rise, ground shading on a cut
## and a ridge, wheat / corn field edges, a door with steps, aerial views.

var out := "/tmp/w2_terrain3"
var only: Array = []
var world: Node3D
var cam: Camera3D
var t2   # terrain designer copy (creek geometry)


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


func _shot_abs(name: String, pos: Vector3, look: Vector3, fov: float = 65.0) -> void:
	if not only.is_empty() and not only.has(name):
		return
	cam.fov = fov
	cam.global_position = pos
	cam.look_at(look, Vector3.UP)
	for i in 5:
		await process_frame
	root.get_viewport().get_texture().get_image().save_png("%s/%s.png" % [out, name])
	print("SAVED %s cam %s -> %s" % [name, pos.snapped(Vector3.ONE * 0.1), look.snapped(Vector3.ONE * 0.1)])


func _shot(name: String, x: float, z: float, up: float, lx: float, lz: float, look_up: float, fov: float = 65.0) -> void:
	await _shot_abs(name, Vector3(x, H(x, z) + up, z), Vector3(lx, H(lx, lz) + look_up, lz), fov)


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
	var dn = w.get_node_or_null("DayNight")
	if dn != null:
		dn.set("time_hours", 10.5)
		dn.set("paused", true)
	for i in 10:
		await physics_frame
	var env: Environment = dn.env if dn != null else null
	# ---- creek: a stretch well away from the roads, from the bank and low over the water
	var s0 := 95.0
	var p0: Vector2 = t2.creek_point(s0)
	var d0: Vector2 = t2.creek_dir(s0)
	var sd0 := Vector2(-d0.y, d0.x)
	var cpos: Vector2 = p0 + sd0 * 5.5 - d0 * 6.0
	await _shot("10_creek_bank", cpos.x, cpos.y, 1.7, p0.x + d0.x * 10.0, p0.y + d0.y * 10.0, -0.3, 70.0)
	var lpos: Vector2 = p0 + sd0 * 1.9 - d0 * 3.0
	await _shot_abs("11_creek_low", Vector3(lpos.x, t2.water_h(s0) + 0.0 + H(lpos.x, lpos.y) - H(lpos.x, lpos.y) + 0.9, lpos.y), Vector3(p0.x + d0.x * 14.0, t2.water_h(s0) - 0.2, p0.y + d0.y * 14.0), 70.0)
	await _shot("12_creek_above", p0.x + sd0.x * 12.0, p0.y + sd0.y * 12.0, 9.0, p0.x, p0.y, 0.0, 60.0)
	# ---- culverts: in front of each headwall, and from the road shoulder above
	var ci := 0
	var creek: Node = w.find_child("Creek", true, false)
	for cv in (creek.get_children() if creek != null else []):
		if not str(cv.name).begins_with("Culvert_"):
			continue
		var faces: Array = cv.get_meta("faces", [12.0, 12.0])
		var mi: MeshInstance3D = cv.get_node_or_null("Mesh")
		if mi == null:
			continue
		# crossing point / creek direction from the designer (same lines as the bake)
		var best := INF
		var bs := 0.0
		var cc: Vector3 = mi.global_transform * mi.get_aabb().get_center()
		var sc: Vector2 = t2.creek_closest(cc.x, cc.z)
		bs = sc.y
		var dc: Vector2 = t2.creek_dir(bs)
		var cpt: Vector2 = t2.creek_point(bs)
		best = best
		for k in 2:
			var sg: float = -1.0 if k == 0 else 1.0
			# the crossing is between the two faces; walk from the mesh centre to the face along the creek
			var face: Vector2 = Vector2(cc.x, cc.z) + dc * sg * (float(faces[k]) - (Vector2(cc.x, cc.z) - cpt).length() * 0.0)
			var fs: Vector2 = t2.creek_closest(face.x, face.y)
			var e: Vector2 = t2.creek_point(fs.y)
			var front: Vector2 = e + dc * sg * 9.0 + Vector2(-dc.y, dc.x) * 2.5
			await _shot("2%d_culvert_%d_%s" % [ci, ci, "up" if k == 0 else "down"], front.x, front.y, 1.6, e.x, e.y, 0.8, 62.0)
		ci += 1
	# from the east road shoulder over the creek fill, looking down at the culvert and the creek
	var ce: Vector2 = Vector2(213.0, 0.0)
	for L in t2.lines:
		pass
	await _shot("25_culvert_from_road", 216.0, -6.0, 1.7, 212.0, 18.0, -3.0, 70.0)
	await _shot("26_creek_from_road", 196.0, -3.0, 1.7, 230.0, 30.0, -2.0, 70.0)
	# ---- suburb street climbing a rise (the steepest avenue continuation) and the ring road
	await _shot("30_suburb_climb", -128.0, -121.5, 1.7, -185.0, -121.5, 1.0, 65.0)
	await _shot("31_suburb_climb_down", -183.0, -118.5, 1.7, -126.0, -118.5, 0.5, 65.0)
	await _shot("32_ring_rolling", -186.5, 175.0, 1.7, -186.5, -60.0, 1.0, 60.0)
	await _shot("33_suburb_aerial", -230.0, -40.0, 45.0, -150.0, -120.0, 0.0, 60.0)
	# ---- ground shading: the south road ridge cut, the ridge from the side, a fill bank
	# the steepest open bank outside the town (cut / fill / ridge flank), framed from 14 m downhill-side
	var best_s := 0.0
	var best_p := Vector2.ZERO
	var best_n := Vector2.ZERO
	var zz := -290.0
	while zz < 290.0:
		var xx := -290.0
		while xx < 290.0:
			if maxf(absf(xx), absf(zz)) > 192.0 and t2.creek_closest(xx, zz).x > 8.0:
				var gx: float = H(xx + 1.0, zz) - H(xx - 1.0, zz)
				var gz: float = H(xx, zz + 1.0) - H(xx, zz - 1.0)
				var sl: float = Vector2(gx, gz).length() * 0.5
				if sl > best_s:
					best_s = sl
					best_p = Vector2(xx, zz)
					best_n = -Vector2(gx, gz).normalized()
			xx += 3.0
		zz += 3.0
	print("steepest bank %.0f %% at %s" % [best_s * 100.0, best_p])
	var cp3: Vector2 = best_p + best_n * 14.0 + Vector2(-best_n.y, best_n.x) * 6.0
	await _shot("40_steep_bank", cp3.x, cp3.y, 1.8, best_p.x, best_p.y, 0.0, 65.0)
	await _shot("43_ridge_cut_road", 2.0, 300.0, 2.0, 0.0, 265.0, 0.5, 65.0)
	await _shot("41_ridge_side", 60.0, 250.0, 6.0, 0.0, 285.0, 1.0, 60.0)
	await _shot("42_valley_lush", 170.0, -40.0, 12.0, 220.0, -110.0, 0.0, 60.0)
	# ---- field edges (wheat / corn): the nearest of each kind
	var fields: Node = w.find_child("Fields", true, false)
	var done := {}
	for f in (fields.get_children() if fields != null else []):
		var nm := str(f.name)
		var kind := "wheat" if nm.ends_with("wheat") else ("corn" if nm.ends_with("corn") else "")
		if kind == "" or done.has(kind):
			continue
		var crop: MeshInstance3D = f.get_node_or_null("Crop")
		if crop == null or crop.mesh == null:
			continue
		var ab: AABB = crop.global_transform * crop.get_aabb()
		var c2 := Vector2(ab.get_center().x, ab.get_center().z)
		var corner := Vector2(ab.position.x, ab.position.z)
		var cam_p: Vector2 = corner + Vector2(-6.0, -6.0)
		await _shot("5%d_field_%s_edge" % [done.size(), kind], cam_p.x, cam_p.y, 1.7, c2.x, c2.y, -1.0, 65.0)
		done[kind] = true
	# ---- doors with steps (House_60, the worst lip of run 7, and the building with the tallest steps)
	for hn in ["House_60", "House_47"]:
		var hb: Node3D = w.find_child(hn, true, false)
		if hb != null:
			var h2: Node3D = hb.get_node_or_null(hn)
			if h2 == null:
				h2 = hb
			var ents: Array = h2.get_meta("entrances", [])
			if not ents.is_empty():
				var o: Vector3 = ents[0][0]
				var i: Vector3 = ents[0][1]
				var dir := (o - i)
				dir.y = 0.0
				dir = dir.normalized()
				var side := Vector3(-dir.z, 0, dir.x)
				var cp: Vector3 = o + dir * 3.5 + side * 2.0
				await _shot_abs("60_door_%s" % hn, Vector3(cp.x, H(cp.x, cp.z) + 1.5, cp.z), (o + i) * 0.5 + Vector3(0, 0.5, 0), 60.0)
	var tallest: Node3D = null
	var tall_h := 0.0
	for st in w.find_children("Steps", "Node3D", true, false):
		var col: Node = st.get_node_or_null("Collision")
		if col == null:
			continue
		var n_s := col.get_child_count()
		if n_s > tall_h:
			tall_h = n_s
			tallest = st
	if tallest != null:
		var b2: Node3D = tallest.get_parent()
		var ents2: Array = b2.get_meta("entrances", [])
		for e2 in ents2:
			var o2: Vector3 = e2[0]
			var i2: Vector3 = e2[1]
			var dir2 := (o2 - i2)
			dir2.y = 0.0
			dir2 = dir2.normalized()
			var cp2: Vector3 = o2 + dir2 * 4.0 + Vector3(-dir2.z, 0, dir2.x) * 2.5
			await _shot_abs("61_steps_%s" % b2.name, Vector3(cp2.x, H(cp2.x, cp2.z) + 1.5, cp2.z), (o2 + i2) * 0.5, 60.0)
			break
	# ---- aerials (no fog)
	if env != null:
		env.fog_enabled = false
	await _shot("70_aerial_overview", 250.0, 330.0, 260.0, 0.0, -20.0, 0.0, 60.0)
	await _shot("71_aerial_east_creek", 330.0, 140.0, 120.0, 220.0, -20.0, 0.0, 60.0)
	print("R_W2_TERRAIN3 DONE")
	quit(0)

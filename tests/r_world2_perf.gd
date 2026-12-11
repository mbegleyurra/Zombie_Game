extends SceneTree
## Render-cost probe for the baked worlds (needs a renderer: xvfb-run, not --headless):
##   xvfb-run -a -s '-screen 0 1280x720x24' godot --path . --script res://tests/r_world2_perf.gd -- [2|1]
## Prints node count and, per viewpoint, draw calls / objects / primitives in frame and the frame time
## (llvmpipe software rendering in the VM: compare worlds, do not read the ms as real-GPU numbers).

var which := 2


func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	if a.size() > 0:
		which = int(a[0])
	_run.call_deferred()


func _count(n: Node) -> int:
	var c := 1
	for ch in n.get_children():
		c += _count(ch)
	return c


func _run() -> void:
	var w: Node3D = (load("res://scenes/world/world.tscn") as PackedScene).instantiate()
	if which == 2:
		w.baked_scene = w.WORLD2_SCENE
	root.add_child(w)
	w.build(0)
	var cam := Camera3D.new()
	cam.fov = 75
	cam.far = 1500
	root.add_child(cam)
	cam.current = true
	for i in 10:
		await process_frame
	print("PERF world=%d nodes=%d" % [which, _count(w)])
	var views: Array
	if which == 2:
		views = [["street_downtown", Vector3(4.5, 1.7, 55), Vector3(4.5, 1.6, -40)],
			["street_cross", Vector3(-52, 1.7, -4), Vector3(40, 1.5, -4)],
			["suburb", Vector3(-30, 1.7, -140), Vector3(-30, 1.5, -175)],
			["farm", Vector3(5, 1.8, -228), Vector3(30, 3, -260)],
			["inside_apartment", Vector3(-38, 1.7, -98.2), Vector3(-20, 1.7, -98.2)],
			["aerial_city", Vector3(160, 120, 200), Vector3(0, 0, 0)]]
		# a wheat field at eye level from its corner, and from 20 m up (nearest wheat field to the north road)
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
		if best < INF:
			var fc := fab.get_center()
			var co := Vector3(fab.position.x - 3.0, 0, fab.position.z - 3.0)
			co.y = float(w.get_height(co.x, co.z)) + 1.7
			views.append(["wheat_eye", co, Vector3(fc.x, float(w.get_height(fc.x, fc.z)) + 0.5, fc.z)])
			views.append(["wheat_aerial", Vector3(fab.position.x - 15.0, fc.y + 25.0, fc.z), fc])
	else:
		var sp: Vector3 = w.get_spawn_point(0)
		views = [["spawn", sp + Vector3(0, 1.0, 0), sp + Vector3(0, 1.0, -30)],
			["spawn_back", sp + Vector3(0, 1.0, 0), sp + Vector3(30, 1.0, 0)],
			["aerial", Vector3(160, 120, 200), Vector3(0, 0, 0)]]
	for v in views:
		cam.global_position = v[1]
		cam.look_at(v[2], Vector3.UP)
		for i in 4:
			await process_frame
		var t0 := Time.get_ticks_usec()
		var n := 6
		for i in n:
			await process_frame
		var ms: float = float(Time.get_ticks_usec() - t0) / 1000.0 / n
		var dc: int = RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)
		var ob: int = RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_OBJECTS_IN_FRAME)
		var pr: int = RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME)
		print("PERF world=%d view=%s draw_calls=%d objects=%d primitives=%d frame_ms=%.1f" % [which, v[0], dc, ob, pr, ms])
	quit(0)

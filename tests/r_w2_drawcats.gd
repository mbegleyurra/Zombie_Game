extends SceneTree
## Draw-call breakdown for a Dead Acres 2 viewpoint (needs a renderer):
##   xvfb-run -a -s '-screen 0 1280x720x24' godot --path . --script res://tests/r_w2_drawcats.gd -- [view]
## Loads the baked world like r_world2_perf, puts the camera at the view, then hides one category at a time and
## prints how many draw calls it costs (total minus total-without-it).

const VIEWS := {"suburb": [Vector3(-30, 1.7, -140), Vector3(-30, 1.5, -175)],
	"street_cross": [Vector3(-52, 1.7, -4), Vector3(40, 1.5, -4)],
	"street_downtown": [Vector3(4.5, 1.7, 55), Vector3(4.5, 1.6, -40)]}


func _initialize() -> void:
	_run.call_deferred()


func _cat(w: Node, gi: Node) -> String:
	var path := str(w.get_path_to(gi))
	var top := path.get_slice("/", 0).rstrip("0123456789").trim_suffix("_")
	if path.contains("/Furniture/"):
		return top + "/Furniture"
	for s in ["/Shell", "/Interior", "/Glass", "/Sign"]:
		if path.contains(s):
			return top + s
	if top == "Vegetation" or top == "KayKitForest":
		var n: Node = gi
		while n != null and n.get_parent() != null and String(n.get_parent().name) != top:
			n = n.get_parent()
		return top + "/" + str(n.get_meta("kind", "other")) if n != null else top
	return top


func _draws() -> int:
	for i in 3:
		await process_frame
	return int(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME))


func _run() -> void:
	var a := OS.get_cmdline_user_args()
	var view: String = a[0] if a.size() > 0 else "suburb"
	var w: Node3D = (load("res://scenes/world/world.tscn") as PackedScene).instantiate()
	w.baked_scene = w.WORLD2_SCENE
	root.add_child(w)
	w.build(0)
	var cam := Camera3D.new()
	cam.fov = 75
	cam.far = 1500
	root.add_child(cam)
	cam.current = true
	cam.global_position = VIEWS[view][0]
	cam.look_at(VIEWS[view][1], Vector3.UP)
	for i in 40:
		await process_frame
	var cats := {}
	for g in w.find_children("*", "GeometryInstance3D", true, false):
		var c := _cat(w, g)
		if not cats.has(c):
			cats[c] = []
		cats[c].append(g)
	var total: int = await _draws()
	print("DRAWCATS view=%s total=%d" % [view, total])
	var rows: Array = []
	for c in cats:
		var base: int = await _draws()
		var hidden: Array = []
		for g in cats[c]:
			if (g as GeometryInstance3D).visible:
				(g as GeometryInstance3D).visible = false
				hidden.append(g)
		var d: int = await _draws()
		for g in hidden:
			(g as GeometryInstance3D).visible = true
		rows.append([base - d, c, (cats[c] as Array).size()])
	rows.sort_custom(func(x, y): return x[0] > y[0])
	for r in rows:
		if r[0] > 0:
			print("DRAWCATS %-34s draws=%5d  (instances %d)" % [r[1], r[0], r[2]])
	quit(0)

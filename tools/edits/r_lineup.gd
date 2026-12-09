extends SceneTree
## Close-up model grid for picking replacement models (each fit into a 2 m cube, 4 per row, labelled in order).
## xvfb-run -a -s '-screen 0 1280x720x24' godot --path . --script res://tools/edits/r_lineup.gd -- /abs/out.png [--native] m1 m2 ...
## --top looks straight down (flat tiles). --native keeps each model's own proportions (uniform fit by its largest side).
const ModelUtil = preload("res://scripts/world/model_util.gd")


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var a := OS.get_cmdline_user_args()
	var out: String = a[0]
	var native := a.has("--native")
	var top := a.has("--top")
	var models: Array = []
	for i in range(1, a.size()):
		if a[i] != "--native" and a[i] != "--top":
			models.append(a[i])
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color(0.6, 0.7, 0.8)
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color(0.6, 0.6, 0.6)
	root.add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-45, 35, 0)
	root.add_child(sun)
	var cols := 4
	for i in models.size():
		var m: Node3D
		if native:
			m = ModelUtil.load_fit(models[i], 1.0)
			if m != null:
				var s: Vector3 = m.get_meta("size")
				var k: float = 2.0 / maxf(s.x, maxf(s.y, s.z))
				m.scale = Vector3(k, k, k)
		else:
			m = ModelUtil.fit_box(models[i], Vector3(2, 2, 2))
		if m == null:
			continue
		var x := float(i % cols) * 3.0
		var y := -float(i / cols) * 3.0
		m.position = Vector3(x, y + (0.0 if native else 1.0), 0)
		root.add_child(m)
		var l := Label3D.new()
		l.text = "%d %s" % [i, str(models[i]).get_file().get_basename()]
		l.pixel_size = 0.006
		l.position = Vector3(x, y - 0.35, 1.2)
		root.add_child(l)
	var rows := int(ceil(models.size() / float(cols)))
	var cam := Camera3D.new()
	root.add_child(cam)
	var cx := (cols - 1) * 1.5
	var cy := -(rows - 1) * 1.5 + 1.0
	cam.position = Vector3(cx, cy + 3.0, 6.5 + rows * 2.2)
	cam.look_at(Vector3(cx, cy, 0))
	if top:
		for n in root.get_children():
			if n is Node3D and not (n is Camera3D) and not (n is DirectionalLight3D):
				var p: Vector3 = (n as Node3D).position
				(n as Node3D).position = Vector3(p.x, 0.0, -p.y)
		cam.position = Vector3(cx, 7.0 + rows * 2.5, (rows - 1) * 1.5 + 0.01)
		cam.look_at(Vector3(cx, 0, (rows - 1) * 1.5), Vector3.FORWARD)
	cam.current = true
	for _i in 8:
		await process_frame
	root.get_viewport().get_texture().get_image().save_png(out)
	quit(0)

extends SceneTree
## Renders a row of models (fit to ~2 m) for picking replacements. xvfb-run ... -- /abs/out.png model1 model2 ...
const ModelUtil = preload("res://scripts/world/model_util.gd")
func _initialize() -> void:
	_run.call_deferred()
func _run() -> void:
	var a := OS.get_cmdline_user_args()
	var out: String = a[0]
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color(0.6, 0.7, 0.8)
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color(0.6, 0.6, 0.6)
	root.add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, 30, 0)
	root.add_child(sun)
	var x := 0.0
	for i in range(1, a.size()):
		var m: Node3D = ModelUtil.fit_box(a[i], Vector3(2, 2, 2))
		m.position = Vector3(x, 1, 0)
		root.add_child(m)
		x += 2.6
	var cam := Camera3D.new()
	root.add_child(cam)
	cam.position = Vector3(x * 0.5 - 1.3, 3.0, 6.0 + x * 0.35)
	cam.look_at(Vector3(x * 0.5 - 1.3, 1, 0))
	cam.current = true
	for _i in 8:
		await process_frame
	root.get_viewport().get_texture().get_image().save_png(out)
	quit(0)

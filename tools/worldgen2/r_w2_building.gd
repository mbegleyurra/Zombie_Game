extends SceneTree
## Dev render of individual Dead Acres 2 building specs (xvfb-run, not headless):
## godot --path . --script res://tools/worldgen2/r_w2_building.gd -- /abs/outdir
const Ctx = preload("res://tools/worldgen2/w2_ctx.gd")
const Plans = preload("res://tools/worldgen2/w2_plans.gd")
const Bld = preload("res://tools/worldgen2/w2_building.gd")

var out := "/tmp/w2b"


func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	if a.size() > 0:
		out = a[0]
	DirAccess.make_dir_recursive_absolute(out)
	_run.call_deferred()


func _shot(cam: Camera3D, name: String, pos: Vector3, look: Vector3) -> void:
	cam.global_position = pos
	cam.look_at(look, Vector3.UP)
	for i in 4:
		await process_frame
	root.get_viewport().get_texture().get_image().save_png("%s/%s.png" % [out, name])
	print("SAVED ", name)


func _run() -> void:
	var ctx = Ctx.new()
	ctx.height_fn = func(_x, _z): return 0.0
	var w := Node3D.new()
	root.add_child(w)
	var specs := [Plans.apartments("apt", Vector2(0, 0), 0.0, 3, "brick_red", "MAPLE COURT"),
		Plans.house("house", Vector2(40, 0), 0.0, 0, "siding_blue", "shingles_dark"),
		Plans.church("church", Vector2(-40, 0), 0.0)]
	for s in specs:
		w.add_child(Bld.build(ctx, s))
	var ground := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(300, 300)
	ground.mesh = pm
	w.add_child(ground)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, -30, 0)
	sun.shadow_enabled = true
	w.add_child(sun)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color(0.6, 0.75, 0.9)
	env.environment.ambient_light_color = Color(0.7, 0.7, 0.75)
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	w.add_child(env)
	var cam := Camera3D.new()
	cam.fov = 70
	w.add_child(cam)
	cam.current = true
	await _shot(cam, "apt_front", Vector3(8, 6, 26), Vector3(0, 4, 0))
	await _shot(cam, "apt_back", Vector3(-10, 8, -24), Vector3(0, 4, 0))
	await _shot(cam, "apt_corridor", Vector3(-12, 1.7, 0.8), Vector3(5, 1.5, 0.8))
	await _shot(cam, "apt_stairs", Vector3(0.0, 1.7, 1.2), Vector3(0.5, 1.5, -6))
	await _shot(cam, "apt_living", Vector3(-12, 1.7, 7.0), Vector3(-8, 1.0, 3.0))
	await _shot(cam, "house", Vector3(46, 4, 14), Vector3(40, 2, 0))
	await _shot(cam, "church", Vector3(-30, 6, 30), Vector3(-40, 6, 0))
	await _shot(cam, "church_in", Vector3(-40, 1.8, 11), Vector3(-40, 2.0, -10))
	quit(0)

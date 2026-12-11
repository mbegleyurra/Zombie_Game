extends SceneTree
## First-person pose of the hand tools (hammer, axe) on a plain test range: one frame per tool at rest and one
## mid-swing. Optional pose override: -- <outdir> px py pz rx ry rz
## Run: xvfb-run -a -s '-screen 0 1280x720x24' godot --path . --script res://tests/r_tool_fp.gd -- /abs/outdir

const ItemDB := preload("res://scripts/world/item_db.gd")

var out := "/home/kali/Documents/zg_shots/tools/"


func _initialize() -> void:
	_run.call_deferred()


func _frames(n: int) -> void:
	for _i in n:
		await process_frame


func _run() -> void:
	var a := OS.get_cmdline_user_args()
	if a.size() > 0:
		out = a[0].trim_suffix("/") + "/"
	DirAccess.make_dir_recursive_absolute(out)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color(0.55, 0.7, 0.85)
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color(0.6, 0.6, 0.6)
	root.add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, 30, 0)
	root.add_child(sun)
	var fb := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(60, 1, 60)
	cs.shape = box
	fb.add_child(cs)
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = box.size
	mi.mesh = bm
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.35, 0.5, 0.25)
	mi.material_override = m
	fb.add_child(mi)
	fb.position = Vector3(0, -0.5, 0)
	root.add_child(fb)
	var p = (load("res://scenes/player/player.tscn") as PackedScene).instantiate()
	p.name = "1"
	p.position = Vector3(0, 0.1, 0)
	root.add_child(p)
	await _frames(10)
	for id in [ItemDB.HAMMER, ItemDB.AXE]:
		p.add_item(id, 1)
		p.draw_tool(id)
		if a.size() >= 7:
			p.melee._rest = Vector3(float(a[1]), float(a[2]), float(a[3]))
			p.melee._model.rotation_degrees = Vector3(float(a[4]), float(a[5]), float(a[6]))
		await _frames(30)
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png(out + "fp_%s_rest.png" % id)
		p.melee.play_swing()
		var t0 := Time.get_ticks_msec()
		while Time.get_ticks_msec() - t0 < int(float(ItemDB.get_item(id)["swing"]) * 450.0):
			await process_frame
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png(out + "fp_%s_swing.png" % id)
		print("SHOT ", out + "fp_%s_*.png" % id)
	quit(0)

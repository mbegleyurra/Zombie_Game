extends SceneTree
## Pocket knife look check: first-person at rest and mid-swing (pocket knife, then the combat knife for comparison) on
## a plain range, plus a close-up of the model itself (both faces) and the third-person hold.
## Run: xvfb-run -a -s '-screen 0 1280x720x24' godot --path . --script res://tests/r_pocket_knife.gd -- /abs/outdir

const ItemDB := preload("res://scripts/world/item_db.gd")
const ModelUtil := preload("res://scripts/world/model_util.gd")

var out := "/home/kali/Documents/zg_shots/startkit/"


func _initialize() -> void:
	_run.call_deferred()


func _frames(n: int) -> void:
	for _i in n:
		await process_frame


func _shot(name: String) -> void:
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(out + name)
	print("SHOT ", out + name)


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

	# close-up of the bare model, both faces
	var cam := Camera3D.new()
	root.add_child(cam)
	var k: Node3D = ModelUtil.load_fit("res://assets/pocket_knife/pocket_knife.tscn", 0.19)
	root.add_child(k)
	k.position = Vector3(0, 1.0, 0)
	k.rotation_degrees = Vector3(0, 0, -90)   # lying along +X: handle left, tip right
	cam.position = Vector3(0, 1.0, 0.25)
	cam.fov = 50
	cam.current = true
	await _frames(5)
	await _shot("model_front.png")
	k.rotation_degrees = Vector3(0, 180, -90)
	await _frames(3)
	await _shot("model_back.png")
	k.rotation_degrees = Vector3(70, 0, -90)
	await _frames(3)
	await _shot("model_spine.png")
	k.queue_free()
	cam.queue_free()

	var p = (load("res://scenes/player/player.tscn") as PackedScene).instantiate()
	p.name = "1"
	p.position = Vector3(0, 0.1, 0)
	root.add_child(p)
	await _frames(10)
	p.hotbar_select(4)   # the default (City) player starts with the pistol drawn: take the pocket knife
	for id in ["pocket_knife", "melee_knife"]:
		if id != "pocket_knife":
			p.melee.put_away()
			p.equipment["melee"] = {"id": id}
			p.hotbar_select(4)
		await _frames(30)
		await _shot("fp_%s_rest.png" % id)
		p.melee.play_swing()
		var t0 := Time.get_ticks_msec()
		while Time.get_ticks_msec() - t0 < int(float(ItemDB.get_item(id)["swing"]) * 450.0):
			await process_frame
		await _shot("fp_%s_swing.png" % id)
	quit(0)

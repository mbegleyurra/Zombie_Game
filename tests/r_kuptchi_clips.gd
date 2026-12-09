extends SceneTree
## Renders one gun's first-person clip at several moments on a plain backdrop (no world), for checking the pack
## animations frame by frame. Needs a real renderer:
##   xvfb-run -a -s '-screen 0 1280x720x24' godot --path . --script res://tests/r_kuptchi_clips.gd -- /abs/out <weapon_id> <action> t1 t2 ...
## action: fire | fire_aim | reload | reload_empty | draw | hide | run | walk | aim
## Writes <out>/<weapon>_<action>_<t>.png and a contact sheet <out>/<weapon>_<action>_sheet.png.

func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var out: String = args[0]
	var wid: String = args[1]
	var action: String = args[2]
	var times: Array = []
	for i in range(3, args.size()):
		times.append(float(args[i]))
	DirAccess.make_dir_recursive_absolute(out)
	root.size = Vector2i(960, 540)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color(0.45, 0.55, 0.65)
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color(0.55, 0.55, 0.55)
	root.add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-45, 35, 0)
	root.add_child(sun)
	var cam := Camera3D.new()
	cam.fov = 75.0
	cam.near = 0.05
	root.add_child(cam)
	cam.current = true
	var imgs: Array = []
	for t in times:
		var wd := WeaponDB.get_weapon(wid)
		var gun := GunMesh.build(wd.model)
		var holder := Node3D.new()
		cam.add_child(holder)
		var h: Node3D = (load("res://scripts/weapons/viewmodel.gd") as GDScript).attach(holder, gun, wd)
		h.set_process(false)
		var aim := action in ["fire_aim", "aim"]
		var move := 1.0 if action in ["run", "walk"] else 0.0
		for i in 45:   # settle: draw finished, aim reached
			h.set_motion(aim, 1.0 if aim else 0.0, move, action == "run", false)
			h.advance(1.0 / 30.0)
		match action:
			"fire", "fire_aim":
				h.play_fire(false, wd.seconds_between_shots())
			"reload":
				h.play_reload(wd, false, 2)
			"reload_empty":
				h.play_reload(wd, true, 2)
			"hide":
				h.play_hide(0.5)
			"draw":
				holder.queue_free()
				holder = Node3D.new()
				cam.add_child(holder)
				gun = GunMesh.build(wd.model)
				h = (load("res://scripts/weapons/viewmodel.gd") as GDScript).attach(holder, gun, wd)
				h.set_process(false)
		var el := 0.0
		while el < float(t) - 0.0001:
			var dt := minf(1.0 / 60.0, float(t) - el)
			h.set_motion(aim, 1.0 if aim else 0.0, move, action == "run", false)
			h.advance(dt)
			el += dt
		await process_frame
		await process_frame
		var img := root.get_viewport().get_texture().get_image()
		var c := Vector2i(img.get_width() / 2, img.get_height() / 2)
		for d in range(5, 16):
			for p in [Vector2i(d, 0), Vector2i(-d, 0), Vector2i(0, d), Vector2i(0, -d)]:
				img.set_pixelv(c + p, Color(1, 0, 1))
		img.save_png("%s/%s_%s_%.2f.png" % [out, wid, action, t])
		imgs.append(img)
		print("SAVED %s %s %.2f arms=%s gun=%s" % [wid, action, t, h.current_arms_anim(), h.current_gun_anim()])
		holder.queue_free()
		await process_frame
	# contact sheet
	var cols := mini(imgs.size(), 3)
	var rows := int(ceil(imgs.size() / float(cols)))
	var w: int = imgs[0].get_width() / 2
	var hh: int = imgs[0].get_height() / 2
	var sheet := Image.create(w * cols, hh * rows, false, Image.FORMAT_RGBA8)
	for i in imgs.size():
		var im: Image = imgs[i]
		im.resize(w, hh)
		sheet.blit_rect(im, Rect2i(0, 0, w, hh), Vector2i((i % cols) * w, (i / cols) * hh))
	sheet.save_png("%s/%s_%s_sheet.png" % [out, wid, action])
	quit()

extends SceneTree
## Side (and top-of-gun) profile of every GunMesh model in gun-local metres: an orthographic side render with a 1 cm
## grid line every 5 cm, plus a printed height profile (highest vertex per 1 cm z bin near the centre line) so sight
## posts / optics can be located from the model's own geometry.
## xvfb-run -a -s '-screen 0 1280x720x24' godot --path . --script res://tests/r_gun_side.gd -- /abs/out_dir [model...]

var out_dir := "/tmp/gun_side"


func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	if a.size() > 0:
		out_dir = a[0]
	DirAccess.make_dir_recursive_absolute(out_dir)
	_run.call_deferred()


func _run() -> void:
	var a := OS.get_cmdline_user_args()
	var models: Array = ["pistol", "ak", "m4", "ar", "shotgun", "hunting", "ar_t1", "ar_t2", "ar_t3"]
	if a.size() > 1:
		models = a.slice(1)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color(0.75, 0.8, 0.85)
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color(0.7, 0.7, 0.7)
	root.add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-30, -60, 0)
	root.add_child(sun)
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	root.add_child(cam)
	cam.current = true
	for m in models:
		var g := GunMesh.build(str(m))
		root.add_child(g)
		var hands = null
		var wd: WeaponData = null
		for id in WeaponDB.ids():
			if WeaponDB.get_weapon(id).model == m:
				wd = WeaponDB.get_weapon(id)
		var vs := PackedVector3Array()
		for c in g.get_children():
			GunMesh._collect_verts(c, Transform3D.IDENTITY, vs)
		var lo := Vector3.INF
		var hi := -Vector3.INF
		for v in vs:
			lo = lo.min(v)
			hi = hi.max(v)
		print("MODEL %s  lo %s  hi %s  muzzle %s" % [m, lo, hi, GunMesh.muzzle_of(g).position if GunMesh.muzzle_of(g) else "-"])
		if g.has_meta("sight"):
			print("  sight meta: ", g.get_meta("sight"))
		# height profile: top of the model per 1 cm z bin, within 1.2 cm of the centre line
		var line := ""
		var z := lo.z
		while z < hi.z:
			var top := -INF
			for v in vs:
				if v.z >= z and v.z < z + 0.01 and absf(v.x) < 0.012:
					top = maxf(top, v.y)
			line += "  z%.2f:%s" % [z, ("%.3f" % top) if top > -INF else "-"]
			z += 0.01
		print(line)
		# side view: camera on +X looking at -X
		var c := (lo + hi) * 0.5
		cam.size = maxf(hi.z - lo.z, (hi.y - lo.y) * 16.0 / 9.0) * 1.05
		cam.global_transform = Transform3D(Basis(Vector3.UP, PI * 0.5), Vector3(2.0, c.y, c.z))
		for _i in 4:
			await process_frame
		await RenderingServer.frame_post_draw
		root.get_viewport().get_texture().get_image().save_png("%s/side_%s.png" % [out_dir, m])
		# behind view (camera behind the butt looking down -Z), zoomed on the top of the gun
		cam.size = 0.18
		cam.global_transform = Transform3D(Basis.IDENTITY, Vector3(0.0, hi.y - 0.05, 2.0))
		for _i in 3:
			await process_frame
		await RenderingServer.frame_post_draw
		root.get_viewport().get_texture().get_image().save_png("%s/rear_%s.png" % [out_dir, m])
		g.free()
	quit()

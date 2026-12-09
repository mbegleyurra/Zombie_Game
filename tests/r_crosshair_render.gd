extends SceneTree
## Renders the crosshair against bullet impacts: for a few guns, a dark wall is put in front of the player, the
## gun is fired, the view is put back where it was at the shot (recoil kick removed, so the frame compares the
## impact with the crosshair the shot was aimed with) and the frame is saved. No-spread shots must put the
## dust puff under the centre dot; spread shots must land inside the drawn gap / shotgun ring.
## xvfb-run -a -s '-screen 0 1280x720x24' godot --path . --script res://tests/r_crosshair_render.gd -- /abs/out_dir

var out_dir := "/tmp/crosshair_render"


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out_dir = args[0]
	DirAccess.make_dir_recursive_absolute(out_dir)
	_run.call_deferred()


func _save(name: String) -> void:
	var img := root.get_viewport().get_texture().get_image()
	img.save_png("%s/%s.png" % [out_dir, name])
	# 4x zoom of the screen centre (crosshair + impacts)
	var c := img.get_size() / 2
	var crop := img.get_region(Rect2i(c - Vector2i(80, 80), Vector2i(160, 160)))
	crop.resize(640, 640, Image.INTERPOLATE_NEAREST)
	crop.save_png("%s/%s_zoom.png" % [out_dir, name])
	print("SAVED %s/%s.png" % [out_dir, name])


func _wall(main: Node, p: Player, dist: float) -> Node3D:
	var body := StaticBody3D.new()
	body.collision_layer = 1
	var cs := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(40, 30, 0.4)
	cs.shape = shape
	body.add_child(cs)
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = shape.size
	mi.mesh = bm
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.08, 0.09, 0.12)
	mat.roughness = 1.0
	mi.material_override = mat
	body.add_child(mi)
	main.add_child(body)
	var cam_t := p.camera.global_transform
	var fwd := -cam_t.basis.z
	fwd.y = 0.0
	fwd = fwd.normalized()
	body.global_position = cam_t.origin + fwd * (dist + 0.2)
	body.look_at(cam_t.origin, Vector3.UP)
	return body


func _run() -> void:
	await physics_frame
	var net: Node = root.get_node_or_null("Net")
	net.host_solo(31337)
	var main: Node = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	current_scene = main
	for _i in 60:
		await physics_frame
	var p = net.players.get(1)
	var sp = get_first_node_in_group("spawner")
	if sp != null:
		sp.enabled = false
		sp.kill_all()
	var w: WeaponController = p.weapons
	Bullet.log_impacts = true
	var hud: Node = root.get_node_or_null("Hud")
	Engine.time_scale = 0.05   # software GL renders slowly: keep the 0.5 s puffs alive across a few frames
	# [weapon, wall distance, spread override (-1 = weapon's own hip spread), shots]
	var cases := [["pistol", 4.0, 0.0, 1], ["hunting", 25.0, 0.0, 1], ["ar", 1.0, 0.0, 1],
		["shotgun", 6.0, -1.0, 1], ["ar", 8.0, 5.0, 6]]
	for c in cases:
		var id: String = c[0]
		p.give_weapon(id)
		w.equip(w._find_slot(id))
		Engine.time_scale = 1.0
		for _i in 40:
			await physics_frame
		var wd := w.weapon_data()
		var keep := [wd.spread_deg, wd.move_spread_deg]
		if float(c[2]) >= 0.0:
			wd.spread_deg = float(c[2])
			wd.move_spread_deg = 0.0
		p.look_pitch = 0.0
		p.head.rotation_degrees.x = 0.0
		var yaw: float = p.rotation.y
		var wall := _wall(main, p, float(c[1]))
		Bullet.impact_log.clear()
		for _i in 3:
			await physics_frame
		for s in int(c[3]):
			w.slots[w.current_slot]["chambered"] = true
			w.slots[w.current_slot]["mag"] = wd.mag_size
			w.state = WeaponController.State.READY
			w._cooldown = 0.0
			w._try_fire(wd)
			# restore the aim the shot was taken with: recoil kick is real, but here we compare with that crosshair
			w._recoil_target = Vector2.ZERO
			w._recoil_cur = Vector2.ZERO
			p.rotation.y = yaw
			p.look_pitch = 0.0
			p.head.rotation_degrees.x = 0.0
			for _i in 30:
				if Bullet.impact_log.size() >= wd.pellets * (s + 1):
					break
				await physics_frame
		# slow time so the game's 0.5 s dust puffs survive the slow software render; add a small unshaded
		# marker at each logged impact point so it reads clearly against the crosshair in the PNG
		Engine.time_scale = 0.02
		var marks: Array = []
		for ip in Bullet.impact_log:
			var m := MeshInstance3D.new()
			var sm := SphereMesh.new()
			sm.radius = 0.009 * float(c[1])   # about 4 px on screen: peeks out evenly around the 2 px centre dot
			sm.height = sm.radius * 2.0
			m.mesh = sm
			var mm := StandardMaterial3D.new()
			mm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			mm.albedo_color = Color(1.0, 0.15, 0.1)
			m.material_override = mm
			main.add_child(m)
			# just in front of the wall and the 5 cm puff sphere, which would hide it
			m.global_position = ip + (p.camera.global_position - ip).normalized() * 0.07
			marks.append(m)
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		var r: float = p._crosshair.spread_radius_px()
		print("%s %.0f m: spread %.2f deg, drawn radius %.1f px, impacts %d" % [id, float(c[1]), w.current_spread_deg(), r, Bullet.impact_log.size()])
		_save("%s_%dm%s" % [id, int(c[1]), "_spread" if float(c[2]) != 0.0 else ""])
		wd.spread_deg = keep[0]
		wd.move_spread_deg = keep[1]
		wall.queue_free()
		for m in marks:
			m.queue_free()
		Engine.time_scale = 1.0
		for _i in 30:
			await physics_frame
	quit()

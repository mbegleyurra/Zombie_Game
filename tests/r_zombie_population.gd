extends SceneTree
## Fixed zombie population, world 2, real game (HUD + player): renders
##   zpop_spawn_view_day.png       the spawn (Willow Park, SW) looking towards town: no zombie within 45 m
##   zpop_town_street_night*.png   a downtown avenue at night from the player's eye and from above-behind
##   zpop_town_street_day.png      the same avenue by day (to see the frozen far zombies standing in the street)
##   zpop_population_map.png       top-down plot of every zombie (red awake, orange frozen, grey hidden), spawn ring
## xvfb-run -a -s '-screen 0 1280x720x24' godot --path . --script res://tests/r_zombie_population.gd -- /abs/out_dir

var out_dir := "/tmp/zpop"
const ZS = preload("res://scripts/zombies/spawner.gd")


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out_dir = args[0]
	DirAccess.make_dir_recursive_absolute(out_dir)
	_run.call_deferred()


func _save(name: String) -> void:
	await RenderingServer.frame_post_draw
	root.get_viewport().get_texture().get_image().save_png("%s/%s.png" % [out_dir, name])
	print("SAVED %s/%s.png" % [out_dir, name])


func _pf(n: int) -> void:
	for _i in n:
		await physics_frame


func _face(p, dir: Vector3) -> void:
	p.rotation.y = atan2(-dir.x, -dir.z)
	if "look_pitch" in p:
		p.look_pitch = 0.0


func _put(p, main, x: float, z: float) -> void:
	p.global_position = Vector3(x, float(main.world.get_height(x, z)) + 0.2, z)
	p.velocity = Vector3.ZERO


func _map(sp, main, name: String) -> void:
	var s := 600
	var img := Image.create(s, s, false, Image.FORMAT_RGB8)
	img.fill(Color(0.12, 0.14, 0.12))
	var to_px := func(x: float, z: float) -> Vector2i: return Vector2i(int((x + 300.0) / 600.0 * s), int((z + 300.0) / 600.0 * s))
	# zone outlines: downtown +-126, suburbs ring +-185
	for r in [126.0, 185.0]:
		for i in range(int(-r), int(r)):
			for q in [Vector2(i, -r), Vector2(i, r), Vector2(-r, i), Vector2(r, i)]:
				var px: Vector2i = to_px.call(q.x, q.y)
				img.set_pixelv(px, Color(0.35, 0.35, 0.4))
	for i in 8:
		var sp_pt: Vector3 = main.world.get_spawn_point(i)
		for a in 64:
			var ang := TAU * a / 64.0
			var px: Vector2i = to_px.call(sp_pt.x + cos(ang) * ZS.SAFE_SPAWN_RADIUS, sp_pt.z + sin(ang) * ZS.SAFE_SPAWN_RADIUS)
			if px.x >= 0 and px.y >= 0 and px.x < s and px.y < s:
				img.set_pixelv(px, Color(0.3, 0.6, 1.0))
	for c in sp.container.get_children():
		var z := c as Zombie
		var col := Color(0.6, 0.6, 0.6)
		if z.state_id == Zombie.State.DEAD:
			col = Color(0.2, 0.2, 0.2)
		elif not sp.is_dormant(z):
			col = Color(1, 0.15, 0.1)
		elif not sp.is_hidden(z):
			col = Color(1, 0.6, 0.1)
		var c0: Vector2i = to_px.call(z.global_position.x, z.global_position.z)
		for dx in range(-2, 3):
			for dy in range(-2, 3):
				var px := c0 + Vector2i(dx, dy)
				if px.x >= 0 and px.y >= 0 and px.x < s and px.y < s:
					img.set_pixelv(px, col)
	var pp: Vector2i = to_px.call(main.world.get_spawn_point(0).x, main.world.get_spawn_point(0).z)
	for d in range(-5, 6):
		img.set_pixelv(pp + Vector2i(d, 0), Color(0.3, 1, 0.3))
		img.set_pixelv(pp + Vector2i(0, d), Color(0.3, 1, 0.3))
	img.save_png("%s/%s.png" % [out_dir, name])
	print("SAVED %s/%s.png" % [out_dir, name])


func _run() -> void:
	await physics_frame
	var net: Node = root.get_node_or_null("Net")
	net.world_id = 2
	net.host_solo(31555)
	var main: Node = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	current_scene = main
	await _pf(120)
	var sp = main.spawner
	var p = net.players.get(1)
	while p == null or not sp.populated:
		await _pf(10)
		p = net.players.get(1)
	p.dev_god = true
	var dn = get_first_node_in_group("daynight")
	dn.day_length_seconds = 0.0
	await _pf(30)
	print("INFO population %d alive, %d dormant (%d hidden)" % [sp.alive_count(), sp.dormant_count(), sp.hidden_count()])
	_map(sp, main, "zpop_population_map")
	# ---- spawn view by day, towards town (NE)
	dn.set_time(10.0)
	_face(p, Vector3(1, 0, -1).normalized())
	await _pf(40)
	await _save("zpop_spawn_view_day")
	# ---- downtown avenue x = 0, looking north, at night
	_put(p, main, 4.0, 40.0)
	_face(p, Vector3(0, 0, -1))
	dn.set_time(22.5)
	await _pf(60)
	print("INFO street: %d awake, %d frozen, %d hidden" % [sp.alive_count() - sp.dormant_count(), sp.dormant_count() - sp.hidden_count(), sp.hidden_count()])
	await _save("zpop_town_street_night")
	await _pf(60)
	await _save("zpop_town_street_night_2")
	var cam := Camera3D.new()
	main.add_child(cam)
	cam.global_position = Vector3(0.0, 24.0, p.global_position.z + 22.0)
	cam.look_at(Vector3(0.0, 0.0, p.global_position.z - 60.0), Vector3.UP)
	cam.current = true
	await _pf(5)
	await _save("zpop_town_street_night_above")
	dn.set_time(13.0)
	await _pf(10)
	await _save("zpop_town_street_day_above")
	cam.current = false
	p.camera.current = true
	await _pf(5)
	await _save("zpop_town_street_day")
	_map(sp, main, "zpop_population_map_street")
	quit(0)

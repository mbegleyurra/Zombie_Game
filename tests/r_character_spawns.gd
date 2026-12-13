extends SceneTree
## Character home renders (real game with HUD, world 2 unless `-- <dir> 1`): per character (scripts/player/
## characters.gd) the player standing at its home spawn, seen from a raised camera behind it on the town side (so the
## view looks outward: downtown / suburban street / countryside and the map edge haze), plus the first-person view.
##   xvfb-run -a -s '-screen 0 1280x720x24' godot --path . --script res://tests/r_character_spawns.gd -- /abs/out_dir [world]

const Characters := preload("res://scripts/player/characters.gd")
const CS := preload("res://scripts/world/character_spawns.gd")

var out_dir := "/home/kali/Documents/zg_shots/character_spawns"
var wid := 2


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out_dir = args[0]
	if args.size() > 1:
		wid = int(args[1])
	DirAccess.make_dir_recursive_absolute(out_dir)
	_run.call_deferred()


func _save(name: String) -> void:
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	root.get_viewport().get_texture().get_image().save_png("%s/%s.png" % [out_dir, name])
	print("SAVED %s/%s.png" % [out_dir, name])


func _run() -> void:
	await physics_frame
	var net: Node = root.get_node_or_null("Net")
	for c in Characters.IDS:
		net.world_id = wid
		net.character = c
		net.host_solo(31347)
		var main: Node = (load("res://scenes/main.tscn") as PackedScene).instantiate()
		root.add_child(main)
		current_scene = main
		for _i in 60:
			await physics_frame
		var w = main.world
		if w.day_night != null:
			w.day_night.set_time(10.0)
			w.day_night.paused = true
		var sp = get_first_node_in_group("spawner")
		if sp != null:
			sp.enabled = false
			sp.kill_all()
		var p = net.players.get(1)
		var h: Dictionary = CS.homes(w)[c]
		var cen: Vector2 = CS.zones(w)["cen"]
		print("HOME %s at %s: %s (%s) - %s" % [c, str(p.global_position.snapped(Vector3.ONE)), h["place"], h["source"], str(p.weapons.weapon_ids())])
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		for _i in 20:
			await physics_frame
		await _save("w%d_%s_first_view" % [wid, c])
		# raised camera on the town side of the player, looking past it (outward)
		var out := Vector2(p.global_position.x, p.global_position.z) - cen
		out = out.normalized() if out.length() > 5.0 else Vector2(0, 1)
		var cam := Camera3D.new()
		root.add_child(cam)
		cam.global_position = p.global_position + Vector3(-out.x, 0, -out.y) * 13.0 + Vector3(0, 8.0, 0)
		cam.look_at(p.global_position + Vector3(out.x, 0, out.y) * 12.0 + Vector3(0, 1.0, 0))
		cam.fov = 70.0
		p.set_third_person(true)   # the body is drawn (third person makes the player's own camera current: ours after)
		cam.current = true
		for _i in 20:
			await physics_frame
		await _save("w%d_%s_at_home" % [wid, c])
		cam.queue_free()
		main.queue_free()
		for _i in 5:
			await process_frame
		net.leave()
		for _i in 5:
			await process_frame
	net.character = ""
	quit(0)

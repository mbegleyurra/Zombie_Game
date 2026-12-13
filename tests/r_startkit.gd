extends SceneTree
## Start-kit renders (real game with HUD, world 2 unless `-- <dir> 1`): per character the first view, the inventory
## at spawn, the pocket knife drawn in first person and in third person, and a gun found in a police armory locker
## (looted through the inventory screen).
##   xvfb-run -a -s '-screen 0 1280x720x24' godot --path . --script res://tests/r_startkit.gd -- /abs/out_dir [world]

var out_dir := "/home/kali/Documents/zg_shots/startkit"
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


func _key(code: int) -> InputEventKey:
	var ev := InputEventKey.new()
	ev.physical_keycode = code as Key
	ev.pressed = true
	return ev


func _inv() -> Control:
	var hud := root.get_node_or_null("Hud")
	if hud != null:
		for c in hud.get_children():
			if c.get_script() != null and str((c.get_script() as Script).resource_path).ends_with("inventory_ui.gd"):
				return c
	return null


func _start(net: Node, c: String) -> Array:
	net.world_id = wid
	net.character = c
	net.host_solo(31343)
	var main: Node = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	current_scene = main
	for _i in 60:
		await physics_frame
	var dn = main.world.day_night if main.get("world") != null else null
	if dn != null:
		dn.set_time(10.0)
		dn.paused = true
	var sp = get_first_node_in_group("spawner")
	if sp != null:
		sp.enabled = false
		sp.kill_all()
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	return [main, net.players.get(1)]


func _stop(net: Node, main: Node) -> void:
	main.queue_free()
	for _i in 5:
		await process_frame
	net.leave()
	for _i in 5:
		await process_frame


func _run() -> void:
	await physics_frame
	var net: Node = root.get_node_or_null("Net")
	for c in preload("res://scripts/player/characters.gd").IDS:
		var r: Array = await _start(net, c)
		var main: Node = r[0]
		var p = r[1]
		print("KIT %s at %s: weapons %s inventory %s equipment %s" % [c, str(p.global_position), str(p.weapons.weapon_ids()), str(p.inventory), str(p.equipment.keys())])
		for _i in 20:
			await physics_frame
		await _save("w%d_%s_1_first_view" % [wid, c])
		var inv := _inv()
		if inv != null:
			inv.call("open")
			for _i in 10:
				await process_frame
			await _save("w%d_%s_2_inventory_at_spawn" % [wid, c])
			inv.call("close")
			for _i in 5:
				await process_frame
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		if c == "city":
			# pocket knife in hand: first person, then third person
			p.weapons._unhandled_input(_key(KEY_4))
			for _i in 30:
				await physics_frame
			await _save("w%d_city_3_pocket_knife_fp" % wid)
			p.set_third_person(true)
			for _i in 30:
				await physics_frame
			await _save("w%d_city_4_pocket_knife_tp" % wid)
			var cam: Camera3D = p._tp_camera
			# a close third-person look at the hand: a temporary camera beside the player
			var c2 := Camera3D.new()
			root.add_child(c2)
			var fwd: Vector3 = -p.global_transform.basis.z
			var right: Vector3 = p.global_transform.basis.x
			# from the front-right, at hand height, looking at the right hand
			c2.global_position = p.global_position + Vector3(0, 1.2, 0) + fwd * 1.9 + right * 1.5
			c2.look_at(p.global_position + Vector3(0, 0.75, 0) + right * 0.15)
			c2.fov = 40.0
			c2.current = true
			for _i in 10:
				await physics_frame
			await _save("w%d_city_5_pocket_knife_tp_close" % wid)
			c2.queue_free()
			if cam != null:
				cam.current = true
			p.set_third_person(false)
			# a gun found in a police armory locker / gun rack
			var best: Node3D = null
			var best_d := INF
			for k in get_nodes_in_group("loot_container"):
				var room := str(k.get_meta("interior_kind", ""))
				var has_gun := false
				for it in k.contents:
					if str(it["id"]).begins_with("weapon_"):
						has_gun = true
				var police: bool = room == "police_armory" or (room == "" and str(k.table) == "police")
				if police and has_gun:
					# a locker / gun cabinet / gun rack first (the shelf is the fallback)
					var pref := 0.0 if (str(k.kind) in ["locker", "weapon_rack", "evidence_locker"]) else 10000.0
					var d: float = (k as Node3D).global_position.distance_to(p.global_position) + pref
					if d < best_d:
						best_d = d
						best = k
			if best != null:
				print("LOCKER %s %s at %s: %s" % [best.label, best.kind, str(best.global_position), str(best.contents)])
				var face: Vector3 = best.global_transform.basis.z
				p.global_position = best.global_position + face * 1.6 + Vector3(0, 0.1, 0)
				p.velocity = Vector3.ZERO
				var to: Vector3 = best.global_position - p.global_position
				p.rotation.y = atan2(-to.x, -to.z)
				p.look_pitch = -12.0
				p.head.rotation_degrees.x = -12.0
				for _i in 30:
					await physics_frame
				await _save("w%d_police_locker_1_view" % wid)
				var hud := root.get_node_or_null("Hud")
				if hud != null and hud.has_method("open_loot"):
					hud.open_loot(best)
					for _i in 10:
						await process_frame
					await _save("w%d_police_locker_2_loot_screen" % wid)
		await _stop(net, main)
	net.character = ""
	quit()

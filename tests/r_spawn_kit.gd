extends SceneTree
## Spawn kit render WITH the HUD (owner: "Spawn the player in with every gun"): the real game right after spawning
## (Net.host_solo + main.tscn): the view in hand, the I inventory overlay listing every gun, and a few guns selected
## with the number keys (the HUD shows each one's full magazine).
##   xvfb-run -a -s '-screen 0 1280x720x24' godot --path . --script res://tests/r_spawn_kit.gd -- /abs/out_dir

var out_dir := "/tmp/spawn_kit"


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out_dir = args[0]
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


func _run() -> void:
	await physics_frame
	var net: Node = root.get_node_or_null("Net")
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
	var p = net.players.get(1)
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	print("KIT weapons %s  inventory %s  backpack %s" % [str(p.weapons.weapon_ids()), str(p.inventory), p.backpack_id])
	for _i in 20:
		await physics_frame
	await _save("1_spawn_in_hand")
	var inv: Control = null
	var hud := root.get_node_or_null("Hud")
	if hud != null:
		for c in hud.get_children():
			if c.get_script() != null and str((c.get_script() as Script).resource_path).ends_with("inventory_ui.gd"):
				inv = c
	if inv != null:
		inv.call("open")
		for _i in 10:
			await process_frame
		await _save("2_inventory_all_guns")
		inv.call("close")
		for _i in 5:
			await process_frame
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	var w = p.weapons
	for k in [[KEY_2, "ak"], [KEY_4, "shotgun"], [KEY_5, "hunting"], [KEY_9, "ar_t3"]]:
		w._unhandled_input(_key(k[0]))
		for _i in 50:
			await physics_frame
		await _save("3_key_%s" % k[1])
	quit()

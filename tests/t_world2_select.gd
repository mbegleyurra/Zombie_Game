extends SceneTree
## World choice: main menu default + selection, --world flag, and host -> client propagation (two processes).
##   godot --headless --path . --script res://tests/t_world2_select.gd
## (the test starts its own client process: the same script with `-- --client=<port>`)

var fails := 0


func check(cond: bool, label: String) -> void:
	if cond:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label)


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var net: Node = root.get_node("Net")
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--client="):
			await _client(net, int(a.substr(9)))
			return
	# ---- menu: default = new world, picker switches Net.world_id
	var menu: Control = (load("res://scenes/ui/menu.tscn") as PackedScene).instantiate()
	root.add_child(menu)
	await process_frame
	check(menu.get("world_pick") != null, "main menu has a world picker")
	check(int(net.world_id) == 3, "menu defaults to the new world (Net.world_id = %d)" % int(net.world_id))
	var wp: OptionButton = menu.world_pick
	check(wp.item_count == 3, "picker lists 3 worlds (%d)" % wp.item_count)
	check(wp.get_item_text(wp.selected).begins_with("New World"), "picker shows 'New World (Dead Acres 3)' selected")
	wp.select(1)
	wp.item_selected.emit(1)
	check(int(net.world_id) == 2, "choosing 'Dead Acres 2' sets Net.world_id = 2")
	wp.select(2)
	wp.item_selected.emit(2)
	check(int(net.world_id) == 1, "choosing 'Classic World' sets Net.world_id = 1")
	wp.select(0)
	wp.item_selected.emit(0)
	check(int(net.world_id) == 3, "choosing 'New World' sets Net.world_id = 3")
	menu.queue_free()
	await process_frame
	check(net.cmdline_world() == 0, "no --world flag on this command line")
	# ---- host with world 3; a separate client process must load world 3 too
	net.world_id = 3
	var port := 17921
	check(net.host(port) == OK, "host on %d" % port)
	var got: Array = []
	net.client_report.connect(func(_from: int, msg: String) -> void: got.append(msg))
	var exe := OS.get_executable_path()
	var pid := OS.create_process(exe, ["--headless", "--path", ProjectSettings.globalize_path("res://"), "--script", "res://tests/t_world2_select.gd", "--", "--client=%d" % port])
	check(pid > 0, "client process started")
	var t0 := Time.get_ticks_msec()
	while got.is_empty() and Time.get_ticks_msec() - t0 < 120000:
		await process_frame
	print("INFO  client said: ", got)
	check(not got.is_empty() and str(got[0]).contains("world_id=3"), "client received the host's world choice (world_id=3)")
	check(not got.is_empty() and str(got[0]).contains("loaded=3"), "client's main.tscn loaded Dead Acres 3")
	await create_timer(1.0).timeout
	net.leave()
	OS.kill(pid)
	print("RESULT  t_world2_select failures=%d" % fails)
	quit(1 if fails > 0 else 0)


func _client(net: Node, port: int) -> void:
	check(int(net.world_id) == 1, "client starts on the classic default (no menu, no flag)")
	var state := {"welcome": false}
	net.world_seed_received.connect(func(_s: int) -> void: state["welcome"] = true)
	net.join("127.0.0.1", port)
	var t0 := Time.get_ticks_msec()
	while not state["welcome"] and Time.get_ticks_msec() - t0 < 60000:
		await process_frame
	var wid: int = int(net.world_id)
	var main: Node = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	current_scene = main
	for i in 30:
		await physics_frame
	var w = main.get("world")
	var loaded: int = int(w.world_id) if w != null else -1
	net.report("world_id=%d loaded=%d" % [wid, loaded])
	for i in 60:
		await process_frame
	quit(0)

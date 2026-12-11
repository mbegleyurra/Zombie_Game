extends SceneTree
## World-loot pickup sync (main.gd _rpc_loot_count / world.apply_loot_count), single process through the real
## main.tscn: a partial pickup emits loot_count_changed with the remainder; the RPC handler applied as if it came from
## another peer sets a pile's count, removes it at 0, and ignores a pile whose item differs; dropped items (ids >=
## DYN_LOOT_BASE) are never mirrored.
## Run: godot --headless --path . --script res://tests/t_loot_sync.gd

var fails := 0


func check(cond: bool, label: String) -> void:
	if cond:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label)


func _initialize() -> void:
	_run.call_deferred()


func _pf(n: int) -> void:
	for _i in n:
		await physics_frame


func _run() -> void:
	await physics_frame
	var net: Node = root.get_node_or_null("Net")
	net.host_solo(4242)
	var main: Node = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	current_scene = main
	await _pf(60)
	var sp = get_first_node_in_group("spawner")
	if sp != null:
		sp.enabled = false
		sp.kill_all()
	var world: Node = main.world
	var p = net.players.get(1)
	check(p != null, "local player spawned")
	# two world piles with fixed (baked-style) ids
	var a: Node = world.spawn_ground_item("scrap", 100, p.global_position + Vector3(1, 0, 0), 4101)
	var b: Node = world.spawn_ground_item("planks", 30, p.global_position + Vector3(-1, 0, 0), 4102)
	await _pf(2)
	var sent: Array = []
	world.loot_count_changed.connect(func(id: int, c: int, _by) -> void: sent.append([id, c]))
	# partial pickup -> loot_count_changed(id, remainder)
	p.remove_item("scrap", p.count_item("scrap"))
	p.add_item("scrap", 60)
	var fill := {}
	for fid in ["fuel_can", "medkit", "bandage"]:
		var g := 0
		while p.can_fit_item(fid, 1) and g < 300:
			p.add_item(fid, 1)
			fill[fid] = int(fill.get(fid, 0)) + 1
			g += 1
	check(a.interact(p) and int(a.count) == 60, "partial pickup leaves 60 (%d)" % int(a.count))
	check(sent.size() == 1 and sent[0] == [4101, 60], "world emits loot_count_changed(4101, 60) for the network (%s)" % str(sent))
	for fid in fill:
		p.remove_item(fid, int(fill[fid]))
	# what another peer's RPC does here
	main._rpc_loot_count(4102, "planks", 12)
	await _pf(1)
	check(is_instance_valid(b) and int(b.count) == 12 and str(b.get_prompt()).contains("x12"), "remote partial pickup: pile shows 12 (%s)" % (b.get_prompt() if is_instance_valid(b) else "gone"))
	main._rpc_loot_count(4102, "scrap", 5)
	await _pf(1)
	check(is_instance_valid(b) and int(b.count) == 12, "a different item under the same id is left alone")
	main._rpc_loot_count(4102, "", 0)
	await _pf(2)
	check(not is_instance_valid(b) or b.is_queued_for_deletion(), "remote full pickup removes the pile")
	var d: Node = world.spawn_ground_item("scrap", 7, p.global_position + Vector3(0, 0, 1))
	await _pf(1)
	check(int(d.loot_id) >= int(main.DYN_LOOT_BASE), "dropped items get dynamic ids (%d)" % int(d.loot_id))
	main._rpc_loot_count(int(d.loot_id), "scrap", 0)
	await _pf(1)
	check(is_instance_valid(d) and not d.is_queued_for_deletion(), "dynamic (dropped) ids are never mirrored")
	net.leave()
	print("---- t_loot_sync: %d FAIL" % fails)
	quit(1 if fails > 0 else 0)

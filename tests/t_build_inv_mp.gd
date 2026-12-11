extends SceneTree
## Two-process co-op check that building materials ARE inventory items (Building reads planks / scrap from each
## player's grid; the host validates against the client's reported totals and tells it to remove / add real items):
##   - the client spawns with 20 planks / 10 scrap as inventory items; the host's mirror (Building.stock[id]) matches
##   - a wall placed by the client takes 4 real planks out of the CLIENT's grid (host's own planks untouched)
##   - with 3 planks left the host rejects a wall ("Not enough materials"), nothing is taken
##   - removing the wall refunds its full 4 real planks into the client's grid
##   - client drop / pickup loop: inventory and host mirror unchanged
##   - chest: the client deposits 50 real planks (grid -50, host chest +50) and withdraws them again
## Run: godot --headless --path . --script res://tests/t_build_inv_mp.gd            (host; launches the client itself)

const InvGrid := preload("res://scripts/player/inventory_grid.gd")
const PORT := 17953   # unusual port: other sessions run MP tests concurrently
const SEED := 91

var role := "host"
var net: Node
var B: Node
var world: Node3D
var reports := {}
var fails := 0


func check(cond: bool, label: String) -> void:
	print("[%s] %s  %s" % [role, "PASS" if cond else "FAIL", label])
	if not cond:
		fails += 1


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		role = args[0]
	_run.call_deferred()


func _wait_for(cond: Callable, timeout_ms: int) -> bool:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < timeout_ms:
		if cond.call():
			return true
		await create_timer(0.1).timeout
	return cond.call()


func _run() -> void:
	await physics_frame
	net = root.get_node_or_null("Net")
	B = root.get_node_or_null("Building")
	world = Node3D.new()
	world.name = "World"
	root.add_child(world)
	var fb := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(200, 1, 200)
	cs.shape = box
	fb.add_child(cs)
	fb.position = Vector3(0, -0.5, 0)
	world.add_child(fb)
	net.spawn_root = world
	if role == "host":
		await _host()
	else:
		await _client()


func _mirror(id: int, item: String) -> int:
	return int((B.stock.get(id, {}) as Dictionary).get(item, -1))


func _host() -> void:
	net.client_report.connect(func(_from: int, msg: String) -> void:
		print("[host] client says: ", msg)
		reports[msg.get_slice(":", 0)] = msg)
	check(net.host(PORT, SEED) == OK, "host() ok")
	var pid := OS.create_process(OS.get_executable_path(), ["--headless", "--path", ProjectSettings.globalize_path("res://"),
		"--script", "res://tests/t_build_inv_mp.gd", "--", "client"])
	check(pid > 0, "client process launched")
	var ok: bool = await _wait_for(func() -> bool: return net.players.size() == 2, 30000)
	check(ok, "host sees 2 players (%s)" % str(net.players.keys()))
	if ok:
		var cid := 0
		for id in net.players:
			if id != 1:
				cid = id
		var me = net.players[1]
		await _wait_for(func() -> bool: return me.count_item("planks") == 20, 10000)
		check(me.count_item("planks") == 20 and int(B.local_stock["planks"]) == 20, "host: 20 starting planks are inventory items")
		var mirrored: bool = await _wait_for(func() -> bool: return _mirror(cid, "planks") == 20 and _mirror(cid, "scrap") == 10, 15000)
		check(mirrored, "host mirror of the client's inventory: planks %d scrap %d" % [_mirror(cid, "planks"), _mirror(cid, "scrap")])
		await _wait_for(func() -> bool: return reports.has("wall") or reports.has("fail"), 30000)
		check(str(reports.get("wall", "")).ends_with("16"), "client wall took 4 planks from the client's grid (%s)" % str(reports.get("wall", reports.get("fail", "no report"))))
		var walls := 0
		for id in B.pieces:
			if str(B.pieces[id]["kind"]) == "wall":
				walls += 1
		check(walls == 1, "host has the client's wall (%d)" % walls)
		check(me.count_item("planks") == 20, "host's own planks untouched (%d)" % me.count_item("planks"))
		await _wait_for(func() -> bool: return reports.has("reject") or reports.has("fail"), 30000)
		check(str(reports.get("reject", "")).contains("Not enough materials - need 4 planks (have 3)") and str(reports.get("reject", "")).ends_with("=3"),
			"host rejected a wall the client's 3 planks cannot pay for (%s)" % str(reports.get("reject", reports.get("fail", "no report"))))
		await _wait_for(func() -> bool: return reports.has("refund") or reports.has("fail"), 30000)
		check(str(reports.get("refund", "")).ends_with("=7"), "removing the wall refunded all 4 real planks (%s)" % str(reports.get("refund", reports.get("fail", "no report"))))
		await _wait_for(func() -> bool: return reports.has("loop") or reports.has("fail"), 40000)
		check(str(reports.get("loop", "")).contains("ok"), "client drop / pickup loop keeps its totals (%s)" % str(reports.get("loop", reports.get("fail", "no report"))))
		check(_mirror(cid, "planks") == 7, "host mirror after the loop: %d" % _mirror(cid, "planks"))
		await _wait_for(func() -> bool: return reports.has("deposit") or reports.has("fail"), 40000)
		var chest := 0
		for id in B.pieces:
			if str(B.pieces[id]["kind"]) == "chest":
				chest = int(id)
		check(chest != 0 and str(reports.get("deposit", "")).ends_with("chest=50 grid=51"), "client deposited 50 planks out of its grid (%s)" % str(reports.get("deposit", reports.get("fail", "no report"))))
		await _wait_for(func() -> bool: return reports.has("withdraw") or reports.has("fail"), 40000)
		check(str(reports.get("withdraw", "")).ends_with("chest=0 grid=101"), "client withdrew 50 real planks back (%s)" % str(reports.get("withdraw", reports.get("fail", "no report"))))
		check(chest != 0 and B.base.chest_count(chest, "planks") == 0, "host chest empty again (%d)" % (B.base.chest_count(chest, "planks") if chest != 0 else -1))
		var m2: bool = await _wait_for(func() -> bool: return _mirror(cid, "planks") == 101, 10000)
		check(m2, "host mirror follows the client's inventory (101 = %d)" % _mirror(cid, "planks"))
		await create_timer(1.0).timeout
	if pid > 0 and OS.is_process_running(pid):
		OS.kill(pid)
	print("RESULT  failures=%d" % fails)
	quit(1 if fails > 0 else 0)


func _client() -> void:
	if net.join("127.0.0.1", PORT) != OK:
		quit(1)
		return
	var ok: bool = await _wait_for(func() -> bool: return net.players.size() == 2 and net.get_local_player() != null, 30000)
	if not ok:
		net.report("fail:client sees players %s" % str(net.players.keys()))
		await create_timer(1.0).timeout
		quit(1)
		return
	var me = net.get_local_player()
	me.add_item("tool_hammer", 1)   # building needs the hammer in hand (Round 7); not a building material
	me.draw_tool("tool_hammer")
	var rejected := [""]
	B.build_rejected.connect(func(r: String) -> void: rejected[0] = r)
	await _wait_for(func() -> bool: return me.count_item("planks") == 20 and int(B.local_stock["planks"]) == 20, 15000)
	await create_timer(1.0).timeout   # let the host mirror our totals
	var p: Vector3 = me.global_position
	var gx := floori(p.x / B.CELL)
	var gz := floori(p.z / B.CELL)
	var wall_key := Vector4i(gx + 1, 0, gz, B.SLOT_EDGE_X)
	B.request_place("wall", wall_key)
	await _wait_for(func() -> bool: return B.slots.has(wall_key) and me.count_item("planks") == 16, 10000)
	net.report("wall:slot=%s planks=%d" % [str(B.slots.has(wall_key)), me.count_item("planks")])
	# spend down to 3 planks, then a wall (4) must be refused by the host
	me.remove_item("planks", 13)
	await create_timer(1.0).timeout
	rejected[0] = ""
	B.request_place("wall", Vector4i(gx + 2, 0, gz, B.SLOT_EDGE_X))
	await _wait_for(func() -> bool: return rejected[0] != "", 8000)
	await create_timer(0.5).timeout
	net.report("reject:%s planks=%d" % [rejected[0], me.count_item("planks")])
	# remove the wall: the full cost (4) comes back as real planks
	var wid: int = int(B.slots.get(wall_key, 0))
	B.request_remove(wid)
	await _wait_for(func() -> bool: return me.count_item("planks") == 7, 8000)
	net.report("refund:planks=%d" % me.count_item("planks"))
	# drop / pick up loop
	var loop_ok := true
	for _k in 3:
		var src := {}
		for c in me.grids:
			var arr: Array = me.grids[c]
			for i in arr.size():
				if str(arr[i]["key"]) == "planks":
					src = {"from": "grid", "c": c, "i": i}
		var r: Dictionary = InvGrid.move(me, src, {"to": "ground"}) if not src.is_empty() else {"ok": false}
		await create_timer(0.3).timeout
		var pile: Node = null
		for n in get_nodes_in_group("loot_item"):
			if str(n.get("item_id")) == "planks" and not n.is_queued_for_deletion():
				pile = n
		var mid: int = me.count_item("planks")
		var got: bool = pile != null and pile.interact(me)
		await create_timer(0.3).timeout
		loop_ok = loop_ok and bool(r.get("ok", false)) and mid == 0 and got and me.count_item("planks") == 7 and int(B.local_stock["planks"]) == 7
	await create_timer(1.0).timeout
	net.report("loop:%s planks=%d" % ["ok" if loop_ok else "bad", me.count_item("planks")])
	await create_timer(2.0).timeout   # the host reads its mirror (7) now
	# chest: get more planks (local grant = inventory items), build a chest, deposit 50, withdraw 50
	B.give("planks", 100)
	B.give("scrap", 10)
	await create_timer(1.0).timeout
	var chest_key := Vector4i(gx, 0, gz + 1, B.SLOT_BENCH)
	B.request_place("chest", chest_key)
	var placed: bool = await _wait_for(func() -> bool: return B.slots.has(chest_key), 8000)
	var cid: int = int(B.slots.get(chest_key, 0))
	await _wait_for(func() -> bool: return me.count_item("planks") == 101, 8000)   # 107 - 6
	await create_timer(1.0).timeout
	B.base.request_deposit(cid, "planks", 32)
	await create_timer(0.3).timeout
	B.base.request_deposit(cid, "planks", 18)
	await _wait_for(func() -> bool: return B.base.chest_count(cid, "planks") == 50 and me.count_item("planks") == 51, 8000)
	net.report("deposit:placed=%s chest=%d grid=%d" % [str(placed), B.base.chest_count(cid, "planks"), me.count_item("planks")])
	B.base.request_withdraw(cid, "planks", 50)
	await _wait_for(func() -> bool: return B.base.chest_count(cid, "planks") == 0 and me.count_item("planks") == 101, 8000)
	net.report("withdraw:chest=%d grid=%d" % [B.base.chest_count(cid, "planks"), me.count_item("planks")])
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 8000:
		await create_timer(0.2).timeout
	quit(0)

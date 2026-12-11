extends SceneTree
## Two-process co-op check of worn-gear replication (Player.equip_net -> get_equipped / equipment_changed on the other
## peer) with the REAL scenes/player/player.tscn: the host wears a damaged vest, the client sees id + durability; the
## client puts on a helmet and drops its primary, the host sees both. Armor / helmet are test-only dummy defs.
## Run: godot --headless --path . --script res://tests/t_equip_mp.gd            (host; launches the client itself)

const FullKit := preload("res://tests/full_kit.gd")   ## the old every-gun kit (players now start with their character kit)
const ItemDB := preload("res://scripts/world/item_db.gd")
const PORT := 17931
const SEED := 77

var role := "host"
var net: Node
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


func _defs() -> void:
	var items: Dictionary = ItemDB._items()
	items["test_vest"] = {"name": "Test Vest", "type": "armor", "equip_slot": "armor", "stack": 1, "cells": [3, 3], "max_durability": 60.0}
	items["test_helmet"] = {"name": "Test Helmet", "type": "helmet", "equip_slot": "helmet", "stack": 1, "cells": [2, 2], "max_durability": 40.0}


func _run() -> void:
	await physics_frame
	_defs()
	net = root.get_node_or_null("Net")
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


func _host() -> void:
	net.client_report.connect(func(_from: int, msg: String) -> void:
		print("[host] client says: ", msg)
		reports[msg.get_slice(":", 0)] = msg)
	check(net.host(PORT, SEED) == OK, "host() ok")
	var pid := OS.create_process(OS.get_executable_path(), ["--headless", "--path", ProjectSettings.globalize_path("res://"),
		"--script", "res://tests/t_equip_mp.gd", "--", "client"])
	check(pid > 0, "client process launched")
	var ok: bool = await _wait_for(func() -> bool: return net.players.size() == 2, 30000)
	check(ok, "host sees 2 players (%s)" % str(net.players.keys()))
	if ok:
		await create_timer(1.5).timeout
		var me = net.players[1]
		FullKit.apply(me)   # the old kit's backpack (backpack_id replication check) and primary gun
		var other_id := 0
		for id in net.players:
			if id != 1:
				other_id = id
		var them = net.players[other_id]
		me.set_equipped("armor", {"id": "test_vest", "durability": 33.0, "max_durability": 60.0})
		var changed: Array = []
		them.equipment_changed.connect(func(s: String) -> void: changed.append(s))
		await _wait_for(func() -> bool: return reports.has("vest_ok") or reports.has("fail"), 20000)
		check(reports.has("vest_ok"), "client sees the host's vest with durability 33 (%s)" % str(reports.get("vest_ok", reports.get("fail", "no report"))))
		var got: bool = await _wait_for(func() -> bool:
			return str(them.get_equipped("helmet").get("id", "")) == "test_helmet" and them.get_equipped("primary").is_empty(), 20000)
		check(got, "host sees the client's helmet and empty primary: helmet=%s primary=%s" % [str(them.get_equipped("helmet")), str(them.get_equipped("primary"))])
		check(is_equal_approx(float(them.get_equipped("helmet").get("durability", -1)), 21.0), "client helmet durability 21 replicated")
		check(changed.has("helmet") and changed.has("primary"), "host: equipment_changed fired for the remote player's slots (%s)" % str(changed))
		check(them.backpack_id == WeaponDB.START_BACKPACK, "remote backpack_id still replicates (%s)" % them.backpack_id)
		await create_timer(1.0).timeout
	if pid > 0 and OS.is_process_running(pid):
		OS.kill(pid)
	print("RESULT  failures=%d" % fails)
	quit(1 if fails > 0 else 0)


func _client() -> void:
	if net.join("127.0.0.1", PORT) != OK:
		quit(1)
		return
	var ok: bool = await _wait_for(func() -> bool: return net.players.size() == 2, 30000)
	if not ok:
		net.report("fail:client sees players %s" % str(net.players.keys()))
		await create_timer(1.0).timeout
		quit(1)
		return
	var me = net.players[net.local_id()]
	FullKit.apply(me)   # the old kit: a primary gun to drop (see below)
	var host_p = net.players[1]
	var got: bool = await _wait_for(func() -> bool:
		return str(host_p.get_equipped("armor").get("id", "")) == "test_vest" and is_equal_approx(float(host_p.get_equipped("armor").get("durability", -1)), 33.0), 20000)
	net.report(("vest_ok:" if got else "fail:vest ") + str(host_p.get_equipped("armor")))
	me.set_equipped("helmet", {"id": "test_helmet", "durability": 21.0, "max_durability": 40.0})
	var InvGrid = load("res://scripts/player/inventory_grid.gd")
	InvGrid.move(me, {"from": "slot", "slot": "primary"}, {"to": "ground"})
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 12000:
		await create_timer(0.2).timeout
	quit(0)

extends SceneTree
## Co-op: two players pick DIFFERENT characters and each gets its own kit and home (real main.tscn, classic world).
## The host plays the Farmer (Net.character), the client process is started with `--character=soldier` (the
## command-line flag, no select screen). Checks on both sides: own kit + own home, and the other player's replicated
## character / position / gun in hand. The client joins after the host is in the game (a late joiner picks too).
## Run: godot --headless --path . --script res://tests/t_character_mp.gd       (host; launches the client itself)

const Characters := preload("res://scripts/player/characters.gd")
const PORT := 17987

var role := "host"
var net: Node
var fails := 0
var reports := {}


func check(cond: bool, label: String) -> void:
	print("[%s] %s  %s" % [role, "PASS" if cond else "FAIL", label])
	if not cond:
		fails += 1


func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	if a.size() > 0 and a[0] == "client":
		role = "client"
	_run.call_deferred()


func _wait_for(cond: Callable, timeout_ms: int) -> bool:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < timeout_ms:
		if cond.call():
			return true
		await create_timer(0.1).timeout
	return cond.call()


func _main() -> Node:
	var main: Node = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	current_scene = main
	return main


func _flat_d(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x, a.z).distance_to(Vector2(b.x, b.z))


func _run() -> void:
	await physics_frame
	net = root.get_node_or_null("Net")
	net.world_id = 1
	if role == "host":
		await _host()
	else:
		await _client()


func _host() -> void:
	net.client_report.connect(func(_from: int, msg: String) -> void:
		print("[host] client says: ", msg)
		reports[msg.get_slice(":", 0)] = msg)
	net.character = "farmer"
	check(net.host(PORT, 99) == OK, "host() ok")
	var main := _main()
	var ok: bool = await _wait_for(func() -> bool: return net.players.has(1), 20000)
	check(ok, "host player spawned")
	var me = net.players.get(1)
	var w = main.world
	check(me != null and me.character == "farmer" and me.weapons.weapon_ids() == ["shotgun"], "host plays the Farmer with the shotgun")
	check(me != null and _flat_d(me.global_position, w.character_spawn_point("farmer", 0)) < 3.0, "host starts at the farmer home")
	var pid := OS.create_process(OS.get_executable_path(), ["--headless", "--path", ProjectSettings.globalize_path("res://"),
		"--script", "res://tests/t_character_mp.gd", "--", "client", "--character=soldier"])
	check(pid > 0, "client process launched (--character=soldier)")
	ok = await _wait_for(func() -> bool: return net.players.size() == 2, 60000)
	check(ok, "host sees 2 players")
	if ok:
		var them = null
		for id in net.players:
			if id != 1:
				them = net.players[id]
		var slot: int = net.spawn_slot_for(int(str(them.name)))
		var home: Vector3 = w.character_spawn_point("soldier", slot)
		var seen: bool = await _wait_for(func() -> bool:
			return str(them.character) == "soldier" and _flat_d(them.global_position, home) < 3.0 and str(them.equipped_id) == "m4", 40000)
		check(seen, "host sees the client as the Soldier at the soldier home with the M4 in hand (char %s, %.1f m off, gun %s)" % [them.character, _flat_d(them.global_position, home), them.equipped_id])
		await _wait_for(func() -> bool: return reports.has("kit") or reports.has("fail"), 30000)
		check(reports.has("kit") and str(reports["kit"]).contains("ok"), "client: own kit + home (%s)" % str(reports.get("kit", reports.get("fail", "no report"))))
		await _wait_for(func() -> bool: return reports.has("host_seen"), 20000)
		check(reports.has("host_seen") and str(reports["host_seen"]).contains("ok"), "client sees the host as the Farmer at the farm (%s)" % str(reports.get("host_seen", "no report")))
		check(me.character == "farmer" and me.weapons.weapon_ids() == ["shotgun"], "the client's choice did not change the host's character / kit")
	await create_timer(1.0).timeout
	if pid > 0 and OS.is_process_running(pid):
		OS.kill(pid)
	print("---- t_character_mp: %d FAIL" % fails)
	quit(1 if fails > 0 else 0)


func _client() -> void:
	check(net.local_character() == "soldier", "--character=soldier picks the Soldier without the screen")
	if net.join("127.0.0.1", PORT) != OK:
		quit(1)
		return
	var got_seed: bool = await _wait_for(func() -> bool: return net.world_seed != 0, 30000)
	if not got_seed:
		quit(1)
		return
	var main := _main()
	var ok: bool = await _wait_for(func() -> bool: return net.players.size() == 2 and net.get_local_player() != null, 30000)
	if not ok:
		net.report("fail:client sees players %s" % str(net.players.keys()))
		await create_timer(1.0).timeout
		quit(1)
		return
	await create_timer(1.0).timeout
	var me = net.get_local_player()
	var w = main.world
	var home: Vector3 = w.character_spawn_point("soldier", net.spawn_slot_for(net.local_id()))
	var kit_ok: bool = me.character == "soldier" and me.weapons.has_weapon("m4") and me.weapons.has_weapon("pistol") \
		and me.weapons.slots.size() == 2 and me.count_item("556") == 60 and str(me.get_equipped("rig").get("id", "")) == "rig_chest" \
		and me.get_equipped("melee").get("id", "") == "pocket_knife" and _flat_d(me.global_position, home) < 3.0
	net.report("kit:%s char=%s guns=%s 556=%d rig=%s home_off=%.1f" % ["ok" if kit_ok else "BAD", me.character, str(me.weapons.weapon_ids()),
		me.count_item("556"), str(me.get_equipped("rig")), _flat_d(me.global_position, home)])
	var host_p = net.players[1]
	var fhome: Vector3 = w.character_spawn_point("farmer", 0)
	var seen: bool = await _wait_for(func() -> bool:
		return str(host_p.character) == "farmer" and _flat_d(host_p.global_position, fhome) < 3.0 and str(host_p.equipped_id) == "shotgun", 20000)
	net.report("host_seen:%s char=%s off=%.1f gun=%s" % ["ok" if seen else "BAD", host_p.character, _flat_d(host_p.global_position, fhome), host_p.equipped_id])
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 8000:
		await create_timer(0.2).timeout
	quit(0)

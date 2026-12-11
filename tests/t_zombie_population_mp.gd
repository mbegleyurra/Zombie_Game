extends SceneTree
## Fixed zombie population in co-op (2 processes, world 2): host + a LATE-joining client.
## Run: godot --headless --path . --script res://tests/t_zombie_population_mp.gd   (host; launches the client itself)
## Checks:
##   - host places exactly POPULATION[2]; the late joiner receives every living zombie (same alive count)
##   - dormant zombies are hidden on the client too; the client walking up to one wakes it on both peers, at the
##     position the host has for it
##   - host kills 6 (3 awake near the host, 3 dormant far away): both peers drop by exactly 6, permanently
##   - 3+ day/night cycles with the host moving: alive count never increases on the host or the client, no zombie is
##     created (spawned_total unchanged), no nightfall horde
## Unusual port (17953) so it does not collide with other MP tests.

const PORT := 17953
const SEED := 777123
const ZS = preload("res://scripts/zombies/spawner.gd")

var role := "host"
var net: Node
var reports := {}
var report_log: Array = []
var fails := 0


func check(cond: bool, label: String) -> void:
	if cond:
		print("[%s] PASS  %s" % [role, label])
	else:
		fails += 1
		print("[%s] FAIL  %s" % [role, label])


func info(msg: String) -> void:
	print("[%s] INFO  %s" % [role, msg])


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		role = args[0]
	_run.call_deferred()


func _wait_for(cond: Callable, timeout: float) -> bool:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < int(timeout * 1000.0):
		if cond.call():
			return true
		await physics_frame
	return cond.call()


func _boot_main() -> Node:
	var main: Node = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	current_scene = main
	return main


func _run() -> void:
	await physics_frame
	net = root.get_node_or_null("Net")
	if role == "host":
		await _host()
	else:
		await _client()


func _alive(sp) -> int:
	var n := 0
	for c in sp.container.get_children():
		if c is Zombie and c.state_id != Zombie.State.DEAD and not c.is_queued_for_deletion():
			n += 1
	return n


# ================================================================== host

var _route_t := 0.0


func _move_host(main: Node, p: Node3D, dt: float) -> void:
	# loop through downtown, suburbs and fields at 9 m/s
	var route := [Vector2(-60, 60), Vector2(60, -60), Vector2(200, -60), Vector2(200, 120), Vector2(-60, 60)]
	var total := 0.0
	for i in route.size() - 1:
		total += (route[i] as Vector2).distance_to(route[i + 1])
	_route_t = fmod(_route_t + dt * 9.0, total)
	var acc := 0.0
	for i in route.size() - 1:
		var seg: float = (route[i] as Vector2).distance_to(route[i + 1])
		if acc + seg >= _route_t:
			var q: Vector2 = (route[i] as Vector2).lerp(route[i + 1], (_route_t - acc) / seg)
			p.global_position = Vector3(q.x, float(main.world.get_height(q.x, q.y)) + 1.0, q.y)
			p.velocity = Vector3.ZERO
			return
		acc += seg


func _host() -> void:
	net.client_report.connect(func(_from: int, msg: String) -> void:
		var key := msg.get_slice(":", 0)
		reports[key] = msg.substr(key.length() + 1)
		report_log.append([Time.get_ticks_msec(), key, msg.substr(key.length() + 1)]))
	net.world_id = 2
	check(net.host(PORT, SEED) == OK, "host() ok on port %d" % PORT)
	var main := _boot_main()
	var sp = main.spawner
	await _wait_for(func() -> bool: return sp.populated and sp.initial_population > 0, 60.0)
	var want: int = int(ZS.POPULATION[2])
	await _wait_for(func() -> bool: return net.get_local_player() != null, 30.0)
	var hp = net.get_local_player()
	check(hp != null, "host player exists")
	if hp == null:
		quit(1)
		return
	hp.dev_god = true
	check(sp.initial_population == want and sp.alive_count() == want, "host placed exactly %d (placed %d, alive %d)" % [want, sp.initial_population, sp.alive_count()])
	var n0: int = sp.alive_count()
	var made0: int = sp.spawned_total
	var made_during := [0]
	sp.zombie_spawned.connect(func(_z) -> void: made_during[0] += 1)
	var dn = get_first_node_in_group("daynight")
	dn.day_length_seconds = 20.0
	dn.set_time(10.0)
	# play a while before the late join
	var t0 := Time.get_ticks_msec()
	var host_prev: int = sp.alive_count()
	var host_incr := 0
	while Time.get_ticks_msec() - t0 < 6000:
		_move_host(main, hp, 1.0 / 60.0)
		await physics_frame
	# ---- late join
	var pid := OS.create_process(OS.get_executable_path(), ["--headless", "--path", ProjectSettings.globalize_path("res://"),
		"--script", "res://tests/t_zombie_population_mp.gd", "--", "client"])
	check(pid > 0, "client launched (late joiner)")
	var got: bool = await _wait_for(func() -> bool:
		_move_host(main, hp, 1.0 / 60.0)
		return reports.has("zhello"), 120.0)
	check(got, "late joiner reported its zombies")
	var d := _kv(reports.get("zhello", ""))
	info("client after join: %s (host alive %d, dormant %d)" % [str(d), sp.alive_count(), sp.dormant_count()])
	check(int(d.get("alive", "-1")) == sp.alive_count(), "late joiner sees the same living population (client %s, host %d)" % [d.get("alive", "?"), sp.alive_count()])
	check(int(d.get("nodes", "-1")) == sp.container.get_child_count(), "late joiner has every zombie node (client %s, host %d)" % [d.get("nodes", "?"), sp.container.get_child_count()])
	check(int(d.get("hidden", "0")) > want / 2, "most zombies are dormant / hidden on the late joiner (%s)" % d.get("hidden", "?"))
	info("late joiner's longest frame after the first zombie arrived: %s ms" % d.get("maxframe", "?"))
	var burst_max: int = ZS.REVEAL_WINDOW + ZS.REVEAL_PER_TICK
	check(int(d.get("burst", "9999")) <= burst_max, "population streams in flow-controlled: at most %s zombies built in one client frame (limit %d)" % [d.get("burst", "?"), burst_max])
	# ---- client walks up to a dormant zombie
	got = await _wait_for(func() -> bool: return reports.has("zwake"), 40.0)
	check(got, "client reported the wake check")
	if got:
		var w := _kv(reports["zwake"])
		var hz = sp.container.get_node_or_null(str(w.get("name", "")))
		check(hz != null, "host has the zombie the client approached (%s)" % w.get("name", "?"))
		check(w.get("client_awake", "") == "1", "client-side: the zombie woke and is visible when the client came near")
		if hz != null:
			var dl: Array = []
			for pl in get_nodes_in_group("players"):
				dl.append("%s %.0f m dead=%s" % [pl.name, (pl as Node3D).global_position.distance_to(hz.global_position), pl.is_dead])
			info("host: zombie %s tier %d state %d, players: %s" % [hz.name, sp.tier_of(hz), hz.state_id, str(dl)])
			check(not sp.is_dormant(hz), "host-side: the client player's approach woke the zombie")
			var cpos := Vector3(float(w.get("x", "0")), float(w.get("y", "0")), float(w.get("z", "0")))
			var dd: float = Vector2(cpos.x, cpos.z).distance_to(Vector2(hz.global_position.x, hz.global_position.z))
			check(dd < 3.0, "client shows it where the host has it (%.2f m apart)" % dd)
	# ---- kills: 3 awake near the host + 3 dormant far away
	var before: int = sp.alive_count()
	var awake: Array = []
	var asleep: Array = []
	for c in sp.container.get_children():
		var z := c as Zombie
		if z == null or z.state_id == Zombie.State.DEAD:
			continue
		if sp.is_dormant(z):
			asleep.append(z)
		else:
			awake.append(z)
	awake.sort_custom(func(a, b): return a.global_position.distance_to(hp.global_position) < b.global_position.distance_to(hp.global_position))
	var victims: Array = awake.slice(0, 3) + asleep.slice(0, 3)
	check(victims.size() == 6, "6 victims (3 awake, 3 dormant)")
	for z in victims:
		z.request_damage(100000.0, true, 1)
	await physics_frame
	check(sp.alive_count() == before - 6, "host: killing 6 lowers the count by exactly 6 (%d -> %d)" % [before, sp.alive_count()])
	var target: int = sp.alive_count()
	var kill_ms := Time.get_ticks_msec()
	got = await _wait_for(func() -> bool:
		_move_host(main, hp, 1.0 / 60.0)
		return _client_alive_after(kill_ms) == target, 15.0)
	check(got, "client: the 6 kills replicate (client alive %d, want %d)" % [_client_alive_after(kill_ms), target])
	# ---- 3+ day/night cycles with the host moving
	var nightfalls := 0
	var was_night := false
	host_prev = sp.alive_count()
	var enet := (root.multiplayer.multiplayer_peer as ENetMultiplayerPeer).host
	enet.pop_statistic(ENetConnection.HOST_TOTAL_SENT_DATA)   # reset the counter
	t0 = Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 75000:
		_move_host(main, hp, 1.0 / 60.0)
		hp.health = hp.max_health
		await physics_frame
		var a: int = sp.alive_count()
		if a > host_prev:
			host_incr += 1
		host_prev = a
		var night: bool = sp.night_factor > 0.6
		if night and not was_night:
			nightfalls += 1
		was_night = night
	var sent: float = enet.pop_statistic(ENetConnection.HOST_TOTAL_SENT_DATA)
	var kbps: float = sent / 1024.0 / (float(Time.get_ticks_msec() - t0) / 1000.0)
	info("host -> 1 client upload during the cycles: %.1f KB/s (%d zombies, %d dormant)" % [kbps, sp.alive_count(), sp.dormant_count()])
	check(kbps < 120.0, "bandwidth stays sane with the whole population (%.1f KB/s per client)" % kbps)
	info("cycles: nightfalls %d, host alive %d, spawned_total %d -> %d, dormant %d" % [nightfalls, sp.alive_count(), made0, sp.spawned_total, sp.dormant_count()])
	check(nightfalls >= 3, "3+ nightfalls during the co-op run (%d)" % nightfalls)
	check(host_incr == 0 and sp.alive_count() <= target, "host: alive count never increased (%d increases, %d now, %d after kills)" % [host_incr, sp.alive_count(), target])
	check(made_during[0] == 0 and sp.spawned_total == made0, "host: no zombie created during co-op play (%d)" % made_during[0])
	# client counts over the whole run never increased
	var c_prev := -1
	var c_incr := 0
	var c_n := 0
	var c_max_after_kill := -1
	for e in report_log:
		if e[1] != "zc":
			continue
		var a := int(_kv(e[2]).get("alive", "-1"))
		c_n += 1
		if c_prev >= 0 and a > c_prev:
			c_incr += 1
		c_prev = a
		if int(e[0]) > kill_ms + 6000:
			c_max_after_kill = maxi(c_max_after_kill, a)
	info("client count reports: %d, last %d, max 6+ s after the kills %d" % [c_n, c_prev, c_max_after_kill])
	check(c_n > 50, "client reported its count throughout (%d reports)" % c_n)
	check(c_incr == 0, "client: alive count never increased (%d increases)" % c_incr)
	check(c_prev == sp.alive_count() and c_max_after_kill <= target, "client ends with the host's count (%d vs %d), never above the post-kill count" % [c_prev, sp.alive_count()])
	if pid > 0 and OS.is_process_running(pid):
		OS.kill(pid)
	print("RESULT  failures=%d" % fails)
	quit(1 if fails > 0 else 0)


func _client_alive_after(ms: int) -> int:
	var last := -1
	for e in report_log:
		if e[1] == "zc" and int(e[0]) > ms:
			last = int(_kv(e[2]).get("alive", "-1"))
	return last


func _kv(s: String) -> Dictionary:
	var d := {}
	for kv in s.split("|"):
		d[kv.get_slice("=", 0)] = kv.get_slice("=", 1)
	return d


# ================================================================== client

func _client() -> void:
	if net.join("127.0.0.1", PORT) != OK:
		quit(1)
		return
	var ok: bool = await _wait_for(func() -> bool: return net.world_seed == SEED, 30.0)
	if not ok:
		quit(3)
		return
	net.server_closed.connect(func() -> void:
		var sp0 = main_ref[0].spawner if main_ref[0] != null and is_instance_valid(main_ref[0]) else null
		print("[client] INFO  SERVER CLOSED at %d ms: max frame gap %d ms, zombies %d" % [Time.get_ticks_msec(), _max_gap, sp0.container.get_child_count() if sp0 != null else -1]))
	var main := _boot_main()
	main_ref[0] = main
	_frame_watch(main)
	var cid: int = net.local_id()
	await _wait_for(func() -> bool: return is_instance_valid(net.players.get(cid)) and net.players.size() >= 2, 60.0)
	var me = net.players.get(cid)
	var sp = main.spawner
	# wait until the replicated population stops growing (initial spawn burst)
	var last := -1
	var stable_since := Time.get_ticks_msec()
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 60000:
		await create_timer(0.25).timeout
		var n: int = sp.container.get_child_count()
		if n != last:
			last = n
			stable_since = Time.get_ticks_msec()
		elif n > 0 and Time.get_ticks_msec() - stable_since > 3000:
			break
	await create_timer(1.0).timeout   # one dormancy pass on this peer
	var hidden := 0
	for c in sp.container.get_children():
		if not c.visible:
			hidden += 1
	net.report("zhello:alive=%d|nodes=%d|hidden=%d|dormant=%d|maxframe=%d|burst=%d" % [_alive(sp), sp.container.get_child_count(), hidden, sp.dormant_count(), _max_gap, _max_burst])
	# count reporter (every 0.5 s until the host kills us)
	_report_loop(sp)
	# walk up to a dormant zombie far from both players
	if me != null:
		me.dev_god = true
		var pick: Zombie = null
		for c in sp.container.get_children():
			var z := c as Zombie
			if z != null and sp.is_dormant(z) and z.state_id != Zombie.State.DEAD and z.global_position.distance_to(me.global_position) > 200.0:
				pick = z
				break
		if pick != null:
			var zp: Vector3 = pick.global_position
			var dir := Vector3(1, 0, 0) if zp.x < 0.0 else Vector3(-1, 0, 0)
			var spot: Vector3 = zp + dir * 30.0
			var woke := false
			var t1 := Time.get_ticks_msec()
			while Time.get_ticks_msec() - t1 < 8000:
				me.global_position = Vector3(spot.x, float(main.world.get_height(spot.x, spot.z)) + 1.0, spot.z)
				me.velocity = Vector3.ZERO
				await physics_frame
				if not sp.is_dormant(pick) and pick.visible:
					woke = true
					break
			# give the host time to wake it too and send a fresh position
			var t2 := Time.get_ticks_msec()
			while Time.get_ticks_msec() - t2 < 1500:
				me.global_position = Vector3(spot.x, float(main.world.get_height(spot.x, spot.z)) + 1.0, spot.z)
				await physics_frame
			var pp: Vector3 = pick.global_position
			net.report("zwake:name=%s|client_awake=%d|x=%f|y=%f|z=%f" % [pick.name, 1 if woke else 0, pp.x, pp.y, pp.z])
		else:
			net.report("zwake:name=none|client_awake=0")
	await create_timer(200.0).timeout
	quit(0)


var _max_gap := 0
var _max_burst := 0
var main_ref: Array = [null]


## Longest frame on the client while the population streams in.
func _frame_watch(main: Node) -> void:
	var last := Time.get_ticks_msec()
	var last_n := 0
	var n := 0
	while n < 900:
		await process_frame
		var now := Time.get_ticks_msec()
		var sp = main.spawner if is_instance_valid(main) else null
		var cnt: int = sp.container.get_child_count() if sp != null and sp.container != null else 0
		_max_burst = maxi(_max_burst, cnt - last_n)
		last_n = cnt
		if cnt == 0:
			last = now   # world still loading: not part of the population stream
			continue
		_max_gap = maxi(_max_gap, now - last)
		if now - last > 500:
			print("[client] INFO  long frame %d ms at %d ms, zombies %d" % [now - last, now, cnt])
		last = now
		n += 1


func _report_loop(sp) -> void:
	while true:
		await create_timer(0.5).timeout
		if sp == null or not is_instance_valid(sp):
			return
		net.report("zc:alive=%d|nodes=%d" % [_alive(sp), sp.container.get_child_count()])

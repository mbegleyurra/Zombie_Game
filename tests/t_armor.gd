extends SceneTree
## Armour (scripts/items/armor_system.gd) + skeletons gone from the open worlds.
##   1. absorb(): stated % per part, durability wear, protection falls with durability, broken = nothing, head vs torso,
##      helmet + vest stacking, speed penalty, part rolls (zombie 25% head)
##   2. a real zombie strike on the host player is reduced while armour is worn (fallback meta equipment)
##   3. a second peer (client process) sees the host's worn armour on its third-person model, the host sees the
##      client's, and a head shot on the client is reduced by the client's helmet (relay carries the struck part)
##   4. loot: tables roll armour where it belongs, baked containers get rare bonus armour deterministically
##   5. no skeletons outdoors in world1 over a long night sample, and (child process) in world2
## Run: godot --headless --path . --script res://tests/t_armor.gd      (add `-- host no_w2` to skip the world2 run)
## Helper processes: `-- client` (joins the host), `-- w2` (world2 night sample).

const ArmorSystem = preload("res://scripts/items/armor_system.gd")
const ItemDB = preload("res://scripts/world/item_db.gd")
const PORT := 17933
const SEED := 424242

var role := "host"
var no_w2 := false
var net: Node
var reports := {}
var fails := 0


func check(cond: bool, label: String) -> void:
	if cond:
		print("[%s] PASS  %s" % [role, label])
	else:
		fails += 1
		print("[%s] FAIL  %s" % [role, label])


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		role = args[0]
	no_w2 = args.has("no_w2")
	_run.call_deferred()


func _wait_for(cond: Callable, timeout: float) -> bool:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < int(timeout * 1000.0):
		if cond.call():
			return true
		await process_frame
	return cond.call()


func _secs(s: float) -> void:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < int(s * 1000.0):
		await process_frame


func _boot_main() -> Node:
	var main: Node = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	current_scene = main
	return main


func _run() -> void:
	await physics_frame
	net = root.get_node_or_null("Net")
	match role:
		"client":
			await _client()
		"w2":
			await _w2()
		_:
			await _host()


# ================================================================== 1. absorb unit checks

func _unit() -> void:
	var n := Node.new()
	root.add_child(n)
	check(ArmorSystem.all_armor_ids().size() == 6, "6 armour items in ItemDB (%s)" % str(ArmorSystem.all_armor_ids()))
	for id in ArmorSystem.all_armor_ids():
		var d := ItemDB.get_item(id)
		var fp := ItemDB.footprint(id)
		var slot := str(d.get("equip_slot", ""))
		check(slot == "helmet" or slot == "armor", "%s has equip_slot (%s)" % [id, slot])
		check(fp == (Vector2i(2, 2) if slot == "helmet" else Vector2i(3, 3)), "%s grid size %s" % [id, fp])
		check(float(d["protection"]) > 0.0 and float(d["protection"]) < 1.0 and float(d["max_durability"]) > 0.0 \
			and float(d["speed_mult"]) <= 1.0 and float(d["speed_mult"]) >= 0.9, "%s stats sane" % id)
		check(ResourceLoader.exists(str(d["worn_model"])), "%s worn model exists" % id)
		check(FileAccess.file_exists("res://assets/icons/%s.png" % id), "%s icon assets/icons/%s.png exists" % [id, id])
	# helmet only
	ArmorSystem.wear(n, "helmet_riot")
	var out := ArmorSystem.absorb(n, 10.0, "head")
	check(is_equal_approx(out, 10.0 * (1.0 - 0.45)), "riot helmet stops 45%% of a head hit (10 -> %.2f)" % out)
	var st := ArmorSystem.get_equipped(n, "helmet")
	check(is_equal_approx(float(st["durability"]), 60.0 - 10.0 * ArmorSystem.WEAR_PER_DAMAGE), "durability drops by wear x damage (%.1f)" % float(st["durability"]))
	check(is_equal_approx(ArmorSystem.absorb(n, 10.0, "torso"), 10.0), "helmet does not protect the torso")
	check(is_equal_approx(ArmorSystem.absorb(n, 10.0, "limbs"), 10.0), "nothing protects arms / legs")
	# protection scales with durability
	ArmorSystem.set_equipped(n, "helmet", {"id": "helmet_riot", "durability": 30.0, "max_durability": 60.0})
	var half := ArmorSystem.absorb(n, 10.0, "head")
	var want := 10.0 * (1.0 - 0.45 * lerpf(ArmorSystem.WORN_FLOOR, 1.0, 0.5))
	check(is_equal_approx(half, want) and half > 5.5, "half-worn helmet protects less (%.2f, want %.2f)" % [half, want])
	# broken
	ArmorSystem.set_equipped(n, "helmet", {"id": "helmet_riot", "durability": 0.0, "max_durability": 60.0})
	check(is_equal_approx(ArmorSystem.absorb(n, 10.0, "head"), 10.0), "broken helmet (0 durability) protects nothing")
	check(float(ArmorSystem.get_equipped(n, "helmet")["durability"]) == 0.0, "broken helmet stays at 0")
	# wears out to broken
	ArmorSystem.wear(n, "helmet_moto")
	for _i in 20:
		ArmorSystem.absorb(n, 10.0, "head")
	check(float(ArmorSystem.get_equipped(n, "helmet")["durability"]) == 0.0, "repeated hits break the helmet")
	# vest: torso yes, head no; stacking with a helmet
	ArmorSystem.wear(n, "helmet_scrap")
	ArmorSystem.wear(n, "armor_police_vest")
	check(is_equal_approx(ArmorSystem.absorb(n, 20.0, "torso"), 20.0 * 0.6), "police vest stops 40% of a torso hit")
	check(is_equal_approx(ArmorSystem.absorb(n, 20.0, "chest"), 20.0 * 0.6) or ArmorSystem.absorb(n, 20.0, "chest") < 20.0, "vest covers chest")
	ArmorSystem.wear(n, "helmet_scrap")
	ArmorSystem.wear(n, "armor_scrap_plate")
	var head_hit := ArmorSystem.absorb(n, 20.0, "head")
	var torso_hit := ArmorSystem.absorb(n, 20.0, "stomach")
	check(is_equal_approx(head_hit, 20.0 * 0.45), "helmet + vest: head hit only the helmet's 55%% (%.2f)" % head_hit)
	check(is_equal_approx(torso_hit, 20.0 * 0.4), "helmet + vest: stomach hit only the plate carrier's 60%% (%.2f)" % torso_hit)
	check(head_hit != torso_hit, "head and torso protection differ")
	var h_d := float(ArmorSystem.get_equipped(n, "helmet")["durability"])
	var a_d := float(ArmorSystem.get_equipped(n, "armor")["durability"])
	check(h_d < 80.0 and a_d < 120.0, "each piece wore only from its own hit (helmet %.0f/80, plate %.0f/120)" % [h_d, a_d])
	var sm := ArmorSystem.speed_mult(n)
	check(is_equal_approx(sm, 0.97 * 0.93), "speed penalty = product of worn speed_mult (%.3f)" % sm)
	check(ArmorSystem.look_of(n) == "helmet_scrap|armor_scrap_plate", "look string %s" % ArmorSystem.look_of(n))
	# part rolls
	var heads := 0
	var n_roll := 2000
	for _i in n_roll:
		if ArmorSystem.pick_part(n, false, 0) == "head":
			heads += 1
	check(absf(float(heads) / n_roll - ArmorSystem.ZOMBIE_HEAD_CHANCE) < 0.04, "zombie hits land on the head ~25%% (%d / %d)" % [heads, n_roll])
	check(ArmorSystem.pick_part(n, true, 5) == "head", "a head shot is a head hit")
	n.free()


# ================================================================== 4. loot

func _loot(main: Node) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 99
	var seen := {}
	for table in ["police", "warehouse", "barn", "farm", "gas_station", "wild"]:
		for _i in 3000:
			for it in ItemDB.roll_table(table, rng):
				if ArmorSystem.is_armor(str(it["id"])):
					seen["%s:%s" % [table, it["id"]]] = int(seen.get("%s:%s" % [table, it["id"]], 0)) + 1
	check(seen.has("police:armor_police_vest") and seen.has("police:helmet_riot"), "police table rolls the police vest and riot helmet")
	check(seen.has("warehouse:armor_scrap_plate") and seen.has("warehouse:helmet_scrap"), "warehouse / workshop table rolls scrap armour")
	check(seen.has("gas_station:helmet_moto"), "gas station rolls the motorcycle helmet")
	check(not seen.has("police:armor_tire") and not seen.has("gas_station:armor_scrap_plate"), "armour only where it belongs")
	var police_rate := float(seen.get("police:armor_police_vest", 0)) / 3000.0
	check(police_rate < 0.1, "armour stays rare (police vest in %.1f%% of police rolls)" % (police_rate * 100.0))
	# baked containers get deterministic bonus armour
	var bonus := 0
	var bonus_ids := {}
	for lid in 4000:
		var b := ArmorSystem.bonus_loot(lid, "police", "locker")
		bonus += b.size()
		for it in b:
			bonus_ids[str(it["id"])] = true
	check(bonus > 200 and bonus < 1600 and bonus_ids.has("armor_police_vest") and bonus_ids.has("helmet_riot"), "police lockers: rare bonus armour (%d / 4000)" % bonus)
	check(ArmorSystem.bonus_loot(17, "police", "locker") == ArmorSystem.bonus_loot(17, "police", "locker"), "bonus roll is deterministic")
	check(ArmorSystem.bonus_loot(17, "hospital", "med_cabinet").is_empty() and ArmorSystem.bonus_loot(5, "police", "fridge").is_empty(), "no armour in hospitals / fridges")
	var in_world := 0
	var where := {}
	for c in get_nodes_in_group("loot_container"):
		for it in c.contents:
			if ArmorSystem.is_armor(str(it["id"])):
				in_world += 1
				where[str(c.table)] = true
	check(in_world > 0, "world1 containers hold some armour (%d, tables %s)" % [in_world, str(where.keys())])


# ================================================================== 5. skeletons

func _night_sample(label: String, secs: float) -> void:
	var dn = get_first_node_in_group("daynight")
	if dn != null and dn.has_method("set_time"):
		dn.set_time(0.5)
	var zsp = get_first_node_in_group("spawner")
	var sk = zsp.skeletons if zsp != null else null
	check(sk != null and not ("open_world" in sk), "%s: SkeletonSpawner present, no open-world spawning" % label)
	zsp.enabled = true
	zsp.set_night_factor(1.0)
	var outdoor := 0
	var zombies_seen := 0
	var zombies_start: int = zsp.alive_count()
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < int(secs * 1000.0):
		await physics_frame
		if sk != null:
			for c in sk.container.get_children():
				if not c.guard:
					outdoor += 1
		zombies_seen = maxi(zombies_seen, zsp.alive_count())
	check(zombies_seen <= zombies_start, "%s: the night adds no zombies, fixed population (%d at dusk, peak %d)" % [label, zombies_start, zombies_seen])
	check(outdoor == 0, "%s: no skeleton spawned outdoors over a %.0f s night sample (%d seen)" % [label, secs, outdoor])
	zsp.enabled = false
	zsp.kill_all()


func _w2() -> void:
	net.world_id = 2
	check(net.host_solo(31477) == OK, "host_solo world2")
	var main := _boot_main()
	for _i in 60:
		await physics_frame
	check(int(main.world.world_id) == 2, "world2 loaded")
	await _night_sample("world2", 30.0)
	print("RESULT  failures=%d" % fails)
	quit(1 if fails > 0 else 0)


# ================================================================== host / client

func _launch() -> int:
	return OS.create_process(OS.get_executable_path(), ["--headless", "--path", ProjectSettings.globalize_path("res://"),
		"--script", "res://tests/t_armor.gd", "--", "client"])


func _host() -> void:
	_unit()
	net.client_report.connect(func(from: int, msg: String) -> void:
		reports[msg.get_slice(":", 0)] = [from, msg.get_slice(":", 1)])
	check(net.host(PORT, SEED) == OK, "host() ok")
	var main := _boot_main()
	for _i in 30:
		await physics_frame
	var sp = get_first_node_in_group("spawner")
	sp.enabled = false
	sp.kill_all()
	var me = net.players[1]
	me.dev_god = false

	# ---- 2. real zombie strikes: unarmoured, then armoured
	var hits: Array = []
	me.damaged.connect(func(a: float) -> void: hits.append(a))
	var raw := await _zombie_hits(sp, main, me, hits, 1)
	check(hits.size() >= 1 and absf(float(hits[0]) - raw) < 0.01, "unarmoured zombie hit deals full damage (%.2f, raw %.2f)" % [float(hits[0]) if hits.size() > 0 else -1.0, raw])
	me.respawn(me.global_position)
	ArmorSystem.wear(me, "helmet_scrap")
	ArmorSystem.wear(me, "armor_scrap_plate")
	hits.clear()
	raw = await _zombie_hits(sp, main, me, hits, 3)
	var all_reduced := hits.size() >= 3
	var parts_ok := true
	for h in hits:
		if float(h) >= raw - 0.01:
			all_reduced = false
		# each hit is the raw damage cut by either the helmet's or the plate carrier's (durability-scaled) protection
		var ratio := float(h) / raw
		if ratio > 0.62 or ratio < 0.35:
			parts_ok = false
	check(all_reduced, "armoured: every zombie hit is reduced (%s vs raw %.2f)" % [str(hits), raw])
	check(parts_ok, "armoured hits match helmet (55%) / plate (60%) protection")
	var worn_h := float(ArmorSystem.get_equipped(me, "helmet")["durability"])
	var worn_a := float(ArmorSystem.get_equipped(me, "armor")["durability"])
	check(worn_h < 80.0 or worn_a < 120.0, "zombie hits wore the armour down (helmet %.0f, plate %.0f)" % [worn_h, worn_a])
	await process_frame
	check(me.armor_look == "helmet_scrap|armor_scrap_plate", "host armor_look replicated property set (%s)" % me.armor_look)
	check(me._model != null and me._model.armor_ids().get("helmet", "") == "helmet_scrap", "host's own body model wears the helmet")

	# ---- 4. loot
	_loot(main)

	# ---- 3. second peer
	var pid := _launch()
	check(await _wait_for(func() -> bool: return net.players.size() == 2, 60.0), "client joined")
	var cid := 0
	for id in net.players:
		if id != 1:
			cid = id
	var cl = net.players.get(cid)
	check(await _wait_for(func() -> bool: return reports.has("seen_host_armor"), 60.0), "client reported the host's armour")
	if reports.has("seen_host_armor"):
		check(str(reports["seen_host_armor"][1]) == "helmet_scrap|armor_scrap_plate", "client sees host wearing helmet_scrap + plate carrier on the model (%s)" % reports["seen_host_armor"][1])
	check(await _wait_for(func() -> bool: return is_instance_valid(cl) and cl.armor_look == "helmet_riot|armor_police_vest", 30.0), "host sees the client's armour (replicated armor_look %s)" % (cl.armor_look if is_instance_valid(cl) else "?"))
	check(await _wait_for(func() -> bool: return is_instance_valid(cl) and cl._model != null and str(cl._model.armor_ids().get("armor", "")) == "armor_police_vest", 10.0), "host draws the police vest on the client's body")
	# head shot on the client: its riot helmet (owned by the client) stops 45%
	await _secs(1.0)
	var h0: float = cl.health
	cl.request_damage(20.0, true, 1)
	var dropped: bool = await _wait_for(func() -> bool: return cl.health < h0 - 1.0, 20.0)
	check(dropped, "client's replicated health dropped after the head shot (%.1f -> %.1f)" % [h0, cl.health])
	check(await _wait_for(func() -> bool: return reports.has("client_hit"), 20.0), "client reported the damage it took")
	if reports.has("client_hit"):
		var lost := float(reports["client_hit"][1])
		check(absf(lost - 11.0) < 0.01, "client head shot reduced by the client's own riot helmet (took %.2f of 20, want 11)" % lost)
	check(await _wait_for(func() -> bool: return reports.has("client_helmet_dur"), 20.0), "client reported its helmet durability")
	if reports.has("client_helmet_dur"):
		check(float(reports["client_helmet_dur"][1]) < 60.0, "client's helmet wore down on its own peer (%.1f)" % float(reports["client_helmet_dur"][1]))
	if pid > 0 and OS.is_process_running(pid):
		OS.kill(pid)

	# ---- 5. world1 night sample
	me.respawn(me.global_position)
	me.dev_god = true
	await _night_sample("world1", 40.0)

	if not no_w2:
		var out: Array = []
		var code := OS.execute(OS.get_executable_path(), ["--headless", "--path", ProjectSettings.globalize_path("res://"),
			"--script", "res://tests/t_armor.gd", "--", "w2"], out, true)
		var txt := "\n".join(PackedStringArray(out))
		for line in txt.split("\n"):
			if line.begins_with("[w2]"):
				print(line)
		check(code == 0 and txt.contains("no skeleton spawned outdoors"), "world2 child run passed (exit %d)" % code)
	print("RESULT  failures=%d" % fails)
	quit(1 if fails > 0 else 0)


## Puts a walker next to `target` until `want` hits landed (recorded by the damaged signal into `hits`). Returns the
## raw damage of one strike (attack_damage x night bonus).
func _zombie_hits(sp: Node, main: Node, target: Node, hits: Array, want: int) -> float:
	var tp: Vector3 = target.global_position
	var z = sp.spawn_zombie_at(Vector3(tp.x + 1.3, tp.y + 0.2, tp.z), false, 0)
	var raw: float = z.attack_damage * (1.0 + 0.3 * z.night_mult)
	var t0 := Time.get_ticks_msec()
	while hits.size() < want and Time.get_ticks_msec() - t0 < 30000:
		if is_instance_valid(z):
			z.alert_to(target)
			raw = z.attack_damage * (1.0 + 0.3 * z.night_mult)
		await process_frame
	if is_instance_valid(z):
		z.queue_free()
	return raw


func _client() -> void:
	if net.join("127.0.0.1", PORT) != OK:
		quit(1)
		return
	if not await _wait_for(func() -> bool: return net.world_seed == SEED, 30.0):
		quit(3)
		return
	var main := _boot_main()
	var cid: int = net.local_id()
	await _wait_for(func() -> bool: return is_instance_valid(net.players.get(cid)) and is_instance_valid(net.players.get(1)), 60.0)
	var me = net.players.get(cid)
	me.damaged.connect(func(a: float) -> void: net.report("client_hit:%.3f" % a))
	ArmorSystem.wear(me, "helmet_riot")
	ArmorSystem.wear(me, "armor_police_vest")
	var host_pl = net.players.get(1)
	var ok := await _wait_for(func() -> bool:
		return host_pl._model != null and host_pl._model.armor_ids().get("helmet", "") == "helmet_scrap" \
			and host_pl._model.armor_ids().get("armor", "") == "armor_scrap_plate", 30.0)
	var ids: Dictionary = host_pl._model.armor_ids() if host_pl._model != null else {}
	net.report("seen_host_armor:%s|%s" % [ids.get("helmet", ""), ids.get("armor", "")] if ok else "seen_host_armor:none")
	var t0 := Time.get_ticks_msec()
	var reported := false
	while Time.get_ticks_msec() - t0 < 60000:
		await process_frame
		var d := float(ArmorSystem.get_equipped(me, "helmet").get("durability", 60.0))
		if d < 60.0 and not reported:
			reported = true
			net.report("client_helmet_dur:%.2f" % d)
	quit(0)

extends SceneTree
## Guns + matching ammo must be FOUND in both worlds (owner: players start with no gun, only a pocket knife).
## Boots the real game (Net.host_solo + main.tscn) on world 1 (classic) in this process and world 2 (Dead Acres 2) in
## a child process (`-- w2`), then counts every gun and every round of ammo lying in the world: baked / rolled
## container contents (incl. the runtime bonus rolls, scripts/world/gun_loot.gd) and ground loot items.
## Per world it checks:
##   - every gun in WeaponDB can be found, total guns within a sensible band (not too rare, not everywhere)
##   - every calibre's ammo can be found, and enough of it for the guns
##   - a pistol and a shotgun exist within a reasonable walk of the default spawn, and some gun within a walk of every
##     character's home (Hillbilly / City Folk / Suburbs)
##   - next to most guns (same building, <= AMMO_NEAR m) lies ammo of the gun's calibre
## and prints a census (where the guns are, nearest distances from spawn) used for the report.
## Run: godot --headless --path . --script res://tests/t_gun_loot.gd        (`-- w2` runs only world 2, `-- w1` only world 1)

const ItemDB := preload("res://scripts/world/item_db.gd")
const GunLoot := preload("res://scripts/world/gun_loot.gd")
## All ten guns and their ammo (the four Kuptchi guns + the six Quaternius-model guns).
const GUNS: Array = GunLoot.GUNS
const AMMO: Dictionary = GunLoot.AMMO_OF
const AMMO_IDS := ["ammo_9mm", "ammo_556", "ammo_12ga", "ammo_357", "ammo_762", "ammo_308"]
const AMMO_NEAR := 40.0
## Total guns per world: at least MIN (a fair chance to arm up), at most MAX (guns stay a find, not litter).
const MIN_GUNS := 15
const MAX_GUNS := 360   # world2 is 960 m since agent/bigmap (~2.2x the buildings); ten guns since agent/more-guns
## Nearest pistol / shotgun / any gun from the player spawn (m): reachable on foot early, not at the doorstep.
const MAX_FIRST_GUN := 450.0

var role := "main"
var fails := 0


func check(cond: bool, label: String) -> void:
	print(("PASS  " if cond else "FAIL  ") + label)
	if not cond:
		fails += 1


func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	if a.size() > 0:
		role = a[0]
	_run.call_deferred()


func _run() -> void:
	await physics_frame
	await _world(2 if role == "w2" else 1)
	if role == "main":
		await process_frame
		var out: Array = []
		var code := OS.execute(OS.get_executable_path(), ["--headless", "--path", ProjectSettings.globalize_path("res://"),
			"--script", "res://tests/t_gun_loot.gd", "--", "w2"], out, true)
		var txt := "\n".join(out)
		for line in txt.split("\n"):
			if line.begins_with("PASS") or line.begins_with("FAIL") or line.begins_with("INFO") or line.begins_with("  "):
				print(line)
			if line.begins_with("FAIL"):
				fails += 1
		check(code == 0 and txt.contains("---- w2 done"), "world 2 child process finished (exit %d)" % code)
	print("---- %s done" % role)
	print("---- t_gun_loot: %d FAIL" % fails)
	quit(1 if fails > 0 else 0)


func _place(n: Node3D) -> String:
	var s := ""
	if n.get("table") != null:
		s = "%s/%s" % [str(n.get("table")), str(n.get("label")) if str(n.get("label")) != "" else str(n.get("kind"))]
		if n.has_meta("interior_kind"):
			s += "@" + str(n.get_meta("interior_kind"))
	else:
		s = "ground"
	return s


func _world(wid: int) -> void:
	var net: Node = root.get_node_or_null("Net")
	net.world_id = wid
	check(net.host_solo(31000 + wid) == OK, "w%d: Net.host_solo ok" % wid)
	var main: Node = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	current_scene = main
	for _i in 30:
		await physics_frame
	var hp = net.players.get(1)
	check(hp != null, "w%d: host player spawned" % wid)
	if hp == null:
		return
	var spawn: Vector3 = hp.global_position
	var kit: Dictionary = preload("res://scripts/player/characters.gd").get_data(str(hp.character))
	check(hp.weapons.slots.size() == (kit["guns"] as Array).size(),
		"w%d: the player starts with only its character's guns (%s: %s)" % [wid, hp.character, str(hp.weapons.weapon_ids())])
	var homes := {}
	for c in preload("res://scripts/player/characters.gd").IDS:
		homes[c] = main.world.character_spawn_point(c, 0)
	# sources: [pos, id, count, place]
	var src: Array = []
	for c in get_nodes_in_group("loot_container"):
		for it in (c.get("contents") as Array):
			src.append([(c as Node3D).global_position, ItemDB.canonical(str(it["id"])), int(it["count"]), _place(c)])
	for li in get_nodes_in_group("loot_item"):
		src.append([(li as Node3D).global_position, ItemDB.canonical(str(li.get("item_id"))), int(li.get("count")), _place(li)])
	var guns := {}
	var gun_places := {}
	var rounds := {}
	var nearest := {}   # id -> [dist, place]
	for s in src:
		var id: String = s[1]
		var d: float = (s[0] as Vector3).distance_to(spawn)
		if GUNS.has(id):
			guns[id] = int(guns.get(id, 0)) + int(s[2])
			var pl: String = s[3]
			gun_places[pl] = int(gun_places.get(pl, 0)) + int(s[2])
		elif AMMO.values().has(id):
			rounds[id] = int(rounds.get(id, 0)) + int(s[2])
		else:
			continue
		if not nearest.has(id) or d < float(nearest[id][0]):
			nearest[id] = [d, s[3]]
	var total := 0
	for g in guns:
		total += int(guns[g])
	print("INFO  w%d spawn %s: guns %s (total %d), ammo rounds %s" % [wid, str(spawn.snapped(Vector3.ONE)), str(guns), total, str(rounds)])
	var places := gun_places.keys()
	places.sort_custom(func(a, b): return int(gun_places[a]) > int(gun_places[b]))
	for pl in places:
		print("  w%d guns at %-48s %d" % [wid, pl, int(gun_places[pl])])
	for id in GUNS + AMMO_IDS:
		if nearest.has(id):
			print("  w%d nearest %-15s %6.0f m  (%s)" % [wid, id, float(nearest[id][0]), str(nearest[id][1])])
	# ---- checks
	for g in GUNS:
		check(int(guns.get(g, 0)) > 0, "w%d: %s can be found (%d)" % [wid, g, int(guns.get(g, 0))])
	check(total >= MIN_GUNS and total <= MAX_GUNS, "w%d: %d guns in the world (%d..%d)" % [wid, total, MIN_GUNS, MAX_GUNS])
	for cal in AMMO_IDS:
		# enough rounds for every copy of the guns that use it to fire two magazines
		var need := 0
		for g2 in GUNS:
			if AMMO[g2] == cal:
				need += int(guns.get(g2, 0)) * WeaponDB.get_weapon(str(g2).trim_prefix("weapon_")).mag_size * 2
		check(int(rounds.get(cal, 0)) >= need, "w%d: %s: %d rounds >= 2 magazines for each gun using it (%d)" % [wid, cal, int(rounds.get(cal, 0)), need])
	for g in ["weapon_pistol", "weapon_shotgun"]:
		var d: float = float(nearest.get(g, [INF])[0])
		check(d <= MAX_FIRST_GUN, "w%d: nearest %s %.0f m from spawn (<= %.0f)" % [wid, g, d, MAX_FIRST_GUN])
	# from every character's home: the nearest gun of each kind (a second gun / more ammo is a walk away, not at the door)
	for c in homes:
		var hpos: Vector3 = homes[c]
		var parts: Array = []
		var nearest_any := INF
		for g in GUNS + AMMO_IDS:
			var bd := INF
			for s2 in src:
				if s2[1] == g:
					bd = minf(bd, (s2[0] as Vector3).distance_to(hpos))
			parts.append("%s %.0f" % [str(g).trim_prefix("weapon_"), bd])
			if GUNS.has(g):
				nearest_any = minf(nearest_any, bd)
		print("  w%d from %-7s home %s: %s m" % [wid, c, str(hpos.snapped(Vector3.ONE)), ", ".join(parts)])
		check(nearest_any <= MAX_FIRST_GUN, "w%d: a gun can be found within %.0f m of the %s home (%.0f m)" % [wid, MAX_FIRST_GUN, c, nearest_any])
	var any_gun := INF
	for g in GUNS:
		any_gun = minf(any_gun, float(nearest.get(g, [INF])[0]))
	# (no "not at the doorstep" check: City Folk deliberately starts next to the most loot, police included)
	print("INFO  w%d: nearest gun to the default (%s) spawn %.0f m" % [wid, str(hp.character), any_gun])
	# ammo of the right calibre near the guns
	var near_ok := 0
	var n_gun_src := 0
	for s in src:
		if not GUNS.has(s[1]):
			continue
		n_gun_src += 1
		var cal: String = AMMO[s[1]]
		for t in src:
			if t[1] == cal and (t[0] as Vector3).distance_to(s[0]) <= AMMO_NEAR:
				near_ok += 1
				break
	var frac := float(near_ok) / maxf(1.0, float(n_gun_src))
	print("INFO  w%d: %d / %d gun finds have matching ammo within %.0f m" % [wid, near_ok, n_gun_src, AMMO_NEAR])
	check(frac >= 0.7, "w%d: matching ammo within %.0f m of most guns (%.0f%%)" % [wid, AMMO_NEAR, frac * 100.0])
	main.queue_free()
	await process_frame
	net.leave()

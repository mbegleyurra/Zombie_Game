extends SceneTree
## Spawn kit (owner: "Spawn the player in with every gun to begin with"): a fresh player carries every weapon in WeaponDB,
## each with a full magazine, WeaponDB.START_RESERVE of every calibre, wears the large backpack and everything fits the
## grid; number keys 1..9 and the mouse wheel reach every gun; after death + respawn missing guns come back, magazines
## are full and reserves are topped up. Part 2 checks the real game spawn (Net.host_solo + main.tscn).
## Run: godot --headless --path . --script res://tests/t_spawn_loadout.gd

const InventoryGrid := preload("res://scripts/player/inventory_grid.gd")

var fails := 0


func check(cond: bool, label: String) -> void:
	print(("PASS  " if cond else "FAIL  ") + label)
	if not cond:
		fails += 1


func _initialize() -> void:
	_run.call_deferred()


func _frames(n: int = 2) -> void:
	for _i in n:
		await process_frame


func _key(code: int) -> InputEventKey:
	var ev := InputEventKey.new()
	ev.physical_keycode = code as Key
	ev.pressed = true
	return ev


func _wheel(down: bool) -> InputEventMouseButton:
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_WHEEL_DOWN if down else MOUSE_BUTTON_WHEEL_UP
	ev.pressed = true
	return ev


func _full_mag(w: WeaponController, id: String) -> bool:
	var s: Dictionary = w.slots[w._find_slot(id)]
	var wd := WeaponDB.get_weapon(id)
	return int(s["mag"]) + (1 if bool(s["chambered"]) else 0) == wd.mag_size


func _check_kit(p, tag: String) -> void:
	var w: WeaponController = p.weapons
	var ids: Array = WeaponDB.ids()
	var missing: Array = []
	var not_full: Array = []
	for id in ids:
		if not w.has_weapon(str(id)):
			missing.append(id)
		elif not _full_mag(w, str(id)):
			not_full.append(id)
	check(missing.is_empty() and w.slots.size() == ids.size(), "%s: every gun in WeaponDB (%d / %d, missing %s)" % [tag, w.slots.size(), ids.size(), str(missing)])
	check(not_full.is_empty(), "%s: every gun has a full magazine (not full: %s)" % [tag, str(not_full)])
	var short: Array = []
	for cal in WeaponDB.START_RESERVE:
		if p.count_item(str(cal)) < int(WeaponDB.START_RESERVE[cal]):
			short.append("%s=%d" % [cal, p.count_item(str(cal))])
	check(short.is_empty(), "%s: starting reserve of every calibre (short: %s)" % [tag, str(short)])
	var calibres := {}
	for id in ids:
		calibres[WeaponDB.get_weapon(str(id)).caliber] = true
	var no_ammo: Array = []
	for cal in calibres:
		if not WeaponDB.START_RESERVE.has(cal):
			no_ammo.append(cal)
	check(no_ammo.is_empty(), "%s: every gun's calibre has a starting reserve (%s)" % [tag, str(no_ammo)])
	var lay: Dictionary = InventoryGrid.layout(p)
	check(bool(lay["ok"]), "%s: everything fits the %dx%d grid (%d cells used)" % [tag, int(lay["cols"]), int(lay["rows"]), int(lay["used"])])
	check(p.backpack_id == WeaponDB.START_BACKPACK, "%s: large backpack worn (%s)" % [tag, p.backpack_id])
	check(w.current_slot >= 0 and w.weapon_data() != null, "%s: a gun is in hand (%s)" % [tag, w.weapon_data().id if w.weapon_data() else "none"])


func _run() -> void:
	await physics_frame
	# ---------- part 1: standalone player
	var p = (load("res://scenes/player/player.tscn") as PackedScene).instantiate()
	p.name = "1"
	p.position = Vector3(0, 0.2, 0)
	root.add_child(p)
	await _frames(5)
	_check_kit(p, "first spawn")
	var w: WeaponController = p.weapons
	var lay: Dictionary = InventoryGrid.layout(p)
	var free_cells: int = int(lay["cols"]) * int(lay["rows"]) - int(lay["used"])
	check(free_cells >= 12, "room left for loot after the kit (%d free cells)" % free_cells)
	check(p.can_fit_item("medkit", 1) and p.can_fit_item("scrap", 10), "can still pick things up")

	# number keys 1..9 reach every slot
	var reached := {}
	for i in w.slots.size():
		w._unhandled_input(_key(KEY_1 + i))
		await _frames(1)
		reached[w.current_slot] = true
		check(w.current_slot == i, "key %d selects slot %d (%s)" % [i + 1, i, str(w.slots[i]["id"])])
	# wheel cycles through all of them and wraps
	w.equip(0)
	var seen := {}
	for _i in w.slots.size():
		seen[w.weapon_data().id] = true
		w._unhandled_input(_wheel(true))
		await _frames(1)
	check(seen.size() == WeaponDB.ids().size() and w.current_slot == 0, "mouse wheel cycles through all %d guns and wraps (%d seen)" % [WeaponDB.ids().size(), seen.size()])

	# respawn: lost guns come back, mags refilled, reserves topped up; extra loot kept
	p.remove_item("shotgun", 1)
	p.remove_item("ar_t2", 1)
	for s in w.slots:
		s["mag"] = 0
		s["chambered"] = false
	p.remove_item("556", 1000)
	p.inventory["762"] = 500
	p.add_item("scrap", 4)
	p.take_damage(1000.0)
	await _frames(2)
	check(p.is_dead, "player died")
	p.respawn(Vector3(0, 0.2, 0))
	await _frames(2)
	_check_kit(p, "respawn")
	check(p.count_item("762") == 500, "respawn keeps a reserve above the starting amount (762 = %d)" % p.count_item("762"))
	check(p.count_item("scrap") == 4, "respawn keeps other inventory (scrap = %d)" % p.count_item("scrap"))
	check(p.count_item("medkit") == 1, "respawn does not hand out another medkit (%d)" % p.count_item("medkit"))
	p.queue_free()
	await _frames(3)

	# ---------- part 2: the real game spawn
	var net: Node = root.get_node_or_null("Net")
	check(net != null and net.host_solo(31371) == OK, "Net.host_solo ok")
	var main: Node = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	current_scene = main
	for _i in 60:
		await physics_frame
	var hp = net.players.get(1)
	check(hp != null, "host player spawned in main.tscn")
	if hp != null:
		_check_kit(hp, "main.tscn host")
	print("---- t_spawn_loadout: %d FAIL" % fails)
	quit(1 if fails > 0 else 0)

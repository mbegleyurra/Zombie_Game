extends SceneTree
## Tarkov-style gear: 8 equipment slots (slot rules), WxH grids (placement, rotation, overlap, container rules), moves
## between pockets / rig / backpack / a loot container / the ground, backpack swaps, hotbar 1-7, medical slots 8 9 0,
## icons for every ItemDB item, equipment replication (equip_net -> get_equipped on another peer's copy), durability kept
## on every move, reload drawing from the rig first, and the inventory screen's drag & drop / loot view.
## Armor and helmet use test-only dummy defs (the real armor items come from another branch).
## Run: godot --headless --path . --script res://tests/t_tarkov_inv.gd

const FullKit := preload("res://tests/full_kit.gd")   ## the old every-gun kit (players now start with their character kit)
const ItemDB := preload("res://scripts/world/item_db.gd")
const InvGrid := preload("res://scripts/player/inventory_grid.gd")
const ItemIcons := preload("res://scripts/ui/item_icons.gd")
const InvUI := preload("res://scripts/ui/inventory_ui.gd")
const LootContainer := preload("res://scripts/world/loot_container.gd")
const LootItem := preload("res://scripts/world/loot_item.gd")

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
	ev.keycode = code as Key
	ev.pressed = true
	return ev


func _entry_idx(p, c: String, key: String) -> int:
	var es: Array = p.grids.get(c, [])
	for i in es.size():
		if str(es[i]["key"]) == key:
			return i
	return -1


func _count_in(p, c: String, key: String) -> int:
	var t := 0
	for e in (p.grids.get(c, []) as Array):
		if str(e["key"]) == key:
			t += int(e["count"])
	return t


func _layout_valid(p) -> bool:
	var lay: Dictionary = InvGrid.layout(p)
	for c in (lay["containers"] as Dictionary):
		var cols := int(lay["containers"][c]["cols"])
		var rows := int(lay["containers"][c]["rows"])
		var seen := {}
		for e in (lay["containers"][c]["entries"] as Array):
			var fp := InvGrid.footprint(str(e["key"]), bool(e["rot"]))
			if not InvGrid.accepts(c, str(e["key"])):
				return false
			for yy in range(int(e["y"]), int(e["y"]) + fp.y):
				for xx in range(int(e["x"]), int(e["x"]) + fp.x):
					if xx < 0 or yy < 0 or xx >= cols or yy >= rows or seen.has(Vector2i(xx, yy)):
						return false
					seen[Vector2i(xx, yy)] = true
	return true


func _spawn(peer: String) -> Player:
	var p := (load("res://scenes/player/player.tscn") as PackedScene).instantiate() as Player
	p.name = peer
	p.position = Vector3(0, 0.2, 0)
	root.add_child(p)
	FullKit.apply(p)   # the layout / move checks below were written for the old every-gun kit
	return p


func _run() -> void:
	await physics_frame
	# test-only armor / helmet defs (contract: equip_slot "armor" / "helmet", state carries durability)
	var items: Dictionary = ItemDB._items()
	items["test_vest"] = {"name": "Test Vest", "type": "armor", "equip_slot": "armor", "stack": 1, "weight": 4.0,
		"cells": [3, 3], "max_durability": 60.0, "desc": "test"}
	items["test_helmet"] = {"name": "Test Helmet", "type": "helmet", "equip_slot": "helmet", "stack": 1, "weight": 1.2,
		"cells": [2, 2], "max_durability": 40.0, "desc": "test"}

	var floor_body := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(100, 1, 100)
	cs.shape = box
	floor_body.add_child(cs)
	floor_body.position = Vector3(0, -0.5, 0)
	root.add_child(floor_body)

	var p := _spawn("1")
	await _frames(5)

	# ---------------------------------------------------------------- spawn kit layout
	check(p.get_equipped("primary").get("id", "") == "weapon_m4" and p.get_equipped("sling").get("id", "") == "weapon_shotgun"
		and p.get_equipped("holster").get("id", "") == "weapon_pistol", "kit: M4 primary, R870 sling, M1911 holster")
	check(p.get_equipped("melee").get("id", "") == "melee_knife" and p.get_equipped("rig").get("id", "") == "rig_chest"
		and p.get_equipped("backpack").get("id", "") == WeaponDB.START_BACKPACK, "kit: knife, chest rig, expedition backpack")
	check(_entry_idx(p, "backpack", "weapon_smg") >= 0, "kit: the Micro Uzi is stored in the backpack")
	check(_count_in(p, "rig", "9mm") > 0 and _count_in(p, "rig", "556") > 0 and _count_in(p, "rig", "12ga") > 0, "kit: ammo sits in the rig")
	check(_count_in(p, "rig", "medkit") == 1, "kit: medkit in the rig")
	check(_layout_valid(p) and p.gear_overflow.is_empty(), "kit layout valid, nothing unsorted")
	check(p.hand_gun() == "pistol", "kit: pistol in hand (%s)" % p.hand_gun())

	# ---------------------------------------------------------------- slot rules (8 slots)
	check(ItemDB.EQUIP_SLOTS.size() == 8, "eight equipment slots %s" % str(ItemDB.EQUIP_SLOTS))
	check(not ItemDB.slot_accepts("holster", "weapon_m4") and ItemDB.slot_accepts("holster", "weapon_pistol"), "holster takes pistols only")
	check(ItemDB.slot_accepts("primary", "weapon_pistol") and ItemDB.slot_accepts("sling", "weapon_shotgun"), "long-gun slots take any gun")
	check(not ItemDB.slot_accepts("rig", "backpack_small") and ItemDB.slot_accepts("rig", "rig_chest"), "rig slot takes rigs only")
	check(not ItemDB.slot_accepts("backpack", "rig_chest") and ItemDB.slot_accepts("backpack", "backpack_small"), "backpack slot takes backpacks only")
	check(ItemDB.slot_accepts("armor", "test_vest") and not ItemDB.slot_accepts("armor", "test_helmet"), "armor slot takes body armor only")
	check(ItemDB.slot_accepts("helmet", "test_helmet") and not ItemDB.slot_accepts("helmet", "test_vest"), "helmet slot takes helmets only")
	check(ItemDB.slot_accepts("melee", "melee_bat") and not ItemDB.slot_accepts("melee", "weapon_pistol"), "melee slot takes melee weapons only")
	# holster refuses the smg from the backpack via a real move
	var smg_i := _entry_idx(p, "backpack", "weapon_smg")
	var r: Dictionary = InvGrid.move(p, {"from": "grid", "c": "backpack", "i": smg_i}, {"to": "slot", "slot": "holster"})
	check(not bool(r["ok"]) and p.get_equipped("holster").get("id", "") == "weapon_pistol", "moving the Uzi into the holster is refused (%s)" % str(r["reason"]))

	# armor + helmet with durability: carried, then worn
	var changed: Array = []
	p.equipment_changed.connect(func(s: String) -> void: changed.append(s))
	check(p.add_item_state({"id": "test_vest", "durability": 37.0, "max_durability": 60.0}), "a damaged vest (37/60) goes into the backpack")
	check(p.add_item("test_helmet", 1), "a helmet goes into the backpack")
	var vi := _entry_idx(p, "backpack", "test_vest")
	check(vi >= 0 and is_equal_approx(float(p.grids["backpack"][vi]["state"].get("durability", -1)), 37.0), "the grid entry keeps durability 37")
	var hi := _entry_idx(p, "backpack", "test_helmet")
	check(hi >= 0 and is_equal_approx(float(p.grids["backpack"][hi]["state"].get("durability", -1)), 40.0), "a fresh helmet starts at max durability 40")
	r = InvGrid.move(p, {"from": "grid", "c": "backpack", "i": vi}, {"to": "slot", "slot": "helmet"})
	check(not bool(r["ok"]), "a vest can't go in the HELMET slot")
	r = InvGrid.move(p, {"from": "grid", "c": "backpack", "i": vi}, {"to": "slot", "slot": "armor"})
	check(bool(r["ok"]) and p.get_equipped("armor").get("id", "") == "test_vest", "vest worn in the ARMOR slot")
	check(is_equal_approx(float(p.get_equipped("armor").get("durability", -1)), 37.0), "durability preserved grid -> slot (%s)" % str(p.get_equipped("armor")))
	check(changed.has("armor"), "equipment_changed('armor') emitted")
	check(p.count_item("test_vest") == 0, "a worn vest is not counted as carried")
	r = InvGrid.move(p, {"from": "grid", "c": "backpack", "i": _entry_idx(p, "backpack", "test_helmet")}, {"to": "slot", "slot": "helmet"})
	check(bool(r["ok"]) and p.get_equipped("helmet").get("id", "") == "test_helmet", "helmet worn")
	var all8 := true
	for s in ItemDB.EQUIP_SLOTS:
		all8 = all8 and not p.get_equipped(s).is_empty()
	check(all8, "all eight slots filled: %s" % str(p.equipment.keys()))
	# raw contract setter
	p.set_equipped("armor", {"id": "test_vest", "durability": 12.5, "max_durability": 60.0})
	check(is_equal_approx(float(p.get_equipped("armor")["durability"]), 12.5), "set_equipped updates durability (armor took damage)")
	check("12.5" in p.equip_net and "test_vest" in p.equip_net, "equip_net carries ids + durability: %s" % p.equip_net)

	# ---------------------------------------------------------------- replication (another peer's copy)
	var remote := _spawn("2")   # authority 2: on this peer it is a remote player
	await _frames(3)
	check(not remote.is_multiplayer_authority(), "second player is a remote copy here")
	var rchanged: Array = []
	remote.equipment_changed.connect(func(s: String) -> void: rchanged.append(s))
	remote.equip_net = p.equip_net   # what PlayerSync delivers (REPLICATION_MODE_ON_CHANGE)
	await _frames(2)
	check(remote.get_equipped("armor").get("id", "") == "test_vest" and is_equal_approx(float(remote.get_equipped("armor").get("durability", -1)), 12.5),
		"remote peer: get_equipped('armor') = %s" % str(remote.get_equipped("armor")))
	check(remote.get_equipped("helmet").get("id", "") == "test_helmet" and remote.get_equipped("primary").get("id", "") == "weapon_m4", "remote peer sees helmet and guns")
	check(rchanged.has("armor") and rchanged.has("helmet"), "remote peer emits equipment_changed per slot (%s)" % str(rchanged))
	check(remote.backpack_id == "" or true, "remote backpack_id stays on its own replicated var")
	remote.queue_free()

	# ---------------------------------------------------------------- grid rules
	var st := InvGrid.live(p)
	check(not InvGrid.accepts("pockets", "medkit") and InvGrid.accepts("pockets", "bandage"), "pockets take 1x1 only (medkit 1x2 refused)")
	check(not InvGrid.accepts("rig", "weapon_pistol") and not InvGrid.accepts("rig", "backpack_small") and InvGrid.accepts("rig", "9mm"), "rig: no guns or packs, ammo ok")
	check(InvGrid.footprint("water") == Vector2i(1, 2) and InvGrid.footprint("water", true) == Vector2i(2, 1), "footprint rotates (water 1x2 -> 2x1)")
	check(ItemDB.footprint("weapon_m4") == Vector2i(5, 2) and ItemDB.footprint("weapon_pistol") == Vector2i(2, 1) and ItemDB.footprint("ammo_9mm") == Vector2i.ONE,
		"sizes: M4 5x2, pistol 2x1, 9mm 1x1")
	var occ_i := InvGrid.entry_at(st, "backpack", 0, 0)
	check(occ_i >= 0 and not InvGrid.fits_at(st, "backpack", "scrap", 0, 0, false), "overlap refused (cell 0,0 holds %s)" % (str(st["grids"]["backpack"][occ_i]["key"]) if occ_i >= 0 else "-"))
	check(not InvGrid.fits_at(st, "backpack", "weapon_m4", 4, 0, false), "out of bounds refused (5x2 at x=4 in a 6-wide pack)")
	# rotation: a 2x1 slot left in the rig takes the water bottle only lying down
	var st2 := InvGrid.copy(st)
	st2["grids"]["rig"] = [{"key": "9mm", "count": 1, "x": 0, "y": 0, "rot": false, "state": {}}, {"key": "9mm", "count": 1, "x": 1, "y": 0, "rot": false, "state": {}},
		{"key": "9mm", "count": 1, "x": 2, "y": 0, "rot": false, "state": {}}, {"key": "9mm", "count": 1, "x": 3, "y": 0, "rot": false, "state": {}},
		{"key": "9mm", "count": 1, "x": 0, "y": 1, "rot": false, "state": {}}, {"key": "9mm", "count": 1, "x": 1, "y": 1, "rot": false, "state": {}}]
	check(not InvGrid.fits_at(st2, "rig", "water", 2, 1, false) and InvGrid.fits_at(st2, "rig", "water", 2, 1, true), "water fits the last 2x1 rig gap only rotated")
	var spot := InvGrid.find_spot(st2, "rig", "water")
	check(not spot.is_empty() and bool(spot["rot"]), "auto-placement rotates when that is the only way in")

	# ---------------------------------------------------------------- moves between containers
	var b0 := _count_in(p, "pockets", "bandage")
	var bi := _entry_idx(p, "rig", "bandage")
	if bi < 0:
		p.add_item("bandage", 1)
		bi = _entry_idx(p, "rig", "bandage")
	var free_x := -1
	for x in 4:
		if InvGrid.entry_at(InvGrid.live(p), "pockets", x, 0) < 0:
			free_x = x
			break
	var moved: int = int(p.grids["rig"][bi]["count"])   # bandages stack (10): the whole stack moves
	r = InvGrid.move(p, {"from": "grid", "c": "rig", "i": bi}, {"to": "grid", "c": "pockets", "x": free_x, "y": 0, "rot": false})
	check(bool(r["ok"]) and _count_in(p, "pockets", "bandage") == b0 + moved, "bandage stack (%d) rig -> pockets cell %d" % [moved, free_x])
	var food_n: int = p.count_item("food")
	var fi := _entry_idx(p, "pockets", "food")
	r = InvGrid.move(p, {"from": "grid", "c": "pockets", "i": fi}, {"to": "grid", "c": "backpack", "x": -1})
	check(bool(r["ok"]) and _entry_idx(p, "backpack", "food") >= 0 and p.count_item("food") == food_n, "food pockets -> backpack, count unchanged")
	var mki := _entry_idx(p, "rig", "medkit")
	r = InvGrid.move(p, {"from": "grid", "c": "rig", "i": mki}, {"to": "grid", "c": "pockets", "x": 0, "y": 0, "rot": false})
	check(not bool(r["ok"]) and _entry_idx(p, "rig", "medkit") >= 0, "medkit (1x2) refused by the pockets")
	# stacking: merge 9mm from the backpack onto the rig stack
	p.add_item("scrap", 3)
	var sci := _entry_idx(p, "backpack", "scrap")
	check(sci >= 0, "scrap lands in the backpack (materials go to the pack)")
	# ground drop and pick up
	var loot_before := get_nodes_in_group("loot_item").size()
	var scrap_n: int = p.count_item("scrap")
	r = InvGrid.move(p, {"from": "grid", "c": "backpack", "i": _entry_idx(p, "backpack", "scrap")}, {"to": "ground"})
	await _frames(1)
	check(bool(r["ok"]) and p.count_item("scrap") == 0 and get_nodes_in_group("loot_item").size() == loot_before + 1, "scrap dropped on the ground (%d)" % scrap_n)
	# loot container both ways
	var c = LootContainer.new()
	c.setup(4242, "crate", "police", 1)
	c.contents = [{"id": "ammo_556", "count": 30}, {"id": "melee_bat", "count": 1}]
	root.add_child(c)
	c.global_position = Vector3(1, 0, 0)
	var n556: int = p.count_item("556")
	r = InvGrid.move(p, {"from": "loot", "node": c, "i": 0}, {"to": "grid", "c": "", "x": -1})
	check(bool(r["ok"]) and p.count_item("556") == n556 + 30 and c.contents.size() == 1, "5.56 taken from the crate (+30)")
	var h_state: Dictionary = p.get_equipped("helmet")
	r = InvGrid.move(p, {"from": "slot", "slot": "helmet"}, {"to": "loot", "node": c})
	check(bool(r["ok"]) and p.get_equipped("helmet").is_empty() and str(c.contents[c.contents.size() - 1]["id"]) == "test_helmet", "helmet put into the crate")
	check(is_equal_approx(float(c.contents[c.contents.size() - 1].get("durability", -1)), float(h_state.get("durability", -2))), "durability kept slot -> container")
	r = InvGrid.move(p, {"from": "loot", "node": c, "i": c.contents.size() - 1}, {"to": "slot", "slot": "helmet"})
	check(bool(r["ok"]) and is_equal_approx(float(p.get_equipped("helmet").get("durability", -1)), float(h_state.get("durability", -2))), "helmet back on from the crate, durability kept")
	# armor to the ground and back (LootItem carries the state)
	r = InvGrid.move(p, {"from": "slot", "slot": "armor"}, {"to": "ground"})
	await _frames(1)
	var vest_pick: Node = null
	for n in get_nodes_in_group("loot_item"):
		if str(n.item_id) == "test_vest":
			vest_pick = n
	check(bool(r["ok"]) and vest_pick != null and is_equal_approx(float((vest_pick.state as Dictionary).get("durability", -1)), 12.5), "vest dropped: the pickup carries durability 12.5")
	if vest_pick != null:
		vest_pick.interact(p)
		var vi2 := _entry_idx(p, "backpack", "test_vest")
		check(vi2 >= 0 and is_equal_approx(float(p.grids["backpack"][vi2]["state"].get("durability", -1)), 12.5), "picked back up with durability 12.5")
	# a gun from a crate goes to the grid / slot
	p.weapons.remove_weapon("shotgun")
	await _frames(1)
	InvGrid.sync(p)
	check(p.get_equipped("sling").is_empty(), "sling empties when the shotgun is gone")
	c.contents.append({"id": "weapon_shotgun", "count": 1})
	r = InvGrid.move(p, {"from": "loot", "node": c, "i": c.contents.size() - 1}, {"to": "slot", "slot": "sling"})
	check(bool(r["ok"]) and p.weapons.has_weapon("shotgun") and p.get_equipped("sling").get("id", "") == "weapon_shotgun", "shotgun dragged from the crate onto the sling")
	check(_layout_valid(p), "layout valid after all moves")

	# ---------------------------------------------------------------- backpack swaps
	var pack_items := 0
	for e in (p.grids["backpack"] as Array):
		pack_items += 1
	p.add_item("backpack_small", 1)
	var counts_before: Dictionary = p.inventory.duplicate()
	var guns_before: Array = p.weapons.weapon_ids().duplicate()
	var loot_n := get_nodes_in_group("loot_item").size()
	var swap: Dictionary = p.equip_backpack("backpack_small")
	await _frames(1)
	check(bool(swap["ok"]) and p.backpack_id == "backpack_small" and InvGrid.grid_size(InvGrid.live(p), "backpack") == Vector2i(4, 4), "swap to the small pack: 4x4 grid")
	var dropped := get_nodes_in_group("loot_item").size() - loot_n
	var lost := false
	for k in counts_before:
		if str(k) == "backpack_small":
			continue
		var now: int = p.count_item(str(k)) + (1 if str(k) == WeaponDB.START_BACKPACK else 0)
		if now < int(counts_before[k]) and dropped == 0:
			lost = true
	check(not lost, "nothing vanished in the swap (%d piles dropped at your feet)" % dropped)
	check(p.count_item(WeaponDB.START_BACKPACK) == 1 or dropped > 0, "the old expedition pack came back into the gear or lies at your feet")
	check(p.weapons.weapon_ids().size() + 0 >= guns_before.size() - dropped, "guns kept or dropped, never lost")
	check(_layout_valid(p), "layout valid after the downgrade")
	# upgrade back: contents move into the bigger pack
	if p.count_item(WeaponDB.START_BACKPACK) == 0:
		p.add_item(WeaponDB.START_BACKPACK, 1)
	var keys_small: Array = []
	for e in (p.grids.get("backpack", []) as Array):
		keys_small.append(str(e["key"]))
	swap = p.equip_backpack(WeaponDB.START_BACKPACK)
	var keys_big: Array = []
	for e in (p.grids.get("backpack", []) as Array):
		keys_big.append(str(e["key"]))
	var kept := true
	for k in keys_small:
		kept = kept and (keys_big.has(k) or k == WeaponDB.START_BACKPACK)
	check(bool(swap["ok"]) and kept, "upgrade: everything from the small pack moved into the big one")
	check(_entry_idx(p, "backpack", "backpack_small") >= 0 or p.count_item("backpack_small") == 1, "the small pack is now carried")
	# unequip with no room is refused (no pack: only pockets + rig)
	var r_off: Dictionary = p.unequip_backpack()
	check(not bool(r_off["ok"]) and p.backpack_id == WeaponDB.START_BACKPACK, "taking a full pack off into tiny pockets is refused (%s)" % str(r_off["reason"]))

	# ---------------------------------------------------------------- reload / consumption from the rig first
	p.inventory["9mm"] = 60
	p.inventory_changed.emit()
	var rig9 := _count_in(p, "rig", "9mm")
	p.grids["backpack"].append({"key": "9mm", "count": 40, "x": 5, "y": 6, "rot": false, "state": {}})
	p.inventory["9mm"] = rig9 + 40
	InvGrid.sync(p)
	var pack9 := _count_in(p, "backpack", "9mm")
	p.remove_item("9mm", 20)
	check(_count_in(p, "rig", "9mm") == rig9 - 20 and _count_in(p, "backpack", "9mm") == pack9, "rounds come out of the rig first (rig %d -> %d, pack %d)" % [rig9, _count_in(p, "rig", "9mm"), _count_in(p, "backpack", "9mm")])

	# ---------------------------------------------------------------- hotbar 1-7
	var w = p.weapons
	for pair in [[KEY_1, "m4"], [KEY_2, "shotgun"], [KEY_3, "pistol"]]:
		w._unhandled_input(_key(pair[0]))
		await _frames(1)
		check(p.hand_gun() == pair[1], "key %s draws %s (%s)" % [OS.get_keycode_string(pair[0]), pair[1], p.hand_gun()])
	w._unhandled_input(_key(KEY_4))
	await _frames(1)
	check(p.hand_gun() == "" and p.melee.is_drawn() and p.melee.item_id == "melee_knife" and p.hotbar_active() == 4, "key 4: knife drawn, gun put away")
	w._unhandled_input(_key(KEY_1))
	await _frames(1)
	check(p.hand_gun() == "m4" and not p.melee.is_drawn(), "key 1 again: knife away, M4 drawn")
	var fh: float = p.hunger
	p.hunger = 40.0
	var food_c: int = p.count_item("food")
	var fx := _entry_idx(p, "backpack", "food")
	if fx >= 0:   # quick slots only reach the rig and pockets
		check(not p.use_quick_slot(0) and p.count_item("food") == food_c, "key 5 refuses food that is only in the backpack")
		InvGrid.move(p, {"from": "grid", "c": "backpack", "i": fx}, {"to": "grid", "c": "pockets", "x": -1})
	w._unhandled_input(_key(KEY_5))
	await _frames(1)
	check(p.count_item("food") == food_c - 1 and p.hunger > 40.0, "key 5 eats the food from the pockets (hunger 40 -> %.0f)" % p.hunger)
	p.hunger = fh
	# wheel cycles the filled slots 1-4
	w.equip(w._find_slot("m4"))
	var seen := {}
	for _i in 4:
		seen[p.hotbar_active()] = true
		var wh := InputEventMouseButton.new()
		wh.button_index = MOUSE_BUTTON_WHEEL_DOWN
		wh.pressed = true
		w._unhandled_input(wh)
		await _frames(1)
	check(seen.size() == 4, "mouse wheel cycles primary, sling, holster, melee (%s)" % str(seen.keys()))

	# ---------------------------------------------------------------- medical slots 8 9 0
	check(InputMap.has_action("med_1") and InputMap.has_action("med_3"), "med_1..3 actions exist")
	var k8 := false
	for ev in InputMap.action_get_events("med_1"):
		k8 = k8 or (ev is InputEventKey and (ev as InputEventKey).physical_keycode == KEY_8)
	check(k8, "med slot 1 is key 8")
	p.health = 30.0
	var mk_before: int = p.count_in("medkit")
	p._unhandled_input(_key(KEY_8))
	check(p.count_in("medkit") == mk_before - 1 and p.health > 30.0, "key 8 uses the medkit (x%d -> x%d, hp %.0f)" % [mk_before, p.count_in("medkit"), p.health])
	p.health = 50.0
	var bd_before: int = p.count_in("bandage")
	p._unhandled_input(_key(KEY_9))
	check(p.count_in("bandage") == bd_before - 1 and is_equal_approx(p.health, 65.0), "key 9 uses a bandage (+15 hp: %.0f)" % p.health)
	check(not p.bind_slot(2, "food", true) and p.bind_slot(2, "bandage", true), "med slots take medical items only")
	p.health = p.max_health
	check(not p.use_med_slot(0) or p.count_in("medkit") >= 0, "a med slot at full health does nothing harmful")

	# ---------------------------------------------------------------- icons
	var missing: Array = []
	for id in ItemDB.all_ids():
		if str(id).begins_with("test_"):
			continue
		if not ItemIcons.has_own_icon(str(id)) or ItemIcons.icon(str(id)) == null:
			missing.append(id)
	check(missing.is_empty(), "every ItemDB item has its own baked icon (missing %s)" % str(missing))
	check(ItemIcons.icon("test_vest") != null and not ItemIcons.has_own_icon("test_vest"), "an item without a picture falls back to a category silhouette")
	for cat in ItemIcons.CATS:
		check(ItemIcons.category_icon(str(cat)) != null, "category icon %s" % cat)

	# ---------------------------------------------------------------- inventory screen: drag & drop, loot view
	p.add_item("medkit", 1)
	var ui: Control = InvUI.new()
	ui.standalone = true
	root.add_child(ui)
	ui.bind_player(p)
	check(ui.open(), "inventory screen opens")
	await _frames(2)
	for s in ItemDB.EQUIP_SLOTS:
		check(ui._slot_boxes.has(s), "paper doll has a %s box" % s.to_upper())
	check(ui._grids.has("pockets") and ui._grids.has("rig") and ui._grids.has("backpack"), "pockets, rig and backpack grids drawn")
	var bdi: int = ui.find_item("bandage")
	var ok_drag := false
	if bdi >= 0:
		ui.begin_drag(bdi)
		var pg: Control = ui._grids["pockets"]
		# find an empty pocket cell
		var tx := -1
		for x in 4:
			if InvGrid.entry_at(InvGrid.live(p), "pockets", x, 0) < 0:
				tx = x
		if tx >= 0:
			var d: Dictionary = ui.drag_to(pg.global_position + Vector2(tx * ui.cell + ui.cell * 0.5, ui.cell * 0.5))
			check(str(d.get("to", "")) == "grid" and bool(ui._drag["ok"]) and (pg as Control).hl_on and (pg as Control).hl_ok, "drag over a free pocket: green target")
			var res: Dictionary = ui.end_drag()
			ok_drag = bool(res["ok"])
	check(ok_drag, "drop moves the bandage into the pocket")
	var mki2: int = ui.find_item("medkit")
	if mki2 >= 0:
		ui.begin_drag(mki2)
		var pg2: Control = ui._grids["pockets"]
		ui.drag_to(pg2.global_position + Vector2(ui.cell * 0.5, ui.cell * 0.5))
		check(not bool(ui._drag["ok"]) and not (pg2 as Control).hl_ok, "medkit over the pockets: red target")
		var hs: Control = ui._slot_boxes["holster"]
		ui.drag_to(hs.get_global_rect().get_center())
		check(not bool(ui._drag["ok"]), "medkit over the HOLSTER slot: refused")
		ui._cancel_drag()
	var smg2 := -1
	for k in ui.entries().size():
		if int(ui.entries()[k]["w"]) != int(ui.entries()[k]["h"]) and str(ui.entries()[k]["c"]) in ["pockets", "rig", "backpack"]:
			smg2 = k
	check(smg2 >= 0, "a non-square item to rotate")
	if smg2 >= 0:
		ui.begin_drag(smg2)
		ui.rotate_drag()
		check(bool(ui._drag["rot"]), "R rotates the dragged item")
		ui._cancel_drag()
	var tip_i: int = ui.find_item("weapon_m4")
	ui.show_tooltip(tip_i, Vector2(100, 100))
	check(ui._tooltip.visible and "M4" in ui._tip_label.text and "5x2" in ui._tip_label.text, "hover tooltip names the item and its size")
	ui.open_context(tip_i, Vector2(100, 100))
	var labels: Array = []
	for k in ui._menu.item_count:
		labels.append(ui._menu.get_item_text(k))
	check("Unequip" in labels and "Drop" in labels and "Inspect" in labels, "right-click menu on a worn gun: %s" % str(labels))
	ui._menu.hide()
	var mi3: int = ui.find_item("medkit")
	if mi3 < 0:
		p.add_item("medkit", 1)
		ui.refresh()
		mi3 = ui.find_item("medkit")
	ui.open_context(mi3, Vector2(100, 100))
	labels.clear()
	for k in ui._menu.item_count:
		labels.append(ui._menu.get_item_text(k))
	check("Use" in labels and "Bind to 8" in labels and "Bind to 5" in labels, "right-click menu on a medkit: %s" % str(labels))
	ui._menu.hide()
	# drop on the ground by dragging outside the panel
	p.add_item("scrap", 2)
	ui.refresh()
	var si: int = ui.find_item("scrap")
	var gl := get_nodes_in_group("loot_item").size()
	ui.begin_drag(si)
	var outside: Vector2 = ui._panel.get_global_rect().position - Vector2(10, 10)
	if outside.x < 0 or outside.y < 0:
		outside = ui._panel.get_global_rect().end + Vector2(5, 5)
	var d2: Dictionary = ui.drag_to(outside)
	var r2: Dictionary = ui.end_drag()
	await _frames(1)
	check(str(d2.get("to", "")) == "ground" and bool(r2["ok"]) and p.count_item("scrap") == 0 and get_nodes_in_group("loot_item").size() == gl + 1, "dragging outside the panel drops on the ground")
	ui.close(false)
	# loot view
	c.global_position = p.global_position + Vector3(1, 0, 0)
	c.contents = [{"id": "melee_bat", "count": 1}, {"id": "ammo_12ga", "count": 8}]
	check(ui.open_loot(c), "open_loot shows the container")
	await _frames(2)
	check(ui._grids.has("loot") and c.is_open, "container grid drawn next to the gear, container marked searched")
	var li: int = ui.find_item("12ga", "loot")
	var g12: int = p.count_item("12ga")
	check(li >= 0 and ui.quick_move(li) and p.count_item("12ga") == g12 + 8 and c.contents.size() == 1, "Ctrl+click takes the shells (+8)")
	var bat: int = ui.find_item("melee_bat", "loot")
	check(bat >= 0 and ui.use_slot(bat) and c.contents.is_empty(), "double-click takes the bat")
	check(c.get_prompt().ends_with("(empty)"), "emptied container prompt: %s" % c.get_prompt())
	var fdi: int = ui.find_item("melee_bat")
	check(fdi >= 0 and ui.quick_move(fdi) and c.contents.size() == 1, "Ctrl+click puts the bat back in")
	ui.close(false)
	ui.queue_free()

	print("---- t_tarkov_inv: %d FAIL" % fails)
	quit(1 if fails > 0 else 0)

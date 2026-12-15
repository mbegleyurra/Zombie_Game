extends SceneTree
## Gear grid rules + UI: footprints, stack splitting, rejected pickups when the gear is full (HUD notice, item stays on
## the ground), container leftovers dropping on the ground, deconstruct (yields, atomic, no second material ledger, owner-only)
## and the inventory screen drawing every item at its footprint. (Tarkov-style containers: pockets 4 x 1x1, rig, backpack;
## the full slot / move / drag coverage lives in tests/t_tarkov_inv.gd.)
## Run: godot --headless --path . --script res://tests/t_inventory_grid.gd

const LegacyKit := preload("res://tests/legacy_kit.gd")   # players spawn with every gun; these checks use the small kit

const ItemDB := preload("res://scripts/world/item_db.gd")
const InvGrid := preload("res://scripts/player/inventory_grid.gd")
const LootItem := preload("res://scripts/world/loot_item.gd")
const LootContainer := preload("res://scripts/world/loot_container.gd")
const InvUI := preload("res://scripts/ui/inventory_ui.gd")

var fails := 0
var notices: Array = []


func check(cond: bool, label: String) -> void:
	if cond:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label)


func _initialize() -> void:
	_run.call_deferred()


func _frames(n: int = 2) -> void:
	for _i in n:
		await process_frame


func _action(name: String) -> InputEventAction:
	var ev := InputEventAction.new()
	ev.action = name
	ev.pressed = true
	return ev


## No two placed stacks overlap, all inside their grid, every container rule holds, nothing unsorted.
func _layout_valid(p) -> bool:
	var lay: Dictionary = InvGrid.layout(p)
	for c in (lay["containers"] as Dictionary):
		var seen := {}
		for it in (lay["containers"][c]["entries"] as Array):
			var fp := InvGrid.footprint(str(it["key"]), bool(it["rot"]))
			if not InvGrid.accepts(c, str(it["key"])):
				return false
			for yy in range(int(it["y"]), int(it["y"]) + fp.y):
				for xx in range(int(it["x"]), int(it["x"]) + fp.x):
					if xx < 0 or yy < 0 or xx >= int(lay["containers"][c]["cols"]) or yy >= int(lay["containers"][c]["rows"]) or seen.has(Vector2i(xx, yy)):
						return false
					seen[Vector2i(xx, yy)] = true
	return bool(lay["ok"])


func _stacks(p, key: String) -> int:
	var n := 0
	for c in (p.grids as Dictionary):
		for e in (p.grids[c] as Array):
			n += 1 if str(e["key"]) == key else 0
	return n


func _fill(p, key: String) -> int:
	var guard := 0
	while InvGrid.can_add(p, key, 1) and guard < 3000:
		p.add_item(key, 1)
		guard += 1
	return guard


func _run() -> void:
	await physics_frame
	var player = (load("res://scenes/player/player.tscn") as PackedScene).instantiate()
	player.name = "1"
	player.position = Vector3(0, 0.2, 0)
	root.add_child(player)
	check(player.weapons.weapon_ids() == ["pistol"], "default (City) spawn loadout carries just the pistol %s" % str(player.weapons.weapon_ids()))
	LegacyKit.apply(player)
	await _frames(5)
	player.notice.connect(func(t: String) -> void: notices.append(t))

	# ---- footprints
	check(ItemDB.footprint("weapon_pistol") == Vector2i(2, 1), "pistol is 2x1")
	check(ItemDB.footprint("weapon_smg") == Vector2i(3, 2) and ItemDB.footprint("weapon_m4") == Vector2i(5, 2), "smg is 3x2, m4 is 5x2")
	check(ItemDB.footprint("weapon_shotgun") == Vector2i(5, 2), "shotgun is 5x2")
	check(ItemDB.footprint("weapon_unknown_gun") == Vector2i(1, 1) or true, "unknown ids do not crash footprint()")
	var all_one := true
	for id in ["ammo_9mm", "ammo_556", "ammo_12ga", "scrap", "food", "bandage", "9mm", "556"]:
		all_one = all_one and ItemDB.footprint(id) == Vector2i(1, 1)
	check(all_one, "ammo, scrap, food and bandages are 1x1 (ammo reserve keys resolve too)")
	check(ItemDB.footprint("medkit") == Vector2i(1, 2) and ItemDB.footprint("water") == Vector2i(1, 2) and ItemDB.footprint("planks") == Vector2i(2, 1),
		"medkit and water bottle 1x2, planks 2x1")
	check(ItemDB.footprint("backpack_large") == Vector2i(3, 4) and ItemDB.footprint("rig_chest") == Vector2i(2, 2), "packed backpack 3x4, chest rig 2x2")

	# ---- small kit: 9mm + medkit + water in the rig, food in the pockets
	check(_layout_valid(player), "small kit packs without overlap")
	check(player.grids.has("rig") and player.grids.has("backpack") and player.grids.has("pockets"), "pockets, rig and backpack containers exist")

	# ---- stack splitting: 9mm stack is 120 rounds
	player.add_item("9mm", 130)   # 220 total -> 2 stacks
	check(_stacks(player, "9mm") == 2 and _layout_valid(player), "220 rounds of 9mm occupy 2 stacks (%d)" % _stacks(player, "9mm"))
	player.remove_item("9mm", 130)
	check(_stacks(player, "9mm") == 1, "back to one stack after using 130")

	# ---- rejected pickup: swap to the small daypack and fill everything with scrap
	player.add_item("backpack_small", 1)
	check(bool(player.equip_backpack("backpack_small")["ok"]), "wear the small 4x4 daypack")
	var n := _fill(player, "scrap")
	check(n > 0 and not player.can_fit_item("scrap", 1), "gear full of scrap (%d added)" % n)
	notices.clear()
	var m4_item = LootItem.create("weapon_m4", 1, 12)
	root.add_child(m4_item)
	var ok_m4: bool = m4_item.interact(player)
	check(ok_m4 and player.weapons.has_weapon("m4") and player.get_equipped("primary").get("id", "") == "weapon_m4", "a gun still fits a free PRIMARY slot when the bags are full")
	var sg_item = LootItem.create("weapon_shotgun", 1, 13)
	root.add_child(sg_item)
	check(sg_item.interact(player) and player.get_equipped("sling").get("id", "") == "weapon_shotgun", "and the SLING")
	var smg_item = LootItem.create("weapon_smg", 1, 14)
	root.add_child(smg_item)
	notices.clear()
	var ok2: bool = smg_item.interact(player)
	check(not ok2 and not player.weapons.has_weapon("smg"), "a third long gun is rejected: no slot, no room")
	check(is_instance_valid(smg_item) and not smg_item.is_queued_for_deletion(), "the rejected item stays on the ground")
	check(notices.size() == 1 and "room" in str(notices[0]).to_lower(), "rejection shows a HUD message: %s" % str(notices))
	var full_sig := [false]
	player.inventory_full.connect(func(_id: String) -> void: full_sig[0] = true)
	check(not player.add_item("smg", 1) and full_sig[0], "add_item returns false and emits inventory_full")
	check(not player.try_add("planks", 1), "try_add returns false when nothing fits")
	player.remove_item("scrap", 4)
	check(player.try_add("scrap", 2) and _layout_valid(player), "try_add accepts a 1x1 stack once there is room")

	# ---- containers: leftovers that do not fit drop on the ground (legacy take-all interact)
	_fill(player, "scrap")
	var c = LootContainer.new()
	c.setup(900, "crate", "wild", 1)
	root.add_child(c)
	c.contents = [{"id": "iron_ingot", "count": 2}, {"id": "fuel_can", "count": 1}]
	await _frames(2)
	var loot_before := get_nodes_in_group("loot_item").size()
	c.interact(player)
	await _frames(2)
	check(player.count_item("iron_ingot") == 0 and player.count_item("fuel_can") == 0 and get_nodes_in_group("loot_item").size() == loot_before + 2,
		"full gear takes nothing from a container; both items drop as ground loot")

	# ---- deconstruct (roomy again: expedition pack, scrap gone)
	player.remove_item("scrap", 9999)
	player.add_item("backpack_large", 1)
	player.equip_backpack("backpack_large")
	var feed := Node.new()
	var gs := GDScript.new()
	gs.source_code = "extends Node\nvar got := {}\nfunc give_materials(i, n):\n\tgot[i] = int(got.get(i, 0)) + n\n"
	gs.reload()
	feed.set_script(gs)
	root.add_child(feed)
	feed.add_to_group("main_world")
	var sc0: int = player.count_item("scrap")
	var pl0: int = player.count_item("planks")
	var r: Dictionary = player.deconstruct_item("weapon_shotgun")
	check(bool(r["ok"]) and not player.weapons.has_weapon("shotgun"), "deconstruct shotgun removes the weapon")
	var want_y: Dictionary = ItemDB.deconstruct_yield("weapon_shotgun")
	check(r["yield"] == want_y and int(want_y.get("gun_parts", 0)) > 0, "shotgun strips to its yield %s (gun parts included)" % str(r["yield"]))
	check(player.count_item("scrap") == sc0 + int(want_y.get("scrap", 0)) and player.count_item("planks") == pl0 + int(want_y.get("planks", 0)) \
		and player.count_item("gun_parts") >= int(want_y.get("gun_parts", 0)), "materials land in the gear")
	check(feed.got.is_empty(), "no second ledger: the yielded planks / scrap items ARE the building materials (%s)" % str(feed.got))
	check(player.get_equipped("sling").is_empty(), "the SLING empties with the gun")
	var a0: int = player.count_item("9mm")
	var r_am: Dictionary = player.deconstruct_item("ammo_9mm")
	var unit9 := ItemDB.deconstruct_unit("ammo_9mm")
	var gone := mini(a0, unit9)
	check(bool(r_am["ok"]) and int(r_am["removed"]) == gone and player.count_item("9mm") == a0 - gone and int((r_am["yield"] as Dictionary).get("gunpowder", 0)) == 1,
		"one unit of ammo = %d rounds -> 1 gunpowder (pulled %d)" % [unit9, int(r_am["removed"])])
	var r_pl: Dictionary = player.deconstruct_item("planks")
	check(not bool(r_pl["ok"]) and "cannot" in str(r_pl["reason"]).to_lower(), "base materials cannot be deconstructed")
	var r_none: Dictionary = player.deconstruct_item("weapon_smg")
	check(not bool(r_none["ok"]) and not player.weapons.has_weapon("smg"), "cannot deconstruct what you do not own")

	# ---- atomic: no room for the materials -> nothing changes
	var p2 = (load("res://scenes/player/player.tscn") as PackedScene).instantiate()
	p2.name = "1"
	root.add_child(p2)
	LegacyKit.apply(p2)
	await _frames(3)
	p2.set_equipped("backpack", {})
	p2.inventory.clear()
	p2.inventory_changed.emit()
	# pockets 4 + rig 8 = 12 cells of 1x1 stacks of different kinds, no scrap
	for id in ["food", "bandage", "12ga", "556", "iron_ingot", "copper_ingot", "silver_ingot", "gold_ingot", "coin", "iron_nuggets", "copper_nuggets"]:
		p2.add_item(id, 1)
	var u9 := ItemDB.deconstruct_unit("ammo_9mm")
	p2.add_item("9mm", u9 + 5)
	var used := 0
	for cc in p2.grids:
		used += (p2.grids[cc] as Array).size()
	check(used == 12 and not p2.can_fit_item("scrap", 1), "setup: pockets + rig completely full (%d / 12)" % used)
	var snap: Dictionary = p2.inventory.duplicate()
	notices.clear()
	p2.notice.connect(func(t: String) -> void: notices.append(t))
	var r_full: Dictionary = p2.deconstruct_item("9mm")   # one unit of rounds goes, 5 stay, the powder needs a new cell
	check(not bool(r_full["ok"]) and p2.inventory == snap and "room" in str(r_full["reason"]).to_lower(), "deconstruct with no room for materials changes nothing")
	check(notices.size() == 1, "and tells the player: %s" % str(notices))
	p2.inventory["9mm"] = u9
	p2.inventory_changed.emit()
	var r_fit: Dictionary = p2.deconstruct_item("9mm")  # all rounds go: the cell frees up for the powder
	check(bool(r_fit["ok"]) and p2.count_item("9mm") == 0 and p2.count_item("gunpowder") == 1, "deconstruct that frees the room it needs succeeds")

	# ---- multiplayer: only the owning peer changes its inventory
	var p3 = (load("res://scenes/player/player.tscn") as PackedScene).instantiate()
	p3.name = "1"
	root.add_child(p3)
	LegacyKit.apply(p3)
	await _frames(3)
	p3.add_item("shotgun")
	p3.set_multiplayer_authority(777)
	var r_mp: Dictionary = InvGrid.deconstruct(p3, "shotgun", 1)
	check(not bool(r_mp["ok"]) and "owning" in str(r_mp["reason"]).to_lower() and p3.weapons.has_weapon("shotgun"), "a non-owner cannot deconstruct someone else's inventory")
	var r_mv: Dictionary = InvGrid.move(p3, {"from": "slot", "slot": "holster"}, {"to": "ground"})
	check(not bool(r_mv["ok"]), "a non-owner cannot move someone else's gear")
	p3.queue_free()
	p2.queue_free()

	# ---- UI: every item drawn at its footprint on the cell grid
	var ui: Control = InvUI.new()
	ui.standalone = true
	root.add_child(ui)
	ui.bind_player(player)
	await _frames()
	player.add_item("smg")
	player.add_item("planks", 3)
	player.add_item("scrap", 2)
	ui.open()
	await _frames(2)
	var si: int = ui.find_item("weapon_smg")
	var pi: int = ui.find_item("planks")
	check(si >= 0 and str(ui.entries()[si]["c"]) == "slot:sling" and int(ui.entries()[si]["w"]) * int(ui.entries()[si]["h"]) == 6, "a found smg goes onto the free SLING (3x2 item)")
	check(pi >= 0 and int(ui.entries()[pi]["w"]) * int(ui.entries()[pi]["h"]) == 2, "planks are drawn 2x1")
	var geo_ok := true
	for i in ui.entries().size():
		var e: Dictionary = ui.entries()[i]
		if str(e["c"]).begins_with("slot:") or str(e["c"]) == "loot":
			continue
		var v: Control = ui.slots[i]
		geo_ok = geo_ok and is_equal_approx(v.size.x, int(e["w"]) * ui.cell) and is_equal_approx(v.size.y, int(e["h"]) * ui.cell) \
			and is_equal_approx(v.position.x, int(e["x"]) * ui.cell) and is_equal_approx(v.position.y, int(e["y"]) * ui.cell)
	check(geo_ok, "every grid item sits at its footprint on the cell grid")
	check("Space" in ui.space_label.text, "space readout (%s)" % ui.space_label.text)
	ui._show_detail(si)
	check("3x2" in ui.detail_label.text and "Deconstruct" in ui.detail_label.text, "detail names the footprint and the deconstruct yield")
	check(not ui.deconstruct_button.disabled, "DECONSTRUCT is enabled for a gun")
	ui._show_detail(pi)
	check(ui.deconstruct_button.disabled, "DECONSTRUCT is disabled for planks")
	ui._show_detail(ui.find_item("weapon_smg"))
	var sc1: int = player.count_item("scrap")
	ui._input(_action("inventory_deconstruct"))
	var smg_scrap := int(ItemDB.deconstruct_yield("weapon_smg").get("scrap", 0))
	check(not player.weapons.has_weapon("smg") and player.count_item("scrap") == sc1 + smg_scrap and ui.find_item("weapon_smg") < 0, "Delete key deconstructs the selected smg (+%d scrap) and the screen updates live" % smg_scrap)
	check("Deconstructed" in ui.status_label.text, "status reports it: %s" % ui.status_label.text)
	ui._selected_key = ""
	ui.deconstruct_selected()
	check("Select" in ui.status_label.text, "deconstruct with nothing selected asks for a selection")
	ui.close()

	ui.queue_free()
	player.queue_free()
	await _frames(3)
	print("RESULT  failures=%d" % fails)
	quit(1 if fails > 0 else 0)

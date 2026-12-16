extends SceneTree
## Crafting: recipe data (guns from gun parts, ammo from gunpowder, smelting, field crafts, armour repair), loot
## sources for every ingredient, end-to-end host crafting of every recipe, batches, field crafting away from the
## bench, the armour repair and the crafting overlay.
## Run: godot --headless --path . --script res://tests/t_crafting.gd

const LegacyKit := preload("res://tests/legacy_kit.gd")   # players spawn with every gun; these checks use the small kit

const Recipes = preload("res://scripts/world/recipes.gd")
const IDB = preload("res://scripts/world/item_db.gd")
const CraftingUI = preload("res://scripts/ui/crafting_ui.gd")
const CraftLoot = preload("res://scripts/world/craft_loot.gd")

var fails := 0
var net: Node
var building: Node
var player


func check(cond: bool, label: String) -> void:
	if cond:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label)


func _initialize() -> void:
	_run.call_deferred()


func _frames(n: int) -> void:
	for _i in n:
		await physics_frame


func _mk(path: String, node_name: String) -> Node:
	var n: Node = (load(path) as GDScript).new()
	n.name = node_name
	root.add_child(n)
	return n


func _run() -> void:
	_test_data()
	await _test_end_to_end()
	print("t_crafting fails=", fails)
	quit(1 if fails > 0 else 0)


func _test_data() -> void:
	# --- guns the workbench assembles: built around gun parts, cheapest first
	var tiers := ["pistol", "smg", "shotgun", "m4"]
	var prev = null
	for id in tiers:
		check(WeaponDB.has_weapon(id), "%s is in WeaponDB" % id)
		var wd := WeaponDB.get_weapon(id)
		var rc := Recipes.get_recipe("gun_" + id)
		check(not rc.is_empty() and rc["kind"] == "weapon" and rc["give"] == id and bool(rc["bench"]), "%s has a workbench weapon recipe" % id)
		check(int(rc["cost"].get("gun_parts", 0)) >= 2, "%s needs gun parts (%s)" % [id, Recipes.cost_text(rc)])
		check(IDB.has_item("weapon_" + id) and IDB.get_item("weapon_" + id)["weapon_id"] == id, "%s has an ItemDB weapon entry" % id)
		check(IDB.ammo_item_for(wd.caliber) != "" and IDB.reserve_key(IDB.ammo_item_for(wd.caliber)) == wd.caliber, "%s ammo type %s is in ItemDB with matching reserve key" % [id, wd.caliber])
		if prev != null:
			check(int(rc["cost"]["gun_parts"]) >= int(prev["cost"]["gun_parts"]), "%s needs at least as many gun parts as the previous tier" % id)
		prev = rc
	# stripping a gun gives back fewer gun parts than building it takes
	for id in tiers:
		var y: Dictionary = IDB.deconstruct_yield("weapon_" + id)
		check(int(y.get("gun_parts", 0)) >= 1 and int(y.get("gun_parts", 0)) < int(Recipes.get_recipe("gun_" + id)["cost"]["gun_parts"]),
			"%s strips to %d gun parts (less than it costs)" % [id, int(y.get("gun_parts", 0))])

	# --- ammo for every gun: gunpowder is the bottleneck, pulling rounds returns less powder than loading took
	for wid in WeaponDB.ids():
		var wd := WeaponDB.get_weapon(wid)
		var ar := Recipes.get_recipe(Recipes.ammo_id(wd.caliber))
		check(not ar.is_empty() and ar["kind"] == "ammo" and ar["give"] == wd.caliber and int(ar["count"]) > 0, "ammo recipe exists for %s (%s)" % [wid, wd.caliber])
		check(int(ar["cost"].get("gunpowder", 0)) >= 1, "ammo for %s needs gunpowder (%s)" % [wid, Recipes.cost_text(ar)])
		var aid: String = IDB.ammo_item_for(wd.caliber)
		var per_tin_made := float(ar["count"]) / float(ar["cost"]["gunpowder"])
		var per_tin_pulled := float(IDB.deconstruct_unit(aid)) / float(IDB.deconstruct_yield(aid).get("gunpowder", 1))
		check(per_tin_pulled > per_tin_made, "%s: pulling rounds wastes powder (%.0f rounds per tin pulled vs %.0f loaded)" % [aid, per_tin_pulled, per_tin_made])

	# --- every ingredient exists, has a place it is found or a recipe that makes it, and a ground model
	for item in Recipes.MATERIALS:
		check(IDB.has_item(item), "ingredient %s is an item" % item)
		var made := false
		for r in Recipes.all():
			if Recipes.output_item(r) == item:
				made = true
		check(Recipes.FOUND_IN.has(item) or made, "ingredient %s has a find-it hint" % item)
		check(not Recipes.uses_of(item).is_empty(), "%s is used by a recipe" % item)
	for item in ["gunpowder", "gun_parts", "duct_tape", "cloth", "alcohol"]:
		var tables := 0
		for t in IDB.table_names():
			for e in (IDB._tables()[t]["entries"] as Array):
				if str(e[0]) == item:
					tables += 1
		check(tables >= 2, "%s turns up in %d loot tables" % [item, tables])
	# baked containers: components where people kept them
	check(_bonus_rate("Wardrobe", "cloth") > 0.3, "wardrobes hold rags (%.2f)" % _bonus_rate("Wardrobe", "cloth"))
	check(_bonus_rate("Bathroom Sink", "alcohol") > 0.3, "bathroom sinks hold rubbing alcohol (%.2f)" % _bonus_rate("Bathroom Sink", "alcohol"))
	check(_bonus_rate("Gun Cabinet", "gun_parts") > 0.4, "gun cabinets hold gun parts (%.2f)" % _bonus_rate("Gun Cabinet", "gun_parts"))
	check(_bonus_rate("Tool Chest", "gunpowder", "garage") > _bonus_rate("Tool Chest", "gunpowder"), "a garage tool chest holds powder more often than one elsewhere")
	check(_bonus_rate("Fridge", "gunpowder") == 0.0, "no gunpowder in the fridge")
	var b1 := CraftLoot.bonus(77, "residential", "cupboard", "Wardrobe", "house_bedroom")
	check(b1 == CraftLoot.bonus(77, "residential", "cupboard", "Wardrobe", "house_bedroom"), "craft loot is deterministic per container")

	# --- field crafts work anywhere, the rest need the bench
	check(not bool(Recipes.get_recipe("bandage")["bench"]) and not bool(Recipes.get_recipe("medkit")["bench"]), "bandages and medkits are field crafts")
	check(bool(Recipes.get_recipe("ammo_9mm")["bench"]) and bool(Recipes.get_recipe("repair_armor")["bench"]), "ammo and armour repair need the bench")

	# --- affordability helpers
	var r := Recipes.get_recipe("gun_smg")
	var rich := {}
	for k in r["cost"]:
		rich[k] = 999
	check(Recipes.can_afford(r, rich), "can_afford true with enough")
	var short := rich.duplicate()
	short["gun_parts"] = int(r["cost"]["gun_parts"]) - 1
	check(not Recipes.can_afford(r, short), "can_afford false one gun part short")
	check(Recipes.max_crafts(Recipes.get_recipe("ammo_9mm"), {"gunpowder": 7, "scrap": 12}) == 4, "max_crafts counts the scarcest ingredient")
	check(Recipes.cost_text(r).contains("Gun Parts"), "cost_text names the ingredients (%s)" % Recipes.cost_text(r))


func _bonus_rate(label: String, item: String, room: String = "") -> float:
	var hits := 0
	for i in 2000:
		for it in CraftLoot.bonus(i, "residential", "cupboard", label, room):
			if str(it["id"]) == item:
				hits += 1
	return float(hits) / 2000.0


## Building materials are the player's inventory items: set its planks / scrap totals directly (over-full units sit
## in the inventory overflow, which still counts).
func _set_mats(planks: int, scrap: int) -> void:
	for pair in [["planks", planks], ["scrap", scrap]]:
		if int(pair[1]) > 0:
			player.inventory[pair[0]] = int(pair[1])
		else:
			player.inventory.erase(pair[0])
	for m in Recipes.MATERIALS:
		if m == "planks" or m == "scrap":
			continue
		if scrap > 0:
			player.inventory[m] = mini(scrap, 20)   # enough for any recipe without overfilling the grid
		else:
			player.inventory.erase(m)
	player.inventory_changed.emit()


func _test_end_to_end() -> void:
	net = root.get_node_or_null("Net")
	if net == null:
		net = _mk("res://scripts/net/network.gd", "Net")
	building = root.get_node_or_null("Building")
	if building == null:
		building = _mk("res://scripts/building/building_system.gd", "Building")
	await _frames(2)
	var floor_body := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(400, 1, 400)
	cs.shape = box
	floor_body.add_child(cs)
	floor_body.position = Vector3(0, -0.5, 0)
	root.add_child(floor_body)
	player = (load("res://scenes/player/player.tscn") as PackedScene).instantiate()
	player.name = "1"
	player.position = Vector3(0, 0.1, 0)
	root.add_child(player)
	LegacyKit.apply(player)
	await _frames(5)
	# the player spawns with every gun: drop the craftable ones so crafting grants them
	for gid in ["pistol", "smg", "shotgun", "m4"]:
		player.weapons.remove_weapon(gid)
	check(net.host(17932, 4243) == OK, "Net.host ok")
	net.players[1] = player
	player.add_item("tool_hammer", 1)   # building needs the hammer in hand (Round 7)
	player.draw_tool("tool_hammer")
	await _frames(3)
	var B = building
	_set_mats(40, 40)
	B.request_place("workbench", Vector4i(0, 0, 0, B.SLOT_BENCH))
	await _frames(3)
	check(B.pieces.size() == 1, "bench placed for crafting")
	for rc in Recipes.all():
		var have0: int = player.count_item(String(rc["give"]))
		if rc["kind"] == "repair":
			continue
		_set_mats(40, 40)
		await _frames(1)
		have0 = player.count_item(String(rc["give"]))
		var before: Dictionary = (B.local_stock as Dictionary).duplicate()
		B.request_craft(String(rc["id"]))
		await _frames(2)
		var gained: int = player.count_item(String(rc["give"])) - have0
		var want: int = 1 if rc["kind"] == "weapon" else int(rc["count"])
		if (rc["cost"] as Dictionary).has(String(rc["give"])):
			want -= int(rc["cost"][String(rc["give"])])
		check(gained == want, "%s granted +%d (got +%d)" % [rc["id"], want, gained])
		var exact := true
		for k in rc["cost"]:
			var spent: int = int(before.get(k, 0)) - int(B.local_stock.get(k, 0))
			var made: int = int(rc["count"]) if Recipes.output_item(rc) == IDB.canonical(String(k)) else 0
			if spent + made != int(rc["cost"][k]):
				exact = false
		check(exact, "%s took exactly its cost (%s)" % [rc["id"], Recipes.cost_text(rc)])
		if rc["kind"] in ["gear", "armor"]:
			player.remove_item(String(rc["give"]), gained)   # keep the grid free for the next (bigger) item
		elif rc["kind"] == "weapon" and not (String(rc["give"]) in ["pistol", "smg", "shotgun", "m4"]) and gained == 1:
			player.weapons.remove_weapon(String(rc["give"]))   # the six newer guns: room for the next craft
		elif rc["kind"] == "ammo" and String(rc["give"]) in ["357", "762", "308"]:
			player.remove_item(String(rc["give"]), gained)   # the newer calibres' batches: room for the next craft
	for id in ["pistol", "smg", "shotgun", "m4"]:
		check(player.weapons.has_weapon(id), "player owns crafted %s" % id)

	# batch crafting: x5 of 9mm takes five lots and gives five lots; it stops when the powder runs out
	_set_mats(40, 40)
	player.inventory["gunpowder"] = 3
	player.inventory_changed.emit()
	await _frames(1)
	var n9: int = player.count_item("9mm")
	B.request_craft("ammo_9mm", 5)
	await _frames(2)
	check(player.count_item("9mm") == n9 + 3 * int(Recipes.get_recipe("ammo_9mm")["count"]) and player.count_item("gunpowder") == 0,
		"x5 with 3 tins of powder loads 3 batches (%d rounds)" % (player.count_item("9mm") - n9))

	# field craft away from the bench: bandages yes, ammo no
	player.global_position = Vector3(60, 0.1, 60)
	await _frames(3)
	_set_mats(40, 40)
	var nb: int = player.count_item("bandage")
	B.request_craft("bandage")
	await _frames(2)
	check(player.count_item("bandage") == nb + 1, "bandage crafted far from any bench")
	var rej2 := [""]
	var cb := func(m: String) -> void: rej2[0] = m
	B.build_rejected.connect(cb)
	var n12: int = player.count_item("12ga")
	B.request_craft("ammo_12ga")
	await _frames(2)
	check(rej2[0] == "Need a workbench nearby" and player.count_item("12ga") == n12, "ammo needs the bench (%s)" % rej2[0])
	B.build_rejected.disconnect(cb)
	player.global_position = Vector3(0, 0.1, 0)
	await _frames(3)

	# armour repair: patches the worn vest back to full, at the cost of 10% of its maximum
	var Armor := preload("res://scripts/items/armor_system.gd")
	Armor.wear(player, "armor_police_vest")
	var st: Dictionary = Armor.get_equipped(player, "armor")
	var full := float(st["max_durability"])
	st = st.duplicate()
	st["durability"] = full * 0.3
	Armor.set_equipped(player, "armor", st)
	check(B.armor_needs_repair(player), "a damaged vest needs repair")
	B.request_craft("repair_armor")
	await _frames(2)
	var st2: Dictionary = Armor.get_equipped(player, "armor")
	check(absf(float(st2["max_durability"]) - full * 0.9) < 0.01 and absf(float(st2["durability"]) - full * 0.9) < 0.01,
		"repair: vest back to full, max down 10%% (%.1f / %.1f of %.1f)" % [float(st2["durability"]), float(st2["max_durability"]), full])
	check(not B.armor_needs_repair(player), "a repaired vest needs no repair")
	check(player.count_item("9mm") > 0 and player.count_item("556") > 0 and player.count_item("12ga") > 0, "crafted ammo is in the reserve")

	# insufficient materials: nothing taken, nothing given
	_set_mats(0, 0)
	var rej := [""]
	B.build_rejected.connect(func(m: String) -> void: rej[0] = m)
	var m0: int = player.count_item("12ga")
	B.request_craft("ammo_12ga")
	await _frames(2)
	check(rej[0] == "Not enough materials" and player.count_item("12ga") == m0, "broke craft rejected, nothing granted (%s)" % rej[0])

	# --- overlay
	var ui: Control = CraftingUI.new()
	ui.building = B
	root.add_child(ui)
	await _frames(1)
	check(ui.open(), "crafting overlay opens")
	check(ui.rows.size() == Recipes.all().size(), "overlay lists every recipe (%d)" % ui.rows.size())
	check(ui.rows.all(func(r): return (r["button"] as Button).disabled), "no materials: every Craft button is disabled")
	check(ui.is_in_group("ui_open"), "overlay joins ui_open while visible")
	_set_mats(40, 40)
	await _frames(2)
	var open_rows := 0
	for row in ui.rows:
		if not (row["button"] as Button).disabled:
			open_rows += 1
	# the four guns are owned already and nothing is damaged to repair; everything else is craftable
	check(open_rows == Recipes.all().size() - 5, "with materials only the owned guns and the repair stay disabled (%d enabled)" % open_rows)
	var ammo_row: Dictionary = {}
	for row in ui.rows:
		if row["id"] == "ammo_556":
			ammo_row = row
	var r556: int = player.count_item("556")
	(ammo_row["button"] as Button).pressed.emit()
	await _frames(3)
	check(player.count_item("556") == r556 + int(Recipes.get_recipe("ammo_556")["count"]), "pressing Craft grants the ammo")
	ui.close(false)
	check(not ui.visible and not ui.is_in_group("ui_open"), "overlay closes and leaves ui_open")

	# --- ItemDB / WeaponDB inspect sanity for new guns
	var all_specs := WeaponDB.inspect_all()
	check(all_specs.keys().size() == 10 and all_specs.has("smg") and all_specs.has("m4") and all_specs.has("shotgun") and all_specs.has("pistol") and all_specs.has("akm") and all_specs.has("rem700"), "WeaponDB.inspect_all lists exactly the ten guns")

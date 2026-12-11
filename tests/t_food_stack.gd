extends SceneTree
## Owner Round 7: "the food and the water still don't stack". Canned food, water bottles and bandages stack to 10 per
## cell (a medkit is a 1x2 hard case and stays 1): pickup merge into an existing stack, the 11th unit starts a new
## stack, split, drag-merge with the remainder staying, ground pile partial pickup, loot container merge both ways,
## quick slot use takes one unit from the stack, and the hotbar shows the live counts (x N) for food / water.
## Run: godot --headless --path . --script res://tests/t_food_stack.gd

const LegacyKit := preload("res://tests/legacy_kit.gd")
const ItemDB := preload("res://scripts/world/item_db.gd")
const InvGrid := preload("res://scripts/player/inventory_grid.gd")
const LootItem := preload("res://scripts/world/loot_item.gd")

var fails := 0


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
		await physics_frame


func _counts(p, key: String) -> Array:
	var out: Array = []
	for c in (p.grids as Dictionary):
		for e in (p.grids[c] as Array):
			if str(e["key"]) == key:
				out.append(int(e["count"]))
	out.sort()
	return out


func _idx(p, key: String) -> Array:
	for c in (p.grids as Dictionary):
		var es: Array = p.grids[c]
		for i in es.size():
			if str(es[i]["key"]) == key:
				return [c, i]
	return []


func _clear(p, ids: Array) -> void:
	for id in ids:
		p.inventory.erase(id)
	InvGrid.sync(p)


func _run() -> void:
	await physics_frame
	check(ItemDB.stack_size("food") == 10 and ItemDB.stack_size("water") == 10 and ItemDB.stack_size("bandage") == 10,
		"food / water / bandage stack to 10")
	check(ItemDB.stack_size("medkit") == 1, "a medkit (1x2 hard case) does not stack")
	var p = (load("res://scenes/player/player.tscn") as PackedScene).instantiate()
	p.name = "1"
	p.position = Vector3(0, 0.2, 0)
	root.add_child(p)
	await _frames(3)
	LegacyKit.apply(p)
	await _frames(3)
	for id in ["food", "water", "bandage"]:
		_clear(p, [id])
		p.add_item(id, 3)
		check(_counts(p, id) == [3], "3 %s -> one stack of 3 (%s)" % [id, str(_counts(p, id))])
		p.add_item(id, 7)
		check(_counts(p, id) == [10], "+7 merges into the same stack: 10 (%s)" % str(_counts(p, id)))
		p.add_item(id, 1)
		check(_counts(p, id) == [1, 10] and p.count_item(id) == 11, "the 11th %s starts a new stack (%s)" % [id, str(_counts(p, id))])
	# split + merge back
	_clear(p, ["water"])
	p.add_item("water", 10)
	var at: Array = _idx(p, "water")
	var r: Dictionary = InvGrid.split(p, str(at[0]), int(at[1]), 4)
	check(bool(r["ok"]) and _counts(p, "water") == [4, 6] and p.count_item("water") == 10, "split 10 water -> 6 + 4 (%s)" % str(_counts(p, "water")))
	var es: Array = []
	var cells: Array = []
	for c in p.grids:
		for i in (p.grids[c] as Array).size():
			if str(p.grids[c][i]["key"]) == "water":
				cells.append([c, i, int(p.grids[c][i]["x"]), int(p.grids[c][i]["y"])])
	if cells.size() == 2:
		var a: Array = cells[0]
		var b: Array = cells[1]
		r = InvGrid.move(p, {"from": "grid", "c": a[0], "i": a[1]}, {"to": "grid", "c": b[0], "x": b[2], "y": b[3]})
		check(bool(r["ok"]) and _counts(p, "water") == [10], "dragging one water stack onto the other merges them (%s)" % str(_counts(p, "water")))
	# ground pile: pick up merges, partial pickup leaves the rest
	_clear(p, ["food"])
	p.add_item("food", 8)
	var pile = LootItem.create("food", 5, 9201)
	root.add_child(pile)
	pile.interact(p)
	await _frames()
	check(p.count_item("food") == 13 and _counts(p, "food") == [3, 10], "5 cans off the ground top up 8 -> 10 and start a stack of 3 (%s)" % str(_counts(p, "food")))
	# fill every free cell so only the partial stacks have room
	var filler := 0
	while p.can_fit_item("scrap", 100) and filler < 60:
		p.add_item("scrap", 100)
		filler += 1
	var room_before: int = ItemDB.fit_count(p, "food", 50)
	var pile2 = LootItem.create("food", 20, 9202)
	root.add_child(pile2)
	var c0: int = p.count_item("food")
	pile2.interact(p)
	await _frames()
	var taken: int = p.count_item("food") - c0
	check(room_before > 0 and room_before < 20 and taken == room_before and is_instance_valid(pile2) and int(pile2.count) == 20 - taken,
		"partial pickup: %d cans fit, %d stay on the ground" % [taken, int(pile2.count) if is_instance_valid(pile2) else -1])
	p.inventory.erase("scrap")
	InvGrid.sync(p)
	# loot container: food in a container merges into the stacks
	var lc_script: GDScript = load("res://scripts/world/loot_container.gd")
	var lc = lc_script.new()
	lc.setup(-1, "fridge", "gas_station", 0)
	lc.contents = [{"id": "water", "count": 6}]
	root.add_child(lc)
	await _frames()
	_clear(p, ["water"])
	p.add_item("water", 5)
	r = InvGrid.move(p, {"from": "loot", "node": lc, "i": 0}, {"to": "grid", "c": "", "x": -1})
	check(bool(r.get("ok", false)) and p.count_item("water") == 11 and _counts(p, "water") == [1, 10], "6 waters out of a fridge: 5 -> 10 + 1 (%s, %s)" % [str(_counts(p, "water")), str(r.get("reason", ""))])
	at = _idx(p, "water")
	var back: Dictionary = InvGrid.move(p, {"from": "grid", "c": str(at[0]), "i": int(at[1])}, {"to": "loot", "node": lc, "x": -1})
	var in_box := 0
	for it in lc.contents:
		if str(it["id"]) == "water":
			in_box += int(it["count"])
	check(bool(back.get("ok", false)) and in_box > 0 and in_box + p.count_item("water") == 11, "and a stack goes back into the container (%d in it)" % in_box)
	# quick slots + hotbar counts (food on 5, water on 6: rig / pockets)
	_clear(p, ["food", "water"])
	p.add_item("food", 7)
	p.add_item("water", 4)
	p.quick_slots = ["food", "water", ""]
	var hud: Node = root.get_node_or_null("Hud")
	if hud != null and hud.has_method("hotbar_state"):
		hud.set("_player", p)
		var hs: Array = hud.hotbar_state()
		check(hs.size() >= 6 and str(hs[4]["text"]) == "x%d" % p.count_in("food") and str(hs[5]["text"]) == "x%d" % p.count_in("water"),
			"hotbar 5 / 6 show the stacked counts (%s / %s, rig+pockets food %d water %d)" % [str(hs[4]["text"]), str(hs[5]["text"]), p.count_in("food"), p.count_in("water")])
	p.hunger = 20.0
	var f0: int = p.count_item("food")
	check(p.use_quick_slot(0) and p.count_item("food") == f0 - 1 and _counts(p, "food").size() == 1, "key 5 eats one can off the stack (%d -> %d)" % [f0, p.count_item("food")])
	if hud != null and hud.has_method("hotbar_state"):
		var hs2: Array = hud.hotbar_state()
		check(str(hs2[4]["text"]) == "x%d" % p.count_in("food"), "hotbar 5 count follows (%s)" % str(hs2[4]["text"]))
	print("RESULT  failures=%d" % fails)
	quit(1 if fails > 0 else 0)

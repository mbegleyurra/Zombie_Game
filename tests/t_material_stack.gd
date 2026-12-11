extends SceneTree
## Materials stack to ItemDB.MATERIAL_STACK (100) in the inventory grid: stack sizes, pickup merge (existing stacks
## first, then new cells), overflow to a new stack at 101, drag merge with the remainder staying, split, old over-cap
## stacks re-split on load, weight scaling with count, loot container both ways (merge + remainder stays in the
## container), the UI drawing 3-digit counts, the chest taking full 100-stacks, and building materials being the
## inventory items themselves (drop / pickup loop keeps totals, build cost and chest move real stacks, partial pickup).
## Run: godot --headless --path . --script res://tests/t_material_stack.gd

const LegacyKit := preload("res://tests/legacy_kit.gd")
const ItemDB := preload("res://scripts/world/item_db.gd")
const InvGrid := preload("res://scripts/player/inventory_grid.gd")
const LootItem := preload("res://scripts/world/loot_item.gd")
const LootContainer := preload("res://scripts/world/loot_container.gd")
const InvUI := preload("res://scripts/ui/inventory_ui.gd")

const PORT := 17987   # unusual port: other sessions run MP tests concurrently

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


func _counts(p, key: String, c: String = "") -> Array:
	var out: Array = []
	for cc in (p.grids as Dictionary):
		if c != "" and cc != c:
			continue
		for e in (p.grids[cc] as Array):
			if str(e["key"]) == key:
				out.append(int(e["count"]))
	out.sort()
	return out


func _idx(p, c: String, key: String, count: int = -1) -> int:
	var es: Array = p.grids.get(c, [])
	for i in es.size():
		if str(es[i]["key"]) == key and (count < 0 or int(es[i]["count"]) == count):
			return i
	return -1


func _clear_mats(p) -> void:
	for k in (p.inventory as Dictionary).keys():
		if ItemDB.item_type(InvGrid.item_id(str(k))) in ItemDB.MATERIAL_TYPES:
			p.inventory.erase(k)
	InvGrid.sync(p)


func _run() -> void:
	await physics_frame
	# ---------------------------------------------------------------- stack sizes
	check(ItemDB.MATERIAL_STACK == 100, "MATERIAL_STACK is 100")
	var mats := ["scrap", "planks", "wood_logs", "iron_ingot", "copper_ingot", "silver_ingot", "gold_ingot",
		"iron_nuggets", "copper_nuggets", "silver_nuggets", "gold_nuggets", "parts", "coin"]
	var bad: Array = []
	for id in mats:
		if not ItemDB.has_item(id) or ItemDB.stack_size(id) != ItemDB.MATERIAL_STACK or InvGrid.stack_cap(InvGrid.key_of(id)) != 100:
			bad.append(id)
	check(bad.is_empty(), "every material / valuable stacks to 100 %s" % str(bad))
	var all_mat := true
	for id in ItemDB.all_ids():
		var d: Dictionary = ItemDB.get_item(str(id))
		if str(d.get("type", "")) in ItemDB.MATERIAL_TYPES and str(id) != "fuel_can" and int(d.get("stack", 1)) != 100:
			all_mat = false
			print("   not 100: ", id)
	check(all_mat, "no material / valuable item left with an old stack size")
	check(ItemDB.stack_size("fuel_can") == 1, "fuel can (2x2 jerrycan) does not stack")
	check(ItemDB.stack_size("ammo_9mm") == 120 and ItemDB.stack_size("medkit") == 1, "non-materials keep their stack sizes")

	# ---------------------------------------------------------------- player
	var player = (load("res://scenes/player/player.tscn") as PackedScene).instantiate()
	player.name = "1"
	player.position = Vector3(0, 0.2, 0)
	root.add_child(player)
	await _frames(3)
	LegacyKit.apply(player)
	await _frames(3)
	_clear_mats(player)
	var p = player

	# pickup merge + overflow at 101
	check(p.add_item("scrap", 60) and _counts(p, "scrap") == [60], "60 scrap -> one stack of 60")
	p.add_item("scrap", 40)
	check(_counts(p, "scrap") == [100], "+40 merges into the same stack: 100 (%s)" % str(_counts(p, "scrap")))
	p.add_item("scrap", 1)
	check(_counts(p, "scrap") == [1, 100], "the 101st unit starts a new stack (%s)" % str(_counts(p, "scrap")))
	p.add_item("scrap", 149)
	check(_counts(p, "scrap") == [50, 100, 100] and p.count_item("scrap") == 250, "250 scrap = 100 + 100 + 50 (%s)" % str(_counts(p, "scrap")))
	# ground pickup goes through ItemDB.give_to / LootItem.interact
	var pile = LootItem.create("planks", 70, 9101)
	root.add_child(pile)
	check(pile.interact(p) and _counts(p, "planks") == [70], "70 planks picked off the ground: one stack (%s)" % str(_counts(p, "planks")))
	var pile2 = LootItem.create("planks", 50, 9102)
	root.add_child(pile2)
	pile2.interact(p)
	check(_counts(p, "planks") == [20, 100], "another 50 planks top the stack up to 100 first, 20 in a new cell (%s)" % str(_counts(p, "planks")))
	for id in ["iron_ingot", "gold_nuggets", "wood_logs", "parts", "coin"]:
		p.add_item(id, 100)
	var ok100 := true
	for id in ["iron_ingot", "gold_nuggets", "wood_logs", "parts", "coin"]:
		ok100 = ok100 and _counts(p, InvGrid.key_of(id)) == [100]
	check(ok100, "100 ingots / nuggets / logs / parts / coins each fill exactly one stack")

	# weight scales with the count
	var w_scrap := float(ItemDB.get_item("scrap")["weight"])
	var ui: Control = InvUI.new()
	ui.standalone = true
	root.add_child(ui)
	ui.bind_player(p)
	await _frames()
	ui.open()
	await _frames(2)
	var kg_of := func() -> float:
		var t: String = ui.space_label.text
		return float(t.substr(t.find("Weight") + 7).split(" ")[0])
	var kg0: float = kg_of.call()
	p.add_item("scrap", 100)
	ui.refresh()
	var kg1: float = kg_of.call()
	check(absf(kg1 - kg0 - w_scrap * 100.0) < 0.11, "weight grows with the count: +100 scrap = +%.1f kg (%.1f -> %.1f)" % [w_scrap * 100.0, kg0, kg1])
	p.remove_item("scrap", 100)

	# 3-digit counts drawn in the cell
	ui.refresh()
	var si: int = ui.find_item("iron_ingot")
	var shown := ""
	if si >= 0:
		for ch in (ui.slots[si] as Control).get_children():
			if ch is Label and (ch as Label).text == "100":
				shown = (ch as Label).text
				var lab := ch as Label
				var need := lab.get_theme_font("font").get_string_size("100", HORIZONTAL_ALIGNMENT_LEFT, -1, lab.get_theme_font_size("font_size")).x
				check(need <= lab.size.x and lab.get_theme_font_size("font_size") >= 15, "\"100\" fits the cell label (%.0f <= %.0f px)" % [need, lab.size.x])
	check(shown == "100", "the cell shows the count 100")
	var tip: String = ui.describe(si)
	check("x100" in tip and "50.0 kg stack" in tip, "tooltip shows x100 and the stack weight (%s)" % tip.replace("\n", " | "))

	# split + drag merge with remainder
	_clear_mats(p)
	p.add_item("scrap", 100)
	var r: Dictionary = InvGrid.split(p, "backpack", _idx(p, "backpack", "scrap", 100), 40)
	check(bool(r["ok"]) and _counts(p, "scrap") == [40, 60] and p.count_item("scrap") == 100, "split 100 -> 60 + 40 (%s)" % str(_counts(p, "scrap")))
	ui.refresh()
	var hi: int = ui.find_item("scrap", "backpack")
	check(ui.split_slot(hi) and _counts(p, "scrap").size() == 3 and p.count_item("scrap") == 100, "UI 'Split stack (half)' splits (%s)" % str(_counts(p, "scrap")))
	_clear_mats(p)
	p.add_item("scrap", 100)
	InvGrid.split(p, "backpack", _idx(p, "backpack", "scrap", 100), 30)   # 70 + 30
	p.add_item("scrap", 20)   # one stack tops up: 90 + 30 or 70 + 50
	var cs: Array = _counts(p, "scrap")
	check(cs.size() == 2 and p.count_item("scrap") == 120, "pickup tops up an existing partial stack, no new cell (%s)" % str(cs))
	# drag stack A onto stack B: B fills to 100, the rest of A stays where A was
	var es: Array = p.grids["backpack"]
	var ia := -1
	var ib := -1
	for i in es.size():
		if str(es[i]["key"]) == "scrap":
			if ia < 0:
				ia = i
			else:
				ib = i
	var a_cnt := int(es[ia]["count"])
	var b_cnt := int(es[ib]["count"])
	var a_pos := Vector2i(int(es[ia]["x"]), int(es[ia]["y"]))
	var b_pos := Vector2i(int(es[ib]["x"]), int(es[ib]["y"]))
	r = InvGrid.move(p, {"from": "grid", "c": "backpack", "i": ia}, {"to": "grid", "c": "backpack", "x": b_pos.x, "y": b_pos.y})
	var at_b := InvGrid.entry_at(InvGrid.live(p), "backpack", b_pos.x, b_pos.y)
	var at_a := InvGrid.entry_at(InvGrid.live(p), "backpack", a_pos.x, a_pos.y)
	check(bool(r["ok"]) and at_b >= 0 and int(p.grids["backpack"][at_b]["count"]) == 100, "drag %d onto %d: the target stack fills to 100" % [a_cnt, b_cnt])
	check(at_a >= 0 and int(p.grids["backpack"][at_a]["count"]) == a_cnt + b_cnt - 100 and p.count_item("scrap") == 120,
		"the remainder (%d) stays in the dragged stack's cell" % (a_cnt + b_cnt - 100))
	r = InvGrid.move(p, {"from": "grid", "c": "backpack", "i": at_a}, {"to": "grid", "c": "backpack", "x": b_pos.x, "y": b_pos.y})
	check(not bool(r["ok"]) and "full" in str(r["reason"]).to_lower(), "dropping onto a full 100 stack is refused (%s)" % str(r["reason"]))
	# drag through the UI (drag & drop)
	_clear_mats(p)
	p.add_item("planks", 100)
	InvGrid.split(p, "backpack", _idx(p, "backpack", "planks", 100), 45)   # 55 + 45
	p.add_item("planks", 30)   # -> 85 + 45 or 55 + 75
	ui.refresh()
	await _frames()
	var pa: int = -1
	var pb: int = -1
	for i in ui.entries().size():
		if str(ui.entries()[i]["key"]) == "planks":
			if pa < 0:
				pa = i
			else:
				pb = i
	var tot_p := int(ui.entries()[pa]["count"]) + int(ui.entries()[pb]["count"])
	var bg: Control = ui._grids["backpack"]
	var tgt: Dictionary = ui.entries()[pb]
	ui.begin_drag(pa)
	var dd: Dictionary = ui.drag_to(bg.global_position + Vector2(int(tgt["x"]) * ui.cell + ui.cell * 0.5, int(tgt["y"]) * ui.cell + ui.cell * 0.5))
	var green: bool = bool(ui._drag.get("ok", false))
	var res: Dictionary = ui.end_drag()
	check(str(dd.get("to", "")) == "grid" and green and bool(res.get("ok", false)), "UI drag of one planks stack onto the other: green, accepted")
	check(_counts(p, "planks") == [tot_p - 100, 100], "UI drag merge: 100 + remainder %d (%s)" % [tot_p - 100, str(_counts(p, "planks"))])

	# old inventories: a stack above the cap (coin used to stack to 200) is re-split on load
	_clear_mats(p)
	p.inventory["coin"] = 230
	p.grids["backpack"].append({"key": "coin", "count": 230, "x": 0, "y": 6, "rot": false, "state": {}})
	InvGrid.sync(p)
	check(_counts(p, "coin") == [30, 100, 100] and p.count_item("coin") == 230 and InvGrid.layout(p)["ok"],
		"an old 230-coin stack loads as 100 + 100 + 30 (%s)" % str(_counts(p, "coin")))
	# old 30-stacks keep their cells and get topped up first
	_clear_mats(p)
	p.inventory["scrap"] = 60
	p.grids["backpack"].append({"key": "scrap", "count": 30, "x": 0, "y": 6, "rot": false, "state": {}})
	p.grids["backpack"].append({"key": "scrap", "count": 30, "x": 1, "y": 6, "rot": false, "state": {}})
	InvGrid.sync(p)
	p.add_item("scrap", 50)
	check(_counts(p, "scrap") == [30, 80] or _counts(p, "scrap") == [50, 60], "old 30-stacks load unchanged and are topped up first (%s)" % str(_counts(p, "scrap")))

	# ---------------------------------------------------------------- loot container both ways
	_clear_mats(p)
	var c = LootContainer.new()
	c.setup(4343, "crate", "warehouse", 1)
	c.contents = [{"id": "scrap", "count": 100}, {"id": "planks", "count": 100}, {"id": "iron_ingot", "count": 70}]
	root.add_child(c)
	c.global_position = Vector3(1, 0, 0)
	r = InvGrid.move(p, {"from": "loot", "node": c, "i": 0}, {"to": "grid", "c": "", "x": -1})
	check(bool(r["ok"]) and _counts(p, "scrap") == [100] and c.contents.size() == 2, "a 100-stack of scrap taken from the crate whole")
	r = InvGrid.move(p, {"from": "grid", "c": "backpack", "i": _idx(p, "backpack", "scrap")}, {"to": "loot", "node": c})
	check(bool(r["ok"]) and p.count_item("scrap") == 0 and str(c.contents[c.contents.size() - 1]["id"]) == "scrap"
		and int(c.contents[c.contents.size() - 1]["count"]) == 100, "and put back as one 100-stack")
	p.add_item("iron_ingot", 50)
	r = InvGrid.move(p, {"from": "grid", "c": "backpack", "i": _idx(p, "backpack", "iron_ingot")}, {"to": "loot", "node": c})
	var ing: Array = []
	for d in c.contents:
		if str(d["id"]) == "iron_ingot":
			ing.append(int(d["count"]))
	ing.sort()
	check(bool(r["ok"]) and ing == [20, 100], "50 ingots into a crate holding 70: merged to 100 + 20 (%s)" % str(ing))
	# drag a 100-stack from the crate onto a 40-stack: 60 merge, 40 stay in the crate
	p.add_item("planks", 40)
	var pl_i := -1
	for i in c.contents.size():
		if str(c.contents[i]["id"]) == "planks":
			pl_i = i
	var e40: Dictionary = p.grids["backpack"][_idx(p, "backpack", "planks")]
	r = InvGrid.move(p, {"from": "loot", "node": c, "i": pl_i}, {"to": "grid", "c": "backpack", "x": int(e40["x"]), "y": int(e40["y"])})
	var left_pl := 0
	for d in c.contents:
		if str(d["id"]) == "planks":
			left_pl += int(d["count"])
	check(bool(r["ok"]) and _counts(p, "planks") == [100] and left_pl == 40, "crate 100 planks dropped on a 40-stack: 100 in the bag, 40 stay in the crate (%s, %d)" % [str(_counts(p, "planks")), left_pl])
	var pk: Dictionary = InvGrid.pack_loot(c.contents, c.grid_size())
	var shows100 := false
	for it in (pk["items"] as Array):
		shows100 = shows100 or int(it["count"]) == 100
	check(bool(pk["ok"]) and shows100, "the crate grid still packs and shows its 100-stacks")
	var cans: Array = []
	InvGrid.merge_loot(cans, "fuel_can", 2)
	check(cans.size() == 2, "fuel cans never merge in a container")
	# UI quick move (Ctrl+click) from the crate
	ui.open_loot(c)
	await _frames()
	var li: int = ui.find_item("scrap", "loot")
	check(li >= 0 and ui.quick_move(li) and _counts(p, "scrap") == [100], "UI quick-move takes the crate's 100 scrap as one stack")
	ui.close(false)

	# ---------------------------------------------------------------- Building stock / chest deposit with 100-stacks
	var net = root.get_node_or_null("Net")
	if net == null:
		net = (load("res://scripts/net/network.gd") as GDScript).new()
		net.name = "Net"
		root.add_child(net)
	var B = root.get_node_or_null("Building")
	if B == null:
		B = (load("res://scripts/building/building_system.gd") as GDScript).new()
		B.name = "Building"
		root.add_child(B)
	await _frames(2)
	var floor_body := StaticBody3D.new()
	var fcs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(400, 1, 400)
	fcs.shape = box
	floor_body.add_child(fcs)
	floor_body.position = Vector3(0, -0.5, 0)
	root.add_child(floor_body)
	player.position = Vector3(0, 0.1, 5)
	check(net.host(PORT, 4245) == OK, "Net.host ok (port %d)" % PORT)
	net.players[1] = player
	player.add_item("tool_hammer", 1)   # building needs the hammer in hand (Round 7)
	player.draw_tool("tool_hammer")
	await _frames(3)
	B.give("planks", 500)
	B.give("scrap", 500)
	await _frames(2)
	B.request_place("base_core", Vector4i(0, 0, 3, B.SLOT_BENCH))
	await _frames(3)
	var chest_key := Vector4i(1, 0, 3, B.SLOT_BENCH)
	B.request_place("chest", chest_key)
	await _frames(3)
	var cid: int = B.slots.get(chest_key, 0)
	check(cid != 0 and B.base.chests.has(cid), "chest placed")
	check(B.base.MAX_MOVE == ItemDB.MATERIAL_STACK, "chest moves one full stack per request (MAX_MOVE %d)" % B.base.MAX_MOVE)
	var pk0: int = int(B.local_stock["planks"])
	B.base.request_deposit(cid, "planks", 100)
	await _frames(2)
	check(B.base.chest_count(cid, "planks") == 100 and int(B.local_stock["planks"]) == pk0 - 100, "a 100-stack of planks deposited in one go")
	B.base.request_withdraw(cid, "planks", 100)
	await _frames(2)
	check(B.base.chest_count(cid, "planks") == 0 and int(B.local_stock["planks"]) == pk0, "and withdrawn in one go")
	# ---------------------------------------------------------------- ONE source of truth: inventory items
	check(int(B.local_stock["planks"]) == p.count_item("planks") and int(B.local_stock["scrap"]) == p.count_item("scrap")
		and int(B.stock[1]["planks"]) == p.count_item("planks"), "Building stock == inventory totals (planks %d / %d)" % [int(B.local_stock["planks"]), p.count_item("planks")])
	# build cost consumes inventory items
	var pl_b: int = p.count_item("planks")
	B.request_place("wall", Vector4i(3, 0, 3, B.SLOT_EDGE_X))
	await _frames(3)
	check(p.count_item("planks") == pl_b - int(B.DEFS["wall"]["cost"]["planks"]) and int(B.local_stock["planks"]) == p.count_item("planks"),
		"a wall takes 4 real planks out of the inventory (%d -> %d)" % [pl_b, p.count_item("planks")])
	# drop / pick up loop: totals never change (used to grow the stock 70 -> 120 -> 170 ...)
	_clear_mats(p)
	p.add_item("planks", 50)
	await _frames(1)
	var loop_ok := true
	var seen: Array = []
	for _k in 4:
		var di: int = _idx(p, "backpack", "planks")
		var before_loot := get_nodes_in_group("loot_item").size()
		var mv: Dictionary = InvGrid.move(p, {"from": "grid", "c": "backpack", "i": di}, {"to": "ground"})
		await _frames(1)
		var dropped: Node = null
		for n in get_nodes_in_group("loot_item"):
			if str(n.get("item_id")) == "planks" and not n.is_queued_for_deletion():
				dropped = n
		var mid_inv: int = p.count_item("planks")
		var mid_stock: int = int(B.local_stock["planks"])
		var got: bool = dropped != null and dropped.interact(p)
		await _frames(1)
		seen.append("%d/%d->%d/%d" % [mid_inv, mid_stock, p.count_item("planks"), int(B.local_stock["planks"])])
		loop_ok = loop_ok and bool(mv["ok"]) and got and mid_inv == 0 and mid_stock == 0 and before_loot >= 0 \
			and p.count_item("planks") == 50 and int(B.local_stock["planks"]) == 50
	check(loop_ok, "drop 50 planks / pick them up x4: inventory and Building stock stay 50 (%s)" % str(seen))
	# chest: deposit / withdraw move real grid stacks; the chest UI's "+ all" too
	_clear_mats(p)
	p.add_item("scrap", 160)
	await _frames(1)
	B.base.request_deposit(cid, "scrap", 100)
	await _frames(2)
	check(B.base.chest_count(cid, "scrap") == 100 and p.count_item("scrap") == 60 and _counts(p, "scrap") == [60],
		"deposit 100 scrap: the chest holds 100, the grid keeps one 60 stack (%s)" % str(_counts(p, "scrap")))
	B.base.request_withdraw(cid, "scrap", 100)
	await _frames(2)
	check(B.base.chest_count(cid, "scrap") == 0 and p.count_item("scrap") == 160 and _counts(p, "scrap") == [60, 100],
		"withdraw 100 scrap: a real 100-stack back in the grid (%s)" % str(_counts(p, "scrap")))
	B.base.open_ui(cid, "chest")
	await _frames(1)
	var cui: Control = B.base._ui
	check(cui != null and cui.visible and "160" in cui._stock_label.text, "chest UI shows the inventory totals (%s)" % (cui._stock_label.text if cui != null else "-"))
	(cui.put_buttons["scrap:all"] as Button).pressed.emit()
	await _frames(3)
	check(B.base.chest_count(cid, "scrap") == 160 and p.count_item("scrap") == 0 and _counts(p, "scrap").is_empty(),
		"chest '+ all' moves all 160 grid scrap into the chest (chest %d, grid %s)" % [B.base.chest_count(cid, "scrap"), str(_counts(p, "scrap"))])
	cui.refresh()
	(cui.take_buttons["scrap:all"] as Button).pressed.emit()
	await _frames(3)
	check(B.base.chest_count(cid, "scrap") == 0 and p.count_item("scrap") == 160, "chest 'Take all' (160) returns every unit to the grid")
	cui.close(false)
	# partial pickup: 60 scrap in the grid, no free cell, 100 on the ground -> stack fills to 100, 60 stay down
	_clear_mats(p)
	p.add_item("scrap", 60)
	var fillers := {}
	for fid in ["fuel_can", "medkit", "bandage"]:
		var guard := 0
		while p.can_fit_item(fid, 1) and guard < 300:
			p.add_item(fid, 1)
			fillers[fid] = int(fillers.get(fid, 0)) + 1
			guard += 1
	check(not p.can_fit_item("planks", 1) and p.can_fit_item("scrap", 40) and not p.can_fit_item("scrap", 41), "grid full except the 60-scrap stack's 40 free units")
	var pile3 = LootItem.create("scrap", 100, 9103)
	root.add_child(pile3)
	var took: bool = pile3.interact(p)
	await _frames(1)
	check(took and _counts(p, "scrap") == [100] and is_instance_valid(pile3) and not pile3.is_queued_for_deletion() and int(pile3.count) == 60,
		"partial pickup: stack fills 60 -> 100, 60 stay on the ground (%s, ground %d)" % [str(_counts(p, "scrap")), int(pile3.count)])
	check("60" in str(pile3.get_prompt()), "the pile's prompt shows the remainder (%s)" % pile3.get_prompt())
	var none: bool = pile3.interact(p)
	check(not none and int(pile3.count) == 60, "nothing fits now: the pile stays whole")
	for fid in fillers:
		p.remove_item(fid, int(fillers[fid]))
	# source checks: no second material ledger anywhere
	var idb_src := FileAccess.get_file_as_string("res://scripts/world/item_db.gd")
	var main_src := FileAccess.get_file_as_string("res://scripts/main.gd")
	check(not idb_src.contains("give_materials(") and not main_src.contains("_rpc_give_materials"), "pickups no longer credit a separate stock (no give_materials feed)")
	if net.has_method("leave"):
		net.leave()
	print("---- t_material_stack: %d FAIL" % fails)
	quit(1 if fails > 0 else 0)

extends SceneTree
## Grid inventory (scripts/ui/inventory_ui.gd): loot -> grid for EVERY ItemDB item (incl. KayKit resources, ammo and
## weapons), loot containers from every loot table, live refresh, click to use / equip, I and Esc, mouse mode, readable
## fonts, and the real Hud hook (host_solo + main.tscn).
## Run: godot --headless --path . --script res://tests/t_inventory_ui.gd

const ItemDB := preload("res://scripts/world/item_db.gd")
const LootItem := preload("res://scripts/world/loot_item.gd")
const LootContainer := preload("res://scripts/world/loot_container.gd")
const InvUI := preload("res://scripts/ui/inventory_ui.gd")
const InvGrid := preload("res://scripts/player/inventory_grid.gd")
const LegacyKit := preload("res://tests/legacy_kit.gd")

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
		await process_frame


func _action(name: String) -> InputEventAction:
	var ev := InputEventAction.new()
	ev.action = name
	ev.pressed = true
	return ev


## Drawn item index holding `key` (any container or slot), or -1.
func _find(ui: Node, key: String) -> int:
	return ui.find_item(key)


## Total count of `key` over all its drawn stacks.
func _total(ui: Node, key: String) -> int:
	var t := 0
	for e in ui.entries():
		if str(e["key"]) == key and str(e["c"]) != "loot":
			t += int(e["count"])
	return t


## The key an item id is stored under: "weapon_<id>" for guns, the reserve key for ammo, else the item id itself.
func _grid_key(item_id: String) -> String:
	return InvGrid.key_of(item_id)


func _pick_up(player: Node, id: String, n: int, loot_id: int = 1) -> bool:
	var it = LootItem.create(id, n, loot_id)
	root.add_child(it)
	var ok: bool = it.interact(player)
	return ok


func _run() -> void:
	await physics_frame
	var player = (load("res://scenes/player/player.tscn") as PackedScene).instantiate()
	player.name = "1"
	player.position = Vector3(0, 0.2, 0)
	root.add_child(player)
	await _frames(5)
	LegacyKit.apply(player)   # pistol + 9mm + medkit / food / water, rig + expedition pack worn, primary / sling free
	var ui: Control = InvUI.new()
	ui.standalone = true
	root.add_child(ui)
	ui.bind_player(player)
	await _frames()

	# ---- input + layout
	var has_i := false
	var has_tab := false
	for ev in InputMap.action_get_events("toggle_inventory"):
		has_i = has_i or (ev is InputEventKey and (ev as InputEventKey).physical_keycode == KEY_I)
		has_tab = has_tab or (ev is InputEventKey and (ev as InputEventKey).physical_keycode == KEY_TAB)
	check(has_i and has_tab, "action toggle_inventory is bound to I and Tab")
	check(not ui.visible, "closed by default")
	ui.refresh()
	check(_find(ui, "weapon_pistol") >= 0 and str(ui.entries()[_find(ui, "weapon_pistol")]["c"]) == "slot:holster" and _find(ui, "9mm") >= 0,
		"pistol in the HOLSTER box and 9mm in the gear")

	# ---- open with I: visible, mouse freed, joins ui_open
	ui._input(_action("toggle_inventory"))
	check(ui.visible and ui.is_in_group("ui_open"), "I opens the screen and joins group ui_open")
	check(Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, "mouse is freed while the screen is open")

	# ---- loot every ItemDB item: each shows up with the right count (screen open: live refresh), then make room again
	var ids: Array = ItemDB.all_ids()
	var n_kaykit := 0
	var bad: Array = []
	for id in ids:
		var key := _grid_key(str(id))
		var t := ItemDB.item_type(str(id))
		var n := 1 if (t in ["weapon", "backpack", "rig", "melee", "armor", "helmet"] or ItemDB.footprint(str(id)).x * ItemDB.footprint(str(id)).y > 2) else 3
		var gun := InvGrid.is_gun_key(key)
		var had_gun: bool = gun and player.weapons.has_weapon(InvGrid.gun_id(key))
		var before: int = _total(ui, key)
		var ok := _pick_up(player, str(id), n)
		var idx := _find(ui, key)
		var good := ok and idx >= 0
		if good and not gun:
			good = _total(ui, key) == before + n
		if not good:
			bad.append("%s (key %s ok=%s idx=%d)" % [id, key, ok, idx])
		if str(id) in ["iron_ingot", "gold_nuggets", "fuel_can", "wood_logs", "coin", "parts"]:
			n_kaykit += 1
		if not gun:
			player.remove_item(key, n)
		elif not had_gun and InvGrid.gun_id(key) in ["smg", "m4", "shotgun"]:
			pass   # keep the four original guns: checked below
		elif not had_gun and InvGrid.gun_id(key) != "pistol":
			player.weapons.remove_weapon(InvGrid.gun_id(key))   # the six newer guns: make room for the next item
	check(bad.is_empty(), "all %d ItemDB items picked up appear on the open screen with correct counts %s" % [ids.size(), str(bad)])
	check(n_kaykit == 6, "KayKit resource items were part of the sweep (%d/6 sampled ids exist)" % n_kaykit)
	var guns_drawn := 0
	for e in ui.entries():
		if InvGrid.is_gun_key(str(e["key"])) and str(e["c"]) != "loot":
			guns_drawn += 1
	check(guns_drawn == player.weapons.weapon_ids().size() and guns_drawn == 4,
		"every owned gun is drawn once (slot or bag): %d drawn, %d owned" % [guns_drawn, player.weapons.weapon_ids().size()])
	var tagged := 0
	for e in ui.entries():
		tagged += 1 if str(e["tag"]) == "IN HAND" else 0
	check(tagged == 1, "exactly one gun is tagged IN HAND")

	# ---- live refresh without reopening
	var c0: int = _total(ui, "scrap")
	_pick_up(player, "scrap", 4)
	check(_total(ui, "scrap") == c0 + 4, "stack counts update live on inventory_changed (%d -> %d)" % [c0, c0 + 4])
	player.remove_item("scrap", c0 + 4)
	check(_find(ui, "scrap") < 0, "item disappears live when the stack is used up")
	player.weapons.remove_weapon("shotgun")
	await _frames(1)
	ui.refresh()
	check(_find(ui, "weapon_shotgun") < 0, "gun disappears when the weapon is removed")
	_pick_up(player, "weapon_shotgun", 1)
	check(_find(ui, "weapon_shotgun") >= 0, "gun appears live on pickup")
	player.hotbar_select(3)
	ui.refresh()
	var pi := _find(ui, "weapon_pistol")
	check(str(ui.entries()[pi]["tag"]) == "IN HAND", "IN HAND tag follows the drawn gun")

	# ---- containers: every loot table (legacy take-all interact; leftovers drop on the ground)
	var tables: Array = ItemDB.table_names()
	var cbad: Array = []
	var cid := 100
	var total_contents := 0
	for t in tables:
		cid += 1
		var c = LootContainer.new()
		c.setup(cid, "crate", str(t), 4242)
		root.add_child(c)
		var contents: Array = c.contents.duplicate(true)
		var loot_before := get_nodes_in_group("loot_item").size()
		c.interact(player)
		var dropped := get_nodes_in_group("loot_item").size() - loot_before
		for d in contents:
			total_contents += 1
			if _find(ui, _grid_key(str(d["id"]))) < 0 and dropped == 0:
				cbad.append("%s/%s" % [t, d["id"]])
		for d in contents:   # make room for the next table
			var k := _grid_key(str(d["id"]))
			if not InvGrid.is_gun_key(k):
				player.remove_item(k, int(d["count"]))
	check(cbad.is_empty() and total_contents > 0, "items taken from containers of all %d loot tables show on the screen (%d items) %s" % [tables.size(), total_contents, str(cbad)])

	# ---- double-click: use / equip / display only
	player.health = 40.0
	_pick_up(player, "medkit", 1)
	var mi := _find(ui, "medkit")
	var mk: int = player.count_item("medkit")
	ui.use_slot(mi)
	check(player.count_item("medkit") == mk - 1 and player.health > 40.0, "double-clicking a medkit uses one (hp 40 -> %.0f)" % player.health)
	var stored := -1
	for i in ui.entries().size():
		if InvGrid.is_gun_key(str(ui.entries()[i]["key"])) and str(ui.entries()[i]["c"]) == "backpack" \
				and ItemDB.equip_slot(str(ui.entries()[i]["key"])) == "primary":   # (a pistol / revolver goes to the holster)
			stored = i
	if stored >= 0:
		var sk := str(ui.entries()[stored]["key"])
		ui.use_slot(stored)
		check(str(player.get_equipped("primary").get("id", "")) == sk, "double-clicking a gun in the backpack slings it as PRIMARY (%s)" % sk)
	_pick_up(player, "scrap", 1)
	ui.use_slot(_find(ui, "scrap"))
	check("nothing to use" in ui.status_label.text, "a non-usable item says so")
	_pick_up(player, "iron_ingot", 1)
	ui._show_detail(_find(ui, "iron_ingot"))
	check("Iron Ingot" in ui.detail_label.text and "kg" in ui.detail_label.text, "detail shows name, description and weight")

	# ---- readable fonts (in-cell captions are Tarkov-small but never below 14 px)
	var small := 999
	var small_cell := 999
	var stack: Array = [ui]
	while not stack.is_empty():
		var nd: Node = stack.pop_back()
		if (nd is Label and (nd as Label).text != "") or (nd is Button and (nd as Button).text != ""):
			var fs := (nd as Control).get_theme_font_size("font_size")
			if nd.is_in_group("inv_cell_text") or (nd.get_parent() != null and nd.get_parent() is Panel and fs < 20):
				small_cell = mini(small_cell, fs)
			else:
				small = mini(small, fs)
		stack.append_array(nd.get_children())
	check(small >= 20, "all inventory text outside the cells is >= 20 px (smallest %d)" % small)
	check(small_cell >= 14, "in-cell captions are >= 14 px (smallest %d)" % small_cell)

	# ---- Esc closes, mouse recaptured; I toggles
	ui._input(_action("ui_cancel"))
	check(not ui.visible and not ui.is_in_group("ui_open"), "Esc closes the screen and leaves ui_open")
	var recaptured := Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	var can_capture := Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	check(recaptured or not can_capture,
		"mouse is recaptured on close" + ("" if can_capture else " (skipped: this headless build cannot hold CAPTURED)"))
	ui._input(_action("toggle_inventory"))
	ui._input(_action("toggle_inventory"))
	check(not ui.visible, "I toggles it closed again")
	player.health = 0.0
	player._hurt(1.0)
	check(player.is_dead and not ui.open(), "cannot open the screen while dead")

	ui.queue_free()
	player.queue_free()
	await _frames(3)
	await _hud_flow()
	print("RESULT  failures=%d" % fails)
	quit(1 if fails > 0 else 0)


## Real session: the Hud autoload owns the grid; I opens it, Esc closes it WITHOUT opening the pause menu.
func _hud_flow() -> void:
	var net: Node = root.get_node_or_null("Net")
	var hud: Node = root.get_node_or_null("Hud")
	check(net != null and hud != null, "Net and Hud autoloads present")
	if net == null or hud == null:
		return
	check(net.host_solo(31351) == OK, "Net.host_solo ok")
	var main: Node = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	current_scene = main
	for _i in 30:
		await physics_frame
	var p = net.get_local_player()
	check(p != null, "local player spawned")
	if p == null:
		return
	var ui: Node = null
	for c in hud.get_children():
		if c.get_script() != null and str(c.get_script().resource_path).ends_with("inventory_ui.gd"):
			ui = c
	check(ui != null, "Hud owns an inventory_ui child")
	if ui == null:
		return
	await _frames()
	ui._input(_action("toggle_inventory"))
	check(ui.visible and hud.is_ui_open() and not hud.is_paused(), "I opens it in a real session; Hud.is_ui_open() is true")
	await _frames(2)
	check(ui.size.is_equal_approx(root.get_visible_rect().size), "inventory overlay fills the screen (%s)" % str(ui.size))
	check(ui._player == p and _find(ui, "weapon_pistol") >= 0, "bound to the local player automatically")
	var it = LootItem.create("iron_ingot", 2, 7)
	main.add_child(it)
	it.interact(p)
	check(_find(ui, "iron_ingot") >= 0, "ground pickup in the real session shows in the open grid")
	ui._input(_action("ui_cancel"))
	check(not ui.visible and not hud.is_ui_open() and not hud.is_paused(), "Esc closes it and does not open the pause menu")
	hud.open_pause()
	ui._input(_action("toggle_inventory"))
	check(not ui.visible, "I does nothing while paused")
	hud.close_pause(true)

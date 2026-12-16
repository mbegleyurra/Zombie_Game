extends Control
## Tarkov-style inventory screen (scripts/player/inventory_grid.gd holds the rules). Toggle: I or Tab (action
## "toggle_inventory", registered here in code like Player.register_inputs); Esc closes. Owned by the Hud autoload.
##
## Layout (dark translucent panel over the game):
##   left   EQUIPMENT paper doll: HELMET, ARMOR, RIG, BACKPACK, PRIMARY, SLING, HOLSTER, MELEE slot boxes
##   middle POCKETS (4 x 1x1), RIG grid, BACKPACK grid, each with a header bar and its used / total cells
##   right  the looted container's grid (Hud.open_loot / E on a container) or the selected item's details
##   bottom quick slots 5 6 7 and medical slots 8 9 0 (drop an item on them to bind it), status line
## Items are drawn at their footprint (W x H cells) with their baked picture (scripts/ui/item_icons.gd), the short name
## top-left, the stack count bottom-right and a durability bar when the item has one. Hovering shows a tooltip.
## Mouse: drag & drop between any grid / slot / the container (green = fits, red = refused), R rotates while
## dragging, drop outside the panel = drop on the ground; double-click = use / equip / take off; Ctrl+click = quick
## move to / from the open container; right-click = context menu (Use, Equip, Unequip, Drop, Inspect, Split stack, Bind, ...).
## Stacks: dropping a stack on the same item merges up to its cap (materials ItemDB.MATERIAL_STACK), the rest stays.
## Delete deconstructs the hovered item into planks / scrap.

signal opened
signal closed

const Recipes := preload("res://scripts/world/recipes.gd")
const ItemDB := preload("res://scripts/world/item_db.gd")
const InvGrid := preload("res://scripts/player/inventory_grid.gd")
const ItemIcons := preload("res://scripts/ui/item_icons.gd")

const ACTION := "toggle_inventory"
const DECON_ACTION := "inventory_deconstruct"
const GROUP_OPEN := "ui_open"        ## Hud.is_ui_open() is true while any member is in this group
const GROUP_ALL := "overlay_ui"      ## close everything: get_tree().call_group("overlay_ui", "close", false)
const WEAPON_PREFIX := "weapon_"
const CELL_MAX := 64
const CELL_MIN := 40
const FONT_HEAD := 20
const FONT_BODY := 20
const FONT_CELL := 15     ## item name inside a cell (Tarkov-style small caption; outlined)
const FONT_COUNT := 17
const LOOT_REACH := 3.5   ## walking further than this from the looted container closes the screen

const COL_BG := Color(0.045, 0.05, 0.047, 0.94)
const COL_EDGE := Color(0.3, 0.31, 0.27)
const COL_HEAD := Color(0.13, 0.14, 0.125, 1.0)
const COL_HEAD_TEXT := Color(0.86, 0.83, 0.72)
const COL_CELL := Color(0.085, 0.09, 0.085, 1.0)
const COL_LINE := Color(0.2, 0.21, 0.19, 1.0)
const COL_OK := Color(0.3, 0.85, 0.35, 0.38)
const COL_BAD := Color(0.95, 0.25, 0.2, 0.38)
const COL_KEY := Color(0.95, 0.8, 0.35)
const COL_DIM := Color(0.62, 0.6, 0.53)
const CAT_TINT := {
	"weapon": Color(0.16, 0.17, 0.17), "melee": Color(0.17, 0.16, 0.15), "ammo": Color(0.2, 0.18, 0.1),
	"medical": Color(0.24, 0.11, 0.11), "consumable": Color(0.12, 0.18, 0.12), "backpack": Color(0.13, 0.15, 0.19),
	"rig": Color(0.13, 0.16, 0.12), "armor": Color(0.14, 0.15, 0.2), "helmet": Color(0.14, 0.15, 0.2),
	"material": Color(0.17, 0.15, 0.12), "valuable": Color(0.2, 0.18, 0.08),
}
const SLOT_LABELS := {
	"helmet": "HELMET", "armor": "BODY ARMOR", "rig": "TACTICAL RIG", "backpack": "BACKPACK",
	"primary": "PRIMARY", "sling": "ON SLING", "holster": "HOLSTER", "melee": "MELEE",
}
const CONTAINER_TITLES := {"pockets": "POCKETS", "rig": "RIG", "backpack": "BACKPACK"}
const SHORT := {
	"ammo_9mm": "9mm", "ammo_556": "5.56", "ammo_12ga": "12ga", "medkit": "Medkit", "bandage": "Band.", "food": "Food",
	"water": "Water", "scrap": "Scrap", "planks": "Planks", "weapon_pistol": "M1911", "weapon_smg": "Uzi", "weapon_m4": "M4",
	"weapon_shotgun": "R870", "weapon_glock": "Glock", "weapon_revolver": ".357", "weapon_apc9": "APC9",
	"weapon_akm": "AKM", "weapon_rem700": "R700", "weapon_sawedoff": "Sawed-off", "ammo_357": ".357", "ammo_762": "7.62",
	"ammo_308": ".308", "backpack_small": "Daypack", "backpack_medium": "Hiking", "backpack_large": "Expedition",
	"rig_chest": "Chest rig", "melee_knife": "Knife", "melee_bat": "Bat", "melee_axe": "Axe", "tool_hammer": "Hammer", "iron_ingot": "Iron",
	"copper_ingot": "Copper", "silver_ingot": "Silver", "gold_ingot": "Gold", "iron_nuggets": "Iron ore",
	"copper_nuggets": "Cu ore", "silver_nuggets": "Ag ore", "gold_nuggets": "Au ore", "fuel_can": "Fuel", "parts": "Parts",
	"wood_logs": "Logs", "coin": "Coin", "gunpowder": "Powder", "gun_parts": "Gun parts", "duct_tape": "Tape",
	"cloth": "Rags", "alcohol": "Alcohol",
}

## Tests: skip the Net/Hud gating so the screen can be driven without a running game.
var standalone := false
var cell := 48
var status_label: Label
var detail_label: Label
var deconstruct_button: Button
var unequip_button: Button   ## legacy: takes the worn backpack off
var space_label: Label

var _player: Node = null
var _loot: Node = null
var _prev_mouse := Input.MOUSE_MODE_CAPTURED
var _panel: PanelContainer
var _body: HBoxContainer
var _equip_col: VBoxContainer
var _mid_col: VBoxContainer
var _right_col: VBoxContainer
var _right_top: VBoxContainer
var _bind_row: VBoxContainer
var _grids: Dictionary = {}        ## key ("pockets", "rig", "backpack", "loot") -> GridView
var _slot_boxes: Dictionary = {}   ## slot -> SlotBox
var _bind_boxes: Array = []        ## SlotBox (bind_med, bind_i)
var _entries: Array = []           ## every drawn item (player grids, equipment, loot): {key, item, name, count, src, ...}
var slots: Array = []              ## item views aligned with _entries (tests)
var _hover_i := -1
var _selected_key := ""
var _selected_c := ""   ## container of the selected item ("" = any), so the same item elsewhere is not highlighted
var _tooltip: PanelContainer
var _tip_label: Label
var _menu: PopupMenu
var _menu_target := -1
var _drag: Dictionary = {}         ## {i, rot, ghost, off}
var _drag_hl: Control = null
var _press_pos := Vector2.ZERO
var _press_i := -1
var _last_click_ms := 0
var _last_click_i := -1
var _dirty := true


# ================================================================== inner views

class GridView extends Control:
	var cols := 1
	var rows := 1
	var cell := 48
	var hl := Rect2i()
	var hl_ok := true
	var hl_on := false

	func setup(c: int, r: int, cs: int) -> void:
		cols = c
		rows = r
		cell = cs
		custom_minimum_size = Vector2(c * cs + 1, r * cs + 1)
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		queue_redraw()

	func _draw() -> void:
		var w := cols * cell
		var h := rows * cell
		draw_rect(Rect2(0, 0, w, h), COL_CELL)
		for x in cols + 1:
			draw_line(Vector2(x * cell + 0.5, 0), Vector2(x * cell + 0.5, h), COL_LINE, 1.0)
		for y in rows + 1:
			draw_line(Vector2(0, y * cell + 0.5), Vector2(w, y * cell + 0.5), COL_LINE, 1.0)
		if hl_on:
			var r := Rect2(hl.position * cell, hl.size * cell)
			draw_rect(r, COL_OK if hl_ok else COL_BAD)
			draw_rect(r, (COL_OK if hl_ok else COL_BAD).lightened(0.3), false, 2.0)

	func cell_at(global_pos: Vector2) -> Vector2i:
		var lp := global_pos - global_position
		return Vector2i(floori(lp.x / cell), floori(lp.y / cell))

	func contains(global_pos: Vector2) -> bool:
		return Rect2(global_position, Vector2(cols * cell, rows * cell)).has_point(global_pos)


class ItemView extends Control:
	var tint := Color(0.16, 0.16, 0.16)
	var hover := false
	var selected := false
	var dur := -1.0

	func _draw() -> void:
		var r := Rect2(Vector2(1, 1), size - Vector2(2, 2))
		draw_rect(r, Color(tint.r, tint.g, tint.b, 0.92))
		var edge := COL_KEY if (hover or selected) else tint.lightened(0.28)
		draw_rect(r, edge, false, 2.0 if (hover or selected) else 1.0)
		if dur >= 0.0:
			var bw := size.x - 8.0
			draw_rect(Rect2(4, size.y - 6, bw, 3), Color(0, 0, 0, 0.7))
			draw_rect(Rect2(4, size.y - 6, bw * clampf(dur, 0.0, 1.0), 3), Color(0.3, 0.85, 0.3).lerp(Color(0.9, 0.25, 0.2), 1.0 - clampf(dur, 0.0, 1.0)))


class SlotBox extends Panel:
	var slot := ""
	var bind_med := false
	var bind_i := -1
	var hl_on := false
	var hl_ok := true

	func _draw() -> void:
		if hl_on:
			draw_rect(Rect2(Vector2.ZERO, size), COL_OK if hl_ok else COL_BAD)


# ================================================================== setup

func _ready() -> void:
	add_to_group(GROUP_ALL)
	if not InputMap.has_action(ACTION):
		InputMap.add_action(ACTION, 0.2)
		for k in [KEY_I, KEY_TAB]:
			var ev := InputEventKey.new()
			ev.physical_keycode = k
			InputMap.action_add_event(ACTION, ev)
	if not InputMap.has_action(DECON_ACTION):
		InputMap.add_action(DECON_ACTION, 0.2)
		var dv := InputEventKey.new()
		dv.physical_keycode = KEY_DELETE
		InputMap.action_add_event(DECON_ACTION, dv)
	visible = false
	z_index = 10   # above the minimap and the rest of the Hud
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.62)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(dim)
	_panel = PanelContainer.new()
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel.add_theme_stylebox_override("panel", _box(COL_BG, COL_EDGE, 1, 4, 14))
	add_child(_panel)
	var outer := VBoxContainer.new()
	outer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	outer.add_theme_constant_override("separation", 8)
	_panel.add_child(outer)
	_body = HBoxContainer.new()
	_body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_body.add_theme_constant_override("separation", 22)
	outer.add_child(_body)
	_equip_col = _column()
	_mid_col = _column()
	_right_col = _column()
	# right column: container grid / inspect (rebuilt), then quick + med binds, status, buttons (static)
	_right_top = VBoxContainer.new()
	_right_top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_right_top.add_theme_constant_override("separation", 6)
	_right_top.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_right_col.add_child(_right_top)
	_bind_row = VBoxContainer.new()
	_bind_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_bind_row.add_theme_constant_override("separation", 4)
	_right_col.add_child(_bind_row)
	status_label = _label("", FONT_BODY, COL_KEY)
	status_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	status_label.custom_minimum_size = Vector2(200, 0)
	_right_col.add_child(status_label)
	space_label = _label("", FONT_BODY, COL_DIM)
	space_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	space_label.custom_minimum_size = Vector2(200, 0)
	_right_col.add_child(space_label)
	var bottom := HBoxContainer.new()
	bottom.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bottom.add_theme_constant_override("separation", 8)
	_right_col.add_child(bottom)
	deconstruct_button = _button("DECONSTRUCT (Del)", deconstruct_selected)
	bottom.add_child(deconstruct_button)
	unequip_button = _button("CLOSE (Esc)", func() -> void: close())
	bottom.add_child(unequip_button)
	# floating: tooltip, context menu
	_tooltip = PanelContainer.new()
	_tooltip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_tooltip.add_theme_stylebox_override("panel", _box(Color(0.06, 0.065, 0.06, 0.97), COL_KEY.darkened(0.3), 1, 3, 10))
	_tooltip.visible = false
	_tooltip.z_index = 20
	add_child(_tooltip)
	_tip_label = _label("", 18, Color(0.92, 0.9, 0.82))
	_tip_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_tip_label.custom_minimum_size = Vector2(300, 0)
	_tooltip.add_child(_tip_label)
	_menu = PopupMenu.new()
	_menu.add_theme_font_size_override("font_size", FONT_BODY)
	_menu.id_pressed.connect(_on_menu)
	add_child(_menu)
	get_viewport().size_changed.connect(func() -> void: _dirty = true)
	refresh()


func _column() -> VBoxContainer:
	var c := VBoxContainer.new()
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	c.add_theme_constant_override("separation", 6)
	_body.add_child(c)
	return c


# ================================================================== public API

func is_open() -> bool:
	return visible


func bind_player(p: Node) -> void:
	if _player == p:
		return
	_link(_player, false)
	_player = p
	_link(p, true)
	refresh()


func open() -> bool:
	if visible or _blocked():
		return false
	if _player == null or not is_instance_valid(_player):
		var net := get_node_or_null("/root/Net")
		bind_player(net.get_local_player() if net != null else null)
	if _player != null and bool(_player.get("is_dead")):
		return false
	_prev_mouse = Input.mouse_mode
	visible = true
	add_to_group(GROUP_OPEN)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	status_label.text = ""
	_dirty = true
	refresh()
	opened.emit()
	return true


## Opens the screen with a loot container's grid next to the gear (Tarkov-style looting). The first look marks the
## container searched.
func open_loot(container: Node) -> bool:
	if container == null or not is_instance_valid(container):
		return false
	if visible:
		close(false)
	_loot = container
	if not open():
		_loot = null
		return false
	if container.has_method("mark_searched"):
		container.mark_searched(_player)
	_dirty = true
	refresh()
	return true


func loot_container() -> Node:
	return _loot if _loot != null and is_instance_valid(_loot) else null


func close(recapture: bool = true) -> void:
	if not visible:
		return
	_cancel_drag()
	visible = false
	_loot = null
	_tooltip.visible = false
	remove_from_group(GROUP_OPEN)
	if recapture and not _blocked(true):
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	closed.emit()


func refresh() -> void:
	if _body == null:
		return
	var p := _p()
	_entries.clear()
	if p != null:
		InvGrid.sync(p)
	_fit_cell()
	_rebuild_equipment(p)
	_rebuild_containers(p)
	_rebuild_right(p)
	_rebuild_binds(p)
	_place_panel()
	_dirty = false
	_update_space(p)
	if deconstruct_button != null:
		var sel := _selected_index()
		deconstruct_button.disabled = sel < 0 or ItemDB.deconstruct_yield(str(_entries[sel]["item"])).is_empty() \
			or str(_entries[sel]["src"]["from"]) == "loot"


## Every drawn item: [{key, item, name, count, src (InventoryGrid move source), c, x, y, w, h, rot, state, tag}].
func entries() -> Array:
	return _entries


## Index of the first drawn item with this key ("" container = any), -1 if none.
func find_item(key: String, container: String = "") -> int:
	for i in _entries.size():
		if str(_entries[i]["key"]) == key and (container == "" or str(_entries[i]["c"]) == container):
			return i
	return -1


## Hover text for item i (name, type, size, description, weight, durability, deconstruct yield); "" when invalid.
func describe(i: int) -> String:
	if i < 0 or i >= _entries.size():
		return ""
	var e: Dictionary = _entries[i]
	var iid := str(e["item"])
	var d: Dictionary = ItemDB.get_item(iid)
	var fp: Vector2i = ItemDB.footprint(iid)
	var s := str(e["name"])
	if int(e["count"]) > 1:
		s += "  x%d" % int(e["count"])
	s += "\n%s  -  %dx%d cells" % [ItemDB.category(iid).capitalize(), fp.x, fp.y]
	if str(d.get("equip_slot", "")) != "":
		s += "  -  slot: %s" % str(SLOT_LABELS.get(str(d["equip_slot"]), d["equip_slot"])).to_lower()
	if not d.is_empty():
		s += "\n%s\n%.2f kg%s" % [str(d.get("desc", "")), float(d.get("weight", 0.0)),
			(" each, %.1f kg stack" % (float(d.get("weight", 0.0)) * int(e["count"]))) if int(e["count"]) > 1 else ""]
	var g := ItemDB.container_grid(iid)
	if g != Vector2i.ZERO:
		s += "   -   holds %dx%d" % [g.x, g.y]
	var st: Dictionary = e.get("state", {})
	if st.has("durability"):
		s += "\nDurability %d / %d" % [roundi(float(st["durability"])), roundi(float(st.get("max_durability", st["durability"])))]
	var y: Dictionary = ItemDB.deconstruct_yield(iid)
	if not y.is_empty():
		var parts: Array = []
		for m in y:
			parts.append("%d %s" % [int(y[m]), ItemDB.item_name(str(m))])
		var unit := ItemDB.deconstruct_unit(iid)
		s += "\nDeconstruct%s: %s" % [" %d rounds" % unit if unit > 1 else "", ", ".join(parts)]
	var uses: Array = Recipes.uses_of(iid)
	if not uses.is_empty():
		s += "\nUsed in: %s" % ", ".join(uses.slice(0, 5)) + (" (+%d more)" % (uses.size() - 5) if uses.size() > 5 else "")
		if Recipes.FOUND_IN.has(iid):
			s += "\nFound in: %s" % str(Recipes.FOUND_IN[iid])
	if str(e["tag"]) != "":
		s += "\n[%s]" % str(e["tag"])
	return s


## Double-click action on item i: use (meds, food, water), equip (gear / guns from a bag), take off (slot items),
## take (from the open container). Returns true when something happened.
func use_slot(i: int) -> bool:
	if i < 0 or i >= _entries.size() or _p() == null:
		return false
	var p := _p()
	var e: Dictionary = _entries[i]
	var src: Dictionary = e["src"]
	var key := str(e["key"])
	var iid := str(e["item"])
	var nm := str(e["name"])
	_selected_key = key
	var r := {"ok": false, "reason": ""}
	match str(src["from"]):
		"slot":
			if str(src["slot"]) in InvGrid.GUN_SLOTS:
				var n := InvGrid.GUN_SLOTS.find(str(src["slot"])) + 1
				r["ok"] = bool(p.hotbar_select(n))
				r["reason"] = "Drew %s." % nm if r["ok"] else "Can't draw %s." % nm
			elif str(src["slot"]) == "melee":
				r["ok"] = bool(p.hotbar_select(4))
				r["reason"] = "Drew %s." % nm
			else:
				r = _do_move(src, {"to": "grid", "c": "", "x": -1})
				if r["ok"]:
					r["reason"] = "Took off %s." % nm
		"loot":
			r = _do_move(src, {"to": "grid", "c": "", "x": -1})
			if r["ok"]:
				r["reason"] = "Took %s." % nm
		_:
			var es := ItemDB.equip_slot(iid)
			var t := ItemDB.item_type(iid)
			if InvGrid.is_gun_key(key):
				var fs := InvGrid.free_gun_slot(p, InvGrid.gun_id(key))
				if fs == "":
					fs = "holster" if es == "holster" else "primary"
				r = _do_move(src, {"to": "slot", "slot": fs})
				if r["ok"]:
					r["reason"] = "Equipped %s." % nm
			elif es != "":
				r = _do_move(src, {"to": "slot", "slot": es})
				if r["ok"]:
					r["reason"] = "Equipped %s." % nm
			elif t in ["medical", "consumable"]:
				r["ok"] = bool(p.use_item(key))
				r["reason"] = ("Used 1 %s." % nm) if r["ok"] else ("Cannot use %s right now." % nm)
			else:
				r["reason"] = "%s: nothing to use (drag it to move, right-click for options)." % nm
	status_label.text = str(r.get("reason", ""))
	refresh()
	return bool(r.get("ok", false))


## Ctrl+click: item i straight into the open container, or out of it into your gear.
func quick_move(i: int) -> bool:
	if i < 0 or i >= _entries.size():
		return false
	var src: Dictionary = _entries[i]["src"]
	var r: Dictionary
	if str(src["from"]) == "loot":
		r = _do_move(src, {"to": "grid", "c": "", "x": -1})
	elif loot_container() != null:
		r = _do_move(src, {"to": "loot", "node": _loot})
	else:
		return false
	status_label.text = "" if r["ok"] else str(r["reason"])
	refresh()
	return bool(r["ok"])


## Splits half of a grid stack (rounded down) into a new stack in the first free spot.
func split_slot(i: int, n: int = -1) -> bool:
	if i < 0 or i >= _entries.size() or str(_entries[i]["src"]["from"]) != "grid" or _p() == null:
		return false
	var src: Dictionary = _entries[i]["src"]
	var cnt := int(_entries[i]["count"])
	var nm := str(_entries[i]["name"])
	if n <= 0:
		n = int(cnt / 2.0)
	var r: Dictionary = InvGrid.split(_p(), str(src["c"]), int(src["i"]), n)
	status_label.text = ("Split off %d %s." % [n, nm]) if r["ok"] else str(r["reason"])
	refresh()
	return bool(r["ok"])


func drop_item(i: int) -> bool:
	if i < 0 or i >= _entries.size():
		return false
	# Read the entry before the move: _do_move refreshes _entries, so index i can be past the end afterwards.
	var nm := str(_entries[i]["name"])
	var cnt := int(_entries[i].get("count", 1))
	var r := _do_move(_entries[i]["src"], {"to": "ground"})
	status_label.text = (("Dropped %d %s." % [cnt, nm]) if cnt > 1 else ("Dropped %s." % nm)) if r["ok"] else str(r["reason"])
	refresh()
	return bool(r["ok"])


func deconstruct_slot(i: int) -> Dictionary:
	if i < 0 or i >= _entries.size() or str(_entries[i]["src"]["from"]) == "loot":
		status_label.text = "Select an item first."
		return {}
	var p := _p()
	var key := str(_entries[i]["key"])
	var nm := str(_entries[i]["name"])
	var id := InvGrid.gun_id(key) if InvGrid.is_gun_key(key) else key
	var r: Dictionary = p.deconstruct_item(id, 1) if p != null and p.has_method("deconstruct_item") else InvGrid.deconstruct(p, id, 1)
	if bool(r.get("ok", false)):
		var parts: Array = []
		for m in (r["yield"] as Dictionary):
			parts.append("%d %s" % [int(r["yield"][m]), ItemDB.item_name(str(m))])
		status_label.text = "Deconstructed %s into %s." % [nm, ", ".join(parts)]
	else:
		status_label.text = str(r.get("reason", "Cannot deconstruct."))
	refresh()
	return r


func deconstruct_selected() -> Dictionary:
	return deconstruct_slot(_selected_index())


## Legacy: takes the worn backpack off into the other containers.
func unequip_backpack() -> Dictionary:
	var r := {"ok": false, "reason": "No player."}
	if _p() != null:
		r = _p().unequip_backpack()
	status_label.text = "Backpack taken off." if bool(r["ok"]) else str(r["reason"])
	refresh()
	return r


## Shows item i's details (right panel when no container is open) and selects it.
func _show_detail(i: int) -> void:
	if i >= 0 and i < _entries.size():
		_selected_key = str(_entries[i]["key"])
		_selected_c = str(_entries[i]["c"])
	if detail_label != null:
		var t := describe(i)
		detail_label.text = t if t != "" else "Hover an item for details. Drag to move, R rotates, right-click for options."
	if deconstruct_button != null:
		deconstruct_button.disabled = i < 0 or ItemDB.deconstruct_yield(str(_entries[i]["item"])).is_empty()


## Moves through Player.move_gear (or InventoryGrid.move), returns {ok, reason}.
func _do_move(src: Dictionary, dst: Dictionary) -> Dictionary:
	var p := _p()
	if p == null:
		return {"ok": false, "reason": "No player."}
	var r: Dictionary = InvGrid.move(p, src, dst)
	if not bool(r["ok"]):
		status_label.text = str(r["reason"])
	elif str(r.get("reason", "")) != "":
		status_label.text = str(r["reason"])
	return r


# ================================================================== drag & drop (also driven by tests)

## Starts dragging drawn item i.
func begin_drag(i: int, grab_global: Vector2 = Vector2.INF) -> bool:
	if i < 0 or i >= _entries.size() or i >= slots.size():
		return false
	_cancel_drag()
	_tooltip.visible = false
	var e: Dictionary = _entries[i]
	var v: Control = slots[i]
	var ghost := TextureRect.new()
	ghost.texture = ItemIcons.icon(str(e["item"]))
	ghost.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	ghost.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	ghost.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ghost.modulate = Color(1, 1, 1, 0.85)
	ghost.z_index = 15
	add_child(ghost)
	var rot := bool(e.get("rot", false))
	var off := (grab_global - v.global_position) if grab_global != Vector2.INF else v.size * 0.5
	_drag = {"i": i, "rot": rot, "ghost": ghost, "off": off, "dst": {}, "ok": false}
	_size_ghost()
	v.modulate = Color(1, 1, 1, 0.35)
	drag_to(grab_global if grab_global != Vector2.INF else v.global_position + off)
	return true


func is_dragging() -> bool:
	return not _drag.is_empty()


## R while dragging.
func rotate_drag() -> void:
	if _drag.is_empty():
		return
	var mouse: Vector2 = (_drag["ghost"] as Control).global_position + (_drag["off"] as Vector2) \
		- (Vector2(_ghost_size().x, 0) if bool(_drag["rot"]) else Vector2.ZERO)
	_drag["rot"] = not bool(_drag["rot"])
	_size_ghost()
	_drag["off"] = _ghost_size() * 0.5   # turn about the cursor
	drag_to(mouse)


func _ghost_size() -> Vector2:
	var e: Dictionary = _entries[int(_drag["i"])]
	var fp: Vector2i = InvGrid.footprint(str(e["key"]), bool(_drag["rot"]))
	return Vector2(fp * cell)


func _size_ghost() -> void:
	var ghost: TextureRect = _drag["ghost"]
	var e: Dictionary = _entries[int(_drag["i"])]
	var base: Vector2i = InvGrid.footprint(str(e["key"]), false)
	ghost.size = Vector2(base * cell)
	ghost.pivot_offset = Vector2.ZERO
	if bool(_drag["rot"]):
		ghost.rotation = PI * 0.5   # the picture turns with the item
	else:
		ghost.rotation = 0.0


## Moves the dragged item under the mouse; highlights the target (green = it fits, red = refused). Returns the target.
func drag_to(global_pos: Vector2) -> Dictionary:
	if _drag.is_empty():
		return {}
	var ghost: TextureRect = _drag["ghost"]
	var gs := _ghost_size()
	var top_left: Vector2 = global_pos - (_drag["off"] as Vector2)
	ghost.global_position = top_left + (Vector2(gs.x, 0) if bool(_drag["rot"]) else Vector2.ZERO)
	_clear_highlights()
	var e: Dictionary = _entries[int(_drag["i"])]
	var dst := {}
	var hit_rect := Rect2(top_left, gs)
	var probe: Vector2 = top_left + Vector2(cell, cell) * 0.5
	for k in _grids:
		var g: GridView = _grids[k]
		if g.contains(global_pos) or g.contains(probe):
			var c := g.cell_at(probe)
			var fp: Vector2i = InvGrid.footprint(str(e["key"]), bool(_drag["rot"]))
			if k == "loot":
				dst = {"to": "loot", "node": _loot}
			else:
				dst = {"to": "grid", "c": k, "x": c.x, "y": c.y, "rot": bool(_drag["rot"])}
			var ok := _check(e["src"], dst)
			g.hl = Rect2i(c, fp)
			g.hl_ok = ok
			g.hl_on = true
			g.queue_redraw()
			_drag["dst"] = dst
			_drag["ok"] = ok
			return dst
	for s in _slot_boxes:
		var b: SlotBox = _slot_boxes[s]
		if b.get_global_rect().has_point(global_pos):
			dst = {"to": "slot", "slot": s}
			var ok := _check(e["src"], dst)
			b.hl_on = true
			b.hl_ok = ok
			b.queue_redraw()
			_drag["dst"] = dst
			_drag["ok"] = ok
			return dst
	for b in _bind_boxes:
		if (b as SlotBox).get_global_rect().has_point(global_pos):
			dst = {"to": "bind", "med": b.bind_med, "i": b.bind_i}
			var t := ItemDB.item_type(str(e["item"]))
			var ok := t == "medical" if b.bind_med else t in ["medical", "consumable", "melee"]
			b.hl_on = true
			b.hl_ok = ok
			b.queue_redraw()
			_drag["dst"] = dst
			_drag["ok"] = ok
			return dst
	if not _panel.get_global_rect().has_point(global_pos):
		dst = {"to": "ground"}
		_drag["dst"] = dst
		_drag["ok"] = true
		status_label.text = "Release to drop %s on the ground." % str(e["name"])
		return dst
	_drag["dst"] = {}
	_drag["ok"] = false
	hit_rect = hit_rect   # (no target under the cursor)
	return {}


## Drops the dragged item on the current target. Returns {ok, reason}.
func end_drag() -> Dictionary:
	if _drag.is_empty():
		return {"ok": false, "reason": "Not dragging."}
	var i := int(_drag["i"])
	var dst: Dictionary = _drag["dst"]
	var e: Dictionary = _entries[i]
	_cancel_drag()
	var r := {"ok": false, "reason": "Nothing there."}
	if dst.is_empty():
		pass
	elif str(dst["to"]) == "bind":
		var ok: bool = _p().bind_slot(int(dst["i"]), str(e["key"]), bool(dst["med"]))
		r = {"ok": ok, "reason": ("Bound %s to %s." % [str(e["name"]), _bind_key(bool(dst["med"]), int(dst["i"]))]) if ok else "Can't bind that there."}
	elif str(dst["to"]) == "grid" and str(e["src"]["from"]) == "grid" and str(e["src"]["c"]) == str(dst["c"]) \
			and int(e["x"]) == int(dst["x"]) and int(e["y"]) == int(dst["y"]) and bool(e["rot"]) == bool(dst["rot"]):
		r = {"ok": true, "reason": ""}
	elif str(dst["to"]) == "slot" and str(e["src"]["from"]) == "slot" and str(e["src"]["slot"]) == str(dst["slot"]):
		r = {"ok": true, "reason": ""}
	else:
		r = _do_move(e["src"], dst)
		if r["ok"] and str(dst["to"]) == "ground":
			r["reason"] = "Dropped %s." % str(e["name"])
	status_label.text = str(r.get("reason", ""))
	refresh()
	return r


func _cancel_drag() -> void:
	if _drag.is_empty():
		return
	var ghost: Node = _drag["ghost"]
	if is_instance_valid(ghost):
		ghost.queue_free()
	var i := int(_drag["i"])
	if i < slots.size() and is_instance_valid(slots[i]):
		(slots[i] as Control).modulate = Color.WHITE
	_drag = {}
	_clear_highlights()


func _clear_highlights() -> void:
	for k in _grids:
		var g: GridView = _grids[k]
		if g.hl_on:
			g.hl_on = false
			g.queue_redraw()
	for s in _slot_boxes:
		var b: SlotBox = _slot_boxes[s]
		if b.hl_on:
			b.hl_on = false
			b.queue_redraw()
	for b in _bind_boxes:
		if b.hl_on:
			b.hl_on = false
			b.queue_redraw()


func _check(src: Dictionary, dst: Dictionary) -> bool:
	var p := _p()
	if p == null:
		return false
	if str(dst.get("to", "")) == "slot" and str(src.get("from", "")) == "slot" and str(src["slot"]) == str(dst["slot"]):
		return true
	if str(dst.get("to", "")) == "loot" and str(src.get("from", "")) == "loot":
		return true
	return bool(InvGrid.check_move(p, src, dst)["ok"])


# ================================================================== input

func _input(event: InputEvent) -> void:
	if visible and event.is_action_pressed("ui_cancel"):
		if not _drag.is_empty():
			_cancel_drag()
		else:
			close()
		get_viewport().set_input_as_handled()
	elif visible and event is InputEventKey and event.pressed and not event.echo and (event as InputEventKey).physical_keycode == KEY_R and not _drag.is_empty():
		rotate_drag()
		drag_to(get_global_mouse_position())
		get_viewport().set_input_as_handled()
	elif visible and event.is_action_pressed(DECON_ACTION):
		deconstruct_slot(_hover_i if _hover_i >= 0 else _selected_index())
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed(ACTION):
		if visible:
			close()
			get_viewport().set_input_as_handled()
		elif open():
			get_viewport().set_input_as_handled()


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		var mp := (event as InputEventMouseMotion).global_position
		if not _drag.is_empty():
			drag_to(mp)
		elif _press_i >= 0 and mp.distance_to(_press_pos) > 6.0:
			begin_drag(_press_i, _press_pos)
			_press_i = -1
			drag_to(mp)
		else:
			_set_hover(item_at(mp), mp)
		accept_event()
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		var mp := mb.global_position
		if mb.button_index == MOUSE_BUTTON_LEFT and mb.pressed:
			var i := item_at(mp)
			if i >= 0 and mb.ctrl_pressed:
				quick_move(i)
			elif i >= 0 and (mb.double_click or (i == _last_click_i and Time.get_ticks_msec() - _last_click_ms < 350)):
				_press_i = -1
				_last_click_i = -1
				use_slot(i)
			elif i >= 0:
				_press_i = i
				_press_pos = mp
				_last_click_i = i
				_last_click_ms = Time.get_ticks_msec()
				_show_detail(i)
				_style_items()
			accept_event()
		elif mb.button_index == MOUSE_BUTTON_LEFT and not mb.pressed:
			_press_i = -1
			if not _drag.is_empty():
				drag_to(mp)
				end_drag()
			accept_event()
		elif mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
			if not _drag.is_empty():
				rotate_drag()
				drag_to(mp)
			else:
				var bi := _bind_at(mp)
				if bi != null:
					_p().bind_slot(bi.bind_i, "", bi.bind_med)
					refresh()
				else:
					open_context(item_at(mp), mp)
			accept_event()


## Drawn item under a screen position (-1 = none).
func item_at(global_pos: Vector2) -> int:
	for i in range(slots.size() - 1, -1, -1):
		var v: Control = slots[i]
		if is_instance_valid(v) and v.is_visible_in_tree() and v.get_global_rect().has_point(global_pos):
			return i
	return -1


func _bind_at(global_pos: Vector2) -> SlotBox:
	for b in _bind_boxes:
		if (b as SlotBox).get_global_rect().has_point(global_pos):
			return b
	return null


func _set_hover(i: int, mp: Vector2) -> void:
	if i != _hover_i:
		_hover_i = i
		_style_items()
	if i < 0 or (_menu != null and _menu.visible):
		_tooltip.visible = false   # (no tooltip under an open context menu: the menu would cover it)
		return
	_tip_label.text = describe(i)
	_tooltip.visible = true
	_tooltip.reset_size()
	var vp := get_viewport_rect().size
	var pos := mp + Vector2(18, 18)
	var sz := _tooltip.get_combined_minimum_size()
	if pos.x + sz.x > vp.x - 4:
		pos.x = mp.x - sz.x - 12
	if pos.y + sz.y > vp.y - 4:
		pos.y = vp.y - sz.y - 4
	_tooltip.position = pos


## Hover tooltip for item i at a screen position (tests / renders).
func show_tooltip(i: int, global_pos: Vector2) -> void:
	_set_hover(i, global_pos)


func open_context(i: int, global_pos: Vector2) -> void:
	_menu.clear()
	_menu_target = i
	if i < 0 or i >= _entries.size():
		return
	var e: Dictionary = _entries[i]
	var from := str(e["src"]["from"])
	var iid := str(e["item"])
	var t := ItemDB.item_type(iid)
	if from == "loot":
		_menu.add_item("Take", 10)
	if from != "loot" and t in ["medical", "consumable"]:
		_menu.add_item("Use", 1)
	if from != "slot" and (ItemDB.equip_slot(iid) != "" or InvGrid.is_gun_key(str(e["key"]))):
		_menu.add_item("Equip", 2)
	if from == "slot":
		_menu.add_item("Unequip", 3)
	if from != "loot" and loot_container() != null:
		_menu.add_item("Put in %s" % _loot_title(), 11)
	_menu.add_item("Inspect", 5)
	if from == "grid" and int(e["count"]) > 1:
		_menu.add_item("Split stack (half)", 7)
	if from != "loot":
		if t in ["medical", "consumable"]:
			for q in 3:
				_menu.add_item("Bind to %s" % _bind_key(false, q), 20 + q)
		if t == "medical":
			for q in 3:
				_menu.add_item("Bind to %s" % _bind_key(true, q), 30 + q)
		if not ItemDB.deconstruct_yield(iid).is_empty():
			_menu.add_item("Deconstruct", 6)
	_menu.add_item("Drop", 4)
	_menu.reset_size()
	_tooltip.visible = false
	_menu.position = Vector2i(global_pos) + Vector2i(get_window().position if get_window() != null else Vector2i.ZERO)
	_menu.popup()


func _on_menu(id: int) -> void:
	var i := _menu_target
	if i < 0 or i >= _entries.size():
		return
	var e: Dictionary = _entries[i]
	match id:
		1, 2, 3, 10:
			use_slot(i)
		4:
			drop_item(i)
		5:
			_selected_key = str(e["key"])
			_show_detail(i)
			status_label.text = str(e["name"])
		6:
			deconstruct_slot(i)
		7:
			split_slot(i)
		11:
			quick_move(i)
		20, 21, 22:
			_p().bind_slot(id - 20, str(e["key"]), false)
			refresh()
		30, 31, 32:
			_p().bind_slot(id - 30, str(e["key"]), true)
			refresh()


func _process(_delta: float) -> void:
	if not visible:
		return
	if _dirty and _drag.is_empty():
		refresh()
	var p := _p()
	if _loot != null:
		if not is_instance_valid(_loot) or (p != null and p is Node3D and (_loot as Node3D).global_position.distance_to((p as Node3D).global_position) > LOOT_REACH):
			close()


# ================================================================== building the view

func _p() -> Node:
	return _player if _player != null and is_instance_valid(_player) else null


## Cell size that fits the tallest column into the viewport.
func _fit_cell() -> void:
	var vp := get_viewport_rect().size if is_inside_tree() else Vector2(1280, 720)
	var rows := 1 + 2 + 7
	var p := _p()
	if p != null:
		var st := InvGrid.live(p)
		rows = 0
		for c in InvGrid.active_containers(st):
			rows += InvGrid.grid_size(st, c).y
	rows = maxi(rows, 9)
	var by_mid := floori((vp.y - 24.0 - 28.0 - 3.0 * 32.0 - 6.0 * 6.0 - 40.0) / float(rows))
	var by_eq := floori((vp.y - 24.0 - 28.0 - 32.0 - 4.0 * 26.0 - 26.0 - 6.0 * 6.0) / 9.5)
	var by_w := floori((vp.x - 40.0 - 28.0 - 44.0) / 20.0)
	cell = clampi(mini(mini(by_mid, by_eq), by_w), CELL_MIN, CELL_MAX)


func _place_panel() -> void:
	var vp := get_viewport_rect().size if is_inside_tree() else Vector2(1280, 720)
	_panel.reset_size()
	var sz := _panel.get_combined_minimum_size()
	_panel.size = sz
	_panel.position = ((vp - sz) * 0.5).floor()


func _clear(n: Node) -> void:
	for c in n.get_children():
		n.remove_child(c)
		c.queue_free()


func _header(parent: Control, title: String, right: String, width: float) -> void:
	var bar := PanelContainer.new()
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar.add_theme_stylebox_override("panel", _box(COL_HEAD, COL_HEAD.lightened(0.15), 1, 2, 6, 1))
	bar.custom_minimum_size = Vector2(width, 0)
	parent.add_child(bar)
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar.add_child(row)
	var l := _label(title, FONT_HEAD, COL_HEAD_TEXT)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	l.clip_text = true
	row.add_child(l)
	if right != "":
		row.add_child(_label(right, FONT_HEAD, COL_DIM))


func _rebuild_equipment(p: Node) -> void:
	_clear(_equip_col)
	_slot_boxes.clear()
	slots.clear()
	var w := float(cell * 6 + 6)
	_header(_equip_col, "EQUIPMENT", "", w)
	var eq: Dictionary = p.equipment if p != null else {}
	var gw := int((cell * 6 + 6 - 6) / 2.0)
	for pair in [["helmet", "armor"], ["rig", "backpack"]]:
		var row := HBoxContainer.new()
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_theme_constant_override("separation", 6)
		_equip_col.add_child(row)
		for s in pair:
			row.add_child(_slot_box(str(s), Vector2(gw, cell * 2 + 26), eq))
	for s in ["primary", "sling"]:
		_equip_col.add_child(_slot_box(s, Vector2(w, cell * 2 + 26), eq))
	var row2 := HBoxContainer.new()
	row2.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row2.add_theme_constant_override("separation", 6)
	_equip_col.add_child(row2)
	for s in ["holster", "melee"]:
		row2.add_child(_slot_box(s, Vector2(gw, int(cell * 1.5) + 26), eq))


func _slot_box(s: String, sz: Vector2, eq: Dictionary) -> SlotBox:
	var b := SlotBox.new()
	b.slot = s
	b.custom_minimum_size = sz
	b.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_theme_stylebox_override("panel", _box(Color(0.075, 0.08, 0.075, 1.0), COL_EDGE.darkened(0.15), 1, 2, 0))
	_slot_boxes[s] = b
	var cap := _label(str(SLOT_LABELS.get(s, s.to_upper())), FONT_CELL + 1, COL_DIM)
	cap.position = Vector2(6, 2)
	b.add_child(cap)
	var key_hint := {"primary": "1", "sling": "2", "holster": "3", "melee": "4"}
	if key_hint.has(s):
		var kl := _label(str(key_hint[s]), FONT_CELL + 1, COL_KEY)
		kl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		kl.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
		kl.offset_left = -24
		kl.offset_right = -6
		kl.offset_top = 2
		b.add_child(kl)
	var area := Rect2(Vector2(4, 24), sz - Vector2(8, 28))
	var st: Dictionary = eq.get(s, {})
	if st.is_empty():
		var sil := TextureRect.new()
		sil.texture = ItemIcons.slot_silhouette(s)
		sil.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		sil.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		sil.modulate = Color(1, 1, 1, 0.1)
		sil.mouse_filter = Control.MOUSE_FILTER_IGNORE
		sil.position = area.position + Vector2(area.size.x * 0.2, area.size.y * 0.1)
		sil.size = area.size * Vector2(0.6, 0.8)
		b.add_child(sil)
		return b
	var key := InvGrid.key_of(str(st.get("id", "")))
	var state := st.duplicate(true)
	state.erase("id")
	var e := {
		"key": key, "item": InvGrid.item_id(key), "name": ItemDB.item_name(InvGrid.item_id(key)), "count": 1,
		"src": {"from": "slot", "slot": s}, "c": "slot:" + s, "x": 0, "y": 0, "rot": false, "state": state,
		"tag": "IN HAND" if _in_hand(s) else "",
	}
	var fp: Vector2i = ItemDB.footprint(str(e["item"]))
	e["w"] = fp.x
	e["h"] = fp.y
	var v := _item_view(e, area.size, false)
	v.position = area.position
	b.add_child(v)
	_add_entry(e, v)
	return b


func _in_hand(s: String) -> bool:
	var p := _p()
	if p == null or not p.has_method("hotbar_active"):
		return false
	var a: int = int(p.hotbar_active())
	return a > 0 and a == ["primary", "sling", "holster", "melee"].find(s) + 1


func _rebuild_containers(p: Node) -> void:
	_clear(_mid_col)
	_grids.erase("pockets")
	_grids.erase("rig")
	_grids.erase("backpack")
	if p == null:
		return
	var st := InvGrid.live(p)
	for c in InvGrid.CONTAINERS:
		var sz := InvGrid.grid_size(st, c)
		var w := float(maxi(sz.x, 6) * cell + 1)
		if sz == Vector2i.ZERO:
			var nm := "NO RIG" if c == "rig" else "NO BACKPACK"
			_header(_mid_col, nm, "", w)
			var hint := _label("Equip one to carry more.", FONT_BODY, COL_DIM)
			_mid_col.add_child(hint)
			continue
		var used := 0
		for e in (st["grids"].get(c, []) as Array):
			used += InvGrid.footprint(str(e["key"]), bool(e["rot"])).x * InvGrid.footprint(str(e["key"]), bool(e["rot"])).y
		var title := str(CONTAINER_TITLES[c])
		if c != "pockets":
			title += "  " + ItemDB.item_name(str(st["equipment"][c]["id"]))
		_header(_mid_col, title, "%d/%d" % [used, sz.x * sz.y], w)
		var g := GridView.new()
		g.setup(sz.x, sz.y, cell)
		_mid_col.add_child(g)
		_grids[c] = g
		var es: Array = st["grids"].get(c, [])
		for i in es.size():
			var en: Dictionary = es[i]
			var key := str(en["key"])
			var fp := InvGrid.footprint(key, bool(en["rot"]))
			var e := {
				"key": key, "item": InvGrid.item_id(key), "name": ItemDB.item_name(InvGrid.item_id(key)), "count": int(en["count"]),
				"src": {"from": "grid", "c": c, "i": i}, "c": c, "x": int(en["x"]), "y": int(en["y"]), "w": fp.x, "h": fp.y,
				"rot": bool(en["rot"]), "state": (en["state"] as Dictionary).duplicate(true), "tag": "",
			}
			var v := _item_view(e, Vector2(fp * cell), bool(en["rot"]))
			v.position = Vector2(int(en["x"]) * cell, int(en["y"]) * cell)
			g.add_child(v)
			_add_entry(e, v)
	var over: Dictionary = p.gear_overflow
	if not over.is_empty():
		var parts: Array = []
		for k in over:
			parts.append("%s x%d" % [ItemDB.item_name(InvGrid.item_id(str(k))), int(over[k])])
		var ul := _label("UNSORTED (no room): " + ", ".join(parts), FONT_BODY, Color(1.0, 0.5, 0.4))
		ul.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		ul.custom_minimum_size = Vector2(cell * 6, 0)
		_mid_col.add_child(ul)


func _rebuild_right(p: Node) -> void:
	_clear(_right_top)
	_grids.erase("loot")
	detail_label = null
	var w := maxf(float(cell * 7), 360.0)
	var ln := loot_container()
	if ln != null:
		var gsz: Vector2i = ln.grid_size() if ln.has_method("grid_size") else Vector2i(6, 6)
		var pack: Dictionary = InvGrid.pack_loot(ln.contents, gsz)
		var rows := maxi(gsz.y, int(pack["rows"]))
		w = float(maxi(gsz.x, 6) * cell + 1)
		var used := 0
		for it in (pack["items"] as Array):
			used += int(it["w"]) * int(it["h"])
		_header(_right_top, _loot_title().to_upper(), "%d/%d" % [used, gsz.x * rows], w)
		var g := GridView.new()
		g.setup(gsz.x, rows, cell)
		_right_top.add_child(g)
		_grids["loot"] = g
		for it in (pack["items"] as Array):
			var d: Dictionary = ln.contents[int(it["i"])]
			var key := InvGrid.key_of(str(d["id"]))
			var state := d.duplicate(true)
			state.erase("id")
			state.erase("count")
			var e := {
				"key": key, "item": InvGrid.item_id(key), "name": ItemDB.item_name(InvGrid.item_id(key)), "count": int(d.get("count", 1)),
				"src": {"from": "loot", "node": ln, "i": int(it["i"])}, "c": "loot", "x": int(it["x"]), "y": int(it["y"]),
				"w": int(it["w"]), "h": int(it["h"]), "rot": bool(it["rot"]), "state": state, "tag": "",
			}
			var v := _item_view(e, Vector2(int(it["w"]) * cell, int(it["h"]) * cell), bool(it["rot"]))
			v.position = Vector2(int(it["x"]) * cell, int(it["y"]) * cell)
			g.add_child(v)
			_add_entry(e, v)
		var tip := _label("Drag items across or Ctrl+click.", FONT_BODY, COL_DIM)
		tip.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		tip.custom_minimum_size = Vector2(w, 0)
		_right_top.add_child(tip)
		return
	_header(_right_top, "INSPECT", "", w)
	var box := PanelContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_theme_stylebox_override("panel", _box(Color(0.07, 0.075, 0.07, 1.0), COL_EDGE.darkened(0.2), 1, 2, 10))
	box.custom_minimum_size = Vector2(w, cell * 4)
	_right_top.add_child(box)
	var vb := VBoxContainer.new()
	vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(vb)
	var sel := _selected_index()
	if sel >= 0:
		var pic := TextureRect.new()
		pic.texture = ItemIcons.icon(str(_entries[sel]["item"]))
		pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		pic.custom_minimum_size = Vector2(w - 24, cell * 2)
		pic.mouse_filter = Control.MOUSE_FILTER_IGNORE
		vb.add_child(pic)
	detail_label = _label("", FONT_BODY, Color(0.88, 0.86, 0.78))
	detail_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	detail_label.custom_minimum_size = Vector2(w - 24, 0)
	vb.add_child(detail_label)
	_show_detail(sel)
	var help := _label("Drag: move (R rotates)  Drop outside: ground\nDouble-click: use / equip  Right-click: menu", 18, COL_DIM)
	help.add_to_group("inv_cell_text")
	help.custom_minimum_size = Vector2(w, 0)
	_right_top.add_child(help)


func _loot_title() -> String:
	var ln := loot_container()
	if ln == null:
		return "Container"
	return str(ln.display_name()) if ln.has_method("display_name") else "Container"


func _rebuild_binds(p: Node) -> void:
	_clear(_bind_row)
	_bind_boxes.clear()
	if p == null:
		return
	for med in [false, true]:
		var row := HBoxContainer.new()
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_theme_constant_override("separation", 4)
		_bind_row.add_child(row)
		var lab := _label("MEDS" if med else "QUICK", FONT_BODY, Color(1.0, 0.55, 0.5) if med else COL_DIM)
		lab.custom_minimum_size = Vector2(76, 0)
		row.add_child(lab)
		for q in 3:
			row.add_child(_bind_box(p, med, q))
		var note := _label("keys 8 9 0" if med else "keys 5 6 7  (rig / pockets)", 18, COL_DIM)
		note.add_to_group("inv_cell_text")
		row.add_child(note)


func _bind_key(med: bool, q: int) -> String:
	return (["8", "9", "0"][q]) if med else str(5 + q)


func _bind_box(p: Node, med: bool, q: int) -> SlotBox:
	var b := SlotBox.new()
	b.bind_med = med
	b.bind_i = q
	b.custom_minimum_size = Vector2(cell, cell)
	b.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_theme_stylebox_override("panel", _box(Color(0.075, 0.08, 0.075, 1.0), (Color(0.6, 0.25, 0.22) if med else COL_EDGE), 1, 2, 0))
	var key := str((p.med_slots if med else p.quick_slots)[q])
	if key != "":
		var pic := TextureRect.new()
		pic.texture = ItemIcons.icon(key)
		pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		pic.mouse_filter = Control.MOUSE_FILTER_IGNORE
		pic.position = Vector2(4, 4)
		pic.size = b.custom_minimum_size - Vector2(8, 8)
		b.add_child(pic)
		var tool := ItemDB.item_type(ItemDB.canonical(key)) == "melee"   # a hand tool on the belt: no count
		var cnt := _label("" if tool else "x%d" % int(p.count_in(key)), FONT_COUNT, Color.WHITE)
		cnt.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		cnt.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT)
		cnt.grow_horizontal = Control.GROW_DIRECTION_BEGIN
		cnt.grow_vertical = Control.GROW_DIRECTION_BEGIN
		cnt.offset_right = -3
		cnt.offset_bottom = 0
		b.add_child(cnt)
	var kl := _label(_bind_key(med, q), FONT_COUNT, COL_KEY if not med else Color(1.0, 0.55, 0.5))
	kl.position = Vector2(4, 0)
	b.add_child(kl)
	_bind_boxes.append(b)
	return b


func _item_view(e: Dictionary, sz: Vector2, rot: bool) -> ItemView:
	var v := ItemView.new()
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.size = sz
	v.custom_minimum_size = sz
	v.clip_contents = true
	var cat := ItemIcons.category_of(str(e["item"]))
	v.tint = CAT_TINT.get(ItemDB.item_type(str(e["item"])), CAT_TINT.get(cat, Color(0.15, 0.15, 0.15)))
	var st: Dictionary = e.get("state", {})
	if st.has("durability"):
		v.dur = float(st["durability"]) / maxf(float(st.get("max_durability", st["durability"])), 0.001)
	var pic := TextureRect.new()
	pic.texture = ItemIcons.icon(str(e["item"]))
	pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	pic.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var pad := 3.0
	if rot:
		pic.size = Vector2(sz.y - 2 * pad, sz.x - 2 * pad)
		pic.rotation = PI * 0.5
		pic.position = Vector2(sz.x - pad, pad)
	else:
		pic.position = Vector2(pad, pad)
		pic.size = sz - Vector2(2 * pad, 2 * pad)
	v.add_child(pic)
	var nm := str(e["name"]) if str(e["c"]).begins_with("slot:") else _short_name(str(e["item"]), str(e["name"]), sz.x)
	var nl := _label(nm, FONT_CELL, Color(0.9, 0.88, 0.8))
	nl.add_to_group("inv_cell_text")
	nl.position = Vector2(4, 1)
	nl.size = Vector2(sz.x - 6, FONT_CELL + 4)
	nl.clip_text = true
	v.add_child(nl)
	var txt := ""
	if int(e["count"]) > 1:
		txt = str(int(e["count"]))
	elif str(e["tag"]) != "":
		txt = str(e["tag"])
	if txt != "":
		var cl := _label(txt, FONT_COUNT, Color.WHITE if str(e["tag"]) == "" else COL_KEY)
		cl.add_to_group("inv_cell_text")
		cl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		cl.size = Vector2(sz.x - 6, FONT_COUNT + 4)
		cl.position = Vector2(2, sz.y - FONT_COUNT - 7 - (4 if v.dur >= 0.0 else 0))
		v.add_child(cl)
	return v


## Tarkov-style short caption that fits the cell width: the item's "short" name (ItemDB def or SHORT), else the
## first word(s) of its name.
static func _short_name(iid: String, nm: String, width: float) -> String:
	var sh := str(ItemDB.get_item(iid).get("short", SHORT.get(iid, "")))
	if sh != "":
		nm = sh
	var max_chars := maxi(3, int(width / 8.0))
	if nm.length() <= max_chars:
		return nm
	var words := nm.split(" ")
	var out := ""
	for w in words:
		if (out + " " + w).strip_edges().length() > max_chars:
			break
		out = (out + " " + w).strip_edges()
	if out == "":
		out = nm.substr(0, max_chars)
	return out


func _add_entry(e: Dictionary, v: ItemView) -> void:
	_entries.append(e)
	slots.append(v)
	v.selected = _is_selected(e)


func _style_items() -> void:
	for i in slots.size():
		var v: ItemView = slots[i]
		if not is_instance_valid(v):
			continue
		v.hover = i == _hover_i
		v.selected = _is_selected(_entries[i])
		v.queue_redraw()


func _is_selected(e: Dictionary) -> bool:
	return _selected_key != "" and str(e["key"]) == _selected_key and (_selected_c == "" or str(e["c"]) == _selected_c)


func _selected_index() -> int:
	if _selected_key == "":
		return -1
	for i in _entries.size():
		if _is_selected(_entries[i]):
			return i
	for i in _entries.size():
		if str(_entries[i]["key"]) == _selected_key:
			return i
	return -1


func _update_space(p: Node) -> void:
	if space_label == null:
		return
	if p == null:
		space_label.text = ""
		return
	var st := InvGrid.live(p)
	var used := 0
	var total := 0
	for c in InvGrid.active_containers(st):
		var sz := InvGrid.grid_size(st, c)
		total += sz.x * sz.y
		for e in (st["grids"].get(c, []) as Array):
			var fp := InvGrid.footprint(str(e["key"]), bool(e["rot"]))
			used += fp.x * fp.y
	var kg := 0.0
	for k in (p.inventory as Dictionary):
		kg += float(ItemDB.get_item(InvGrid.item_id(str(k))).get("weight", 0.0)) * int(p.inventory[k])
	for s in (p.equipment as Dictionary):
		kg += float(ItemDB.get_item(str((p.equipment[s] as Dictionary).get("id", ""))).get("weight", 0.0))
	space_label.text = "Space %d / %d cells     Weight %.1f kg" % [used, total, kg]


func _link(p, on: bool) -> void:   # untyped: a player freed by leaving a game must not raise here
	if p == null or not is_instance_valid(p):
		return
	var sources: Array = [[p, "inventory_changed"], [p, "equipment_changed"], [p, "hotbar_changed"]]
	var wc = p.get("weapons")
	if wc != null:
		sources.append([wc, "weapon_changed"])
	for s in sources:
		var o: Object = s[0]
		var sig: String = s[1]
		if not o.has_signal(sig):
			continue
		var c := Callable(self, "_on_inventory_changed")
		if on and not o.is_connected(sig, c):
			o.connect(sig, c)
		elif not on and o.is_connected(sig, c):
			o.disconnect(sig, c)


func _on_inventory_changed(_a = null) -> void:
	if visible:
		if _drag.is_empty():
			refresh()
		else:
			_dirty = true


## True while the game should not open an overlay (menu, pause, loot panel, not in a game).
func _blocked(closing: bool = false) -> bool:
	if standalone:
		return false
	var net := get_node_or_null("/root/Net")
	if not closing and (net == null or not bool(net.active)):
		return true
	var hud := get_node_or_null("/root/Hud")
	return hud != null and (bool(hud.is_paused()) or bool(hud.is_loot_open()))


func _label(t: String, fs: int, col: Color) -> Label:
	var l := Label.new()
	l.text = t
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_font_size_override("font_size", fs)
	l.add_theme_color_override("font_color", col)
	l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
	l.add_theme_constant_override("outline_size", 3)
	return l


func _button(t: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = t
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_size_override("font_size", FONT_BODY)
	b.add_theme_stylebox_override("normal", _box(COL_HEAD, COL_EDGE, 1, 2, 8))
	b.add_theme_stylebox_override("hover", _box(COL_HEAD.lightened(0.12), COL_KEY.darkened(0.2), 1, 2, 8))
	b.add_theme_stylebox_override("pressed", _box(COL_HEAD.lightened(0.2), COL_KEY, 1, 2, 8))
	b.add_theme_stylebox_override("disabled", _box(COL_HEAD.darkened(0.3), COL_EDGE.darkened(0.3), 1, 2, 8))
	b.pressed.connect(cb)
	return b


static func _box(bg: Color, border: Color, bw: int, radius: int, margin: int = 6, vmargin: int = -1) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(bw)
	sb.set_corner_radius_all(radius)
	sb.content_margin_left = margin
	sb.content_margin_right = margin
	sb.content_margin_top = margin if vmargin < 0 else vmargin
	sb.content_margin_bottom = margin if vmargin < 0 else vmargin
	return sb

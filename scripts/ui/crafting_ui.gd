extends Control
## Crafting overlay. Opened by Building at a workbench (E) or anywhere as FIELD CRAFTING (T): field recipes
## (bandages, medkits) work anywhere, bench recipes need the bench and are shown locked out in the field.
## Each recipe row lists every ingredient as have / need (green when you carry enough, red when short), says where
## the missing ones turn up, and offers Craft, x5 and Max. Pressing a button only sends a request: the host takes the
## items and hands the result over (Building.request_craft). E, T or Esc closes it. Closing hands the mouse back.

signal opened
signal closed

const Recipes := preload("res://scripts/world/recipes.gd")
const ItemDB := preload("res://scripts/world/item_db.gd")
const ItemIcons := preload("res://scripts/ui/item_icons.gd")

const GROUP_OPEN := "ui_open"      ## Hud.is_ui_open() is true while any member is in this group
const GROUP_ALL := "overlay_ui"    ## get_tree().call_group("overlay_ui", "close", false)
const FONT_TITLE := 40
const FONT_BODY := 22
const FONT_SMALL := 17
const OK_COL := Color(0.75, 0.95, 0.6)
const BAD_COL := Color(0.95, 0.45, 0.4)
const KEY_COL := Color(0.95, 0.8, 0.35)
const DIM_COL := Color(0.6, 0.6, 0.56)
const BATCH := 5

## Tests set this to drive the overlay without the Net/Hud autoloads.
var standalone := false
## Tests may point this at a Building instance that is not an autoload.
var building: Node = null
## true = opened at a workbench; false = field crafting (bench recipes locked).
var at_bench := true
var rows: Array = []          ## [{id, button, batch_button, max_button, name_label, cost_label}]

var _title: Label
var _scroll: ScrollContainer
var _list: VBoxContainer
var _stock_label: Label
var _status_label: Label
var _prev_mouse := Input.MOUSE_MODE_CAPTURED
var _connected := false


func _ready() -> void:
	add_to_group(GROUP_ALL)
	add_to_group("esc_closes")   # Hud: Esc closes this window instead of opening the pause menu
	visible = false
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.65)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(dim)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(center)
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", _box(Color(0.06, 0.07, 0.06, 0.97), Color(0.4, 0.38, 0.3), 2, 12))
	center.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	panel.add_child(box)
	_title = Label.new()
	_title.text = "WORKBENCH"
	_title.add_theme_font_size_override("font_size", FONT_TITLE)
	_title.add_theme_color_override("font_color", KEY_COL)
	box.add_child(_title)
	_stock_label = Label.new()
	_stock_label.add_theme_font_size_override("font_size", FONT_SMALL)
	_stock_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_stock_label.custom_minimum_size = Vector2(1060, 0)
	box.add_child(_stock_label)
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(1080, 560)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(scroll)
	_scroll = scroll
	_list = VBoxContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override("separation", 6)
	scroll.add_child(_list)
	_status_label = Label.new()
	_status_label.add_theme_font_size_override("font_size", FONT_SMALL)
	box.add_child(_status_label)
	var hint := Label.new()
	hint.text = "E / T / Esc: close      Workbench recipes need a bench; bandages and medkits can be made anywhere (T)."
	hint.add_theme_font_size_override("font_size", FONT_SMALL)
	hint.add_theme_color_override("font_color", DIM_COL)
	box.add_child(hint)


## bench = opened at a workbench (false: field crafting from the inventory).
func open(bench: bool = true) -> bool:
	if visible:
		return false
	at_bench = bench
	_connect()
	_prev_mouse = Input.mouse_mode
	visible = true
	add_to_group(GROUP_OPEN)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_status_label.text = ""
	# the list takes what the screen has left after the title, stock line, status and hint (fits 720p)
	var vh := get_viewport_rect().size.y
	_scroll.custom_minimum_size = Vector2(minf(1080.0, get_viewport_rect().size.x - 80.0), clampf(vh - 250.0, 240.0, 640.0))
	refresh()
	opened.emit()
	return true


## recapture: give the mouse back to the player (not wanted when something else takes over the mouse).
func close(recapture: bool = true) -> void:
	if not visible:
		return
	visible = false
	remove_from_group(GROUP_OPEN)
	if recapture:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	closed.emit()


func refresh() -> void:
	var b := _building()
	var stock: Dictionary = b.local_stock if b != null else {}
	_title.text = "WORKBENCH" if at_bench else "FIELD CRAFTING"
	var have: PackedStringArray = []
	for m in Recipes.MATERIALS:
		if int(stock.get(m, 0)) > 0:
			have.append("%s %d" % [ItemDB.item_name(m), int(stock.get(m, 0))])
	_stock_label.text = "Carrying: " + ("  |  ".join(have) if not have.is_empty() else "no crafting materials")
	for c in _list.get_children():
		_list.remove_child(c)
		c.queue_free()
	rows.clear()
	# in the field the recipes you can make here come first; the bench ones follow, locked
	var order: Array = Recipes.all()
	if not at_bench:
		order = Recipes.all().filter(func(r): return not bool(r.get("bench", true))) \
			+ Recipes.all().filter(func(r): return bool(r.get("bench", true)))
	var section := ""
	for r in order:
		var cat: String = r["category"]
		if not at_bench and bool(r.get("bench", true)):
			cat = "WORKBENCH ONLY - " + cat
		if cat != section:
			section = cat
			_list.add_child(_header(cat))
		_list.add_child(_make_row(r, b, stock))


func _make_row(r: Dictionary, b: Node, stock: Dictionary) -> Control:
	var owned := _owned(r)
	var locked := bool(r.get("bench", true)) and not at_bench
	var n_can: int = Recipes.max_crafts(r, stock) if b != null and not b.get("take_hook").is_valid() else (1 if b != null else 0)
	var affordable: bool = b != null and bool(b.can_afford_cost(r["cost"]))
	var useless := String(r["kind"]) == "repair" and not _armor_damaged()
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	var icon := TextureRect.new()
	icon.custom_minimum_size = Vector2(56, 56)
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	var out_id := Recipes.output_item(r)
	if out_id != "":
		icon.texture = ItemIcons.icon(out_id)
	row.add_child(icon)
	var info := VBoxContainer.new()
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info.add_theme_constant_override("separation", 2)
	row.add_child(info)
	var name_label := Label.new()
	name_label.text = String(r["name"]) + ("" if bool(r.get("bench", true)) else "   [field]")
	name_label.add_theme_font_size_override("font_size", FONT_BODY)
	name_label.add_theme_color_override("font_color", DIM_COL if locked else Color.WHITE)
	info.add_child(name_label)
	# ingredients: have / need per item
	var need := RichTextLabel.new()
	need.bbcode_enabled = true
	need.fit_content = true
	need.scroll_active = false
	need.custom_minimum_size = Vector2(700, 0)
	need.add_theme_font_size_override("normal_font_size", FONT_SMALL)
	var parts: PackedStringArray = []
	var missing: Array = []
	var cost: Dictionary = r["cost"]
	for item in cost:
		var h := int(stock.get(item, 0))
		var want := int(cost[item])
		var col := OK_COL if h >= want else BAD_COL
		parts.append("[color=#%s]%d %s (have %d)[/color]" % [col.to_html(false), want, ItemDB.item_name(str(item)), h])
		if h < want:
			missing.append(str(item))
	need.text = "Needs: " + "   ".join(parts)
	info.add_child(need)
	var cost_label := Label.new()
	var desc := String(r["desc"])
	if not missing.is_empty() and Recipes.FOUND_IN.has(missing[0]):
		desc += "   Find %s: %s." % [ItemDB.item_name(missing[0]), Recipes.FOUND_IN[missing[0]]]
	if locked:
		desc = "Workbench only.   " + desc
	cost_label.text = desc
	cost_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	cost_label.custom_minimum_size = Vector2(700, 0)
	cost_label.add_theme_font_size_override("font_size", FONT_SMALL)
	cost_label.add_theme_color_override("font_color", OK_COL if affordable and not locked else DIM_COL)
	info.add_child(cost_label)
	var btn := _btn(190)
	btn.text = "Owned" if owned else ("Workbench" if locked else ("Nothing to fix" if useless else ("Craft" if affordable else "Need materials")))
	btn.disabled = owned or locked or useless or not affordable
	btn.pressed.connect(_on_craft.bind(String(r["id"]), 1))
	row.add_child(btn)
	var batch := _btn(80)
	batch.text = "x%d" % BATCH
	var stackable: bool = String(r["kind"]) in ["ammo", "material", "medical"]
	batch.visible = stackable
	batch.disabled = btn.disabled or n_can < BATCH
	batch.pressed.connect(_on_craft.bind(String(r["id"]), BATCH))
	row.add_child(batch)
	var mx := _btn(90)
	mx.text = "Max %d" % n_can if n_can > 1 else "Max"
	mx.visible = stackable
	mx.disabled = btn.disabled or n_can < 2
	mx.pressed.connect(_on_craft.bind(String(r["id"]), -1))
	row.add_child(mx)
	rows.append({"id": String(r["id"]), "button": btn, "batch_button": batch, "max_button": mx, "name_label": name_label, "cost_label": cost_label})
	return row


func _btn(w: int) -> Button:
	var btn := Button.new()
	btn.custom_minimum_size = Vector2(w, 52)
	btn.add_theme_font_size_override("font_size", FONT_BODY)
	return btn


func _header(text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", FONT_BODY)
	l.add_theme_color_override("font_color", KEY_COL)
	return l


func _local_player() -> Node:
	var net := get_node_or_null("/root/Net")
	var pl: Node = net.get_local_player() if net != null else null
	return pl if pl != null and is_instance_valid(pl) else null


## A gun the player already holds would only convert into a magazine, so it is not offered twice.
func _owned(r: Dictionary) -> bool:
	if r["kind"] != "weapon":
		return false
	var pl := _local_player()
	return pl != null and pl.has_method("count_item") and int(pl.count_item(String(r["give"]))) > 0


func _armor_damaged() -> bool:
	var pl := _local_player()
	var b := _building()
	return pl != null and b != null and b.has_method("armor_needs_repair") and bool(b.armor_needs_repair(pl))


## times -1 = as many as the materials pay for (capped by Building.MAX_BATCH).
func _on_craft(recipe_id: String, times: int) -> void:
	var b := _building()
	if b == null:
		return
	if times < 0:
		times = maxi(1, Recipes.max_crafts(Recipes.get_recipe(recipe_id), b.local_stock))
	_status_label.text = "Crafting..."
	if times > 1:
		b.request_craft(recipe_id, times)
	else:
		b.request_craft(recipe_id)


func _on_crafted(recipe_id: String) -> void:
	var r := Recipes.get_recipe(recipe_id)
	_status_label.text = "Crafted: " + String(r.get("name", recipe_id))
	if visible:
		refresh()


func _on_rejected(reason: String) -> void:
	if visible:
		_status_label.text = reason


func _building() -> Node:
	if building != null and is_instance_valid(building):
		return building
	return get_node_or_null("/root/Building")


func _connect() -> void:
	var b := _building()
	if _connected or b == null:
		return
	_connected = true
	b.stock_changed.connect(func(_s: Dictionary): if visible: refresh())
	b.crafted.connect(_on_crafted)
	b.build_rejected.connect(_on_rejected)


func _input(event: InputEvent) -> void:
	if not visible:
		return
	var leave := event.is_action_pressed("ui_cancel")
	if event is InputEventKey:
		var ke := event as InputEventKey
		leave = leave or (ke.pressed and not ke.echo and (ke.physical_keycode == KEY_E or ke.physical_keycode == KEY_T))
	if leave:
		close()
		get_viewport().set_input_as_handled()


static func _box(bg: Color, border: Color, bw: int, radius: int) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(bw)
	sb.set_corner_radius_all(radius)
	sb.content_margin_left = 14
	sb.content_margin_right = 14
	sb.content_margin_top = 10
	sb.content_margin_bottom = 10
	return sb

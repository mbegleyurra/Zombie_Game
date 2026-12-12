extends Control
## Character screen (owner: "when you're starting the game you choose between one of three characters"). Shown by
## the main menu after Play Solo / Host Game / Join Game, before the game loads (late joiners pick here too). Three
## cards (scripts/player/characters.gd): name, role, short description, the starting kit with item pictures and the
## start area. Mouse: click a card. Keyboard: Left / Right / Tab move between cards, Enter / Space picks, 1 / 2 / 3
## pick directly, Esc goes back.
## Signals: picked(id) once a card is chosen, cancelled on Back / Esc. Public for tests: cards {id: Button}, back_btn.

signal picked(id: String)
signal cancelled

const Characters := preload("res://scripts/player/characters.gd")
const ItemIcons := preload("res://scripts/ui/item_icons.gd")
const PauseMenu := preload("res://scripts/ui/pause_menu.gd")
const CARD_SIZE := Vector2(372, 500)

var cards := {}
var back_btn: Button
var title_label: Label


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	var bg := ColorRect.new()
	bg.color = Color(0.05, 0.06, 0.05, 1.0)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(center)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 14)
	center.add_child(box)
	title_label = Label.new()
	title_label.text = "CHOOSE YOUR SURVIVOR"
	title_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title_label.add_theme_font_size_override("font_size", 40)
	box.add_child(title_label)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 18)
	box.add_child(row)
	for i in Characters.IDS.size():
		var id: String = Characters.IDS[i]
		var card := _card(id, i + 1)
		row.add_child(card)
		cards[id] = card
	back_btn = Button.new()
	back_btn.text = "Back"
	PauseMenu.style_button(back_btn)
	back_btn.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	back_btn.pressed.connect(func() -> void: cancelled.emit())
	box.add_child(back_btn)
	# focus ring: left / right between the cards, down to Back
	var ids: Array = Characters.IDS
	for i in ids.size():
		var c: Button = cards[ids[i]]
		c.focus_neighbor_left = c.get_path_to(cards[ids[(i + ids.size() - 1) % ids.size()]])
		c.focus_neighbor_right = c.get_path_to(cards[ids[(i + 1) % ids.size()]])
		c.focus_neighbor_bottom = c.get_path_to(back_btn)
	back_btn.focus_neighbor_top = back_btn.get_path_to(cards[Characters.DEFAULT])


## Focus the default card (keyboard users can pick at once).
func focus_default() -> void:
	(cards[Characters.DEFAULT] as Button).grab_focus()


func _unhandled_input(event: InputEvent) -> void:
	if not is_visible_in_tree():
		return
	if event.is_action_pressed("ui_cancel"):
		get_viewport().set_input_as_handled()
		cancelled.emit()
	elif event is InputEventKey and event.pressed and not event.echo:
		var k: int = (event as InputEventKey).physical_keycode
		var n := {KEY_1: 0, KEY_2: 1, KEY_3: 2, KEY_KP_1: 0, KEY_KP_2: 1, KEY_KP_3: 2}.get(k, -1) as int
		if n >= 0:
			get_viewport().set_input_as_handled()   # first: picking starts the game and frees this screen
			picked.emit(Characters.IDS[n])


func _label(text: String, size: int, col: Color = Color(1, 1, 1)) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", col)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


func _card(id: String, key: int) -> Button:
	var d := Characters.get_data(id)
	var b := Button.new()
	b.name = "Card_" + id
	b.custom_minimum_size = CARD_SIZE
	b.focus_mode = Control.FOCUS_ALL
	var col: Color = d["color"]
	for st in ["normal", "hover", "pressed", "focus"]:
		var sb := StyleBoxFlat.new()
		sb.bg_color = col.darkened(0.55) if st == "normal" else col.darkened(0.3)
		sb.set_corner_radius_all(10)
		sb.set_border_width_all(4 if st in ["focus", "hover"] else 2)
		sb.border_color = Color(1.0, 0.85, 0.4) if st in ["focus", "hover"] else col.lightened(0.2)
		b.add_theme_stylebox_override(st, sb)
	b.pressed.connect(func() -> void: picked.emit(id))
	var m := MarginContainer.new()
	m.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right", "top", "bottom"]:
		m.add_theme_constant_override("margin_" + side, 16)
	m.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(m)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 6)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	m.add_child(v)
	v.add_child(_label("%d  %s" % [key, str(d["name"])], 32))
	v.add_child(_label(str(d["role"]).to_upper(), 20, Color(1.0, 0.85, 0.45)))
	v.add_child(_label(str(d["desc"]), 20, Color(0.85, 0.85, 0.82)))
	var icons := HBoxContainer.new()
	icons.add_theme_constant_override("separation", 6)
	icons.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for g in (d["guns"] as Array):
		icons.add_child(_icon("weapon_" + str(g[0]), Vector2(116, 58)))
	icons.add_child(_icon("pocket_knife", Vector2(58, 58)))
	v.add_child(icons)
	v.add_child(_label("Starts with:", 20, Color(1.0, 0.85, 0.45)))
	v.add_child(_label(", ".join(Characters.kit_lines(id)), 20))
	v.add_child(_label("Start: " + str(d["area"]), 20, Color(0.75, 0.9, 0.75)))
	return b


func _icon(item: String, size: Vector2) -> TextureRect:
	var t := TextureRect.new()
	t.texture = ItemIcons.icon(item)
	t.custom_minimum_size = size
	t.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	t.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	t.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return t

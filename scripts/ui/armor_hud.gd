extends VBoxContainer
## Slim worn-armour rows under the HUD vitals (HELMET / ARMOR durability), hidden while nothing is worn. Polls the
## local player's equipment through ArmorSystem.hud_rows (contract get_equipped or the fallback meta).

const ArmorSystem = preload("res://scripts/items/armor_system.gd")
const COL_OK := Color(0.62, 0.7, 0.78)
const COL_LOW := Color(0.95, 0.6, 0.2)
const COL_BROKEN := Color(0.75, 0.2, 0.18)
const FONT := 16

var player: Node = null   ## tests may set this; otherwise Net.get_local_player()
var _rows: Dictionary = {}   ## slot -> {row, bar, val}


func _ready() -> void:
	name = "ArmorHud"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_theme_constant_override("separation", 2)
	for slot in ArmorSystem.SLOTS:
		_rows[slot] = _make_row("HELMET" if slot == "helmet" else "ARMOR")
	visible = false


func _make_row(caption: String) -> Dictionary:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var l := Label.new()
	l.text = caption
	l.custom_minimum_size = Vector2(100, 0)
	l.add_theme_font_size_override("font_size", FONT)
	l.add_theme_color_override("font_color", Color(0.82, 0.85, 0.88))
	l.add_theme_color_override("font_outline_color", Color.BLACK)
	l.add_theme_constant_override("outline_size", 3)
	row.add_child(l)
	var bar := ProgressBar.new()
	bar.custom_minimum_size = Vector2(200, 10)
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bar.show_percentage = false
	bar.max_value = 1.0
	bar.step = 0.0
	var fill := StyleBoxFlat.new()
	fill.bg_color = COL_OK
	bar.add_theme_stylebox_override("fill", fill)
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.15, 0.15, 0.15, 0.8)
	bar.add_theme_stylebox_override("background", bg)
	row.add_child(bar)
	var v := Label.new()
	v.custom_minimum_size = Vector2(44, 0)
	v.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	v.add_theme_font_size_override("font_size", FONT)
	v.add_theme_color_override("font_outline_color", Color.BLACK)
	v.add_theme_constant_override("outline_size", 3)
	row.add_child(v)
	add_child(row)
	row.visible = false
	return {"row": row, "bar": bar, "val": v, "fill": fill}


func _process(_delta: float) -> void:
	var p := player
	if p == null or not is_instance_valid(p):
		var net := get_node_or_null("/root/Net")
		p = net.get_local_player() if net != null and net.has_method("get_local_player") else null
	refresh(p)


## Updates the rows from `p`'s worn armour (null = hide everything).
func refresh(p: Node) -> void:
	var shown := {}
	if p != null:
		for r in ArmorSystem.hud_rows(p):
			shown[str(r["slot"])] = r
	var any := false
	for slot in _rows:
		var ui: Dictionary = _rows[slot]
		var on := shown.has(slot)
		(ui["row"] as Control).visible = on
		if not on:
			continue
		any = true
		var frac := float(shown[slot]["frac"])
		(ui["bar"] as ProgressBar).value = frac
		(ui["fill"] as StyleBoxFlat).bg_color = COL_BROKEN if frac <= 0.0 else (COL_LOW if frac < 0.3 else COL_OK)
		(ui["val"] as Label).text = "BROKEN" if frac <= 0.0 else "%d%%" % roundi(frac * 100.0)
		(ui["row"] as Control).tooltip_text = str(shown[slot]["name"])
	visible = any

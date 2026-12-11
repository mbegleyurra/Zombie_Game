extends CanvasLayer
## Developer mode UI, owned by the DevMode autoload (scripts/dev/dev_mode.gd): the "DEV MODE" tag (top centre, with
## the active cheats), the debug overlay (FPS / position / zombies / time, left) and the dev panel (` key).
## While the panel is open the mouse is released and the panel joins group "ui_open" (Hud.is_ui_open() -> building
## clicks stand down, like the inventory / map overlays); closing recaptures the mouse unless another overlay or the
## pause menu still wants it. A full-screen transparent backing eats clicks so they do not recapture the mouse.

const GROUP_OPEN := "ui_open"
const FONT := 20
const FONT_HEAD := 24
const COL_DEV := Color(1.0, 0.32, 0.25)
const COL_KEY := Color(0.95, 0.8, 0.35)
const TIMES := [[0.0, "00:00"], [6.0, "06:00"], [9.0, "09:00"], [12.0, "12:00"], [18.0, "18:00"], [21.0, "21:00"]]
const SPEEDS := [0.5, 1.0, 2.0, 4.0, 8.0]
const CAR_KINDS := ["sedan", "sedan-sports", "suv", "police", "taxi", "van", "truck", "race", "ambulance", "tractor"]

var dev: Node
var _tag: PanelContainer
var _tag_label: Label
var _tag_sub: Label
var _msg: Label
var _msg_gen := 0
var _overlay_panel: PanelContainer
var _overlay: Label
var _root: Control
var _box: VBoxContainer
var _checks := {}        ## flag name -> CheckButton
var _speed_label: Label
var _car_kind: OptionButton
var _tp_box: VBoxContainer
var _prev_mouse := Input.MOUSE_MODE_CAPTURED
var _overlay_t := 0.0
var _syncing := false


func setup(p_dev: Node) -> void:
	dev = p_dev
	dev.changed.connect(_refresh)
	_refresh()


func _ready() -> void:
	layer = 12
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build_tag()
	_build_overlay()
	_build_panel()
	visible = false


## Short confirmation under the DEV MODE tag for 2.5 s.
func message(text: String) -> void:
	if _msg == null:
		return
	_msg.text = text
	_msg_gen += 1
	var gen := _msg_gen
	get_tree().create_timer(2.5, true).timeout.connect(func() -> void:
		if gen == _msg_gen and is_instance_valid(_msg):
			_msg.text = "")


func is_open() -> bool:
	return _root != null and _root.visible


func set_open(on: bool) -> void:
	if on == is_open():
		return
	if on:
		_prev_mouse = Input.mouse_mode
		_rebuild_teleports()
		_refresh()
		_root.visible = true
		add_to_group(GROUP_OPEN)
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	else:
		_root.visible = false
		remove_from_group(GROUP_OPEN)
		var hud := get_node_or_null("/root/Hud")
		var other_ui: bool = hud != null and hud.has_method("is_ui_open") and bool(hud.is_ui_open())
		var p = dev.player() if dev != null else null
		if not other_ui and p != null and not bool(p.is_dead):
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _process(delta: float) -> void:
	if dev == null:
		return
	var net := get_node_or_null("/root/Net")
	var in_game: bool = net != null and bool(net.active)
	visible = bool(dev.enabled) and in_game
	if not visible:
		if is_open():
			set_open(false)
		return
	_overlay_panel.visible = bool(dev.overlay) and not is_open()
	_overlay_t -= delta
	if _overlay_panel.visible and _overlay_t <= 0.0:
		_overlay_t = 0.2
		_overlay.text = _overlay_text()


func _overlay_text() -> String:
	var lines: Array[String] = []
	lines.append("FPS %d   draw calls %d" % [Engine.get_frames_per_second(),
		int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))])
	var p = dev.player()
	if p != null:
		var pos: Vector3 = p.global_position
		var v: Vector3 = p.velocity
		lines.append("POS %.1f  %.1f  %.1f" % [pos.x, pos.y, pos.z])
		lines.append("YAW %d   PITCH %d   SPEED %.1f m/s" % [int(fposmod(rad_to_deg(p.global_rotation.y), 360.0)),
			int(p.look_pitch), Vector2(v.x, v.z).length()])
		lines.append("HP %d   on floor %s   in car %s" % [int(p.health), str(p.is_on_floor()), str(p.vehicle != null)])
	var dn = dev.day_night()
	if dn != null:
		lines.append("TIME %s%s" % [dn.get_time_string(), "  (paused)" if bool(dn.paused) else ""])
	var zsp = dev.spawner()
	if zsp != null and "initial_population" in zsp:
		# fixed population: alive only goes down (kills); dormant = far from every player, AI asleep
		lines.append("ZOMBIES %d alive of %d placed   dormant %d" % [dev.zombie_count(), int(zsp.initial_population), int(zsp.dormant_count())])
	else:
		lines.append("ZOMBIES %d" % dev.zombie_count())
	lines.append("NODES %d   objects %d" % [int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)),
		int(Performance.get_monitor(Performance.OBJECT_COUNT))])
	return "\n".join(lines)


func _refresh() -> void:
	if dev == null or _tag_label == null:
		return
	var on: Array[String] = []
	if dev.god:
		on.append("GOD")
	if dev.noclip:
		on.append("NOCLIP")
	if dev.infinite_ammo:
		on.append("INF AMMO")
	if not is_equal_approx(float(dev.speed_mult), 1.0):
		on.append("SPEED x%s" % _num(float(dev.speed_mult)))
	if dev.collision_debug:
		on.append("COLLISION")
	var rows: Array[String] = []
	for i in range(0, on.size(), 2):
		rows.append("  ".join(on.slice(i, i + 2)))
	_tag_sub.text = "\n".join(rows) if not rows.is_empty() else "` - Dev panel"
	_syncing = true
	for k in _checks:
		var cb: CheckButton = _checks[k]
		match k:
			"spawning":
				cb.button_pressed = dev.zombie_spawning()
			"clock":
				cb.button_pressed = dev.clock_paused()
			_:
				cb.button_pressed = bool(dev.get(k))
	_syncing = false
	if _speed_label != null:
		_speed_label.text = "Move speed  x%s" % _num(float(dev.speed_mult))


static func _num(f: float) -> String:
	return str(int(f)) if is_equal_approx(f, roundf(f)) else "%.1f" % f


# ================================================================== build

func _build_tag() -> void:
	var top := HBoxContainer.new()   # full-width strip: centres the tag whatever its width
	top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top.alignment = BoxContainer.ALIGNMENT_CENTER
	add_child(top)
	top.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	top.offset_top = 8
	# centred in the gap between the Hud's vitals (top-left, 400 px) and its F1 hints panel (top-right, 596 px)
	top.offset_left = 408
	top.offset_right = -604
	_tag = PanelContainer.new()
	_tag.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_tag.add_theme_stylebox_override("panel", _style(Color(0.25, 0.0, 0.0, 0.75), COL_DEV, 2))
	top.add_child(_tag)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 0)
	_tag.add_child(v)
	_tag_label = _label("DEV MODE", FONT_HEAD, COL_DEV)
	_tag_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(_tag_label)
	_tag_sub = _label("", FONT, Color(1, 0.9, 0.85))
	_tag_sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(_tag_sub)
	_msg = _label("", FONT, COL_KEY)   # last dev action, under the tag (outside it, so the tag keeps its size)
	_msg.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_msg.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	_msg.offset_top = 196   # below the Hud's hint panel
	_msg.offset_bottom = 226
	add_child(_msg)


func _build_overlay() -> void:
	_overlay_panel = PanelContainer.new()
	_overlay_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_overlay_panel.add_theme_stylebox_override("panel", _style(Color(0, 0, 0, 0.6), Color(0, 0, 0, 0), 0))
	add_child(_overlay_panel)
	_overlay_panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
	_overlay_panel.offset_left = 16
	_overlay_panel.offset_top = 140
	_overlay = _label("", FONT, Color(0.7, 1.0, 0.7))
	_overlay_panel.add_child(_overlay)
	_overlay_panel.visible = false


func _build_panel() -> void:
	_root = Control.new()
	_root.name = "DevPanelRoot"
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_STOP   # transparent click sink: stray clicks must not recapture
	_root.visible = false
	add_child(_root)
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", _style(Color(0.06, 0.05, 0.05, 0.97), COL_DEV, 2))
	_root.add_child(panel)
	panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	panel.offset_left = 16
	panel.offset_top = 76
	panel.offset_bottom = -16
	panel.offset_right = -16
	var outer := VBoxContainer.new()
	panel.add_child(outer)
	var title := _label("DEVELOPER MODE", FONT_HEAD + 4, COL_DEV)
	outer.add_child(title)
	outer.add_child(_label("` or Esc - close panel     F3 - dev mode off", FONT, COL_KEY))
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	outer.add_child(scroll)
	var cols := HBoxContainer.new()
	cols.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cols.add_theme_constant_override("separation", 28)
	scroll.add_child(cols)
	var left := _column(cols)
	var right := _column(cols)
	_box = left

	_head("Player")
	_check("god", "God mode - no damage   [F5]", func(on: bool) -> void: dev.set_god(on))
	_check("noclip", "Noclip / fly   [F6]   (Space up, Ctrl down, Shift fast)", func(on: bool) -> void: dev.set_noclip(on))
	_check("infinite_ammo", "Infinite ammo + no reload   [F7]", func(on: bool) -> void: dev.set_infinite_ammo(on))
	_speed_label = _label("Move speed  x1", FONT, Color.WHITE)
	_box.add_child(_speed_label)
	var srow := _row()
	for s in SPEEDS:
		srow.add_child(_button("x" + _num(s), func() -> void: dev.set_speed_mult(s)))

	_head("Items")
	var irow := _row()
	irow.add_child(_button("All weapons", func() -> void: dev.give_all_weapons()))
	irow.add_child(_button("Ammo x200", func() -> void: dev.give_ammo(200)))
	var irow2 := _row()
	irow2.add_child(_button("Med/food/water/mats", func() -> void: dev.give_items()))
	irow2.add_child(_button("1 of every item", func() -> void: dev.give_every_item()))
	irow2.add_child(_button("Armor", func() -> void: dev.give_armor()))

	_head("Zombies")
	var zrow := _row()
	zrow.add_child(_button("Spawn 1  [F9]", func() -> void: dev.spawn_zombies(1)))
	zrow.add_child(_button("Spawn 5", func() -> void: dev.spawn_zombies(5)))
	zrow.add_child(_button("Kill all  [F10]", func() -> void: dev.kill_all_zombies()))
	# fixed population: this only gates the one-time start population (nothing spawns over time any more)
	_check("spawning", "Start population (world load)", func(on: bool) -> void: dev.set_zombie_spawning(on))

	_head("Time of day")
	var trow := _row()
	for t in TIMES:
		trow.add_child(_button(str(t[1]), func() -> void: dev.set_time(float(t[0]))))
	_check("clock", "Pause the clock", func(on: bool) -> void: dev.set_clock_paused(on))

	_box = right
	_head("Vehicles")
	var vrow := _row()
	_car_kind = OptionButton.new()
	_car_kind.add_theme_font_size_override("font_size", FONT)
	for k in CAR_KINDS:
		_car_kind.add_item(k)
	vrow.add_child(_car_kind)
	vrow.add_child(_button("Spawn car", func() -> void: dev.spawn_car(_car_kind.get_item_text(_car_kind.selected))))
	_box.add_child(_button("Teleport to nearest vehicle", func() -> void: dev.teleport_to_nearest_vehicle()))

	_head("Debug")
	_check("overlay", "FPS / position overlay   [F8]", func(on: bool) -> void: dev.set_overlay(on))
	_check("collision_debug", "Draw collision shapes (nearby)", func(on: bool) -> void: dev.set_collision_debug(on))

	_head("Teleport")
	_tp_box = VBoxContainer.new()
	_tp_box.add_theme_constant_override("separation", 4)
	_box.add_child(_tp_box)


func _rebuild_teleports() -> void:
	if dev == null:
		return
	for c in _tp_box.get_children():
		c.queue_free()
	var ls: Array = dev.locations()
	if ls.is_empty():
		_tp_box.add_child(_label("(no locations in this scene)", FONT, Color(0.7, 0.7, 0.7)))
		return
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 6)
	grid.add_theme_constant_override("v_separation", 4)
	_tp_box.add_child(grid)
	for i in ls.size():
		var b := _button(str(ls[i]["name"]), func() -> void: dev.teleport_to_location(i))
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.clip_text = true
		b.tooltip_text = str(ls[i]["name"])
		grid.add_child(b)


func _column(parent: Control) -> VBoxContainer:
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_theme_constant_override("separation", 6)
	parent.add_child(v)
	return v


func _head(text: String) -> void:
	var l := _label(text.to_upper(), FONT_HEAD, COL_KEY)
	_box.add_child(l)


func _row() -> HBoxContainer:
	var r := HBoxContainer.new()
	r.add_theme_constant_override("separation", 6)
	_box.add_child(r)
	return r


func _check(key: String, text: String, cb: Callable) -> void:
	var c := CheckButton.new()
	c.text = text
	c.add_theme_font_size_override("font_size", FONT)
	c.focus_mode = Control.FOCUS_NONE
	c.toggled.connect(func(on: bool) -> void:
		if not _syncing:
			cb.call(on))
	_checks[key] = c
	_box.add_child(c)


func _button(text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.add_theme_font_size_override("font_size", FONT)
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(0, 38)
	b.add_theme_stylebox_override("normal", _style(Color(0.18, 0.15, 0.14), Color(0.4, 0.33, 0.3), 1))
	b.add_theme_stylebox_override("hover", _style(Color(0.3, 0.2, 0.18), COL_KEY, 1))
	b.add_theme_stylebox_override("pressed", _style(Color(0.4, 0.22, 0.18), COL_KEY, 1))
	b.pressed.connect(cb)
	return b


func _label(text: String, size: int, col: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", col)
	l.add_theme_color_override("font_outline_color", Color.BLACK)
	l.add_theme_constant_override("outline_size", 4)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


static func _style(bg: Color, edge: Color, w: int) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = edge
	sb.set_border_width_all(w)
	sb.set_corner_radius_all(6)
	sb.content_margin_left = 12
	sb.content_margin_right = 12
	sb.content_margin_top = 6
	sb.content_margin_bottom = 6
	return sb

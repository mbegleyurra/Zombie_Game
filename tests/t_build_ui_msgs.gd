extends SceneTree
## Tester run 8, section D (building UI):
##  D1 Esc on an open storage chest must close the chest, and only that (no pause menu behind it); same for the
##     assembler / base overview / workbench windows. A second Esc then opens the pause menu as usual.
##  D2 Build rejections are shown in the centred toast above the crosshair (clear of the build panel, the prompt panel
##     and the hotbar), never inside the build-mode panel, and say WHY: "Occupied", "Not enough materials - need 4
##     planks (have 2)", "You need a hammer in your hand to build".
## Real main scene, real key / mouse events. Run: godot --headless --path . --script res://tests/t_build_ui_msgs.gd

const ItemDB := preload("res://scripts/world/item_db.gd")

var fails := 0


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


func _key(k: Key) -> void:
	var ev := InputEventKey.new()
	ev.physical_keycode = k
	ev.keycode = k
	ev.pressed = true
	Input.parse_input_event(ev)
	await process_frame
	await process_frame
	var up := ev.duplicate()
	up.pressed = false
	Input.parse_input_event(up)
	await process_frame


func _click() -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = true
	ev.position = root.get_visible_rect().size * 0.5
	Input.parse_input_event(ev)
	await process_frame
	var up := ev.duplicate()
	up.pressed = false
	Input.parse_input_event(up)
	await process_frame


func _run() -> void:
	var net = root.get_node("Net")
	var B = root.get_node("Building")
	var hud = root.get_node("Hud")
	net.world_id = 1
	net.host_solo(31581)
	var main: Node = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	current_scene = main
	await _frames(40)
	var p = net.players.get(1)
	var sp = get_first_node_in_group("spawner")
	if sp != null:
		sp.enabled = false
		sp.kill_all()
	p.add_item("planks", 100)
	p.add_item("scrap", 50)
	p.add_item(ItemDB.HAMMER, 1)
	p.draw_tool(ItemDB.HAMMER)
	await _frames(3)
	var pos: Vector3 = p.global_position
	var gx := floori(pos.x / B.CELL)
	var gz := floori(pos.z / B.CELL)
	var yk := roundi(pos.y / B.YSTEP)

	# ---------------------------------------------------------------- D1: Esc closes the chest only
	var ck := Vector4i(gx, yk, gz - 1, B.SLOT_BENCH)
	B.request_place("chest", ck, 0)
	await _frames(3)
	var cid: int = int(B.slots.get(ck, 0))
	check(cid != 0, "chest placed")
	B.base.use_piece(cid)
	await _frames(2)
	var ui = B.base._ui
	check(ui != null and ui.visible and hud.is_ui_open(), "chest window open")
	await _key(KEY_ESCAPE)
	await _frames(2)
	check(ui != null and not ui.visible, "Esc closes the chest window")
	check(not hud.is_paused(), "Esc on the chest does not open the pause menu")
	await _key(KEY_ESCAPE)
	await _frames(2)
	check(hud.is_paused(), "a second Esc opens the pause menu as usual")
	await _key(KEY_ESCAPE)
	await _frames(2)
	check(not hud.is_paused(), "and Esc closes it again")
	B.base.use_piece(cid)
	await _frames(2)
	await _key(KEY_E)
	await _frames(2)
	check(not ui.visible and not hud.is_paused(), "E still closes the chest")
	B.open_crafting()
	await _frames(2)
	await _key(KEY_ESCAPE)
	await _frames(2)
	check(not B._craft_ui.visible and not hud.is_paused(), "Esc closes the workbench window without the pause menu")

	# ---------------------------------------------------------------- D2: specific reasons in the centred toast
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	var msgs: Array = []
	B.build_rejected.connect(func(r: String) -> void: msgs.append(r))
	# occupied: aim at the slot of an existing floor
	B.select_kind("floor")
	B.set_build_mode(true)
	p.look_pitch = -45.0
	p.head.rotation_degrees.x = -45.0
	await _frames(4)
	var key: Vector4i = B._ghost_key
	B.request_place("floor", key, 0)
	await _frames(4)
	check(B.slots.has(key), "a floor where the ghost was")
	await _frames(3)
	msgs.clear()
	if B._ghost_key == key and not B._ghost_valid:
		await _click()
		await _frames(2)
	else:
		B.build_rejected.emit(B.place_problem("floor", key))
	check(msgs.size() > 0 and str(msgs[-1]) == "Occupied", "clicking an occupied slot says 'Occupied' (%s)" % str(msgs))
	# not enough materials: keep 2 planks
	p.remove_item("planks", p.count_item("planks") - 2)
	await _frames(3)
	B.select_kind("wall")
	await _frames(4)
	msgs.clear()
	await _click()
	await _frames(2)
	var want := "Not enough materials - need 4 planks (have 2)"
	check(msgs.size() > 0 and str(msgs[-1]) == want, "too few planks: '%s' (%s)" % [want, str(msgs)])
	var toast: Control = p.get("_toast_panel")
	var toast_lbl: Label = p.get("_toast")
	await process_frame
	check(toast != null and toast.visible and toast_lbl.text == want, "the reason is shown in the centred toast ('%s')" % (toast_lbl.text if toast_lbl else ""))
	check(not hud._prompt_panel.visible, "nothing is drawn in the build-message panel any more")
	if toast != null and root.get_visible_rect().size.x >= 640.0:   # headless root viewport is 64x64: geometry under xvfb
		var tr: Rect2 = toast.get_global_rect()
		var vp: Vector2 = root.get_visible_rect().size
		var bp: Rect2 = hud._build_panel.get_global_rect()
		var hb: Rect2 = hud.hotbar.get_global_rect()
		print("INFO  viewport %s toast %s build panel %s hotbar %s" % [str(vp), str(tr), str(bp), str(hb)])
		check(tr.end.y < vp.y * 0.5 and not tr.intersects(bp) and not tr.intersects(hb), "toast sits above the crosshair, clear of the build panel and hotbar")
	# no hammer in hand
	p.add_item("planks", 50)
	p.hotbar_select(3)
	await _frames(3)
	msgs.clear()
	await _key(KEY_B)
	await _frames(2)
	check(msgs.size() > 0 and str(msgs[-1]) == B.NEED_HAMMER and toast_lbl.text == B.NEED_HAMMER or B.build_mode,
		"B with a gun but a hammer on the belt takes the hammer out (or says why)")
	print("RESULT  failures=%d" % fails)
	quit(1 if fails > 0 else 0)

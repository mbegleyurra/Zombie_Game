extends SceneTree
## Character select screen (scripts/ui/character_select.gd) driven like a player: the main menu's Play Solo / Host
## buttons open it (no game starts before a pick), keyboard (Right/Left move focus, Enter picks, 1/2/3 pick, Esc goes
## back) and mouse (a real click on a card) choose, the game then starts with that character (Net.character, the
## spawned player's character + kit). Every card shows name, kit and start area with readable text (>= 20 px).
## Needs a window for real mouse input:
##   xvfb-run -a -s '-screen 0 1280x720x24' godot --path . --script res://tests/t_character_select.gd [-- /abs/shotdir]

const Characters := preload("res://scripts/player/characters.gd")

var fails := 0
var shots := ""


func check(cond: bool, label: String) -> void:
	print(("PASS  " if cond else "FAIL  ") + label)
	if not cond:
		fails += 1


func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	if a.size() > 0:
		shots = a[0].trim_suffix("/") + "/"
		DirAccess.make_dir_recursive_absolute(shots)
	_run.call_deferred()


func _frames(n: int = 3) -> void:
	for _i in n:
		await process_frame


func _key(code: int) -> void:
	for pressed in [true, false]:
		var ev := InputEventKey.new()
		ev.keycode = code as Key
		ev.physical_keycode = code as Key
		ev.pressed = pressed
		Input.parse_input_event(ev)
		await _frames(2)


func _click(pos: Vector2) -> void:
	var mv := InputEventMouseMotion.new()
	mv.position = pos
	mv.global_position = pos
	Input.parse_input_event(mv)
	await _frames(2)
	for pressed in [true, false]:
		var ev := InputEventMouseButton.new()
		ev.button_index = MOUSE_BUTTON_LEFT
		ev.position = pos
		ev.global_position = pos
		ev.pressed = pressed
		Input.parse_input_event(ev)
		await _frames(2)


func _menu() -> Node:
	var menu: Node = (load("res://scenes/ui/menu.tscn") as PackedScene).instantiate()
	root.add_child(menu)
	current_scene = menu
	await _frames(4)
	return menu


func _scene() -> String:
	return current_scene.scene_file_path if current_scene != null else ""


func _back_to_menu(net: Node) -> Node:
	net.leave_to_menu()
	for _i in 120:
		await process_frame
		if _scene() == "res://scenes/ui/menu.tscn" and current_scene.get("solo_btn") != null:
			break
	await _frames(4)
	return current_scene


func _wait_player(net: Node) -> Node:
	for _i in 300:
		await process_frame
		var p = net.get_local_player()
		if p != null:
			await _frames(5)
			return p
	return null


func _run() -> void:
	await physics_frame
	var net: Node = root.get_node_or_null("Net")
	net.character = ""
	var menu := await _menu()
	net.world_id = 1
	# ---- Play Solo opens the character screen; nothing starts yet
	menu.solo_btn.pressed.emit()
	await _frames(4)
	var cs: Control = menu.character_select
	check(cs != null and cs.visible, "Play Solo opens the character screen")
	check(not net.active and _scene() == "res://scenes/ui/menu.tscn", "no game starts before a character is picked")
	check(cs != null and cs.cards.size() == 3, "three character cards")
	if cs == null:
		quit(1)
		return
	for id in Characters.IDS:
		var card: Button = cs.cards[id]
		var txt := ""
		var small := 99
		for l in card.find_children("*", "Label", true, false):
			txt += (l as Label).text + " | "
			small = mini(small, (l as Label).get_theme_font_size("font_size"))
		var d := Characters.get_data(id)
		check(txt.contains(str(d["name"])) and txt.contains(str(d["area"])) and txt.contains("Pocket knife"), "%s card: name, kit, start area (%s)" % [id, txt.left(140)])
		check(small >= 20, "%s card: text >= 20 px (%d)" % [id, small])
		var r := card.get_global_rect()
		check(get_root().get_visible_rect().encloses(r), "%s card fully on screen (%s)" % [id, str(r)])
	check(cs.get_viewport().gui_get_focus_owner() == cs.cards[Characters.DEFAULT], "the default (%s) card has keyboard focus" % Characters.DEFAULT)
	if shots != "":
		await RenderingServer.frame_post_draw
		get_root().get_texture().get_image().save_png(shots + "character_select.png")
		print("SHOT ", shots + "character_select.png")
	# ---- keyboard: Esc goes back
	await _key(KEY_ESCAPE)
	check(not cs.visible and not net.active, "Esc closes the character screen, no game started")
	# ---- keyboard: Right moves focus (suburbs -> hillbilly wraps), Enter picks
	check(Characters.IDS == ["hillbilly", "city", "suburbs"] and Characters.DEFAULT == "suburbs", "cards: Hillbilly, Office Worker, No Name (default No Name)")
	menu.solo_btn.pressed.emit()
	await _frames(3)
	await _key(KEY_RIGHT)
	var f: Control = cs.get_viewport().gui_get_focus_owner()
	check(f == cs.cards["hillbilly"], "Right arrow moves focus from Suburbs to Hillbilly (wraps) (%s)" % (f.name if f else "none"))
	await _key(KEY_LEFT)
	await _key(KEY_LEFT)
	f = cs.get_viewport().gui_get_focus_owner()
	check(f == cs.cards["city"], "Left arrow twice: Office Worker (%s)" % (f.name if f else "none"))
	await _key(KEY_ENTER)
	check(net.character == "city", "Enter picks the focused card (Net.character = %s)" % net.character)
	var p = await _wait_player(net)
	check(p != null and p.character == "city" and p.weapons.slots.is_empty() and p.hand_gun() == "" and p.melee.is_drawn(),
		"solo game starts as Office Worker with no gun, pocket knife in hand")
	if shots != "" and p != null:
		for _i in 30:
			await process_frame
		await RenderingServer.frame_post_draw
		get_root().get_texture().get_image().save_png(shots + "first_view_city.png")
		print("SHOT ", shots + "first_view_city.png")
	# ---- number key: 1 = Hillbilly
	menu = await _back_to_menu(net)
	net.character = ""
	menu.solo_btn.pressed.emit()
	await _frames(3)
	await _key(KEY_1)
	check(net.character == "hillbilly", "key 1 picks the Hillbilly (%s)" % net.character)
	p = await _wait_player(net)
	check(p != null and p.character == "hillbilly" and p.hand_gun() == "shotgun" and p.weapons.weapon_ids() == ["shotgun"], "game starts as the Hillbilly, shotgun in hand")
	if shots != "" and p != null:
		for _i in 30:
			await process_frame
		await RenderingServer.frame_post_draw
		get_root().get_texture().get_image().save_png(shots + "first_view_hillbilly.png")
		print("SHOT ", shots + "first_view_hillbilly.png")
	# ---- mouse: Host Game, click the Suburbs card
	menu = await _back_to_menu(net)
	net.character = ""
	menu.host_btn.pressed.emit()
	await _frames(3)
	cs = menu.character_select
	var cr: Rect2 = (cs.cards["suburbs"] as Button).get_global_rect()
	await _click(cr.get_center())
	check(net.character == "suburbs", "mouse click on the Suburbs card picks it (%s)" % net.character)
	p = await _wait_player(net)
	check(p != null and p.character == "suburbs" and p.hand_gun() == "pistol" and p.weapons.weapon_ids() == ["pistol"], "hosted game starts as Suburbs, pistol in hand")
	if shots != "" and p != null:
		for _i in 30:
			await process_frame
		await RenderingServer.frame_post_draw
		get_root().get_texture().get_image().save_png(shots + "first_view_suburbs.png")
		print("SHOT ", shots + "first_view_suburbs.png")
	net.leave()
	net.character = ""
	print("---- t_character_select: %d FAIL" % fails)
	quit(1 if fails > 0 else 0)

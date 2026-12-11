extends SceneTree
## Owner: Ctrl+click while looting made the player crouch. Crouch (Ctrl / C) must only act while playing (mouse
## captured); with the inventory / loot / any menu open (cursor free) the stance stays as it was.
##   - playing: holding Ctrl crouches, releasing stands
##   - inventory open: holding Ctrl (a real Ctrl key event + action, as in a Ctrl+click) does NOT crouch
##   - crouched before opening: stays crouched while the UI is open (no pop-up), stands after closing + release
## Run: xvfb-run -a godot --path . --script res://tests/t_crouch_ui.gd   (needs a window for mouse capture)

var fails := 0


func check(cond: bool, label: String) -> void:
	if cond:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label)


func _initialize() -> void:
	_run.call_deferred()


func _phys(n: int) -> void:
	for _i in n:
		await physics_frame


func _ctrl(down: bool) -> void:
	var ev := InputEventKey.new()
	ev.keycode = KEY_CTRL
	ev.physical_keycode = KEY_CTRL
	ev.pressed = down
	Input.parse_input_event(ev)
	if down:
		Input.action_press("crouch")
	else:
		Input.action_release("crouch")


func _run() -> void:
	await physics_frame
	var floor_body := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(50, 1, 50)
	cs.shape = box
	floor_body.add_child(cs)
	floor_body.position = Vector3(0, -0.5, 0)
	root.add_child(floor_body)
	Player.register_inputs()
	var p := (load("res://scenes/player/player.tscn") as PackedScene).instantiate() as Player
	p.name = "1"
	p.position = Vector3(0, 0.1, 0)
	root.add_child(p)
	await _phys(20)

	# --- playing
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	await _phys(2)
	var captured := Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
	print("INFO  mouse captured in this run: ", captured)
	check(captured, "mouse can be captured (run under xvfb with a window, not --headless)")
	_ctrl(true)
	await _phys(10)
	check(p.crouching, "playing: Ctrl crouches")
	_ctrl(false)
	await _phys(10)
	check(not p.crouching, "playing: releasing Ctrl stands")

	# --- loot screen open (the real inventory UI with a loot crate: it frees the cursor)
	var ui: Control = (load("res://scripts/ui/inventory_ui.gd") as GDScript).new()
	ui.set("standalone", true)
	root.add_child(ui)
	ui.call("bind_player", p)
	await _phys(2)
	var crate = (load("res://scripts/world/loot_container.gd") as GDScript).new()
	root.add_child(crate)
	var opened: bool = bool(ui.call("open_loot", crate))
	check(opened, "the real loot screen opens")
	await _phys(2)
	check(Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, "UI open: cursor is free")
	_ctrl(true)
	await _phys(15)
	check(not p.crouching, "UI open: Ctrl (as in Ctrl+click) does NOT crouch")
	_ctrl(false)
	await _phys(5)
	check(not p.crouching, "UI open: still standing after the click")
	ui.call("close")
	await _phys(2)

	# --- crouched before opening the UI
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	await _phys(2)
	_ctrl(true)
	await _phys(10)
	check(p.crouching, "crouched while playing")
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_ctrl(false)
	await _phys(10)
	check(p.crouching, "UI open: releasing Ctrl keeps the crouch (no stance change in the UI)")
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	await _phys(10)
	check(not p.crouching, "back to playing with Ctrl up: stands")

	print("RESULT  t_crouch_ui failures=%d" % fails)
	quit(1 if fails > 0 else 0)

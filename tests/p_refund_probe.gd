extends SceneTree
## Repro probe for the owner's "picking up base parts doesn't return materials" (works on the old and new API):
## host solo in the real main scene, place each piece kind in front of the player, take it down with the real X key
## while looking at it (build mode on), print planks / scrap before and after.
## Run: godot --headless --path . --script res://tests/p_refund_probe.gd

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
	var up := ev.duplicate()
	up.pressed = false
	Input.parse_input_event(up)
	await process_frame


func _run() -> void:
	var net = root.get_node("Net")
	var B = root.get_node("Building")
	net.host_solo(31411)
	var main: Node = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	current_scene = main
	await _frames(40)
	var p = net.players.get(1)
	var sp = get_first_node_in_group("spawner")
	if sp != null:
		sp.enabled = false
		sp.kill_all()
	p.add_item("planks", 200)
	p.add_item("scrap", 100)
	if p.has_method("draw_tool"):
		p.add_item("tool_hammer", 1)
		p.draw_tool("tool_hammer")
	await _frames(3)
	for kind in ["wall", "floor", "barricade", "window", "door", "workbench", "stairs", "chest", "assembler", "base_core"]:
		var pos: Vector3 = p.global_position
		var gx := floori(pos.x / B.CELL)
		var gz := floori(pos.z / B.CELL)
		var yk := roundi(pos.y / B.YSTEP)
		var slot: int = B.SLOT_EDGE_X
		match str(B.DEFS[kind]["slot"]):
			"floor":
				slot = B.SLOT_FLOOR
			"bench":
				slot = B.SLOT_BENCH
			"stair":
				slot = 4
		var key := Vector4i(gx, yk, gz - 2, slot)
		var pl0: int = p.count_item("planks")
		var sc0: int = p.count_item("scrap")
		B.request_place(kind, key)
		await _frames(3)
		var id: int = int(B.slots.get(key, 0))
		var pl1: int = p.count_item("planks")
		var sc1: int = p.count_item("scrap")
		# look at it and press X in build mode, like the owner
		var target: Vector3 = B.key_position(key) + Vector3(0, 0.5, 0)
		p.look_at(Vector3(target.x, p.global_position.y, target.z), Vector3.UP)
		var eye: Vector3 = p.camera.global_position
		p.look_pitch = rad_to_deg(atan2(target.y - eye.y, Vector2(target.x - eye.x, target.z - eye.z).length()))
		p.head.rotation_degrees.x = p.look_pitch
		B.set_build_mode(true)
		await _frames(2)
		await _key(KEY_X)
		await _frames(4)
		var gone: bool = not B.pieces.has(id)
		if not gone:   # aim missed: API removal
			B.request_remove(id)
			await _frames(3)
		B.set_build_mode(false)
		print("PROBE %-10s cost=%s placed=%s spent=(%d,%d) removed_by_key=%s refunded=(%d,%d)" % [kind, str(B.DEFS[kind]["cost"]), str(id != 0),
			pl0 - pl1, sc0 - sc1, str(gone), p.count_item("planks") - pl1, p.count_item("scrap") - sc1])
	quit(0)

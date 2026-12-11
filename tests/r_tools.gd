extends SceneTree
## Renders for the Round 7 tools work (real input where it matters), saved to the out dir (default
## /home/kali/Documents/zg_shots/tools/):
##  w1: 01 hammer in hand + rotated chest ghost (R pressed), 02 rotated door ghost, 03 refund toast after X,
##      04 rejection reason toast in build mode, 05 chest open, 06 after Esc (chest closed, no pause), 07 axe at a tree,
##      08 tree falling (side view), 09 stump after the tree is gone, 10 third person with the axe, 11 third person with
##      the hammer, 12 inventory with stacked food / water / bandages
##  w2: 20 tool wall with hung hammers / axes + "Take" prompt, 21 axe at a world-2 tree, 22 world-2 tree falling
## Run: xvfb-run -a -s '-screen 0 1280x720x24' godot --path . --script res://tests/r_tools.gd -- 1 [outdir]

const ItemDB := preload("res://scripts/world/item_db.gd")
const WorldTools := preload("res://scripts/world/world_tools.gd")

var out := "/home/kali/Documents/zg_shots/tools/"
var world_id := 1
var p: Node
var B: Node
var world: Node


func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	if a.size() > 0:
		world_id = int(a[0])
	if a.size() > 1:
		out = a[1].trim_suffix("/") + "/"
	DirAccess.make_dir_recursive_absolute(out)
	_run.call_deferred()


func _frames(n: int) -> void:
	for _i in n:
		await process_frame


func _shot(name: String) -> void:
	await _frames(3)
	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	img.save_png(out + name + ".png")
	print("SHOT ", out + name + ".png")


func _key(k: Key) -> void:
	var ev := InputEventKey.new()
	ev.physical_keycode = k
	ev.keycode = k
	ev.pressed = true
	Input.parse_input_event(ev)
	await _frames(2)
	var up := ev.duplicate()
	up.pressed = false
	Input.parse_input_event(up)
	await _frames(1)


func _click(button: MouseButton = MOUSE_BUTTON_LEFT) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = button
	ev.pressed = true
	ev.position = root.get_visible_rect().size * 0.5
	Input.parse_input_event(ev)
	await _frames(2)
	var up := ev.duplicate()
	up.pressed = false
	Input.parse_input_event(up)
	await _frames(1)


func _look_at(target: Vector3) -> void:
	var pos: Vector3 = p.global_position
	p.rotation.y = atan2(-(target.x - pos.x), -(target.z - pos.z))
	var eye: Vector3 = p.camera.global_position
	p.look_pitch = rad_to_deg(atan2(target.y - eye.y, Vector2(target.x - eye.x, target.z - eye.z).length()))
	p.head.rotation_degrees.x = p.look_pitch


func _tree_spot() -> Array:
	var spawn: Vector3 = p.global_position
	var trees: Array = []
	for t in world.find_children("*", "Node3D", true, false):
		if str(t.get_meta("kind", "")) == "tree" and (t as Node3D).visible and t.find_child("Body", true, false) != null:
			trees.append(t)
	trees.sort_custom(func(a, b) -> bool: return (a as Node3D).global_position.distance_squared_to(spawn) < (b as Node3D).global_position.distance_squared_to(spawn))
	for t in trees.slice(0, 60):
		var tp: Vector3 = (t as Node3D).global_position
		for k in 8:
			var a := TAU * k / 8.0
			var c := tp + Vector3(cos(a), 0.0, sin(a)) * 1.3
			c.y = world.get_height(c.x, c.z)
			if absf(c.y - tp.y) < 0.4:
				return [t, c]
	return []


## A camera ~12 m from the tree, across the fall direction, with nothing between it and the trunk.
func _side_cam(tree: Node3D, stand: Vector3) -> Camera3D:
	var cam := Camera3D.new()
	root.add_child(cam)
	var away := (tree.global_position - stand)
	away.y = 0.0
	away = away.normalized()
	var side := away.cross(Vector3.UP).normalized()
	var target := tree.global_position + Vector3.UP * 2.5 + away * 3.0
	var space := (world as Node3D).get_world_3d().direct_space_state
	var best := target + side * 12.0 + Vector3.UP * 3.0
	for k in 16:
		var a := float(k / 2) * 0.25 * (1.0 if k % 2 == 0 else -1.0)
		var d := side.rotated(Vector3.UP, a) * (1.0 if k < 8 else -1.0)
		var c := target + d * 12.0
		c.y = maxf(c.y, world.get_height(c.x, c.z) + 2.0)
		if space.intersect_ray(PhysicsRayQueryParameters3D.create(c, target)).is_empty():
			best = c
			break
	cam.global_position = best
	cam.look_at(target)
	cam.current = true
	return cam


## Third-person check camera: in front of the player, looking back at the body and the held tool.
func _front_cam() -> Camera3D:
	var cam := Camera3D.new()
	root.add_child(cam)
	var fwd: Vector3 = -(p as Node3D).global_transform.basis.z
	cam.global_position = p.global_position + fwd * 2.2 + Vector3.UP * 1.5 + (p as Node3D).global_transform.basis.x * 0.6
	cam.look_at(p.global_position + Vector3.UP * 1.1)
	cam.current = true
	return cam


func _run() -> void:
	var net = root.get_node("Net")
	B = root.get_node("Building")
	net.world_id = world_id
	net.host_solo(31600 + world_id)
	var main: Node = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	current_scene = main
	await _frames(30)
	p = net.players.get(1)
	world = main.get("world")
	var sp = get_first_node_in_group("spawner")
	if sp != null:
		sp.enabled = false
		sp.kill_all()
	var dn = world.get("day_night")
	if dn != null:
		dn.set("time_hours", 11.0)
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	p.add_item("planks", 60)
	p.add_item("scrap", 30)
	p.add_item(ItemDB.HAMMER, 1)
	p.add_item(ItemDB.AXE, 1)
	await _frames(5)
	if world_id == 1:
		await _w1()
	else:
		await _w2()
	quit(0)


func _w1() -> void:
	# hammer: B takes it out; chest ghost turned with R
	p.look_pitch = -35.0
	p.head.rotation_degrees.x = -35.0
	await _key(KEY_B)
	B.select_kind("chest")
	await _frames(10)
	await _key(KEY_R)
	await _frames(20)
	print("INFO  build_mode=%s hand=%s rot=%d" % [str(B.build_mode), p.hand_tool, B.build_rot])
	await _shot("01_hammer_rotated_chest_ghost")
	B.select_kind("door")
	B.build_rot = 3
	p.look_pitch = -20.0
	p.head.rotation_degrees.x = -20.0
	await _frames(15)
	await _shot("02_hammer_door_ghost_mirrored")
	# place a wall, take it down with X: refund toast
	B.select_kind("wall")
	B.build_rot = 0
	await _frames(5)
	await _click()
	await _frames(40)
	await _key(KEY_X)
	await _frames(10)
	await _shot("03_refund_toast")
	# rejection reason: too few planks, build panel up
	p.remove_item("planks", p.count_item("planks") - 2)
	await _frames(25)
	await _click()
	await _frames(5)
	await _shot("04_reject_reason_toast")
	p.add_item("planks", 40)
	# chest open, then Esc
	await _key(KEY_B)
	var pos: Vector3 = p.global_position
	var ck := Vector4i(floori(pos.x / B.CELL), roundi(pos.y / B.YSTEP), floori(pos.z / B.CELL) - 1, B.SLOT_BENCH)
	p.draw_tool(ItemDB.HAMMER)
	B.request_place("chest", ck, 1)
	await _frames(5)
	B.base.use_piece(int(B.slots.get(ck, 0)))
	await _frames(10)
	await _shot("05_chest_open")
	await _key(KEY_ESCAPE)
	await _frames(10)
	print("INFO  after Esc: chest visible=%s paused=%s" % [str(B.base._ui.visible), str(root.get_node("Hud").is_paused())])
	await _shot("06_after_esc_chest_closed")
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	# axe at a tree
	var spot := _tree_spot()
	if spot.is_empty():
		print("INFO  no tree spot")
		return
	var tree: Node3D = spot[0]
	p.global_position = spot[1] + Vector3.UP * 0.1
	await _frames(10)
	_look_at(tree.global_position + Vector3.UP * 1.3)
	p.draw_tool(ItemDB.AXE)
	await _frames(20)
	await _shot("07_axe_at_tree")
	var wt: Node = B.tools
	var path: String = wt.tree_path(tree)
	# the first chop with a real mouse swing (the swing runs at 30 fps game time, ~25 rendered frames under llvmpipe);
	# the rest straight through WorldTools so the render does not take minutes (headless tests swing every hit)
	var hits := [0]
	wt.tree_chopped.connect(func(_p: String, k: int, _n: int) -> void: hits[0] = k)
	Input.action_press("fire")
	var t0 := Time.get_ticks_msec()
	while hits[0] < 1 and Time.get_ticks_msec() - t0 < 120000:
		_look_at(tree.global_position + Vector3.UP * 1.3)
		await _frames(1)
	Input.action_release("fire")
	while not wt.felled.has(path) and Time.get_ticks_msec() - t0 < 180000:
		wt.request_chop(tree, tree.global_position + Vector3.UP * 1.2)
		await _frames(1)
	Engine.time_scale = 0.12   # slow the fall down for the side-view frame
	print("INFO  real-swing chop registered=%s felled=%s" % [str(hits[0] >= 1), str(wt.felled.has(path))])
	print("INFO  felled=%s" % str(wt.felled.has(path)))
	# side view of the fall: a free camera 12 m off to the side with a clear line to the tree
	var cam := _side_cam(tree, spot[1])
	await _frames(20)
	await _shot("08_tree_falling")
	Engine.time_scale = 1.0
	var t1 := Time.get_ticks_msec()
	while tree.visible and Time.get_ticks_msec() - t1 < 20000:
		await _frames(5)
	await _shot("09_tree_gone_stump")
	cam.current = false
	p.camera.current = true
	cam.queue_free()
	# third person holds
	p.set_third_person(true)
	p.global_position = spot[1] + Vector3(2, 0.1, 2)
	p.draw_tool(ItemDB.AXE)
	p.look_pitch = 0.0
	p.head.rotation_degrees.x = 0.0
	await _frames(20)
	await _shot("10_third_person_axe")
	var fc := _front_cam()
	await _frames(10)
	await _shot("10b_axe_held_front_view")
	fc.current = false
	p._tp_camera.current = true
	p.draw_tool(ItemDB.HAMMER)
	await _frames(20)
	await _shot("11_third_person_hammer")
	fc.current = true
	await _frames(10)
	await _shot("11b_hammer_held_front_view")
	fc.queue_free()
	p.set_third_person(false)
	await _frames(3)
	p.camera.current = true
	# inventory with stacks
	p.add_item("food", 13)
	p.add_item("water", 6)
	p.add_item("bandage", 4)
	await _frames(5)
	var hud = root.get_node("Hud")
	if hud.has_method("open_inventory"):
		hud.open_inventory()
	else:
		await _key(KEY_TAB)
	await _frames(15)
	await _shot("12_inventory_stacked_food_water")


func _w2() -> void:
	var hung: Array = get_nodes_in_group("hung_tool")
	print("INFO  hung tools: %d" % hung.size())
	if not hung.is_empty():
		var h: Node3D = hung[0]
		var board_fwd: Vector3 = h.global_transform.basis.z.normalized()
		var stand: Vector3 = h.global_position + board_fwd * 1.4
		stand.y = h.global_position.y - 1.2
		p.global_position = stand
		await _frames(10)
		_look_at(h.global_position)
		await _frames(20)
		_look_at(h.global_position)
		await _frames(10)
		await _shot("20_w2_tool_wall_take_prompt")
	var spot := _tree_spot()
	if spot.is_empty():
		return
	var tree: Node3D = spot[0]
	p.global_position = spot[1] + Vector3.UP * 0.1
	await _frames(10)
	_look_at(tree.global_position + Vector3.UP * 1.3)
	p.draw_tool(ItemDB.AXE)
	await _frames(20)
	await _shot("21_w2_axe_at_tree")
	var wt: Node = B.tools
	var path: String = wt.tree_path(tree)
	# the first chop with a real mouse swing (the swing runs at 30 fps game time, ~25 rendered frames under llvmpipe);
	# the rest straight through WorldTools so the render does not take minutes (headless tests swing every hit)
	var hits := [0]
	wt.tree_chopped.connect(func(_p: String, k: int, _n: int) -> void: hits[0] = k)
	Input.action_press("fire")
	var t0 := Time.get_ticks_msec()
	while hits[0] < 1 and Time.get_ticks_msec() - t0 < 120000:
		_look_at(tree.global_position + Vector3.UP * 1.3)
		await _frames(1)
	Input.action_release("fire")
	while not wt.felled.has(path) and Time.get_ticks_msec() - t0 < 180000:
		wt.request_chop(tree, tree.global_position + Vector3.UP * 1.2)
		await _frames(1)
	Engine.time_scale = 0.12   # slow the fall down for the side-view frame
	print("INFO  real-swing chop registered=%s felled=%s" % [str(hits[0] >= 1), str(wt.felled.has(path))])
	var cam := _side_cam(tree, spot[1])
	await _frames(20)
	await _shot("22_w2_tree_falling")
	Engine.time_scale = 1.0
	var t1 := Time.get_ticks_msec()
	while tree.visible and Time.get_ticks_msec() - t1 < 20000:
		await _frames(5)
	await _shot("23_w2_tree_gone_stump")

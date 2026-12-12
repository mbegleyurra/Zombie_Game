extends SceneTree
## Owner Round 7: "You can pick up the axe, and you can chop down trees for planks. You could pick up the hammer so
## that you can build, which means that the player cannot build without the hammer in their hand."
## In the real main scene of one world (arg 1 = classic, 2 = Dead Acres 2):
##   hammer: B without a hammer stays off with the message; a picked-up hammer lands on the belt (quick slot) and B
##   takes it out and enters build mode; drawing a gun drops build mode; the host refuses placing / removing for a
##   player without the hammer in hand; dev mode's item kit includes hammer + axe
##   R: rotates the ghost in build mode (no reload) and reloads the gun out of build mode
##   axe: chopping the nearest tree with real swings fells it after chops_needed hits, the chopper gets planks, the
##   tree loses its collision, leaves a stump, is hidden after the fall and is in WorldTools.felled (late-join state)
##   loot: hammers / axes are in the world's containers (and, in world 2, on the hardware / fire-station tool walls,
##   which can be taken with E); a hammer within reach of the spawn
## Run: godot --headless --path . --script res://tests/t_tools_axe_hammer.gd -- 1     (and -- 2)

const FullKit := preload("res://tests/full_kit.gd")   ## the old every-gun kit (players now start with their character kit)
const ItemDB := preload("res://scripts/world/item_db.gd")
const WorldTools := preload("res://scripts/world/world_tools.gd")

var fails := 0
var world_id := 1


func check(cond: bool, label: String) -> void:
	if cond:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label)


func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	if a.size() > 0 and a[0].is_valid_int():
		world_id = int(a[0])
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


## Turns the player to look at `target` (yaw on the body, pitch on the head).
func _look_at(p: Node3D, target: Vector3) -> void:
	var pos := p.global_position
	p.rotation.y = atan2(-(target.x - pos.x), -(target.z - pos.z))
	var eye: Vector3 = p.camera.global_position
	p.look_pitch = rad_to_deg(atan2(target.y - eye.y, Vector2(target.x - eye.x, target.z - eye.z).length()))
	p.head.rotation_degrees.x = p.look_pitch


func _run() -> void:
	var net = root.get_node("Net")
	var B = root.get_node("Building")
	var dev = root.get_node_or_null("DevMode")
	net.world_id = world_id
	check(net.host_solo(31560 + world_id) == OK, "host_solo (world %d)" % world_id)
	var main: Node = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	current_scene = main
	await _frames(40)
	var p = net.players.get(1)
	var world: Node = main.get("world")
	check(p != null and world != null and int(world.world_id) == world_id, "player + world %d loaded" % world_id)
	if p == null or world == null:
		quit(1)
		return
	FullKit.apply(p)   # the quick-slot / build checks below were written for the old kit (backpack, pistol, planks)
	var sp = get_first_node_in_group("spawner")
	if sp != null:
		sp.enabled = false
		sp.kill_all()
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	var captured := Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
	var wt: Node = B.tools
	check(wt != null and wt.get_path() == NodePath("/root/Building/WorldTools"), "WorldTools at /root/Building/WorldTools")
	var spawn: Vector3 = p.global_position

	# ------------------------------------------------------------ loot: tools in the world
	var hammers := 0
	var axes := 0
	var near_hammer := INF
	for c in get_nodes_in_group("loot_container"):
		for it in (c.get("contents") as Array):
			var id := str((it as Dictionary).get("id", ""))
			if id == ItemDB.HAMMER:
				hammers += 1
				near_hammer = minf(near_hammer, (c as Node3D).global_position.distance_to(spawn))
			elif id == ItemDB.AXE:
				axes += 1
	var hung: Array = get_nodes_in_group("hung_tool")
	var hung_h := 0
	for h in hung:
		if str(h.item_id) == ItemDB.HAMMER:
			hung_h += 1
			near_hammer = minf(near_hammer, (h as Node3D).global_position.distance_to(spawn))
	print("INFO  world %d: containers hold %d hammers, %d axes; %d tools on tool walls (%d hammers); nearest hammer %.0f m from spawn" % [world_id, hammers, axes, hung.size(), hung_h, near_hammer])
	check(hammers >= 5 and axes >= 5, "hammers (%d) and axes (%d) are found in the world's containers" % [hammers, axes])
	check(near_hammer < 400.0, "a hammer within 400 m of the spawn (%.0f m)" % near_hammer)
	if world_id == 2:
		check(hung.size() >= 4 and hung_h >= 2, "world 2 tool walls: hung hammers / axes can be taken (%d)" % hung.size())
		if not hung.is_empty():
			# real aim: stand in front of a hung tool and look at it -> the interact prompt is "Take ..."
			var seen := 0
			var tried := 0
			for hh in hung.slice(0, 12):
				var hn := hh as Node3D
				for sgn in [1.0, -1.0]:
					var fwd: Vector3 = hn.global_transform.basis.z.normalized() * sgn
					fwd.y = 0.0
					var stand: Vector3 = hn.global_position + fwd.normalized() * 1.3
					stand.y = world.get_height(stand.x, stand.z) if world.get_height(stand.x, stand.z) > hn.global_position.y - 3.0 else hn.global_position.y - 1.3
					p.global_position = stand
					p.velocity = Vector3.ZERO
					await _frames(2)
					_look_at(p, hn.global_position)
					await _frames(2)
					tried += 1
					var tgt = p._hover_target()
					if tgt == hh:
						seen += 1
						break
					elif sgn < 0.0:
						var q := PhysicsRayQueryParameters3D.create(p.camera.global_position, hn.global_position, 0xFFFFFFFF, [p.get_rid()])
						var res: Dictionary = p.get_world_3d().direct_space_state.intersect_ray(q)
						print("INFO  hung %s: ray hits %s" % [hn.get_path(), str(res.get("collider")) if not res.is_empty() else "nothing"])
			check(seen >= 8, "looking at a hung tool from in front gives its 'Take' prompt (%d of 12)" % seen)
			var h: Node = hung[0]
			var item := str(h.item_id)
			var had: bool = p.carries_tool(item)
			check(str(h.get_prompt()).begins_with("Take "), "tool-wall prompt '%s'" % h.get_prompt())
			var ok: bool = h.interact(p)
			await _frames(2)
			var holder := h.get_parent() as Node3D
			check(ok and p.carries_tool(item) and not holder.visible and wt.taken.size() == 1 and not had or (had and ok),
				"E on a hung %s puts it in the inventory and it is gone from the wall" % item)
			if item == ItemDB.HAMMER:
				p.remove_item(item, 1)
			else:
				p.remove_item(item, 1)

	# ------------------------------------------------------------ hammer gate
	p.quick_slots = ["food", "water", ""]
	check(not p.carries_tool(ItemDB.HAMMER), "spawn kit has no hammer (it is found in the world)")
	var msgs: Array = []
	B.build_rejected.connect(func(r: String) -> void: msgs.append(r))
	await _key(KEY_B)
	await _frames(2)
	check(not B.build_mode and msgs.has(B.NEED_HAMMER), "B without a hammer: no build mode, '%s'" % B.NEED_HAMMER)
	var pk0: int = p.count_item("planks")
	var probe_key := Vector4i(floori(p.global_position.x / B.CELL) + 2, roundi(p.global_position.y / B.YSTEP), floori(p.global_position.z / B.CELL), B.SLOT_FLOOR)
	msgs.clear()
	B.request_place("floor", probe_key)
	await _frames(2)
	check(not B.slots.has(probe_key) and msgs.has(B.NEED_HAMMER) and p.count_item("planks") == pk0, "host refuses a piece from a player without the hammer in hand")
	var notes: Array = []
	p.notice.connect(func(t: String) -> void: notes.append(t))
	check(p.add_item(ItemDB.HAMMER, 1), "picked up a hammer")
	check(p.quick_slots[2] == ItemDB.HAMMER, "the hammer goes on the belt: quick slot 7 (%s)" % str(p.quick_slots))
	check(notes.size() > 0 and str(notes[-1]).contains("press 7"), "toast tells how to take it in hand ('%s')" % (str(notes[-1]) if notes.size() > 0 else ""))
	var hs: Array = root.get_node("Hud").hotbar_state()
	check(hs.size() >= 7 and str(hs[6]["id"]) == ItemDB.HAMMER and str(hs[6]["text"]) == "", "hotbar slot 7 shows the hammer (no count)")
	p.hotbar_select(3)   # pistol in hand
	await _frames(2)
	check(p.hand_gun() != "" and p.hand_tool == "", "pistol in hand")
	await _key(KEY_B)
	await _frames(3)
	check(B.build_mode and p.hand_tool == ItemDB.HAMMER and p.hand_gun() == "", "B with a carried hammer: takes it out and enters build mode")
	check(p.hotbar_active() == 7, "hotbar highlights slot 7 (hammer in hand)")
	# R rotates, does not reload
	var r0: int = B.build_rot
	await _key(KEY_R)
	await _frames(2)
	check(B.build_rot == (r0 + 1) % 4 and p.weapons.state != p.weapons.State.RELOADING, "R in build mode rotates the piece (rot %d -> %d), no reload" % [r0, B.build_rot])
	B.build_rot = 0
	msgs.clear()
	B.request_place("floor", probe_key)
	await _frames(3)
	check(B.slots.has(probe_key), "with the hammer in hand the floor is placed")
	# drawing a gun ends build mode
	p.hotbar_select(3)
	await _frames(3)
	check(not B.build_mode and p.hand_gun() != "", "drawing a gun switches build mode off")
	var fid: int = int(B.slots.get(probe_key, 0))
	B.request_remove(fid)
	await _frames(2)
	check(B.pieces.has(fid), "host refuses taking a piece down without the hammer in hand")
	p.draw_tool(ItemDB.HAMMER)
	await _frames(2)
	var pk1: int = p.count_item("planks")
	B.request_remove(fid)
	await _frames(3)
	check(not B.pieces.has(fid) and p.count_item("planks") == pk1 + 3, "with the hammer: taken down, all 3 planks back")
	# R reloads out of build mode
	p.hotbar_select(3)
	await _frames(30)
	var wc = p.weapons
	if wc.slots.size() > 0 and wc.current_slot >= 0:
		wc.slots[wc.current_slot]["mag"] = 1
		wc.state = wc.State.READY
		await _key(KEY_R)
		await _frames(2)
		check(wc.state == wc.State.RELOADING, "R out of build mode reloads the gun")
		wc.cancel_reload()
	# dev mode kit
	if dev != null and dev.has_method("give_items"):
		p.remove_item(ItemDB.HAMMER, 1)
		dev.set_enabled(true)
		dev.give_items()
		await _frames(2)
		check(p.carries_tool(ItemDB.HAMMER) and p.carries_tool(ItemDB.AXE), "dev mode item kit includes hammer and axe")
		dev.set_enabled(false)
	else:
		p.add_item(ItemDB.AXE, 1)

	# ------------------------------------------------------------ axe: chop a tree
	if not p.carries_tool(ItemDB.AXE):
		p.add_item(ItemDB.AXE, 1)
	var trees: Array = []
	for n in world.find_children("*", "Node3D", true, false):
		if str(n.get_meta("kind", "")) == "tree" and (n as Node3D).visible and n.find_child("Body", true, false) != null:
			trees.append(n)
	check(trees.size() > 50, "world %d has choppable trees (%d)" % [world_id, trees.size()])
	trees.sort_custom(func(a, b) -> bool: return (a as Node3D).global_position.distance_squared_to(spawn) < (b as Node3D).global_position.distance_squared_to(spawn))
	var tree: Node3D = null
	var stand := Vector3.ZERO
	for t in trees.slice(0, 40):
		var tp: Vector3 = (t as Node3D).global_position
		for k in 8:
			var a := TAU * k / 8.0
			var c := tp + Vector3(cos(a), 0.0, sin(a)) * 1.25
			c.y = world.get_height(c.x, c.z)
			if absf(c.y - tp.y) < 0.6:
				tree = t
				stand = c
				break
		if tree != null:
			break
	check(tree != null, "found a tree to chop")
	if tree != null:
		var path: String = wt.tree_path(tree)
		var need: int = WorldTools.chops_needed(tree)
		var give: int = WorldTools.planks_for(tree)
		p.global_position = stand + Vector3.UP * 0.1
		p.velocity = Vector3.ZERO
		await _frames(10)
		_look_at(p, tree.global_position + Vector3.UP * 1.2)
		check(p.draw_tool(ItemDB.AXE) and p.hand_tool == ItemDB.AXE, "axe in hand")
		await _frames(20)
		var planks0: int = p.count_item("planks")
		var chops := [0]
		wt.tree_chopped.connect(func(_p: String, n: int, _need: int) -> void: chops[0] = n)
		var swings := 0
		var t0 := Time.get_ticks_msec()
		if captured:
			Input.action_press("fire")
		while not wt.felled.has(path) and Time.get_ticks_msec() - t0 < 30000:
			_look_at(p, tree.global_position + Vector3.UP * 1.2)
			if not captured and p.melee.swing():
				swings += 1
			await physics_frame
		Input.action_release("fire")
		print("INFO  chopped %s (h %.1f m) in %d hits (need %d), real-input swings=%s" % [path, WorldTools.tree_height(tree), chops[0], need, str(captured)])
		check(wt.felled.has(path) and chops[0] == need, "tree felled after %d axe hits (need %d)" % [chops[0], need])
		await _frames(3)
		check(p.count_item("planks") == planks0 + give, "chopper got %d planks (%d -> %d)" % [give, planks0, p.count_item("planks")])
		var body := tree.find_child("Body", true, false) as CollisionObject3D
		check(body != null and body.collision_layer == 0, "felled tree has no collision")
		var stump := tree.get_parent().get_node_or_null(str(tree.name) + "_Stump")
		check(stump != null, "a stump is left at the base")
		var t1 := Time.get_ticks_msec()
		while tree.visible and Time.get_ticks_msec() - t1 < 15000:
			await physics_frame
		check(not tree.visible, "the fallen tree is gone after it fell (%.1f s)" % ((Time.get_ticks_msec() - t1) / 1000.0))
		# a second, instant application (late join / reload) of the same state does nothing twice
		wt._applied.clear()
		wt._apply_pending()
		check(wt.felled.size() == 1 and not tree.visible, "felled state re-applies cleanly (late join path)")
	print("RESULT  failures=%d" % fails)
	quit(1 if fails > 0 else 0)

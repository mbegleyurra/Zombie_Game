extends SceneTree
## Owner Round 7: (1) taking a base piece down returns its FULL cost to the inventory, (2) R rotates the piece being
## built. Two processes in the real main scene (classic world):
##  host, alone:  every piece kind refunds its whole cost (incl. stairs, chest, assembler, core); a non-empty chest
##                is refused ("Empty the chest first"); R turns the ghost; rotation per kind (walls/windows/barricades
##                flip, doors flip + swap the hinge, bench pieces and floors turn 90 degrees, stairs turn their climb
##                direction); colliders turn with the piece (ray probe on a rotated chest); snapshot carries rot and a
##                rebuild from it restores every piece's yaw; a tree felled before the client joins
##  client (late joiner): gets every piece with its rot + matching yaw and the felled tree gone; without the hammer
##                its place request is refused; with it, places a rotated barricade (host stores rot 1); taking it down
##                refunds 2 planks + 1 scrap into the CLIENT's inventory; taking down the host's wall refunds 4 planks to
##                the client (the remover); its axe fells a tree on the host too and the planks land in its inventory
## Run: godot --headless --path . --script res://tests/t_build_refund_rotate.gd          (host; launches the client)

const ItemDB := preload("res://scripts/world/item_db.gd")
const WorldTools := preload("res://scripts/world/world_tools.gd")
const PORT := 17961   # unusual port: other sessions run MP tests concurrently

var role := "host"
var fails := 0
var net: Node
var B: Node
var main: Node
var reports := {}


func check(cond: bool, label: String) -> void:
	print("[%s] %s  %s" % [role, "PASS" if cond else "FAIL", label])
	if not cond:
		fails += 1


func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	if a.size() > 0:
		role = a[0]
	_run.call_deferred()


func _frames(n: int) -> void:
	for _i in n:
		await physics_frame


func _wait_for(cond: Callable, timeout_ms: int) -> bool:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < timeout_ms:
		if cond.call():
			return true
		await create_timer(0.1).timeout
	return cond.call()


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


func _run() -> void:
	net = root.get_node("Net")
	B = root.get_node("Building")
	net.world_id = 1
	if role == "host":
		await _host()
	else:
		await _client()


func _load_main() -> Node:
	main = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	current_scene = main
	await _frames(30)
	var sp = get_first_node_in_group("spawner")
	if sp != null:
		sp.enabled = false
		if sp.has_method("kill_all"):
			sp.kill_all()
	return main.get("world")


## Trees with flat standing room 1.25 m from the trunk, nearest the world's first spawn first (same list on every peer).
func _tree_spots(world: Node, n: int) -> Array:
	var spawn: Vector3 = world.get_spawn_point(0)
	var trees: Array = []
	for t in world.find_children("*", "Node3D", true, false):
		if str(t.get_meta("kind", "")) == "tree" and t.find_child("Body", true, false) != null:
			trees.append(t)
	trees.sort_custom(func(a, b) -> bool: return (a as Node3D).global_position.distance_squared_to(spawn) < (b as Node3D).global_position.distance_squared_to(spawn))
	var out: Array = []
	for t in trees.slice(0, 60):
		var tp: Vector3 = (t as Node3D).global_position
		for k in 8:
			var a := TAU * k / 8.0
			var c := tp + Vector3(cos(a), 0.0, sin(a)) * 1.25
			c.y = world.get_height(c.x, c.z)
			if absf(c.y - tp.y) < 0.6:
				out.append([t, c])
				break
		if out.size() >= n:
			break
	return out


## Stand next to `tree`, axe in hand, and chop until it falls (host validates every hit).
func _chop(p: Node3D, tree: Node3D, stand: Vector3) -> void:
	p.global_position = stand + Vector3.UP * 0.1
	p.velocity = Vector3.ZERO
	p.draw_tool(ItemDB.AXE)
	await _frames(15)
	var wt: Node = B.tools
	var path: String = wt.tree_path(tree)
	var t0 := Time.get_ticks_msec()
	while not wt.felled.has(path) and Time.get_ticks_msec() - t0 < 20000:
		wt.request_chop(tree, tree.global_position + Vector3.UP * 1.1)
		await create_timer(0.25).timeout


func _host() -> void:
	net.client_report.connect(func(_from: int, msg: String) -> void:
		print("[host] client says: ", msg)
		reports[msg.get_slice(":", 0)] = msg)
	check(net.host(PORT, 4321) == OK, "host() ok")
	var world: Node = await _load_main()
	var p = net.players.get(1)
	check(p != null and world != null, "host player + classic world")
	if p == null:
		quit(1)
		return
	p.add_item("planks", 300)
	p.add_item("scrap", 200)
	p.add_item(ItemDB.HAMMER, 1)
	p.add_item(ItemDB.AXE, 1)
	p.draw_tool(ItemDB.HAMMER)
	await _frames(3)
	var rej: Array = []
	B.build_rejected.connect(func(r: String) -> void: rej.append(r))
	var base_pos: Vector3 = p.global_position
	var gx := floori(base_pos.x / B.CELL)
	var gz := floori(base_pos.z / B.CELL) - 3
	var yk := roundi(base_pos.y / B.YSTEP)

	# ---------------------------------------------------------------- full refund, every kind
	var bad: Array = []
	var col := 0
	for kind in B.KINDS:
		var slot: int = B.SLOT_EDGE_X
		match str(B.DEFS[kind]["slot"]):
			"floor":
				slot = B.SLOT_FLOOR
			"bench":
				slot = B.SLOT_BENCH
			"stair":
				slot = 4
		var key := Vector4i(gx, yk, gz + 2, slot)   # each piece is taken down before the next goes up here
		var pl0: int = p.count_item("planks")
		var sc0: int = p.count_item("scrap")
		B.request_place(kind, key, 0)
		await _frames(3)
		var id: int = int(B.slots.get(key, 0))
		var cost: Dictionary = B.DEFS[kind]["cost"]
		var spent_ok: bool = id != 0 and pl0 - p.count_item("planks") == int(cost.get("planks", 0)) and sc0 - p.count_item("scrap") == int(cost.get("scrap", 0))
		B.request_remove(id)
		await _frames(3)
		var back_ok: bool = not B.pieces.has(id) and p.count_item("planks") == pl0 and p.count_item("scrap") == sc0
		if not (spent_ok and back_ok):
			bad.append("%s(placed=%s planks %d->%d scrap %d->%d)" % [kind, str(id != 0), pl0, p.count_item("planks"), sc0, p.count_item("scrap")])
	check(bad.is_empty(), "every piece kind (%d) refunds its full cost when taken down %s" % [B.KINDS.size(), str(bad)])
	var notes: Array = []
	p.notice.connect(func(t: String) -> void: notes.append(t))
	var wk := Vector4i(gx, yk, gz + 2, B.SLOT_EDGE_X)
	B.request_place("barricade", wk, 0)
	await _frames(3)
	B.request_remove(int(B.slots.get(wk, 0)))
	await _frames(3)
	check(notes.size() > 0 and str(notes[-1]).contains("+2 Wood Planks") and str(notes[-1]).contains("+1 Scrap Metal"),
		"refund toast names what came back ('%s')" % (str(notes[-1]) if notes.size() > 0 else ""))
	# a chest with something in it cannot be taken down (its contents would vanish)
	var ck := Vector4i(gx + 1, yk, gz + 2, B.SLOT_BENCH)
	B.request_place("chest", ck, 0)
	await _frames(3)
	var cid: int = int(B.slots.get(ck, 0))
	B.base.request_deposit(cid, "planks", 5)
	await _frames(2)
	rej.clear()
	B.request_remove(cid)
	await _frames(2)
	check(B.pieces.has(cid) and rej.has("Empty the chest first"), "a chest with items in it is not taken down ('Empty the chest first')")
	B.base.request_withdraw(cid, "planks", 5)
	await _frames(2)
	B.request_remove(cid)
	await _frames(2)
	check(not B.pieces.has(cid), "emptied chest comes down")

	# ---------------------------------------------------------------- rotation
	var gy0 := 0.0
	var keys := {
		"wall": Vector4i(gx, yk, gz, B.SLOT_EDGE_X), "window": Vector4i(gx + 1, yk, gz, B.SLOT_EDGE_X),
		"door": Vector4i(gx + 2, yk, gz, B.SLOT_EDGE_X), "chest": Vector4i(gx, yk, gz + 1, B.SLOT_BENCH),
		"floor": Vector4i(gx + 1, yk, gz + 1, B.SLOT_FLOOR), "workbench": Vector4i(gx + 2, yk, gz + 1, B.SLOT_BENCH),
	}
	var rots := {"wall": 1, "window": 1, "door": 3, "chest": 1, "floor": 2, "workbench": 3}
	for kind in keys:
		B.request_place(kind, keys[kind], int(rots[kind]))
	await _frames(4)
	var yaw_ok := true
	for kind in keys:
		var id: int = int(B.slots.get(keys[kind], 0))
		if id == 0 or int(B.pieces[id]["rot"]) != int(rots[kind]):
			yaw_ok = false
			print("   ", kind, " id ", id)
			continue
		var want: float = B.key_yaw(keys[kind]) + (PI * (int(rots[kind]) % 2) if B.DEFS[kind]["slot"] == "edge" else PI * 0.5 * int(rots[kind]))
		var got: float = (B.pieces[id]["node"] as Node3D).rotation.y
		if absf(wrapf(got - want, -PI, PI)) > 0.01:
			yaw_ok = false
			print("   ", kind, " yaw ", got, " want ", want)
	check(yaw_ok, "pieces keep their R orientation: walls/windows flipped, door flipped, chest/workbench/floor turned")
	var did: int = int(B.slots.get(keys["door"], 0))
	var dnode: Node3D = B.pieces[did]["node"]
	var hinge := dnode.get_node("Hinge") as Node3D
	check(float(dnode.get_meta("hinge_sign")) < 0.0 and hinge.position.x > 0.5, "door rot 3: hinge on the other jamb (x %.2f)" % hinge.position.x)
	p.global_position = B.key_position(keys["door"]) + Vector3(0, 0.2, 2.0)
	await _frames(3)
	B.request_toggle(did)
	await _frames(30)
	p.global_position = base_pos
	await _frames(3)
	check(hinge.rotation.y > 1.0, "mirrored door swings open the other way (%.2f rad)" % hinge.rotation.y)
	# collider turns with the chest: a point 0.5 m off its centre along the slot's z is inside only when turned
	var chest_id: int = int(B.slots.get(keys["chest"], 0))
	var cpos: Vector3 = B.key_position(keys["chest"])
	var space := (B as Node3D).get_world_3d().direct_space_state
	var hit_rot := space.intersect_ray(PhysicsRayQueryParameters3D.create(cpos + Vector3(0, 3, 0.5), cpos + Vector3(0, -1, 0.5)))
	var hit_x := space.intersect_ray(PhysicsRayQueryParameters3D.create(cpos + Vector3(0.5, 3, 0), cpos + Vector3(0.5, -1, 0)))
	var on_chest := func(h: Dictionary) -> bool: return not h.is_empty() and B._piece_id_of(h["collider"]) == chest_id
	check(on_chest.call(hit_rot) and not on_chest.call(hit_x), "turned chest collides along z (long side), not x (hit z=%s x=%s)" % [str(on_chest.call(hit_rot)), str(on_chest.call(hit_x))])
	# stairs: R turns the climb direction
	var fake := {"position": B.key_position(Vector4i(gx + 5, yk, gz, 0)), "normal": Vector3.UP, "collider": null, "from": B.key_position(Vector4i(gx + 5, yk, gz + 3, 0)) + Vector3.UP}
	B.build_rot = 0
	var s0: Vector4i = B._compute_key(fake, "stairs")
	B.build_rot = 1
	var s1: Vector4i = B._compute_key(fake, "stairs")
	B.build_rot = 0
	check(s1.w == 4 + posmod(s0.w - 4 + 1, 4), "R turns the stairs a quarter (slot %d -> %d)" % [s0.w, s1.w])
	B.request_place("stairs", s1)
	await _frames(3)
	check(B.slots.has(s1), "turned stairs placed")
	# ghost: R in build mode turns the ghost
	p.look_pitch = -50.0
	p.head.rotation_degrees.x = -50.0
	B.select_kind("chest")
	B.set_build_mode(true)
	await _frames(3)
	var gy_a: float = B._ghost.rotation.y if B._ghost != null else 999.0
	await _key(KEY_R)
	await _frames(3)
	var gy_b: float = B._ghost.rotation.y if B._ghost != null else 999.0
	check(B._ghost != null and B._ghost.visible and absf(absf(wrapf(gy_b - gy_a, -PI, PI)) - PI * 0.5) < 0.01, "R turns the chest ghost 90 degrees (%.2f -> %.2f)" % [gy_a, gy_b])
	B.set_build_mode(false)
	B.build_rot = 0
	# snapshot carries rot; rebuilding from it restores the yaw
	var snap: Array = B.snapshot()
	var has_rot := true
	for e in snap:
		has_rot = has_rot and (e as Array).size() == 6
	var yaws := {}
	for id in B.pieces:
		yaws[id] = (B.pieces[id]["node"] as Node3D).rotation.y
	for id in B.pieces.keys():
		B._drop_piece(id)
	await _frames(2)
	B._rpc_full_sync(snap)
	await _frames(2)
	var same: bool = B.pieces.size() == yaws.size()
	for id in yaws:
		same = same and B.pieces.has(id) and absf(wrapf((B.pieces[id]["node"] as Node3D).rotation.y - float(yaws[id]), -PI, PI)) < 0.01
	check(has_rot and same, "snapshot entries carry rot; rebuilt pieces have the same yaw (%d pieces)" % yaws.size())

	# ---------------------------------------------------------------- tree felled before the client joins
	var spots: Array = _tree_spots(world, 2)
	check(spots.size() == 2, "two choppable trees near the spawn")
	var t_host: Node3D = spots[0][0]
	var p_host: String = B.tools.tree_path(t_host)
	await _chop(p, t_host, spots[0][1])
	check(B.tools.felled.has(p_host), "host felled %s" % p_host)
	p.global_position = base_pos
	p.draw_tool(ItemDB.HAMMER)
	await _frames(5)

	# ---------------------------------------------------------------- client
	var pid := OS.create_process(OS.get_executable_path(), ["--headless", "--path", ProjectSettings.globalize_path("res://"),
		"--script", "res://tests/t_build_refund_rotate.gd", "--", "client"])
	check(pid > 0, "client launched")
	var ok: bool = await _wait_for(func() -> bool: return net.players.size() == 2, 60000)
	check(ok, "client joined")
	await _wait_for(func() -> bool: return reports.has("sync") or reports.has("fail"), 60000)
	check(str(reports.get("sync", "")).contains("rot_ok=true"), "late joiner has every piece with its rot and yaw (%s)" % str(reports.get("sync", reports.get("fail", "none"))))
	check(str(reports.get("sync", "")).contains("tree_gone=true"), "late joiner sees the tree felled before it joined as gone")
	await _wait_for(func() -> bool: return reports.has("nohammer") or reports.has("fail"), 30000)
	check(str(reports.get("nohammer", "")).contains(B.NEED_HAMMER), "client without a hammer is refused (%s)" % str(reports.get("nohammer", "none")))
	var bk := Vector4i(gx + 3, yk, gz + 3, B.SLOT_EDGE_Z)
	await _wait_for(func() -> bool: return B.slots.has(bk) or reports.has("fail"), 30000)
	var bid: int = int(B.slots.get(bk, 0))
	check(bid != 0 and int(B.pieces[bid]["rot"]) == 1 and str(B.pieces[bid]["kind"]) == "barricade", "client's turned barricade arrives with rot 1 on the host")
	await _wait_for(func() -> bool: return reports.has("refund") or reports.has("fail"), 30000)
	check(str(reports.get("refund", "")).contains("planks=+2 scrap=+1"), "client took its barricade down: +2 planks +1 scrap in the CLIENT's inventory (%s)" % str(reports.get("refund", "none")))
	await _wait_for(func() -> bool: return reports.has("refund_wall") or reports.has("fail"), 30000)
	check(str(reports.get("refund_wall", "")).contains("planks=+4"), "client took the host's wall down: the 4 planks go to the client (%s)" % str(reports.get("refund_wall", "none")))
	check(not B.slots.has(keys["wall"]), "host's wall is gone on the host")
	await _wait_for(func() -> bool: return reports.has("chop") or reports.has("fail"), 60000)
	var t_cli: Node3D = spots[1][0]
	var p_cli: String = B.tools.tree_path(t_cli)
	check(B.tools.felled.has(p_cli), "the client's axe felled %s on the host" % p_cli)
	check(str(reports.get("chop", "")).contains("planks=+%d" % WorldTools.planks_for(t_cli)), "the planks went to the client (%s)" % str(reports.get("chop", "none")))
	await create_timer(1.0).timeout
	if pid > 0 and OS.is_process_running(pid):
		OS.kill(pid)
	print("RESULT  failures=%d" % fails)
	quit(1 if fails > 0 else 0)


func _client() -> void:
	var state := {"welcome": false}
	net.world_seed_received.connect(func(_s: int) -> void: state["welcome"] = true)
	if net.join("127.0.0.1", PORT) != OK:
		quit(1)
		return
	await _wait_for(func() -> bool: return state["welcome"], 60000)
	var world: Node = await _load_main()
	var ok: bool = await _wait_for(func() -> bool: return net.get_local_player() != null, 60000)
	if not ok:
		net.report("fail:no local player")
		await create_timer(1.0).timeout
		quit(1)
		return
	var me = net.get_local_player()
	await create_timer(2.0).timeout
	# ---- late join state
	var rot_ok: bool = B.pieces.size() > 0
	var kinds := []
	for id in B.pieces:
		var info: Dictionary = B.pieces[id]
		var want: float = B.piece_yaw(info["key"], int(info.get("rot", 0)))
		kinds.append("%s/%d" % [info["kind"], int(info.get("rot", 0))])
		if absf(wrapf((info["node"] as Node3D).rotation.y - want, -PI, PI)) > 0.01:
			rot_ok = false
	var rots := 0
	for id in B.pieces:
		if int(B.pieces[id].get("rot", 0)) != 0:
			rots += 1
	rot_ok = rot_ok and rots >= 5
	var spots: Array = _tree_spots(world, 2)
	var t0: Node3D = spots[0][0] if spots.size() > 0 else null
	var body := t0.find_child("Body", true, false) as CollisionObject3D if t0 != null else null
	var gone: bool = t0 != null and not t0.visible and body != null and body.collision_layer == 0
	net.report("sync:rot_ok=%s tree_gone=%s pieces=%s" % [str(rot_ok), str(gone), " ".join(kinds)])
	# ---- no hammer: refused
	var rej: Array = []
	B.build_rejected.connect(func(r: String) -> void: rej.append(r))
	me.add_item("planks", 60)
	me.add_item("scrap", 20)
	await create_timer(1.0).timeout
	var pos: Vector3 = me.global_position
	var hp: Vector3 = net.players[1].global_position
	# walk over to the host's base (the pieces are within reach of the host's start)
	me.global_position = hp + Vector3(0, 0.2, 0)
	await create_timer(1.0).timeout
	var gx := floori(hp.x / B.CELL)
	var gz := floori(hp.z / B.CELL) - 3
	var yk := roundi(hp.y / B.YSTEP)
	var bk := Vector4i(gx + 3, yk, gz + 3, B.SLOT_EDGE_Z)
	B.request_place("barricade", bk, 1)
	await _wait_for(func() -> bool: return not rej.is_empty(), 5000)
	net.report("nohammer:%s placed=%s" % [str(rej), str(B.slots.has(bk))])
	# ---- with the hammer
	me.add_item(ItemDB.HAMMER, 1)
	me.draw_tool(ItemDB.HAMMER)
	await create_timer(1.0).timeout   # hand_tool replicates to the host
	B.request_place("barricade", bk, 1)
	await _wait_for(func() -> bool: return B.slots.has(bk), 8000)
	await create_timer(1.0).timeout
	var pl0: int = me.count_item("planks")
	var sc0: int = me.count_item("scrap")
	B.request_remove(int(B.slots.get(bk, 0)))
	await _wait_for(func() -> bool: return not B.slots.has(bk) and me.count_item("planks") > pl0, 8000)
	await create_timer(0.5).timeout
	net.report("refund:planks=+%d scrap=+%d" % [me.count_item("planks") - pl0, me.count_item("scrap") - sc0])
	var wall_key := Vector4i(gx, yk, gz, B.SLOT_EDGE_X)
	var pl1: int = me.count_item("planks")
	B.request_remove(int(B.slots.get(wall_key, 0)))
	await _wait_for(func() -> bool: return not B.slots.has(wall_key) and me.count_item("planks") > pl1, 8000)
	await create_timer(0.5).timeout
	net.report("refund_wall:planks=+%d" % (me.count_item("planks") - pl1))
	# ---- the axe
	me.add_item(ItemDB.AXE, 1)
	var t1: Node3D = spots[1][0] if spots.size() > 1 else null
	if t1 != null:
		var pl2: int = me.count_item("planks")
		await _chop(me, t1, spots[1][1])
		await _wait_for(func() -> bool: return me.count_item("planks") > pl2, 8000)
		net.report("chop:felled=%s planks=+%d" % [str(B.tools.felled.has(B.tools.tree_path(t1))), me.count_item("planks") - pl2])
	else:
		net.report("chop:no tree")
	var t := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t < 8000:
		await create_timer(0.2).timeout
	quit(0)

extends SceneTree
## Polish-2 renders through the real game (Net.host_solo + main.tscn, world 2, Hud autoload):
##   xvfb-run -a -s '-screen 0 1280x720x24' godot --path . --resolution 1280x720 --script res://tests/r_polish2_play.gd -- /abs/out_dir
##   inv_tooltip       inventory open, mouse (real motion event) over an item: its tooltip
##   inv_context_menu  real right-click on it: the context menu, and no tooltip underneath it
##   car_zombies_*     the player drives a car, three zombies reach it and bang on it; health stays 100
## Prints RENDER_OK / RENDER_FAIL lines; exit code 1 on any failure.

var out_dir := "/tmp/polish2_play"
var fails := 0


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out_dir = args[0]
	DirAccess.make_dir_recursive_absolute(out_dir)
	_run.call_deferred()


func _save(name: String) -> void:
	await RenderingServer.frame_post_draw
	var path := "%s/%s.png" % [out_dir, name]
	root.get_viewport().get_texture().get_image().save_png(path)
	print("SAVED " + path)


func _pf(n: int) -> void:
	for _i in n:
		await physics_frame


func _frames(n: int) -> void:
	for _i in n:
		await process_frame


func _check(ok: bool, msg: String) -> void:
	if ok:
		print("RENDER_OK   " + msg)
	else:
		fails += 1
		print("RENDER_FAIL " + msg)


func _inv(hud: Node) -> Control:
	for c in hud.find_children("*", "Control", true, false):
		if c.get_script() != null and str((c.get_script() as Script).resource_path).ends_with("inventory_ui.gd"):
			return c
	return null


func _run() -> void:
	await physics_frame
	var net: Node = root.get_node_or_null("Net")
	net.world_id = 2
	net.host_solo(4243)
	var main: Node = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	current_scene = main
	await _pf(150)
	var p = net.players.get(1)
	var sp = get_first_node_in_group("spawner")
	if sp != null:
		sp.enabled = false
		sp.kill_all()
	var dn := get_first_node_in_group("day_night")
	if dn != null and dn.has_method("set_time"):
		dn.call("set_time", 12.0)
	# ---- inventory: tooltip on hover, context menu on right click, never both
	var hud = root.get_node("Hud")
	var inv := _inv(hud)
	inv.open()
	await _frames(4)
	var it: int = inv.find_item("medkit")
	if it < 0:
		it = inv.find_item("bandage")
	var v: Control = inv.slots[it]
	var at: Vector2 = v.get_global_rect().get_center()
	var mm := InputEventMouseMotion.new()
	mm.position = at
	mm.global_position = at
	root.push_input(mm)
	await _frames(4)
	_check(inv._tooltip.visible, "hovering the item shows its tooltip")
	await _save("inv_tooltip")
	var mb := InputEventMouseButton.new()
	mb.button_index = MOUSE_BUTTON_RIGHT
	mb.pressed = true
	mb.position = at
	mb.global_position = at
	root.push_input(mb)
	var mb2 := mb.duplicate()
	mb2.pressed = false
	root.push_input(mb2)
	await _frames(4)
	_check(inv._menu.visible, "right click opens the context menu (%d entries)" % inv._menu.item_count)
	_check(not inv._tooltip.visible, "the tooltip is hidden while the context menu is open")
	var mm2 := InputEventMouseMotion.new()
	mm2.position = at + Vector2(3, 2)
	mm2.global_position = at + Vector2(3, 2)
	root.push_input(mm2)
	await _frames(3)
	_check(not inv._tooltip.visible or not inv._menu.visible, "moving the mouse with the menu open does not bring the tooltip back under it")
	await _save("inv_context_menu")
	inv._menu.hide()
	inv.close(false)
	await _frames(4)
	# ---- zombies at a car with the driver inside
	var best: Node3D = null
	var bd := INF
	for c in get_nodes_in_group("vehicles"):
		var d: float = (c as Node3D).global_position.distance_to(p.global_position)
		var cp: Vector3 = (c as Node3D).global_position
		var roof := root.get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(cp + Vector3(0, 2.5, 0), cp + Vector3(0, 30, 0), 1))
		if d < bd and roof.is_empty() and str(c.get("kind")) in ["sedan", "suv", "hatchback", "sedan-sports", "police", "taxi"]:
			bd = d
			best = c
	_check(best != null, "found a car %.0f m from the spawn" % bd)
	p.global_position = best.global_position + best.global_transform.basis.x * -2.5 + Vector3(0, 0.3, 0)
	await _pf(10)
	best.interact(p)
	await _pf(20)
	_check(p.vehicle == best, "the player sits in the %s" % str(best.get("kind")))
	p.health = p.max_health
	var zs: Array = []
	var bx: Basis = best.global_transform.basis
	var sz: Vector3 = best.get("size")
	for off in [bx.x * -(sz.x * 0.5 + 1.0) + bx.z * 0.3, bx.z * -(sz.z * 0.5 + 1.2), bx.x * (sz.x * 0.5 + 1.0) - bx.z * 0.6]:
		var z = sp.spawn_zombie_at(best.global_position + off + Vector3(0, 0.2, 0), false)
		if z != null:
			zs.append(z)
	await _pf(5)
	for z in zs:
		z._target = p
		z._last_known = p.global_position
		z._set_state(z.State.CHASE)
	var min_hp: float = p.health
	for i in 60 * 6:
		await physics_frame
		min_hp = minf(min_hp, p.health)
	await _frames(2)
	_check(int(best.get("zombie_hits")) > 0, "the zombies bang on the car (%d blows)" % int(best.get("zombie_hits")))
	_check(min_hp >= p.max_health - 0.01, "the driver is not hurt (lowest health %.0f)" % min_hp)
	await _save("car_zombies_chase_view")
	if best.has_method("toggle_view"):
		best.call("toggle_view")
		await _pf(20)
		await _frames(2)
		await _save("car_zombies_cockpit_view")
	print("---- r_polish2_play: %d FAIL" % fails)
	quit(1 if fails > 0 else 0)

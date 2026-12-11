extends SceneTree
## Inventory-materials fix render proof (real game: main.tscn + Hud autoload + player HUD):
##   xvfb-run -a -s '-screen 0 1280x720x24' godot --path . --resolution 1280x720 --script res://tests/r_invfix_render.gd -- /abs/out_dir [world]
## 1. partial pickup: 60 scrap in the grid, no free cell, 100 on the ground -> E takes 40; the toast and the prompt
##    ("x60" left) are on screen, toast centred in the upper middle (below the prompts is taken).  2. E again -> "No room" toast.
## 3. a storage chest built from inventory planks, 100 planks deposited: the chest UI and the HUD PLANKS readout show
##    the inventory totals.
## Prints RENDER_OK / RENDER_FAIL lines; exit code 1 on any failure.

var out_dir := "/tmp/invfix"
var world_id := 2
var fails := 0


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out_dir = args[0]
	if args.size() > 1:
		world_id = int(args[1])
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


func _look_at(p, at: Vector3) -> void:
	var eye: Vector3 = p.camera.global_position
	var dir := at - eye
	p.rotation.y = atan2(-dir.x, -dir.z)
	p.look_pitch = rad_to_deg(atan2(dir.y, Vector2(dir.x, dir.z).length()))
	p.head.rotation_degrees.x = p.look_pitch


func _check_toast(p, what: String) -> void:
	var vp := root.get_viewport().get_visible_rect().size
	var panel: Control = p._toast_panel
	var r := panel.get_global_rect() if panel != null else Rect2()
	_check(panel != null and panel.is_visible_in_tree(), "%s: toast '%s' visible" % [what, p._toast.text if p._toast != null else ""])
	_check(r.position.x >= 0.0 and r.position.y >= 0.0 and r.end.x <= vp.x and r.end.y <= vp.y, "%s: toast %s inside the window" % [what, str(r)])
	_check(absf(r.get_center().x - vp.x * 0.5) < 2.0, "%s: toast centred (centre x %.1f of %.1f)" % [what, r.get_center().x, vp.x * 0.5])
	_check(r.end.y < vp.y * 0.5 - 40.0 and r.position.y > vp.y * 0.2, "%s: toast in the upper middle, clear of the crosshair (y %.0f-%.0f)" % [what, r.position.y, r.end.y])
	_check(not p._prompt_panel.is_visible_in_tree() or not p._prompt_panel.get_global_rect().intersects(r), "%s: toast clear of the interact prompt" % what)
	_check(int(p._toast.get_theme_font_size("font_size")) >= 20, "%s: toast font >= 20 px" % what)
	var hud = root.get_node("Hud")
	var clash: Array = []
	for nm in ["_ammo_panel", "_build_panel", "_prompt_panel", "_hint_panel"]:
		var c: Control = hud.get(nm)
		if c != null and c.is_visible_in_tree() and c.get_global_rect().intersects(r):
			clash.append(nm)
	_check(clash.is_empty(), "%s: toast overlaps no HUD panel %s" % [what, str(clash)])


func _run() -> void:
	await physics_frame
	var net: Node = root.get_node_or_null("Net")
	net.world_id = world_id
	net.host_solo(4242)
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
	if dn != null and dn.get("time_of_day") != null:
		dn.set("time_of_day", 12.0)
	var B = root.get_node("Building")
	_check(p.count_item("planks") == 20 and int(B.local_stock["planks"]) == 20, "spawned with 20 planks as inventory items, HUD stock reads them (%d)" % int(B.local_stock["planks"]))
	# ---- partial pickup
	p.remove_item("scrap", p.count_item("scrap"))
	p.add_item("scrap", 60)
	for fid in ["fuel_can", "medkit", "bandage"]:
		var guard := 0
		while p.can_fit_item(fid, 1) and guard < 300:
			p.add_item(fid, 1)
			guard += 1
	var fwd: Vector3 = -p.global_transform.basis.z
	fwd.y = 0.0
	var pos: Vector3 = p.global_position + fwd.normalized() * 1.3
	var pile: Node3D = main.world.spawn_ground_item("scrap", 100, pos + Vector3(0, 0.02, 0))
	await _pf(4)
	_look_at(p, pile.global_position + Vector3(0, 0.08, 0))
	await _pf(6)
	await _frames(2)
	_check(str(p._lbl_prompt.text).contains("x100"), "prompt on the 100 pile (%s)" % p._lbl_prompt.text)
	p.call("_interact")
	await _pf(4)
	await _frames(3)
	_check(is_instance_valid(pile) and int(pile.count) == 60 and p.count_item("scrap") == 100, "partial pickup: 40 taken, 60 stay (%d on the ground, %d carried)" % [int(pile.count) if is_instance_valid(pile) else -1, p.count_item("scrap")])
	_check(str(p._lbl_prompt.text).contains("x60"), "prompt now shows x60 (%s)" % p._lbl_prompt.text)
	_check_toast(p, "partial")
	await _save("w%d_toast_partial_pickup" % world_id)
	p.call("_interact")
	await _pf(4)
	await _frames(3)
	_check(str(p._toast.text).begins_with("No room"), "full: '%s'" % p._toast.text)
	_check_toast(p, "no room")
	await _save("w%d_toast_no_room" % world_id)
	p.notice_msg("Not enough room to take it off - drop it on the ground instead.")
	await _frames(3)
	_check_toast(p, "long message (wraps)")
	await _save("w%d_toast_long" % world_id)
	# ---- chest from inventory planks
	for fid in ["fuel_can", "medkit", "bandage"]:
		p.remove_item(fid, 300)
	p.add_item("planks", 180)
	await _pf(3)
	var pp: Vector3 = p.global_position + fwd.normalized() * 2.2
	var key := Vector4i(floori(pp.x / B.CELL), roundi(p.global_position.y / B.YSTEP), floori(pp.z / B.CELL), B.SLOT_BENCH)
	var before: int = p.count_item("planks")
	B.request_place("chest", key)
	await _pf(4)
	var cid: int = int(B.slots.get(key, 0))
	_check(cid != 0 and p.count_item("planks") == before - 6, "chest built with 6 real planks (%d -> %d)" % [before, p.count_item("planks")])
	B.base.request_deposit(cid, "planks", 100)
	await _pf(3)
	_check(B.base.chest_count(cid, "planks") == 100 and p.count_item("planks") == before - 106, "100 planks deposited from the grid (%d left)" % p.count_item("planks"))
	_look_at(p, B.key_position(key) + Vector3(0, 0.4, 0))
	await _pf(6)
	await _frames(3)
	p.notice_msg("No room - can't carry Wood Planks")
	await _frames(3)
	var hud0 = root.get_node("Hud")
	_check(hud0._prompt_panel.is_visible_in_tree(), "Hud building prompt visible while looking at the chest (%s)" % hud0._prompt_label.text)
	_check_toast(p, "with building prompt")
	await _save("w%d_toast_with_building_prompt" % world_id)
	B.base.open_ui(cid, "chest")
	await _pf(3)
	await _frames(3)
	var ui: Control = B.base._ui
	_check(ui != null and ui.visible and str(ui._stock_label.text).contains("Planks %d" % p.count_item("planks")), "chest UI shows the inventory (%s)" % (ui._stock_label.text if ui != null else "-"))
	await _save("w%d_chest_ui" % world_id)
	ui.close()
	await _pf(3)
	await _frames(3)
	var hud = root.get_node("Hud")
	_check(str(hud._build_label.text).contains("PLANKS %d" % p.count_item("planks")), "HUD readout = inventory planks (%s)" % hud._build_label.text)
	await _save("w%d_hud_after_deposit" % world_id)
	print("---- r_invfix_render: %d FAIL" % fails)
	quit(1 if fails > 0 else 0)

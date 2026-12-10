extends SceneTree
## Tarkov-style inventory / HUD renders through the real game (Net.host_solo + main.tscn, the Hud autoload):
##   1_hud_play         HUD in play: hotbar 1-7 with item pictures + ammo, medical slots 8 9 0
##   2_hud_melee        knife drawn (key 4) - hotbar highlight follows
##   3_inventory_full   inventory screen with the spawn kit (rig + backpack + guns + knife)
##   4_inventory_light  stripped down: no backpack, no rig, a pistol and a few pocket items
##   5_looting          E on a container: its grid next to the gear
##   6_drag             drag in progress (green target) ...   7_drag_bad: red target
##   8_tooltip          hover tooltip
##   xvfb-run -a -s '-screen 0 1280x720x24' godot --path . --script res://tests/r_tarkov_inv.gd -- /abs/out_dir

const LootContainer := preload("res://scripts/world/loot_container.gd")

var out_dir := "/tmp/tarkov_inv"


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out_dir = args[0]
	DirAccess.make_dir_recursive_absolute(out_dir)
	_run.call_deferred()


func _save(name: String) -> void:
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	root.get_viewport().get_texture().get_image().save_png("%s/%s.png" % [out_dir, name])
	print("SAVED %s/%s.png" % [out_dir, name])


func _frames(n: int) -> void:
	for _i in n:
		await process_frame


func _inv(hud: Node) -> Control:
	for c in hud.get_children():
		if c.get_script() != null and str((c.get_script() as Script).resource_path).ends_with("inventory_ui.gd"):
			return c
	return null


func _run() -> void:
	await physics_frame
	var net: Node = root.get_node_or_null("Net")
	net.host_solo(31391)
	var main: Node = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	current_scene = main
	for _i in 60:
		await physics_frame
	var dn = main.world.day_night if main.get("world") != null else null
	if dn != null:
		dn.set_time(11.0)
		dn.paused = true
	var sp = get_first_node_in_group("spawner")
	if sp != null:
		sp.enabled = false
		sp.kill_all()
	var p = net.players.get(1)
	var hud := root.get_node_or_null("Hud")
	var inv := _inv(hud)
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	p.hotbar_select(1)
	for _i in 40:
		await physics_frame
	await _save("1_hud_play")
	p.hotbar_select(4)
	for _i in 30:
		await physics_frame
	await _save("2_hud_melee")
	p.hotbar_select(3)
	for _i in 20:
		await physics_frame
	# full kit + some loot
	p.add_item("scrap", 6)
	p.add_item("planks", 8)
	p.add_item("iron_ingot", 2)
	inv.open()
	await _frames(6)
	var mk: int = inv.find_item("medkit")
	if mk >= 0:
		inv._selected_key = "medkit"
		inv._selected_c = "rig"
		inv.refresh()
		await _frames(2)
	await _save("3_inventory_full")
	# hover tooltip on the M4 in the primary slot
	var m4: int = inv.find_item("weapon_m4")
	if m4 >= 0:
		var v: Control = inv.slots[m4]
		inv.show_tooltip(m4, v.get_global_rect().get_center())
		await _frames(3)
		await _save("8_tooltip")
		inv.show_tooltip(-1, Vector2.ZERO)
	# drag the smg from the backpack toward a free backpack area (green), then over the pockets (red)
	var smg: int = inv.find_item("weapon_smg")
	if smg >= 0:
		var v2: Control = inv.slots[smg]
		var grab: Vector2 = v2.global_position + Vector2(10, 10)
		inv.begin_drag(smg, grab)
		var bg: Control = inv._grids["backpack"]
		var target: Vector2 = bg.global_position + Vector2(inv.cell * 0.5 + 10, inv.cell * 3.5 + 10)
		inv.drag_to(target)
		await _frames(3)
		await _save("6_drag")
		var pg: Control = inv._grids["pockets"]
		inv.drag_to(pg.global_position + Vector2(10, 10))
		await _frames(3)
		await _save("7_drag_bad")
		inv._cancel_drag()
	inv.close(false)
	await _frames(3)
	# looting: a crate in front of the player
	var c = LootContainer.new()
	c.setup(99001, "crate", "police", 1)
	c.contents = [{"id": "ammo_556", "count": 60}, {"id": "weapon_m4", "count": 1}, {"id": "bandage", "count": 2},
		{"id": "medkit", "count": 1}, {"id": "rig_chest", "count": 1}, {"id": "food", "count": 1}, {"id": "melee_bat", "count": 1}]
	main.add_child(c)
	c.global_position = p.global_position - p.global_transform.basis.z * 1.5
	await _frames(2)
	hud.open_loot(c)
	await _frames(6)
	await _save("5_looting")
	inv.close(false)
	await _frames(3)
	# light: no backpack / rig, pistol + few items
	for g in ["smg", "m4", "shotgun"]:
		p.weapons.remove_weapon(g)
	p.set_equipped("backpack", {})
	p.set_equipped("rig", {})
	p.inventory = {"9mm": 40, "bandage": 1, "food": 1}
	p.inventory_changed.emit()
	await _frames(3)
	inv.open()
	await _frames(6)
	await _save("4_inventory_light")
	quit()

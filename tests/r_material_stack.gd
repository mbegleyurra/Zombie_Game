extends SceneTree
## Renders the inventory screen with full 100-stacks and partial stacks of materials (ItemDB.MATERIAL_STACK) through
## the real game (Net.host_solo + main.tscn, the Hud autoload's inventory screen):
##   1_stacks_backpack   backpack with 100-stacks + partial stacks of scrap, planks, logs, ingots, nuggets, parts, coins
##   2_stacks_looting    a crate with 100-stacks next to the gear
##   3_stacks_tooltip    hover tooltip of a 100-stack
##   xvfb-run -a -s '-screen 0 1280x720x24' godot --path . --script res://tests/r_material_stack.gd -- /abs/out_dir

const LootContainer := preload("res://scripts/world/loot_container.gd")

var out_dir := "/tmp/stack100"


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
	net.host_solo(31797)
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
	# make room: keep the guns in their slots, drop the spawn consumables from the backpack
	for k in (p.inventory as Dictionary).keys():
		if str(k) in ["food", "water", "bandage"]:
			p.inventory.erase(k)
	p.add_item("scrap", 250)        # 100 + 100 + 50
	p.add_item("planks", 137)       # 100 + 37
	p.add_item("wood_logs", 100)
	p.add_item("iron_ingot", 100)
	p.add_item("copper_ingot", 42)
	p.add_item("gold_nuggets", 100)
	p.add_item("parts", 9)
	p.add_item("coin", 100)
	inv.open()
	await _frames(8)
	await _save("1_stacks_backpack")
	inv.close(false)
	await _frames(3)
	var c = LootContainer.new()
	c.setup(97001, "crate", "warehouse", 1)
	c.contents = [{"id": "scrap", "count": 100}, {"id": "planks", "count": 100}, {"id": "silver_ingot", "count": 64},
		{"id": "iron_nuggets", "count": 100}, {"id": "fuel_can", "count": 1}]
	main.add_child(c)
	c.global_position = (p as Node3D).global_position + Vector3(1.0, 0, 0)
	inv.open_loot(c)
	await _frames(8)
	await _save("2_stacks_looting")
	var ii: int = inv.find_item("iron_ingot")
	if ii >= 0:
		var v: Control = inv.slots[ii]
		inv.show_tooltip(ii, v.global_position + v.size * 0.5)
	await _frames(4)
	await _save("3_stacks_tooltip")
	quit(0)

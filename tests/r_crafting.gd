extends SceneTree
## Crafting screen render: a workbench with a realistic haul (some powder, tape, rags, no gun parts) and the
## field-crafting view. Under xvfb:
## xvfb-run -a -s '-screen 0 1280x720x24' godot --path . --script res://tests/r_crafting.gd -- /abs/out_dir

const CraftingUI = preload("res://scripts/ui/crafting_ui.gd")


func _initialize() -> void:
	_run.call_deferred()


func _frames(n: int) -> void:
	for _i in n:
		await process_frame


func _run() -> void:
	var out_dir := "/tmp/crafting_render"
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out_dir = args[0]
	DirAccess.make_dir_recursive_absolute(out_dir)
	var net: Node = root.get_node_or_null("Net")
	var B: Node = root.get_node_or_null("Building")
	var floor_body := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(100, 1, 100)
	cs.shape = box
	floor_body.add_child(cs)
	floor_body.position = Vector3(0, -0.5, 0)
	root.add_child(floor_body)
	var player = (load("res://scenes/player/player.tscn") as PackedScene).instantiate()
	player.name = "1"
	player.position = Vector3(0, 0.1, 0)
	root.add_child(player)
	await _frames(5)
	net.host(17941, 4)
	net.players[1] = player
	for pair in [["planks", 12], ["scrap", 23], ["gunpowder", 3], ["duct_tape", 2], ["cloth", 7], ["alcohol", 1],
			["iron_nuggets", 4], ["parts", 1], ["bandage", 1]]:
		player.inventory[pair[0]] = pair[1]
	player.inventory_changed.emit()
	await _frames(3)
	var ui: Control = CraftingUI.new()
	ui.building = B
	var layer := CanvasLayer.new()
	layer.layer = 60   # same as Building.open_crafting
	root.add_child(layer)
	layer.add_child(ui)
	await _frames(2)
	for bench in [true, false]:
		ui.open(bench)
		await _frames(6)
		await RenderingServer.frame_post_draw
		root.get_viewport().get_texture().get_image().save_png(out_dir.path_join("crafting_%s.png" % ("bench" if bench else "field")))
		ui.close(false)
		await _frames(2)
	print("DONE")
	quit(0)

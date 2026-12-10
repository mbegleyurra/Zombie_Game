extends SceneTree
## HUD with worn armour: the real game (Net.host_solo + main.tscn), helmet + plate carrier worn (one hit taken so the
## bars move), saves the full frame and a crop of the top-left vitals panel. Also a third-person frame of the armour.
## xvfb-run -a -s '-screen 0 1280x720x24' godot --path . --script res://tests/r_armor_hud.gd -- /abs/out_dir

const ArmorSystem = preload("res://scripts/items/armor_system.gd")
var out_dir := "/home/kali/Documents/zg_wt/shots_armor3"


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out_dir = args[0]
	DirAccess.make_dir_recursive_absolute(out_dir)
	_run.call_deferred()


func _save(n: String, crop := Rect2i()) -> void:
	await RenderingServer.frame_post_draw
	var img := root.get_viewport().get_texture().get_image()
	if crop.size.x > 0:
		img = img.get_region(crop)
	img.save_png("%s/%s.png" % [out_dir, n])
	print("SAVED %s/%s.png" % [out_dir, n])


func _run() -> void:
	await physics_frame
	var net: Node = root.get_node_or_null("Net")
	net.host_solo(31337)
	var main: Node = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	current_scene = main
	for _i in 40:
		await physics_frame
	var p = net.players.get(1)
	var sp = get_first_node_in_group("spawner")
	if sp != null:
		sp.enabled = false
		sp.kill_all()
	ArmorSystem.wear(p, "helmet_scrap")
	ArmorSystem.wear(p, "armor_police_vest")
	p.request_damage(18.0, true, 0)    # head: helmet wears
	p.request_damage(30.0, false, 0)   # zombie roll: torso or head
	ArmorSystem.set_equipped(p, "armor", {"id": "armor_police_vest", "durability": 14.0, "max_durability": 70.0})
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	for _i in 20:
		await process_frame
	await _save("hud_armor")
	await _save("hud_armor_crop", Rect2i(0, 0, 460, 220))
	p.set_third_person(true)
	for _i in 30:
		await process_frame
	await _save("hud_armor_thirdperson")
	quit()

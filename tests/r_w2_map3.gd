extends SceneTree
## Map screen + minimap through the real game (needs a renderer: xvfb-run, NOT --headless):
##   xvfb-run -a -s '-screen 0 1280x720x24' godot --path . --resolution 1280x720 --script res://tests/r_w2_map3.gd -- /abs/outdir
## Dead Acres 2 via main.tscn (Net.host_solo), player near the creek; saves the HUD with the minimap, then the M map.

const PORT := 47931
var out := "/tmp/w2_map3"


func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	if a.size() > 0:
		out = a[0]
	DirAccess.make_dir_recursive_absolute(out)
	_run.call_deferred()


func _key(k: Key, down: bool) -> void:
	var e := InputEventKey.new()
	e.physical_keycode = k
	e.keycode = k
	e.pressed = down
	Input.parse_input_event(e)


func _fr(n: int) -> void:
	for _i in n:
		await process_frame


func _run() -> void:
	await physics_frame
	var net: Node = root.get_node_or_null("Net")
	net.world_id = 2
	net.host_solo(PORT)
	var main: Node = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	current_scene = main
	for _i in 60:
		await physics_frame
	var sp = get_first_node_in_group("spawner")
	if sp != null:
		sp.enabled = false
		sp.kill_all()
	var p = net.players.get(1)
	var world = main.world
	var pos := Vector3(203.0, 0.0, -120.0)
	pos.y = float(world.get_height(pos.x, pos.z)) + 0.3
	p.global_position = pos
	p.velocity = Vector3.ZERO
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	await _fr(20)
	root.get_viewport().get_texture().get_image().save_png(out + "/80_minimap_creek.png")
	_key(KEY_M, true)
	await _fr(3)
	_key(KEY_M, false)
	await _fr(12)
	root.get_viewport().get_texture().get_image().save_png(out + "/81_map_screen.png")
	print("R_W2_MAP3 DONE")
	quit(0)

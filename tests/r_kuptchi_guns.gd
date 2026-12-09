extends SceneTree
## Renders every Kuptchi pack gun in the real game (main.tscn + HUD): hip with a muzzle flash, ADS, and a reload
## mid-clip. Needs a real renderer (xvfb-run, NOT --headless):
##   xvfb-run -a -s '-screen 0 1280x720x24' godot --path . --script res://tests/r_kuptchi_guns.gd -- /abs/out_dir
## The screen centre is marked on every PNG with a 1 px magenta cross (outside a 6 px gap), so the ADS shots show
## whether the front sight sits on it. Prints the numeric sight offset (px) and bore angle for each ADS shot.

var out_dir := "/tmp/kuptchi_guns"


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out_dir = args[0]
	DirAccess.make_dir_recursive_absolute(out_dir)
	_run.call_deferred()


func _save(name: String) -> void:
	await process_frame
	await process_frame
	var img := root.get_viewport().get_texture().get_image()
	var c := Vector2i(img.get_width() / 2, img.get_height() / 2)
	for d in range(6, 22):
		for p in [Vector2i(d, 0), Vector2i(-d, 0), Vector2i(0, d), Vector2i(0, -d)]:
			img.set_pixelv(c + p, Color(1, 0, 1))
	img.save_png("%s/%s.png" % [out_dir, name])
	print("SAVED ", name)


func _frames(n: int) -> void:
	for _i in n:
		await process_frame


func _run() -> void:
	await physics_frame
	var net: Node = root.get_node_or_null("Net")
	net.host_solo(31337)
	var main: Node = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	current_scene = main
	for _i in 30:
		await physics_frame
	var p = net.players.get(1)
	var sp = get_first_node_in_group("spawner")
	if sp != null:
		sp.enabled = false
		sp.kill_all()
	p.set_physics_process(false)
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	p.look_pitch = -4.0
	p.head.rotation_degrees.x = p.look_pitch
	var w = p.weapons
	print("guns held: ", w.weapon_ids())
	for gid in ["pistol", "smg", "m4", "shotgun"]:
		w.equip(w._find_slot(gid))
		await _frames(8)
		var wd: WeaponData = w.weapon_data()
		p.add_item(wd.caliber, 60)
		w._cooldown = 0.0
		w.state = WeaponController.State.READY
		w._try_fire(wd)
		w._flash_time = 100.0   # keep the flash on for the slow software renderer
		await _frames(1)
		await _save("%s_hip_fire" % gid)
		w._flash_time = 0.001
		await _frames(4)
		await _save("%s_hip" % gid)
		Input.action_press("aim")
		await _frames(8)
		var h = w._hands
		var info: Dictionary = h.sight_screen_offset(p.camera)
		print("ADS %s: sight offset px=%s bore angle=%.2f deg, arms=%s" % [gid, info["px"], info["angle"], h.current_arms_anim()])
		await _save("%s_ads" % gid)
		Input.action_release("aim")
		await _frames(6)
		# reload mid-clip: empty the magazine and start the reload
		var s: Dictionary = w.slots[w.current_slot]
		s["mag"] = 0
		w.state = WeaponController.State.READY
		w.start_reload()
		var total: float = h.duration()
		var t0 := Time.get_ticks_msec()
		while h.progress() < 0.4 and Time.get_ticks_msec() - t0 < 20000:
			await process_frame
		print("RELOAD %s at %.2f of %.2fs, arms=%s gun=%s" % [gid, h.progress(), total, h.current_arms_anim(), h.current_gun_anim()])
		await _save("%s_reload" % gid)
		w.cancel_reload()
		await _frames(2)
	# third person: another player (remote peer "2") holding each gun, seen from the local camera
	var other = (load("res://scenes/player/player.tscn") as PackedScene).instantiate()
	other.name = "2"
	main.add_child(other)
	var fwd: Vector3 = -p.global_transform.basis.z
	fwd.y = 0.0
	fwd = fwd.normalized()
	var spot: Vector3 = p.global_position + fwd * 3.2
	other.global_position = spot
	other.set_physics_process(false)
	other.look_at(spot + fwd.cross(Vector3.UP), Vector3.UP)   # side-on to the camera
	p.look_pitch = -8.0
	p.head.rotation_degrees.x = p.look_pitch
	w.set_process(false)
	w._vm.visible = false
	for gid in ["pistol", "smg", "m4", "shotgun"]:
		other.equipped_id = gid
		await _frames(6)
		await _save("third_person_%s" % gid)
	quit(0)

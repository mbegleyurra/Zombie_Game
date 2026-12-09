extends SceneTree
## Developer mode (scripts/dev/dev_mode.gd + dev_panel.gd + dev_collision_view.gd) headless test.
## Run: godot --headless --path . --script res://tests/t_dev_mode.gd
## Solo host + the real main scene: toggle (F3 key), panel (` / Esc), god mode, noclip through a wall, infinite ammo,
## give weapons / items, spawn + kill zombies, spawning toggle, time of day, teleports, spawn a drivable car,
## collision drawing, speed multiplier, turning dev mode off resets everything.

var fails := 0


func check(cond: bool, label: String) -> void:
	if cond:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label)


func info(msg: String) -> void:
	print("INFO  ", msg)


func _initialize() -> void:
	_run.call_deferred()


func _frames(n: int) -> void:
	for _i in n:
		await physics_frame


func _key(code: Key) -> void:
	var ev := InputEventKey.new()
	ev.physical_keycode = code
	ev.keycode = code
	ev.pressed = true
	Input.parse_input_event(ev)
	var up := ev.duplicate() as InputEventKey
	up.pressed = false
	Input.parse_input_event(up)
	await process_frame
	await process_frame


func _esc() -> void:
	var ev := InputEventAction.new()
	ev.action = "ui_cancel"
	ev.pressed = true
	Input.parse_input_event(ev)
	await process_frame
	var up := InputEventAction.new()
	up.action = "ui_cancel"
	up.pressed = false
	Input.parse_input_event(up)
	await process_frame


func _run() -> void:
	var dev: Node = root.get_node_or_null("DevMode")
	var net: Node = root.get_node_or_null("Net")
	var hud: Node = root.get_node_or_null("Hud")
	check(dev != null, "DevMode autoload exists")
	if dev == null or net == null:
		quit(1)
		return
	check(not dev.enabled, "dev mode is off by default")
	check(dev.is_allowed(), "dev mode is allowed in a debug build")
	check(not bool(ProjectSettings.get_setting(dev.SETTING_ALLOW_RELEASE, true)), "allow_in_release setting defaults to false")
	check(not bool(ProjectSettings.get_setting(dev.SETTING_AUTO_ENABLE, true)), "auto_enable setting defaults to false")

	net.host_solo(31337)
	var main: Node = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	current_scene = main
	await _frames(40)
	var p = net.players.get(1)
	check(p != null, "local player spawned")
	if p == null:
		quit(1)
		return
	var sp = get_first_node_in_group("spawner")
	sp.enabled = false
	sp.kill_all()
	await _frames(2)

	# ------------------------------------------------------------ toggle + panel
	await _key(KEY_F3)
	check(dev.enabled, "F3 turns dev mode on")
	await process_frame
	check(dev._panel.visible and dev._panel._tag.visible, "DEV MODE tag is shown")
	check(str(dev._panel._tag_label.text) == "DEV MODE", "tag reads DEV MODE")
	await _key(KEY_QUOTELEFT)
	check(dev.panel_open(), "` opens the dev panel")
	check(hud.is_ui_open(), "open panel counts as an open UI (Hud.is_ui_open)")
	check(Input.mouse_mode != Input.MOUSE_MODE_CAPTURED, "mouse is released while the panel is open")
	await _esc()
	check(not dev.panel_open(), "Esc closes the dev panel")
	check(not hud.is_paused(), "Esc on the panel does not also open the pause menu")
	await _key(KEY_F3)
	check(not dev.enabled, "F3 turns dev mode off again")
	await _key(KEY_F5)
	check(not dev.god, "cheat hotkeys do nothing while dev mode is off")
	check(dev.set_enabled(true), "set_enabled(true) on the host")

	# ------------------------------------------------------------ god mode
	dev.set_god(true)
	await process_frame
	var hp0: float = p.health
	p.request_damage(60.0)
	p.request_damage(60.0)
	check(p.health >= hp0 and not p.is_dead, "god mode blocks damage (health %.0f)" % p.health)
	dev.set_god(false)
	await process_frame
	p.request_damage(10.0)
	check(p.health < hp0, "damage applies again with god mode off (%.0f)" % p.health)
	p.health = p.max_health

	# ------------------------------------------------------------ noclip through a wall
	p.look_pitch = 0.0
	p.head.rotation_degrees.x = 0.0
	var fwd: Vector3 = -p.global_basis.z
	fwd.y = 0.0
	fwd = fwd.normalized()
	var start: Vector3 = p.global_position
	var wall := StaticBody3D.new()
	wall.collision_layer = 1
	var wcs := CollisionShape3D.new()
	var wbox := BoxShape3D.new()
	wbox.size = Vector3(8.0, 8.0, 1.0)
	wcs.shape = wbox
	wall.add_child(wcs)
	main.add_child(wall)
	wall.global_transform = Transform3D(Basis.looking_at(fwd, Vector3.UP), start + fwd * 3.0 + Vector3.UP * 1.0)
	await _frames(2)
	check(p.test_move(p.global_transform, fwd * 6.0), "the wall blocks normal movement")
	dev.set_noclip(true)
	dev.fly_override = Vector3(0, 0, -1)
	await _frames(60)
	dev.fly_override = Vector3.ZERO
	var along: float = (p.global_position - start).dot(fwd)
	check(p.dev_noclip, "player noclip hook is set")
	check(along > 6.0, "noclip flies through the wall (%.1f m past start)" % along)
	var y0: float = p.global_position.y
	dev.fly_override = Vector3(0, 1, 0)
	await _frames(30)
	dev.fly_override = Vector3.ZERO
	check(p.global_position.y > y0 + 3.0, "noclip flies up (%.1f m)" % (p.global_position.y - y0))
	dev.set_noclip(false)
	dev.fly_override = Vector3.INF
	await process_frame
	check(not p.dev_noclip, "noclip off clears the player hook")
	wall.queue_free()
	p.global_position = start
	p.velocity = Vector3.ZERO
	await _frames(10)

	# ------------------------------------------------------------ weapons / ammo / items
	var n_given: int = dev.give_all_weapons()
	var all_ok := true
	for id in WeaponDB.ids():
		all_ok = all_ok and p.weapons.has_weapon(str(id))
	check(all_ok, "give all weapons: owns every WeaponDB gun (%d given, %d total)" % [n_given, WeaponDB.ids().size()])
	dev.give_ammo(200)
	check(p.count_item("9mm") >= 200 and p.count_item("556") >= 200 and p.count_item("12ga") >= 200, "give ammo: 200+ rounds of 9mm / 556 / 12ga")
	dev.give_items()
	check(p.count_item("medkit") >= 5 and p.count_item("food") >= 5 and p.count_item("water") >= 5, "give items: medkits, food, water")
	dev.set_infinite_ammo(true)
	var w = p.weapons
	w.equip(w.slots.size() - 1)
	await _frames(40)
	var wd: WeaponData = w.weapon_data()
	for _i in 8:
		w._try_fire(wd)
		await process_frame
	var s: Dictionary = w.slots[w.current_slot]
	check(int(s["mag"]) >= wd.mag_size and (bool(s["chambered"]) or wd.revolver), "infinite ammo keeps the %s magazine full after 8 shots (%d/%d)" % [wd.id, int(s["mag"]), wd.mag_size])
	check(not w.start_reload(), "infinite ammo: no reload needed")
	dev.set_infinite_ammo(false)
	w._try_fire(wd)
	check(int(w.slots[w.current_slot]["mag"]) < wd.mag_size, "ammo is used again with infinite ammo off")

	# ------------------------------------------------------------ zombies
	var zs: Array = dev.spawn_zombies(3)
	await _frames(2)
	check(zs.size() == 3 and sp.alive_count() >= 3, "spawn 3 zombies in front (alive %d)" % sp.alive_count())
	var near := true
	for z in zs:
		near = near and (z as Node3D).global_position.distance_to(p.global_position) < 14.0
	check(near, "spawned zombies are near the player")
	dev.kill_all_zombies()
	await _frames(3)
	check(sp.alive_count() == 0, "kill all zombies")
	dev.set_zombie_spawning(true)
	check(sp.enabled and dev.zombie_spawning(), "zombie spawning on")
	dev.set_zombie_spawning(false)
	check(not sp.enabled, "zombie spawning off")

	# ------------------------------------------------------------ time of day
	var dn = get_first_node_in_group("daynight")
	dev.set_time(18.0)
	check(dn != null and absf(dn.time_hours - 18.0) < 0.01, "set time of day to 18:00")
	dev.set_clock_paused(true)
	var t0: float = dn.time_hours
	await _frames(30)
	check(dn.paused and absf(dn.time_hours - t0) < 0.0001, "clock paused")
	dev.set_clock_paused(false)
	dev.set_time(9.0)

	# ------------------------------------------------------------ teleports
	var locs: Array = dev.locations()
	check(locs.size() > 0, "locations listed for teleport (%d)" % locs.size())
	if locs.size() > 0:
		var li := mini(2, locs.size() - 1)
		dev.teleport_to_location(li)
		await _frames(5)
		var lp: Vector3 = locs[li]["pos"]
		var d2 := Vector2(p.global_position.x - lp.x, p.global_position.z - lp.z).length()
		check(d2 < 30.0, "teleport to %s (%.1f m from marker)" % [str(locs[li]["name"]), d2])
	var veh = dev.teleport_to_nearest_vehicle()
	await _frames(5)
	check(veh != null and (veh as Node3D).global_position.distance_to(p.global_position) < 8.0, "teleport to nearest vehicle")

	# ------------------------------------------------------------ spawn a car
	var n_cars := get_nodes_in_group("vehicles").size()
	var car = dev.spawn_car("sedan")
	check(car != null and car is VehicleBody3D, "spawn car returns a VehicleBody3D")
	if car != null:
		check(car.is_in_group("vehicles") and get_nodes_in_group("vehicles").size() == n_cars + 1, "spawned car is in group vehicles")
		check(car.get_script() == load("res://scripts/vehicles/vehicle.gd"), "spawned car runs vehicle.gd")
		check(veh != null and car.get_parent() == veh.get_parent(), "spawned car sits beside the baked cars (World/Vehicles)")
		var cpos: Vector3 = car.global_position
		await _frames(60)
		check(car.global_position.distance_to(cpos) < 2.0, "spawned car rests on the ground (moved %.2f m)" % car.global_position.distance_to(cpos))
		car._last_toggle = -100000
		car.interact(p)
		await _frames(2)
		check(p.vehicle == car, "player can enter the spawned car")
		car._last_toggle = -100000
		car.interact(p)
		await _frames(2)
		check(p.vehicle == null, "player can leave the spawned car")

	# ------------------------------------------------------------ debug draw / speed / overlay
	dev.set_collision_debug(true)
	await _frames(2)
	check(int(dev._cview.drawn) > 0, "collision shapes drawn near the player (%d)" % int(dev._cview.drawn))
	dev.set_collision_debug(false)
	dev.set_speed_mult(3.0)
	await process_frame
	check(is_equal_approx(p.dev_speed_mult, 3.0), "speed multiplier reaches the player")
	dev.set_overlay(true)
	await create_timer(0.3).timeout
	check(str(dev._panel._overlay.text).begins_with("FPS"), "debug overlay shows FPS / position")
	dev.open_panel(true)
	await process_frame
	check(dev._panel._tp_box.get_child_count() > 0, "panel lists teleport buttons")
	dev.open_panel(false)

	# ------------------------------------------------------------ off resets everything
	dev.set_god(true)
	dev.set_noclip(true)
	dev.set_enabled(false)
	await process_frame
	check(not p.dev_god and not p.dev_noclip and is_equal_approx(p.dev_speed_mult, 1.0), "dev mode off resets the player hooks")
	check(not dev._panel.visible, "DEV MODE tag hidden when off")

	print("RESULT  %s  (%d failures)" % ["PASS" if fails == 0 else "FAIL", fails])
	quit(0 if fails == 0 else 1)

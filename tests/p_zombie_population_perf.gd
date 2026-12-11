extends SceneTree
## Perf probe (not a pass/fail test): world 2 with the full fixed population. Stands the player at busy spots and
## records process / physics frame times with the population, then again after kill_all (baseline without zombies).
## godot --headless --path . --script res://tests/p_zombie_population_perf.gd [-- <world_id>]

var spots := {2: [Vector2(0, 0), Vector2(-30, -45), Vector2(30, -60), Vector2(-60, 30)], 1: [Vector2(0, 0), Vector2(120, -60), Vector2(-128, -30)]}


func _initialize() -> void:
	_run.call_deferred()


func _sample(main: Node, p: Node3D, at: Vector2, secs: float) -> Dictionary:
	var phys := 0.0
	var proc := 0.0
	var mx := 0.0
	var n := 0
	var t0 := Time.get_ticks_msec()
	var frames0 := Engine.get_process_frames()
	while Time.get_ticks_msec() - t0 < int(secs * 1000.0):
		p.global_position = Vector3(at.x, float(main.world.get_height(at.x, at.y)) + 1.0, at.y)
		p.velocity = Vector3.ZERO
		p.health = p.max_health
		await process_frame
		var ph := Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0
		var pr := Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0
		phys += ph
		proc += pr
		mx = maxf(mx, ph + pr)
		n += 1
	var fps := float(Engine.get_process_frames() - frames0) / secs
	return {"phys": phys / n, "proc": proc / n, "max": mx, "fps": fps}


func _run() -> void:
	await physics_frame
	var w := 2
	var a := OS.get_cmdline_user_args()
	if a.size() > 0:
		w = int(a[0])
	var net = root.get_node("Net")
	net.world_id = w
	net.host_solo(9090 + w)
	var main: Node = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	current_scene = main
	var sp = main.spawner
	for _i in 900:
		await physics_frame
		if sp.populated and sp.initial_population > 0:
			break
	var p = net.get_local_player()
	for _i in 600:
		if p != null:
			break
		await physics_frame
		p = net.get_local_player()
	p.dev_god = true
	var dn = get_first_node_in_group("daynight")
	dn.day_length_seconds = 0.0
	dn.set_time(23.0)   # night: zombies at their most active
	for at in spots[w].slice(0, 2):
		await _sample(main, p, at, 3.0)   # settle: wake-ups
		var r := await _sample(main, p, at, 8.0)
		var awake: int = sp.alive_count() - sp.dormant_count()
		var near := 0
		for c in sp.container.get_children():
			if (c as Node3D).global_position.distance_to(p.global_position) < 60.0:
				near += 1
		print("PERF w%d spot %s: alive %d awake %d frozen %d (within 60 m %d) | physics %.2f ms process %.2f ms worst frame %.1f ms | %.0f fps headless" % [
			w, at, sp.alive_count(), awake, sp.dormant_count() - sp.hidden_count(), near, r.phys, r.proc, r.max, r.fps])
	# same spot, dormant zombies removed: what the awake ones alone cost
	var at0: Vector2 = spots[w][0]
	await _sample(main, p, at0, 3.0)
	for c in sp.container.get_children():
		if sp.is_dormant(c):
			c.free()
	await _sample(main, p, at0, 2.0)
	var o := await _sample(main, p, at0, 8.0)
	print("PERF w%d spot %s without the dormant zombies: alive %d awake %d | physics %.2f ms process %.2f ms worst %.1f ms | %.0f fps headless" % [
		w, at0, sp.alive_count(), sp.alive_count() - sp.dormant_count(), o.phys, o.proc, o.max, o.fps])
	for c in sp.container.get_children():
		if (c as Node3D).global_position.distance_to(p.global_position) > 60.0:
			c.free()
	await _sample(main, p, at0, 2.0)
	o = await _sample(main, p, at0, 8.0)
	print("PERF w%d spot %s only zombies within 60 m: alive %d | physics %.2f ms process %.2f ms worst %.1f ms | %.0f fps headless" % [
		w, at0, sp.alive_count(), o.phys, o.proc, o.max, o.fps])
	sp.kill_all()
	await _sample(main, p, spots[w][0], 2.0)
	var b := await _sample(main, p, spots[w][0], 8.0)
	print("PERF w%d baseline, no zombies, spot %s: physics %.2f ms process %.2f ms worst %.1f ms | %.0f fps headless" % [w, spots[w][0], b.phys, b.proc, b.max, b.fps])
	quit(0)

extends SceneTree
## Population scaling probe (frame times idle / during a rifle fight, world 3):
##   godot --headless --path . --script res://tests/p_population_scale.gd -- N
var N := 200
var samples: Array = []

func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	if a.size() > 0:
		N = int(a[0])
	_run.call_deferred()

func _measure(secs: float, label: String, fire: Callable = Callable()) -> void:
	var times: Array = []
	var phys: Array = []
	var t_end := Time.get_ticks_msec() + int(secs * 1000.0)
	var last := Time.get_ticks_usec()
	var shot_t := 0.0
	while Time.get_ticks_msec() < t_end:
		await process_frame
		var now := Time.get_ticks_usec()
		times.append((now - last) / 1000.0)
		last = now
		phys.append(Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0)
		if fire.is_valid():
			shot_t += times[-1]
			if shot_t > 400.0:
				shot_t = 0.0
				fire.call()
	times.sort()
	phys.sort()
	var avg: float = times.reduce(func(x, y): return x + y, 0.0) / times.size()
	var awake := 0
	var drawn := 0
	var sp = get_first_node_in_group("spawner")
	for z in get_nodes_in_group("zombies"):
		if sp.tier_of(z) == 0:
			awake += 1
		if (z as Node3D).visible:
			drawn += 1
	print("PERF N=%d %-22s frames=%d avg=%.2f ms p50=%.2f p95=%.2f p99=%.2f max=%.2f phys_p95=%.2f awake=%d drawn=%d" % [N, label, times.size(), avg,
		times[times.size() / 2], times[int(times.size() * 0.95)], times[int(times.size() * 0.99)], times[-1], phys[int(phys.size() * 0.95)], awake, drawn])

func _run() -> void:
	await physics_frame
	var net: Node = root.get_node("Net")
	net.world_id = 3
	net.host_solo(31490 + N % 7)
	var main = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	var sp_node = main.get_node_or_null("Spawner")
	root.add_child(main)
	current_scene = main
	var sp = get_first_node_in_group("spawner")
	sp.population_override = N
	await create_timer(3.0).timeout
	var zs := get_nodes_in_group("zombies").size()
	print("PERF N=%d placed %d zombies (%d indoors) mem=%.0f MB" % [N, zs, sp.indoor_count, OS.get_static_memory_usage() / 1048576.0])
	var p = net.players.get(1)

	await _measure(8.0, "idle at spawn")
	# walk the player into the middle of town (courthouse square)
	p.global_position = Vector3(0, 3, 0)
	await create_timer(2.0).timeout
	await _measure(8.0, "idle downtown")
	await _measure(15.0, "rifle fire downtown", func(): p.emit_noise(p.global_position, 100.0))
	await _measure(10.0, "after the fight")
	quit()

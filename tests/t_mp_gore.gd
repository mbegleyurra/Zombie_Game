extends SceneTree
## Two-process co-op dismemberment: the host (authority) shoots limbs off, the client's copy of the
## zombie must reproduce them from the replicated `severed` bits (body triangles cut, stump, gait,
## crawl shape), and a hit the CLIENT lands travels to the host and comes back as a severed part.
## Run: godot --headless --path . --script res://tests/t_mp_gore.gd   (launches the client itself)

const PORT := 17911
const SEED := 424242

var role := "host"
var net: Node
var reports := {}
var fails := 0


func check(cond: bool, label: String) -> void:
	if cond:
		print("[%s] PASS  %s" % [role, label])
	else:
		fails += 1
		print("[%s] FAIL  %s" % [role, label])


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		role = args[0]
	_run.call_deferred()


func _wait_for(cond: Callable, timeout: float) -> bool:
	var t := 0.0
	while t < timeout:
		if cond.call():
			return true
		await create_timer(0.1).timeout
		t += 0.1
	return cond.call()


func _boot_main() -> Node:
	var main: Node = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	current_scene = main
	return main


func _run() -> void:
	await physics_frame
	net = root.get_node_or_null("Net")
	if role == "host":
		await _host()
	else:
		await _client()


func _seg_mid(z: Zombie, part: int) -> Vector3:
	for s in z._segments():
		if int(s[0]) == part:
			return ((s[1] as Vector3) + (s[2] as Vector3)) * 0.5
	return z.global_position + Vector3.UP


func _host() -> void:
	net.client_report.connect(func(_from: int, msg: String) -> void:
		print("[host] client says: ", msg)
		reports[msg.get_slice(":", 0)] = msg)
	check(net.host(PORT, SEED) == OK, "host() ok")
	var main := _boot_main()
	for _i in 30:
		await physics_frame
	# the zombie exists before the client joins (a zombie spawned after a peer joined is not
	# replicated to it: pre-existing issue, see t_r5_late "early joiner sees 4 zombies")
	var sp = get_first_node_in_group("spawner")
	sp.enabled = false
	sp.kill_all()
	await physics_frame
	var p: Vector3 = net.players[1].global_position
	var zx: float = p.x + 20
	var zz: float = p.z + 20
	var z: Zombie = sp.spawn_zombie_at(Vector3(zx, main.world.get_height(zx, zz) + 0.3, zz), false, Zombie.KIND_WALKER)
	z.max_health = 2000.0
	z.health = 2000.0
	z.set_physics_process(false)
	for _i in 10:
		await physics_frame
	var pid := OS.create_process(OS.get_executable_path(), ["--headless", "--path", ProjectSettings.globalize_path("res://"),
		"--script", "res://tests/t_mp_gore.gd", "--", "client"])
	check(await _wait_for(func() -> bool: return net.players.size() == 2, 40.0), "client joined")
	check(await _wait_for(func() -> bool: return reports.has("seen"), 40.0), "client sees the zombie (%s)" % reports.get("seen", "none"))
	# 1) host shoots the left shin off -> client: hopper, triangles cut, one stump
	z._take_damage(60.0, false, 1, _seg_mid(z, Zombie.PART_SHIN_L) - Vector3(0, 0, 0.05), Vector3(0, 0, 1))
	check((z.severed & Zombie.PART_SHIN_L) != 0 and z._legs_lost() == 1, "host: one shin off (severed %d)" % z.severed)
	check(await _wait_for(func() -> bool: return reports.has("hop"), 15.0), "client: %s" % reports.get("hop", "no report"))
	check(reports.get("hop", "").begins_with("hop:ok"), "client reproduces the lost shin (%s)" % reports.get("hop", ""))
	# 2) the client shoots the right forearm on ITS copy -> host applies it -> back to the client
	check(await _wait_for(func() -> bool: return (z.severed & (Zombie.PART_FOREARM_R | Zombie.PART_ARM_R)) != 0, 15.0), "host: the client's arm shot severed the right arm (severed %d)" % z.severed)
	check(await _wait_for(func() -> bool: return reports.has("arm"), 15.0) and reports["arm"].begins_with("arm:ok"), "client sees its own shot's result (%s)" % reports.get("arm", "none"))
	# 3) host takes the other leg -> client: crawler with the low collision shape
	await create_timer(0.2).timeout
	z._take_damage(95.0, false, 1, _seg_mid(z, Zombie.PART_LEG_R) + Vector3(0, 0, 0.05), Vector3(0, 0, -1))
	check(z._crawling, "host: crawler (severed %d)" % z.severed)
	check(await _wait_for(func() -> bool: return reports.has("crawl"), 15.0) and reports["crawl"].begins_with("crawl:ok"), "client: crawler (%s)" % reports.get("crawl", "none"))
	# 4) decapitation
	await create_timer(0.2).timeout
	z._take_damage(400.0, true, 1, z._rig.head_world(), Vector3(0, 0, 1))
	check(z.state_id == Zombie.State.DEAD, "host: decapitated zombie is dead")
	check(await _wait_for(func() -> bool: return reports.has("dead"), 15.0) and reports["dead"].begins_with("dead:ok"), "client: headless and dead (%s)" % reports.get("dead", "none"))
	if pid > 0 and OS.is_process_running(pid):
		OS.kill(pid)
	print("RESULT  failures=%d" % fails)
	quit(1 if fails > 0 else 0)


func _client() -> void:
	if net.join("127.0.0.1", PORT) != OK:
		quit(1)
		return
	if not await _wait_for(func() -> bool: return net.world_seed == SEED, 20.0):
		quit(3)
		return
	var main := _boot_main()
	var got := await _wait_for(func() -> bool:
		return main.spawner != null and main.spawner.container != null and main.spawner.container.get_child_count() > 0, 60.0)
	var zs = main.spawner
	if not got:
		net.report("fail:no zombie")
		await create_timer(1.0).timeout
		quit(1)
		return
	var z: Zombie = zs.container.get_child(0)
	await create_timer(1.0).timeout
	var tri0: int = z._rig.triangles_left() if z._rig != null else -1
	net.report("seen:%s tris=%d" % [z.name, tri0])
	await _wait_for(func() -> bool: return (z.severed & Zombie.PART_SHIN_L) != 0, 15.0)
	await create_timer(0.3).timeout
	var ok1: bool = z._gait == Zombie.GAIT_HOP and z._rig.triangles_left() < tri0 and z._stump_info.size() == 1 and is_instance_valid(z.last_gib)
	net.report("hop:%s gait=%d tris=%d stumps=%d gib=%s" % ["ok" if ok1 else "bad", z._gait, z._rig.triangles_left(), z._stump_info.size(), str(is_instance_valid(z.last_gib))])
	# shoot the right forearm on our copy: request_hit goes to the host by RPC
	var mid := _seg_mid(z, Zombie.PART_FOREARM_R)
	z.request_hit(95.0, false, net.local_id(), mid - Vector3(0, 0, 0.05), Vector3(0, 0, 1))
	var arm_ok := await _wait_for(func() -> bool: return z._side_arm_lost(false) > 0, 15.0)
	await create_timer(0.3).timeout
	net.report("arm:%s severed=%d dmg=%.1f range=%.2f" % ["ok" if arm_ok and z.attack_damage < 12.0 else "bad", z.severed, z.attack_damage, z.attack_range])
	await _wait_for(func() -> bool: return z._legs_lost() >= 2, 15.0)
	await create_timer(0.5).timeout
	var cs := z.get_node("Collision") as CollisionShape3D
	var low: bool = cs.position.y + (cs.shape as CapsuleShape3D).radius < 0.6
	net.report("crawl:%s gait=%d crawling=%s low=%s" % ["ok" if z._crawling and z._gait == Zombie.GAIT_CRAWL and low else "bad", z._gait, str(z._crawling), str(low)])
	await _wait_for(func() -> bool: return z.state_id == Zombie.State.DEAD, 15.0)
	await create_timer(0.3).timeout
	net.report("dead:%s severed=%d state=%d" % ["ok" if (z.severed & Zombie.PART_HEAD) != 0 and z.state_id == Zombie.State.DEAD else "bad", z.severed, z.state_id])
	await create_timer(3.0).timeout
	quit(0)

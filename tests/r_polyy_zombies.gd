extends SceneTree
## Renders Polyy zombies in the real game scene: an idle line-up (scale, facing, feet), a walking
## group seen from the side, a chase toward the player and attack swipes around the player.
## Needs a real renderer (run under xvfb-run, NOT --headless):
##   xvfb-run -a -s '-screen 0 1280x720x24' godot --path . --script res://tests/r_polyy_zombies.gd -- /abs/out_dir

var out_dir := "/tmp/polyy_render"
var main: Node
var p: Node3D


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out_dir = args[0]
	DirAccess.make_dir_recursive_absolute(out_dir)
	_run.call_deferred()


func _shot(shot_name: String, cam: Camera3D, pos: Vector3, look: Vector3, frames: int = 4) -> void:
	cam.global_position = pos
	cam.look_at(look, Vector3.UP)
	for _i in frames:
		await process_frame
	var img := root.get_viewport().get_texture().get_image()
	img.save_png("%s/%s.png" % [out_dir, shot_name])
	print("SAVED ", shot_name, " ", img.get_size())


func _ground(x: float, z: float) -> Vector3:
	return Vector3(x, main.world.get_height(x, z) + 0.05, z)


func _face(z: Zombie, toward: Vector3) -> void:
	var d := toward - z.global_position
	z.rotation.y = atan2(-d.x, -d.z)


func _keep_player() -> void:
	p.health = 100.0
	if "hunger" in p:
		p.hunger = 100.0
	if "thirst" in p:
		p.thirst = 100.0


func _run() -> void:
	await physics_frame
	var net: Node = root.get_node_or_null("Net")
	net.host_solo(31347)
	main = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	current_scene = main
	for _i in 40:
		await physics_frame
	p = net.players.get(1)
	var sp = get_first_node_in_group("spawner")
	sp.enabled = false
	sp.kill_all()
	await physics_frame
	var base: Vector3 = p.global_position
	# ---- 1. idle line-up, facing the camera (which stands on the player's side)
	var kinds := [Zombie.KIND_WALKER, Zombie.KIND_WALKER, Zombie.KIND_WALKER, Zombie.KIND_RUNNER, Zombie.KIND_BLOATER, Zombie.KIND_BRUTE, Zombie.KIND_WALKER, Zombie.KIND_WALKER]
	var seeds := [0, 2, 6, 0, 0, 0, 10, 12]   # WALKER_MODELS index: cop, rotten_suit, bathrobe, ..., red_dress, red_hoodie
	var zs: Array = []
	var cam_pos: Vector3 = base + Vector3(0, 1.5, 0)
	for i in kinds.size():
		var pos := _ground(base.x - 7.0 + 2.0 * i, base.z - 9.0)
		var z: Zombie = sp.spawn_zombie_at(pos, false, kinds[i])
		z.variant_seed = int(seeds[i]) + 13 * 1000 if kinds[i] == Zombie.KIND_WALKER else 5 * 1000
		z.set_physics_process(false)
		_face(z, Vector3(base.x, pos.y, base.z))
		zs.append(z)
	for _i in 10:
		await physics_frame
	var names := []
	for z in zs:
		names.append("%s %.2fm" % [(z as Zombie).model_name(), (z as Zombie)._height])
	print("LINEUP ", names)
	var cam := Camera3D.new()
	cam.fov = 55
	root.add_child(cam)
	cam.current = true
	var mid := _ground(base.x, base.z - 9.0)
	_keep_player()
	await _shot("1_lineup_front", cam, _ground(mid.x, mid.z + 7.5) + Vector3(0, 1.4, 0), mid + Vector3(0, 0.9, 0), 5)
	await _shot("2_lineup_side", cam, _ground(mid.x - 11.0, mid.z + 3.0) + Vector3(0, 1.4, 0), mid + Vector3(-5.0, 0.9, 0))
	await _shot("3_lineup_close", cam, zs[0].global_position + Vector3(1.6, 1.5, 3.2), zs[0].global_position + Vector3(1.5, 1.0, 0))
	# ---- 2. walking across the view (-X direction), camera to the side
	for i in zs.size():
		var z: Zombie = zs[i]
		z.global_position = _ground(base.x + 6.0 + (i % 4) * 1.6, base.z - 6.0 - int(i / 4) * 2.2)
		z.set_physics_process(true)
		z._home = z.global_position
		z._set_state(Zombie.State.WANDER)
		z._wander_target = z.global_position + Vector3(-40, 0, 0)
		z._state_limit = 999.0
		z.rotation.y = PI * 0.5   # already facing -X
	for _i in 50:
		_keep_player()
		await physics_frame
	var c := Vector3.ZERO
	for z in zs:
		c += (z as Zombie).global_position
	c /= zs.size()
	await _shot("4_walk_side", cam, _ground(c.x + 0.5, c.z + 8.0) + Vector3(0, 1.3, 0), c + Vector3(0, 0.9, 0))
	await _shot("5_walk_front", cam, _ground(c.x - 8.0, c.z + 1.0) + Vector3(0, 1.4, 0), c + Vector3(0, 0.9, 0))
	# ---- 3. chase toward the player (player-eye view)
	for i in zs.size():
		var z: Zombie = zs[i]
		z.global_position = _ground(base.x - 6.0 + 1.7 * i, base.z - 16.0 - (i % 2) * 1.5)
		z.rotation.y = 0.0
		z.alert_to(p)
	for _i in 40:
		_keep_player()
		await physics_frame
	var eye: Vector3 = p.global_position + Vector3(0, 1.6, 0)
	await _shot("6_chase_player_eye", cam, eye + Vector3(0, 0, 0.3), eye + Vector3(0, -0.5, -10))
	# ---- 4. attack: ring around the player, freeze mid-swipe
	var ring := [zs[0], zs[1], zs[4], zs[5]]
	for i in ring.size():
		var z: Zombie = ring[i]
		var a := -PI * 0.5 + (i - 1.5) * 0.75
		z.global_position = _ground(base.x + cos(a) * 1.4, base.z + sin(a) * 1.4)
		z.velocity = Vector3.ZERO
		z.alert_to(p)
	for z in zs:
		if not ring.has(z):
			(z as Zombie).global_position += Vector3(0, 0, -30)
	var frozen := 0
	for _i in 300:
		_keep_player()
		await physics_frame
		for z in ring:
			var zz: Zombie = z
			if zz.is_processing() and zz._anim_player.current_animation == Zombie.CLIP_ATTACK and zz._anim_player.current_animation_position > 0.7:
				zz.set_process(false)
				zz.set_physics_process(false)
				frozen += 1
		if frozen >= ring.size():
			break
	print("FROZEN mid-swipe: ", frozen)
	var pp: Vector3 = p.global_position
	await _shot("7_attack_side", cam, _ground(pp.x + 5.5, pp.z - 0.5) + Vector3(0, 1.5, 0), pp + Vector3(0, 1.0, -1.0))
	await _shot("8_attack_over_shoulder", cam, pp + Vector3(0.6, 1.9, 2.2), pp + Vector3(0, 1.2, -1.3))
	# profile of one frozen swipe: everyone else out of the way, camera square to the cop->player line
	var cop: Zombie = ring[0]
	for z in ring:
		if z != cop:
			(z as Zombie).global_position += Vector3(0, 0, -25)
	var dvec: Vector3 = cop.global_position - pp
	dvec.y = 0.0
	var nrm := Vector3(-dvec.z, 0, dvec.x).normalized()
	var midp: Vector3 = (cop.global_position + pp) * 0.5
	await _shot("8b_attack_profile", cam, _ground(midp.x + nrm.x * 4.0, midp.z + nrm.z * 4.0) + Vector3(0, 1.3, 0), midp + Vector3(0, 1.0, 0))
	# ---- 5. gore: an arm and a leg shot off, a decapitated corpse
	for z in ring:
		(z as Zombie).global_position += Vector3(0, 0, -40)
	var g1: Zombie = zs[2]
	var g2: Zombie = zs[3]
	var g3: Zombie = zs[6]
	var gx := base.x + 12.0
	var gz := base.z - 4.0
	for gi in 3:
		var gzb: Zombie = [g1, g2, g3][gi]
		gzb.set_process(true)
		gzb.set_physics_process(false)
		gzb.global_position = _ground(gx + gi * 2.0, gz)
		gzb.rotation.y = 0.0
		gzb.state_id = Zombie.State.IDLE
	await physics_frame
	var fa: Vector3 = (g1._bone_world(g1._bones["RightForeArm"]) + g1._bone_world(g1._bones["RightHand"])) * 0.5
	g1._take_damage(40.0, false, 0, fa + Vector3(0, 0, -0.3), Vector3(0, 0, 1))
	g2._take_damage(45.0, false, 0, g2.global_position + Vector3(-0.1, 0.35, 0.3), Vector3(0, 0, -1))
	g3._take_damage(300.0, true, 0, g3.global_position + Vector3(0, g3._height - 0.05, 0.2), Vector3(0, 0, -1))
	for _i in 6:
		await physics_frame
	print("GORE severed: ", g1.severed, " ", g2.severed, " ", g3.severed)
	var gc := _ground(gx + 2.0, gz)
	await _shot("9_gore", cam, _ground(gx + 2.0, gz - 4.5) + Vector3(0, 1.5, 0), gc + Vector3(0, 0.8, 0), 6)
	quit(0)

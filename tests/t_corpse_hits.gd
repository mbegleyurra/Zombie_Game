extends SceneTree
## Corpses react to being shot and despawn after Zombie.corpse_time (headless):
##   godot --headless --path . --script res://tests/t_corpse_hits.gd
## A dead zombie gets a lying hit shape (layer 4, bullets' mask; nothing walks against it), real rays hit it, a hit
## adds a wound and makes the body jolt, a heavy round takes a limb, a big headshot bursts the head; it is gone after
## corpse_time (30 s).

const PORT := 31483
var fails := 0


func check(c: bool, msg: String) -> void:
	if c:
		print("PASS  ", msg)
	else:
		fails += 1
		print("FAIL  ", msg)


func _initialize() -> void:
	_run.call_deferred()


func _frames(n: int) -> void:
	for _i in n:
		await physics_frame


func _run() -> void:
	await physics_frame
	var net: Node = root.get_node("Net")
	net.world_id = 1
	check(net.host_solo(PORT) == OK, "Net.host_solo ok")
	var main = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	current_scene = main
	await _frames(40)
	var sp = get_first_node_in_group("spawner")
	sp.kill_all()
	var p = net.players.get(1)
	check(is_equal_approx(Zombie.new().corpse_time, 30.0), "corpses lie for 30 s")
	var fwd: Vector3 = -p.global_transform.basis.z
	fwd.y = 0.0
	fwd = fwd.normalized()
	var z: Zombie = sp.spawn_zombie_at(p.global_position + fwd * 6.0, false, Zombie.KIND_WALKER)
	z.corpse_time = 4.0
	await _frames(10)
	z.max_health = 100.0
	z.health = 100.0
	for _k in 4:
		z._take_damage(30.0, false, 1, z.global_position + Vector3.UP * 1.1, fwd)
		await _frames(30)
	print("INFO  severed at death %d" % z.severed)
	await _frames(int(Zombie.DEATH_TIME * 1.6 * 60) + 10)
	var ch := z.get_node_or_null("CorpseHit") as CollisionObject3D
	print("INFO  corpse shapes %d" % (ch.get_child_count() if ch else -1))
	check(ch != null and ch.collision_layer == 4 and ch.get_child_count() >= 2, "the corpse has a lying hit shape on the bullets' layer")
	check(z.collision_layer == 0, "the standing capsule no longer stops bullets")
	# a real ray down onto the body hits the corpse shape
	var space: PhysicsDirectSpaceState3D = z.get_world_3d().direct_space_state
	var chest: Vector3 = z._bone_pos(z._rig.b("Spine"))
	var q := PhysicsRayQueryParameters3D.create(chest + Vector3.UP * 2.0 - fwd * 0.5, chest - Vector3.UP * 0.5 + fwd * 0.1, 1 | 4)
	var res := space.intersect_ray(q)
	check(not res.is_empty() and res["collider"] == ch, "a shot down at the lying chest hits the corpse (%s)" % str(res.get("collider")))
	var w0: int = z.wound_count
	var spine_before: Quaternion = z._skel.get_bone_pose_rotation(z._rig.b("Spine"))
	(res.get("collider", ch) as Object).call("request_hit", 34.0, false, 1, res.get("position", chest), (chest - (chest + Vector3.UP * 2.0)).normalized())
	await _frames(6)
	check(z.wound_count > w0, "a shot into the corpse tears a wound (%d -> %d)" % [w0, z.wound_count])
	check(z._jolt > 0.0, "the corpse jolts with the hit")
	var spine_mid: Quaternion = z._skel.get_bone_pose_rotation(z._rig.b("Spine"))
	check(spine_before.angle_to(spine_mid) > 0.02, "the spine moves in the jolt (%.3f rad)" % spine_before.angle_to(spine_mid))
	await _frames(40)
	check(z._jolt == 0.0, "the jolt settles")
	# heavy round on a leg takes it off
	var leg: Array = z._corpse_seg(Zombie.PART_LEG_R)
	var lp: Vector3 = ((leg[0] as Vector3) + (leg[1] as Vector3)) * 0.5
	for _i in 3:
		z.request_hit(60.0, false, 1, lp, Vector3.DOWN)
		await _frames(2)
	check((z.severed & Zombie.PART_LEG_R) != 0, "heavy rounds into a corpse's thigh take the leg off")
	# head burst
	var hw: Vector3 = z._rig.head_world()
	check(z.is_head_hit(hw), "the corpse's head counts as a head hit")
	z.request_hit(160.0, true, 1, hw, Vector3.DOWN)
	await _frames(4)
	check((z.severed & Zombie.PART_HEAD) != 0, "a big round into a corpse's head bursts it")
	check(z.state_id == Zombie.State.DEAD, "still dead")
	# despawn
	await create_timer(4.5).timeout
	check(not is_instance_valid(z), "the corpse despawns after corpse_time")
	print("RESULT failures=%d" % fails)
	quit(1 if fails > 0 else 0)

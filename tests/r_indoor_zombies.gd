extends "res://tests/r_wounds.gd"
## Renders indoor zombies on Dead Acres 3 (cop in the police station, chef in a kitchen, overalls on a farm, a house
## zombie) and a corpse reacting to shots:
##   xvfb-run -a -s '-screen 0 1280x720x24' godot --path . --script res://tests/r_indoor_zombies.gd -- /abs/out


func _find(models: Array, lts: Array) -> Zombie:
	for z in get_nodes_in_group("zombies"):
		var zz := z as Zombie
		if zz == null or zz.exit_path.is_empty() or not models.has(zz.model_name()):
			continue
		for b in sp._buildings(main.world):
			if lts.has(str(b.get_meta("location_type"))):
				var l: Vector3 = (b as Node3D).global_transform.affine_inverse() * zz.global_position
				var fp: Vector2 = b.get_meta("footprint")
				if absf(l.x) <= fp.x * 0.5 + 0.5 and absf(l.z) <= fp.y * 0.5 + 0.5:
					return zz
	return null


func _portrait(name: String, z: Zombie) -> void:
	if z == null:
		print("MISSING ", name)
		return
	var room: AABB = z.indoor_room if z.indoor_room.size != Vector3.ZERO else AABB(z.global_position - Vector3(2, 0, 2), Vector3(4, 2, 4))
	var head: Vector3 = z.global_position + Vector3.UP * 1.3
	# camera toward the room's farthest corner at eye height, stopped short of the first wall
	var space := z.get_world_3d().direct_space_state
	var best := Vector3.ZERO
	var best_d := -1.0
	for cx in [room.position.x, room.end.x]:
		for cz in [room.position.z, room.end.z]:
			var c := Vector3(cx, room.position.y + 1.6, cz)
			var res := space.intersect_ray(PhysicsRayQueryParameters3D.create(head, c, 1))
			if not res.is_empty():
				c = head + (c - head) * maxf(((res["position"] as Vector3).distance_to(head) - 0.35) / head.distance_to(c), 0.05)
			var d := c.distance_to(head)
			if d > best_d:
				best_d = d
				best = c
	p.global_position = best + Vector3.UP * 30.0   # keep the player body out of frame but near (dormancy)
	await _frames(20)
	await _shot(name, best, head - Vector3.UP * 0.35)


func _run() -> void:
	await physics_frame
	var net: Node = root.get_node_or_null("Net")
	net.world_id = 3
	net.host_solo(31351)
	main = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	current_scene = main
	for _i in 90:
		await physics_frame
	p = net.players.get(1)
	sp = get_first_node_in_group("spawner")
	p.health = 100000.0
	p.weapons.visible = false
	_hide_ui()
	var dn = get_first_node_in_group("daynight")
	if dn != null and "time_hours" in dn:
		dn.set("time_hours", 13.0)
	cam = Camera3D.new()
	cam.fov = 70
	cam.near = 0.02
	main.add_child(cam)
	sp.dormancy_enabled = false
	for z in get_nodes_in_group("zombies"):
		sp.set_tier(z, 0)
	await _portrait("I1_police_cop", _find(["zombie_cop"], ["police_station"]))
	await _portrait("I2_kitchen_chef", _find(["zombie_chef"], ["shops", "hotel", "grocery", "gas_station"]))
	await _portrait("I3_farm_overalls", _find(["zombie_overalls"], ["farmhouse", "barn"]))
	await _portrait("I4_house", _find(["zombie_bathrobe", "zombie_red_dress", "zombie_green_sweater"], ["house"]))
	await _portrait("I5_office", _find(["zombie_office_clerk"], ["office", "hospital"]))
	# ---- corpse: kill one in the open, then shoot the body
	var spot: Vector3 = _ground(Vector3(0, 0, 0))   # courthouse square lawn
	p.global_position = spot + Vector3(0, 30, 8)
	var z := sp.spawn_zombie_at(spot, false, Zombie.KIND_WALKER) as Zombie
	z.max_health = 100.0
	z.health = 100.0
	for _k in 4:
		z._take_damage(30.0, false, 1, z.global_position + Vector3.UP * 1.1, Vector3(1, 0, 0))
		await _frames(20)
	for _i in 90:
		await physics_frame
	var c: Vector3 = z._bone_pos(z._rig.b("Spine"))
	var eye := c + Vector3(-2.2, 1.5, 1.2)
	await _shot("C0_corpse", eye, c)
	var shots := [[z._bone_pos(z._rig.b("Spine")), 34.0, false], [z._bone_pos(z._rig.b("RightUpLeg")).lerp(z._bone_pos(z._rig.b("RightLeg")), 0.5), 60.0, false],
		[z._bone_pos(z._rig.b("RightUpLeg")).lerp(z._bone_pos(z._rig.b("RightLeg")), 0.5), 60.0, false], [z._rig.head_world(), 160.0, true]]
	var i := 0
	for s in shots:
		var at: Vector3 = s[0]
		z.request_hit(float(s[1]), bool(s[2]), 1, at, (at - eye).normalized())
		await _frames(4)
		await _shot("C%d_corpse_hit_jolt" % (i + 1), eye, c)
		await _frames(30)
		await _shot("C%d_corpse_hit_after" % (i + 1), eye, c)
		i += 1
	quit()

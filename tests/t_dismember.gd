extends SceneTree
## Dismemberment: every part comes off from a hit at that part, per-weapon thresholds (buckshot
## at 5 m takes an arm in one shot, a 9 mm needs several), real limb gibs, stumps, behaviour per
## missing-part combination, crawler still hunts and hurts, decapitation kills, caps on gibs.
## Run: godot --headless --path . --script res://tests/t_dismember.gd

var fails := 0
var zsp: ZombieSpawner
var player
var slot := 0


func check(cond: bool, label: String) -> void:
	if cond:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label)


func info(s: String) -> void:
	print("INFO  ", s)


func _frames(n: int) -> void:
	for _i in range(n):
		await physics_frame


## Separate shots, never one burst: waits until 120 ms of real time (Zombie.BURST_MS pools hits by tick time) have
## passed, whatever a long first frame does to a SceneTree timer.
func _gap() -> void:
	var t0 := Time.get_ticks_msec()
	await create_timer(0.12).timeout
	while Time.get_ticks_msec() - t0 < 120:
		await process_frame


func _initialize() -> void:
	_run.call_deferred()


func _spawn(kind: int = Zombie.KIND_WALKER) -> Zombie:
	slot += 1
	var pos := Vector3(40 + (slot % 12) * 6, 0.1, 40 + int(slot / 12.0) * 6)
	var z: Zombie = zsp.spawn_zombie_at(pos, false, kind)
	z.rotation.y = 0.0   # faces -Z
	z.set_physics_process(false)   # no AI wandering while we aim at it
	return z


## Segment [a, b] of a part on the posed zombie (world).
func _seg(z: Zombie, part: int) -> Array:
	for s in z._segments():
		if int(s[0]) == part:
			return [s[1], s[2]]
	return []


## Shoots `z` at the middle of `part` from the front (shot travels +Z).
## Thighs are shot from behind: the hanging hands cover them from the front (and take the hit).
func _shoot_part(z: Zombie, part: int, dmg: float, head := false) -> void:
	var s := _seg(z, part)
	if s.is_empty():
		return
	var mid: Vector3 = ((s[0] as Vector3) + (s[1] as Vector3)) * 0.5
	var dir := Vector3(0, 0, -1) if part in [Zombie.PART_LEG_L, Zombie.PART_LEG_R] else Vector3(0, 0, 1)
	z._take_damage(dmg, head, 1, mid - dir * 0.08, dir)


## Real buckshot: 8 pellets in the shotgun's cone from `dist` metres in front, aimed at `target`;
## each pellet ray that hits the zombie (capsule or limb hitbox) is delivered like Bullet does.
func _shotgun_blast(z: Zombie, target: Vector3, dist: float) -> int:
	var wd: WeaponData = WeaponDB.get_weapon("shotgun")
	var origin := target - Vector3(0, 0, dist)
	var basis := Basis.looking_at(target - origin, Vector3.UP)
	var space := z.get_world_3d().direct_space_state
	var hits := 0
	for _p in range(wd.pellets):
		var d := WeaponController._spread_dir(basis, wd.spread_deg)
		var q := PhysicsRayQueryParameters3D.create(origin, origin + d * 30.0, 4)
		var res := space.intersect_ray(q)
		if res.is_empty():
			continue
		var col: Object = res["collider"]
		if col != z and not (col is Zombie.LimbHitbox and (col as Zombie.LimbHitbox).zombie == z):
			continue
		var hp: Vector3 = res["position"]
		var dmg := wd.damage * WeaponController._falloff(wd, origin.distance_to(hp))
		var head: bool = col.call("is_head_hit", hp)
		if head:
			dmg *= wd.headshot_mult
		col.call("request_hit", dmg, head, 1, hp, d)


		hits += 1
	return hits


func _run() -> void:
	var floor_body := StaticBody3D.new()
	floor_body.collision_layer = 1
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(600, 1, 600)
	cs.shape = box
	floor_body.add_child(cs)
	floor_body.position = Vector3(0, -0.5, 0)
	root.add_child(floor_body)
	player = (load("res://scenes/player/player.tscn") as PackedScene).instantiate()
	player.name = "1"
	player.position = Vector3(0, 0.2, 0)
	root.add_child(player)
	await _frames(10)
	zsp = ZombieSpawner.new()
	root.add_child(zsp)
	zsp.enabled = false
	# fixed population: calm zombies > 85 m from every player freeze (dormancy); this test aims at zombies placed up to
	# ~120 m from the player and drives their limbs by hand, so keep them all awake
	zsp.dormancy_enabled = false
	await _frames(3)

	# ---- model: humanoid rig with real forearm / shin / neck bones
	var zm := _spawn()
	await _frames(4)
	check(zm._rig != null and zm._skel != null, "zombie uses the Polyy model on the dismemberment rig")
	if zm._rig == null:
		print("RESULT failures=", fails + 1)
		quit(1)
		return
	for bn in ["Head", "Neck", "LeftArm", "LeftForeArm", "LeftHand", "RightUpLeg", "RightLeg", "RightFoot", "Spine"]:
		check(zm._rig.b(bn) >= 0, "rig has bone %s" % bn)
	var tri0: int = zm._rig.triangles_left()
	info("body triangles %d, head radius %.2f, height %.2f" % [tri0, zm._rig.head_radius, zm._rig.height])

	# ---- each part comes off from a heavy hit at that part (hunting rifle, 95)
	var parts := {Zombie.PART_ARM_L: "left upper arm", Zombie.PART_ARM_R: "right upper arm",
		Zombie.PART_FOREARM_L: "left forearm", Zombie.PART_FOREARM_R: "right forearm",
		Zombie.PART_LEG_L: "left thigh", Zombie.PART_LEG_R: "right thigh",
		Zombie.PART_SHIN_L: "left shin", Zombie.PART_SHIN_R: "right shin"}
	for part in parts:
		var z := _spawn()
		z.max_health = 1000.0
		z.health = 1000.0
		await _frames(3)
		var t_before: int = z._rig.triangles_left()
		_shoot_part(z, part, 95.0)
		await _frames(1)
		check(z.last_hit_part == part and (z.severed & part) != 0, "%s hit -> that part comes off (hit part %d, severed %d)" % [parts[part], z.last_hit_part, z.severed])
		var g := z.last_gib
		var gib_verts := 0
		if is_instance_valid(g):
			for c in g.get_children():
				if c is MeshInstance3D and (c as MeshInstance3D).mesh is ArrayMesh:
					gib_verts = maxi(gib_verts, ((c as MeshInstance3D).mesh as ArrayMesh).surface_get_array_len(0))
		check(gib_verts > 60, "%s gib is the limb's own mesh (%d verts), not a box" % [parts[part], gib_verts])
		check(z._rig.triangles_left() < t_before, "%s triangles cut out of the body (%d -> %d)" % [parts[part], t_before, z._rig.triangles_left()])
		check(z._stump_info.size() >= 1 and is_instance_valid(z._stump_info[0][2]), "%s leaves a spurting stump" % parts[part])
		check(z.state_id != Zombie.State.DEAD, "%s loss does not kill" % parts[part])

	# ---- decapitation kills, from a hit at the head
	var zh := _spawn()
	await _frames(3)
	zh.health = 70.0   # the 81-damage headshot kills it
	var hc: Vector3 = zh._rig.head_world()
	check(zh.is_head_hit(hc + Vector3(0, 0, -0.15)), "a point on the face counts as a head hit")
	check(not zh.is_head_hit(zh.global_position + Vector3(0, 0.9, -0.3)), "a chest hit is not a head hit")
	zh._take_damage(27.0 * 3.0, true, 1, hc - Vector3(0, 0, 0.2), Vector3(0, 0, 1))
	await _frames(1)
	check((zh.severed & Zombie.PART_HEAD) != 0 and zh.state_id == Zombie.State.DEAD, "killing headshot (9 mm x3) decapitates and kills")
	check(is_instance_valid(zh.last_gib), "head flies off as a gib")
	var neck_spurt := false
	for e in zh._stump_info:
		if float(e[4]) > 1.4 and is_instance_valid(e[2]):
			neck_spurt = true
	check(neck_spurt, "neck stump spurts (strong)")
	# non-fatal head trauma on a tough zombie still decapitates -> dead
	var zh2 := _spawn(Zombie.KIND_BLOATER)
	await _frames(3)
	zh2._take_damage(95.0 * 4.0 * 0.5, true, 1, zh2._rig.head_world() - Vector3(0, 0, 0.2), Vector3(0, 0, 1))
	check((zh2.severed & Zombie.PART_HEAD) != 0 and zh2.state_id == Zombie.State.DEAD, "heavy head hit on a bloater decapitates -> dead (hp %.0f)" % zh2.health)

	# ---- thresholds by weapon class
	# pistol (27) on the upper arm: one shot never takes it, it needs several
	var zp := _spawn()
	zp.max_health = 1000.0
	zp.health = 1000.0
	await _frames(3)
	var shots := 0
	while (zp.severed & Zombie.PART_ARM_R) == 0 and shots < 10:
		_shoot_part(zp, Zombie.PART_ARM_R, 27.0)
		shots += 1
		await _gap()   # separate shots, not one burst
	check(shots >= 3 and (zp.severed & Zombie.PART_ARM_R) != 0, "pistol needs several hits to take an upper arm (%d)" % shots)
	var zp2 := _spawn()
	zp2.max_health = 1000.0
	zp2.health = 1000.0
	await _frames(3)
	shots = 0
	while (zp2.severed & Zombie.PART_LEG_L) == 0 and shots < 10:
		_shoot_part(zp2, Zombie.PART_LEG_L, 27.0)
		shots += 1
		await _gap()
	check(shots >= 4, "pistol needs 4+ hits for a thigh (%d)" % shots)
	# heavy rifle-class round (42 damage) takes a forearm in one hit, a thigh in two
	var zr := _spawn()
	zr.max_health = 1000.0
	zr.health = 1000.0
	await _frames(3)
	_shoot_part(zr, Zombie.PART_FOREARM_L, 42.0)
	check((zr.severed & Zombie.PART_FOREARM_L) != 0, "one 42-damage rifle hit takes a forearm")
	await _gap()
	_shoot_part(zr, Zombie.PART_LEG_R, 42.0)
	check((zr.severed & Zombie.PART_LEG_R) == 0, "one 42-damage rifle hit does not take a thigh")
	# shotgun at 5 m aimed at an arm: off in one shot (real pellet spread through the physics)
	seed(20261208)   # fixed pellet patterns: the test is deterministic, the spread is the real cone
	var arm_off := 0
	var trials := 12
	var pellet_hits := 0
	for t in range(trials):
		var zs := _spawn()
		zs.max_health = 1000.0
		zs.health = 1000.0
		await _frames(3)
		var s := _seg(zs, Zombie.PART_ARM_R)
		var aim: Vector3 = ((s[0] as Vector3) + (s[1] as Vector3)) * 0.5
		var nh := _shotgun_blast(zs, aim, 5.0)
		pellet_hits += nh
		if zs._arms_lost() > 0 and zs._side_arm_lost(false) > 0:
			arm_off += 1
		zs.queue_free()
		await _frames(1)
	info("shotgun at 5 m on the right arm: arm off in %d of %d blasts (%.1f pellets on the body per blast)" % [arm_off, trials, float(pellet_hits) / trials])
	check(arm_off >= trials - 2, "shotgun at 5 m blows the arm off in one shot (%d/%d)" % [arm_off, trials])
	# centre-mass blast at 5 m: limbs may go, but not every time
	var cm_arms := 0
	for t in range(trials):
		var zs := _spawn()
		zs.max_health = 1000.0
		zs.health = 1000.0
		await _frames(3)
		_shotgun_blast(zs, zs.global_position + Vector3(0, 0.85, 0), 5.0)
		cm_arms += (1 if zs._side_arm_lost(true) == 2 else 0) + (1 if zs._side_arm_lost(false) == 2 else 0)
		zs.queue_free()
		await _frames(1)
	info("shotgun at 5 m centre mass: %d whole arms lost over %d blasts" % [cm_arms, trials])
	check(float(cm_arms) / (trials * 2) < 0.5 * float(arm_off) / trials, "centre-mass buckshot spares the upper arms far more often than an arm-aimed blast (%d of %d arms vs %d/%d)" % [cm_arms, trials * 2, arm_off, trials])
	# shotgun at 20 m: pellets spread and fall off, the arm usually stays
	var far_off := 0
	for t in range(trials):
		var zs := _spawn()
		zs.max_health = 1000.0
		zs.health = 1000.0
		await _frames(3)
		var s := _seg(zs, Zombie.PART_ARM_R)
		_shotgun_blast(zs, ((s[0] as Vector3) + (s[1] as Vector3)) * 0.5, 20.0)
		if zs._side_arm_lost(false) > 0:
			far_off += 1
		zs.queue_free()
		await _frames(1)
	check(far_off <= trials / 3, "shotgun at 20 m rarely takes the arm (%d/%d)" % [far_off, trials])
	# point-blank buckshot to the chest of a walker: split at the waist
	var zt := _spawn()
	await _frames(3)
	for _p in range(8):
		# chest = 62 % of the body height (the Polyy models are 1.6-1.95 m: a fixed height can land on the hips)
		zt._take_damage(13.0, false, 1, zt.global_position + Vector3(randf_range(-0.08, 0.08), zt._height * 0.62 + randf_range(-0.06, 0.06), -0.25), Vector3(0, 0, 1))
	await _frames(1)
	check(zt.state_id == Zombie.State.DEAD and (zt.severed & Zombie.PART_TORSO) != 0, "point-blank buckshot to the chest blows the body apart at the waist")
	check(is_instance_valid(zt.last_gib), "upper body flies off as a gib")

	# ---- limb hitboxes: a shot at an outstretched hand lands
	var zc := _spawn()
	zc.alert_to(player)
	await _frames(20)
	var fs := _seg(zc, Zombie.PART_FOREARM_L)
	var hand: Vector3 = fs[1]
	var lp := zc.to_local(hand)
	info("chasing zombie: left hand at local %s" % str(lp))
	var space := zc.get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(hand + Vector3(0, 0, -3), hand + Vector3(0, 0, 3), 4)
	var res := space.intersect_ray(q)
	check(not res.is_empty() and res["collider"] is Zombie.LimbHitbox, "outstretched forearm has a hitbox (%s)" % (str(res.get("collider")) if not res.is_empty() else "miss"))
	# limbs inside the body capsule have no hitbox of their own (one collider per bullet path)
	var zi := _spawn()
	await _frames(4)
	var ua := _seg(zi, Zombie.PART_ARM_R)
	var um: Vector3 = ((ua[0] as Vector3) + (ua[1] as Vector3)) * 0.5
	var q2 := PhysicsRayQueryParameters3D.create(um + Vector3(0, 0, -3), um + Vector3(0, 0, 3), 4)
	var r2 := space.intersect_ray(q2)
	check(not r2.is_empty() and r2["collider"] == zi, "hanging upper arm is hit through the body capsule, no overlapping hitbox (%s)" % (str(r2.get("collider")) if not r2.is_empty() else "miss"))

	# ---- behaviour per missing-part combination (as a peer applies replicated `severed`)
	var base := _spawn()
	await _frames(3)
	var r0: float = base.attack_range
	var d0: float = base.attack_damage
	var s0: float = base._speed_mult()
	var combos := [
		["one arm", Zombie.PART_ARM_L],
		["one forearm", Zombie.PART_FOREARM_R],
		["both arms", Zombie.PART_ARM_L | Zombie.PART_FOREARM_R],
		["one leg", Zombie.PART_LEG_R],
		["one shin", Zombie.PART_SHIN_L],
		["both legs", Zombie.PART_LEG_L | Zombie.PART_SHIN_R],
		["legs + one arm", Zombie.PART_LEG_L | Zombie.PART_LEG_R | Zombie.PART_ARM_R],
		["no arms no legs", Zombie.PART_LEG_L | Zombie.PART_LEG_R | Zombie.PART_ARM_R | Zombie.PART_ARM_L],
	]
	var zz := {}
	for c in combos:
		var z := _spawn()
		await _frames(2)
		z.severed = int(c[1])
		await _frames(2)
		zz[c[0]] = z
		info("%-16s gait %d range %.2f dmg %.1f speed x%.2f bite %s crawl %s" % [c[0], z._gait, z.attack_range, z.attack_damage, z._speed_mult(), str(z._bite), str(z._crawling)])
	var z1: Zombie = zz["one arm"]
	check(z1.attack_damage < d0 and z1.attack_range < r0 and not z1._bite and z1._gait == Zombie.GAIT_WALK, "one arm: weaker, shorter swing with the other arm, still walks")
	var zf: Zombie = zz["one forearm"]
	check(zf.attack_damage < d0 and not zf._bite, "one forearm: weaker swing")
	var z2: Zombie = zz["both arms"]
	check(z2._bite and z2.attack_range <= 1.0 and z2.attack_damage <= d0 * 0.5 + 0.01, "both arms: bite only, must get within 1 m, half damage")
	var z3: Zombie = zz["one leg"]
	check(z3._gait == Zombie.GAIT_HOP and z3._speed_mult() < s0 * 0.5 and not z3._crawling, "one leg: hops, under half speed")
	var z3b: Zombie = zz["one shin"]
	check(z3b._gait == Zombie.GAIT_HOP, "one shin: hops too")
	var z4: Zombie = zz["both legs"]
	check(z4._gait == Zombie.GAIT_CRAWL and z4._crawling and z4._speed_mult() < s0 * 0.3, "both legs: crawls on its arms, very slow")
	var ccs := z4.get_node("Collision") as CollisionShape3D
	var cap := ccs.shape as CapsuleShape3D
	var top := ccs.position.y + cap.radius
	check(top < 0.6 and absf(ccs.rotation.x) > 1.0, "crawler collision lies low along the body (top %.2f m)" % top)
	var z5: Zombie = zz["legs + one arm"]
	check(z5._gait == Zombie.GAIT_CRAWL and z5._speed_mult() < z4._speed_mult(), "one-armed crawler is slower still")
	var z6: Zombie = zz["no arms no legs"]
	check(z6._gait == Zombie.GAIT_SQUIRM and z6._speed_mult() <= 0.06 and z6.attack_damage < d0 * 0.4, "no arms no legs: squirms in place, nearly harmless")
	# pose reads on screen: crawler's body is horizontal and low
	await _frames(40)
	var ext := _mesh_aabb(z4)
	check(ext.size.y < 0.75, "crawler's body lies flat (height %.2f m)" % ext.size.y)

	# ---- leg shot knocks a running zombie down; a fresh leg loss always does
	var zk := _spawn(Zombie.KIND_RUNNER)
	zk.max_health = 1000.0
	zk.health = 1000.0
	await _frames(3)
	_shoot_part(zk, Zombie.PART_SHIN_L, 95.0)
	check(zk.downed and zk._gait == Zombie.GAIT_HOP, "losing a leg knocks the zombie down, it gets up as a hopper")
	zk.set_physics_process(true)
	await create_timer(2.4).timeout
	check(not zk.downed, "downed zombie gets back up")
	zk.set_physics_process(false)

	# ---- the crawler still hunts and hurts (real AI on)
	for c in zz.values():
		(c as Zombie).queue_free()
	var cr := zsp.spawn_zombie_at(player.global_position + Vector3(0, 0.1, -5.0), false, Zombie.KIND_WALKER)
	await _frames(3)
	cr.severed = Zombie.PART_LEG_L | Zombie.PART_LEG_R
	await _frames(2)
	cr.alert_to(player)
	var hp_p: float = player.health
	var d_start: float = cr.global_position.distance_to(player.global_position)
	var bitten := false
	for _i in range(60 * 14):
		await physics_frame
		if player.health < hp_p:
			bitten = true
			break
	var d_end: float = cr.global_position.distance_to(player.global_position)
	check(d_end < d_start - 1.5 or bitten, "crawler drags itself toward the player (%.1f -> %.1f m)" % [d_start, d_end])
	check(bitten, "crawler reaches the player and damages them (%.0f -> %.0f)" % [hp_p, player.health])

	# ---- caps: gibs and decals stay bounded
	for i in range(10):
		var z := _spawn()
		await _frames(1)
		z.severed = Zombie.PART_ARM_L | Zombie.PART_ARM_R | Zombie.PART_LEG_L
	await _frames(2)
	check(Zombie.gib_count() <= Zombie.MAX_GIBS, "live gibs capped at %d (%d)" % [Zombie.MAX_GIBS, Zombie.gib_count()])
	check(Zombie._decals.size() <= Zombie.MAX_DECALS, "blood decals capped (%d)" % Zombie._decals.size())
	check(Zombie.Gore.spurt_count() <= Zombie.Gore.MAX_SPURTS, "stump spurts capped (%d)" % Zombie.Gore.spurt_count())

	# ---- replication: all new parts ride in `severed` + `downed`; a late joiner rebuilds them without gibs
	var synced := []
	for n in base.get_children():
		if n is MultiplayerSynchronizer and n.replication_config != null:
			for p in n.replication_config.get_properties():
				synced.append(str(p))
	check(synced.has(".:severed") and synced.has(".:downed"), "severed and downed are replicated")
	var late := _spawn()
	await _frames(2)
	var last_before = late.last_gib
	late._built = false   # the spawn packet sets `severed` before the body exists
	late.severed = Zombie.PART_FOREARM_L | Zombie.PART_SHIN_R
	late._built = true
	await process_frame
	await process_frame
	check(late._rig.triangles_left() < tri0 and late.last_gib == last_before and late._stump_info.size() == 2, "late joiner: parts cut and stumps built without new gibs")

	print("RESULT failures=", fails)
	quit(fails)


func _mesh_aabb(z: Zombie) -> AABB:
	var out := AABB()
	var first := true
	for n in z.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if not mi.visible or mi.mesh == null or mi.get_parent().name.begins_with("Stump"):
			continue
		if mi.skeleton != NodePath() or mi.skin != null:
			# skinned: sample the posed bones instead of the rest mesh
			for s in z._segments():
				var a := AABB(s[1], Vector3.ZERO).expand(s[2])
				out = a if first else out.merge(a)
				first = false
			continue
	return out

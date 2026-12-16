extends SceneTree
## Polyy.AI zombie models + zombie voices.
## Every spawned zombie uses a Polyy model (type -> model mapping, deterministic per seed),
## realistic height + matching capsule, its own clips play in idle / walk / chase / attack
## (never the arms-out rest pose), faces where it walks, feet on the ground, bone-based
## headshot / limb detection + mesh-cut dismemberment, and a spatial voice that plays.
## Run: godot --headless --path . --script res://tests/t_polyy_zombies.gd

var fails := 0
var passes := 0


func check(cond: bool, label: String) -> void:
	if cond:
		passes += 1
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label)


func info(s: String) -> void:
	print("INFO  ", s)


func _frames(n: int) -> void:
	for _i in range(n):
		await physics_frame


func _initialize() -> void:
	_run.call_deferred()


func _bw(z: Zombie, bone: String) -> Vector3:
	var b: int = z._skel.find_bone("mixamorig_" + bone)
	return z._skel.global_transform * z._skel.get_bone_global_pose(b).origin


## Arms hang (or reach) rather than sticking straight out sideways like the rest pose.
func _not_rest_pose(z: Zombie) -> bool:
	for side in ["Left", "Right"]:
		var sh := _bw(z, side + "Arm")
		var hand := _bw(z, side + "Hand")
		var d := hand - sh
		var lateral := absf(z.to_local(hand).x - z.to_local(sh).x)
		# rest pose: hand level with the shoulder and far out to the side
		if d.y > -0.12 and lateral > 0.45 * z._scale:
			return false
	return true


func _no_kenney(n: Node) -> bool:
	if n.scene_file_path.to_lower().contains("kenney"):
		return false
	for c in n.get_children():
		if not _no_kenney(c):
			return false
	return true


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
	var player = (load("res://scenes/player/player.tscn") as PackedScene).instantiate()
	player.name = "1"
	player.position = Vector3(0, 0.2, 0)
	root.add_child(player)
	await _frames(10)
	var sp := ZombieSpawner.new()
	root.add_child(sp)
	sp.enabled = false
	await _frames(3)

	# ---- 1. model per kind
	var zs: Array = []
	var by_kind := {}
	var i := 0
	for k in [Zombie.KIND_WALKER, Zombie.KIND_RUNNER, Zombie.KIND_BLOATER, Zombie.KIND_BRUTE]:
		var z: Zombie = sp.spawn_zombie_at(Vector3(-40 + i * 6, 0.1, -60), false, k)
		z.set_physics_process(false)
		by_kind[k] = z
		zs.append(z)
		i += 1
	var seeds_models := {}
	for s in range(20):
		var z: Zombie = sp.spawn_zombie_at(Vector3(-60 + s * 4, 0.1, -90), false, Zombie.KIND_WALKER)
		z.variant_seed = 1000 + s * 7919
		z.set_physics_process(false)
		zs.append(z)
	await _frames(4)
	var all_polyy := true
	var no_kenney := true
	for z in zs:
		var zz: Zombie = z
		if not zz._polyy or not zz._model_path.begins_with(Zombie.MODEL_DIR) or not zz._model_path.ends_with(zz.model_name() + ".glb"):
			all_polyy = false
		if not _no_kenney(zz):
			no_kenney = false
		seeds_models[zz.model_name()] = true
	check(all_polyy, "all %d spawned zombies use a Polyy model" % zs.size())
	check(no_kenney, "no Kenney scene anywhere under a zombie")
	check(not FileAccess.get_file_as_string("res://scripts/zombies/zombie.gd").contains("kenney/"), "zombie.gd no longer references Kenney models")
	check(Zombie.RUNNER_MODELS.has(by_kind[Zombie.KIND_RUNNER].model_name()), "runner uses a lean runner model (%s)" % by_kind[Zombie.KIND_RUNNER].model_name())
	check(by_kind[Zombie.KIND_BLOATER].model_name() == "zombie_bloater", "bloater uses zombie_bloater")
	check(by_kind[Zombie.KIND_BRUTE].model_name() == "zombie_brute", "brute uses zombie_brute")
	check(Zombie.WALKER_MODELS.has(by_kind[Zombie.KIND_WALKER].model_name()), "walker uses a walker model (%s)" % by_kind[Zombie.KIND_WALKER].model_name())
	check(seeds_models.size() >= 8, "20 walker seeds give a varied horde (%d different models)" % seeds_models.size())
	info("models seen: %s" % str(seeds_models.keys()))
	# determinism: a client builds the zombie from the replicated kind + seed
	var ref: Zombie = by_kind[Zombie.KIND_WALKER]
	var twin := (load("res://scenes/zombies/zombie.tscn") as PackedScene).instantiate() as Zombie
	twin.kind = ref.kind
	twin.variant_seed = ref.variant_seed
	twin.position = Vector3(-40, 0.1, -50)
	root.add_child(twin)
	twin.set_physics_process(false)
	await _frames(2)
	check(twin.model_name() == ref.model_name() and twin._model_path == ref._model_path and is_equal_approx(twin._height, ref._height), "same kind + seed -> same model and height on another peer (%s)" % twin.model_name())
	twin.variant_seed = ref.variant_seed + 1
	await _frames(2)
	check(twin._model_path.ends_with(twin.model_name() + ".glb") and twin._polyy, "late variant_seed change rebuilds the model to match (%s)" % twin.model_name())

	# ---- 2. height + capsule + feet + facing
	var heights_ok := true
	var caps_ok := true
	for z in zs:
		var zz: Zombie = z
		if zz._height < 1.6 - 0.001 or zz._height > 1.95 + 0.001:
			heights_ok = false
		var c := zz.get_node("Collision") as CollisionShape3D
		var cap := c.shape as CapsuleShape3D
		if absf(cap.height - zz._height) > 0.05 or absf(c.position.y - cap.height * 0.5) > 0.01 or cap.radius < 0.25 or cap.radius > 0.5:
			caps_ok = false
		var head_y := _bw(zz, "Head").y - zz.global_position.y
		if head_y < zz._height * 0.6 or head_y > zz._height * 0.95:
			heights_ok = false
	check(heights_ok, "every zombie 1.60-1.95 m tall, head bone at a human height")
	check(caps_ok, "collision capsule height/centre matches each model")
	var shortest: Zombie = null
	for z in zs:
		if (z as Zombie).model_name() == "zombie_overalls" or (z as Zombie).model_name() == "zombie_red_hoodie" or (z as Zombie).model_name() == "zombie_bathrobe":
			shortest = z
	if shortest != null:
		check(shortest._scale > 1.2 and shortest._height >= 1.6, "short model %s scaled up to %.2f m (x%.2f)" % [shortest.model_name(), shortest._height, shortest._scale])
	var w: Zombie = by_kind[Zombie.KIND_WALKER]
	var gy := w.global_position.y
	var foot := minf(_bw(w, "LeftToeBase").y, _bw(w, "RightToeBase").y) - gy
	check(foot > -0.05 and foot < 0.15, "feet on the ground (toe bones %.3f m above origin)" % foot)
	var fwd := -w.global_transform.basis.z
	var toe_dir := (_bw(w, "LeftToeBase") - _bw(w, "LeftFoot"))
	toe_dir.y = 0.0
	check(toe_dir.normalized().dot(fwd) > 0.5, "model faces the zombie's forward (-Z): toes point forward (dot %.2f)" % toe_dir.normalized().dot(fwd))

	# ---- 3. clips
	var all_idle := true
	for z in zs:
		var zz: Zombie = z
		if zz._anim_player == null or not zz._anim_player.is_playing() or zz._anim_player.current_animation != Zombie.CLIP_IDLE:
			all_idle = false
	check(all_idle, "idle zombies play 'Zombie Idle'")
	check(_not_rest_pose(w), "idle pose is not the arms-out rest pose")
	info("measured 1x walk speeds (m/s at native size) for %s: %s" % [w.model_name(), str(Zombie._model_info.get(w._model_path, {}))])
	check(float((Zombie._model_info[w._model_path]["speeds"] as Dictionary).get(Zombie.CLIP_SHAMBLE, 0.0)) > 0.1, "shamble ground speed measured from the feet")
	# walk: wander away
	w.set_physics_process(true)
	w._home = w.global_position
	w._set_state(Zombie.State.WANDER)
	w._wander_target = w.global_position + Vector3(0, 0, -30)
	w.anim_lod = false   # the check below reads the playback rate on an arbitrary frame
	await _frames(70)
	var walk_clip: String = w._anim_player.current_animation
	check(w._anim_player.is_playing() and walk_clip == Zombie.CLIP_SHAMBLE, "walking zombie plays 'Zombie Shamble' (%s, speed x%.2f at %.2f m/s)" % [walk_clip, w._anim_player.speed_scale, w._anim_speed])
	var expect := w._anim_speed / w._clip_speed(Zombie.CLIP_SHAMBLE)
	var played: float = w._anim_player.speed_scale * w._stride
	check(absf(played - clampf(expect, 0.6, Zombie.ANIM_CAP_WALKER * Zombie.STRIDE_MAX)) < 0.2, "shamble playback x stride follows ground speed (x%.2f * stride %.2f, feet-planted rate x%.2f)" % [w._anim_player.speed_scale, w._stride, expect])
	check(_not_rest_pose(w), "walking pose is not the rest pose")
	var vel := w.velocity
	vel.y = 0.0
	check(vel.length() < 0.1 or vel.normalized().dot(-w.global_transform.basis.z) > 0.8, "walker faces the way it walks (dot %.2f)" % (vel.normalized().dot(-w.global_transform.basis.z) if vel.length() > 0.1 else 1.0))
	# chase -> reach
	w.alert_to(player)
	await _frames(40)
	check(w._anim_player.current_animation == Zombie.CLIP_REACH, "chasing walker plays 'Zombie Reach' (%s)" % w._anim_player.current_animation)
	var to_p: Vector3 = player.global_position - w.global_position
	to_p.y = 0.0
	check(to_p.normalized().dot(-w.global_transform.basis.z) > 0.7, "chasing zombie faces the player (dot %.2f)" % to_p.normalized().dot(-w.global_transform.basis.z))
	w.set_physics_process(false)
	# chasing runner: the reach (longest stride), sped up
	var r: Zombie = by_kind[Zombie.KIND_RUNNER]
	r.set_physics_process(true)
	r.alert_to(player)
	await _frames(50)
	check(r._anim_player.current_animation == Zombie.CLIP_REACH and r._anim_player.speed_scale > 1.5, "chasing runner plays a sped-up 'Zombie Reach' (%s x%.2f)" % [r._anim_player.current_animation, r._anim_player.speed_scale])
	r.set_physics_process(false)
	# leg loss -> drag
	var zl: Zombie = sp.spawn_zombie_at(Vector3(20, 0.1, -40), false, Zombie.KIND_WALKER)
	zl.rotation.y = 0.0
	await _frames(3)
	zl._take_damage(45.0, false, 0, zl.global_position + Vector3(-0.1, 0.3, 0), Vector3(0, 0, -1))
	check((zl.severed & (Zombie.PART_LEG_L | Zombie.PART_SHIN_L)) != 0, "shin shot severs the left leg at the knee or hip (severed=%d)" % zl.severed)
	zl._home = zl.global_position
	zl._stagger = 0.0
	zl._set_state(Zombie.State.WANDER)
	zl._wander_target = zl.global_position + Vector3(0, 0, -30)
	await _frames(70)
	check(zl._anim_player.current_animation == Zombie.CLIP_DRAG, "one-legged zombie plays 'Zombie Drag' (%s)" % zl._anim_player.current_animation)
	zl.set_physics_process(false)
	# attack synced to the wind-up
	var za: Zombie = sp.spawn_zombie_at(Vector3(30, 0.1, -40), false, Zombie.KIND_WALKER)
	za.set_physics_process(false)
	await _frames(3)
	za.winding = true
	await process_frame
	await process_frame
	check(za._anim_player.current_animation == Zombie.CLIP_ATTACK, "wind-up starts 'Zombie Attack' (%s)" % za._anim_player.current_animation)
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < int(za.wind_up_time * 1000.0) - 30:
		await process_frame
	var pos_at_hit: float = za._anim_player.current_animation_position
	za.winding = false
	check(absf(pos_at_hit - Zombie.ATTACK_HIT_T) < 0.2, "swipe reaches full extension when the wind-up ends (clip at %.2f s, hit at %.2f s)" % [pos_at_hit, Zombie.ATTACK_HIT_T])
	check(_not_rest_pose(za), "attack pose is not the rest pose")
	await _frames(70)
	check(za._anim_player.is_playing() and za._anim_player.current_animation != Zombie.CLIP_ATTACK, "after the swipe the zombie returns to a looping clip (%s)" % za._anim_player.current_animation)

	# ---- 4. headshots, limbs, dismemberment
	var zh: Zombie = sp.spawn_zombie_at(Vector3(40, 0.1, -40), false, Zombie.KIND_WALKER)
	zh.rotation.y = 0.0
	zh.set_physics_process(false)
	await _frames(3)
	var hg := zh.global_position
	var top := zh._height
	check(zh.is_head_hit(hg + Vector3(0, top - 0.06, 0)) and zh.is_head_hit(hg + Vector3(0, zh._head_y() + 0.05, 0.12)), "is_head_hit: crown and back of head count (head line %.2f m of %.2f m)" % [zh._head_y(), top])
	check(not zh.is_head_hit(hg + Vector3(0, top * 0.7, 0)) and not zh.is_head_hit(hg + Vector3(0, 1.0, 0)), "is_head_hit: chest and belly do not")
	check(zh._part_at(hg + Vector3(0.0, top * 0.55, 0.3), false, Vector3(0, 0, -1)) == 0, "torso shot -> torso")
	var shin_part: int = zh._part_at(hg + Vector3(-0.1, 0.35, 0.3), false, Vector3(0, 0, -1))
	check(shin_part == Zombie.PART_SHIN_L or shin_part == Zombie.PART_LEG_L, "left shin shot -> left lower leg (%d)" % shin_part)
	check(zh._part_at(hg + Vector3(0.45, top * 0.6, 0.0), false, Vector3(-1, 0, 0)) != Zombie.PART_ARM_L, "shot from the right never takes the left arm first")
	var hp0 := zh.health
	var head_pos := hg + Vector3(0, top - 0.08, 0.2)
	zh._take_damage(150.0, zh.is_head_hit(head_pos), 0, head_pos, Vector3(0, 0, -1))
	check(zh.state_id == Zombie.State.DEAD and (zh.severed & Zombie.PART_HEAD) != 0, "killing headshot decapitates (hp %.0f -> %.0f)" % [hp0, zh.health])
	var full_idx: int = (zh._base_mesh as ArrayMesh).surface_get_array_index_len(0)
	var cut_idx: int = (zh._mesh_inst.mesh as ArrayMesh).surface_get_array_index_len(0) if zh._mesh_inst.visible else 0
	var gib: RigidBody3D = zh.last_gib
	var gib_mi: MeshInstance3D = null
	if is_instance_valid(gib):
		for c in gib.get_children():
			if c is MeshInstance3D:
				gib_mi = c
	# the gib is the model's own head (its triangles, rebuilt as a plain mesh: one vertex per corner)
	var gib_v: int = (gib_mi.mesh as ArrayMesh).surface_get_array_len(0) if gib_mi != null and gib_mi.mesh is ArrayMesh else 0
	# a 150-damage headshot is past Zombie.HEAD_BURST: the head bursts into pieces of its own mesh (last_gib is one)
	check(gib_mi != null and not (gib_mi.mesh is PrimitiveMesh) and gib_v > 30, "head gib is a piece of the model's own head mesh (%d vertices)" % gib_v)
	check(cut_idx < full_idx - gib_v, "body mesh loses the head's triangles (%d -> %d indices, one fragment %d)" % [full_idx, cut_idx, gib_v])
	check(zh._stump_info.size() == 1 and int(zh._stump_info[0][0]) == zh._rig.b("Head"), "neck stump rides the head bone")
	var zr: Zombie = sp.spawn_zombie_at(Vector3(50, 0.1, -40), false, Zombie.KIND_WALKER)
	zr.rotation.y = 0.0
	zr.set_physics_process(false)
	await _frames(3)
	zr._take_damage(70.0, false, 0, zr.global_position + Vector3(0.4, 1.0, 0), Vector3(0, 0, -1))   # one heavy hit (a single pistol round needs several, see t_dismember)
	check((zr.severed & (Zombie.PART_ARM_R | Zombie.PART_FOREARM_R)) != 0 and (zr.severed & (Zombie.PART_ARM_L | Zombie.PART_FOREARM_L | Zombie.PART_HEAD)) == 0 and zr.state_id != Zombie.State.DEAD, "arm shot severs the right arm only (severed=%d)" % zr.severed)
	# the real gun path: bullet ray hits the capsule high up -> is_head_hit decides
	var cam_from := zr.global_position + Vector3(0, zr._height - 0.1, 5)
	var q := PhysicsRayQueryParameters3D.create(cam_from, cam_from + Vector3(0, 0, -10), 4)
	var hit := zr.get_world_3d().direct_space_state.intersect_ray(q)
	check(not hit.is_empty() and hit["collider"] == zr and zr.is_head_hit(hit["position"]), "ray at head height hits the capsule and counts as a headshot")
	var q2 := PhysicsRayQueryParameters3D.create(cam_from + Vector3(0, -0.6, 0), cam_from + Vector3(0, -0.6, -10), 4)
	var hit2 := zr.get_world_3d().direct_space_state.intersect_ray(q2)
	check(not hit2.is_empty() and hit2["collider"] == zr and not zr.is_head_hit(hit2["position"]), "ray at chest height hits the body, not the head")

	# ---- 5. voice
	w.global_position = Vector3(3, 0.1, -6)    # within earshot of the player's camera
	r.global_position = Vector3(-3, 0.1, -6)
	await _frames(2)
	var v: AudioStreamPlayer3D = w.get_node_or_null("Voice")
	check(v != null and v is AudioStreamPlayer3D, "zombie has an AudioStreamPlayer3D voice")
	if v != null:
		check(v.max_distance >= 20.0 and v.max_distance <= 35.0 and v.attenuation_model != AudioStreamPlayer3D.ATTENUATION_DISABLED, "voice is spatial, audible to ~%.0f m" % v.max_distance)
		v.stop()
		Zombie._voices.clear()
		var ok := w.play_voice(Zombie.VOICE_GROAN)
		check(ok and v.playing and v.stream != null, "groan plays (%s, pitch %.2f)" % [v.stream.resource_path if v.stream else "none", v.pitch_scale])
		check(v.pitch_scale >= 0.74 and v.pitch_scale <= 1.25, "groan pitch randomised (%.2f)" % v.pitch_scale)
		check(w._groan_t > 0.0 and w._groan_t <= Zombie.GROAN_MAX, "next idle groan scheduled (%.1f s)" % w._groan_t)
	var rv: AudioStreamPlayer3D = r.get_node_or_null("Voice")
	if rv != null:
		rv.stop()
		r.play_voice(Zombie.VOICE_AGGRO)
		check(rv.playing and rv.stream != null and rv.stream.resource_path.ends_with("fastzombie1.ogg"), "runner uses fastzombie1.ogg")
	# aggro from replicated state change
	var zg: Zombie = sp.spawn_zombie_at(Vector3(4, 0.1, -12), false, Zombie.KIND_WALKER)
	zg.set_physics_process(false)
	await _frames(3)
	var gv: AudioStreamPlayer3D = zg.get_node("Voice")
	gv.stop()
	Zombie._voices.clear()
	zg.state_id = Zombie.State.CHASE   # what the synchronizer does on a client
	check(gv.playing and gv.stream.resource_path in Zombie.SND_GROANS, "spotting a player (state -> CHASE) plays the aggro shout")
	gv.stop()
	zg.state_id = Zombie.State.IDLE
	zg.state_id = Zombie.State.CHASE
	check(not gv.playing, "aggro shout has a cooldown (no spam on flip-flop)")
	zg.winding = true
	await process_frame
	await process_frame
	check(gv.playing and gv.stream.resource_path in Zombie.SND_GROANS and gv.volume_db == Zombie.VOICE_DB_ATTACK, "wind-up (replicated) plays the attack sound")
	# voice cap
	for zz in zs:
		var vv: AudioStreamPlayer3D = (zz as Zombie).get_node_or_null("Voice")
		if vv:
			vv.stop()
	Zombie._voices.clear()
	var horde: Array = []
	for n in range(12):
		var hz: Zombie = sp.spawn_zombie_at(Vector3(-6 + n, 0.1, -8), false, Zombie.KIND_WALKER)
		hz.set_physics_process(false)
		horde.append(hz)
	await _frames(2)
	for hz in horde:
		(hz as Zombie)._voice.stop()
	Zombie._voices.clear()
	for hz in horde:
		(hz as Zombie).play_voice(Zombie.VOICE_GROAN)
	var speaking := 0
	for hz in horde:
		if (hz as Zombie)._voice.playing:
			speaking += 1
	check(speaking == Zombie.MAX_VOICES, "voice cap: 12 groaning zombies -> %d voices (cap %d)" % [speaking, Zombie.MAX_VOICES])
	var loud: bool = (horde[0] as Zombie).play_voice(Zombie.VOICE_AGGRO)
	check(loud, "an aggro shout still gets through at the cap (steals a groan)")

	print("RESULT passes=%d failures=%d" % [passes, fails])
	quit(1 if fails > 0 else 0)

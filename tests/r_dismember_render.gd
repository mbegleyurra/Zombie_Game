extends SceneTree
## Renders the dismemberment sequence with the player's gun in view, using REAL shots fired through
## the weapon controller (bullets, hitboxes, request_hit) plus side-camera close-ups:
##   A arm blown off by buckshot at 5 m (gib flying, stump spurting)
##   B decapitation by a hunting rifle (head flying, neck fountain, headless stagger)
##   C one-legged hopper chasing        D legless crawler dragging itself on its arms
##   E armless biter lunging            F no arms no legs, squirming
## Needs a real renderer: xvfb-run -a -s '-screen 0 1280x720x24' godot --path . --script res://tests/r_dismember_render.gd -- /abs/out_dir

var out_dir := "/tmp/dismember_render"
var p
var w: WeaponController
var main: Node
var cam: Camera3D
var sp


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out_dir = args[0]
	DirAccess.make_dir_recursive_absolute(out_dir)
	_run.call_deferred()


func _save(name: String) -> void:
	await RenderingServer.frame_post_draw
	var img := root.get_viewport().get_texture().get_image()
	img.save_png("%s/%s.png" % [out_dir, name])
	print("SAVED %s/%s.png" % [out_dir, name])


func _calibrate() -> void:
	Engine.time_scale = 1.0
	var t0 := Time.get_ticks_usec()
	for _i in 10:
		await RenderingServer.frame_post_draw
	var frame := float(Time.get_ticks_usec() - t0) / 10.0 / 1e6
	Engine.time_scale = clampf((1.0 / 45.0) / maxf(frame, 0.001), 0.02, 1.0)
	print("frame %.3f s -> time_scale %.3f" % [frame, Engine.time_scale])


func _frames(n: int) -> void:
	for _i in n:
		await process_frame


func _ground(pos: Vector3) -> Vector3:
	pos.y = main.world.get_height(pos.x, pos.z) + 0.05
	return pos


## Turns the player so the camera centre looks at `target`.
func _aim(target: Vector3) -> void:
	for _i in 3:
		var d: Vector3 = target - p.camera.global_position
		p.rotation.y = atan2(-d.x, -d.z)
		var flat := Vector2(d.x, d.z).length()
		p.look_pitch = rad_to_deg(atan2(d.y, flat))
		p.head.rotation_degrees.x = p.look_pitch
		await process_frame


func _equip(id: String) -> void:
	p.give_weapon(id)
	w.equip(w._find_slot(id))
	await _frames(30)
	var wd := w.weapon_data()
	if wd != null:
		wd.move_spread_deg = 0.0


func _fire() -> void:
	var wd := w.weapon_data()
	w._cooldown = 0.0
	w.state = WeaponController.State.READY
	w._try_fire(wd)


func _player_view() -> void:
	p.camera.current = true


func _side_view(from: Vector3, look: Vector3) -> void:
	var g: float = main.world.get_height(from.x, from.z)
	from.y = maxf(from.y, g + 0.5)
	cam.global_position = from
	cam.look_at(look, Vector3.UP)
	cam.current = true


func _zombie(pos: Vector3, kind: int = Zombie.KIND_WALKER) -> Zombie:
	var z: Zombie = sp.spawn_zombie_at(_ground(pos), false, kind)
	var to: Vector3 = p.global_position - z.global_position
	z.rotation.y = atan2(-to.x, -to.z)   # face the player
	z.max_health = 400.0
	z.health = 400.0
	return z


func _seg_mid(z: Zombie, part: int) -> Vector3:
	for s in z._segments():
		if int(s[0]) == part:
			return ((s[1] as Vector3) + (s[2] as Vector3)) * 0.5
	return z.global_position + Vector3.UP


func _run() -> void:
	await physics_frame
	var net: Node = root.get_node_or_null("Net")
	net.host_solo(31337)
	main = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	current_scene = main
	for _i in 60:
		await physics_frame
	p = net.players.get(1)
	sp = get_first_node_in_group("spawner")
	sp.enabled = false
	sp.kill_all()
	w = p.weapons
	p.health = 100000.0
	cam = Camera3D.new()
	cam.fov = 55
	main.add_child(cam)
	var fwd: Vector3 = -p.global_transform.basis.z
	fwd.y = 0.0
	fwd = fwd.normalized()
	var right := fwd.cross(Vector3.UP)
	var base: Vector3 = p.global_position

	# ---------------- A: buckshot at 4.5 m takes the right arm off
	await _equip("shotgun")
	var za := _zombie(base + fwd * 4.5)
	za.set_physics_process(false)
	await _frames(20)
	var arm_seg := []
	for s in za._segments():
		if int(s[0]) == Zombie.PART_ARM_R:
			arm_seg = [s[1], s[2]]
	await _aim((arm_seg[0] as Vector3).lerp(arm_seg[1], 0.8))
	await _calibrate()
	await _save("A0_before_shotgun")
	_fire()
	for f in [1, 3, 6]:
		await _frames(f if f == 1 else 2)
		await _save("A%d_arm_blown_off" % f)
	var side_a: Vector3 = za.global_position + right * 2.2 + fwd * 0.4 + Vector3.UP * 1.2
	_side_view(side_a, za.global_position + Vector3.UP * 0.9 + right * 0.4)
	for f in [8, 11]:
		await _frames(2)
		await _save("A%d_arm_flying_side" % f)
	print("A severed=%d gib=%s" % [za.severed, str(is_instance_valid(za.last_gib))])
	Engine.time_scale = 1.0
	await _frames(12)
	# the zombie faces the player: its right side is the player's left
	_side_view(za.global_position - right * 1.3 - fwd * 0.9 + Vector3.UP * 1.25, za.global_position + Vector3.UP * 0.95)
	await _save("A9_closeup_stump")
	if is_instance_valid(za.last_gib):
		var g: Vector3 = za.last_gib.global_position
		_side_view(g + Vector3(0.8, 0.6, 0.8), g)
		await _save("A9_closeup_arm_gib")
	_player_view()
	za.queue_free()

	# ---------------- B: decapitation with the hunting rifle
	await _equip("hunting")
	var zb := _zombie(base + fwd * 5.0)
	zb.set_physics_process(false)
	await _frames(20)
	await _aim(zb._rig.head_world())
	await _calibrate()
	await _save("B0_before_rifle")
	_fire()
	for f in [1, 3, 6]:
		await _frames(f if f == 1 else 3)
		await _save("B%02d_decapitation" % f)
	_side_view(zb.global_position + right * 2.4 + Vector3.UP * 1.3, zb.global_position + Vector3.UP * 1.1)
	for f in [9, 14, 20]:
		await _frames(4)
		await _save("B%02d_decapitation_side" % f)
	print("B severed=%d state=%d" % [zb.severed, zb.state_id])
	Engine.time_scale = 1.0
	_side_view(zb.global_position + right * 2.2 + Vector3.UP * 1.4, zb.global_position + Vector3.UP * 0.8)
	await _save("B9_closeup_neck")
	_player_view()

	# ---------------- C: one-legged hopper (rifle takes the left shin, then it comes on)
	var zc := _zombie(base + fwd * 6.0 + right * 0.6)
	zc.set_physics_process(false)
	await _frames(20)
	await _aim(_seg_mid(zc, Zombie.PART_LEG_L) + Vector3.UP * 0.05)
	_fire()
	await _frames(4)
	_side_view(zc.global_position + right * 2.5 + Vector3.UP * 1.0, zc.global_position + Vector3.UP * 0.5)
	await _save("C0_shin_shot_knocked_down")
	print("C severed=%d gait=%d downed=%s" % [zc.severed, zc._gait, str(zc.downed)])
	_player_view()
	zc.set_physics_process(true)
	Engine.time_scale = 1.0
	await _frames(30)   # gets back up
	zc.alert_to(p)
	await _calibrate()
	for i in 4:
		await _frames(8)
		await _save("C%d_hopper_player_view" % i)
	for i in 4:
		await _frames(6)
		_side_view(zc.global_position + right * 2.6 + Vector3.UP * 1.1, zc.global_position + Vector3.UP * 0.8)
		await _save("C%d_hopper_side" % i)
	Engine.time_scale = 1.0
	_player_view()
	zc.queue_free()

	# ---------------- D: legless crawler (both legs shot off), dragging itself at the player
	var zd := _zombie(base + fwd * 7.0 - right * 0.5)
	zd.set_physics_process(false)
	await _frames(20)
	await _aim(_seg_mid(zd, Zombie.PART_LEG_L))
	_fire()
	await _frames(40)   # knocked down by the leg loss: wait until it is back up on the other leg
	zd.downed = false
	await _frames(15)
	await _aim(_seg_mid(zd, Zombie.PART_LEG_R) + Vector3.UP * 0.05)
	_fire()
	await _frames(25)
	if zd._legs_lost() < 2:
		zd.severed |= Zombie.PART_LEG_L | Zombie.PART_LEG_R
	print("D severed=%d gait=%d" % [zd.severed, zd._gait])
	zd.global_position = _ground(base + fwd * 3.5 - right * 0.3)   # bring it close for the player's view
	zd.set_physics_process(true)
	zd.alert_to(p)
	await _frames(10)
	await _calibrate()
	for i in 3:
		await _frames(10)
		await _aim(zd.global_position + Vector3.UP * 0.3)
		await _save("D%d_crawler_player_view" % i)
	for i in 3:
		await _frames(8)
		_side_view(zd.global_position + right * 2.6 + Vector3.UP * 0.9, zd.global_position + Vector3.UP * 0.25)
		await _save("D%d_crawler_side" % i)
	Engine.time_scale = 1.0
	_player_view()
	zd.queue_free()

	# ---------------- E: armless biter
	var ze := _zombie(base + fwd * 4.0 + right * 0.3)
	ze.severed = Zombie.PART_ARM_L | Zombie.PART_FOREARM_R
	await _frames(10)
	ze.alert_to(p)
	await _calibrate()
	for i in 6:
		await _frames(6)
		await _aim(ze.global_position + Vector3.UP * 1.1)
		await _save("E%d_armless_biter" % i)
	_side_view(ze.global_position + right * 2.4 + Vector3.UP * 1.3, ze.global_position + Vector3.UP * 1.0)
	for i in 4:
		await _frames(5)
		await _save("E%d_armless_biter_side" % i)
	Engine.time_scale = 1.0
	_player_view()
	ze.queue_free()

	# ---------------- F: no arms, no legs
	var zf := _zombie(base + fwd * 3.0)
	zf.severed = Zombie.PART_ARM_L | Zombie.PART_ARM_R | Zombie.PART_LEG_L | Zombie.PART_SHIN_R
	await _frames(10)
	zf.alert_to(p)
	await _calibrate()
	for i in 3:
		await _frames(10)
		_side_view(zf.global_position + right * 2.0 + Vector3.UP * 0.9, zf.global_position + Vector3.UP * 0.2)
		await _save("F%d_squirm_side" % i)
	Engine.time_scale = 1.0
	quit(0)

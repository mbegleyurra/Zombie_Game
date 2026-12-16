extends SceneTree
## Close-up renders of the Deep Rock style wounds and the blood: hits go through Zombie._hit_fx (the visual path every
## peer runs) with fixed positions, so the pictures are repeatable.
##   W0 before            W1 rifle hits, front (entry holes, meat, ribs, staining)
##   W2 rifle hits, back (exit wounds)     W3 wall spray behind the zombie
##   W4 face shot (skull, teeth, eyes)     W5 face shot, heavy        W6 shotgun blast to the chest
##   W7 head burst sequence                W8 corpse pool spreading
## Needs a real renderer: xvfb-run -a -s '-screen 0 1280x720x24' godot --path . --script res://tests/r_wounds.gd -- /abs/out_dir

var out_dir := "/tmp/wounds_render"
var p
var main: Node
var cam: Camera3D
var sp
var fwd := Vector3.FORWARD
var right := Vector3.RIGHT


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


func _frames(n: int) -> void:
	for _i in n:
		await process_frame


func _ground(pos: Vector3) -> Vector3:
	pos.y = main.world.get_height(pos.x, pos.z) + 0.05
	return pos


## Close-ups without the HUD: every canvas layer off (and kept off: their scripts would show them again).
func _hide_ui() -> void:
	for c in root.find_children("*", "CanvasLayer", true, false):
		(c as CanvasLayer).visible = false
		(c as CanvasLayer).process_mode = Node.PROCESS_MODE_DISABLED


func _shot(name: String, from: Vector3, look: Vector3) -> void:
	_hide_ui()
	cam.global_position = from
	cam.look_at(look, Vector3.UP)
	cam.current = true
	await _frames(2)
	await _save(name)


func _zombie(pos: Vector3, kind: int = Zombie.KIND_WALKER) -> Zombie:
	var z: Zombie = sp.spawn_zombie_at(_ground(pos), false, kind)
	z.rotation.y = atan2(fwd.x, fwd.z)   # face back towards the shooter (-fwd)
	z.max_health = 400.0
	z.health = 400.0
	return z


func _bone(z: Zombie, n: String) -> Vector3:
	return z._rig.joint(z._rig.b(n))


## A shot from the player's side at `target` (a point inside the body): enters along +fwd.
func _hit(z: Zombie, target: Vector3, amount: float, head: bool = false) -> void:
	z._hit_fx(target - fwd * 0.35, fwd, amount, head)


func _run() -> void:
	await physics_frame
	var net: Node = root.get_node_or_null("Net")
	net.host_solo(31341)
	main = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	current_scene = main
	for _i in 60:
		await physics_frame
	p = net.players.get(1)
	sp = get_first_node_in_group("spawner")
	sp.enabled = false
	sp.kill_all()
	p.health = 100000.0
	p.weapons.visible = false   # side cameras must not see the player's first-person arms
	var hud := get_first_node_in_group("hud")
	if hud != null and hud is CanvasItem:
		(hud as CanvasItem).visible = false
	_hide_ui()
	var dn = get_first_node_in_group("daynight")
	if dn != null and "time_hours" in dn:
		dn.set("time_hours", 13.0)
	cam = Camera3D.new()
	cam.fov = 50
	cam.near = 0.02
	main.add_child(cam)
	fwd = -p.global_transform.basis.z
	fwd.y = 0.0
	fwd = fwd.normalized()
	right = fwd.cross(Vector3.UP)
	var base: Vector3 = p.global_position + fwd * 6.0

	# ---------------- rifle hits: front, back, wall spray
	var z1 := _zombie(base)
	z1.set_physics_process(false)
	# a wall 1.6 m behind it for the spray
	var wall := StaticBody3D.new()
	wall.collision_layer = 1
	var cs := CollisionShape3D.new()
	var bx := BoxShape3D.new()
	bx.size = Vector3(4.0, 3.0, 0.2)
	cs.shape = bx
	wall.add_child(cs)
	var wm := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = bx.size
	wm.mesh = bm
	var wmat := StandardMaterial3D.new()
	wmat.albedo_color = Color(0.78, 0.76, 0.7)
	wm.material_override = wmat
	wall.add_child(wm)
	main.add_child(wall)
	wall.global_position = _ground(base + fwd * 1.6) + Vector3.UP * 1.4
	wall.look_at(wall.global_position + fwd, Vector3.UP)
	await _frames(20)
	var chest := _bone(z1, "Spine2") if z1._rig.b("Spine2") >= 0 else _bone(z1, "Spine1")
	var c_mid := chest + Vector3.UP * 0.0
	await _shot("W0_before", c_mid - fwd * 1.3 + Vector3.UP * 0.1, c_mid)
	_hit(z1, chest + right * 0.06, 34.0)
	_hit(z1, _bone(z1, "Spine") + right * -0.05, 34.0)
	_hit(z1, chest + right * -0.1 + Vector3.UP * 0.08, 34.0)
	_hit(z1, _bone(z1, "LeftArm").lerp(_bone(z1, "LeftForeArm"), 0.5), 34.0)
	await _frames(4)
	await _shot("W1_rifle_front", c_mid - fwd * 1.1 + Vector3.UP * 0.05 + right * 0.15, c_mid)
	await _shot("W1b_rifle_front_close", c_mid - fwd * 0.6 + right * 0.1, c_mid)
	await _shot("W2_rifle_back", c_mid + fwd * 0.9 + Vector3.UP * 0.1 - right * 0.2, c_mid)
	await _shot("W3_wall_spray", base - fwd * 1.2 + right * 2.2 + Vector3.UP * 1.4, base + fwd * 1.4 + Vector3.UP * 1.1)
	print("INFO z1 wounds=%d" % z1.wound_count)

	# ---------------- face shots
	var z2 := _zombie(base + right * 2.5 - fwd * 2.0)
	z2.set_physics_process(false)
	var z3 := _zombie(base + right * 4.5 - fwd * 2.0, Zombie.KIND_WALKER)
	z3.set_physics_process(false)
	await _frames(20)
	var h2 := z2._rig.head_world()
	var h3 := z3._rig.head_world()
	await _shot("W4a_face_before", h2 - fwd * 0.75 + Vector3.UP * 0.05, h2)
	_hit(z2, h2 + right * 0.02, 40.0, true)
	await _frames(4)
	await _shot("W4_face_shot", h2 - fwd * 0.75 + Vector3.UP * 0.05 + right * 0.15, h2)
	await _shot("W4b_face_shot_side", h2 - fwd * 0.4 + right * 0.6, h2)
	_hit(z3, h3, 75.0, true)
	await _frames(4)
	await _shot("W5_face_heavy", h3 - fwd * 0.75 + Vector3.UP * 0.05 - right * 0.1, h3)

	# ---------------- shotgun blast to the chest
	var z4 := _zombie(base + right * -2.5 - fwd * 2.0)
	z4.set_physics_process(false)
	await _frames(20)
	var c4 := _bone(z4, "Spine1")
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	for i in 8:
		_hit(z4, c4 + right * rng.randf_range(-0.13, 0.13) + Vector3.UP * rng.randf_range(-0.12, 0.16), 13.0)
	await _frames(4)
	await _shot("W6_shotgun_chest", c4 - fwd * 1.0 + Vector3.UP * 0.1 + right * 0.2, c4)
	await _frames(90)
	await _shot("W6b_shotgun_later_side", c4 - fwd * 0.6 + right * 1.0 + Vector3.UP * 0.4, c4 + Vector3.UP * 0.2)

	# ---------------- head burst (real damage path)
	var z5 := _zombie(base + right * -4.8 - fwd * 2.0)
	await _frames(20)
	var h5 := z5._rig.head_world()
	var side_from := h5 - fwd * 1.6 + right * 2.2 + Vector3.UP * 0.1
	z5._take_damage(150.0, true, 0, h5 - fwd * 0.2, fwd)
	for i in 6:
		await _frames(3)
		await _shot("W7_head_burst_%d" % i, side_from, h5 + fwd * 0.4)
	# corpse pool
	await _shot("W9_floor_overhead", base - fwd * 2.5 + Vector3.UP * 3.2, base - fwd * 1.0)
	for i in 3:
		await _frames(40)
		if not is_instance_valid(z5):
			break
		await _shot("W8_corpse_pool_%d" % i, z5.global_position - fwd * 2.2 + right * 1.2 + Vector3.UP * 1.6, z5.global_position)
	quit(0)

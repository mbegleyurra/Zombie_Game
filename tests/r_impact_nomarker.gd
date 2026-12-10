extends SceneTree
## What the player SEES when a bullet lands (owner: "I see a black circle with a white outline (miss) or a red outline
## (zombie hit) whenever I shoot. Get rid of that."). Real game (Net.host_solo + main.tscn, real HUD), on a platform
## high above the map at noon: an AK round (spread off) into a wall at 5 and 30 m, and into a zombie's chest at 5 and
## 30 m (a wall behind it). Each case saves the frame right after the impact (dust / chips / sparks or blood spray)
## and ~2 s later (hole only on the wall, nothing on the zombie), plus a 3x zoom of the screen centre.
## Checks: no fixed-size (screen-space) material anywhere under ImpactFx, a zombie hit leaves no hole/marker in the
## world, a wall hit leaves exactly one world-sized hole of ImpactFx.HOLE_SIZE.
##   xvfb-run -a -s '-screen 0 1280x720x24' godot --path . --script res://tests/r_impact_nomarker.gd -- /abs/out_dir

const ImpactFx := preload("res://scripts/weapons/impact_fx.gd")

var out_dir := "/tmp/impact_nomarker"
var fails := 0


func check(cond: bool, label: String) -> void:
	print(("PASS  " if cond else "FAIL  ") + label)
	if not cond:
		fails += 1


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
	var c := img.get_size() / 2
	var crop := img.get_region(Rect2i(c - Vector2i(100, 70), Vector2i(200, 140)))
	crop.resize(600, 420, Image.INTERPOLATE_NEAREST)
	crop.save_png("%s/%s_zoom.png" % [out_dir, name])
	print("SAVED %s/%s.png" % [out_dir, name])


func _box(main: Node, size: Vector3, pos: Vector3, color: Color) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.collision_layer = 1
	var cs := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	cs.shape = shape
	body.add_child(cs)
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 1.0
	mi.material_override = mat
	body.add_child(mi)
	main.add_child(body)
	body.global_position = pos
	return body


## Every material under the ImpactFx manager: none may be fixed_size (screen-space marker).
func _fixed_size_count(main: Node) -> int:
	var m := main.get_node_or_null("ImpactFx")
	if m == null:
		return 0
	var n := 0
	var stack: Array = [m]
	while not stack.is_empty():
		var x: Node = stack.pop_back()
		stack.append_array(x.get_children())
		if x is GeometryInstance3D:
			var mat = (x as GeometryInstance3D).material_override
			if mat is BaseMaterial3D and (mat as BaseMaterial3D).fixed_size:
				n += 1
	return n


## Live bullet holes (tracked by the ImpactFx manager; they are parented to the struck body).
func _holes(main: Node) -> Array:
	var out: Array = []
	var m := main.get_node_or_null("ImpactFx")
	if m != null:
		for c in m.get("_holes"):
			if is_instance_valid(c) and c.has_meta("bullet_hole") and not c.is_queued_for_deletion():
				out.append(c)
	return out


func _run() -> void:
	await physics_frame
	var net: Node = root.get_node_or_null("Net")
	net.host_solo(31341)
	var main: Node = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	current_scene = main
	for _i in 60:
		await physics_frame
	var dn = main.world.day_night if main.get("world") != null else null
	if dn != null:
		dn.set_time(12.5)
		dn.paused = true
	var p = net.players.get(1)
	var sp = get_first_node_in_group("spawner")
	if sp != null:
		sp.enabled = false
		sp.kill_all()
	var w: WeaponController = p.weapons
	Bullet.log_impacts = true
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	var base: Vector3 = p.global_position + Vector3(0, 60, 0)
	_box(main, Vector3(8, 1, 70), base + Vector3(0, -0.5, -30), Color(0.4, 0.4, 0.42))
	p.global_position = base + Vector3(0, 0.1, 0)
	p.velocity = Vector3.ZERO
	p.rotation.y = 0.0
	w.equip(w._find_slot("ak"))
	for _i in 40:
		await physics_frame
	for target in ["wall", "zombie"]:
		for dist in [5.0, 30.0]:
			var tag: String = "%s_%dm" % [target, int(dist)]
			var wd := w.weapon_data()
			wd.spread_deg = 0.0
			wd.move_spread_deg = 0.0
			p.rotation.y = 0.0
			p.global_position = base + Vector3(0, 0.1, 0)
			w._recoil_target = Vector2.ZERO
			w._recoil_cur = Vector2.ZERO
			var eye: Vector3 = p.camera.global_position
			var wall_d: float = dist if target == "wall" else dist + 4.0
			var wall := _box(main, Vector3(14, 8, 0.3), Vector3(eye.x, base.y + 3.0, eye.z - wall_d - 0.15), Color(0.62, 0.6, 0.55))
			var z: Node3D = null
			var pitch := 0.0
			if target == "zombie":
				z = (load("res://scenes/zombies/zombie.tscn") as PackedScene).instantiate()
				main.add_child(z)
				z.global_position = Vector3(eye.x, base.y + 0.05, eye.z - dist)
				z.rotation.y = 0.0
				z.set_physics_process(false)   # stand still facing us
				# aim at the chest (~1.25 m up)
				pitch = -rad_to_deg(atan2(eye.y - (base.y + 1.25), dist))
			p.look_pitch = pitch
			p.head.rotation_degrees.x = pitch
			for _i in 20:
				await physics_frame
			var holes0: Array = _holes(main)
			Bullet.impact_log.clear()
			w.slots[w.current_slot]["chambered"] = true
			w.slots[w.current_slot]["mag"] = wd.mag_size
			w.state = WeaponController.State.READY
			w._cooldown = 0.0
			var hp0: float = float(z.get("health")) if z != null else 0.0
			w._try_fire(wd)
			var t0 := Time.get_ticks_msec()
			while Bullet.impact_log.size() < 1 and Time.get_ticks_msec() - t0 < 3000:
				await physics_frame
			# llvmpipe frames take longer than the whole dust puff lives: slow the clock right after the impact so the
			# saved frame shows the effect ~0.1-0.2 s in, as a player would see it
			Engine.time_scale = 0.08
			for _i in 3:
				await process_frame
			await _save(tag + "_t0")
			Engine.time_scale = 1.0
			var fxn: Array = []
			var fxm := main.get_node_or_null("ImpactFx")
			if fxm != null:
				for c in fxm.get_children():
					fxn.append(str(c.name))
			print("INFO  [%s] impacts %s  wall z %.2f  eye %s  fx %s" % [tag, str(Bullet.impact_log), wall.global_position.z, str(eye), str(fxn)])
			check(_fixed_size_count(main) == 0, "[%s] no fixed-size (screen-space) impact marker" % tag)
			var fresh: Array = []
			for h in _holes(main):
				if not holes0.has(h):
					fresh.append(h)
			var new_holes := fresh.size()
			if target == "zombie":
				check(float(z.get("health")) < hp0, "[%s] the round hit the zombie (hp %.0f -> %.0f)" % [tag, hp0, float(z.get("health"))])
				var on_body := 0
				for h in fresh:
					if (h as Node3D).global_position.distance_to(Bullet.impact_log[0]) < 0.6:
						on_body += 1
				check(on_body == 0, "[%s] the zombie hit leaves no hole / marker on or at the body (%d new holes, all on the wall behind after penetration)" % [tag, new_holes])
			else:
				var sz := 0.0
				if not fresh.is_empty():
					var h: MeshInstance3D = fresh[0]
					sz = (h.mesh as QuadMesh).size.x * h.global_transform.basis.get_scale().x
				check(new_holes == 1 and sz > 0.0 and sz <= ImpactFx.HOLE_SIZE * 1.2 and sz <= 0.08,
					"[%s] one world-sized bullet hole (%d new, %.3f m across)" % [tag, new_holes, sz])
			for _i in 120:
				await physics_frame
			await _save(tag + "_t2")
			if target == "wall":
				# turn a little so the hole sits beside the crosshair instead of under its centre gap
				p.rotation.y = deg_to_rad(2.0 if dist < 10.0 else 1.0)
				p.look_pitch = pitch + (1.0 if dist < 10.0 else 0.5)
				p.head.rotation_degrees.x = p.look_pitch
				for _i in 3:
					await physics_frame
				await _save(tag + "_t2_offset")
			if z != null:
				z.queue_free()
			if target == "wall":
				check(wall.is_ancestor_of(fresh[0]) if not fresh.is_empty() else false, "[%s] the hole is parented to the wall it is on (moves / frees with it)" % tag)
			wall.queue_free()
			for _i in 5:
				await physics_frame
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	print("---- r_impact_nomarker: %d FAIL" % fails)
	quit(1 if fails > 0 else 0)

extends SceneTree
## Interact-prompt render proof (real game: main.tscn + Hud autoload + player HUD), one world per run:
##   xvfb-run -a -s '-screen 0 1280x720x24' godot --path . --resolution 1280x720 --script res://tests/r_prompt_render.gd -- /abs/out_dir <world 1|2> [tag]
## Stands the player ~1.8 m from a car, a loot item on the ground and a loot container (a cupboard / fridge / shelf),
## looks at it, checks the "E - ..." prompt text is set and that its panel lies fully inside the window, centred
## horizontally and below the screen centre, then saves a frame per target. Also seats the player in the car and
## checks the on-foot prompt is hidden there (the car HUD shows its own hints).
## Prints PROMPT_OK / PROMPT_FAIL lines; exit code 1 on any failure.

var out_dir := "/tmp/prompt"
var world_id := 2
var tag := ""
var fails := 0


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out_dir = args[0]
	if args.size() > 1:
		world_id = int(args[1])
	if args.size() > 2:
		tag = args[2]
	DirAccess.make_dir_recursive_absolute(out_dir)
	_run.call_deferred()


func _save(name: String) -> void:
	await RenderingServer.frame_post_draw
	var path := "%s/%s.png" % [out_dir, name]
	root.get_viewport().get_texture().get_image().save_png(path)
	print("SAVED " + path)


func _pf(n: int) -> void:
	for _i in n:
		await physics_frame


func _frames(n: int) -> void:
	for _i in n:
		await process_frame


func _check(ok: bool, msg: String) -> void:
	if ok:
		print("PROMPT_OK   " + msg)
	else:
		fails += 1
		print("PROMPT_FAIL " + msg)


## Collider (or a child collider) of `target` straight ahead from `eye`?
func _sees(space: PhysicsDirectSpaceState3D, eye: Vector3, at: Vector3, target: Node, exclude: Array) -> bool:
	var q := PhysicsRayQueryParameters3D.create(eye, eye + (at - eye).normalized() * 2.9, 0xFFFFFFFF, exclude)
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return false
	var n: Node = hit["collider"]
	for _i in 5:
		if n == null:
			return false
		if n == target:
			return true
		n = n.get_parent()
	return false


## Puts the player where it can see `target` from ~dist m and looks at `aim`. Returns true when the prompt shows.
func _stand_at(p: Node3D, target: Node3D, aim: Vector3, dist: float) -> bool:
	var space := p.get_world_3d().direct_space_state
	var cap := CapsuleShape3D.new()
	cap.radius = 0.36
	cap.height = 1.8
	for k in 12:
		var a := k * TAU / 12.0
		var off := Vector3(sin(a), 0, cos(a)) * dist
		var feet := Vector3(target.global_position.x, target.global_position.y, target.global_position.z) + off
		# drop onto the ground under the spot
		var down := space.intersect_ray(PhysicsRayQueryParameters3D.create(feet + Vector3(0, 2.0, 0), feet + Vector3(0, -3.0, 0), 1))
		if down.is_empty():
			continue
		feet = down["position"]
		var sq := PhysicsShapeQueryParameters3D.new()
		sq.shape = cap
		sq.collision_mask = 1
		sq.transform = Transform3D(Basis(), feet + Vector3(0, 0.95, 0))
		if not space.intersect_shape(sq, 1).is_empty():
			continue
		var eye: Vector3 = feet + Vector3(0, (p.camera.global_position - p.global_position).y, 0)
		if not _sees(space, eye, aim, target, [p.get_rid()]):
			continue
		p.global_position = feet + Vector3(0, 0.02, 0)
		p.velocity = Vector3.ZERO
		var dir := aim - eye
		p.rotation.y = atan2(-dir.x, -dir.z)
		p.look_pitch = rad_to_deg(atan2(dir.y, Vector2(dir.x, dir.z).length()))
		p.head.rotation_degrees.x = p.look_pitch
		await _pf(6)
		await _frames(2)
		if str(p._lbl_prompt.text) != "":
			return true
	return false


func _check_panel(p: Node, what: String) -> void:
	var vp := root.get_viewport().get_visible_rect().size
	var panel: Control = p._prompt_panel
	var r := panel.get_global_rect()
	_check(panel.is_visible_in_tree(), "%s: prompt '%s' visible" % [what, p._lbl_prompt.text])
	_check(r.position.x >= 0.0 and r.position.y >= 0.0 and r.end.x <= vp.x and r.end.y <= vp.y,
		"%s: panel %s inside the %dx%d window" % [what, str(r), int(vp.x), int(vp.y)])
	_check(absf(r.get_center().x - vp.x * 0.5) < 2.0, "%s: panel centred horizontally (centre x %.1f of %.1f)" % [what, r.get_center().x, vp.x * 0.5])
	var below := r.position.y - vp.y * 0.5
	_check(below >= 30.0 and below <= 90.0, "%s: panel top %.0f px under the crosshair" % [what, below])


func _run() -> void:
	await physics_frame
	var net: Node = root.get_node_or_null("Net")
	net.world_id = world_id
	net.host_solo(4242)
	var main: Node = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	current_scene = main
	await _pf(150)
	var p = net.players.get(1)
	var sp = get_first_node_in_group("spawner")
	if sp != null:
		sp.enabled = false
		sp.kill_all()
	var dn := get_first_node_in_group("day_night")
	if dn != null and dn.get("time_of_day") != null:
		dn.set("time_of_day", 12.0)
	var pre := "w%d%s_" % [world_id, ("_" + tag) if tag != "" else ""]
	var home: Vector3 = p.global_position
	# --- car, loot item, container: nearest candidates to the spawn that can be seen from a free spot
	var groups := {"car": "vehicles", "item": "loot_item", "container": "loot_container"}
	for what in ["car", "item", "container"]:
		var cands: Array = get_nodes_in_group(groups[what]).filter(func(n): return n is Node3D and n.is_inside_tree())
		cands.sort_custom(func(a, b): return a.global_position.distance_squared_to(home) < b.global_position.distance_squared_to(home))
		var done := false
		for c in cands.slice(0, 40):
			var aim: Vector3 = c.global_position + Vector3(0, 0.9 if what == "car" else 0.25, 0)
			if what == "container":
				var sz = c.get_meta("size", null)
				aim = c.global_position + Vector3(0, (sz.y * 0.55) if sz is Vector3 else 0.6, 0)
			if what == "item":
				aim = c.global_position + Vector3(0, 0.08, 0)
			if await _stand_at(p, c, aim, 2.3 if what == "car" else 1.5):
				_check_panel(p, "%s %s" % [what, c.name])
				await _save(pre + "prompt_" + what)
				done = true
				if what == "car":
					# get in with the real interact path: seated, the on-foot prompt is hidden (car HUD has its hints)
					p.call("_interact")
					await _pf(12)
					await _frames(3)
					_check(p.vehicle != null, "%s: E at the car seats the player" % pre)
					if p.vehicle != null:
						_check(not p._prompt_panel.is_visible_in_tree(), "%s: seated in %s: on-foot prompt hidden" % [pre, c.name])
						await _save(pre + "prompt_in_car")
						p.call("_interact")
						await _pf(20)
				break
		_check(done, "%s: found a %s to look at with a prompt" % [pre, what])
	print("---- r_prompt_render %s: %d FAIL" % [pre, fails])
	quit(1 if fails > 0 else 0)

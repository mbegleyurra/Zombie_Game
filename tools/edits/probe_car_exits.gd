extends SceneTree
## For every drivable car on the baked map: how far it can drive straight forward / straight back before its body
## (chassis box, lifted off the ground) hits a non-terrain collider, and what it hits.
##   godot --headless --path . --script res://tools/edits/probe_car_exits.gd [-- Car_10 Car_22 ...]
## Prints one line per car: name kind pos yaw fwd_clear back_clear first-hit-fwd first-hit-back, then the count of
## cars blocked within 8 m straight ahead.

const REACH := 12.0


func _initialize() -> void:
	_run.call_deferred()


func _path_of(o: Object) -> String:
	if o is Node:
		var n := o as Node
		var s := str(n.name)
		var p := n.get_parent()
		for _i in 3:
			if p == null:
				break
			s = str(p.name) + "/" + s
			p = p.get_parent()
		return s
	return str(o)


func clear_dist(space: PhysicsDirectSpaceState3D, car: Node3D, dir_sign: float, exclude: Array) -> Array:
	var size: Vector3 = car.get("size")
	var box := BoxShape3D.new()
	box.size = Vector3(size.x * 0.9, maxf(size.y - 0.75, 0.4), size.z * 0.95)
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = box
	q.collision_mask = 1
	q.exclude = exclude
	var b := car.global_transform.basis.orthonormalized()
	var fwd := -b.z * dir_sign
	var start := Transform3D(b, car.global_position + b.y * (0.75 + box.size.y * 0.5))
	q.transform = start
	q.motion = fwd * REACH
	var r := space.cast_motion(q)
	var safe: float = r[0]
	if safe >= 1.0:
		return [REACH, ""]
	q.transform = Transform3D(b, start.origin + fwd * REACH * r[1])
	q.motion = Vector3.ZERO
	var hits := space.intersect_shape(q, 4)
	var names: Array = []
	for h in hits:
		names.append(_path_of(h["collider"]))
	return [REACH * safe, ",".join(names)]


func _run() -> void:
	var w: Node3D = (load("res://scenes/world/world_baked.tscn") as PackedScene).instantiate()
	root.add_child(w)
	for _i in 4:
		await physics_frame
	var only := OS.get_cmdline_user_args()
	var space := w.get_world_3d().direct_space_state
	# terrain colliders are not obstacles
	var ex: Array = []
	for n in w.find_children("*", "StaticBody3D", true, false):
		if str(n.get_path()).to_lower().contains("terrain"):
			ex.append((n as CollisionObject3D).get_rid())
	var blocked := 0
	var checked := 0
	var cars := get_nodes_in_group("vehicles")
	for car in cars:
		if not only.is_empty() and not only.has(str(car.name)):
			continue
		checked += 1
		var e := ex.duplicate()
		e.append(car.get_rid())
		var f := clear_dist(space, car, 1.0, e)
		var bk := clear_dist(space, car, -1.0, e)
		if float(f[0]) < 8.0:
			blocked += 1
		print("CAR %s %s pos (%.1f, %.1f) yaw %.0f fwd %.1f back %.1f | fwd-hit %s | back-hit %s" % [car.name, car.kind,
			car.global_position.x, car.global_position.z, rad_to_deg(car.global_rotation.y), f[0], bk[0], f[1], bk[1]])
	print("BLOCKED_FWD_8M %d of %d" % [blocked, checked])
	quit()

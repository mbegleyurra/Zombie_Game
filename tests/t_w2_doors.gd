extends SceneTree
## Door walk-through over the BAKED Dead Acres 2 world (headless physics, real colliders):
##   godot --headless --path . --script res://tests/t_w2_doors.gd [-- /abs/log.txt]
## For EVERY door of every furnished room (exterior, side and interior doors, from both sides) a player capsule
## (r 0.35, h 1.8, the player's collision mask) is swept from 1 m outside the room straight in for 4 m (3 m past the
## door plane). It must not stop on furniture before it is 2.0 m inside (in rooms shallower than 3 m: before it is
## within 1.0 m of the far wall, where a shallow piece may stand against it). Vehicles parked in garages / bays /
## sheds are expected behind their own big doors and are allowed.
## Exterior doors are also swept 4 m outward from the door: no fence or yard prop may stand across / in front of it.
## Walls / stairs hit inside (building layout) and cars parked outside are listed as WARN, not failures.

var fails := 0
var warns := 0
var lines: Array = []


func _initialize() -> void:
	_run.call_deferred()


func _out(s: String) -> void:
	print(s)
	lines.append(s)


func _walk(n: Node, out: Array) -> void:
	if n.has_meta("rooms"):
		out.append(n)
	for c in n.get_children():
		_walk(c, out)


func _classify(col: Object) -> Array:
	# [category, label]: furniture / vehicle / fence / building / other
	if col == null:
		return ["other", "?"]
	var n := col as Node
	if n.is_in_group("vehicles"):
		return ["vehicle", "VEHICLE " + str(n.name)]
	var p: Node = n
	var depth := 0
	while p != null and depth < 8:
		if p.has_meta("piece") or p.has_meta("furniture"):
			return ["furniture", "%s (%s)" % [p.name, str(p.get_meta("piece", "?"))]]
		var nm := str(p.name)
		if nm.begins_with("Fence") or nm.begins_with("Yard_") or nm == "Fence":
			return ["fence", str(p.get_path()).replace("/root/World/", "")]
		if p.has_meta("rooms"):
			return ["building", str(p.name) + "/" + str(n.name)]
		p = p.get_parent()
		depth += 1
	return ["other", str(n.get_path()).replace("/root/World/", "")]


func _sweep(space: PhysicsDirectSpaceState3D, cap: Shape3D, start: Vector3, motion: Vector3) -> Array:
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = cap
	q.collision_mask = 1
	q.transform = Transform3D(Basis(), start)
	q.motion = motion
	var res := space.cast_motion(q)
	if res[0] >= 0.999:
		return [1.0, null]
	var q2 := PhysicsShapeQueryParameters3D.new()
	q2.shape = cap
	q2.collision_mask = 1
	q2.transform = Transform3D(Basis(), start + motion * res[1] + motion.normalized() * 0.03)
	var info := space.get_rest_info(q2)
	var col: Object = instance_from_id(info["collider_id"]) if not info.is_empty() else null
	return [res[0], col]


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var w: Node3D = (load("res://scenes/world/world.tscn") as PackedScene).instantiate()
	w.baked_scene = w.WORLD2_SCENE
	w.name = "World"
	root.add_child(w)
	w.build(0)
	for i in 30:
		await physics_frame
	var bs: Array = []
	_walk(w, bs)
	var space := w.get_world_3d().direct_space_state
	var cap := CapsuleShape3D.new()
	cap.radius = 0.35
	cap.height = 1.8
	var n_doors := 0
	var n_ok := 0
	var by_cat := {}
	for b in bs:
		var bt: Transform3D = (b as Node3D).global_transform
		for r in b.get_meta("rooms", []):
			var aabb: AABB = r["aabb"]
			var kind := str(r["kind"])
			if kind == "stairwell":
				continue   # the stair flight starts inside the stairwell door by design
			for d in r.get("doors", []):
				if not d is Vector3:
					continue
				var dp: Vector3 = d
				var dist := [absf(dp.x - aabb.position.x), absf(dp.x - aabb.end.x), absf(dp.z - aabb.position.z), absf(dp.z - aabb.end.z)]
				var k: int = dist.find(dist.min())
				var n_l: Vector3 = [Vector3(1, 0, 0), Vector3(-1, 0, 0), Vector3(0, 0, 1), Vector3(0, 0, -1)][k]
				var depth: float = aabb.size.x if k < 2 else aabb.size.z
				var wall_l := Vector3(dp.x, aabb.position.y, dp.z)
				match k:
					0: wall_l.x = aabb.position.x
					1: wall_l.x = aabb.end.x
					2: wall_l.z = aabb.position.z
					_: wall_l.z = aabb.end.z
				var n_w: Vector3 = (bt.basis * n_l).normalized()
				var wall_w: Vector3 = bt * wall_l
				var start := wall_w - n_w * 1.0 + Vector3(0, 0.95, 0)
				var motion := n_w * 4.0
				n_doors += 1
				var res := _sweep(space, cap, start, motion)
				var travel: float = float(res[0]) * 4.0
				var d_in := travel - 1.0
				var tag := "%s/%s (%s %.1fx%.1f) door at (%.1f, %.1f)" % [b.name, r["name"], kind, aabb.size.x, aabb.size.z, wall_w.x, wall_w.z]
				if float(res[0]) >= 0.999:
					n_ok += 1
					continue
				var cl := _classify(res[1])
				var need := minf(2.0, depth - 1.0)
				by_cat[cl[0]] = int(by_cat.get(cl[0], 0)) + 1
				if cl[0] == "vehicle" and kind in ["garage", "fire_station_bay", "barn", "machine_shed"]:
					n_ok += 1
					continue
				if d_in >= need - 0.02:
					n_ok += 1
					continue
				if cl[0] == "furniture" or cl[0] == "fence":
					fails += 1
					_out("FAIL  %s: stops %.2f m inside (need %.2f) on %s" % [tag, d_in, need, cl[1]])
				else:
					warns += 1
					_out("WARN  %s: stops %.2f m inside (need %.2f) on %s [%s]" % [tag, d_in, need, cl[1], cl[0]])
		# outside each exterior door: sweep from the door plane OUTWARD 4 m; no fence / yard prop may stand across
		# the doorway or a few metres in front of it (a neighbouring building wall beyond 1.2 m is a side passage, listed as WARN when closer)
		for e in b.get_meta("entrances", []):
			var o: Vector3 = e[0]
			var i: Vector3 = e[1]
			var dir := o - i
			dir.y = 0.0
			dir = dir.normalized()
			var plane := (o + i) * 0.5
			var st := plane - dir * 0.2
			st.y = maxf(o.y, i.y) + 0.95
			var res2 := _sweep(space, cap, st, dir * 4.2)
			if float(res2[0]) >= 0.999:
				continue
			var cl2 := _classify(res2[1])
			var free_m := float(res2[0]) * 4.2 - 0.2
			var tag2 := "%s exterior door at (%.1f, %.1f) outside" % [b.name, plane.x, plane.z]
			if cl2[0] == "fence" or cl2[0] == "furniture":
				fails += 1
				_out("FAIL  %s: %s only %.2f m outside the door" % [tag2, cl2[1], free_m])
			elif free_m < 1.2:
				warns += 1
				_out("WARN  %s: %s only %.2f m outside the door [%s]" % [tag2, cl2[1], free_m, cl2[0]])
	_out("doors walked (both sides of every room door): %d, clear %d, stops by category %s" % [n_doors, n_ok, str(by_cat)])
	_out("---- t_w2_doors: %d FAIL, %d WARN" % [fails, warns])
	if args.size() > 0:
		var f := FileAccess.open(args[0], FileAccess.WRITE)
		if f != null:
			f.store_string("\n".join(lines) + "\n")
	quit(1 if fails > 0 else 0)

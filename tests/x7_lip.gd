extends SceneTree
## TESTER scratch (run 7): headless. Step height on the approach line of every entrance, and the lip round
## every crop field collider. godot --headless --path . --script res://tests/x7_lip.gd

var net: Node
var world: Node3D
var space: PhysicsDirectSpaceState3D
var excl: Array[RID] = []


func _initialize() -> void:
	_run.call_deferred()


func _pf(n: int) -> void:
	for _i in n:
		await physics_frame


func RC(x: float, z: float, y0: float, depth: float = 6.0) -> Dictionary:
	var q := PhysicsRayQueryParameters3D.create(Vector3(x, y0, z), Vector3(x, y0 - depth, z), 1)
	q.exclude = excl
	return space.intersect_ray(q)


func _collect(n: Node, out: Array) -> void:
	if n.has_meta("entrances"):
		out.append(n)
	for c in n.get_children():
		_collect(c, out)


func _run() -> void:
	await physics_frame
	net = root.get_node_or_null("Net")
	net.world_id = 2
	net.host_solo(47941)
	var main: Node = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	current_scene = main
	await _pf(120)
	var sp = get_first_node_in_group("spawner")
	if sp != null:
		sp.enabled = false
		sp.kill_all()
	world = main.world
	space = root.get_world_3d().direct_space_state
	var p = net.players.get(1)
	excl.append(p.get_rid())
	for v in get_nodes_in_group("vehicles"):
		if v is CollisionObject3D:
			excl.append(v.get_rid())
	var bs: Array = []
	_collect(world, bs)
	var nd := 0
	var hist := {}
	for b in bs:
		var tag := str(b.get_path()).replace("/root/Main/World/", "")
		var ei := 0
		for e in b.get_meta("entrances", []):
			var o: Vector3 = e[0]
			var i: Vector3 = e[1]
			var dir := Vector3(i.x - o.x, 0, i.z - o.z).normalized()
			var worst := 0.0
			var worst_at := 0.0
			var worst_on := ""
			var last := NAN
			var d := -3.0
			while d <= 0.6:
				var pt := o + dir * d
				var h := RC(pt.x, pt.z, i.y + 1.3)
				if not h.is_empty():
					var y: float = h["position"].y
					if not is_nan(last) and y - last > worst:
						worst = y - last
						worst_at = d
						worst_on = str((h["collider"] as Node).get_path()).replace("/root/Main/World/", "")
					last = y
				d += 0.04
			nd += 1
			var bucket := int(floor(worst * 100.0 / 2.0)) * 2
			hist[bucket] = int(hist.get(bucket, 0)) + 1
			if worst > 0.085:
				print("LIP7 %s e%d step %.3f m at %.2f m from the door line onto %s" % [tag, ei, worst, worst_at, worst_on])
			ei += 1
	var keys := hist.keys()
	keys.sort()
	var s := ""
	for k in keys:
		s += "%d-%d cm: %d  " % [k, k + 2, hist[k]]
	print("LIP7 doors %d, biggest single step histogram: %s" % [nd, s])

	var fields: Node = world.get_node_or_null("Fields")
	if fields != null:
		for f in fields.get_children():
			var col: CollisionShape3D = null
			for c in f.find_children("*", "CollisionShape3D", true, false):
				col = c
			if col == null:
				print("FIELD7 %s no collider" % f.name)
				continue
			var kind := col.shape.get_class()
			var aabb := AABB()
			if col.shape is BoxShape3D:
				var sz: Vector3 = (col.shape as BoxShape3D).size
				aabb = AABB(col.global_position - sz / 2.0, sz)
			else:
				var dm: ArrayMesh = col.shape.get_debug_mesh()
				aabb = col.global_transform * dm.get_aabb()
			# walk the perimeter: ground just outside vs surface just inside
			var worst := 0.0
			var wpos := Vector3.ZERO
			var n := 0
			var over := 0
			for side in 4:
				var t := 0.0
				while t <= 1.0:
					var a := Vector3.ZERO
					var nrm := Vector3.ZERO
					match side:
						0:
							a = Vector3(lerpf(aabb.position.x, aabb.end.x, t), 0, aabb.position.z); nrm = Vector3(0, 0, -1)
						1:
							a = Vector3(lerpf(aabb.position.x, aabb.end.x, t), 0, aabb.end.z); nrm = Vector3(0, 0, 1)
						2:
							a = Vector3(aabb.position.x, 0, lerpf(aabb.position.z, aabb.end.z, t)); nrm = Vector3(-1, 0, 0)
						3:
							a = Vector3(aabb.end.x, 0, lerpf(aabb.position.z, aabb.end.z, t)); nrm = Vector3(1, 0, 0)
					var po := a + nrm * 0.25
					var pi := a - nrm * 0.25
					var ho := RC(po.x, po.z, 40.0, 60.0)
					var hi := RC(pi.x, pi.z, 40.0, 60.0)
					if not ho.is_empty() and not hi.is_empty():
						var st: float = hi["position"].y - ho["position"].y
						n += 1
						if st > 0.2:
							over += 1
						if st > worst:
							worst = st
							wpos = pi
					t += 0.02
			print("FIELD7 %s %s size %s: edge step max %.2f m at %s, %d of %d edge samples > 0.20 m" % [f.name, kind, aabb.size.snapped(Vector3.ONE * 0.1), worst, wpos.snapped(Vector3.ONE * 0.1), over, n])
	print("X7 DONE lip")
	quit(0)

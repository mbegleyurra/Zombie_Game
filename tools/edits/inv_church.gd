extends SceneTree
## Inventory of everything around the church (instanced models, loot, bodies) as JSON.
## godot --headless --path . --script res://tools/edits/inv_church.gd -- /abs/out.json [cx cz half]

var out := []
var rect := Rect2(94, -133, 80, 81)


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var path := args[0] if args.size() > 0 else "/tmp/inv_church.json"
	var w: Node3D = (load("res://scenes/world/world_baked.tscn") as PackedScene).instantiate()
	root.add_child(w)
	for _i in 3:
		await physics_frame
	_walk(w, w)
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(JSON.stringify(out, " "))
	print("INV ", out.size())
	quit(0)


func _walk(n: Node, w: Node) -> void:
	if n is Node3D and n != w:
		var p: Vector3 = (n as Node3D).global_position
		if rect.has_point(Vector2(p.x, p.z)):
			var rec := {}
			if n.scene_file_path != "" and n.get_parent() != w:
				rec["model"] = n.scene_file_path
			elif n.get_script() != null:
				rec["script"] = (n.get_script() as Script).resource_path
			if not rec.is_empty():
				rec["path"] = str(w.get_path_to(n))
				rec["pos"] = [snappedf(p.x, 0.01), snappedf(p.y, 0.01), snappedf(p.z, 0.01)]
				var b: Basis = (n as Node3D).global_transform.basis
				rec["scale"] = [snappedf(b.x.length(), 0.01), snappedf(b.y.length(), 0.01), snappedf(b.z.length(), 0.01)]
				rec["xdir"] = [snappedf(b.x.normalized().x, 0.01), snappedf(b.x.normalized().z, 0.01)]
				var aabb := _aabb(n as Node3D)
				if aabb.size != Vector3.ZERO:
					rec["aabb"] = [snappedf(aabb.position.x, 0.01), snappedf(aabb.position.y, 0.01), snappedf(aabb.position.z, 0.01), snappedf(aabb.end.x, 0.01), snappedf(aabb.end.y, 0.01), snappedf(aabb.end.z, 0.01)]
				out.append(rec)
				if rec.has("model"):
					return
	for c in n.get_children():
		_walk(c, w)


func _aabb(n: Node3D) -> AABB:
	var acc := AABB()
	var first := true
	var st: Array = [n]
	while not st.is_empty():
		var c: Node = st.pop_back()
		if c is VisualInstance3D:
			var a: AABB = (c as VisualInstance3D).global_transform * (c as VisualInstance3D).get_aabb()
			if first:
				acc = a
				first = false
			else:
				acc = acc.merge(a)
		for k in c.get_children():
			st.append(k)
	return acc

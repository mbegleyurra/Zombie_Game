extends SceneTree
## Furniture loot containers in the baked Dead Acres 2 world (headless):
##   godot --headless --path . --script res://tests/t_world2_furniture_loot.gd
## Every container the interiors library placed is the furniture piece itself: loot_container.gd StaticBody3D with
## the piece's model under "Body" (no vending-machine stand-in), a fitted collision shape, a prompt named after the
## piece, reachable by the player's interact ray from in front, and searchable (contents handed out, model darkened).

const LootContainer = preload("res://scripts/world/loot_container.gd")

var fails := 0


func check(cond: bool, label: String) -> void:
	print(("PASS  " if cond else "FAIL  ") + label)
	if not cond:
		fails += 1


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var w: Node3D = (load("res://scenes/world2/world2.tscn") as PackedScene).instantiate()
	root.add_child(w)
	for i in 3:
		await physics_frame
	var furn: Array = []
	var stand_in := 0
	for n in w.find_children("*", "StaticBody3D", true, false):
		if n.get_script() == LootContainer:
			if n.has_meta("furniture"):
				furn.append(n)
			else:
				stand_in += 1
	print("INFO  furniture containers %d, stand-alone containers %d" % [furn.size(), stand_in])
	check(furn.size() >= 500, "furniture pieces are the loot containers (%d)" % furn.size())
	var bad_vis: Array = []
	var vending: Array = []
	var no_shape: Array = []
	var bad_prompt: Array = []
	var kinds := {}
	for c in furn:
		var body: Node = c.get_node_or_null("Body")
		var meshes: Array = body.find_children("*", "MeshInstance3D", true, false) if body != null else []
		if body == null or body is CollisionObject3D or meshes.is_empty():
			bad_vis.append(str(c.name))
		for m in body.find_children("*", "", true, false) if body != null else []:
			if str(m.scene_file_path).contains("vending"):
				vending.append(str(c.name))
				break
		var sh := c.get_node_or_null("Shape") as CollisionShape3D
		if sh == null or not (sh.shape is BoxShape3D):
			no_shape.append(str(c.name))
		var pr: String = c.get_prompt()
		var want: String = str(c.name).rstrip("0123456789").trim_suffix("_").capitalize()
		if pr != "Search " + want:
			bad_prompt.append("%s:'%s'" % [c.name, pr])
		kinds[str(c.get_meta("piece", "?"))] = int(kinds.get(str(c.get_meta("piece", "?")), 0)) + 1
		if (c.contents as Array).is_empty() or int(c.loot_id) < 0:
			bad_vis.append("%s(no contents/id)" % c.name)
	print("INFO  container pieces ", kinds)
	check(bad_vis.is_empty(), "each has its furniture model under Body, contents and a loot id %s" % str(bad_vis.slice(0, 8)))
	check(vending.is_empty(), "no vending-machine stand-in models %s" % str(vending.slice(0, 8)))
	check(no_shape.is_empty(), "each has a fitted box collision %s" % str(no_shape.slice(0, 8)))
	check(bad_prompt.is_empty(), "prompt names the piece (Search Fridge, Search Wardrobe ...) %s" % str(bad_prompt.slice(0, 8)))
	for k in ["fridge", "wardrobe", "med_cabinet", "gun_rack", "lockers_red", "checkout"]:
		check(kinds.has(k), "container piece kind %s present" % k)
	# interact ray from 1.1 m in front of each piece at chest height (sample) reaches the container
	var space := w.get_world_3d().direct_space_state
	var miss: Array = []
	var tested := 0
	for i in range(0, furn.size(), maxi(1, furn.size() / 120)):
		var c: StaticBody3D = furn[i]
		var sz: Vector3 = c.get_meta("size", Vector3.ONE)
		var fwd: Vector3 = c.global_transform.basis.z.normalized()
		var target: Vector3 = c.global_position + Vector3(0, minf(sz.y * 0.6, 1.2), 0)
		var eye: Vector3 = target + fwd * (sz.z * 0.5 + 0.9)
		var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(eye, target, 1))
		tested += 1
		var node: Node = hit.get("collider") as Node
		while node != null and not node.has_method("interact"):
			node = node.get_parent()
		if node != c:
			miss.append("%s(%s)" % [w.get_path_to(c), "nothing" if hit.is_empty() else str(w.get_path_to(hit["collider"]))])
	check(miss.size() <= maxi(2, tested / 20), "interact ray from in front reaches the piece (%d/%d missed) %s" % [miss.size(), tested, str(miss.slice(0, 6))])
	# searching: contents dropped (no player), opened state darkens the model
	var c0: StaticBody3D = furn[0]
	var parent: Node = c0.get_parent()
	var before := parent.get_child_count()
	check(c0.interact(null) and c0.is_open, "searching a furniture container opens it")
	var dark := true
	for mi in (c0.get_node("Body") as Node).find_children("*", "MeshInstance3D", true, false):
		if (mi as MeshInstance3D).material_overlay == null:
			dark = false
	check(dark, "the searched piece is darkened")
	check(parent.get_child_count() > before, "its contents drop in front of it")
	check(c0.get_prompt().ends_with("(empty)"), "prompt shows it is empty ('%s')" % c0.get_prompt())
	w.free()
	print("RESULT  t_world2_furniture_loot failures=%d" % fails)
	quit(1 if fails > 0 else 0)

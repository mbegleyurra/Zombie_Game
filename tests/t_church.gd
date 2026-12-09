extends SceneTree
## Church clean-up (tools/edits/church_edit.py) on the baked world. Run:
##   godot --headless --path . --script res://tests/t_church.gd
## Pews face the altar (bench seat front = model +Z points toward the altar end), sit in two neat banks with a clear
## centre aisle, inside the nave and clear of each other / the altar; no Halloween or stray props in the church
## grounds; graveyard fence is tiled (no stretched models); church loot containers are believable, inside the
## church and don't intersect pews or the altar.

var fails := 0
const GY := "res://assets/kenney/graveyard/"


func check(cond: bool, label: String) -> void:
	if cond:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label)


func _initialize() -> void:
	_run.call_deferred()


func _aabb_local(n: Node3D, ref: Node3D) -> AABB:
	var inv := ref.global_transform.affine_inverse()
	var acc := AABB()
	var first := true
	for mi in n.find_children("*", "MeshInstance3D", true, false):
		var a: AABB = (inv * (mi as MeshInstance3D).global_transform) * (mi as MeshInstance3D).get_aabb()
		acc = a if first else acc.merge(a)
		first = false
	return acc


func _run() -> void:
	var w: Node3D = (load("res://scenes/world/world_baked.tscn") as PackedScene).instantiate()
	root.add_child(w)
	for _i in 3:
		await physics_frame
	var church: Node3D = null
	for c in w.get_node("Buildings").get_children():
		if str(c.get_meta("location_type", "")) == "church":
			church = c
	check(church != null, "church location found")
	if church == null:
		quit(1)
		return

	# ---- pews
	var pews: Array = []
	for c in church.get_children():
		var m := c.get_node_or_null("Model") as Node3D
		if m != null and m.scene_file_path == GY + "bench.glb":
			pews.append(m)
	check(pews.size() == 10, "10 pews (%d)" % pews.size())
	var altar := church.get_node_or_null("altar-stone/Model") as Node3D
	check(altar != null, "altar present")
	var altar_box: AABB = _aabb_local(altar, church) if altar else AABB()
	var facing := 0
	var boxes: Array = []
	for m in pews:
		var fwd: Vector3 = (church.global_transform.basis.inverse() * (m as Node3D).global_transform.basis.z).normalized()
		if fwd.dot(Vector3.RIGHT) > 0.95:   # altar end is local +X
			facing += 1
		boxes.append(_aabb_local(m, church))
	check(facing == pews.size(), "every pew's seat faces the altar (+X): %d/%d" % [facing, pews.size()])
	var inside := true
	var aisle := true
	var overlap := false
	for i in boxes.size():
		var b: AABB = boxes[i]
		if b.position.x < -8.8 or b.end.x > 8.8 or b.position.z < -4.3 or b.end.z > 4.3:
			inside = false
		if b.position.z < 0.9 and b.end.z > -0.9:
			aisle = false
		if altar and b.grow(-0.01).intersects(altar_box):
			overlap = true
		for j in range(i + 1, boxes.size()):
			if b.grow(-0.01).intersects(boxes[j]):
				overlap = true
	check(inside, "pews stay inside the nave walls")
	check(aisle, "centre aisle (|z| < 0.9 m) is clear of pews")
	check(not overlap, "pews intersect neither each other nor the altar")

	# ---- decorations that make no sense
	var bad := ["pumpkin", "candle", "shovel"]
	var found := PackedStringArray()
	for n in church.find_children("*", "Node3D", true, false):
		var f: String = (n as Node3D).scene_file_path
		for k in bad:
			if f.get_file().begins_with(k):
				found.append(f.get_file())
		if f.get_file() == "iron-fence.glb" and absf((n as Node3D).transform.basis.x.length()) > 1.5:
			found.append("stretched iron fence")
	check(found.is_empty(), "no pumpkins / loose candles / shovel / stretched fence at the church %s" % str(found))

	# ---- church loot containers
	var cnt := 0
	var ok_models := true
	var ok_place := true
	for c in w.get_node("Markers/LootContainers").get_children():
		if str(c.get("table")) != "church":
			continue
		cnt += 1
		for n in (c as Node).find_children("*", "Node3D", true, false):
			var f: String = (n as Node3D).scene_file_path.get_file()
			if f in ["vending-machine.glb", "shelf-boxes.glb", "altar-stone.glb"]:
				ok_models = false
				print("INFO  ", c.name, " still uses ", f)
		var lb: AABB = _aabb_local(c, church)
		var lp: Vector3 = church.to_local((c as Node3D).global_position)
		if lp.x < -12.0 or lp.x > 9.0 or absf(lp.z) > 4.4:
			ok_place = false
			print("INFO  ", c.name, " outside the church at ", lp)
		for b in boxes:
			if lb.grow(-0.01).intersects(b):
				ok_place = false
				print("INFO  ", c.name, " intersects a pew")
		if altar and lb.grow(-0.01).intersects(altar_box):
			ok_place = false
			print("INFO  ", c.name, " intersects the altar")
		check((c as Node).has_method("interact") and (c as Node).get_node_or_null("Body") != null, "%s is a working loot container (%s)" % [c.name, c.get("kind")])
	check(cnt == 5, "5 church loot containers kept (%d)" % cnt)
	check(ok_models, "no vending machine / shop shelf / second altar used as church containers")
	check(ok_place, "church containers inside the church, clear of pews and altar")
	print("DONE  fails=%d" % fails)
	quit(1 if fails > 0 else 0)

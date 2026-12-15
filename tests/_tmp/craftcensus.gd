extends SceneTree
func _initialize() -> void:
	_run.call_deferred()
func _run() -> void:
	await physics_frame
	var net: Node = root.get_node("Net")
	net.world_id = 2
	net.host_solo(31338)
	var main = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	current_scene = main
	for _i in 60:
		await physics_frame
	var tally := {}
	var conts := 0
	for c in get_nodes_in_group("loot_container"):
		conts += 1
		for it in c.contents:
			var id := str(it["id"])
			if id in ["gunpowder", "gun_parts", "duct_tape", "cloth", "alcohol", "iron_nuggets", "copper_nuggets", "parts", "iron_ingot", "copper_ingot"]:
				if not tally.has(id):
					tally[id] = [0, 0]
				tally[id][0] += 1
				tally[id][1] += int(it["count"])
	print("CONTAINERS ", conts)
	for k in tally:
		print("TALLY %s stacks=%d units=%d" % [k, tally[k][0], tally[k][1]])
	quit(0)

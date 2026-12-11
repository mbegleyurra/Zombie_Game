extends SceneTree
## Debug: terrain heights round one building (bake-only helper).
##   godot --headless --path . --script res://tools/worldgen2/probe_pad2.gd -- House_9 Garage

func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	var grp: String = a[0]
	var bn: String = a[1]
	var T = load("res://scripts/world2/terrain2.gd").new()
	T.load_data()
	var b: Node = (load("res://scenes/world2/baked/buildings.tscn") as PackedScene).instantiate()
	var g: Node = b.find_child(grp, true, false)
	var n: Node3D = g.get_node(bn)
	var fp: Vector2 = n.get_meta("footprint")
	print("pad_h %.3f  base %.3f  pos %s yaw %.2f fp %s" % [n.get_meta("pad_h"), n.position.y, n.position, n.rotation.y, fp])
	for vz in range(-int(fp.y * 0.5) - 6, int(fp.y * 0.5) + 7, 1):
		var row := ""
		for vx in range(-int(fp.x * 0.5) - 4, int(fp.x * 0.5) + 5, 1):
			var w: Vector3 = n.transform * Vector3(vx, 0, vz)
			row += "%6.2f" % (T.height_at(w.x, w.z) - float(n.get_meta("pad_h")))
		print("v %3d %s" % [vz, row])
	for e in n.get_meta("entrances"):
		var op: Vector3 = e[0]
		print("door out %s ground %.3f" % [op, T.height_at(op.x, op.z)])
	quit(0)

extends SceneTree
## Dev helper: counts GeometryInstance3D per top-level group / sub-path category and their visibility_range_end.
func _initialize() -> void:
	var w: Node3D = (load("res://scenes/world2/world2.tscn") as PackedScene).instantiate()
	root.add_child(w)
	var stats := {}
	for g in w.find_children("*", "GeometryInstance3D", true, false):
		var gi := g as GeometryInstance3D
		var path := str(w.get_path_to(gi))
		var cat := path.get_slice("/", 0)
		if path.contains("/Furniture/"):
			cat += "/Furniture"
		elif path.contains("/Interior"):
			cat += "/Interior"
		elif path.contains("Container") or path.contains("Loot"):
			cat += "/Loot"
		var surf := 1
		if gi is MeshInstance3D and (gi as MeshInstance3D).mesh != null:
			surf = (gi as MeshInstance3D).mesh.get_surface_count()
		var key := "%s vis=%d" % [cat, int(gi.visibility_range_end)]
		var s: Array = stats.get(key, [0, 0])
		s[0] += 1
		s[1] += surf
		stats[key] = s
	var keys := stats.keys()
	keys.sort_custom(func(a, b): return stats[a][1] > stats[b][1])
	for k in keys:
		print("%-50s inst=%5d surfaces=%5d" % [k, stats[k][0], stats[k][1]])
	quit(0)

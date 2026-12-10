extends SceneTree
## Dev probe: print heights of upward-facing horizontal surfaces (shelf boards) of a model (scaled).
## godot --headless --path . --script res://tools/worldgen2/interiors/shelf_probe.gd -- res://path.glb scale

func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	for k in range(0, a.size(), 2):
		var path: String = a[k]
		var s := float(a[k + 1])
		var inst := (load(path) as PackedScene).instantiate()
		var ys := {}
		var bb := AABB()
		var first := true
		for mi in inst.find_children("*", "MeshInstance3D", true, false):
			var m := (mi as MeshInstance3D).mesh
			var xf := (mi as MeshInstance3D).transform
			var p: Node = mi.get_parent()
			while p != null and p != inst:
				if p is Node3D:
					xf = (p as Node3D).transform * xf
				p = p.get_parent()
			for si in m.get_surface_count():
				var arr := m.surface_get_arrays(si)
				var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
				var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
				for t in range(0, idx.size(), 3):
					var p0: Vector3 = xf * v[idx[t]]
					var p1: Vector3 = xf * v[idx[t + 1]]
					var p2: Vector3 = xf * v[idx[t + 2]]
					for q in [p0, p1, p2]:
						if first:
							bb = AABB(q, Vector3.ZERO)
							first = false
						else:
							bb = bb.expand(q)
					var n := (p1 - p0).cross(p2 - p0)
					var area := n.length() * 0.5
					if area < 1e-5:
						continue
					n = n.normalized()
					if absf(n.y) > 0.95 and absf(p0.y - p1.y) < 1e-4:
						var key := snappedf(p0.y, 0.005)
						ys[key] = ys.get(key, 0.0) + area
		var keys := ys.keys()
		keys.sort()
		var out: Array = []
		for y in keys:
			if ys[y] > 0.002:
				out.append("%.3f(%.3f)" % [(y - bb.position.y) * s, ys[y]])
		print(path.get_file(), " h=", bb.size.y * s, " : ", " ".join(out))
	quit()

extends SceneTree
## Dev tool: dumps the true mesh bounds of every furnishing candidate model and a "top-mass" offset (centroid of
## vertices in the upper 40% of the model relative to the bbox centre) that reveals where a backrest/headboard sits.
## godot --headless --path . --script res://tools/worldgen2/interiors/dump_bounds.gd -- out.json

const DIRS := ["res://assets/kenney/furniture-kit/", "res://assets/kenney/mini-shop/", "res://assets/kenney/survival/",
	"res://assets/kenney/graveyard/", "res://assets/kenney/food/", "res://assets/kenney/cars/", "res://assets/kenney/mini/",
	"res://assets/kaykit/resources/", "res://assets/kaykit/dungeon/", "res://assets/kenney/mini-arcade/"]


func _collect(n: Node, xf: Transform3D, out: Array) -> void:
	var t := xf
	if n is Node3D:
		t = xf * (n as Node3D).transform
	if n is MeshInstance3D and (n as MeshInstance3D).mesh != null:
		out.append([t, (n as MeshInstance3D).mesh])
	for c in n.get_children():
		_collect(c, t, out)


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var out_path: String = args[0] if args.size() > 0 else "user://bounds.json"
	var res := {}
	for d in DIRS:
		var da := DirAccess.open(d)
		if da == null:
			continue
		var files: Array = []
		for f in da.get_files():
			var ff := f.trim_suffix(".remap")
			if (ff.ends_with(".glb") or ff.ends_with(".gltf")) and not files.has(ff):
				files.append(ff)
		for f in files:
			var ps := load(d + f) as PackedScene
			if ps == null:
				continue
			var inst := ps.instantiate()
			var meshes: Array = []
			_collect(inst, Transform3D.IDENTITY, meshes)
			var bb := AABB()
			var first := true
			var pts: Array = []
			for m in meshes:
				var xf: Transform3D = m[0]
				var mesh: Mesh = m[1]
				for s in mesh.get_surface_count():
					var arr := mesh.surface_get_arrays(s)
					for v in (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array):
						var p: Vector3 = xf * v
						pts.append(p)
						if first:
							bb = AABB(p, Vector3.ZERO)
							first = false
						else:
							bb = bb.expand(p)
			var c := bb.get_center()
			var top := Vector3.ZERO
			var nt := 0
			for p in pts:
				if (p as Vector3).y > bb.position.y + bb.size.y * 0.6:
					top += p
					nt += 1
			var off := (top / maxf(nt, 1)) - c if nt > 0 else Vector3.ZERO
			res[d.replace("res://assets/", "") + f] = {"pos": [snappedf(bb.position.x, 0.001), snappedf(bb.position.y, 0.001), snappedf(bb.position.z, 0.001)],
				"size": [snappedf(bb.size.x, 0.001), snappedf(bb.size.y, 0.001), snappedf(bb.size.z, 0.001)],
				"top_off": [snappedf(off.x, 0.001), snappedf(off.z, 0.001)]}
			inst.free()
	var fa := FileAccess.open(out_path, FileAccess.WRITE)
	fa.store_string(JSON.stringify(res, "\t", true))
	fa.close()
	print("dumped ", res.size())
	quit()

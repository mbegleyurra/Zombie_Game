extends SceneTree
## Prints native AABB + where the top / bottom vertices sit for each model (orientation of wedges, fronts).
## godot --headless --path . --script res://tools/edits/probe_models.gd -- m1 m2 ...
const ModelUtil = preload("res://scripts/world/model_util.gd")


func _initialize() -> void:
	for p in OS.get_cmdline_user_args():
		var inst: Node3D = (load(p) as PackedScene).instantiate()
		var bb: AABB = ModelUtil.bounds(inst)
		var verts: Array = []
		_collect(inst, Transform3D.IDENTITY, verts)
		var top := Vector3.ZERO
		var nt := 0
		var bot := Vector3.ZERO
		var nb := 0
		var ymax := bb.position.y + bb.size.y
		for v in verts:
			var w: Vector3 = v
			if w.y >= ymax - bb.size.y * 0.2:
				top += w
				nt += 1
			if w.y <= bb.position.y + bb.size.y * 0.2:
				bot += w
				nb += 1
		print("PROBE ", p.get_file(), " pos=", bb.position, " size=", bb.size, " top_centroid=", top / maxi(nt, 1), " bottom_centroid=", bot / maxi(nb, 1), " verts=", verts.size())
		inst.free()
	quit(0)


func _collect(n: Node, xf: Transform3D, out: Array) -> void:
	var t := xf
	if n is Node3D:
		t = xf * (n as Node3D).transform
	if n is MeshInstance3D and (n as MeshInstance3D).mesh != null:
		var m: Mesh = (n as MeshInstance3D).mesh
		for s in m.get_surface_count():
			var arr: Array = m.surface_get_arrays(s)
			for v in arr[Mesh.ARRAY_VERTEX]:
				out.append(t * v)
	for c in n.get_children():
		_collect(c, t, out)

extends SceneTree
## Lists every box / crate model instance in the baked world as JSON lines (path, location, global pos, size, ground).
## godot --headless --path . --script res://tools/edits/inventory_boxes.gd -- /abs/out.json

const PAT := ["box", "crate", "shelf-boxes", "pallet"]

func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var out := "/tmp/boxes.json"
	var a := OS.get_cmdline_user_args()
	if a.size() > 0:
		out = a[0]
	var w: Node3D = (load("res://scenes/world/world_baked.tscn") as PackedScene).instantiate()
	root.add_child(w)
	await process_frame
	var hm: Image = load("res://scenes/world/baked/res/heightmap.res")
	var rows: Array = []
	var stack: Array = [w]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for c in n.get_children():
			stack.append(c)
		var f: String = n.scene_file_path
		if f == "" or n == w:
			continue
		var hit := false
		for p in PAT:
			if p in f.get_file():
				hit = true
		if not hit or not (n is Node3D):
			continue
		var wrap: Node3D = n.get_parent()
		var gp: Vector3 = wrap.global_position
		var sz = wrap.get_meta("size", Vector3.ZERO)
		var tp: Node3D = wrap.get_parent()
		var tiled := tp != null and tp.has_meta("size") and not tp.has_meta("loc_id") and tp.name.begins_with("Node3D")
		var path := str(w.get_path_to(n))
		var loc := path.split("/")[1] if path.split("/").size() > 1 else ""
		var ix := clampi(int(round(gp.x + 258.0)), 0, 516)
		var iz := clampi(int(round(gp.z + 258.0)), 0, 516)
		var g := hm.get_pixel(ix, iz).r
		rows.append({"path": path, "file": f.get_file(), "loc": loc, "pos": [gp.x, gp.y, gp.z], "size": [sz.x, sz.y, sz.z] if sz is Vector3 else [], "tiled": tiled, "tile_parent_size": (str(tp.get_meta("size")) if tiled else ""), "ground": g})
	var fa := FileAccess.open(out, FileAccess.WRITE)
	fa.store_string(JSON.stringify(rows, " "))
	print("BOXES ", rows.size(), " -> ", out)
	quit(0)

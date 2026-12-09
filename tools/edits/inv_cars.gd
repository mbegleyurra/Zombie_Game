extends SceneTree
## Inventory of every car model in the baked world (static Kenney car instances + drivable vehicle.gd bodies).
## godot --headless --path . --script res://tools/edits/inv_cars.gd
## Prints one line per car: kind, scene path, world position, yaw, oriented footprint (half extents), ground height.

const CAR_DIR := "res://assets/kenney/cars/"
const NOT_CARS := ["cone", "cone-flat", "box", "debris", "wheel"]


static func is_car_model(path: String) -> bool:
	if not path.begins_with(CAR_DIR):
		return false
	var f := path.get_file().get_basename()
	for n in NOT_CARS:
		if f == n or f.begins_with(n + "-") or f.begins_with(n):
			return false
	return true


func _initialize() -> void:
	_run.call_deferred()


func _aabb(n: Node, out: Array) -> void:
	if n is MeshInstance3D:
		var mi := n as MeshInstance3D
		var a := mi.get_aabb()
		for i in 8:
			out.append(mi.global_transform * a.get_endpoint(i))
	for c in n.get_children():
		_aabb(c, out)


func _run() -> void:
	var w: Node3D = (load("res://scenes/world/world_baked.tscn") as PackedScene).instantiate()
	root.add_child(w)
	await physics_frame
	var stack: Array = [w]
	var rows: Array = []
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n.get_script() != null and str(n.get_script().resource_path).ends_with("vehicle.gd"):
			rows.append(["DRIVE", n])
		elif is_car_model(n.scene_file_path):
			rows.append(["STATIC", n])
			continue
		for c in n.get_children():
			stack.append(c)
	await physics_frame
	await physics_frame
	for r in rows:
		var n: Node3D = r[1]
		var pts: Array = []
		var holder: Node3D = n if r[0] == "DRIVE" else n.get_parent() as Node3D
		_aabb(n, pts)
		var inv := holder.global_transform.affine_inverse()
		var lo := Vector3(1e9, 1e9, 1e9)
		var hi := -lo
		for p in pts:
			var q: Vector3 = inv * p
			lo = lo.min(q)
			hi = hi.max(q)
		var kind: String = str(n.get("kind")) if r[0] == "DRIVE" else n.scene_file_path.get_file().get_basename()
		var gp := holder.global_position
		print("%s %-16s %-48s pos=(%.2f, %.2f, %.2f) yaw=%.3f lo=%s hi=%s" % [r[0], kind, str(w.get_path_to(holder)), gp.x, gp.y, gp.z, holder.global_rotation.y, lo, hi])
	print("TOTAL ", rows.size())
	quit()

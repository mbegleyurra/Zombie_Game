extends SceneTree
## Dev probe: furnish one room and print what was placed. godot --headless --path . --script res://tools/worldgen2/interiors/probe.gd -- kind sx sy sz

const Interiors = preload("res://tools/worldgen2/interiors.gd")


func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	var kind: String = a[0] if a.size() > 0 else "hospital_ward"
	var sz := Vector3(float(a[1]), float(a[2]), float(a[3])) if a.size() > 3 else Vector3(7, 3, 12)
	var root := Node3D.new()
	get_root().add_child(root)
	var res: Dictionary = Interiors.furnish(root, kind, AABB(Vector3.ZERO, sz), [Vector3(sz.x * (float(a[4]) if a.size() > 4 else 0.5), 0, sz.z)], 1235)
	for w in root.get_children():
		print(w.name, " ", (w as Node3D).position, " yaw ", snappedf((w as Node3D).rotation.y, 0.01), " size ", w.get_meta("size", Vector3.ZERO))
	print(res)
	for k in ["bed_hospital", "nightstand_white", "iv_stand", "pallet", "load_bricks", "fuel_pallet", "carton_big", "fuel_drum", "planks", "jerrycan", "tractor", "firetruck", "car"]:
		print(k, " ", Interiors.spec_size(k))
	Interiors.clear_cache()
	quit()

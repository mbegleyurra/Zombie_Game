extends SceneTree
## Dev probe: furnish one room with explicit doors and list the pieces.
##   godot --headless --path . --script res://tools/worldgen2/probe_room.gd -- kind sx sz "x,z;x,z" [seed]
## Room AABB = (0,0,0)..(sx, 2.95, sz); doors are points on the walls.

const Interiors = preload("res://tools/worldgen2/interiors.gd")


func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	var kind: String = a[0]
	var sz := Vector3(float(a[1]), 2.95, float(a[2]))
	var doors: Array = []
	for d in a[3].split(";", false):
		var xz := d.split(",")
		doors.append(Vector3(float(xz[0]), 0, float(xz[1])))
	var root := Node3D.new()
	get_root().add_child(root)
	var res: Dictionary = Interiors.furnish(root, kind, AABB(Vector3.ZERO, sz), doors, int(a[4]) if a.size() > 4 else 1235)
	var names: Array = []
	for w in root.get_children():
		names.append(str(w.name))
	print("PIECES %d: %s" % [names.size(), ", ".join(names)])
	print("containers %d items %d" % [res["loot_containers"].size(), res["loot_items"].size()])
	Interiors.clear_cache()
	quit()

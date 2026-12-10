extends SceneTree
## Compile check for the world2 generator scripts: godot --headless --path . --script res://tools/worldgen2/check_compile.gd
func _initialize() -> void:
	var bad := 0
	for f in DirAccess.get_files_at("res://tools/worldgen2"):
		if f.ends_with(".gd") and f != "check_compile.gd":
			var s: GDScript = load("res://tools/worldgen2/" + f)
			if s == null or not s.can_instantiate():
				print("COMPILE FAIL ", f)
				bad += 1
	print("compile check done, failures: ", bad)
	quit(bad)

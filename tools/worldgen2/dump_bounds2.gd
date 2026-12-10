extends SceneTree
## Writes tools/worldgen2/model_bounds2.json: native AABB (pos, size) of every model the world2 generator may place
## (Kenney city/cars/survival/graveyard/mini*/food kits, KayKit dungeon/resources/forest).
## godot --headless --path . --script res://tools/worldgen2/dump_bounds2.gd
const ModelUtil = preload("res://scripts/world/model_util.gd")
const DIRS := [
	"res://assets/kenney/city-kit-commercial", "res://assets/kenney/city-kit-industrial",
	"res://assets/kenney/city-kit-suburban", "res://assets/kenney/city-kit-roads", "res://assets/kenney/cars",
	"res://assets/kenney/survival", "res://assets/kenney/graveyard", "res://assets/kenney/mini",
	"res://assets/kenney/mini-shop", "res://assets/kenney/mini-arcade", "res://assets/kenney/food",
	"res://assets/kaykit/dungeon", "res://assets/kaykit/resources", "res://assets/kaykit/forest",
]


func _walk(dir: String, out: Array) -> void:
	var d := DirAccess.open(dir)
	if d == null:
		return
	for f in d.get_files():
		if f.ends_with(".glb") or f.ends_with(".gltf"):
			out.append(dir + "/" + f)
	for sub in d.get_directories():
		if sub == "Textures" or sub.begins_with("."):
			continue
		_walk(dir + "/" + sub, out)


func _initialize() -> void:
	var paths: Array = []
	for d in DIRS:
		_walk(d, paths)
	var out := {}
	for p in paths:
		if not ResourceLoader.exists(p):
			continue
		var ps := load(p) as PackedScene
		if ps == null:
			continue
		var inst: Node3D = ps.instantiate() as Node3D
		if inst == null:
			continue
		var bb: AABB = ModelUtil.bounds(inst)
		out[p] = {"pos": [snappedf(bb.position.x, 0.001), snappedf(bb.position.y, 0.001), snappedf(bb.position.z, 0.001)],
			"size": [snappedf(bb.size.x, 0.001), snappedf(bb.size.y, 0.001), snappedf(bb.size.z, 0.001)]}
		inst.free()
	var f := FileAccess.open("res://tools/worldgen2/model_bounds2.json", FileAccess.WRITE)
	f.store_string(JSON.stringify(out, "\t", true))
	print("BOUNDS ", out.size())
	quit(0)

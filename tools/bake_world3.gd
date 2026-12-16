extends "res://tools/bake_world2.gd"
## Bakes the Dead Acres 3 world (real-town layout: tools/worldgen3/) into editable scenes (single command):
##   godot --headless --path . --script res://tools/bake_world3.gd
## Same pipeline and output layout as tools/bake_world2.gd, written to scenes/world3/ (world_id 3):
##   scenes/world3/baked/{terrain,roads,buildings,vegetation,props,vehicles,markers}.tscn
##   scenes/world3/baked/res/  meshes, collision shapes, materials, heightmap.res, groundmap.res, bake_manifest.json
##   scenes/world3/world3.tscn root (instances the sub-scenes + DayNight)
## Re-baking OVERWRITES hand edits in those scenes.

const Gen3 = preload("res://tools/worldgen3/gen_world3.gd")


func _init() -> void:
	OUT = "res://scenes/world3/baked/"
	RES = "res://scenes/world3/baked/res/"
	ROOT_SCENE = "res://scenes/world3/world3.tscn"
	WORLD_ID = 3
	gen_script = Gen3

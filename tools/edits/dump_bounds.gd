extends SceneTree
## Writes tools/edits/model_bounds.json: native AABB (position, size) of every model map_edit.py may place.
## godot --headless --path . --script res://tools/edits/dump_bounds.gd
const ModelUtil = preload("res://scripts/world/model_util.gd")
const K := "res://assets/kenney/"
const KD := "res://assets/kaykit/dungeon/KayKit_Dungeon_Pack_1.1_FREE/Assets/gltf/"
const MODELS := [
	K + "survival/metal-panel.glb", K + "survival/floor.glb", K + "survival/chest.glb", K + "survival/box.glb",
	K + "survival/box-large.glb", K + "survival/box-large-open.glb", K + "survival/box-open.glb", K + "survival/barrel.glb",
	K + "survival/resource-planks.glb", K + "survival/structure-metal-floor.glb", K + "survival/fence.glb", K + "survival/workbench.glb",
	K + "graveyard/bench.glb", K + "graveyard/altar-stone.glb", K + "graveyard/hay-bale.glb", K + "graveyard/hay-bale-bundled.glb",
	K + "graveyard/pillar-square.glb", K + "graveyard/column-large.glb", K + "graveyard/stone-wall.glb", K + "graveyard/lightpost-single.glb",
	K + "graveyard/cross.glb", K + "graveyard/debris.glb", K + "graveyard/debris-wood.glb", K + "graveyard/bench-damaged.glb", K + "graveyard/trunk.glb",
	K + "city-kit-industrial/shipping-container-a.glb", K + "city-kit-industrial/shipping-container-b.glb",
	K + "city-kit-industrial/shipping-container-c.glb", K + "city-kit-industrial/chimney-large.glb", K + "city-kit-industrial/detail-tank.glb",
	K + "city-kit-suburban/planter.glb", K + "city-kit-suburban/fence-low.glb", K + "city-kit-roads/light-square.glb",
	K + "mini-shop/shelf-end.glb", K + "mini-shop/freezer.glb", K + "mini/wheelchair.glb", K + "mini/aid-defibrillator-red.glb",
	KD + "bed_frame.gltf", KD + "bed_decorated.gltf", KD + "table_long.gltf", KD + "table_medium.gltf", KD + "pillar.gltf",
	KD + "crates_stacked.gltf", KD + "box_stacked.gltf", KD + "box_large.gltf", KD + "shelves.gltf", KD + "wall.gltf", KD + "barrel_large.gltf",
	KD + "trunk_large_A.gltf", KD + "trunk_medium_A.gltf", KD + "chest.gltf", KD + "ceiling_tile.gltf", KD + "floor_wood_large.gltf", KD + "shelf_large.gltf", KD + "keg.gltf", KD + "column.gltf", KD + "floor_tile_large.gltf", KD + "floor_tile_small.gltf",
	K + "city-kit-roads/tile-low.glb", K + "city-kit-roads/road-straight.glb", K + "city-kit-roads/road-square.glb", K + "city-kit-roads/dumpster.glb", K + "city-kit-roads/construction-cone.glb", K + "graveyard/iron-fence.glb", K + "city-kit-roads/construction-barrier.glb",
	K + "city-kit-roads/tile-slantHigh.glb", K + "graveyard/brick-wall.glb", K + "graveyard/stone-wall-column.glb", K + "graveyard/cross-column.glb", K + "graveyard/altar-wood.glb",
]

func _initialize() -> void:
	var out := {}
	for p in MODELS:
		if not ResourceLoader.exists(p):
			print("MISSING ", p)
			continue
		var inst: Node3D = (load(p) as PackedScene).instantiate()
		var bb: AABB = ModelUtil.bounds(inst)
		out[p] = {"pos": [bb.position.x, bb.position.y, bb.position.z], "size": [bb.size.x, bb.size.y, bb.size.z]}
		inst.free()
	var f := FileAccess.open("res://tools/edits/model_bounds.json", FileAccess.WRITE)
	f.store_string(JSON.stringify(out, "\t", true))
	print("BOUNDS ", out.size())
	quit(0)

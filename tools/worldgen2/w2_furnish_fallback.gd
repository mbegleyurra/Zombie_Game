extends RefCounted
## Fallback furnisher for Dead Acres 2 rooms, used only when tools/worldgen2/interiors.gd (class Interiors2, the
## interiors library) is not present. Same contract as Interiors2.furnish:
##   furnish(parent, kind, room: AABB (parent-local, floor at room.position.y), doors: Array[Vector3], seed) ->
##     {"loot_containers": [{pos, yaw, kind}], "loot_items": [{pos, category}]}
## A few sensible pieces per room kind, backs to the walls, 1.2 m kept clear in front of every door.

const ModelUtil = preload("res://scripts/world/model_util.gd")
const LootContainer = preload("res://scripts/world/loot_container.gd")
const K := "res://assets/kenney/"
const KD := "res://assets/kaykit/dungeon/KayKit_Dungeon_Pack_1.1_FREE/Assets/gltf/"
const KR := "res://assets/kaykit/resources/KayKit_ResourceBits_1.0_FREE/Assets/gltf/"

## piece: [model, height, place ("wall" back to wall | "centre" | "row"), count, solid]
const P := {
	"bed": [KD + "bed_frame.gltf", 0.85, "wall", 1, true],
	"table": [KD + "table_medium.gltf", 0.78, "centre", 1, true],
	"table_small": [KD + "table_small.gltf", 0.75, "wall", 1, true],
	"chair": [KD + "chair.gltf", 0.95, "wall", 1, true],
	"shelves": [KD + "shelves.gltf", 1.9, "wall", 1, true],
	"gondola": [K + "mini-shop/shelf-bags.glb", 1.6, "row", 1, true],
	"gondola_b": [K + "mini-shop/shelf-boxes.glb", 1.6, "row", 1, true],
	"freezer": [K + "mini-shop/freezers-standing.glb", 2.0, "wall", 1, true],
	"counter": [K + "mini-shop/cash-register.glb", 1.05, "wall", 1, true],
	"pew": [K + "graveyard/bench.glb", 0.9, "row", 1, true],
	"altar": [K + "graveyard/altar-wood.glb", 1.0, "wall", 1, true],
	"wheelchair": [K + "mini/wheelchair.glb", 0.9, "wall", 1, true],
	"workbench": [K + "survival/workbench.glb", 0.95, "wall", 1, true],
	"crates": [KD + "crates_stacked.gltf", 1.9, "wall", 1, true],
	"pallet": [KR + "Pallet_Wood_Covered_A.gltf", 0.21, "wall", 1, true],
	"barrel": [KR + "Fuel_A_Barrel.gltf", 0.95, "wall", 1, true],
	"hay": [K + "graveyard/hay-bale-bundled.glb", 0.9, "wall", 1, true],
}

## kind -> [[piece, count], ...], containers [[kind, count]], items [[category, count]]
const ROOMS := {
	"apartment_living": [[["table_small", 1], ["chair", 2], ["shelves", 1]], [], [["food", 1]]],
	"apartment_kitchen": [[["table_small", 1], ["chair", 1]], [["fridge", 1]], [["water", 1]]],
	"apartment_bedroom": [[["bed", 1], ["table_small", 1]], [["cupboard", 1]], []],
	"apartment_bathroom": [[], [], []],
	"house_living": [[["table_small", 1], ["chair", 2], ["shelves", 1]], [], [["generic", 1]]],
	"house_kitchen": [[["table", 1], ["chair", 2]], [["fridge", 1]], [["food", 1]]],
	"house_bedroom": [[["bed", 1], ["table_small", 1]], [["cupboard", 1]], []],
	"farmhouse_living": [[["table_small", 1], ["chair", 2], ["shelves", 1]], [["cupboard", 1]], [["ammo", 1]]],
	"farmhouse_kitchen": [[["table", 1], ["chair", 2], ["barrel", 1]], [["fridge", 1], ["cupboard", 1]], [["food", 2]]],
	"farmhouse_bedroom": [[["bed", 1]], [["cupboard", 1]], [["generic", 1]]],
	"hotel_lobby": [[["counter", 1], ["chair", 2]], [["register", 1]], [["water", 1]]],
	"hotel_room": [[["bed", 1], ["table_small", 1], ["chair", 1]], [["cupboard", 1]], []],
	"hotel_corridor": [[], [], []],
	"police_lobby": [[["counter", 1], ["chair", 2]], [], []],
	"police_office": [[["table", 1], ["chair", 2], ["shelves", 1]], [["evidence_locker", 1]], [["ammo", 1]]],
	"police_cells": [[["bed", 2]], [], []],
	"police_armory": [[["shelves", 1]], [["weapon_rack", 2], ["locker", 1]], [["ammo", 2]]],
	"hospital_ward": [[["bed", 3], ["wheelchair", 1]], [["med_cabinet", 1]], [["medical", 1]]],
	"hospital_er": [[["bed", 2], ["wheelchair", 1], ["shelves", 1]], [["med_cabinet", 2]], [["medical", 2]]],
	"hospital_reception": [[["counter", 1], ["chair", 3]], [], [["medical", 1]]],
	"hospital_pharmacy": [[["shelves", 2], ["counter", 1]], [["med_cabinet", 2]], [["medical", 2]]],
	"warehouse_floor": [[["crates", 3], ["pallet", 4], ["barrel", 2]], [["pallet_crate", 3]], [["tools", 2]]],
	"warehouse_office": [[["table", 1], ["chair", 1], ["shelves", 1]], [["cupboard", 1]], [["generic", 1]]],
	"gas_shop": [[["gondola", 2], ["freezer", 1], ["counter", 1]], [["shelf", 2], ["register", 1]], [["food", 1], ["water", 1]]],
	"grocery": [[["gondola", 4], ["gondola_b", 3], ["freezer", 2], ["counter", 1]], [["shelf", 3], ["fridge", 1], ["register", 1]], [["food", 3], ["water", 2]]],
	"diner": [[["table_small", 3], ["chair", 6], ["counter", 1]], [["fridge", 1], ["register", 1]], [["food", 2]]],
	"church_nave": [[["pew", 8], ["altar", 1]], [["donation_box", 1]], [["medical", 1]]],
	"barn": [[["hay", 6], ["workbench", 1], ["barrel", 2]], [["crate", 2], ["toolbox", 1]], [["tools", 2]]],
	"garage": [[["workbench", 1], ["shelves", 1], ["barrel", 1]], [["toolbox", 1]], [["tools", 1]]],
	"fire_station_bay": [[["shelves", 2], ["workbench", 1]], [["locker", 2], ["toolbox", 1]], [["medical", 1]]],
	"office": [[["table", 1], ["chair", 2], ["shelves", 1]], [["cupboard", 1]], [["generic", 1]]],
	"store_generic": [[["gondola", 2], ["gondola_b", 2], ["counter", 1]], [["shelf", 2], ["register", 1]], [["generic", 2]]],
}


static func furnish(parent: Node3D, kind: String, room: AABB, doors: Array, seed: int) -> Dictionary:
	var out := {"loot_containers": [], "loot_items": []}
	var spec: Array = ROOMS.get(kind, [[], [], []])
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var placed: Array = []   # Rect2 footprints (parent-local xz)
	var y: float = room.position.y
	# wall slots: walk each wall, a slot every 0.25 m
	var pieces: Array = []
	for pc in spec[0]:
		for i in int(pc[1]):
			pieces.append(str(pc[0]))
	var rows: Array = []
	for name in pieces:
		var d: Array = P[name]
		var wrap: Node3D = ModelUtil.load_fit(str(d[0]), float(d[1]))
		if wrap == null:
			continue
		var sz: Vector3 = wrap.get_meta("size")
		var place: String = str(d[2])
		var spot := {}
		if place == "centre":
			spot = _centre_spot(room, sz, placed, doors)
		elif place == "row":
			spot = _row_spot(room, sz, placed, doors, rows.size())
			rows.append(name)
		else:
			spot = _wall_spot(room, sz, placed, doors, rng)
		if spot.is_empty():
			wrap.free()
			continue
		wrap.name = name.capitalize().replace(" ", "")
		wrap.position = Vector3(spot["x"], y, spot["z"])
		wrap.rotation.y = float(spot["yaw"])
		parent.add_child(wrap)
		if bool(d[4]):
			_body(wrap, sz)
		placed.append(spot["rect"])
	for ck in spec[1]:
		for i in int(ck[1]):
			var kd: Dictionary = LootContainer.KINDS.get(str(ck[0]), LootContainer.KINDS["crate"])
			var csz: Vector3 = (kd["size"] as Vector3) + Vector3(0.1, 0, 0.1)
			var spot := _wall_spot(room, csz, placed, doors, rng)
			if spot.is_empty():
				continue
			placed.append(spot["rect"])
			out["loot_containers"].append({"pos": Vector3(spot["x"], y, spot["z"]), "yaw": float(spot["yaw"]), "kind": str(ck[0])})
	for it in spec[2]:
		for i in int(it[1]):
			for _try in 12:
				var p := Vector3(rng.randf_range(room.position.x + 0.6, room.end.x - 0.6), y + 0.02, rng.randf_range(room.position.z + 0.6, room.end.z - 0.6))
				var r := Rect2(p.x - 0.3, p.z - 0.3, 0.6, 0.6)
				if _free(r, placed) and _door_clear(Vector2(p.x, p.z), 0.3, doors):
					placed.append(r)
					out["loot_items"].append({"pos": p, "category": str(it[0])})
					break
	return out


static func _body(wrap: Node3D, sz: Vector3) -> void:
	var b := StaticBody3D.new()
	b.name = "Body"
	var cs := CollisionShape3D.new()
	cs.name = "Shape"
	var bs := BoxShape3D.new()
	bs.size = sz
	cs.shape = bs
	cs.position = Vector3(0, sz.y * 0.5, 0)
	b.add_child(cs)
	wrap.add_child(b)


static func _free(r: Rect2, placed: Array) -> bool:
	for q in placed:
		if (q as Rect2).grow(0.05).intersects(r):
			return false
	return true


static func _door_clear(p: Vector2, half: float, doors: Array) -> bool:
	for d in doors:
		var dv := Vector2((d as Vector3).x, (d as Vector3).z)
		if p.distance_to(dv) < 1.2 + half + 0.6:
			return false
	return true


## Back against a wall, facing into the room. Model front = +Z (yaw turns it to face the room centre).
static func _wall_spot(room: AABB, sz: Vector3, placed: Array, doors: Array, rng: RandomNumberGenerator) -> Dictionary:
	var walls := [0, 1, 2, 3]
	var start: int = rng.randi() % 4
	for k in 4:
		var w: int = walls[(start + k) % 4]
		var along: float = room.size.x if w < 2 else room.size.z
		var steps: int = int(floor((along - sz.x - 0.2) / 0.25))
		if steps < 0:
			continue
		var off: int = rng.randi() % maxi(steps + 1, 1)
		for s in steps + 1:
			var t: float = room.position.x if w < 2 else room.position.z
			t += 0.1 + sz.x * 0.5 + float((s + off) % (steps + 1)) * 0.25
			var x: float
			var z: float
			var yaw: float
			var rect: Rect2
			match w:
				0:   # -z wall, face +z
					x = t; z = room.position.z + sz.z * 0.5 + 0.02; yaw = 0.0
					rect = Rect2(x - sz.x * 0.5, z - sz.z * 0.5, sz.x, sz.z)
				1:   # +z wall, face -z
					x = t; z = room.end.z - sz.z * 0.5 - 0.02; yaw = PI
					rect = Rect2(x - sz.x * 0.5, z - sz.z * 0.5, sz.x, sz.z)
				2:   # -x wall, face +x
					z = t; x = room.position.x + sz.z * 0.5 + 0.02; yaw = PI * 0.5
					rect = Rect2(x - sz.z * 0.5, z - sz.x * 0.5, sz.z, sz.x)
				_:   # +x wall, face -x
					z = t; x = room.end.x - sz.z * 0.5 - 0.02; yaw = -PI * 0.5
					rect = Rect2(x - sz.z * 0.5, z - sz.x * 0.5, sz.z, sz.x)
			if _free(rect, placed) and _door_clear(Vector2(x, z), maxf(sz.x, sz.z) * 0.5, doors):
				return {"x": x, "z": z, "yaw": yaw, "rect": rect}
	return {}


static func _centre_spot(room: AABB, sz: Vector3, placed: Array, doors: Array) -> Dictionary:
	var c := room.get_center()
	var rect := Rect2(c.x - sz.x * 0.5, c.z - sz.z * 0.5, sz.x, sz.z)
	if room.size.x < sz.x + 1.6 or room.size.z < sz.z + 1.6:
		return {}
	if _free(rect, placed) and _door_clear(Vector2(c.x, c.z), maxf(sz.x, sz.z) * 0.5, doors):
		return {"x": c.x, "z": c.z, "yaw": 0.0, "rect": rect}
	return {}


## Rows across the room (pews, shop gondolas): row i at increasing z, alternating sides of a 1.6 m centre aisle.
static func _row_spot(room: AABB, sz: Vector3, placed: Array, doors: Array, i: int) -> Dictionary:
	var pitch: float = sz.z + 1.2
	var row: int = i / 2
	var side: float = -1.0 if i % 2 == 0 else 1.0
	var z: float = room.position.z + 1.6 + sz.z * 0.5 + float(row) * pitch
	var x: float = room.get_center().x + side * (0.8 + sz.x * 0.5)
	if z + sz.z * 0.5 > room.end.z - 1.4:
		return {}
	var rect := Rect2(x - sz.x * 0.5, z - sz.z * 0.5, sz.x, sz.z)
	if _free(rect, placed) and _door_clear(Vector2(x, z), maxf(sz.x, sz.z) * 0.5, doors):
		return {"x": x, "z": z, "yaw": PI, "rect": rect}
	return {}

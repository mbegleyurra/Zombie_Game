extends SceneTree
## Headless verification of tools/worldgen2/interiors.gd (Interiors2.furnish).
## godot --headless --path . --script res://tests/t_interiors2.gd
## For every kind, rooms of small / medium / large size with doors on different walls:
##  - every piece inside the room (wall margin) and under the ceiling
##  - no overlapping collision boxes (except declared "tucked" chairs and "on" stacking)
##  - 1.2 m clear zone in front of each door; walk-grid path (0.7 m body) between all doors
##  - every loot container's front reachable from a door; kinds/tables/categories valid
##  - deterministic for a seed; expected furniture per kind; pews face the altar; tucked chairs face their table
##  - scale sanity (beds human size, chairs fit tables)
##  - entry corridor (1.0 m wide, 2.5 m deep at doors[0], 2.4 m at the others) free of collision boxes; backed pieces
##    (sofas, shelves...) never turned with their back to a door near its corridor
##  - bedrooms: free floor all reachable from the door with a 0.6 m path (the bed does not split the room)
##  - garage / fire station bay / barn: vehicles returned as data ("vehicles"), no vehicle model instanced, footprint
##    clear, nose toward the main door
##  - per kind: expected pieces present and forbidden pieces absent (no bathtub in a public WC, no checkout in a
##    laundry, no double bed in fire bunks ...); office desks capped by floor area

const Interiors = preload("res://tools/worldgen2/interiors.gd")
const ItemDB = preload("res://scripts/world/item_db.gd")
const LootContainer = preload("res://scripts/world/loot_container.gd")

var fails := 0
var checks := 0
var report: Array = []

## kind -> [small, medium, large] sizes (x, height, z)
const SIZES := {
	"apartment_bathroom": [Vector3(1.8, 2.6, 2.2), Vector3(2.6, 2.7, 3.0), Vector3(3.4, 2.8, 3.8)],
	"apartment_bedroom": [Vector3(2.6, 2.6, 3.0), Vector3(3.5, 2.7, 4.0), Vector3(4.5, 2.8, 5.0)],
	"house_bedroom": [Vector3(2.6, 2.6, 3.0), Vector3(3.6, 2.7, 4.0), Vector3(4.6, 2.8, 5.0)],
	"farmhouse_bedroom": [Vector3(2.8, 2.6, 3.0), Vector3(3.6, 2.7, 4.0), Vector3(4.6, 2.8, 5.0)],
	"apartment_kitchen": [Vector3(2.4, 2.6, 3.0), Vector3(3.5, 2.7, 4.0), Vector3(4.5, 2.8, 5.5)],
	"house_kitchen": [Vector3(2.6, 2.6, 3.0), Vector3(3.8, 2.7, 4.2), Vector3(5.0, 2.8, 5.5)],
	"farmhouse_kitchen": [Vector3(2.8, 2.6, 3.2), Vector3(4.0, 2.8, 4.5), Vector3(5.0, 3.0, 6.0)],
	"apartment_living": [Vector3(3.0, 2.6, 3.2), Vector3(4.2, 2.7, 5.0), Vector3(6.0, 2.8, 6.5)],
	"house_living": [Vector3(3.2, 2.6, 3.4), Vector3(4.5, 2.7, 5.2), Vector3(6.5, 2.8, 7.0)],
	"farmhouse_living": [Vector3(3.2, 2.6, 3.4), Vector3(4.5, 2.8, 5.2), Vector3(6.5, 3.0, 7.0)],
	"hotel_room": [Vector3(3.0, 2.6, 3.6), Vector3(4.5, 2.7, 6.0), Vector3(5.0, 2.8, 7.0)],
	"hotel_corridor": [Vector3(1.6, 2.6, 8.0), Vector3(2.2, 2.7, 16.0), Vector3(2.4, 2.8, 30.0)],
	"hotel_lobby": [Vector3(5.0, 3.0, 5.0), Vector3(8.0, 3.5, 10.0), Vector3(12.0, 4.0, 14.0)],
	"police_office": [Vector3(3.0, 2.7, 3.5), Vector3(5.5, 2.8, 7.0), Vector3(8.0, 3.0, 10.0)],
	"police_cells": [Vector3(4.0, 2.7, 4.5), Vector3(7.5, 2.8, 5.5), Vector3(10.0, 3.0, 6.0)],
	"police_armory": [Vector3(2.8, 2.6, 3.2), Vector3(4.0, 2.7, 5.0), Vector3(6.0, 2.8, 6.0)],
	"police_lobby": [Vector3(4.0, 2.8, 4.0), Vector3(6.0, 3.0, 7.0), Vector3(9.0, 3.2, 9.0)],
	"hospital_ward": [Vector3(4.0, 2.8, 6.0), Vector3(7.0, 3.0, 12.0), Vector3(8.0, 3.2, 20.0)],
	"hospital_er": [Vector3(4.5, 2.8, 5.0), Vector3(7.0, 3.0, 9.0), Vector3(10.0, 3.2, 12.0)],
	"hospital_reception": [Vector3(4.0, 2.8, 4.0), Vector3(7.0, 3.0, 8.0), Vector3(10.0, 3.2, 10.0)],
	"hospital_pharmacy": [Vector3(3.0, 2.7, 4.0), Vector3(5.0, 2.8, 6.0), Vector3(7.0, 3.0, 9.0)],
	"warehouse_floor": [Vector3(10.0, 5.0, 12.0), Vector3(18.0, 7.0, 26.0), Vector3(28.0, 8.0, 40.0)],
	"warehouse_office": [Vector3(3.0, 2.7, 3.5), Vector3(4.5, 2.8, 5.0), Vector3(6.0, 3.0, 7.0)],
	"gas_shop": [Vector3(6.0, 3.0, 6.0), Vector3(9.0, 3.2, 8.0), Vector3(12.0, 3.5, 10.0)],
	"grocery": [Vector3(10.0, 3.5, 10.0), Vector3(16.0, 4.0, 14.0), Vector3(24.0, 4.5, 20.0)],
	"store_generic": [Vector3(4.0, 3.0, 5.0), Vector3(7.0, 3.2, 8.0), Vector3(10.0, 3.5, 12.0)],
	"diner": [Vector3(7.0, 3.0, 6.0), Vector3(10.0, 3.2, 8.0), Vector3(14.0, 3.5, 10.0)],
	"church_nave": [Vector3(7.0, 5.0, 10.0), Vector3(10.0, 6.0, 16.0), Vector3(14.0, 8.0, 24.0)],
	"barn": [Vector3(6.0, 4.0, 8.0), Vector3(10.0, 6.0, 14.0), Vector3(14.0, 8.0, 20.0)],
	"garage": [Vector3(3.5, 2.6, 5.5), Vector3(6.0, 3.0, 6.5), Vector3(8.0, 3.5, 8.0)],
	"fire_station_bay": [Vector3(6.0, 5.0, 10.0), Vector3(10.0, 6.0, 14.0), Vector3(16.0, 8.0, 16.0)],
	"office": [Vector3(3.0, 2.7, 3.5), Vector3(6.0, 2.8, 8.0), Vector3(10.0, 3.0, 12.0)],
	"mystery_room": [Vector3(3.0, 2.6, 3.0), Vector3(5.0, 2.8, 5.0), Vector3(8.0, 3.0, 8.0)],
	"public_wc": [Vector3(1.8, 2.6, 2.4), Vector3(3.6, 2.7, 4.0), Vector3(5.0, 2.8, 5.0)],
	"church_vestry": [Vector3(3.0, 2.8, 3.2), Vector3(4.0, 3.0, 4.5), Vector3(5.5, 3.2, 6.0)],
	"hardware_store": [Vector3(7.0, 3.2, 8.0), Vector3(10.0, 3.5, 12.0), Vector3(14.0, 4.0, 16.0)],
	"police_briefing": [Vector3(4.0, 2.7, 5.0), Vector3(6.0, 2.8, 8.0), Vector3(8.0, 3.0, 10.0)],
	"fire_bunks": [Vector3(3.6, 2.7, 4.5), Vector3(6.0, 2.8, 7.0), Vector3(8.0, 3.0, 10.0)],
	"townhall_chamber": [Vector3(6.0, 3.0, 8.0), Vector3(9.0, 4.0, 12.0), Vector3(12.0, 5.0, 16.0)],
	"townhall_records": [Vector3(3.5, 2.7, 4.0), Vector3(6.0, 2.8, 7.0), Vector3(9.0, 3.0, 10.0)],
	"townhall_reception": [Vector3(4.0, 2.8, 4.5), Vector3(7.0, 3.0, 7.0), Vector3(10.0, 3.2, 9.0)],
	"commercial_kitchen": [Vector3(3.5, 2.7, 4.0), Vector3(5.0, 2.8, 6.0), Vector3(7.0, 3.0, 8.0)],
	"laundry": [Vector3(3.0, 2.6, 3.5), Vector3(4.5, 2.7, 5.0), Vector3(6.0, 2.8, 7.0)],
	"staff_room": [Vector3(3.0, 2.6, 3.5), Vector3(4.5, 2.7, 5.0), Vector3(6.0, 2.8, 6.5)],
	# run 4 kinds (sizes from the world plans: shop fronts 11-13 x 9.8, back rooms 8-10 x 3.8, shed 18 x 9, trailer bath)
	"bookstore": [Vector3(7.0, 3.2, 7.0), Vector3(10.6, 4.2, 9.6), Vector3(14.0, 4.4, 12.0)],
	"bank_hall": [Vector3(9.0, 3.5, 8.0), Vector3(12.6, 4.2, 9.6), Vector3(16.0, 4.4, 12.0)],
	"bank_vault": [Vector3(3.5, 2.8, 3.6), Vector3(6.0, 3.0, 3.8), Vector3(10.0, 4.2, 3.8)],
	"liquor_store": [Vector3(7.0, 3.2, 7.0), Vector3(10.6, 4.2, 9.6), Vector3(14.0, 4.4, 12.0)],
	"storeroom": [Vector3(2.8, 2.7, 3.0), Vector3(5.0, 3.0, 3.8), Vector3(10.0, 4.2, 3.8)],
	"kiosk": [Vector3(5.0, 2.8, 4.0), Vector3(6.6, 2.8, 4.6), Vector3(8.0, 3.0, 5.0)],
	"machine_shed": [Vector3(12.0, 4.0, 8.0), Vector3(17.6, 4.4, 8.6), Vector3(24.0, 5.0, 10.0)],
	"small_bathroom": [Vector3(1.9, 2.4, 2.6), Vector3(2.0, 2.4, 4.0), Vector3(2.6, 2.6, 3.4)],
}

## Furniture labels each kind must contain (in its medium room with the first door layout).
const EXPECT := {
	"apartment_living": ["Sofa"], "house_living": ["Sofa"], "farmhouse_living": ["Sofa"],
	"apartment_kitchen": ["Fridge", "Stove", "KitchenSink", "Chair"], "house_kitchen": ["Fridge", "Stove", "KitchenSink", "Chair"],
	"farmhouse_kitchen": ["Fridge", "Stove", "KitchenSink", "Chair"],
	"apartment_bedroom": ["Bed", "Wardrobe", "Nightstand"], "house_bedroom": ["Bed", "Wardrobe"], "farmhouse_bedroom": ["Bed", "Wardrobe"],
	"apartment_bathroom": ["Toilet", "BathroomSink"],
	"hotel_room": ["Bed", "Nightstand", "Desk", "TV", "Toilet", "Shower"], "hotel_corridor": ["Plant"],
	"hotel_lobby": ["Counter", "Sofa", "Armchair"],
	"police_office": ["Desk", "OfficeChair", "FilingCabinet"], "police_cells": ["CellBars", "Cot", "Toilet"],
	"police_armory": ["GunRack", "GunCabinet"], "police_lobby": ["Counter", "Bench"],
	"hospital_ward": ["HospitalBed", "PrivacyCurtain", "BedsideCabinet", "IVStand"], "hospital_er": ["HospitalBed", "MedicalCabinet", "CrashCart"],
	"hospital_reception": ["Counter", "Chair"], "hospital_pharmacy": ["WallShelf", "Checkout", "MedicalCabinet"],
	"warehouse_floor": ["PalletRack"], "warehouse_office": ["Desk", "FilingCabinet"],
	"gas_shop": ["ShelfUnit", "Checkout", "DrinksCooler"], "grocery": ["ShelfUnit", "Checkout", "DrinksCooler", "ProduceStand"],
	"store_generic": ["WallShelf", "Checkout"], "diner": ["BoothBench", "DinerTable", "Counter", "BarStool", "Stove"],
	"church_nave": ["Pew", "Altar", "Cross", "Lectern", "DonationBox"], "barn": ["HayBale", "StallPartition", "Workbench"],
	"garage": ["Workbench", "ToolChest"], "fire_station_bay": ["GearLockers"],
	"office": ["Desk", "OfficeChair"], "mystery_room": ["Bookcase"],
	"public_wc": ["Toilet", "BathroomSink", "Mirror", "TrashCan"],
	"church_vestry": ["RobeCupboard", "VestmentRack", "Desk", "Chair", "Bookcase", "CandleChest"],
	"hardware_store": ["ToolWall", "MetalShelving", "LumberRack", "LadderDisplay", "Workbench", "Checkout"],
	"police_briefing": ["Whiteboard", "Podium", "Chair", "Projector"],
	"fire_bunks": ["GearLockers", "Footlocker"],
	"townhall_chamber": ["CouncilTable", "OfficeChair", "Chair", "Podium", "Flag"],
	"townhall_records": ["ArchiveShelf", "FilingCabinet", "Desk"],
	"townhall_reception": ["Counter", "Chair", "NoticeBoard", "Plant"],
	"commercial_kitchen": ["PrepTable", "Range", "CanopyHood", "ReachInFridge", "SteelSink", "MetalShelving"],
	"laundry": ["WashingMachine", "Dryer", "FoldingTable", "LaundryCart"],
	"staff_room": ["DinerTable", "Chair", "Sofa", "Fridge", "Kettle", "CoffeeMachine", "Lockers"],
	"bookstore": ["Bookcase", "BookTable", "GiftDisplay", "Checkout"],
	"bank_hall": ["TellerCounter", "QueueBarrier", "Desk", "OfficeChair", "Chair"],
	"bank_vault": ["VaultDoor", "DepositBoxes"],
	"liquor_store": ["BottleShelf", "BottleRack", "DrinksCooler", "Checkout"],
	"storeroom": ["MetalShelving", "Carton"],
	"kiosk": ["Checkout", "DrinksCooler"],
	"machine_shed": ["Plough", "DiscHarrow", "Workbench", "ToolRack", "FuelDrum", "TractorTyre"],
	# (the shower needs a free corner off the door corridors: a 2 m wide room with the door mid-wall has none; the world
	# audit tests/a_world2_rooms.gd checks every real trailer bathroom has toilet + basin + shower)
	"small_bathroom": ["Toilet", "BathroomSink"],
}

## Catalog pieces a kind must never contain (checked in every size and door layout).
const FORBID := {
	"public_wc": ["bathtub", "washer", "washer_dryer", "shower", "bed_double", "bed_single", "sofa", "desk"],
	"church_vestry": ["computer", "keyboard", "desk_steel", "office_chair", "gondola_boxes"],
	"hardware_store": ["gondola_boxes", "gondola_bags", "cooler", "produce", "bread_stand", "chest_freezer"],
	"police_briefing": ["desk", "desk_steel", "computer"],
	"fire_bunks": ["bed_double", "bed_hotel", "desk", "laptop"],
	"townhall_chamber": ["desk", "computer", "bed_single"],
	"townhall_records": ["gondola_boxes", "bed_single", "sofa"],
	"townhall_reception": ["bed_single", "gondola_boxes"],
	"commercial_kitchen": ["table", "table_rustic", "chair", "chair_cushion", "toaster", "blender", "sofa"],
	"laundry": ["checkout", "gondola_boxes", "gondola_bags", "cooler"],
	"staff_room": ["checkout", "bed_single", "bed_double"],
	"garage": ["car", "car_suv", "firetruck", "tractor"],
	"fire_station_bay": ["car", "car_suv", "firetruck", "tractor"],
	"barn": ["car", "car_suv", "firetruck", "tractor"],
	# run 4: shops must not be furnished as other shops; storerooms hold stock, not a till
	"bookstore": ["gondola_boxes", "gondola_bags", "cooler", "produce", "bread_stand", "chest_freezer", "cart"],
	"bank_hall": ["gondola_boxes", "gondola_bags", "checkout", "cooler", "bed_single"],
	"bank_vault": ["checkout", "gondola_boxes", "wall_shelf", "cooler"],
	"liquor_store": ["gondola_boxes", "gondola_bags", "coffee_machine", "produce", "bread_stand", "cart", "chest_freezer"],
	"storeroom": ["checkout", "cooler", "gondola_boxes", "gondola_bags", "bed_single"],
	"machine_shed": ["stall", "hay", "hay_b", "bucket", "car", "car_suv", "firetruck", "tractor"],
	"small_bathroom": ["bathtub", "washer", "washer_dryer", "dryer"],
}
const MIN_COUNT := {"fire_bunks": {"bed": 2}, "public_wc": {"toilet": 2}, "police_briefing": {"chair_modern": 8},
	"townhall_chamber": {"chair_modern": 12}, "laundry": {"washer": 2, "dryer": 2}}
const BEDROOMS := ["apartment_bedroom", "house_bedroom", "farmhouse_bedroom"]
const VEHICLE_ROOMS := ["garage", "fire_station_bay", "barn", "machine_shed"]
const VehicleScript = preload("res://scripts/vehicles/vehicle.gd")
var relaxed_pieces := 0


func _initialize() -> void:
	_run.call_deferred()


func check(ok: bool, msg: String) -> void:
	checks += 1
	if not ok:
		fails += 1
		if fails < 600:
			print("FAIL: ", msg)


func _door_layouts(sz: Vector3) -> Array:
	# parent-local room at origin offset; doors on the walls
	return [
		[Vector3(sz.x * 0.5, 0, sz.z)],                                                   # one door, S wall centre
		[Vector3(sz.x * 0.3, 0, 0.0), Vector3(sz.x * 0.7, 0, sz.z)],                      # N + S, offset
		[Vector3(0.0, 0, sz.z * 0.4), Vector3(sz.x, 0, sz.z * 0.65), Vector3(sz.x * 0.5, 0, sz.z)],   # W + E + S
	]


func _run() -> void:
	var kinds: Array = Interiors.KINDS.duplicate()
	kinds.append("mystery_room")
	var valid_kinds: Array = LootContainer.KINDS.keys()
	var valid_tables: Array = ItemDB.table_names()
	var types := {}
	for id in ItemDB.all_ids():
		types[str(ItemDB.get_item(id).get("type", ""))] = true
	var offset := Vector3(3.0, 0.5, -2.0)
	for kind in kinds:
		var t0 := Time.get_ticks_msec()
		var sizes: Array = SIZES[kind]
		var n_pieces: Array = []
		for si in sizes.size():
			var sz: Vector3 = sizes[si]
			var layouts := _door_layouts(sz)
			for li in layouts.size():
				var doors: Array = []
				for d in layouts[li]:
					doors.append((d as Vector3) + offset)
				var room := AABB(offset, sz)
				var root := Node3D.new()
				get_root().add_child(root)
				var res: Dictionary = Interiors.furnish(root, kind, room, doors, 1234 + si)
				var tag := "%s size%d doors%d" % [kind, si, li]
				var pieces := root.get_children()
				n_pieces.append(pieces.size())
				_check_room(tag, kind, root, room, doors, res, valid_kinds, valid_tables, types)
				_check_rules(tag, kind, root, room, doors, res)
				if si == 1 and li == 0:
					var counts := {}
					for w in pieces:
						var pk := str(w.get_meta("piece", ""))
						counts[pk] = int(counts.get(pk, 0)) + 1
					counts["bed"] = int(counts.get("bed_single", 0)) + int(counts.get("bed_bunk", 0))
					for pk in MIN_COUNT.get(kind, {}):
						check(int(counts.get(pk, 0)) >= int(MIN_COUNT[kind][pk]), "%s: at least %d %s (has %d)" % [tag, MIN_COUNT[kind][pk], pk, int(counts.get(pk, 0))])
					if VEHICLE_ROOMS.has(kind):
						check(res.get("vehicles", []).size() >= 1, "%s: a vehicle returned as data" % tag)
					var labels := {}
					for w in pieces:
						labels[str(w.name).rsplit("_", true, 1)[0]] = true
					for e in EXPECT.get(kind, []):
						check(labels.has(e), "%s: expected a %s (has %s)" % [tag, e, str(labels.keys())])
				if si == 1 and li == 1:
					# determinism
					var root2 := Node3D.new()
					get_root().add_child(root2)
					var res2: Dictionary = Interiors.furnish(root2, kind, room, doors, 1234 + si)
					check(_sig(root) == _sig(root2), "%s: deterministic layout" % tag)
					check(str(res) == str(res2), "%s: deterministic loot" % tag)
					root2.free()
					var root3 := Node3D.new()
					get_root().add_child(root3)
					Interiors.furnish(root3, kind, room, doors, 999)
					if kind != "police_cells" and kind != "warehouse_floor":
						pass
					root3.free()
				root.free()
		var dt := Time.get_ticks_msec() - t0
		report.append("%-20s pieces per room %s  (%d ms)" % [kind, str(n_pieces), dt])
	# model front axis: every seat / bed / pew has its backrest or headboard at -Z, so +Z (the direction the
	# planner turns toward the table, TV, altar...) is the side people sit/lie facing
	for key in ["pew", "booth", "chair", "chair_cushion", "office_chair", "bench", "bench_cushion", "sofa", "sofa_blue",
			"armchair", "bed_double", "bed_single", "bed_hospital", "cot", "toilet", "stool"]:
		var args: Array = [3.0] if key == "pew" else ([1.2] if key == "booth" else [])
		var m: Node3D = Interiors.make_model(key, args)
		var off := _top_offset(m)
		if key == "stool":
			check(absf(off) < 0.05, "%s is symmetric (top offset %.3f)" % [key, off])
		else:
			check(off < -0.02, "%s backrest/headboard at -Z so its front is +Z (top offset %.3f)" % [key, off])
		m.free()
	# tiny room never crashes, few pieces
	for kind in kinds:
		var root := Node3D.new()
		get_root().add_child(root)
		var room := AABB(Vector3.ZERO, Vector3(1.4, 2.4, 1.6))
		Interiors.furnish(root, kind, room, [Vector3(0.7, 0, 1.6)], 5)
		check(root.get_child_count() <= 6, "%s tiny room degrades (%d pieces)" % [kind, root.get_child_count()])
		root.free()
	# the generated showcase scene keeps the tinted materials (hospital linen etc.) after a save/load round trip
	if ResourceLoader.exists("res://scenes/world2/interiors_showcase.tscn"):
		var sc := (load("res://scenes/world2/interiors_showcase.tscn") as PackedScene).instantiate()
		var bed := sc.find_child("HospitalBed_0", true, false)
		var tinted := false
		if bed != null:
			for mi in bed.find_children("*", "MeshInstance3D", true, false):
				for i in (mi as MeshInstance3D).get_surface_override_material_count():
					if (mi as MeshInstance3D).get_surface_override_material(i) != null:
						tinted = true
		check(bed != null and tinted, "showcase: hospital bed keeps its linen tint after reload")
		check(sc.find_child("Room_church_nave", true, false) != null, "showcase: has the church room")
		for k in ["public_wc", "church_vestry", "hardware_store", "police_briefing", "fire_bunks", "townhall_chamber",
				"townhall_records", "townhall_reception", "commercial_kitchen", "laundry", "staff_room"]:
			check(sc.find_child("Room_" + k, true, false) != null, "showcase: has the %s room" % k)
		for k in VEHICLE_ROOMS:
			var r := sc.find_child("Room_" + k, true, false)
			if r != null:
				check(r.find_child("Car_*", true, false) == null and r.find_child("FireTruck_*", true, false) == null and r.find_child("Tractor_*", true, false) == null,
					"showcase: %s has no vehicle prop" % k)
		sc.free()
	for r in report:
		print(r)
	print("pieces placed with relaxed door corridors (tiny bedrooms only): %d" % relaxed_pieces)
	print("---- t_interiors2: %d checks, %d FAIL" % [checks, fails])
	Interiors.clear_cache()
	quit(1 if fails > 0 else 0)


## Mean z of the vertices in the top 35 % of a normalised model (negative = mass at the back).
func _top_offset(m: Node3D) -> float:
	var pts: Array = []
	var stack: Array = [[m, Transform3D.IDENTITY]]
	while not stack.is_empty():
		var e: Array = stack.pop_back()
		var n: Node = e[0]
		var xf: Transform3D = e[1]
		if n is Node3D and n != m:
			xf = xf * (n as Node3D).transform
		if n is MeshInstance3D and (n as MeshInstance3D).mesh != null:
			var mesh := (n as MeshInstance3D).mesh
			for si in mesh.get_surface_count():
				for v in (mesh.surface_get_arrays(si)[Mesh.ARRAY_VERTEX] as PackedVector3Array):
					pts.append(xf * v)
		for c in n.get_children():
			stack.append([c, xf])
	var top := -1e9
	var bot := 1e9
	for q in pts:
		top = maxf(top, (q as Vector3).y)
		bot = minf(bot, (q as Vector3).y)
	var thr := bot + (top - bot) * 0.65
	var sz := 0.0
	var n2 := 0
	for q in pts:
		if (q as Vector3).y >= thr:
			sz += (q as Vector3).z
			n2 += 1
	return sz / maxf(n2, 1)


func _sig(root: Node) -> String:
	var a: Array = []
	for w in root.get_children():
		var n3 := w as Node3D
		a.append("%s %s %.3f" % [w.name, str(n3.position.snapped(Vector3.ONE * 0.001)), n3.rotation.y])
	return "\n".join(a)


## Box of a wrapper's collision shape in parent space (yaw multiples of 90 deg -> exact), or null.
func _box(w: Node3D) -> Variant:
	var body := w.get_node_or_null("Body")
	if body == null:
		return null
	var cs := body.get_node("Shape") as CollisionShape3D
	var bs := cs.shape as BoxShape3D
	var xf: Transform3D = w.transform * (body as Node3D).transform * cs.transform
	return xf * AABB(-bs.size * 0.5, bs.size)


func _visual_box(w: Node3D) -> AABB:
	var acc: Array = [null]
	Interiors._bounds(w, Transform3D.IDENTITY, acc)
	if acc[0] == null:
		return AABB(w.position, Vector3.ZERO)
	return acc[0] as AABB      # _bounds already applies the wrapper's own transform


func _check_room(tag: String, kind: String, root: Node3D, room: AABB, doors: Array, res: Dictionary, valid_kinds: Array,
		valid_tables: Array, types: Dictionary) -> void:
	var boxes: Array = []
	var by_name := {}
	for w in root.get_children():
		by_name[str(w.name)] = w
	for w in root.get_children():
		var n3 := w as Node3D
		# inside (visual bounds, small tolerance for model bevels) and under the ceiling
		var vb := _visual_box(n3)
		var grown := room.grow(0.02)
		check(grown.encloses(vb), "%s: %s inside room (%s vs %s)" % [tag, w.name, str(vb), str(room)])
		var b = _box(n3)
		if b != null:
			var bb: AABB = b
			check(room.grow(0.005).encloses(bb), "%s: %s collision inside room" % [tag, w.name])
			boxes.append([w, bb])
		# rotation: furniture stands upright, yaw only
		check(absf(n3.rotation.x) < 0.001 and absf(n3.rotation.z) < 0.001, "%s: %s upright" % [tag, w.name])
	# pairwise overlaps
	for i in boxes.size():
		for j in range(i + 1, boxes.size()):
			var a: Node3D = boxes[i][0]
			var c: Node3D = boxes[j][0]
			if _related(a, c):
				continue
			var ia: AABB = (boxes[i][1] as AABB).grow(-0.01)
			var ic: AABB = (boxes[j][1] as AABB).grow(-0.01)
			check(not ia.intersects(ic), "%s: %s overlaps %s" % [tag, a.name, c.name])
	# door clear zones (1.2 m deep x 1.2 m wide, up to 2 m high)
	for d in doors:
		var z := _door_zone(room, d)
		for e in boxes:
			var bb: AABB = e[1]
			if bb.position.y - room.position.y > 2.0:
				continue
			var r := Rect2(bb.position.x, bb.position.z, bb.size.x, bb.size.z).grow(-0.01)
			check(not r.intersects(z), "%s: %s blocks the door at %s" % [tag, (e[0] as Node).name, str(d)])
	# walk grid
	var g := _walk_grid(room, boxes, 0.35, 0.2)
	var inner: Array = []
	for d in doors:
		inner.append(_door_inner(room, d))
	var empty := _walk_grid(room, [], 0.35, 0.2)
	var seen := _flood(g, room, inner[0], 0.2)
	var seen_e := _flood(empty, room, inner[0], 0.2)
	for i in range(1, inner.size()):
		if not _reach(seen_e, room, inner[i], 0.2):
			continue
		check(_reach(seen, room, inner[i], 0.2), "%s: walkway from door 0 to door %d" % [tag, i])
	# containers
	for c in res.get("loot_containers", []):
		check(valid_kinds.has(c["kind"]), "%s: container kind %s valid" % [tag, c["kind"]])
		check(valid_tables.has(c["table"]), "%s: container table %s valid" % [tag, c["table"]])
		check(by_name.has(c["node"]), "%s: container node %s exists" % [tag, c["node"]])
		var pos: Vector3 = c["pos"]
		check(room.grow(0.01).has_point(pos), "%s: container inside room" % tag)
		var fwd := Vector3(sin(float(c["yaw"])), 0, cos(float(c["yaw"])))
		var front: Vector3 = pos + fwd * ((c["size"] as Vector3).z * 0.5 + 0.45)
		check(_reach(seen, room, front, 0.2, 2), "%s: container %s front reachable" % [tag, c["node"]])
	for it in res.get("loot_items", []):
		check(types.has(it["category"]), "%s: item category %s valid" % [tag, it["category"]])
		check(ItemDB.has_item(it["item"]) and str(ItemDB.get_item(it["item"])["type"]) == it["category"], "%s: item %s matches category" % [tag, it["item"]])
		check(valid_tables.has(it["table"]), "%s: item table valid" % tag)
		check(room.grow(0.05).has_point(it["pos"]), "%s: item inside room" % tag)
	# orientation semantics
	var altar: Node3D = null
	for w in root.get_children():
		if str(w.name).begins_with("Altar"):
			altar = w
	for w in root.get_children():
		var n3 := w as Node3D
		var fwd := Vector3(sin(n3.rotation.y), 0, cos(n3.rotation.y))
		if altar != null and str(w.name).begins_with("Pew"):
			# seat side toward the altar: pew forward is opposite the altar's forward (the altar faces the nave)
			var afwd := Vector3(sin(altar.rotation.y), 0, cos(altar.rotation.y))
			var to_alt := altar.position - n3.position
			to_alt.y = 0
			check(fwd.dot(-afwd) > 0.99 and fwd.dot(to_alt) > 0.0, "%s: %s faces the altar" % [tag, w.name])
		if w.has_meta("tucked") and by_name.has(str(w.get_meta("tucked"))):
			var host: Node3D = by_name[str(w.get_meta("tucked"))]
			var to_h := host.position - n3.position
			to_h.y = 0
			# chairs face their table/desk (for a long table the direction is perpendicular to its long side)
			check(fwd.dot(to_h.normalized()) > 0.3, "%s: %s faces %s" % [tag, w.name, host.name])
		# scale sanity
		var sz: Vector3 = w.get_meta("size", Vector3.ZERO)
		var label := str(w.name).rsplit("_", true, 1)[0]
		match label:
			"Bed", "HospitalBed", "Cot":
				check(sz.z > 1.9 and sz.z < 2.35 and sz.x > 0.85 and sz.x < 2.0, "%s: %s human-size bed %s" % [tag, w.name, str(sz)])
			"Chair":
				check(sz.y > 0.8 and sz.y < 1.1, "%s: chair height %s" % [tag, str(sz)])
			"DiningTable", "Desk":
				check(sz.y > 0.65 and sz.y < 0.85, "%s: table height %s" % [tag, str(sz)])
			"KitchenCounter", "Stove", "KitchenSink":
				check(sz.y > 0.82 and sz.y < 1.05, "%s: counter height %s" % [tag, str(sz)])
			"Fridge":
				check(sz.y > 1.6 and sz.y < 2.1, "%s: fridge height %s" % [tag, str(sz)])
			"Toilet":
				check(sz.y > 0.65 and sz.y < 0.95, "%s: toilet height %s" % [tag, str(sz)])


func _related(a: Node, b: Node) -> bool:
	for pair in [[a, b], [b, a]]:
		var x: Node = pair[0]
		var y: Node = pair[1]
		if x.has_meta("tucked") and str(x.get_meta("tucked")) == str(y.name):
			return true
		if x.has_meta("on") and str(x.get_meta("on")) == str(y.name):
			return true
	return false


func _side(room: AABB, d: Vector3) -> String:
	var dd := {"N": absf(d.z - room.position.z), "S": absf(d.z - room.end.z), "W": absf(d.x - room.position.x), "E": absf(d.x - room.end.x)}
	var best := "N"
	for k in dd:
		if dd[k] < dd[best]:
			best = k
	return best


func _normal(s: String) -> Vector2:
	return {"N": Vector2(0, 1), "S": Vector2(0, -1), "W": Vector2(1, 0), "E": Vector2(-1, 0)}[s]


func _door_zone(room: AABB, d: Vector3) -> Rect2:
	var s := _side(room, d)
	var n := _normal(s)
	var w := Vector2(clampf(d.x, room.position.x, room.end.x), clampf(d.z, room.position.z, room.end.z))
	var c := w + n * 0.6
	var sz := Vector2(absf(n.y), absf(n.x)) * 1.2 + Vector2(absf(n.x), absf(n.y)) * 1.2
	return Rect2(c - sz * 0.5, sz)


func _door_inner(room: AABB, d: Vector3) -> Vector3:
	var n := _normal(_side(room, d))
	return Vector3(clampf(d.x, room.position.x, room.end.x) + n.x * 0.5, room.position.y, clampf(d.z, room.position.z, room.end.z) + n.y * 0.5)


func _walk_grid(room: AABB, boxes: Array, r: float, cell: float) -> Dictionary:
	var gw := int(ceil(room.size.x / cell))
	var gh := int(ceil(room.size.z / cell))
	var g := PackedByteArray()
	g.resize(gw * gh)
	g.fill(0)
	for j in gh:
		for i in gw:
			var cx := room.position.x + (i + 0.5) * cell
			var cz := room.position.z + (j + 0.5) * cell
			if cx < room.position.x + r or cx > room.end.x - r or cz < room.position.z + r or cz > room.end.z - r:
				g[j * gw + i] = 1
				continue
			for e in boxes:
				var bb: AABB = e[1]
				if bb.position.y - room.position.y > 1.5:
					continue
				if cx > bb.position.x - r and cx < bb.end.x + r and cz > bb.position.z - r and cz < bb.end.z + r:
					g[j * gw + i] = 1
					break
	return {"g": g, "w": gw, "h": gh}


func _flood(grid: Dictionary, room: AABB, start: Vector3, cell: float) -> Dictionary:
	var g: PackedByteArray = grid["g"]
	var gw: int = grid["w"]
	var gh: int = grid["h"]
	var seen := PackedByteArray()
	seen.resize(gw * gh)
	seen.fill(0)
	var s := _nearest_free(grid, room, start, cell, 2)
	if s < 0:
		return {"seen": seen, "w": gw, "h": gh, "g": g}
	var q := PackedInt32Array([s])
	seen[s] = 1
	var qi := 0
	while qi < q.size():
		var idx: int = q[qi]
		qi += 1
		var i := idx % gw
		var j := idx / gw
		for nb in [[i - 1, j], [i + 1, j], [i, j - 1], [i, j + 1]]:
			if nb[0] < 0 or nb[1] < 0 or nb[0] >= gw or nb[1] >= gh:
				continue
			var k: int = nb[1] * gw + nb[0]
			if seen[k] == 0 and g[k] == 0:
				seen[k] = 1
				q.append(k)
	return {"seen": seen, "w": gw, "h": gh, "g": g}


func _nearest_free(grid: Dictionary, room: AABB, p: Vector3, cell: float, rad: int) -> int:
	var g: PackedByteArray = grid["g"]
	var gw: int = grid["w"]
	var gh: int = grid["h"]
	var ci := int((p.x - room.position.x) / cell)
	var cj := int((p.z - room.position.z) / cell)
	var best := -1
	var bd := 1e9
	for dj in range(-rad, rad + 1):
		for di in range(-rad, rad + 1):
			var i := ci + di
			var j := cj + dj
			if i < 0 or j < 0 or i >= gw or j >= gh:
				continue
			if g[j * gw + i] != 0:
				continue
			var d := float(di * di + dj * dj)
			if d < bd:
				bd = d
				best = j * gw + i
	return best


func _reach(fl: Dictionary, room: AABB, p: Vector3, cell: float, rad: int = 2) -> bool:
	var seen: PackedByteArray = fl["seen"]
	var gw: int = fl["w"]
	var gh: int = fl["h"]
	var ci := int((p.x - room.position.x) / cell)
	var cj := int((p.z - room.position.z) / cell)
	for dj in range(-rad, rad + 1):
		for di in range(-rad, rad + 1):
			var i := ci + di
			var j := cj + dj
			if i < 0 or j < 0 or i >= gw or j >= gh:
				continue
			if seen[j * gw + i] != 0:
				return true
	return false



# ------------------------------------------------------------------------------------------------ round 4 rules

func _room_depth(room: AABB, s: String) -> float:
	return room.size.z if s == "N" or s == "S" else room.size.x


## Entry corridor of door i, computed independently of the planner: 1.0 m wide, 2.5 m (doors[0]) / 2.0 m deep,
## stopping 0.65 m short of the opposite wall in shallow rooms (never shorter than the 1.2 m door zone).
func _corridor(room: AABB, d: Vector3, i: int) -> Rect2:
	var s := _side(room, d)
	var n := _normal(s)
	var depth := clampf(2.5 if i == 0 else 2.4, 1.2, maxf(1.2, _room_depth(room, s) - 0.65))
	var w := Vector2(clampf(d.x, room.position.x, room.end.x), clampf(d.z, room.position.z, room.end.z))
	var c := w + n * (depth * 0.5)
	var sz := Vector2(absf(n.y), absf(n.x)) * 1.0 + Vector2(absf(n.x), absf(n.y)) * depth
	return Rect2(c - sz * 0.5, sz)


func _check_rules(tag: String, kind: String, root: Node3D, room: AABB, doors: Array, res: Dictionary) -> void:
	var boxes: Array = []
	for w in root.get_children():
		var b = _box(w as Node3D)
		if b != null:
			boxes.append([w, b])
	# forbidden pieces / vehicle props
	for w in root.get_children():
		var pk := str(w.get_meta("piece", ""))
		check(not FORBID.get(kind, []).has(pk), "%s: forbidden piece %s (%s)" % [tag, pk, w.name])
		check(not Interiors.VEHICLE_KINDS.has(pk), "%s: vehicle %s instanced as a prop" % [tag, w.name])
		if w.get_meta("door_relaxed", false):
			relaxed_pieces += 1
			check((BEDROOMS.has(kind) and (pk.begins_with("bed") or pk.begins_with("nightstand") or pk.begins_with("lamp")))
				or (kind == "apartment_bathroom" and pk == "toilet") or (kind == "small_bathroom" and (pk == "toilet" or pk == "vanity_plain" or pk == "shower")),
				"%s: only a tiny bedroom's bed group or a small bathroom's toilet may relax the corridors (%s)" % [tag, w.name])
	# entry corridors
	for i in doors.size():
		var cr := _corridor(room, doors[i], i)
		for e in boxes:
			var w: Node3D = e[0]
			var bb: AABB = e[1]
			if bb.position.y - room.position.y > 2.0 or w.get_meta("door_relaxed", false):
				continue
			var r := Rect2(bb.position.x, bb.position.z, bb.size.x, bb.size.z).grow(-0.01)
			check(not r.intersects(cr), "%s: %s stands in the entry corridor of door %d" % [tag, w.name, i])
		# backed pieces never show their back to the door close to its corridor
		var n := _normal(_side(room, doors[i]))
		var dw := Vector2(clampf(doors[i].x, room.position.x, room.end.x), clampf(doors[i].z, room.position.z, room.end.z))
		for e in boxes:
			var w: Node3D = e[0]
			var pk := str(w.get_meta("piece", ""))
			if not Interiors.BACKED.has(pk) and not bool(Interiors.CAT.get(pk, {}).get("back", false)):
				continue
			var fwd := Vector2(sin(w.rotation.y), cos(w.rotation.y))
			if fwd.dot(n) < 0.7:
				continue
			var sz: Vector3 = w.get_meta("size")
			var back := Vector2(w.position.x, w.position.z) - fwd * sz.z * 0.5
			if absf((back - dw).dot(n)) < 0.25:
				continue
			var bb: AABB = e[1]
			var r := Rect2(bb.position.x, bb.position.z, bb.size.x, bb.size.z).grow(-0.01)
			check(not r.intersects(cr.grow(0.45)), "%s: %s turns its back to door %d right inside it" % [tag, w.name, i])
	# bedrooms: the bed must not split the room (0.6 m path, fine grid, independent of the planner)
	if BEDROOMS.has(kind) or kind == "fire_bunks":
		var cov := _coverage(room, boxes, doors[0], 0.28, 0.05)
		check(cov[1] <= 0.3, "%s: %.2f m2 of free floor cut off from the door (reachable %.0f%%)" % [tag, cov[1], cov[0] * 100.0])
	# office desks capped by floor area
	if kind == "office" or kind == "police_office" or kind == "warehouse_office":
		var nd := 0
		for w in root.get_children():
			if str(w.get_meta("piece", "")).begins_with("desk"):
				nd += 1
		var cap := clampi(int(room.size.x * room.size.z / 9.0), 1, 6)
		check(nd <= cap, "%s: %d desks for %.0f m2 (cap %d)" % [tag, nd, room.size.x * room.size.z, cap])
	# vehicles as data
	var vehs: Array = res.get("vehicles", [])
	if not VEHICLE_ROOMS.has(kind):
		check(vehs.is_empty(), "%s: no vehicles outside garages/bays/barns" % tag)
	for v in vehs:
		var vk := str(v.get("kind", ""))
		check(VehicleScript.CAR_H.has(vk), "%s: vehicle kind %s is a vehicle.gd kind" % [tag, vk])
		var pos: Vector3 = v["pos"]
		var yaw: float = v["yaw"]
		var vs: Vector3 = v["size"]
		check(absf(pos.y - room.position.y) < 0.01, "%s: vehicle on the floor" % tag)
		check(absf(wrapf(float(v["heading"]) - yaw - PI, -PI, PI)) < 0.001, "%s: heading = yaw + PI (vehicle.gd faces -Z)" % tag)
		var c := absf(cos(yaw))
		var sn := absf(sin(yaw))
		var fs := Vector2(c * vs.x + sn * vs.z, sn * vs.x + c * vs.z)
		var fr := Rect2(Vector2(pos.x, pos.z) - fs * 0.5, fs)
		check(Rect2(room.position.x, room.position.z, room.size.x, room.size.z).grow(0.01).encloses(fr), "%s: vehicle footprint inside the room" % tag)
		for e in boxes:
			var bb: AABB = e[1]
			var r := Rect2(bb.position.x, bb.position.z, bb.size.x, bb.size.z).grow(-0.01)
			check(not r.intersects(fr), "%s: %s stands in the vehicle's space" % [tag, (e[0] as Node).name])
		# nose toward its door (on the main door's wall), lane to the door clear
		var di := int(v.get("door", 0))
		check(di >= 0 and di < doors.size() and _side(room, doors[di]) == _side(room, doors[0]), "%s: vehicle faces a door on the main wall" % tag)
		var dp: Vector3 = doors[di]
		var nose := Vector2(sin(yaw), cos(yaw))
		var to_d := Vector2(dp.x - pos.x, dp.z - pos.z)
		var wall_n := _normal(_side(room, dp))
		check(nose.dot(-wall_n) > 0.999 and absf(to_d.dot(Vector2(wall_n.y, -wall_n.x))) < 0.75, "%s: vehicle parked nose-out toward its door" % tag)
		var front := Vector2(pos.x, pos.z) + nose * vs.z * 0.5
		var lane_len := maxf(to_d.dot(nose) - vs.z * 0.5, 0.05)
		var lc := front + nose * lane_len * 0.5
		var ls := Vector2(c * vs.x + sn * lane_len, sn * vs.x + c * lane_len)
		var lane := Rect2(lc - ls * 0.5, ls)
		for e in boxes:
			var bb: AABB = e[1]
			if bb.position.y - room.position.y > 2.0:
				continue
			var r := Rect2(bb.position.x, bb.position.z, bb.size.x, bb.size.z).grow(-0.01)
			check(not r.intersects(lane), "%s: %s blocks the vehicle's way out" % [tag, (e[0] as Node).name])


## [reachable fraction, unreachable area m2] of the free floor (cells >= r from walls and boxes) from the door.
func _coverage(room: AABB, boxes: Array, door: Vector3, r: float, cell: float) -> Array:
	var g := _walk_grid(room, boxes, r, cell)
	var fl := _flood(g, room, _door_inner(room, door), cell)
	var gg: PackedByteArray = g["g"]
	var seen: PackedByteArray = fl["seen"]
	var free := 0
	var got := 0
	for k in gg.size():
		if gg[k] == 0:
			free += 1
			if seen[k] != 0:
				got += 1
	if free == 0:
		return [1.0, 0.0]
	return [float(got) / free, (free - got) * cell * cell]

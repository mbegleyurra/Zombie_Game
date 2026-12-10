extends SceneTree
## Furnished-room audit over the BAKED Dead Acres 2 world (scenes/world2/baked/buildings.tscn):
##   godot --headless --path . --script res://tests/a_world2_rooms.gd [-- /abs/report.md]
## For every room holder (Building/Furniture/F<floor>_<room>) counts the furniture pieces (direct children: wrappers
## and furniture loot containers) and checks each kind has its essential pieces (a bathroom has a toilet, a kitchen a
## fridge + stove/sink, a bedroom a bed ...). Prints per-kind stats, every room with <= 1 piece, and rooms missing an
## essential. Exit code 1 when any room is empty or misses an essential.

const ESSENTIAL := {
	"apartment_bathroom": [["Toilet"]],
	"apartment_kitchen": [["Fridge"], ["Stove", "KitchenSink"]],
	"house_kitchen": [["Fridge"], ["Stove", "KitchenSink"]],
	"farmhouse_kitchen": [["Fridge"], ["Stove", "KitchenSink"]],
	"apartment_bedroom": [["Bed", "BunkBed"]],
	"house_bedroom": [["Bed", "BunkBed"]],
	"farmhouse_bedroom": [["Bed", "BunkBed"]],
	"apartment_living": [["Sofa", "Armchair"]],
	"house_living": [["Sofa", "Armchair"]],
	"farmhouse_living": [["Sofa", "Armchair"]],
	"hotel_room": [["Bed"]],
	"hospital_ward": [["HospitalBed"]],
	"hospital_er": [["HospitalBed"]],
	"police_cells": [["CellBars"]],
	"police_armory": [["GunRack", "GunCabinet"]],
	"church_nave": [["Pew"], ["Altar"]],
	"diner": [["BoothBench", "BarStool"]],
	"grocery": [["ShelfUnit"], ["Checkout"]],
	"gas_shop": [["ShelfUnit", "WallShelf"], ["Checkout"]],
	"office": [["Desk"]],
	"police_office": [["Desk"]],
	"warehouse_floor": [["PalletRack", "Pallet"]],
	"barn": [["HayBale"]],
	"fire_station_bay": [["FireTruck", "DrivableVehicle"]],
	# Interiors2 dedicated kinds (each must get its own furnishing, not a generic / borrowed one)
	"public_wc": [["Toilet"], ["BathroomSink"]],
	"church_vestry": [["VestmentRack", "RobeCupboard"]],
	"hardware_store": [["ToolWall", "LumberRack"], ["Checkout"]],
	"police_briefing": [["Podium", "Whiteboard"], ["Chair"]],
	"fire_bunks": [["BunkBed", "Bed"], ["GearLockers", "Footlocker"]],
	"townhall_chamber": [["CouncilTable"]],
	"townhall_records": [["ArchiveShelf", "FilingCabinet"]],
	"townhall_reception": [["Counter"]],
	"commercial_kitchen": [["Range"], ["ReachInFridge", "ReachInFreezer"], ["PrepTable"]],
	"laundry": [["WashingMachine"], ["Dryer"]],
	"staff_room": [["CoffeeMachine", "Kettle"], ["Fridge"]],
	# run 4 kinds
	"bookstore": [["Bookcase"], ["BookTable", "GiftDisplay"], ["Checkout"]],
	"bank_hall": [["TellerCounter"], ["QueueBarrier"], ["Desk"]],
	"bank_vault": [["VaultDoor"], ["DepositBoxes"]],
	"liquor_store": [["BottleShelf", "BottleRack"], ["DrinksCooler"], ["Checkout"]],
	"storeroom": [["MetalShelving"]],
	"kiosk": [["Checkout"]],
	"machine_shed": [["Plough", "DiscHarrow"], ["Workbench"], ["FuelDrum"], ["TractorTyre"]],
	"small_bathroom": [["Toilet"], ["BathroomSink"], ["Shower"]],
}

## Pieces a kind must NOT have (the tester's run-4 "wrong shop contents" list).
const FORBIDDEN := {
	"storeroom": ["Checkout"], "bookstore": ["ShelfUnit", "DrinksCooler"], "bank_hall": ["ShelfUnit", "Checkout"],
	"bank_vault": ["Checkout", "ShelfUnit"], "liquor_store": ["ShelfUnit", "CoffeeMachine"],
	"machine_shed": ["HayBale", "StallPartition", "Bucket"], "small_bathroom": ["Bathtub", "WashingMachine"],
}

## per room-holder name (detached garages park a car)
## (the library's parked vehicles are baked as drivable cars in vehicles.tscn: "DrivableVehicle" = one stands in the room)
const ESSENTIAL_ROOM := {"F0_garage": [["Car", "DrivableVehicle"]]}

var report: PackedStringArray = []


func out(s: String) -> void:
	print(s)
	report.append(s)


func _initialize() -> void:
	var root: Node = (load("res://scenes/world2/baked/buildings.tscn") as PackedScene).instantiate()
	var vroot: Node = (load("res://scenes/world2/baked/vehicles.tscn") as PackedScene).instantiate()
	var indoor_cars: Array = []
	for c in vroot.find_children("*", "VehicleBody3D", true, false):
		if c.has_meta("indoor"):
			indoor_cars.append([str(c.get_meta("room", "")), (c as Node3D).position])
	var per_kind := {}
	var thin: Array = []
	var missing: Array = []
	var sparse: Array = []
	var total := 0
	for b in root.find_children("*", "Node3D", true, false):
		if not b.has_meta("rooms"):
			continue
		var furn: Node = b.get_node_or_null("Furniture")
		var kinds := {}
		for r in b.get_meta("rooms"):
			kinds[("F%d_" % int(r["f"])) + str(r["name"]).replace(" ", "_")] = r
		if furn == null:
			continue
		for h in furn.get_children():
			var r: Dictionary = kinds.get(str(h.name), {})
			var kind: String = str(r.get("kind", "?"))
			var labels := {}
			var n := 0
			for w in h.get_children():
				n += 1
				labels[str(w.name).rstrip("0123456789").trim_suffix("_")] = true
			for ic in indoor_cars:
				if str(ic[0]) == str(h.name):
					var lp: Vector3 = (b as Node3D).transform.affine_inverse() * (ic[1] as Vector3)
					var fp: Vector2 = b.get_meta("footprint", Vector2.ZERO)
					var bt: Transform3D = (b as Node3D).transform
					var par: Node = b.get_parent()
					while par != null and par is Node3D:
						bt = (par as Node3D).transform * bt
						par = par.get_parent()
					lp = bt.affine_inverse() * (ic[1] as Vector3)
					if absf(lp.x) < fp.x * 0.5 and absf(lp.z) < fp.y * 0.5:
						labels["DrivableVehicle"] = true
						n += 1
			total += 1
			var d: Dictionary = per_kind.get(kind, {"rooms": 0, "pieces": 0, "min": 9999, "max": 0, "le1": 0})
			d["rooms"] += 1
			d["pieces"] += n
			d["min"] = mini(int(d["min"]), n)
			d["max"] = maxi(int(d["max"]), n)
			var aabb: AABB = r.get("aabb", AABB())
			var tag := "%s/%s (%s %.1fx%.1f m, %d doors)" % [b.name, h.name, kind, aabb.size.x, aabb.size.z, (r.get("doors", []) as Array).size()]
			if n >= 2 and n <= 3:
				sparse.append("%s: %d pieces %s" % [tag, n, str(labels.keys())])
			if n <= 1:
				d["le1"] += 1
				thin.append("%s: %d piece(s) %s" % [tag, n, str(labels.keys())])
			per_kind[kind] = d
			for bad in FORBIDDEN.get(kind, []):
				if labels.has(bad):
					missing.append("%s has a forbidden %s" % [tag, bad])
			for need in ESSENTIAL.get(kind, []) + ESSENTIAL_ROOM.get(str(h.name), []):
				var ok := false
				for lab in need:
					if labels.has(lab):
						ok = true
				if not ok:
					missing.append("%s lacks %s (has %s)" % [tag, "/".join(need), ", ".join(labels.keys())])
	out("# World2 furnished-room audit")
	out("")
	out("rooms furnished: %d" % total)
	out("")
	out("| kind | rooms | avg pieces | min | max | rooms with <=1 piece |")
	out("|---|---|---|---|---|---|")
	var ks: Array = per_kind.keys()
	ks.sort()
	for k in ks:
		var d: Dictionary = per_kind[k]
		out("| %s | %d | %.1f | %d | %d | %d |" % [k, d["rooms"], float(d["pieces"]) / float(d["rooms"]), d["min"], d["max"], d["le1"]])
	out("")
	out("rooms with 0 or 1 piece: %d" % thin.size())
	for t in thin:
		out("- " + t)
	out("sparse rooms (2-3 pieces, informational): %d" % sparse.size())
	for t in sparse:
		out("- " + t)
	out("rooms missing an essential piece or holding a forbidden one: %d" % missing.size())
	for m in missing:
		out("- " + m)
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		var f := FileAccess.open(args[0], FileAccess.WRITE)
		f.store_string("\n".join(report) + "\n")
		f.close()
	root.free()
	vroot.free()
	quit(1 if thin.size() > 0 or missing.size() > 0 else 0)

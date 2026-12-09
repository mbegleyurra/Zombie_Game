extends SceneTree
## scratch probe: furnish kinds in a medium room (doors S centre / +N), print the pieces
const I = preload("res://tools/worldgen2/interiors.gd")
const ROOMS := {
	"public_wc": Vector3(3.6, 2.7, 4.0), "church_vestry": Vector3(4.0, 3.0, 4.5), "hardware_store": Vector3(10.0, 3.5, 12.0),
	"police_briefing": Vector3(6.0, 2.8, 8.0), "fire_bunks": Vector3(6.0, 2.8, 7.0), "townhall_chamber": Vector3(9.0, 4.0, 12.0),
	"townhall_records": Vector3(6.0, 2.8, 7.0), "townhall_reception": Vector3(7.0, 3.0, 7.0), "commercial_kitchen": Vector3(5.0, 2.8, 6.0),
	"laundry": Vector3(4.5, 2.7, 5.0), "staff_room": Vector3(4.5, 2.7, 5.0), "garage": Vector3(5.5, 3.0, 7.0),
	"fire_station_bay": Vector3(10.0, 6.0, 14.0), "barn": Vector3(10.0, 6.0, 14.0), "office": Vector3(7.0, 2.8, 8.0),
	"apartment_bedroom": Vector3(3.6, 2.7, 4.0), "house_bedroom": Vector3(2.6, 2.6, 3.0), "house_living": Vector3(5.0, 2.7, 5.5),
}

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var kinds: Array = args if args.size() > 0 else ROOMS.keys()
	for kind in kinds:
		var sz: Vector3 = ROOMS.get(kind, Vector3(5, 2.8, 5))
		for doors in [[Vector3(sz.x * 0.5, 0, sz.z)], [Vector3(sz.x * 0.3, 0, 0.0), Vector3(sz.x * 0.7, 0, sz.z)]]:
			var root := Node3D.new()
			get_root().add_child(root)
			var t0 := Time.get_ticks_msec()
			var res: Dictionary = I.furnish(root, kind, AABB(Vector3.ZERO, sz), doors, 7)
			var counts := {}
			for w in root.get_children():
				var l := str(w.name).rsplit("_", true, 1)[0]
				counts[l] = int(counts.get(l, 0)) + 1
			print("%s %s doors=%d %dms: %s" % [kind, str(sz), doors.size(), Time.get_ticks_msec() - t0, str(counts)])
			if res.get("vehicles", []).size() > 0:
				print("   vehicles: ", res["vehicles"])
			root.free()
	I.clear_cache()
	quit()

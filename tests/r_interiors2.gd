extends SceneTree
## Builds the Interiors2 gallery (every room kind furnished inside an open-top room: floor + walls with door gaps),
## saves it as res://scenes/world2/interiors_showcase.tscn for the owner to inspect in the editor, and renders every
## kind from above-oblique and from eye level at the main door.
## xvfb-run -a -s '-screen 0 1280x720x24' godot --path . --script res://tests/r_interiors2.gd -- /abs/outdir [kind ...]
## (pass kinds to render only those; the scene is only saved when rendering all kinds)

const Interiors = preload("res://tools/worldgen2/interiors.gd")
const Prims = preload("res://tools/worldgen2/interiors/prims.gd")
const SCENE_PATH := "res://scenes/world2/interiors_showcase.tscn"

## kind -> [size, doors (fractions: [wall, t])]   wall: S/N/W/E, t = 0..1 along x (N/S) or z (W/E)
const ROOMS := {
	"apartment_living": [Vector3(4.6, 2.7, 5.2), [["S", 0.3]]],
	"apartment_kitchen": [Vector3(3.6, 2.7, 4.2), [["S", 0.75]]],
	"apartment_bedroom": [Vector3(3.6, 2.7, 4.0), [["S", 0.8]]],
	"apartment_bathroom": [Vector3(2.6, 2.6, 3.0), [["S", 0.7]]],
	"hotel_lobby": [Vector3(10.0, 3.6, 10.0), [["S", 0.5], ["N", 0.2]]],
	"hotel_room": [Vector3(4.0, 2.7, 6.0), [["S", 0.8]]],
	"hotel_corridor": [Vector3(2.2, 2.7, 16.0), [["S", 0.5], ["N", 0.5], ["W", 0.3], ["E", 0.55]]],
	"police_office": [Vector3(6.0, 2.8, 7.0), [["S", 0.5]]],
	"police_cells": [Vector3(8.0, 2.8, 5.5), [["S", 0.2]]],
	"police_armory": [Vector3(4.0, 2.7, 5.0), [["S", 0.5]]],
	"police_lobby": [Vector3(6.0, 3.0, 7.0), [["S", 0.5], ["W", 0.3]]],
	"hospital_ward": [Vector3(7.0, 3.0, 12.0), [["S", 0.5]]],
	"hospital_er": [Vector3(7.5, 3.0, 9.0), [["S", 0.5]]],
	"hospital_reception": [Vector3(8.0, 3.0, 8.0), [["S", 0.5], ["N", 0.75]]],
	"hospital_pharmacy": [Vector3(5.0, 2.8, 6.0), [["S", 0.3]]],
	"warehouse_floor": [Vector3(18.0, 7.0, 26.0), [["S", 0.5], ["W", 0.85]]],
	"warehouse_office": [Vector3(4.5, 2.8, 5.0), [["S", 0.3]]],
	"gas_shop": [Vector3(9.0, 3.2, 8.0), [["S", 0.3]]],
	"grocery": [Vector3(16.0, 4.0, 14.0), [["S", 0.5]]],
	"diner": [Vector3(11.0, 3.2, 8.0), [["S", 0.5]]],
	"church_nave": [Vector3(10.0, 6.0, 16.0), [["S", 0.5]]],
	"farmhouse_living": [Vector3(5.0, 2.8, 5.5), [["S", 0.25]]],
	"farmhouse_kitchen": [Vector3(4.2, 2.8, 4.8), [["S", 0.3]]],
	"farmhouse_bedroom": [Vector3(3.8, 2.7, 4.2), [["S", 0.8]]],
	"barn": [Vector3(10.0, 6.0, 14.0), [["S", 0.5]]],
	"house_living": [Vector3(5.0, 2.7, 5.5), [["S", 0.7]]],
	"house_kitchen": [Vector3(4.0, 2.7, 4.5), [["S", 0.25]]],
	"house_bedroom": [Vector3(3.8, 2.7, 4.2), [["S", 0.2]]],
	"garage": [Vector3(5.5, 3.0, 7.0), [["S", 0.5], ["E", 0.8]]],
	"fire_station_bay": [Vector3(10.0, 6.0, 14.0), [["S", 0.3], ["S", 0.75]]],
	"office": [Vector3(7.0, 2.8, 8.0), [["S", 0.5]]],
	"store_generic": [Vector3(7.0, 3.2, 8.0), [["S", 0.5]]],
	"unknown_kind": [Vector3(5.0, 2.8, 5.0), [["S", 0.5]]],
	"public_wc": [Vector3(3.6, 2.7, 4.0), [["S", 0.75]]],
	"church_vestry": [Vector3(4.0, 3.0, 4.5), [["S", 0.3]]],
	"hardware_store": [Vector3(10.0, 3.5, 12.0), [["S", 0.5]]],
	"police_briefing": [Vector3(6.0, 2.8, 8.0), [["S", 0.3]]],
	"fire_bunks": [Vector3(6.0, 2.8, 7.0), [["S", 0.5]]],
	"townhall_chamber": [Vector3(9.0, 4.0, 12.0), [["S", 0.5]]],
	"townhall_records": [Vector3(6.0, 2.8, 7.0), [["S", 0.3]]],
	"townhall_reception": [Vector3(7.0, 3.0, 7.0), [["S", 0.5], ["N", 0.2]]],
	"commercial_kitchen": [Vector3(5.0, 2.8, 6.0), [["S", 0.3]]],
	"laundry": [Vector3(4.5, 2.7, 5.0), [["S", 0.3]]],
	"staff_room": [Vector3(4.5, 2.7, 5.0), [["S", 0.3]]],
}

var out_dir := "/tmp/interiors2"
var only: Array = []


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out_dir = args[0]
	for i in range(1, args.size()):
		only.append(args[i])
	DirAccess.make_dir_recursive_absolute(out_dir)
	_run.call_deferred()


func _door_pos(sz: Vector3, d: Array) -> Vector3:
	var t: float = d[1]
	match str(d[0]):
		"S":
			return Vector3(sz.x * t, 0, sz.z)
		"N":
			return Vector3(sz.x * t, 0, 0)
		"W":
			return Vector3(0, 0, sz.z * t)
	return Vector3(sz.x, 0, sz.z * t)


static var _wall_mat: StandardMaterial3D
static var _floor_mat: StandardMaterial3D


func _wall(parent: Node3D, owner_node: Node, a: Vector3, b: Vector3, h: float, door_ts: Array, door_w: float) -> void:
	# wall segment from a to b (on the floor), 0.15 m thick, outside the room; gaps at door_ts (metres along a->b)
	var L := a.distance_to(b)
	var dir := (b - a).normalized()
	var cuts: Array = [0.0]
	var sorted: Array = door_ts.duplicate()
	sorted.sort()
	for t in sorted:
		cuts.append(maxf(0.0, t - door_w * 0.5))
		cuts.append(minf(L, t + door_w * 0.5))
	cuts.append(L)
	var outward := Vector3(dir.z, 0, -dir.x)
	for i in range(0, cuts.size(), 2):
		var s0: float = cuts[i]
		var s1: float = cuts[i + 1]
		if s1 - s0 < 0.02:
			continue
		var mi := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(s1 - s0 + (0.3 if i == 0 or i == cuts.size() - 2 else 0.0), h, 0.15)
		mi.mesh = bm
		mi.material_override = _wall_mat
		var mid := a + dir * ((s0 + s1) * 0.5) + outward * 0.075 + Vector3(0, h * 0.5, 0)
		mi.position = mid
		mi.rotation.y = atan2(-dir.z, dir.x)
		mi.name = "Wall"
		parent.add_child(mi)
		mi.owner = owner_node
	# lintel over each door
	for t in sorted:
		if h > 2.2:
			var mi := MeshInstance3D.new()
			var bm := BoxMesh.new()
			bm.size = Vector3(door_w, h - 2.1, 0.15)
			mi.mesh = bm
			mi.material_override = _wall_mat
			mi.position = a + dir * t + outward * 0.075 + Vector3(0, 2.1 + (h - 2.1) * 0.5, 0)
			mi.rotation.y = atan2(-dir.z, dir.x)
			mi.name = "Lintel"
			parent.add_child(mi)
			mi.owner = owner_node


func _run() -> void:
	_wall_mat = StandardMaterial3D.new()
	_wall_mat.albedo_color = Color(0.62, 0.6, 0.56)
	_floor_mat = StandardMaterial3D.new()
	_floor_mat.albedo_color = Color(0.5, 0.47, 0.43)
	var scene_root := Node3D.new()
	scene_root.name = "InteriorsShowcase"
	get_root().add_child(scene_root)
	var env := WorldEnvironment.new()
	env.name = "Env"
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color(0.55, 0.62, 0.7)
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color(0.45, 0.47, 0.52)
	env.environment.ambient_light_energy = 0.6
	scene_root.add_child(env)
	env.owner = scene_root
	var sun := DirectionalLight3D.new()
	sun.name = "Sun"
	sun.rotation_degrees = Vector3(-58, 35, 0)
	sun.light_energy = 0.8
	sun.shadow_enabled = true
	scene_root.add_child(sun)
	sun.owner = scene_root
	var kinds: Array = ROOMS.keys()
	if not only.is_empty():
		kinds = only
	# lay rooms out in rows, max row width 60 m
	var cursor := Vector3.ZERO
	var row_depth := 0.0
	var infos: Array = []
	for kind in kinds:
		var spec: Array = ROOMS[kind]
		var sz: Vector3 = spec[0]
		if cursor.x + sz.x > 60.0:
			cursor.x = 0.0
			cursor.z += row_depth + 6.0
			row_depth = 0.0
		var holder := Node3D.new()
		holder.name = "Room_" + str(kind)
		holder.position = cursor
		scene_root.add_child(holder)
		holder.owner = scene_root
		var furn := Node3D.new()
		furn.name = "Furniture"
		holder.add_child(furn)
		furn.owner = scene_root
		# floor + walls (room interior is AABB(0, sz) in holder space)
		var fl := MeshInstance3D.new()
		var fm := BoxMesh.new()
		fm.size = Vector3(sz.x + 0.3, 0.1, sz.z + 0.3)
		fl.mesh = fm
		fl.material_override = _floor_mat
		fl.position = Vector3(sz.x * 0.5, -0.05, sz.z * 0.5)
		fl.name = "Floor"
		holder.add_child(fl)
		fl.owner = scene_root
		var doors: Array = []
		var by_wall := {"N": [], "S": [], "W": [], "E": []}
		for d in spec[1]:
			doors.append(_door_pos(sz, d))
			var t: float = d[1]
			match str(d[0]):
				"N":
					by_wall["N"].append(t * sz.x)
				"S":
					by_wall["S"].append((1.0 - t) * sz.x)
				"W":
					by_wall["W"].append((1.0 - t) * sz.z)
				"E":
					by_wall["E"].append(t * sz.z)
		var dw := 1.0 if kind != "warehouse_floor" and kind != "garage" and kind != "fire_station_bay" and kind != "barn" else 1.0
		_wall(holder, scene_root, Vector3(0, 0, 0), Vector3(sz.x, 0, 0), sz.y, by_wall["N"], dw)
		_wall(holder, scene_root, Vector3(sz.x, 0, 0), Vector3(sz.x, 0, sz.z), sz.y, by_wall["E"], dw)
		_wall(holder, scene_root, Vector3(sz.x, 0, sz.z), Vector3(0, 0, sz.z), sz.y, by_wall["S"], dw)
		_wall(holder, scene_root, Vector3(0, 0, sz.z), Vector3(0, 0, 0), sz.y, by_wall["W"], dw)
		var lbl := Label3D.new()
		lbl.text = str(kind)
		lbl.font_size = 96
		lbl.pixel_size = 0.01
		lbl.position = Vector3(sz.x * 0.5, 0.05, sz.z + 1.2)
		lbl.rotation_degrees = Vector3(-90, 0, 0)
		lbl.name = "Label"
		holder.add_child(lbl)
		lbl.owner = scene_root
		var t0 := Time.get_ticks_msec()
		var res: Dictionary = Interiors.furnish(furn, str(kind), AABB(Vector3.ZERO, sz), doors, 7)
		print("%-20s %3d pieces  %d containers  %d items  %d vehicles  %d ms" % [kind, furn.get_child_count(), res["loot_containers"].size(), res["loot_items"].size(), res.get("vehicles", []).size(), Time.get_ticks_msec() - t0])
		# vehicles come back as data (the world generator spawns drivable cars there): show the reserved spot as a
		# translucent box with its kind, nose marked by a small block
		var vi := 0
		for v in res.get("vehicles", []):
			var vs: Vector3 = v["size"]
			var spot := MeshInstance3D.new()
			var bm := BoxMesh.new()
			bm.size = vs
			spot.mesh = bm
			var vm := StandardMaterial3D.new()
			vm.albedo_color = Color(0.2, 0.6, 1.0, 0.35)
			vm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			spot.material_override = vm
			spot.position = (v["pos"] as Vector3) + Vector3(0, vs.y * 0.5, 0)
			spot.rotation.y = float(v["yaw"])
			spot.name = "VehicleSpot_%d" % vi
			holder.add_child(spot)
			spot.owner = scene_root
			var nose := MeshInstance3D.new()
			var nb := BoxMesh.new()
			nb.size = Vector3(vs.x * 0.6, 0.3, 0.3)
			nose.mesh = nb
			nose.position = Vector3(0, vs.y * 0.5 - 0.15, vs.z * 0.5 - 0.15)
			nose.name = "Nose"
			spot.add_child(nose)
			nose.owner = scene_root
			var vl := Label3D.new()
			vl.text = "%s (drivable)" % str(v["kind"])
			vl.font_size = 64
			vl.pixel_size = 0.01
			vl.billboard = BaseMaterial3D.BILLBOARD_ENABLED
			vl.position = Vector3(0, vs.y * 0.5 + 0.4, 0)
			vl.name = "Label"
			spot.add_child(vl)
			vl.owner = scene_root
			vi += 1
		# mark loot containers / items with small markers so the owner sees them in the editor (meta only, invisible)
		furn.set_meta("loot", res)
		var names: Array = []
		for w in furn.get_children():
			names.append(str(w.name))
		print("   ", ", ".join(names))
		infos.append([kind, holder, sz, doors])
		cursor.x += sz.x + 6.0
		row_depth = maxf(row_depth, sz.z)
	if only.is_empty():
		var ps := PackedScene.new()
		var err := ps.pack(scene_root)
		if err == OK:
			DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://scenes/world2"))
			err = ResourceSaver.save(ps, SCENE_PATH)
		print("SAVED scene ", SCENE_PATH, " err=", err)
	var cam := Camera3D.new()
	get_root().add_child(cam)
	cam.current = true
	cam.far = 400.0
	for info in infos:
		var kind: String = info[0]
		var holder: Node3D = info[1]
		var sz: Vector3 = info[2]
		var doors: Array = info[3]
		var base := holder.position
		var c := base + Vector3(sz.x * 0.5, 0.0, sz.z * 0.5)
		var m := maxf(sz.x, sz.z)
		cam.fov = 55.0
		cam.position = c + Vector3(-sz.x * 0.15, m * 1.05 + 1.5, sz.z * 0.35 + m * 0.3)
		cam.look_at(c + Vector3(0, 0.3, 0), Vector3.UP)
		await _snap("%s_top" % kind)
		# eye level from just inside the main door, looking across the room
		var d: Vector3 = doors[0]
		var inn := Vector3(clampf(d.x, 0.0, sz.x), 0, clampf(d.z, 0.0, sz.z))
		var n := Vector3.ZERO
		if absf(d.z - sz.z) < 0.01:
			n = Vector3(0, 0, -1)
		elif absf(d.z) < 0.01:
			n = Vector3(0, 0, 1)
		elif absf(d.x) < 0.01:
			n = Vector3(1, 0, 0)
		else:
			n = Vector3(-1, 0, 0)
		cam.fov = 75.0
		cam.position = base + inn + n * 0.35 + Vector3(0, 1.6, 0)
		var target := base + inn + n * maxf(sz.z, sz.x) + Vector3(0, 1.0, 0)
		target = Vector3(clampf(target.x, base.x + 0.5, base.x + sz.x - 0.5), base.y + 0.9, clampf(target.z, base.z + 0.5, base.z + sz.z - 0.5))
		cam.look_at(target, Vector3.UP)
		await _snap("%s_eye" % kind)
		# side view: from the middle of the west wall at chest height across the room (orientation check)
		cam.fov = 70.0
		cam.position = base + Vector3(0.3, 1.5, sz.z * 0.5)
		cam.look_at(base + Vector3(sz.x, 0.6, sz.z * 0.5), Vector3.UP)
		await _snap("%s_side" % kind)
		if kind == "church_nave":
			# from the sanctuary looking back at the congregation: pews must show their seats
			cam.position = base + Vector3(sz.x * 0.5 + 1.2, 1.4, 2.8)
			cam.look_at(base + Vector3(sz.x * 0.5 + 1.2, 0.5, sz.z * 0.6), Vector3.UP)
			await _snap("%s_from_altar" % kind)
	Interiors.clear_cache()
	quit()


func _snap(name: String) -> void:
	for _i in 4:
		await process_frame
	var img := get_root().get_viewport().get_texture().get_image()
	img.save_png("%s/%s.png" % [out_dir, name])

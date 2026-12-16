extends SceneTree
## Bakes the Dead Acres 2 world into editable scenes (single command):
##   godot --headless --path . --script res://tools/bake_world2.gd
## Runs the deterministic generator (tools/worldgen2/gen_world2.gd; interiors via tools/worldgen2/interiors.gd when
## present, else the built-in fallback furnisher) and writes:
##   scenes/world2/baked/{terrain,roads,buildings,vegetation,props,vehicles,markers}.tscn
##   scenes/world2/baked/res/  meshes, collision shapes, materials, heightmap.res, groundmap.res, bake_manifest.json
##   scenes/world2/world2.tscn root (instances the sub-scenes + DayNight)
## Re-baking OVERWRITES hand edits in those scenes (see scenes/world2/BAKE_NOTES.md).

const Gen = preload("res://tools/worldgen2/gen_world2.gd")
const Kit = preload("res://tools/worldgen2/w2_kit.gd")
const Terrain2 = preload("res://scripts/world2/terrain2.gd")
const VehicleScript = preload("res://scripts/vehicles/vehicle.gd")
const LootContainer = preload("res://scripts/world/loot_container.gd")
const LootItem = preload("res://scripts/world/loot_item.gd")
const GunLoot = preload("res://scripts/world/gun_loot.gd")
## Output paths / world id (tools/bake_world3.gd extends this script and points them at scenes/world3/).
var OUT := "res://scenes/world2/baked/"
var RES := "res://scenes/world2/baked/res/"
var ROOT_SCENE := "res://scenes/world2/world2.tscn"
var WORLD_ID := 2
var gen_script: Script = Gen
const SCENES := ["Terrain", "Roads", "Buildings", "Vegetation", "Props", "Vehicles", "Markers"]

var gen
var ctx
var counts := {}


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var t0 := Time.get_ticks_msec()
	Kit.RES = RES
	_clean()
	gen = gen_script.new()
	ctx = gen.generate()
	print("[Bake2] generated in %d ms" % (Time.get_ticks_msec() - t0))
	_vehicles()
	_markers()
	var terrain: Node3D = ctx.roots["Terrain"]
	terrain.set_script(Terrain2)
	terrain.set("data_dir", RES)   # (the default for world2: not saved)
	_heightmap()
	for n in SCENES:
		var root: Node3D = ctx.roots[n]
		_own(root, root)
		counts[n] = _count(root)
		var ps := PackedScene.new()
		var err := ps.pack(root)
		if err != OK:
			push_error("[Bake2] pack %s failed: %d" % [n, err])
			quit(1)
			return
		err = ResourceSaver.save(ps, OUT + n.to_lower() + ".tscn")
		if err != OK:
			push_error("[Bake2] save %s failed: %d" % [n, err])
			quit(1)
			return
		print("[Bake2] saved %s (%d nodes)" % [n, counts[n]])
	_save_root()
	_manifest(Time.get_ticks_msec() - t0)
	for n in SCENES:
		(ctx.roots[n] as Node).free()
	if ctx.interiors != null:
		ctx.interiors.call("clear_cache")
	print("[Bake2] done in %d ms" % (Time.get_ticks_msec() - t0))
	quit(0)


func _clean() -> void:
	DirAccess.make_dir_recursive_absolute(RES)
	for sub in ["", "meshes/", "shapes/", "mats/"]:
		var d := DirAccess.open(RES + sub)
		if d == null:
			continue
		for f in d.get_files():
			if f.ends_with(".res") or f.ends_with(".tres") or f.ends_with(".json"):
				d.remove(f)
	var o := DirAccess.open(OUT)
	if o != null:
		for f in o.get_files():
			if f.ends_with(".tscn"):
				o.remove(f)
	Kit.reset()


func _own(n: Node, root: Node) -> void:
	for ch in n.get_children():
		ch.owner = root
		if ch.scene_file_path == "":
			_own(ch, root)


func _count(n: Node) -> int:
	var c := 1
	for ch in n.get_children():
		c += _count(ch)
	return c


# ------------------------------------------------------------------ vehicles / markers

func _vehicles() -> void:
	var cars: Node3D = ctx.roots["Cars"]
	var i := 0
	for v in ctx.vehicles:
		var car := VehicleBody3D.new()
		car.set_script(VehicleScript)
		car.name = "Car_%d" % i
		car.set("kind", str(v["kind"]))
		car.transform = Transform3D(Basis(Vector3.UP, float(v["yaw"])), v["pos"])
		car.center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
		car.center_of_mass = Vector3(0, 0.25, 0)
		car.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
		car.linear_damp = 0.05
		car.angular_damp = 0.6
		car.brake = 25.0
		car.add_to_group("vehicles", true)
		if str(v.get("indoor", "")) != "":
			# parked inside a garage / fire bay / barn by the interiors library (was a static prop)
			car.set_meta("indoor", str(v["indoor"]))
			car.set_meta("room", str(v.get("room", "")))
		cars.add_child(car)
		i += 1


func _marker(parent: Node3D, nm: String, pos: Vector3, yaw: float, group: String, meta: Dictionary) -> Marker3D:
	var m := Marker3D.new()
	m.name = nm
	m.transform = Transform3D(Basis(Vector3.UP, yaw), pos)
	m.add_to_group(group, true)
	for k in meta:
		m.set_meta(k, meta[k])
	parent.add_child(m)
	return m


func _group(parent: Node3D, nm: String) -> Node3D:
	var g := Node3D.new()
	g.name = nm
	parent.add_child(g)
	return g


func _markers() -> void:
	var mk: Node3D = ctx.roots["Markers"]
	var ps := _group(mk, "PlayerSpawns")
	for i in ctx.player_spawns.size():
		_marker(ps, "PlayerSpawn_%d" % i, ctx.player_spawns[i], PI * 0.75, "player_spawn", {"slot": i})
	var lg := _group(mk, "Locations")
	for l in ctx.locations:
		_marker(lg, "%s_%d" % [l["type"], l["id"]], l["pos"], float(l["rot"]), "location",
			{"id": int(l["id"]), "type": str(l["type"]), "name": str(l["name"]), "radius": float(l["radius"])})
	var zg := _group(mk, "ZombieSpawns")
	for i in ctx.zombie_spawns.size():
		var z: Dictionary = ctx.zombie_spawns[i]
		_marker(zg, "Zombie_%03d" % i, z["pos"], float(z["yaw"]), "zombie_spawn", {"index": i, "roll": float(z["roll"]), "variant_seed": int(z["seed"])})
	var vg := _group(mk, "VehicleSpawns")
	var cars: Array = (ctx.roots["Cars"] as Node3D).get_children()
	for car in cars:
		_marker(vg, String(car.name), (car as Node3D).position, (car as Node3D).rotation.y, "vehicle_spawn", {"kind": str(car.get("kind"))})
	# loot: ids 1..N, containers first
	var lid := 0
	var cg := _group(mk, "LootContainers")
	for c in ctx.containers:
		lid += 1
		var node: StaticBody3D = c.get("node") as StaticBody3D
		if node != null:
			# furniture piece adopted as the container (lives in buildings.tscn under Furniture/<room>): its own model
			# is the visual, so no setup() / stand-in model
			node.loot_id = lid
			node.kind = str(c["kind"]) if LootContainer.KINDS.has(str(c["kind"])) else "crate"
			node.table = ctx.classic_table(str(c["table"]))
			node.contents = (c["contents"] as Array).duplicate(true)
			# a gun rolled into a piece that would not keep one (fridge, dresser ...) is stripped at runtime (GunLoot):
			# re-roll a piece that would end up empty that way, so every container holds something
			var room_k: String = str(node.get_meta("interior_kind", ""))
			if GunLoot.adjust(node.contents, -1, node.table, node.kind, room_k, str(node.get("label"))).is_empty():
				var rr := RandomNumberGenerator.new()
				rr.seed = hash("w2_reroll|%d" % lid)
				var got: Array = []
				for _t in 12:
					got = GunLoot.adjust(ctx.roll(str(c["table"]), rr), -1, node.table, node.kind, room_k, str(node.get("label")))
					if not got.is_empty():
						break
				node.contents = got if not got.is_empty() else [{"id": "scrap", "count": 1}]
				counts["containers_rerolled"] = int(counts.get("containers_rerolled", 0)) + 1
			counts["furniture_containers"] = int(counts.get("furniture_containers", 0)) + 1
		else:
			node = LootContainer.new()
			node.contents = (c["contents"] as Array).duplicate(true)
			node.setup(lid, str(c["kind"]), ctx.classic_table(str(c["table"])), 0)
			node.transform = Transform3D(Basis(Vector3.UP, float(c["yaw"])), c["pos"])
			cg.add_child(node)
		node.set_meta("location", str(c["loc"]))
		node.set_meta("w2_table", str(c["table"]))
	var ig := _group(mk, "GroundLoot")
	for it in ctx.items:
		lid += 1
		var item: StaticBody3D = LootItem.create(str(it["item"]), int(it["count"]), lid)
		item.position = it["pos"]
		ig.add_child(item)
	# world-level data the runtime reads from the Markers root
	var roads: Array = []
	for r in gen.road_segs:
		roads.append([float(r[0]), float(r[1]), float(r[2]), float(r[3])])
	mk.set_meta("roads", roads)
	mk.set_meta("flats", [])
	mk.set_meta("spawn_center", gen.spawn_center)
	mk.set_meta("hand_footprints", ctx.footprints)
	mk.set_meta("footprints_exact", true)
	mk.set_meta("world_id", WORLD_ID)
	mk.set_meta("door_zones", ctx.door_zones)
	mk.set_meta("boundary", Rect2(-Gen.WALL, -Gen.WALL, Gen.WALL * 2.0, Gen.WALL * 2.0))
	counts["loot_containers"] = ctx.containers.size()
	counts["ground_loot"] = ctx.items.size()


# ------------------------------------------------------------------ height / ground maps

func _heightmap() -> void:
	var n: int = int(Gen.HALF * 2.0 / Gen.STEP) + 1
	var img := Image.create(n, n, false, Image.FORMAT_RF)
	var hmin := INF
	var hmax := -INF
	for j in n:
		for i in n:
			var h: float = gen.height(-Gen.HALF + i * Gen.STEP, -Gen.HALF + j * Gen.STEP)
			img.set_pixel(i, j, Color(h, 0, 0))
			hmin = minf(hmin, h)
			hmax = maxf(hmax, h)
	img.set_meta("origin", Vector2(-Gen.HALF, -Gen.HALF))
	img.set_meta("cell", Gen.STEP)
	img.set_meta("size", n)
	ResourceSaver.save(img, RES + "heightmap.res", ResourceSaver.FLAG_COMPRESS)
	counts["height_min"] = hmin
	counts["height_max"] = hmax
	# ground tint: forest density in alpha from the woods (for the map), RGB from what the generator painted
	var gimg: Image = ctx.ground
	for t in ctx.roots["Forest"].get_children():
		if str(t.get_meta("kind", "")) != "tree":
			continue
		var p: Vector3 = (t as Node3D).position
		var gi: int = int(round((p.x + Gen.HALF) / Gen.STEP))
		var gj: int = int(round((p.z + Gen.HALF) / Gen.STEP))
		for dj in range(-2, 3):
			for di in range(-2, 3):
				var x: int = gi + di
				var y: int = gj + dj
				if x >= 0 and y >= 0 and x < gimg.get_width() and y < gimg.get_height():
					var c := gimg.get_pixel(x, y)
					gimg.set_pixel(x, y, Color(c.r, c.g, c.b, maxf(c.a, 0.6)))
	# hillshade baked into the map tint (light from the north-west, like a printed topo map): the M map and the
	# minimap show the relief; flat ground keeps its colour
	var cell: float = float(ctx.GROUND_CELL)
	var light := Vector3(-0.55, 0.62, -0.55).normalized()
	for y in gimg.get_height():
		for x in gimg.get_width():
			var wx: float = -Gen.HALF + float(x) * cell
			var wz: float = -Gen.HALF + float(y) * cell
			var hx: float = gen.height(wx + cell, wz) - gen.height(wx - cell, wz)
			var hz: float = gen.height(wx, wz + cell) - gen.height(wx, wz - cell)
			var nrm := Vector3(-hx, 2.0 * cell, -hz).normalized()
			var shade: float = clampf(1.0 + (nrm.dot(light) - Vector3.UP.dot(light)) * 1.7, 0.74, 1.2)
			var c3 := gimg.get_pixel(x, y)
			gimg.set_pixel(x, y, Color(minf(c3.r * shade, 1.0), minf(c3.g * shade, 1.0), minf(c3.b * shade, 1.0), c3.a))
	# untouched pixels: grass colour with zero forest density
	for y in gimg.get_height():
		for x in gimg.get_width():
			var c2 := gimg.get_pixel(x, y)
			if c2.a <= 0.0:
				gimg.set_pixel(x, y, Color(c2.r, c2.g, c2.b, 0.5 / 255.0 + 0.0))
	ResourceSaver.save(gimg, RES + "groundmap.res", ResourceSaver.FLAG_COMPRESS)


# ------------------------------------------------------------------ root scene + manifest

func _save_root() -> void:
	var lines: PackedStringArray = ["[gd_scene format=3]", ""]
	var i := 1
	for n in SCENES:
		lines.append('[ext_resource type="PackedScene" path="%s%s.tscn" id="%d"]' % [OUT, n.to_lower(), i])
		i += 1
	lines.append('[ext_resource type="Script" path="res://scripts/world/day_night.gd" id="%d"]' % i)
	lines.append('[ext_resource type="Script" path="res://scripts/world2/vis_ranges.gd" id="%d"]' % (i + 1))
	lines.append('[ext_resource type="Script" path="res://scripts/world2/lights2.gd" id="%d"]' % (i + 2))
	lines.append("")
	lines.append('[node name="World" type="Node3D"]')
	lines.append("metadata/world_id = %d" % WORLD_ID)
	lines.append("")
	i = 1
	for n in SCENES:
		lines.append('[node name="%s" parent="." instance=ExtResource("%d")]' % [n, i])
		lines.append("")
		i += 1
	lines.append('[node name="DayNight" type="Node3D" parent="."]')
	lines.append('script = ExtResource("%d")' % i)
	lines.append("time_hours = 9.0")
	lines.append("fog_scale = 1.35")
	lines.append("")
	lines.append('[node name="VisRanges" type="Node" parent="."]')
	lines.append('script = ExtResource("%d")' % (i + 1))
	lines.append("")
	lines.append('[node name="Lights2" type="Node" parent="."]')
	lines.append('script = ExtResource("%d")' % (i + 2))
	if RES != "res://scenes/world2/baked/res/":
		lines.append('mat_dir = "%smats/"' % RES)
	lines.append("")
	for n in SCENES:
		lines.append('[editable path="%s"]' % n)
	var f := FileAccess.open(ROOT_SCENE, FileAccess.WRITE)
	f.store_string("\n".join(lines) + "\n")
	f.close()


func _manifest(ms: int) -> void:
	var m := {"bake_ms": ms, "nodes": counts, "stats": ctx.stats, "vehicles": ctx.vehicles.size(),
		"locations": ctx.locations.size(), "zombie_spawns": ctx.zombie_spawns.size(), "player_spawns": ctx.player_spawns.size(),
		"interiors_library": ctx.interiors != null}
	var kinds := {}
	for v in ctx.vehicles:
		kinds[v["kind"]] = int(kinds.get(v["kind"], 0)) + 1
	m["vehicle_kinds"] = kinds
	var indoor := 0
	for v in ctx.vehicles:
		if str(v.get("indoor", "")) != "":
			indoor += 1
	m["vehicles_indoor"] = indoor
	m["car_rejects"] = ctx.car_rejects
	m["vehicle_lane_cleared"] = ctx.lane_audit
	m["window_cleared"] = ctx.window_audit
	m["door_corridor_cleared"] = ctx.corridor_audit
	m["fence_door_gaps"] = ctx.fence_gaps
	var lib_kinds := {}
	for v in ctx.vehicles:
		if v.has("lib_kind"):
			lib_kinds[v["lib_kind"]] = int(lib_kinds.get(v["lib_kind"], 0)) + 1
	m["indoor_vehicle_lib_kinds"] = lib_kinds
	var types := {}
	for l in ctx.locations:
		types[l["type"]] = int(types.get(l["type"], 0)) + 1
	m["location_types"] = types
	# furnished-room audit: pieces per room (0 / 1 piece rooms listed by kind)
	var per_kind := {}
	var thin: Array = []
	for ra in ctx.room_audit:
		var k: String = str(ra["kind"])
		var d: Dictionary = per_kind.get(k, {"rooms": 0, "zero": 0, "one": 0, "min": 999, "pieces": 0})
		d["rooms"] += 1
		d["pieces"] += int(ra["pieces"])
		d["min"] = mini(int(d["min"]), int(ra["pieces"]))
		if int(ra["pieces"]) == 0:
			d["zero"] += 1
		elif int(ra["pieces"]) == 1:
			d["one"] += 1
		per_kind[k] = d
		if int(ra["pieces"]) <= 1:
			thin.append("%s/%s %s %.1fx%.1f doors %d: %d" % [ra["building"], ra["room"], k, (ra["size"] as Vector2).x, (ra["size"] as Vector2).y, ra["doors"], ra["pieces"]])
	m["room_audit"] = {"rooms": ctx.room_audit.size(), "per_kind": per_kind, "thin_rooms": thin}
	var f := FileAccess.open(RES + "bake_manifest.json", FileAccess.WRITE)
	f.store_string(JSON.stringify(m, "\t", true))
	f.close()
	print("[Bake2] manifest: ", JSON.stringify(m))

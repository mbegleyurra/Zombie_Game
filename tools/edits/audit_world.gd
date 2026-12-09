extends SceneTree
## Audits the baked world for nonsense placements and writes a JSON report:
##  - vegetation / dressing standing ON the road surface (rasterised from the real Roads meshes, not meta "roads")
##  - vegetation / dressing inside building colliders (location factories, HandWorld towers and cottages)
##  - props floating above or sunk into the terrain (ray cast against the Terrain chunk colliders)
## godot --headless --path . --script res://tools/edits/audit_world.gd -- /abs/out.json

const CELL := 0.5
const ORIGIN := -260.0
const N := 1040

var road := PackedByteArray()
var space: PhysicsDirectSpaceState3D
var terrain_rids := {}


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var out := "/tmp/audit.json"
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out = args[0]
	var w: Node3D = (load("res://scenes/world/world_baked.tscn") as PackedScene).instantiate()
	root.add_child(w)
	for _i in 3:
		await physics_frame
	space = w.get_world_3d().direct_space_state
	road.resize(N * N)
	for m in _all(w.get_node("Roads")):
		if m is MeshInstance3D:
			_raster(m)
	# HandWorld streets are city-kit-roads model instances
	for m in _all(w.get_node("Buildings")):
		if m.scene_file_path.contains("/city-kit-roads/road-"):
			for mi in _all(m):
				if mi is MeshInstance3D:
					_raster(mi)
	print("ROAD CELLS ", road.count(1), " road nodes ", w.get_node("Roads").get_child_count())
	for b in _all(w.get_node("Terrain")):
		if b is CollisionObject3D:
			terrain_rids[(b as CollisionObject3D).get_rid()] = true
	var rows: Array = []
	var veg := w.get_node("Vegetation/KayKitForest")
	for grp in ["Trees", "Bushes", "Rocks", "Grass"]:
		var g := veg.get_node_or_null(grp)
		if g == null:
			continue
		var r: float = {"Trees": 0.9, "Bushes": 0.7, "Rocks": 0.9, "Grass": 0.25}[grp]
		for n in g.get_children():
			rows.append(_check(w, n, "veg/" + grp, r))
	for n in w.get_node("Props/KenneyDressing").get_children():
		rows.append(_check(w, n, "dressing", 0.6))
	for loc in w.get_node("Buildings").get_children():
		var md := loc.get_node_or_null("MapDressing")
		if md:
			for n in md.get_children():
				rows.append(_check(w, n, "mapdressing", 0.3))
	for n in w.get_node("Props/Props").get_children():
		rows.append(_check(w, n, "props", 0.3))
	var bad: Array = rows.filter(func(x): return x["on_road"] or x["in_building"] != "" or absf(x["dy"]) > 0.35 or not (x["overlaps"] as Array).is_empty())
	var f := FileAccess.open(out, FileAccess.WRITE)
	f.store_string(JSON.stringify(bad, " "))
	var c := {"on_road": 0, "in_building": 0, "floating": 0, "sunk": 0}
	for x in bad:
		if x["on_road"]: c["on_road"] += 1
		if x["in_building"] != "": c["in_building"] += 1
		if x["dy"] > 0.35: c["floating"] += 1
		if x["dy"] < -0.35: c["sunk"] += 1
	print("AUDIT checked=", rows.size(), " flagged=", bad.size(), " ", c, " -> ", out)
	quit(0)


func _all(n: Node) -> Array:
	var a: Array = [n]
	for c in n.get_children():
		a.append_array(_all(c))
	return a


func _raster(m: MeshInstance3D) -> void:
	var xf := m.global_transform
	for s in m.mesh.get_surface_count():
		var arr := m.mesh.surface_get_arrays(s)
		var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX] if arr[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
		var tri_n: int = (idx.size() if idx.size() > 0 else v.size()) / 3
		for t in tri_n:
			var a: Vector3 = xf * v[idx[t * 3] if idx.size() > 0 else t * 3]
			var b: Vector3 = xf * v[idx[t * 3 + 1] if idx.size() > 0 else t * 3 + 1]
			var c: Vector3 = xf * v[idx[t * 3 + 2] if idx.size() > 0 else t * 3 + 2]
			_tri(Vector2(a.x, a.z), Vector2(b.x, b.z), Vector2(c.x, c.z))


func _tri(a: Vector2, b: Vector2, c: Vector2) -> void:
	var x0 := int(floor((minf(a.x, minf(b.x, c.x)) - ORIGIN) / CELL))
	var x1 := int(ceil((maxf(a.x, maxf(b.x, c.x)) - ORIGIN) / CELL))
	var z0 := int(floor((minf(a.y, minf(b.y, c.y)) - ORIGIN) / CELL))
	var z1 := int(ceil((maxf(a.y, maxf(b.y, c.y)) - ORIGIN) / CELL))
	for i in range(maxi(x0, 0), mini(x1, N - 1) + 1):
		for j in range(maxi(z0, 0), mini(z1, N - 1) + 1):
			var p := Vector2(ORIGIN + (i + 0.5) * CELL, ORIGIN + (j + 0.5) * CELL)
			if Geometry2D.point_is_inside_triangle(p, a, b, c):
				road[j * N + i] = 1


func on_road(x: float, z: float, r: float) -> bool:
	var steps := maxi(1, int(ceil(r / CELL)))
	for di in range(-steps, steps + 1):
		for dj in range(-steps, steps + 1):
			if Vector2(di, dj).length() * CELL > r + 0.01:
				continue
			var i := int(floor((x - ORIGIN) / CELL)) + di
			var j := int(floor((z - ORIGIN) / CELL)) + dj
			if i >= 0 and j >= 0 and i < N and j < N and road[j * N + i] == 1:
				return true
	return false


func _ground(p: Vector3) -> float:
	var q := PhysicsRayQueryParameters3D.create(p + Vector3(0, 30, 0), p - Vector3(0, 60, 0))
	var excl: Array[RID] = []
	for _i in 8:
		q.exclude = excl
		var hit := space.intersect_ray(q)
		if hit.is_empty():
			return NAN
		if terrain_rids.has(hit["rid"]):
			return (hit["position"] as Vector3).y
		excl.append(hit["rid"])
	return NAN


func _check(w: Node3D, n: Node, cat: String, r: float) -> Dictionary:
	var p: Vector3 = (n as Node3D).global_position
	var g := _ground(p)
	var own := {}
	for b in _all(n):
		if b is CollisionObject3D:
			own[(b as CollisionObject3D).get_rid()] = true
	var inb := ""
	var pq := PhysicsPointQueryParameters3D.new()
	pq.position = p + Vector3(0, 0.8, 0)
	pq.collide_with_areas = false
	for h in space.intersect_point(pq, 8):
		var rid: RID = h["rid"]
		if own.has(rid) or terrain_rids.has(rid):
			continue
		var col: Node = h["collider"]
		var path := str(w.get_path_to(col))
		if path.begins_with("Vegetation") or path.begins_with("Props") or path.begins_with("Markers") or path.begins_with("Vehicles"):
			continue
		inb = path
		break
	var overl: Array = []
	for cs in _all(n):
		if not (cs is CollisionShape3D) or (cs as CollisionShape3D).shape == null:
			continue
		var sq := PhysicsShapeQueryParameters3D.new()
		sq.shape = (cs as CollisionShape3D).shape
		sq.transform = (cs as CollisionShape3D).global_transform
		sq.margin = -0.05
		for h in space.intersect_shape(sq, 8):
			var rid2: RID = h["rid"]
			if own.has(rid2) or terrain_rids.has(rid2):
				continue
			var op := str(w.get_path_to(h["collider"]))
			if not overl.has(op):
				overl.append(op)
	var move_to: Array = []
	if on_road(p.x, p.z, r) and cat.begins_with("veg"):
		for ring in range(1, 40):
			var found := false
			for k in 16:
				var a := TAU * k / 16.0
				var q := Vector2(p.x, p.z) + Vector2(cos(a), sin(a)) * ring * 0.5
				if not on_road(q.x, q.y, r + 1.5):
					var gy := _ground(Vector3(q.x, p.y, q.y))
					move_to = [snappedf(q.x, 0.01), snappedf(gy, 0.001), snappedf(q.y, 0.01)]
					found = true
					break
			if found:
				break
	return {"move_to": move_to, "overlaps": overl, "path": str(w.get_path_to(n)), "cat": cat, "pos": [snappedf(p.x, 0.01), snappedf(p.y, 0.01), snappedf(p.z, 0.01)],
		"on_road": on_road(p.x, p.z, r), "in_building": inb, "dy": 0.0 if is_nan(g) else snappedf(p.y - g, 0.01)}

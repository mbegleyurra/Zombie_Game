extends SceneTree
## Plans the "every car is drivable" edit (see tools/edits/vehicles_edit.py, which applies the plan to the .tscn text).
##   godot --headless --path . --script res://tools/edits/plan_vehicles.gd
## Writes tools/edits/vehicles_plan.json:
##   removals: every static Kenney car model wrapper (props.tscn KenneyDressing, buildings.tscn locations / HandWorld)
##   cars:     every drivable car (the baked Car_0..9 + one per removed static car) with a checked spawn transform
## Each car is checked against: the other cars (oriented footprints + 0.4 m gap each side), every static collider except
## terrain (walls, fences, lamps, trees ...), and the terrain (ground under all four corners, slope, no hill in the
## body). A failing spot is nudged along the car's own axes (then turned 90 deg) to the nearest good one.
## Re-running is only needed when the cars should be re-planned; the edit script itself just replays the JSON.
## Plan on the PRE-edit scenes (static cars still present): it refuses to run once the edit is applied.

const Vehicle = preload("res://scripts/vehicles/vehicle.gd")
const ModelUtil = preload("res://scripts/world/model_util.gd")
const OUT := "res://tools/edits/vehicles_plan.json"
const CAR_DIR := "res://assets/kenney/cars/"
const NOT_CARS := ["cone", "box", "debris", "wheel"]
const GAP := 0.4            ## free space each side between two car footprints
const LIFT := 0.35          ## spawn height above the highest ground sample (settles onto the wheels)
## Police station: one tidy nose-out row on the lot in front of the station (station-local x, z), PI = nose to +Z.
const POLICE_ROW := {
	"buildings:police_station_1/police_0": Vector2(-7.5, 10.8),
	"buildings:police_station_1/police_1": Vector2(-4.5, 10.8),
	"buildings:police_station_1/sedan_0": Vector2(4.5, 10.8),
	"props:KenneyDressing/police_0": Vector2(7.5, 10.8),
}

var _sizes := {}
var _terrain_rids: Array = []
var _space: PhysicsDirectSpaceState3D
var _accepted: Array = []   # {c: Vector2, yaw: float, half: Vector2}


static func is_car_model(path: String) -> bool:
	if not path.begins_with(CAR_DIR):
		return false
	var f := path.get_file().get_basename()
	for n in NOT_CARS:
		if f.begins_with(n):
			return false
	return true


func _initialize() -> void:
	_run.call_deferred()


func _size(kind: String) -> Vector3:
	if not _sizes.has(kind):
		var m: Node3D = ModelUtil.load_fit(CAR_DIR + kind + ".glb", float(Vehicle.CAR_H.get(kind, 1.6)))
		_sizes[kind] = m.get_meta("size") as Vector3 if m != null else Vector3(1.8, 1.6, 4.2)
		if m != null:
			m.free()
	return _sizes[kind]


## Matching location / HandWorld collider box of a static car (bake: box of the model size, centred h/2 above it).
static func colbox_of(wrapper: Node3D) -> CollisionShape3D:
	var body := wrapper.get_parent().get_node_or_null("Collision")
	if body == null or not wrapper.has_meta("size"):
		return null
	var sz: Vector3 = wrapper.get_meta("size")
	var want: Vector3 = wrapper.transform * Vector3(0, sz.y * 0.5, 0)
	for cs in body.get_children():
		if cs is CollisionShape3D and (cs as CollisionShape3D).shape is BoxShape3D:
			var b := (cs as CollisionShape3D).shape as BoxShape3D
			if (cs as Node3D).position.distance_to(want) < 0.02 and b.size.distance_to(sz) < 0.02:
				return cs
	return null


func _corners(c: Vector2, yaw: float, half: Vector2) -> Array:
	var ax := Vector2(cos(yaw), -sin(yaw))     # body +X in world XZ
	var az := Vector2(sin(yaw), cos(yaw))      # body +Z in world XZ
	return [c + ax * half.x + az * half.y, c - ax * half.x + az * half.y, c - ax * half.x - az * half.y, c + ax * half.x - az * half.y]


static func obb_overlap(a: Array, b: Array) -> bool:
	for poly in [a, b]:
		for i in 4:
			var e: Vector2 = poly[(i + 1) % 4] - poly[i]
			var n := Vector2(-e.y, e.x)
			var amin := INF
			var amax := -INF
			var bmin := INF
			var bmax := -INF
			for p in a:
				var d: float = n.dot(p)
				amin = minf(amin, d)
				amax = maxf(amax, d)
			for p in b:
				var d: float = n.dot(p)
				bmin = minf(bmin, d)
				bmax = maxf(bmax, d)
			if amax <= bmin or bmax <= amin:
				return false
	return true


## Ground height below p (first hit going down from `from_y`), or NAN. Also reports whether it was terrain.
func _ground(p: Vector2, from_y: float) -> Dictionary:
	var q := PhysicsRayQueryParameters3D.create(Vector3(p.x, from_y, p.y), Vector3(p.x, from_y - 40.0, p.y), 1)
	var r := _space.intersect_ray(q)
	if r.is_empty():
		return {}
	return {"y": (r["position"] as Vector3).y, "terrain": _terrain_rids.has(r["rid"])}


## Largest distance of the samples from their least-squares plane y = a x + b z + c.
static func _plane_residual(pts: Array, ys: Array) -> float:
	var n := float(pts.size())
	var cx := 0.0
	var cz := 0.0
	var cy := 0.0
	for i in pts.size():
		cx += (pts[i] as Vector2).x
		cz += (pts[i] as Vector2).y
		cy += float(ys[i])
	cx /= n
	cz /= n
	cy /= n
	var sxx := 0.0
	var sxz := 0.0
	var szz := 0.0
	var sxy := 0.0
	var szy := 0.0
	for i in pts.size():
		var dx: float = (pts[i] as Vector2).x - cx
		var dz: float = (pts[i] as Vector2).y - cz
		var dy: float = float(ys[i]) - cy
		sxx += dx * dx
		sxz += dx * dz
		szz += dz * dz
		sxy += dx * dy
		szy += dz * dy
	var det := sxx * szz - sxz * sxz
	if absf(det) < 1e-9:
		return 0.0
	var a := (sxy * szz - szy * sxz) / det
	var b := (szy * sxx - sxy * sxz) / det
	var worst := 0.0
	for i in pts.size():
		var pred := cy + a * ((pts[i] as Vector2).x - cx) + b * ((pts[i] as Vector2).y - cz)
		worst = maxf(worst, absf(float(ys[i]) - pred))
	return worst


## Returns {ok, y, why}.
func _check(c: Vector2, yaw: float, size: Vector3, ref_y: float) -> Dictionary:
	if absf(c.x) > 245.0 or absf(c.y) > 245.0:
		return {"ok": false, "why": "edge"}
	var half := Vector2(size.x * 0.5, size.z * 0.5)
	var mine := _corners(c, yaw, half + Vector2(GAP, GAP))
	for o in _accepted:
		if obb_overlap(mine, _corners(o["c"], o["yaw"], o["half"] + Vector2(GAP, GAP))):
			return {"ok": false, "why": "car"}
	var ys: Array = []
	var pts: Array = _corners(c, yaw, half) + [c]
	var ax := Vector2(cos(yaw), -sin(yaw))
	var az := Vector2(sin(yaw), cos(yaw))
	for ix in 7:          # a dense grid over the footprint, so a ditch under any wheel shows up
		for iz in 13:
			pts.append(c + ax * half.x * (-0.9 + 0.3 * ix) + az * half.y * (-0.9 + 0.15 * iz))
	for p in pts:
		var g := _ground(p, ref_y + 4.0)
		if g.is_empty():
			return {"ok": false, "why": "no ground"}
		ys.append(float(g["y"]))
	var lo: float = ys.min()
	var hi: float = ys.max()
	if hi - lo > minf(0.15 * size.z, 0.6):
		return {"ok": false, "why": "slope %.2f" % (hi - lo)}
	# the ground must be one plane under the car (no slab edge / kerb / ditch under a wheel)
	var res := _plane_residual(pts, ys)
	if res > 0.12:
		return {"ok": false, "why": "uneven %.2f" % res}
	if absf(hi - ref_y) > 2.5:
		return {"ok": false, "why": "height jump"}
	var y := hi + LIFT
	# body box (above the wheels) against every static collider except the terrain
	var box := BoxShape3D.new()
	var bh: float = maxf(size.y - 0.55, 0.4)
	box.size = Vector3(size.x + 0.3, bh, size.z + 0.3)
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = box
	q.collision_mask = 1
	q.transform = Transform3D(Basis(Vector3.UP, yaw), Vector3(c.x, hi + 0.5 + bh * 0.5, c.y))
	q.exclude = _terrain_rids
	var hits := _space.intersect_shape(q, 4)
	if not hits.is_empty():
		return {"ok": false, "why": "blocked by %s" % str((hits[0]["collider"] as Node).get_path()).get_slice("/", 4) + "/" + str((hits[0]["collider"] as Node).name)}
	# terrain poking into the body (hill / bank)
	var tbox := BoxShape3D.new()
	tbox.size = Vector3(size.x, maxf(size.y - 0.8, 0.3), size.z)
	q.shape = tbox
	q.transform = Transform3D(Basis(Vector3.UP, yaw), Vector3(c.x, hi + 0.75 + tbox.size.y * 0.5, c.y))
	q.exclude = []
	for h in _space.intersect_shape(q, 8):
		if _terrain_rids.has(h["rid"]):
			return {"ok": false, "why": "terrain in body"}
	return {"ok": true, "y": y}


func _place(c: Vector2, yaw: float, size: Vector3, ref_y: float) -> Dictionary:
	var r := _check(c, yaw, size, ref_y)
	if r["ok"]:
		r["c"] = c
		r["yaw"] = yaw
		r["moved"] = 0.0
		return r
	var first_why: String = r["why"]
	for turn in [0.0, PI * 0.5]:
		var y2: float = yaw + turn
		var ax := Vector2(cos(y2), -sin(y2))
		var az := Vector2(sin(y2), cos(y2))
		var d := 0.5
		while d <= 12.0:
			for k in 16:
				var a := TAU * float(k) / 16.0
				var off := (ax * cos(a) + az * sin(a)) * d
				r = _check(c + off, y2, size, ref_y)
				if r["ok"]:
					r["c"] = c + off
					r["yaw"] = y2
					r["moved"] = d
					r["first_why"] = first_why
					return r
			d += 0.5
	return {"ok": false, "why": first_why}


func _run() -> void:
	var w: Node3D = (load("res://scenes/world/world_baked.tscn") as PackedScene).instantiate()
	root.add_child(w)
	await physics_frame
	var scene_of := {"Props": "props", "Buildings": "buildings"}
	var statics: Array = []
	var stack: Array = [w]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is VehicleBody3D:
			continue   # drivable car: its model is built by vehicle.gd
		if is_car_model(n.scene_file_path):
			var wrap := n.get_parent() as Node3D
			var sub: Node = wrap
			while sub.get_parent() != w:
				sub = sub.get_parent()
			var key := "%s:%s" % [scene_of.get(str(sub.name), str(sub.name)), str(sub.get_path_to(wrap))]
			statics.append({"key": key, "node": wrap, "kind": n.scene_file_path.get_file().get_basename()})
			continue
		for c in n.get_children():
			stack.append(c)
	statics.sort_custom(func(a, b): return str(a["key"]) < str(b["key"]))
	if statics.is_empty():
		print("PLAN ABORT: no static cars found - the edit is already applied. Plan on the pre-edit scenes " +
			"(git stash / checkout scenes/world/baked/*.tscn), then re-apply vehicles_edit.py.")
		quit(2)
		return
	# record transforms, then delete the static cars (+ their colliders) and the old drivable cars from the physics world
	var cand: Array = []   # {name?, key, kind, xf: Transform3D, prio}
	for s in statics:
		var wrap: Node3D = s["node"]
		var xf := wrap.global_transform
		var yaw := xf.basis.get_euler().y + PI   # vehicle.gd turns its model by PI
		var e := {"key": s["key"], "kind": s["kind"], "c": Vector2(xf.origin.x, xf.origin.z), "yaw": wrapf(yaw, -PI, PI), "y": xf.origin.y, "prio": 2}
		if POLICE_ROW.has(s["key"]):
			var ps: Node3D = w.find_child("police_station_1", true, false)
			var lp: Vector2 = POLICE_ROW[s["key"]]
			var gp := ps.to_global(Vector3(lp.x, 0, lp.y))
			e["c"] = Vector2(gp.x, gp.z)
			e["yaw"] = wrapf(ps.global_rotation.y + PI, -PI, PI)
			e["prio"] = 0
		cand.append(e)
		var cb := colbox_of(wrap)
		e["colbox"] = cb != null
		if cb != null:
			cb.get_parent().remove_child(cb)
			cb.free()
		wrap.get_parent().remove_child(wrap)
		wrap.free()
	var drive_parent: Node = w.get_node("Vehicles/Vehicles")
	var existing: Array = []
	for car in drive_parent.get_children():
		var k: String = str(car.get("kind"))
		var xf: Transform3D = (car as Node3D).global_transform
		existing.append({"key": "vehicles:" + str(car.name), "name": str(car.name), "kind": k, "c": Vector2(xf.origin.x, xf.origin.z), "yaw": xf.basis.get_euler().y, "y": xf.origin.y - 0.7, "prio": 1})
	w.get_node("Vehicles").queue_free()
	for chunk in w.get_node("Terrain").get_children():
		var col := chunk.get_node_or_null("Collision")
		if col is CollisionObject3D:
			_terrain_rids.append((col as CollisionObject3D).get_rid())
	for _i in 3:
		await physics_frame
	_space = w.get_world_3d().direct_space_state
	var order: Array = []
	for e in cand:
		if int(e["prio"]) == 0:
			order.append(e)
	order.append_array(existing)
	for e in cand:
		if int(e["prio"]) != 0:
			order.append(e)
	var next_id := existing.size()
	var cars: Array = []
	var fails := 0
	for e in order:
		var size := _size(str(e["kind"]))
		var r := _place(e["c"], float(e["yaw"]), size, float(e["y"]))
		if not r["ok"]:
			fails += 1
			print("FAIL  %s %s: %s" % [e["key"], e["kind"], r["why"]])
			continue
		var c: Vector2 = r["c"]
		_accepted.append({"c": c, "yaw": float(r["yaw"]), "half": Vector2(size.x * 0.5, size.z * 0.5)})
		var nm: String = e.get("name", "")
		if nm == "":
			nm = "Car_%d" % next_id
			next_id += 1
		var xf := Transform3D(Basis(Vector3.UP, float(r["yaw"])), Vector3(c.x, float(r["y"]), c.y))
		var b := xf.basis
		cars.append({"name": nm, "kind": e["kind"], "source": e["key"], "moved": r["moved"],
			"why": r.get("first_why", ""), "size": [size.x, size.y, size.z],
			"xf": [b.x.x, b.y.x, b.z.x, b.x.y, b.y.y, b.z.y, b.x.z, b.y.z, b.z.z, xf.origin.x, xf.origin.y, xf.origin.z]})
		print("%-8s %-17s %-48s (%.2f, %.2f, %.2f) yaw %.3f moved %.1f %s" % [nm, e["kind"], e["key"], c.x, float(r["y"]), c.y, float(r["yaw"]), float(r["moved"]), r.get("first_why", "")])
	var removals: Array = []
	for e in cand:
		var parts := str(e["key"]).split(":")
		removals.append({"scene": parts[0], "path": parts[1], "kind": e["kind"], "colbox": e["colbox"]})
	var f := FileAccess.open(OUT, FileAccess.WRITE)
	f.store_string(JSON.stringify({"removals": removals, "cars": cars}, "  ", false))
	f.close()
	print("PLAN statics=%d existing=%d cars=%d fails=%d -> %s" % [statics.size(), existing.size(), cars.size(), fails, OUT])
	quit(1 if fails > 0 else 0)

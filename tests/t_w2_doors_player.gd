extends SceneTree
## The REAL player (scenes/player, CharacterBody3D, real W key events, no jump) walks into and out of EVERY exterior
## door of Dead Acres 2 through main.tscn:
##   godot --headless --fixed-fps 60 --path . --script res://tests/t_w2_doors_player.gd [-- /abs/log.txt [filter]]
## In:  from a free spot 1.4-3.6 m outside the door (beyond any doorstep slab / steps), facing the inside point
##      (1.6 m in), holding W until the player is within 0.6 m of it (or past it). Out: the reverse, from the inside
##      point to the outside start. A door where the player stalls (moves < 0.2 m in 0.5 s, 3 times) or times out is a
##      FAIL; so is a door that needs more than 6 airborne frames on the way in (a lip it had to "hop").
## Garage bays / barn doors whose inside point is taken by the parked vehicle: the walk targets the free side lane
## beside the vehicle (lateral offsets up to 1.6 m); no free lane = FAIL.

const PORT := 47923
const STARTS := [3.6, 3.0, 2.4, 1.9, 1.4]   # metres from the wall line

var net: Node
var main: Node
var p: CharacterBody3D
var world: Node3D
var space: PhysicsDirectSpaceState3D
var cap := CapsuleShape3D.new()
var excl: Array[RID] = []
var lines: Array = []
var fails := 0


func _initialize() -> void:
	_run.call_deferred()


func _out(s: String) -> void:
	print(s)
	lines.append(s)


func _pf(n: int) -> void:
	for _i in n:
		await physics_frame


func _key(k: Key, down: bool) -> void:
	var e := InputEventKey.new()
	e.physical_keycode = k
	e.keycode = k
	e.pressed = down
	Input.parse_input_event(e)


func _collect(n: Node, out: Array) -> void:
	if n.has_meta("entrances"):
		out.append(n)
	for c in n.get_children():
		_collect(c, out)


## Highest walkable surface under (x, z) below y0 (world colliders only, the player and cars excluded).
func _ground(x: float, z: float, y0: float) -> float:
	var q := PhysicsRayQueryParameters3D.create(Vector3(x, y0, z), Vector3(x, y0 - 8.0, z), 1)
	q.exclude = excl
	var h := space.intersect_ray(q)
	return NAN if h.is_empty() else float(h["position"].y)


## Capsule (feet at `feet`) overlaps anything? include_cars: also count vehicles.
func _blocked(feet: Vector3, include_cars: bool = false) -> Object:
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = cap
	q.collision_mask = 1
	q.transform = Transform3D(Basis(), feet + Vector3(0, 0.9 + 0.12, 0))
	q.exclude = [p.get_rid()] if include_cars else excl
	var r := space.intersect_shape(q, 1)
	return null if r.is_empty() else r[0]["collider"]


## Free straight passage at knee-to-head height (low steps / slabs ignored) from a to b (feet points).
func _clear_path(a: Vector3, b: Vector3) -> bool:
	var q := PhysicsShapeQueryParameters3D.new()
	var c2 := CapsuleShape3D.new()
	c2.radius = 0.33
	c2.height = 1.4
	q.shape = c2
	q.collision_mask = 1
	q.exclude = excl
	var lift := Vector3(0, 0.45 + 0.7, 0)
	q.transform = Transform3D(Basis(), a + lift)
	q.motion = (b - a)
	var res := space.cast_motion(q)
	return res[0] >= 0.999


func _face(target: Vector3) -> void:
	var to: Vector3 = target - p.global_position
	p.rotation.y = atan2(-to.x, -to.z)


func _put(pos: Vector3) -> void:
	p.global_position = pos
	p.velocity = Vector3.ZERO


## Walks the player from `from` to `to` holding W. Returns [ok, frames, airborne, stuck_at].
func _walk(from: Vector3, to: Vector3) -> Array:
	_put(from + Vector3(0, 0.05, 0))
	await _pf(12)
	_face(to)
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	await _pf(2)
	var dir := Vector3(to.x - from.x, 0, to.z - from.z).normalized()
	_key(KEY_W, true)
	var t := 0
	var ok := false
	var stall := 0
	var air := 0
	var last: Vector3 = p.global_position
	var started := false
	while t < 420:
		await physics_frame
		t += 1
		if not p.is_on_floor():
			if started:
				air += 1
		else:
			started = true
		var hd := Vector2(p.global_position.x - to.x, p.global_position.z - to.z).length()
		if hd < 0.6 or (p.global_position - to).dot(dir) > 0.3:
			ok = true
			break
		if t % 10 == 0 and hd > 0.9:
			_face(to)
		if t % 30 == 0:
			if p.global_position.distance_to(last) < 0.2:
				stall += 1
				if stall >= 3:
					break
			else:
				stall = 0
			last = p.global_position
	_key(KEY_W, false)
	await _pf(3)
	return [ok, t, air, p.global_position]


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var filt: String = args[1] if args.size() > 1 else ""
	await physics_frame
	cap.radius = 0.35
	cap.height = 1.8
	net = root.get_node_or_null("Net")
	net.world_id = 2
	net.host_solo(PORT)
	main = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	current_scene = main
	await _pf(90)
	var sp = get_first_node_in_group("spawner")
	if sp != null:
		sp.enabled = false
		sp.kill_all()
	p = net.players.get(1)
	if "dev_god" in p:
		p.dev_god = true
	world = main.world
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	print("mouse mode captured: ", Input.mouse_mode == Input.MOUSE_MODE_CAPTURED)
	space = root.get_world_3d().direct_space_state
	excl.append(p.get_rid())
	for v in get_nodes_in_group("vehicles"):
		if v is CollisionObject3D:
			excl.append(v.get_rid())
	var bs: Array = []
	_collect(world, bs)
	var n_doors := 0
	var n_ok := 0
	var n_lane := 0
	for b in bs:
		var tag := str(b.get_path()).replace("/root/Main/World/", "")
		if filt != "" and not tag.contains(filt):
			continue
		if b.get_meta("closed", false):
			continue
		var ei := -1
		for e in b.get_meta("entrances", []):
			ei += 1
			var o: Vector3 = e[0]
			var i: Vector3 = e[1]
			var dir_in := Vector3(i.x - o.x, 0, i.z - o.z).normalized()
			var side := Vector3(-dir_in.z, 0, dir_in.x)
			var wall: Vector3 = o + dir_in * 1.4
			# the doors of upper floors (fire escapes etc.) are not walked from the ground
			var gi := _ground(i.x, i.z, i.y + 0.6)
			if is_nan(gi):
				continue
			var inside := Vector3(i.x, gi, i.z)
			n_doors += 1
			# a parked vehicle on the inside point: use the free side lane beside it
			var lane := 0.0
			var car_hit: Object = _blocked(inside, true)
			if car_hit != null and car_hit is Node and (car_hit as Node).is_in_group("vehicles"):
				var found := false
				for off in [0.6, -0.6, 0.9, -0.9, 1.2, -1.2, 1.6, -1.6]:
					var cand: Vector3 = inside + side * off
					var gc := _ground(cand.x, cand.z, i.y + 0.6)
					if is_nan(gc):
						continue
					cand.y = gc
					if _blocked(cand, true) == null:
						inside = cand
						lane = off
						found = true
						break
				if not found:
					fails += 1
					_out("FAIL  %s e%d: vehicle %s fills the doorway, no free side lane" % [tag, ei, (car_hit as Node).name])
					continue
				n_lane += 1
			# outside start: farthest free spot with a clear passage to the door (low steps / slabs ignored)
			var start := Vector3.INF
			for dd in STARTS:
				var s: Vector3 = wall - dir_in * float(dd) + side * lane
				var gs := _ground(s.x, s.z, i.y + 2.5)
				if is_nan(gs):
					continue
				s.y = gs
				if _blocked(s, true) != null:
					continue
				if not _clear_path(s, Vector3(wall.x, s.y, wall.z) + side * lane - dir_in * 0.3):
					continue
				start = s
				break
			# a door onto a narrow side passage (garage side door ~1 m from the house): come along the passage, turn in
			var via := Vector3.INF
			if start == Vector3.INF:
				for dd in [0.6, 0.75, 0.9]:
					var f0: Vector3 = wall - dir_in * float(dd)
					var gf := _ground(f0.x, f0.z, i.y + 2.5)
					if is_nan(gf):
						continue
					f0.y = gf
					if _blocked(f0, true) != null:
						continue
					for sg in [1.0, -1.0]:
						var s2: Vector3 = f0 + side * (2.5 * sg)
						var gs2 := _ground(s2.x, s2.z, i.y + 2.5)
						if is_nan(gs2):
							continue
						s2.y = gs2
						if _blocked(s2, true) == null and _clear_path(s2, f0):
							start = s2
							via = f0
							break
					if via != Vector3.INF:
						break
			if start == Vector3.INF:
				fails += 1
				_out("FAIL  %s e%d: no free standing spot 1.4-3.6 m outside the door (nor a side passage) at (%.1f, %.1f)" % [tag, ei, wall.x, wall.z])
				continue
			var r_in: Array
			var r_out: Array
			if via != Vector3.INF:
				var r_a: Array = await _walk(start, via)
				r_in = await _walk(via, inside) if r_a[0] else r_a
				r_out = await _walk(inside, via)
			else:
				r_in = await _walk(start, inside)
				r_out = await _walk(inside, start)
			var d_out := wall.distance_to(Vector3(start.x, wall.y, start.z))
			var ok_in: bool = r_in[0] and int(r_in[2]) <= 6
			var ok_out: bool = r_out[0]
			var info := "in %s (%d pf, airborne %d)  out %s (%d pf)  from %.1f m, step %.2f m%s" % [
				"OK" if ok_in else "BLOCKED", r_in[1], r_in[2], "OK" if ok_out else "BLOCKED", r_out[1], d_out,
				i.y - start.y, ((" lane %+.1f m" % lane) if lane != 0.0 else "") + (" via side passage" if via != Vector3.INF else "")]
			if ok_in and ok_out:
				n_ok += 1
				if filt != "":
					_out("ok    %s e%d: %s" % [tag, ei, info])
			else:
				fails += 1
				var stuck: Vector3 = r_in[3] if not ok_in else r_out[3]
				_out("FAIL  %s e%d: %s, stuck at %s" % [tag, ei, info, stuck.snapped(Vector3.ONE * 0.01)])
	_out("doors walked by the real player (in + out): %d, both ways OK %d, via side lane beside a parked vehicle %d" % [n_doors, n_ok, n_lane])
	_out("---- t_w2_doors_player: %d FAIL" % fails)
	if args.size() > 0 and args[0] != "":
		var f := FileAccess.open(args[0], FileAccess.WRITE)
		if f != null:
			f.store_string("\n".join(lines) + "\n")
	quit(1 if fails > 0 else 0)

extends RefCounted
## Dead Acres 2 building builder (bake-only). Turns a building spec (tools/worldgen2/w2_plans.gd) into plain nodes:
##   <name> (Node3D, meta location_type / footprint)
##     Shell     MeshInstance3D  outer walls, roof, parapet, exterior trim       (always visible)
##     Interior  MeshInstance3D  linings, partitions, floors, ceilings, stairs   (visibility range)
##     Glass     MeshInstance3D  window panes
##     Collision StaticBody3D    box shapes: walls between door openings, slabs, stair ramps, roof
##     Sign      Label3D         facade lettering (optional)
##     Furniture/<Room>          what the interiors library (or the fallback) placed
## Spec coordinates are building-local: footprint centred on the origin, front facade on +Z, ground floor top at
## FLOOR0. Rooms tile the footprint per floor; partitions are derived from shared room edges.

const Kit = preload("res://tools/worldgen2/w2_kit.gd")

const T_OUT := 0.2
const T_IN := 0.06
const T_EXT := T_OUT + T_IN
const T_INT := 0.12
const FLOOR0 := 0.08
const SLAB := 0.3
const DOOR_H := 2.2
const STAIR_W := 3.0
const STAIR_L := 7.2
const STRIP := 1.6
const RUN := 4.0
const NO_FURNISH := ["corridor", "stairwell", "porch", "void"]


static func floor_y(spec: Dictionary, f: int) -> float:
	return FLOOR0 + float(f) * float(spec.get("fh", 3.2))


static func top_y(spec: Dictionary) -> float:
	return floor_y(spec, int(spec.get("floors", 1)))


## Builds the building node (not yet owned). ctx: gen context (furnish, loot, collision shapes, mesh saving).
static func build(ctx, spec: Dictionary) -> Node3D:
	var root := Node3D.new()
	root.name = str(spec["name"])
	var p: Vector2 = spec["pos"]
	root.transform = Transform3D(Basis(Vector3.UP, float(spec.get("yaw", 0.0))), Vector3(p.x, float(spec.get("base_y", 0.0)), p.y))
	root.set_meta("location_type", str(spec.get("type", "building")))
	root.set_meta("footprint", Vector2(float(spec["w"]), float(spec["d"])))
	root.set_meta("floors", int(spec.get("floors", 1)))
	var shell = Kit.Acc.new()
	var inter = Kit.Acc.new()
	var glass = Kit.Acc.new()
	var cols: Array = []   # [centre, size, basis]
	var B := {"spec": spec, "shell": shell, "inter": inter, "glass": glass, "cols": cols}
	B["name_rep"] = int(ctx.name_seen.get(root.name, 0))   # n-th building with this spec name (0 = first)
	ctx.name_seen[root.name] = int(B["name_rep"]) + 1
	_prepare(B)
	for f in int(spec.get("floors", 1)):
		_floor_slabs(B, f)
		_exterior_walls(B, f)
		_partitions(B, f)
	_stairs(B)
	_roof(B)
	for e in spec.get("extras", []):
		_extra(B, e)
	if spec.get("plinth", false):
		# foundation band just proud of the walls, from the floor down to 1 m below it: where the graded ground falls
		# away from a pad the building shows a concrete foundation, never a gap under its walls
		var hw: float = float(spec["w"]) * 0.5 + 0.03
		var hd: float = float(spec["d"]) * 0.5 + 0.03
		shell.aabb("concrete_dark", Vector3(-hw, -1.0, hd - 0.06), Vector3(hw, 0.0, hd), ["+y", "-y"])
		shell.aabb("concrete_dark", Vector3(-hw, -1.0, -hd), Vector3(hw, 0.0, -hd + 0.06), ["+y", "-y"])
		shell.aabb("concrete_dark", Vector3(-hw, -1.0, -hd), Vector3(-hw + 0.06, 0.0, hd), ["+y", "-y"])
		shell.aabb("concrete_dark", Vector3(hw - 0.06, -1.0, -hd), Vector3(hw, 0.0, hd), ["+y", "-y"])
	_fixtures(B)
	ctx.mesh_node(root, "Shell", shell, 0.0)
	ctx.mesh_node(root, "Interior", inter, float(spec.get("interior_range", 110.0)))
	if not glass.is_empty():
		var g: MeshInstance3D = ctx.mesh_node(root, "Glass", glass, 260.0)
		g.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ctx.collision_body(root, "Collision", cols)
	# entrances for tests / tools: [outside point, inside point] (world space) per exterior door
	var ent: Array = []
	for e in spec.get("ext_doors", []):
		var f: int = int(e.get("f", 0))
		var p0 := _ext_point(B, str(e["side"]), float(e["at"]), floor_y(spec, f))
		var nrm := _side_normal(str(e["side"]))
		ent.append([root.transform * (p0 + nrm * 1.4), root.transform * (p0 - nrm * 1.6)])
		# approach strip outside the door, 4.5 m out (fences built later leave a gate gap here: no fence across a
		# doorway, nor a perimeter fence a few metres in front of it)
		var wp: Vector3 = root.transform * p0
		var wn: Vector3 = root.transform.basis * nrm
		ctx.door_approaches.append({"c": Vector2(wp.x, wp.z), "n": Vector2(wn.x, wn.z).normalized(),
			"hw": float(e.get("w", 1.0)) * 0.5 + 0.45, "d": 4.5, "who": str(root.name)})
	root.set_meta("entrances", ent)
	if spec.has("label"):
		_label(root, spec, spec["label"])
	_light_nodes(ctx, root, B)
	if not ctx.planning:
		_furnish(ctx, root, B)
	return root


# ------------------------------------------------------------------ preparation

static func _prepare(B: Dictionary) -> void:
	var spec: Dictionary = B["spec"]
	var w: float = spec["w"]
	var d: float = spec["d"]
	var rooms: Array = spec.get("rooms", [])
	var by_name := {}
	for i in rooms.size():
		var r: Dictionary = rooms[i]
		r["i"] = i
		by_name["%d:%s" % [int(r.get("f", 0)), str(r["name"])]] = r
	B["by_name"] = by_name
	B["hw"] = w * 0.5
	B["hd"] = d * 0.5
	# partitions per floor: {axis, c, s0, s1, a, b, openings}
	var walls: Dictionary = {}
	for f in int(spec.get("floors", 1)):
		walls[f] = []
	for i in rooms.size():
		for j in range(i + 1, rooms.size()):
			var a: Dictionary = rooms[i]
			var b: Dictionary = rooms[j]
			if int(a.get("f", 0)) != int(b.get("f", 0)):
				continue
			var seg := _shared(a, b)
			if seg.is_empty():
				continue
			if str(a.get("open_to", "")) == str(b["name"]) or str(b.get("open_to", "")) == str(a["name"]):
				continue
			seg["a"] = a
			seg["b"] = b
			seg["openings"] = []
			(walls[int(a.get("f", 0))] as Array).append(seg)
	B["walls"] = walls
	# room-to-room doors
	B["room_doors"] = {}   # room index -> [Vector3 local door centre]
	for c in spec.get("conns", []):
		var f: int = int(c.get("f", 0))
		var ra: Dictionary = by_name.get("%d:%s" % [f, str(c["a"])], {})
		var rb: Dictionary = by_name.get("%d:%s" % [f, str(c["b"])], {})
		if ra.is_empty() or rb.is_empty():
			push_warning("[W2B] %s: bad conn %s" % [spec["name"], str(c)])
			continue
		var done := false
		for seg in walls[f]:
			if (seg["a"] == ra and seg["b"] == rb) or (seg["a"] == rb and seg["b"] == ra):
				var dw: float = float(c.get("w", 1.0))
				var lo: float = float(seg["s0"]) + dw * 0.5 + 0.2
				var hi: float = float(seg["s1"]) - dw * 0.5 - 0.2
				if hi < lo:
					push_warning("[W2B] %s: door %s-%s does not fit" % [spec["name"], c["a"], c["b"]])
					break
				var at: float = clampf(float(c.get("at", (float(seg["s0"]) + float(seg["s1"])) * 0.5)), lo, hi)
				(seg["openings"] as Array).append({"at": at, "w": dw, "bottom": 0.0, "top": DOOR_H, "kind": "door"})
				var pos := _seg_point(seg, at, floor_y(spec, f))
				_add_door(B, ra, pos)
				_add_door(B, rb, pos)
				done = true
				break
		if not done:
			var seg_open := false
			if str(ra.get("open_to", "")) == str(rb["name"]) or str(rb.get("open_to", "")) == str(ra["name"]):
				seg_open = true
			if not seg_open:
				push_warning("[W2B] %s: rooms %s and %s share no wall" % [spec["name"], c["a"], c["b"]])
	# exterior doors -> the room they open into
	for e in spec.get("ext_doors", []):
		var f: int = int(e.get("f", 0))
		var pos := _ext_point(B, str(e["side"]), float(e["at"]), floor_y(spec, f))
		var inward := _side_normal(str(e["side"])) * -0.6
		var r := _room_at(B, f, Vector2(pos.x + inward.x, pos.z + inward.z))
		if not r.is_empty():
			_add_door(B, r, pos, true)
			var ew: Dictionary = B.get_or_add("ext_door_w", {})
			if not ew.has(int(r["i"])):
				ew[int(r["i"])] = []
			(ew[int(r["i"])] as Array).append(float(e.get("w", 1.0)))


## Exterior doors go first (in spec order), then room-to-room doors: the interiors library treats doors[0] as the
## room's main entrance and lays the room out from it (church altar opposite the main doors, not the vestry door).
static func _add_door(B: Dictionary, r: Dictionary, pos: Vector3, exterior: bool = false) -> void:
	var rd: Dictionary = B["room_doors"]
	if not rd.has(int(r["i"])):
		rd[int(r["i"])] = []
	if exterior:
		var ec: Dictionary = B.get_or_add("ext_door_count", {})
		var k: int = int(ec.get(int(r["i"]), 0))
		(rd[int(r["i"])] as Array).insert(k, pos)
		ec[int(r["i"])] = k + 1
	else:
		(rd[int(r["i"])] as Array).append(pos)


static func _shared(a: Dictionary, b: Dictionary) -> Dictionary:
	var e := 0.01
	for pair in [[a, b], [b, a]]:
		var p: Dictionary = pair[0]
		var q: Dictionary = pair[1]
		if absf(float(p["x1"]) - float(q["x0"])) < e:
			var s0: float = maxf(float(p["z0"]), float(q["z0"]))
			var s1: float = minf(float(p["z1"]), float(q["z1"]))
			if s1 - s0 > 0.05:
				return {"axis": "z", "c": float(p["x1"]), "s0": s0, "s1": s1}
		if absf(float(p["z1"]) - float(q["z0"])) < e:
			var s0: float = maxf(float(p["x0"]), float(q["x0"]))
			var s1: float = minf(float(p["x1"]), float(q["x1"]))
			if s1 - s0 > 0.05:
				return {"axis": "x", "c": float(p["z1"]), "s0": s0, "s1": s1}
	return {}


static func _seg_point(seg: Dictionary, at: float, y: float) -> Vector3:
	if str(seg["axis"]) == "x":
		return Vector3(at, y, float(seg["c"]))
	return Vector3(float(seg["c"]), y, at)


static func _side_normal(side: String) -> Vector3:
	match side:
		"front": return Vector3(0, 0, 1)
		"back": return Vector3(0, 0, -1)
		"left": return Vector3(-1, 0, 0)
		_: return Vector3(1, 0, 0)


static func _ext_point(B: Dictionary, side: String, at: float, y: float) -> Vector3:
	var hw: float = B["hw"]
	var hd: float = B["hd"]
	match side:
		"front": return Vector3(at, y, hd)
		"back": return Vector3(at, y, -hd)
		"left": return Vector3(-hw, y, at)
		_: return Vector3(hw, y, at)


static func _room_at(B: Dictionary, f: int, p: Vector2) -> Dictionary:
	for r in (B["spec"] as Dictionary).get("rooms", []):
		if int(r.get("f", 0)) == f and p.x >= float(r["x0"]) and p.x <= float(r["x1"]) and p.y >= float(r["z0"]) and p.y <= float(r["z1"]):
			return r
	return {}


## Inner clear rectangle of a room (inside linings / partitions), as [x0, z0, x1, z1].
static func inner_rect(B: Dictionary, r: Dictionary) -> Array:
	var hw: float = B["hw"]
	var hd: float = B["hd"]
	var e := 0.01
	var x0: float = float(r["x0"]) + (T_EXT if absf(float(r["x0"]) + hw) < e else T_INT * 0.5)
	var x1: float = float(r["x1"]) - (T_EXT if absf(float(r["x1"]) - hw) < e else T_INT * 0.5)
	var z0: float = float(r["z0"]) + (T_EXT if absf(float(r["z0"]) + hd) < e else T_INT * 0.5)
	var z1: float = float(r["z1"]) - (T_EXT if absf(float(r["z1"]) - hd) < e else T_INT * 0.5)
	return [x0, z0, x1, z1]


# ------------------------------------------------------------------ floors

static func _stair_of(B: Dictionary, r: Dictionary) -> Dictionary:
	for s in (B["spec"] as Dictionary).get("stairs", []):
		var c: Vector2 = s["c"]
		if c.x > float(r["x0"]) and c.x < float(r["x1"]) and c.y > float(r["z0"]) and c.y < float(r["z1"]):
			return s
	return {}


## Canonical stair frame (flights along +z, entry strip at z = -STAIR_L/2) -> building-local transform.
static func _stair_xf(s: Dictionary) -> Transform3D:
	var c: Vector2 = s["c"]
	return Transform3D(Basis(Vector3.UP, float(int(s.get("rot", 0))) * PI * 0.5), Vector3(c.x, 0, c.y))


static func _floor_slabs(B: Dictionary, f: int) -> void:
	var spec: Dictionary = B["spec"]
	var inter = B["inter"]
	var cols: Array = B["cols"]
	var y: float = floor_y(spec, f)
	var hw: float = B["hw"]
	var hd: float = B["hd"]
	var floors: int = int(spec.get("floors", 1))
	var fh: float = float(spec.get("fh", 3.2))
	if f == 0:
		cols.append([Vector3(0, y - 0.15, 0), Vector3(2 * hw - 0.02, 0.3, 2 * hd - 0.02), Basis.IDENTITY])
		inter.aabb("concrete_dark", Vector3(-hw, -0.25, -hd), Vector3(hw, y - 0.02, hd), ["-y"])
	for r in spec.get("rooms", []):
		if int(r.get("f", 0)) != f:
			continue
		var x0: float = float(r["x0"])
		var x1: float = float(r["x1"])
		var z0: float = float(r["z0"])
		var z1: float = float(r["z1"])
		var fm: String = str(r.get("floor", spec.get("floor", "concrete_floor")))
		var st := _stair_of(B, r)
		if not st.is_empty() and f > 0:
			# slab only over the entry strip of the stairwell (the rest is the stair hole)
			var xf := _stair_xf(st)
			var a: Vector3 = xf * Vector3(-STAIR_W * 0.5, 0, -STAIR_L * 0.5)
			var b: Vector3 = xf * Vector3(STAIR_W * 0.5, 0, -STAIR_L * 0.5 + STRIP)
			_slab_rect(B, minf(a.x, b.x), minf(a.z, b.z), maxf(a.x, b.x), maxf(a.z, b.z), y, fm, true)
			# the rest of the room outside the stair rect (if the room is larger than the stair)
			continue
		if f == 0:
			var c0 := _clip(B, x0, z0, x1, z1)
			inter.aabb(fm, Vector3(c0[0], y - 0.02, c0[1]), Vector3(c0[2], y, c0[3]), ["-y"])
		else:
			_slab_rect(B, x0, z0, x1, z1, y, fm, true)
	# ceilings of this floor (underside of the next slab / roof)
	var ceil_y: float = floor_y(spec, f + 1) - SLAB
	for r in spec.get("rooms", []):
		if int(r.get("f", 0)) != f:
			continue
		var x0: float = float(r["x0"])
		var x1: float = float(r["x1"])
		var z0: float = float(r["z0"])
		var z1: float = float(r["z1"])
		if f + 1 < floors:
			# hole above a stairwell that continues up: ceiling only over the strip
			var st := _stair_of(B, r)
			if not st.is_empty():
				var xf := _stair_xf(st)
				var a: Vector3 = xf * Vector3(-STAIR_W * 0.5, 0, -STAIR_L * 0.5)
				var b: Vector3 = xf * Vector3(STAIR_W * 0.5, 0, -STAIR_L * 0.5 + STRIP)
				var sc := _clip(B, minf(a.x, b.x), minf(a.z, b.z), maxf(a.x, b.x), maxf(a.z, b.z))
				inter.aabb("paint_white", Vector3(sc[0], ceil_y - 0.02, sc[1]), Vector3(sc[2], ceil_y, sc[3]), ["+y"])
				continue
		var cc := _clip(B, x0, z0, x1, z1)
		inter.aabb(str(spec.get("ceiling", "paint_white")), Vector3(cc[0], ceil_y - 0.02, cc[1]), Vector3(cc[2], ceil_y, cc[3]), ["+y"])
	if f + 1 < floors:
		pass
	var _unused := fh


## Clips an xz rectangle to the inside of the exterior walls (inner lining faces).
static func _clip(B: Dictionary, x0: float, z0: float, x1: float, z1: float) -> Array:
	var hw: float = float(B["hw"]) - T_EXT
	var hd: float = float(B["hd"]) - T_EXT
	return [maxf(x0, -hw), maxf(z0, -hd), minf(x1, hw), minf(z1, hd)]


static func _slab_rect(B: Dictionary, x0: float, z0: float, x1: float, z1: float, y: float, fm: String, collide: bool) -> void:
	var inter = B["inter"]
	var cr := _clip(B, x0, z0, x1, z1)
	x0 = cr[0]; z0 = cr[1]; x1 = cr[2]; z1 = cr[3]
	inter.aabb(fm, Vector3(x0, y - 0.03, z0), Vector3(x1, y, z1), ["-y"])
	inter.aabb("concrete_dark", Vector3(x0, y - SLAB, z0), Vector3(x1, y - 0.03, z1), ["+y", "-y"])
	if collide:
		(B["cols"] as Array).append([Vector3((x0 + x1) * 0.5, y - SLAB * 0.5, (z0 + z1) * 0.5), Vector3(x1 - x0, SLAB, z1 - z0), Basis.IDENTITY])


# ------------------------------------------------------------------ walls

## Exterior walls of floor f: outer layer (shell), lining (interior), glass, trim, collision between door openings.
static func _exterior_walls(B: Dictionary, f: int) -> void:
	var spec: Dictionary = B["spec"]
	var hw: float = B["hw"]
	var hd: float = B["hd"]
	var fh: float = float(spec.get("fh", 3.2))
	var y0: float = floor_y(spec, f)
	var floors: int = int(spec.get("floors", 1))
	var ybot: float = -0.25 if f == 0 else y0 - SLAB
	var ytop: float = floor_y(spec, f + 1) - SLAB if f + 1 < floors else top_y(spec)
	var h_out: float = (floor_y(spec, f + 1) - SLAB if f + 1 < floors else top_y(spec)) - ybot
	var _fh := fh
	var ext: String = str(spec.get("ext", "brick_red"))
	var lining: String = str(spec.get("lining", spec.get("int_wall", "paint_white")))
	for side in ["front", "back", "left", "right"]:
		var along_x: bool = side == "front" or side == "back"
		var L: float = 2.0 * (hw if along_x else hd)
		var sgn: float = 1.0 if side == "front" or side == "right" else -1.0
		var line: float = (hd if along_x else hw) * sgn
		var openings := _ext_openings(B, f, side, L)
		var axis := "x" if along_x else "z"
		# outer layer: front/back full length, left/right between them
		var s0: float = -L * 0.5 if along_x else -L * 0.5 + T_OUT
		var s1: float = L * 0.5 if along_x else L * 0.5 - T_OUT
		var oc: float = line - sgn * T_OUT * 0.5
		_wall_run(B["shell"], axis, oc, s0, s1, ybot, h_out, T_OUT, ext, openings, y0 - ybot, sgn, true)
		# lining
		var l0: float = (-L * 0.5 + T_OUT) if along_x else (-L * 0.5 + T_EXT)
		var l1: float = (L * 0.5 - T_OUT) if along_x else (L * 0.5 - T_EXT)
		var lc: float = line - sgn * (T_OUT + T_IN * 0.5)
		var room_lining := lining
		_wall_run(B["inter"], axis, lc, l0, l1, y0, ytop - y0, T_IN, room_lining, openings, 0.0, sgn, false)
		# glass + trims
		for o in openings:
			var bottom: float = y0 + float(o["bottom"])
			var top: float = y0 + float(o["top"])
			var ow: float = float(o["w"])
			var at: float = float(o["at"])
			var gc: float = line - sgn * T_OUT * 0.6
			if str(o["kind"]) in ["window", "shop"]:
				_axis_box(B["glass"], "glass", axis, gc, at, ow, bottom, top, 0.03)
				# inside face of the opening, 0.8 m deep: wall-mounted furniture may not hang over it (see w2_ctx)
				var wl := line - sgn * 0.8
				var wlo := Vector3(at - ow * 0.5, bottom, minf(line, wl)) if along_x else Vector3(minf(line, wl), bottom, at - ow * 0.5)
				var whi := Vector3(at + ow * 0.5, top, maxf(line, wl)) if along_x else Vector3(maxf(line, wl), top, at + ow * 0.5)
				if not B.has("win_boxes"):
					B["win_boxes"] = []
				(B["win_boxes"] as Array).append(AABB(wlo, whi - wlo))
				var trim: String = str(spec.get("trim", "trim_white"))
				_axis_box(B["shell"], trim, axis, gc, at, ow + 0.12, top, top + 0.08, 0.14)
				_axis_box(B["shell"], trim, axis, gc, at, ow + 0.12, bottom - 0.06, bottom, 0.14)
				_axis_box(B["shell"], trim, axis, gc, at - ow * 0.5 - 0.03, 0.06, bottom, top, 0.14)
				_axis_box(B["shell"], trim, axis, gc, at + ow * 0.5 + 0.03, 0.06, bottom, top, 0.14)
				if str(o["kind"]) == "window" and ow < 2.5:
					_axis_box(B["shell"], trim, axis, gc, at, 0.05, bottom, top, 0.08)
				# outside sill ledge
				_axis_box(B["shell"], "concrete", axis, line + sgn * 0.05, at, ow + 0.2, bottom - 0.07, bottom - 0.01, 0.22)
			elif str(o["kind"]) == "door" or str(o["kind"]) == "bay":
				var trim2: String = str(spec.get("door_trim", "trim_dark"))
				var dc: float = line - sgn * T_EXT * 0.5
				_axis_box(B["shell"], trim2, axis, dc, at - ow * 0.5 - 0.04, 0.08, y0, top, T_EXT + 0.06)
				_axis_box(B["shell"], trim2, axis, dc, at + ow * 0.5 + 0.04, 0.08, y0, top, T_EXT + 0.06)
				_axis_box(B["shell"], trim2, axis, dc, at, ow + 0.16, top, top + 0.1, T_EXT + 0.06)
				if f == 0 and str(o["kind"]) == "door":
					# step / threshold slab outside
					_axis_box(B["shell"], "concrete", axis, line + sgn * 0.6, at, ow + 1.0, -0.2, FLOOR0 - 0.005, 1.2)
		# collision: full height between door openings (glass is solid), lintel above doors
		var ccent: float = line - sgn * T_EXT * 0.5
		var cuts: Array = []
		for o in openings:
			if str(o["kind"]) in ["door", "bay"]:
				cuts.append(o)
		cuts.sort_custom(func(p, q): return float(p["at"]) < float(q["at"]))
		var cs: float = -L * 0.5
		for o in cuts:
			var a: float = float(o["at"]) - float(o["w"]) * 0.5
			_col_axis(B, axis, ccent, cs, a, ybot, ybot + h_out, T_EXT)
			_col_axis(B, axis, ccent, a, a + float(o["w"]), y0 + float(o["top"]), ybot + h_out, T_EXT)
			cs = a + float(o["w"])
		_col_axis(B, axis, ccent, cs, L * 0.5, ybot, ybot + h_out, T_EXT)


static func _col_axis(B: Dictionary, axis: String, c: float, s0: float, s1: float, y0: float, y1: float, t: float) -> void:
	if s1 - s0 < 0.02 or y1 - y0 < 0.02:
		return
	var mid := (s0 + s1) * 0.5
	var ctr := Vector3(mid, (y0 + y1) * 0.5, c) if axis == "x" else Vector3(c, (y0 + y1) * 0.5, mid)
	var sz := Vector3(s1 - s0, y1 - y0, t) if axis == "x" else Vector3(t, y1 - y0, s1 - s0)
	(B["cols"] as Array).append([ctr, sz, Basis.IDENTITY])


static func _axis_box(acc, mat: String, axis: String, c: float, at: float, length: float, y0: float, y1: float, t: float) -> void:
	if axis == "x":
		acc.aabb(mat, Vector3(at - length * 0.5, y0, c - t * 0.5), Vector3(at + length * 0.5, y1, c + t * 0.5))
	else:
		acc.aabb(mat, Vector3(c - t * 0.5, y0, at - length * 0.5), Vector3(c + t * 0.5, y1, at + length * 0.5))


## Wall pieces along `axis` at fixed coordinate c from s0 to s1, from y0 up h, thickness t, with openings
## ({at, w, bottom, top} relative to y0 + y_off).
static func _wall_run(acc, axis: String, c: float, s0: float, s1: float, y0: float, h: float, t: float, mat: String, openings: Array, y_off: float, _sgn: float, _outer: bool) -> void:
	var cur: float = s0
	var ops: Array = openings.duplicate()
	ops.sort_custom(func(a, b): return float(a["at"]) < float(b["at"]))
	for o in ops:
		var a: float = maxf(float(o["at"]) - float(o["w"]) * 0.5, s0)
		var b: float = minf(float(o["at"]) + float(o["w"]) * 0.5, s1)
		if b <= a:
			continue
		if a > cur:
			_axis_box(acc, mat, axis, c, (cur + a) * 0.5, a - cur, y0, y0 + h, t)
		var ob: float = y_off + float(o["bottom"])
		var ot: float = y_off + float(o["top"])
		if ob > 0.001:
			_axis_box(acc, mat, axis, c, (a + b) * 0.5, b - a, y0, y0 + ob, t)
		if ot < h - 0.001:
			_axis_box(acc, mat, axis, c, (a + b) * 0.5, b - a, y0 + ot, y0 + h, t)
		cur = b
	if s1 > cur:
		_axis_box(acc, mat, axis, c, (cur + s1) * 0.5, s1 - cur, y0, y0 + h, t)


## Doors from spec.ext_doors plus automatic windows, for one side of one floor.
static func _ext_openings(B: Dictionary, f: int, side: String, L: float) -> Array:
	var spec: Dictionary = B["spec"]
	var out: Array = []
	var blocked: Array = []   # [a, b]
	for e in spec.get("ext_doors", []):
		if int(e.get("f", 0)) != f or str(e["side"]) != side:
			continue
		var w: float = float(e.get("w", 1.2))
		var h: float = float(e.get("h", DOOR_H))
		out.append({"at": float(e["at"]), "w": w, "bottom": 0.0, "top": h, "kind": str(e.get("kind", "door"))})
		blocked.append([float(e["at"]) - w * 0.5 - 0.5, float(e["at"]) + w * 0.5 + 0.5])
	for s in spec.get("shopfront", []):
		if int(s.get("f", 0)) != f or str(s["side"]) != side:
			continue
		var a: float = float(s["from"])
		var b: float = float(s["to"])
		# split around doors already placed
		var cuts: Array = []
		for o in out:
			cuts.append([float(o["at"]) - float(o["w"]) * 0.5 - 0.25, float(o["at"]) + float(o["w"]) * 0.5 + 0.25])
		cuts.sort_custom(func(p, q): return p[0] < q[0])
		var cur := a
		for ccut in cuts:
			if ccut[1] <= cur or ccut[0] >= b:
				continue
			if ccut[0] - cur > 0.6:
				out.append({"at": (cur + ccut[0]) * 0.5, "w": ccut[0] - cur, "bottom": 0.45, "top": float(s.get("top", 2.6)), "kind": "shop"})
			cur = ccut[1]
		if b - cur > 0.6:
			out.append({"at": (cur + b) * 0.5, "w": b - cur, "bottom": 0.45, "top": float(s.get("top", 2.6)), "kind": "shop"})
		blocked.append([a - 0.4, b + 0.4])
	var win: Dictionary = spec.get("win", {})
	if win.get("none", false) or (win.has("floors") and not (win["floors"] as Array).has(f)):
		return out
	var skip_sides: Array = win.get("skip", [])
	if skip_sides.has(side) or skip_sides.has("%s%d" % [side, f]):
		return out
	# partition junctions on this side
	for seg in (B["walls"] as Dictionary)[f]:
		var along_x: bool = side == "front" or side == "back"
		var hw: float = B["hw"]
		var hd: float = B["hd"]
		if along_x and str(seg["axis"]) == "z":
			var edge: float = hd if side == "front" else -hd
			if absf(float(seg["s1"]) - edge) < 0.05 or absf(float(seg["s0"]) - edge) < 0.05:
				blocked.append([float(seg["c"]) - 0.75, float(seg["c"]) + 0.75])
		elif not along_x and str(seg["axis"]) == "x":
			var edge2: float = hw if side == "right" else -hw
			if absf(float(seg["s1"]) - edge2) < 0.05 or absf(float(seg["s0"]) - edge2) < 0.05:
				blocked.append([float(seg["c"]) - 0.75, float(seg["c"]) + 0.75])
	# rooms that want no windows on this wall (stairwells keep theirs)
	for r in spec.get("rooms", []):
		if int(r.get("f", 0)) != f or not (r.get("no_windows", false) or str(r.get("kind", "")) == "stairwell"):
			continue
		if side == "front" or side == "back":
			blocked.append([float(r["x0"]), float(r["x1"])])
		else:
			blocked.append([float(r["z0"]), float(r["z1"])])
	var spacing: float = float(win.get("spacing", 3.0))
	var ww: float = float(win.get("w", 1.3))
	var sill: float = float(win.get("sill", 0.9))
	var head: float = float(win.get("head", 2.2))
	# windows per room: evenly spaced inside each room's stretch of this wall
	var hw2: float = B["hw"]
	var hd2: float = B["hd"]
	for r in spec.get("rooms", []):
		if int(r.get("f", 0)) != f:
			continue
		var a0: float
		var a1: float
		match side:
			"front":
				if absf(float(r["z1"]) - hd2) > 0.01: continue
				a0 = float(r["x0"]); a1 = float(r["x1"])
			"back":
				if absf(float(r["z0"]) + hd2) > 0.01: continue
				a0 = float(r["x0"]); a1 = float(r["x1"])
			"left":
				if absf(float(r["x0"]) + hw2) > 0.01: continue
				a0 = float(r["z0"]); a1 = float(r["z1"])
			_:
				if absf(float(r["x1"]) - hw2) > 0.01: continue
				a0 = float(r["z0"]); a1 = float(r["z1"])
		a0 = maxf(a0, -L * 0.5 + 0.6) + 0.35
		a1 = minf(a1, L * 0.5 - 0.6) - 0.35
		var span: float = a1 - a0
		if span < ww:
			continue
		var n: int = maxi(1, int(floor((span + spacing - ww) / spacing)))
		var pitch: float = span / float(n)
		for k in n:
			var at: float = a0 + pitch * (float(k) + 0.5)
			var a: float = at - ww * 0.5
			var b: float = at + ww * 0.5
			var ok := true
			for bl in blocked:
				if b > float(bl[0]) and a < float(bl[1]):
					ok = false
					break
			if ok:
				out.append({"at": at, "w": ww, "bottom": sill, "top": head, "kind": "window"})
	return out


static func _partitions(B: Dictionary, f: int) -> void:
	var spec: Dictionary = B["spec"]
	var y0: float = floor_y(spec, f)
	var yc: float = floor_y(spec, f + 1) - SLAB if f + 1 < int(spec.get("floors", 1)) else top_y(spec) - SLAB
	var hw: float = B["hw"]
	var hd: float = B["hd"]
	var wall_mat: String = str(spec.get("int_wall", "paint_white"))
	for seg in (B["walls"] as Dictionary)[f]:
		var s0: float = float(seg["s0"])
		var s1: float = float(seg["s1"])
		var lim: float = (hw if str(seg["axis"]) == "x" else hd) - T_EXT
		s0 = maxf(s0 - T_INT * 0.5, -lim)
		s1 = minf(s1 + T_INT * 0.5, lim)
		var mat: String = str((seg["a"] as Dictionary).get("wall", (seg["b"] as Dictionary).get("wall", wall_mat)))
		_wall_run(B["inter"], str(seg["axis"]), float(seg["c"]), s0, s1, y0, yc - y0, T_INT, mat, seg["openings"], 0.0, 1.0, false)
		var cs: float = s0
		var sops: Array = (seg["openings"] as Array).duplicate()
		sops.sort_custom(func(p, q): return float(p["at"]) < float(q["at"]))
		for o in sops:
			var a: float = float(o["at"]) - float(o["w"]) * 0.5
			_col_axis(B, str(seg["axis"]), float(seg["c"]), cs, a, y0, yc, T_INT)
			_col_axis(B, str(seg["axis"]), float(seg["c"]), a, a + float(o["w"]), y0 + float(o["top"]), yc, T_INT)
			# door frame
			_frame(B["inter"], str(spec.get("door_trim", "trim_dark")), str(seg["axis"]), float(seg["c"]), float(o["at"]), float(o["w"]), y0, y0 + float(o["top"]))
			cs = a + float(o["w"])
		_col_axis(B, str(seg["axis"]), float(seg["c"]), cs, s1, y0, yc, T_INT)


static func _frame(acc, mat: String, axis: String, c: float, at: float, w: float, y0: float, y1: float) -> void:
	var t := T_INT + 0.04
	_axis_box(acc, mat, axis, c, at - w * 0.5 - 0.035, 0.07, y0, y1, t)
	_axis_box(acc, mat, axis, c, at + w * 0.5 + 0.035, 0.07, y0, y1, t)
	_axis_box(acc, mat, axis, c, at, w + 0.14, y1, y1 + 0.07, t)


# ------------------------------------------------------------------ stairs

## Scissor stair in every stairwell from floor 0 to the top floor: flight 1 on the -x half rises to a landing at the
## far end, flight 2 on the +x half returns to the next floor's entry strip. Collision: one tilted box per flight.
static func _stairs(B: Dictionary) -> void:
	var spec: Dictionary = B["spec"]
	var floors: int = int(spec.get("floors", 1))
	var fh: float = float(spec.get("fh", 3.2))
	for s in spec.get("stairs", []):
		var xf := _stair_xf(s)
		var top_f: int = int(s.get("to", floors - 1))
		for f in range(0, top_f):
			var y: float = floor_y(spec, f)
			var half: float = fh * 0.5
			var z_a: float = -STAIR_L * 0.5 + STRIP
			var z_b: float = z_a + RUN
			var inner_w: float = STAIR_W * 0.5 - T_INT * 0.5 - 0.02
			# flight 1: x in [-W/2, -T/2], z from z_a (y) to z_b (y + half)
			_flight(B, xf, -STAIR_W * 0.5 + 0.01, -T_INT * 0.5, z_a, z_b, y, y + half)
			# landing at the far end, full width
			var l0: Vector3 = xf * Vector3(-STAIR_W * 0.5, 0, z_b)
			var l1: Vector3 = xf * Vector3(STAIR_W * 0.5, 0, STAIR_L * 0.5)
			var lc := _clip(B, minf(l0.x, l1.x), minf(l0.z, l1.z), maxf(l0.x, l1.x), maxf(l0.z, l1.z))
			var lo := Vector3(lc[0], y + half - SLAB, lc[1])
			var hi := Vector3(lc[2], y + half, lc[3])
			(B["inter"]).aabb("concrete", lo, hi)
			(B["cols"] as Array).append([(lo + hi) * 0.5, hi - lo, Basis.IDENTITY])
			# flight 2: x in [T/2, W/2], z from z_b (y + half) back to z_a (y + fh)
			_flight(B, xf, T_INT * 0.5, STAIR_W * 0.5 - 0.01, z_b, z_a, y + half, y + fh)
			# divider wall between the flights (floor to next floor)
			var d0: Vector3 = xf * Vector3(-T_INT * 0.5, 0, z_a)
			var d1: Vector3 = xf * Vector3(T_INT * 0.5, 0, z_b)
			var dlo := Vector3(minf(d0.x, d1.x), y, minf(d0.z, d1.z))
			var dhi := Vector3(maxf(d0.x, d1.x), y + fh - SLAB, maxf(d0.z, d1.z))
			(B["inter"]).aabb(str(spec.get("int_wall", "paint_white")), dlo, dhi)
			(B["cols"] as Array).append([(dlo + dhi) * 0.5, dhi - dlo, Basis.IDENTITY])
			var _u := inner_w
		# railing on the top floor where flight 1 would continue up (open drop)
		var yt: float = floor_y(spec, top_f)
		if top_f > 0:
			var r0: Vector3 = xf * Vector3(-STAIR_W * 0.5, 0, -STAIR_L * 0.5 + STRIP)
			var r1: Vector3 = xf * Vector3(0, 0, -STAIR_L * 0.5 + STRIP)
			var lo2 := Vector3(minf(r0.x, r1.x) - 0.03, yt, minf(r0.z, r1.z) - 0.03)
			var hi2 := Vector3(maxf(r0.x, r1.x) + 0.03, yt + 1.0, maxf(r0.z, r1.z) + 0.03)
			(B["inter"]).aabb("metal_dark", lo2, hi2)
			(B["cols"] as Array).append([(lo2 + hi2) * 0.5 + Vector3(0, 0.1, 0), hi2 - lo2 + Vector3(0, 0.2, 0), Basis.IDENTITY])


## One straight flight in the canonical stair frame: x in [x0, x1], from (z_from, y_from) to (z_to, y_to).
static func _flight(B: Dictionary, xf: Transform3D, x0: float, x1: float, z_from: float, z_to: float, y_from: float, y_to: float) -> void:
	var rise: float = y_to - y_from
	var run: float = z_to - z_from
	var n: int = maxi(int(round(absf(rise) / 0.18)), 2)
	var step_run: float = run / float(n)
	var b: Basis = xf.basis
	for i in n:
		var za: float = z_from + step_run * float(i)
		var zb: float = za + step_run
		var top: float = y_from + rise * float(i + 1) / float(n)
		var c := Vector3((x0 + x1) * 0.5, (y_from - 0.05 + top) * 0.5, (za + zb) * 0.5)
		var sz := Vector3(x1 - x0, top - (y_from - 0.05), absf(step_run))
		(B["inter"]).box("concrete", xf * c, sz, b)
	# ramp collider: top surface through (z_from, y_from) and (z_to, y_to)
	var length: float = sqrt(run * run + rise * rise)
	var ang: float = atan2(rise, absf(run))
	var th := 0.25
	# Basis(RIGHT, a) maps +z to (0, -sin a, cos a): tilt so the box rises along the flight; local +y stays up
	var rb := Basis(Vector3.RIGHT, -ang if run > 0.0 else ang)
	var mid := Vector3((x0 + x1) * 0.5, (y_from + y_to) * 0.5, (z_from + z_to) * 0.5)
	var centre: Vector3 = mid - rb * Vector3(0, th * 0.5, 0)
	var len_ext := length + 0.3
	(B["cols"] as Array).append([xf * centre, Vector3(x1 - x0, th, len_ext), b * rb])


# ------------------------------------------------------------------ roofs

static func _roof(B: Dictionary) -> void:
	var spec: Dictionary = B["spec"]
	var hw: float = B["hw"]
	var hd: float = B["hd"]
	var yt: float = top_y(spec)
	var shell = B["shell"]
	var cols: Array = B["cols"]
	var ext: String = str(spec.get("ext", "brick_red"))
	var kind: String = str(spec.get("roof", "flat"))
	var rm: String = str(spec.get("roof_mat", "roof_flat"))
	# roof slab (closes the top floor)
	shell.aabb(ext, Vector3(-hw, yt - SLAB, -hd), Vector3(hw, yt, hd), ["-y"])
	cols.append([Vector3(0, yt - SLAB * 0.5, 0), Vector3(2 * hw, SLAB, 2 * hd), Basis.IDENTITY])
	if kind == "flat":
		var par: float = float(spec.get("parapet", 0.8))
		shell.aabb(rm, Vector3(-hw + 0.25, yt, -hd + 0.25), Vector3(hw - 0.25, yt + 0.04, hd - 0.25), ["-y"])
		if par > 0.0:
			var cap: String = str(spec.get("cap", "concrete"))
			shell.aabb(ext, Vector3(-hw, yt, -hd), Vector3(hw, yt + par, -hd + 0.25))
			shell.aabb(ext, Vector3(-hw, yt, hd - 0.25), Vector3(hw, yt + par, hd))
			shell.aabb(ext, Vector3(-hw, yt, -hd + 0.25), Vector3(-hw + 0.25, yt + par, hd - 0.25))
			shell.aabb(ext, Vector3(hw - 0.25, yt, -hd + 0.25), Vector3(hw, yt + par, hd - 0.25))
			shell.aabb(cap, Vector3(-hw - 0.04, yt + par, -hd - 0.04), Vector3(hw + 0.04, yt + par + 0.06, -hd + 0.29))
			shell.aabb(cap, Vector3(-hw - 0.04, yt + par, hd - 0.29), Vector3(hw + 0.04, yt + par + 0.06, hd + 0.04))
			shell.aabb(cap, Vector3(-hw - 0.04, yt + par, -hd + 0.29), Vector3(-hw + 0.29, yt + par + 0.06, hd - 0.29))
			shell.aabb(cap, Vector3(hw - 0.29, yt + par, -hd + 0.29), Vector3(hw + 0.04, yt + par + 0.06, hd - 0.29))
			cols.append([Vector3(0, yt + par * 0.5, -hd + 0.125), Vector3(2 * hw, par, 0.25), Basis.IDENTITY])
			cols.append([Vector3(0, yt + par * 0.5, hd - 0.125), Vector3(2 * hw, par, 0.25), Basis.IDENTITY])
			cols.append([Vector3(-hw + 0.125, yt + par * 0.5, 0), Vector3(0.25, par, 2 * hd), Basis.IDENTITY])
			cols.append([Vector3(hw - 0.125, yt + par * 0.5, 0), Vector3(0.25, par, 2 * hd), Basis.IDENTITY])
		# rooftop units (HVAC boxes) on big flat roofs
		if hw * hd > 120.0 and spec.get("hvac", true):
			shell.aabb("metal_light", Vector3(-hw * 0.4 - 1.0, yt, -0.8), Vector3(-hw * 0.4 + 1.0, yt + 1.2, 0.8))
			shell.aabb("metal_light", Vector3(hw * 0.35 - 0.8, yt, -hd * 0.3 - 0.6), Vector3(hw * 0.35 + 0.8, yt + 1.0, -hd * 0.3 + 0.6))
		return
	if kind == "none":
		return
	# gable: ridge along x ("gable_x", eaves on front/back) or along z ("gable_z", gables on front/back)
	var pitch: float = float(spec.get("pitch", 0.6))   # rise per run
	var over: float = float(spec.get("overhang", 0.45))
	var along_x: bool = kind == "gable_x"
	var half_span: float = hd if along_x else hw
	var half_len: float = hw if along_x else hd
	var rise: float = half_span * pitch
	var th := 0.18
	var slope_len: float = sqrt((half_span + over) * (half_span + over) + (rise + over * pitch) * (rise + over * pitch))
	var ang: float = atan(pitch)
	for s in [-1.0, 1.0]:
		# slope plane from eave (span = s*(half_span+over), y = yt - over*pitch) to ridge (0, yt + rise)
		var eave_y: float = yt - over * pitch
		var mid_span: float = s * (half_span + over) * 0.5
		var mid_y: float = (eave_y + yt + rise) * 0.5
		var b: Basis
		var c: Vector3
		var sz: Vector3
		if along_x:
			b = Basis(Vector3.RIGHT, s * ang)
			c = Vector3(0, mid_y, mid_span) + b * Vector3(0, th * 0.5, 0)
			sz = Vector3(2 * (half_len + over), th, slope_len)
		else:
			b = Basis(Vector3.FORWARD, s * ang)
			c = Vector3(mid_span, mid_y, 0) + b * Vector3(0, th * 0.5, 0)
			sz = Vector3(slope_len, th, 2 * (half_len + over))
		shell.box(rm, c, sz, b)
		cols.append([c, sz, b])
	# gable end triangles (wall material), both ends
	for e in [-1.0, 1.0]:
		var p0: Vector3
		var p1: Vector3
		var p2: Vector3
		if along_x:
			var x: float = e * (half_len - 0.01)
			p0 = Vector3(x, yt, -half_span)
			p1 = Vector3(x, yt, half_span)
			p2 = Vector3(x, yt + rise, 0)
			if e > 0:
				shell.tri(ext, p0, p2, p1)
			else:
				shell.tri(ext, p0, p1, p2)
		else:
			var z: float = e * (half_len - 0.01)
			p0 = Vector3(-half_span, yt, z)
			p1 = Vector3(half_span, yt, z)
			p2 = Vector3(0, yt + rise, z)
			if e > 0:
				shell.tri(ext, p0, p1, p2)
			else:
				shell.tri(ext, p0, p2, p1)
		cols.append([(p0 + p1) * 0.5 + Vector3(0, rise * 0.35, 0), Vector3(0.2 if along_x else 2 * half_span * 0.6, rise * 0.7, 2 * half_span * 0.6 if along_x else 0.2), Basis.IDENTITY])
	# ridge cap
	if along_x:
		shell.aabb("trim_grey", Vector3(-half_len - over, yt + rise + 0.05, -0.12), Vector3(half_len + over, yt + rise + 0.2, 0.12))
	else:
		shell.aabb("trim_grey", Vector3(-0.12, yt + rise + 0.05, -half_len - over), Vector3(0.12, yt + rise + 0.2, half_len + over))


# ------------------------------------------------------------------ lighting

## Building types lit with warm domestic lamps; everything else gets cool fluorescent panels.
const WARM_TYPES := ["house", "apartments", "farmhouse", "hotel", "garage", "church", "barn", "trailer", "diner"]
const WARM_KINDS := ["diner", "hotel_lobby", "hotel_room", "hotel_corridor", "church_nave", "church_vestry"]
const NO_LIGHT := ["porch", "void"]
const LIGHT_CELL := 8.0     # one ceiling light per ~8 m of room length
const LIGHT_MAX := 6        # per room


## Ceiling fixtures: an emissive panel per light in the Interior mesh (glows through windows at night) and a light
## record per panel in B["lights"] (OmniLight3D nodes made by _light_nodes, switched by scripts/world2/lights2.gd).
## One light per room (two to six in long or big rooms: corridors, shop floors, warehouses), range fitted to its cell.
static func _fixtures(B: Dictionary) -> void:
	var spec: Dictionary = B["spec"]
	var floors: int = int(spec.get("floors", 1))
	var btype: String = str(spec.get("type", ""))
	var lights: Array = []
	for r in spec.get("rooms", []):
		var kind: String = str(r.get("kind", "void"))
		if kind in NO_LIGHT or r.get("no_light", false):
			continue
		var f: int = int(r.get("f", 0))
		var ir := inner_rect(B, r)
		var w: float = ir[2] - ir[0]
		var d: float = ir[3] - ir[1]
		if w < 0.8 or d < 0.8:
			continue
		var ceil_y: float = (floor_y(spec, f + 1) if f + 1 < floors else top_y(spec)) - SLAB
		if str(spec.get("roof", "flat")) != "flat" and f + 1 >= floors:
			ceil_y = top_y(spec) - SLAB
		var nx: int = maxi(1, int(ceil(w / LIGHT_CELL - 0.15)))
		var nz: int = maxi(1, int(ceil(d / LIGHT_CELL - 0.15)))
		while nx * nz > LIGHT_MAX:
			if nx >= nz:
				nx -= 1
			else:
				nz -= 1
		var cw: float = w / nx
		var cd: float = d / nz
		var warm: bool = btype in WARM_TYPES or kind in WARM_KINDS
		var mat := "lamp_warm" if warm else "lamp_cool"
		var rng: float = clampf(maxf(cw, cd) * 0.62 + 2.2, 4.0, 11.0)
		var high: bool = ceil_y - floor_y(spec, f) > 4.2
		for i in nx:
			for k in nz:
				var x: float = ir[0] + cw * (float(i) + 0.5)
				var z: float = ir[1] + cd * (float(k) + 0.5)
				# stairwells: light over the entry strip (the rest is the stair hole on upper floors)
				if kind == "stairwell":
					var st := _stair_of(B, r)
					if not st.is_empty():
						var e: Vector3 = _stair_xf(st) * Vector3(0, 0, -STAIR_L * 0.5 + STRIP * 0.5)
						x = e.x
						z = e.z
				var py: float = ceil_y - (0.6 if high else 0.06)
				if warm and not high:
					(B["inter"]).aabb(mat, Vector3(x - 0.2, py - 0.07, z - 0.2), Vector3(x + 0.2, py, z + 0.2))
				else:
					var along_x: bool = cw >= cd
					var hx: float = 0.62 if along_x else 0.16
					var hz: float = 0.16 if along_x else 0.62
					(B["inter"]).aabb(mat, Vector3(x - hx, py - 0.05, z - hz), Vector3(x + hx, py, z + hz))
					if high:   # pendant on a cable from a high ceiling (warehouse, fire bay, barn, church)
						(B["inter"]).aabb("metal_dark", Vector3(x - 0.015, py, z - 0.015), Vector3(x + 0.015, ceil_y, z + 0.015))
				var room_h: float = ceil_y - floor_y(spec, f)
				lights.append({"pos": Vector3(x, py - 0.25, z), "range": maxf(rng, room_h + 1.5), "warm": warm,
					"f": f, "fy": floor_y(spec, f), "room": str(r["name"]), "kind": kind, "i": int(r["i"]) * 10 + i * 3 + k})
	B["lights"] = lights


## OmniLight3D per fixture under <building>/Lights, hidden (scripts/world2/lights2.gd turns on the few nearest the
## camera: gl_compatibility lights at most 8 omni lights per mesh and 32 per frame). Some rooms flicker.
static func _light_nodes(ctx, root: Node3D, B: Dictionary) -> void:
	var lights: Array = B.get("lights", [])
	if lights.is_empty():
		return
	var holder := Node3D.new()
	holder.name = "Lights"
	root.add_child(holder)
	var spec: Dictionary = B["spec"]
	var n := 0
	for L in lights:
		var o := OmniLight3D.new()
		o.name = "L%d_%s_%d" % [int(L["f"]), str(L["room"]).replace(" ", "_"), n]
		o.position = L["pos"]
		o.omni_range = float(L["range"])
		o.omni_attenuation = 1.2
		o.light_energy = 1.1 if bool(L["warm"]) else 1.25
		o.light_color = Color(1.0, 0.82, 0.62) if bool(L["warm"]) else Color(0.92, 0.95, 1.0)
		o.light_specular = 0.25
		o.shadow_enabled = false
		o.visible = false
		o.distance_fade_enabled = false
		var h: int = hash("%s|%s|%d" % [spec["name"], L["room"], n]) & 0xffff
		o.set_meta("fy", float(L["fy"]))
		o.set_meta("f", int(L["f"]))
		o.set_meta("base_energy", o.light_energy)
		o.set_meta("kind", str(L["kind"]))
		# ~1 room in 12 has a failing tube that flickers (never corridors / stairs: they must stay readable)
		if str(L["kind"]) not in ["corridor", "stairwell", "hotel_corridor"] and h % 12 == 5:
			o.set_meta("flicker", true)
		o.add_to_group("w2_light", true)
		holder.add_child(o)
		n += 1
	ctx.stats["interior_lights"] = int(ctx.stats.get("interior_lights", 0)) + n


# ------------------------------------------------------------------ extras

## Extra shell parts: {"t": "box", "mat", "lo", "hi", "col": bool} | {"t": "tower", ...} | {"t": "canopy", ...}
static func _extra(B: Dictionary, e: Dictionary) -> void:
	var shell = B["shell"]
	match str(e.get("t", "box")):
		"box":
			var lo: Vector3 = e["lo"]
			var hi: Vector3 = e["hi"]
			(B["inter"] if e.get("interior", false) else shell).aabb(str(e["mat"]), lo, hi)
			if e.get("col", true):
				(B["cols"] as Array).append([(lo + hi) * 0.5, hi - lo, Basis.IDENTITY])
		"cyl":
			shell.cylinder(str(e["mat"]), float(e["x"]), float(e["z"]), float(e["y0"]), float(e["y1"]), float(e["r"]), int(e.get("n", 16)))
			if e.get("col", true):
				var r: float = float(e["r"])
				(B["cols"] as Array).append([Vector3(float(e["x"]), (float(e["y0"]) + float(e["y1"])) * 0.5, float(e["z"])), Vector3(r * 1.6, float(e["y1"]) - float(e["y0"]), r * 1.6), Basis.IDENTITY])
		"cone":
			shell.cone(str(e["mat"]), float(e["x"]), float(e["z"]), float(e["y0"]), float(e["y1"]), float(e["r"]), int(e.get("n", 16)))
		"pyramid":
			var x: float = float(e["x"])
			var z: float = float(e["z"])
			var r2: float = float(e["r"])
			var y0: float = float(e["y0"])
			var ap := Vector3(x, float(e["y1"]), z)
			var c0 := Vector3(x - r2, y0, z - r2)
			var c1 := Vector3(x + r2, y0, z - r2)
			var c2 := Vector3(x + r2, y0, z + r2)
			var c3 := Vector3(x - r2, y0, z + r2)
			shell.tri(str(e["mat"]), c3, c2, ap)
			shell.tri(str(e["mat"]), c2, c1, ap)
			shell.tri(str(e["mat"]), c1, c0, ap)
			shell.tri(str(e["mat"]), c0, c3, ap)


static func _label(root: Node3D, spec: Dictionary, lab: Dictionary) -> void:
	var l := Label3D.new()
	l.name = "Sign"
	l.text = str(lab["text"])
	l.font_size = int(lab.get("size", 96))
	l.pixel_size = float(lab.get("px", 0.012))
	l.outline_size = 10
	l.modulate = lab.get("color", Color(0.95, 0.95, 0.92))
	l.outline_modulate = lab.get("outline", Color(0.1, 0.1, 0.1))
	l.double_sided = false
	l.shaded = false
	var hd: float = float(spec["d"]) * 0.5
	var y: float = float(lab.get("y", top_y(spec) - 0.7))
	var side: String = str(lab.get("side", "front"))
	var off: float = float(lab.get("at", 0.0))
	match side:
		"front":
			l.position = Vector3(off, y, hd + 0.08)
		"back":
			l.position = Vector3(off, y, -hd - 0.08)
			l.rotation.y = PI
		"left":
			l.position = Vector3(-float(spec["w"]) * 0.5 - 0.08, y, off)
			l.rotation.y = -PI * 0.5
		"right":
			l.position = Vector3(float(spec["w"]) * 0.5 + 0.08, y, off)
			l.rotation.y = PI * 0.5
	if lab.has("pos"):
		l.position = lab["pos"]
		l.rotation.y = float(lab.get("rot", 0.0))
	l.visibility_range_end = 220.0
	root.add_child(l)


# ------------------------------------------------------------------ furnishing

static func _furnish(ctx, root: Node3D, B: Dictionary) -> void:
	var spec: Dictionary = B["spec"]
	var furn := Node3D.new()
	furn.name = "Furniture"
	root.add_child(furn)
	var fh: float = float(spec.get("fh", 3.2))
	var rooms_meta: Array = []
	for r in spec.get("rooms", []):
		var kind: String = str(r.get("kind", "void"))
		var f: int = int(r.get("f", 0))
		var ir := inner_rect(B, r)
		var y: float = floor_y(spec, f)
		var aabb := AABB(Vector3(ir[0], y, ir[1]), Vector3(ir[2] - ir[0], fh - SLAB, ir[3] - ir[1]))
		var doors: Array = (B["room_doors"] as Dictionary).get(int(r["i"]), [])
		rooms_meta.append({"name": str(r["name"]), "kind": kind, "f": f, "aabb": aabb, "doors": doors})
		if kind in NO_FURNISH:
			continue
		var holder := Node3D.new()
		holder.name = ("F%d_" % f) + str(r["name"]).replace(" ", "_")
		furn.add_child(holder)
		var sd: int = hash("%s|%s|%d" % [spec["name"], r["name"], f])
		if int(B.get("name_rep", 0)) > 0:
			# several buildings share this spec name (every detached "Garage"): vary the furnishing per building
			sd = hash([sd, int(B["name_rep"])])
		holder.set_meta("ext_doors", int((B.get("ext_door_count", {}) as Dictionary).get(int(r["i"]), 0)))
		holder.set_meta("ext_door_w", (B.get("ext_door_w", {}) as Dictionary).get(int(r["i"]), []))
		var wins: Array = []
		for wb in B.get("win_boxes", []):
			if (wb as AABB).intersects(aabb.grow(0.05)):
				wins.append(wb)
		holder.set_meta("windows", wins)
		ctx.furnish_room(holder, root, kind, aabb, doors, sd, str(spec.get("loot_table", "wild")))
	root.set_meta("rooms", rooms_meta)

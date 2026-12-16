extends RefCounted
## Dead Acres 3 houses (bake-only): the old town's houses on the platted blocks (deep lots facing the long sides of
## each block, back fences meeting mid-block) and the post-war subdivisions: lots strung along the curving streets,
## each house square to its stretch of street, pie lots round the cul-de-sac bulbs. Uses w2_rural.house_lot (plan,
## colour, garage + driveway, walk, fences, trees, graded lot).

const Rural = preload("res://tools/worldgen2/w2_rural.gd")
const Layout = preload("res://tools/worldgen3/w3_layout.gd")


static func _roots(gen) -> Array:
	var b: Node3D = gen.ctx.roots["Buildings"]
	var root: Node3D = b.get_node_or_null("Suburbs")
	if root == null:
		root = Rural.node(b, "Suburbs")
	var p: Node3D = gen.ctx.roots["Props"]
	var yards: Node3D = p.get_node_or_null("Yards")
	if yards == null:
		yards = Rural.node(p, "Yards")
	return [root, yards]


static func old_town(gen) -> void:
	var rs := _roots(gen)
	var r := RandomNumberGenerator.new()
	r.seed = 1845
	var hi: int = int(gen.ctx.stats.get("houses", 0))
	for c in Layout.CELLS:
		if str(Layout.CELLS[c]) != "houses":
			continue
		var cell: Vector2i = c
		var L: Rect2 = gen.cell_lot(cell)
		var hw: Dictionary = gen._cell_hw(cell)
		var deep: bool = L.size.y > 60.0
		var lot_half: float = 12.0 if deep else 10.5
		var n: int = int(floor(L.size.x / (2.0 * lot_half)))
		for row in ["n", "s"]:
			for i in n:
				var u: float = L.position.x + (float(i) + 0.5) * L.size.x / float(n)
				var front := Vector2(u, L.position.y) if row == "n" else Vector2(u, L.end.y)
				var yaw: float = PI if row == "n" else 0.0
				var kerb: float = float(hw[row + "_walk"])
				var has_garage: bool = r.randf() >= 0.3
				# (narrow lots take the narrow plan, as Dead Acres 2's cul-de-sacs: a wide house would crowd the garage)
				if Rural.house_lot(gen, rs[0], rs[1], front, yaw, "inner", kerb, lot_half, r, hi, -1 if lot_half >= 12.0 else 1, NAN, has_garage):
					hi += 1
	gen.ctx.stats["houses"] = hi
	gen.ctx.stats["houses_old_town"] = hi


## Lots along every subdivision street (both sides) and round its cul-de-sac bulb.
static func subdivisions(gen) -> void:
	var rs := _roots(gen)
	var r := RandomNumberGenerator.new()
	r.seed = 1958
	var hi: int = int(gen.ctx.stats.get("houses", 0))
	var h0 := hi
	for rd in gen.net["roads"]:
		var kind: String = rd["kind"]
		if kind != "suburb" and kind != "cds":
			continue
		var pts: PackedVector2Array = rd["pts"]
		var L: float = gen.poly_len(pts)
		var hw: float = rd["hw"]
		var s_end: float = L - (8.0 if rd.has("bulb") else gen._trim(rd, "end") + 12.0)
		for side in [1.0, -1.0]:
			var s: float = gen._trim(rd, "start") + 13.0
			while s < s_end:
				var lot_half: float = 12.0 if kind == "suburb" else 10.5
				var pa: Array = gen.poly_at(pts, s)
				var p: Vector2 = pa[0]
				var d: Vector2 = pa[1]
				var nl: Vector2 = Vector2(d.y, -d.x) * float(side)          # toward the lot
				var front: Vector2 = p + nl * (hw + 1.0)
				var face: Vector2 = -nl
				var yaw: float = atan2(face.x, face.y)
				if _lot_ok(gen, front, yaw, lot_half):
					if Rural.house_lot(gen, rs[0], rs[1], front, yaw, "inner", 1.0, lot_half, r, hi, -1 if lot_half >= 12.0 else 1, NAN, r.randf() >= 0.25):
						hi += 1
						s += 2.0 * lot_half + 1.5
						continue
				s += 3.0
		if rd.has("bulb"):
			var bc: Vector2 = rd["bulb"]
			var br: float = rd["bulb_r"]
			var dir: Vector2 = (pts[pts.size() - 1] - pts[pts.size() - 2]).normalized()
			for ang in [-1.25, -0.42, 0.42, 1.25]:
				var out: Vector2 = dir.rotated(ang)
				var front2: Vector2 = bc + out * (br + 1.0)
				var face2: Vector2 = -out
				var yaw2: float = atan2(face2.x, face2.y)
				if _lot_ok(gen, front2, yaw2, 9.0):
					if Rural.house_lot(gen, rs[0], rs[1], front2, yaw2, "inner", 1.0, 9.0, r, hi, 1, NAN, true):
						hi += 1
	gen.ctx.stats["houses"] = hi
	gen.ctx.stats["houses_subdivisions"] = hi - h0


## The lot (front edge centre, yaw: house front toward the street) is free: no street, building, lawn, creek, rail,
## field or yard under it, inside the map and off the level plat.
static func _lot_ok(gen, front: Vector2, yaw: float, lot_half: float) -> bool:
	var c: Vector2 = gen.lp(front, yaw, 0.0, -12.5)
	if maxf(absf(c.x), absf(c.y)) > gen.WALL - 22.0:
		return false
	for k in 5:
		var q: Vector2 = gen.lp(front, yaw, (float(k % 3) - 1.0) * lot_half, -float(k / 3) * 24.0)
		if gen.is_downtown(q, -4.0):
			return false
	var rect := {"c": c, "half": Vector2(lot_half - 0.4, 12.2), "yaw": yaw, "tag": "lot"}
	return gen.ctx.occ_free(rect, ["z", "canopy", "tree", "bush"])

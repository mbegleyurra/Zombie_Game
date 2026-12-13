extends RefCounted
## Sidewalk layout checks (bake-time probe tools/worldgen2/probe_sidewalks2.gd and tests/t_world2.gd).
##
## entries: [{name, rect: Rect2 (world xz), road: Vector2 (unit, from the strip toward its street)}]
##          (generator: gen.sidewalk_log; baked: meta `sidewalk` = [[rect, road], ...] on Props/Sidewalks/*)
## segs:    road centrelines [ax, az, bx, bz, half_width, type] (generator road_segs; baked: Sidewalks meta `streets`)
##
## Rules: no two strips overlap; no strip on a carriageway; every strip's kerb edge runs along a road edge (road on
## the kerb side, not behind it); no second strip stacked behind another on the same street side; every side of
## every city / suburban street (ring road: inner side; cul-de-sacs and country roads have none) is covered without
## gaps outside the carriageways (junctions, side streets).

const MIN_AREA := 0.02
const GAP_RUN := 0.6


## Carriageway test: road pieces are axis-aligned rectangles ending square at their segment ends (a == b: turning
## circle of radius half_width).
static func on_road(p: Vector2, segs: Array, margin: float = 0.0) -> bool:
	for r in segs:
		var a := Vector2(float(r[0]), float(r[1]))
		var b := Vector2(float(r[2]), float(r[3]))
		var hw: float = float(r[4]) - margin
		if a.distance_squared_to(b) < 0.0001:
			if p.distance_to(a) < hw:
				return true
			continue
		var lo := Vector2(minf(a.x, b.x), minf(a.y, b.y))
		var hi := Vector2(maxf(a.x, b.x), maxf(a.y, b.y))
		if absf(a.y - b.y) < 0.01:
			lo.y -= hw; hi.y += hw; lo.x += margin; hi.x -= margin
		else:
			lo.x -= hw; hi.x += hw; lo.y += margin; hi.y -= margin
		if p.x > lo.x and p.x < hi.x and p.y > lo.y and p.y < hi.y:
			return true
	return false


static func _covered(p: Vector2, entries: Array) -> bool:
	for e in entries:
		if (e["rect"] as Rect2).grow(0.01).has_point(p):
			return true
	return false


## Along-axis interval and across extent of a strip relative to its road direction.
static func _span(e: Dictionary) -> Array:
	var r: Rect2 = e["rect"]
	var rd: Vector2 = e["road"]
	if absf(rd.y) > 0.5:   # road north / south: strip runs along x
		return [r.position.x, r.end.x]
	return [r.position.y, r.end.y]


static func analyze(entries: Array, segs: Array, ring: float = -1.0, walks: Array = []) -> Dictionary:
	var overlaps: Array = []
	var on_carriageway: Array = []
	var kerb_off: Array = []
	var stacked: Array = []
	var gaps: Array = []
	var n := entries.size()
	for i in n:
		var a: Dictionary = entries[i]
		var ra: Rect2 = a["rect"]
		for j in range(i + 1, n):
			var b: Dictionary = entries[j]
			var rb: Rect2 = b["rect"]
			var ix: Rect2 = ra.intersection(rb)
			if ix.size.x * ix.size.y > MIN_AREA:
				overlaps.append("%s x %s: %s (%.2f m2)" % [a["name"], b["name"], str(ix), ix.size.x * ix.size.y])
			# a second strip behind (or in front of) this one on the same street side: same road direction, runs
			# alongside over > 0.5 m, less than 1.5 m apart across
			if (a["road"] as Vector2) != Vector2.ZERO and (a["road"] as Vector2).dot(b["road"]) > 0.99:
				var sa: Array = _span(a)
				var sb: Array = _span(b)
				var along: float = minf(sa[1], sb[1]) - maxf(sa[0], sb[0])
				if along > 0.5:
					var rd: Vector2 = a["road"]
					var gap_x: float
					if absf(rd.y) > 0.5:
						gap_x = maxf(ra.position.y, rb.position.y) - minf(ra.end.y, rb.end.y)
					else:
						gap_x = maxf(ra.position.x, rb.position.x) - minf(ra.end.x, rb.end.x)
					if gap_x > -0.01 and gap_x < 1.5:
						stacked.append("%s / %s side by side over %.1f m (%.2f m apart)" % [a["name"], b["name"], along, gap_x])
		# carriageway: probe a grid inside the strip
		var bad := 0
		var nx: int = maxi(2, int(ra.size.x / 0.5))
		var nz: int = maxi(2, int(ra.size.y / 0.5))
		for ix2 in nx + 1:
			for iz in nz + 1:
				var p := Vector2(lerpf(ra.position.x + 0.05, ra.end.x - 0.05, float(ix2) / nx), lerpf(ra.position.y + 0.05, ra.end.y - 0.05, float(iz) / nz))
				if on_road(p, segs, 0.02):
					bad += 1
		if bad > 0:
			on_carriageway.append("%s %s: %d probes on a carriageway" % [a["name"], str(ra), bad])
		# kerb on a road edge: just past the kerb is road, just behind the strip is not (corner fills: no kerb)
		var rd2: Vector2 = a["road"]
		if rd2 == Vector2.ZERO:
			continue
		var c := ra.get_center()
		var half := ra.size * 0.5
		var kc: Vector2 = c + Vector2(rd2.x * half.x, rd2.y * half.y)
		var along_v := Vector2(absf(rd2.y), absf(rd2.x))
		var length: float = along_v.dot(ra.size)
		var miss := 0
		var k := 0.4
		while k <= length - 0.4:
			var q: Vector2 = kc + along_v * (k - length * 0.5)
			if not on_road(q + rd2 * 0.3, segs):
				miss += 1
			k += 1.0
		var back: Vector2 = c - Vector2(rd2.x * half.x, rd2.y * half.y) - rd2 * 0.3
		if miss > 0 or on_road(back, segs):
			kerb_off.append("%s %s: kerb not on a road edge (%d probes)%s" % [a["name"], str(ra), miss, " road behind it" if on_road(back, segs) else ""])
	# paved walks (house walks, park paths ...) running alongside a sidewalk just behind it = a second sidewalk
	for w in walks:
		var wr: Rect2 = w["rect"]
		var long_x: bool = wr.size.x >= wr.size.y
		var wl: float = maxf(wr.size.x, wr.size.y)
		if wl < 6.0 or wl < 2.5 * minf(wr.size.x, wr.size.y):
			continue
		for e in entries:
			var rd3: Vector2 = e["road"]
			if rd3 == Vector2.ZERO or (absf(rd3.y) > 0.5) != long_x:
				continue
			var er: Rect2 = e["rect"]
			var along2: float
			var across: float
			if long_x:
				along2 = minf(wr.end.x, er.end.x) - maxf(wr.position.x, er.position.x)
				across = maxf(wr.position.y, er.position.y) - minf(wr.end.y, er.end.y)
			else:
				along2 = minf(wr.end.y, er.end.y) - maxf(wr.position.y, er.position.y)
				across = maxf(wr.position.x, er.position.x) - minf(wr.end.x, er.end.x)
			if along2 > 6.0 and across < 4.0:
				stacked.append("walk %s %s runs alongside sidewalk %s over %.1f m (%.2f m apart)" % [w["name"], str(wr), e["name"], along2, across])
	# gaps along every city / suburban street side
	var sides := 0
	for r in segs:
		var t: String = str(r[5])
		var hw: float = float(r[4])
		if t != "city" and t != "suburb":
			continue
		var a2 := Vector2(float(r[0]), float(r[1]))
		var b2 := Vector2(float(r[2]), float(r[3]))
		var length2: float = a2.distance_to(b2)
		if length2 < 1.0 or (t == "suburb" and hw < 3.9):
			continue   # cul-de-sac stem / turning circle
		var dir: Vector2 = (b2 - a2) / length2
		var nrm := Vector2(-dir.y, dir.x)
		for s in [-1.0, 1.0]:
			var off: Vector2 = nrm * s * (hw + 1.0)
			# ring road: sidewalk on the town side only
			if ring > 0.0 and t == "suburb" and absf(absf(a2.x if absf(dir.x) < 0.5 else a2.y) - ring) < 0.5:
				var m2: Vector2 = (a2 + b2) * 0.5 + off
				if maxf(absf(m2.x), absf(m2.y)) > ring:
					continue
			sides += 1
			var run := 0.0
			var run_start := Vector2.ZERO
			var d := 0.25
			while d <= length2:
				var p2: Vector2 = a2 + dir * d + off
				var hole: bool = not on_road(p2, segs) and not _covered(p2, entries)
				if hole:
					if run == 0.0:
						run_start = p2
					run += 0.5
				if (not hole or d + 0.5 > length2) and run > 0.0:
					if run >= GAP_RUN:
						gaps.append("street (%.0f, %.0f)-(%.0f, %.0f) side %+d: %.1f m without sidewalk from (%.1f, %.1f)" % [a2.x, a2.y, b2.x, b2.y, int(s), run, run_start.x, run_start.y])
					run = 0.0
				d += 0.5
	return {"strips": n, "sides": sides, "overlaps": overlaps, "on_carriageway": on_carriageway, "kerb_off": kerb_off,
		"stacked": stacked, "gaps": gaps}


static func report(res: Dictionary, limit: int = 1000) -> String:
	var out := "SIDEWALKS strips %d, street sides %d: overlaps %d, on carriageway %d, kerb off road edge %d, stacked %d, gaps %d\n" % [
		res["strips"], res["sides"], res["overlaps"].size(), res["on_carriageway"].size(), res["kerb_off"].size(), res["stacked"].size(), res["gaps"].size()]
	for k in ["overlaps", "on_carriageway", "kerb_off", "stacked", "gaps"]:
		var arr: Array = res[k]
		for i in mini(arr.size(), limit):
			out += "  %s: %s\n" % [k.to_upper(), arr[i]]
	return out


static func clean(res: Dictionary) -> bool:
	for k in ["overlaps", "on_carriageway", "kerb_off", "stacked", "gaps"]:
		if not (res[k] as Array).is_empty():
			return false
	return true

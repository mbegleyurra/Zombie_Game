extends RefCounted
## Building specs for Dead Acres 2 (bake-only). Every function returns a spec Dictionary for w2_building.gd:
## footprint w x d centred on the origin, front facade on local +Z, rooms tiling each floor (x0 z0 x1 z1), room
## connections (conns), exterior doors, stairwells (scissor stair, canonical 3.0 x 7.2 m, entry strip first).
## Room kinds match the interiors library contract (Interiors2.furnish).

const B = preload("res://tools/worldgen2/w2_building.gd")


## Mirror a spec left-right (local x -> -x): rooms, doors, stairs, shopfronts, extras and the sign.
static func mirror_x(spec: Dictionary) -> Dictionary:
	var swap := {"left": "right", "right": "left"}
	for r in spec.get("rooms", []):
		var x0: float = r["x0"]
		r["x0"] = -float(r["x1"])
		r["x1"] = -x0
	for e in spec.get("ext_doors", []):
		if swap.has(e["side"]):
			e["side"] = swap[e["side"]]
		else:
			e["at"] = -float(e["at"])
	for c in spec.get("conns", []):
		c.erase("at")
	for st in spec.get("stairs", []):
		st["c"] = Vector2(-(st["c"] as Vector2).x, (st["c"] as Vector2).y)
	for sf in spec.get("shopfront", []):
		if swap.has(sf["side"]):
			sf["side"] = swap[sf["side"]]
		else:
			var a: float = sf["from"]
			sf["from"] = -float(sf["to"])
			sf["to"] = -a
	for ex in spec.get("extras", []):
		if ex.has("lo"):
			var lo: Vector3 = ex["lo"]
			var hi: Vector3 = ex["hi"]
			ex["lo"] = Vector3(-hi.x, lo.y, lo.z)
			ex["hi"] = Vector3(-lo.x, hi.y, hi.z)
		if ex.has("x"):
			ex["x"] = -float(ex["x"])
	if spec.has("label"):
		var lab: Dictionary = spec["label"]
		if swap.has(str(lab.get("side", "front"))):
			lab["side"] = swap[str(lab["side"])]
		else:
			lab["at"] = -float(lab.get("at", 0.0))
	return spec


static func _room(f: int, name: String, x0: float, z0: float, x1: float, z1: float, kind: String, floor_mat: String, extra: Dictionary = {}) -> Dictionary:
	var r := {"f": f, "name": name, "x0": x0, "z0": z0, "x1": x1, "z1": z1, "kind": kind, "floor": floor_mat}
	r.merge(extra, true)
	return r


## One apartment between x0..x1, from the corridor edge zc to the facade edge zf (either direction).
## Kitchen + bathroom + small bedroom along the corridor, living room on the facade, main bedroom the full depth at
## the far end.
static func _unit(rooms: Array, conns: Array, f: int, tag: String, x0: float, x1: float, zc: float, zf: float, corridor: String, mirror: bool) -> void:
	var s: float = signf(zf - zc)
	var depth: float = absf(zf - zc)
	# kitchen 4.4 m wide and >= 3.1 m deep where the unit allows (a 3.2 x 3 m kitchen with doors on both long walls
	# only fits a bin once the interiors library keeps the walkway + appliance clearances); bathroom 2.4 m wide
	var dc: float = minf(3.3, depth * 0.5)
	# 4.0 + 2.6 + 3.3 leaves the main bedroom >= 3.6 m wide: a double bed against its long wall no longer splits it
	# (the bathroom keeps 2.6 m so toilet + bath / shower + basin all fit)
	var k := 4.0
	var bw := 2.6
	var dir: float = 1.0 if not mirror else -1.0
	var zmid: float = zc + s * dc
	var xa: float
	var xb: float
	var xc: float
	if not mirror:
		xa = x0
		xb = x0 + k
		xc = x0 + k + bw
	else:
		xa = x1
		xb = x1 - k
		xc = x1 - k - bw
	# second (small) bedroom along the corridor next to the bathroom: without it the main bedroom came out 6.5-8 m
	# wide and looked empty; the living room runs along the facade in front of kitchen, bathroom and bedroom 2
	var xd: float = xc + dir * 3.3
	var kit_r := _rect(xa, zc, xb, zmid)
	var bath_r := _rect(xb, zc, xc, zmid)
	var bed2_r := _rect(xc, zc, xd, zmid)
	var liv_r := _rect(xa, zmid, xd, zf)
	var bed_r := _rect(xd, zc, x1 if not mirror else x0, zf)
	rooms.append(_room(f, tag + "_kitchen", kit_r[0], kit_r[1], kit_r[2], kit_r[3], "apartment_kitchen", "tiles_white"))
	rooms.append(_room(f, tag + "_bath", bath_r[0], bath_r[1], bath_r[2], bath_r[3], "apartment_bathroom", "tiles_blue", {"no_windows": true}))
	rooms.append(_room(f, tag + "_bed2", bed2_r[0], bed2_r[1], bed2_r[2], bed2_r[3], "apartment_bedroom", "carpet_blue"))
	rooms.append(_room(f, tag + "_living", liv_r[0], liv_r[1], liv_r[2], liv_r[3], "apartment_living", "wood_floor"))
	rooms.append(_room(f, tag + "_bed", bed_r[0], bed_r[1], bed_r[2], bed_r[3], "apartment_bedroom", "carpet_beige"))
	# kitchen doors at its bathroom-side end (keeps the far end wall + floor free for the kitchen run and a table);
	# bathroom door in the corner away from the kitchen (leaves the long walls for tub/shower, vanity and toilet)
	conns.append({"f": f, "a": corridor, "b": tag + "_kitchen", "w": 1.0, "at": xb - dir * 0.75})
	conns.append({"f": f, "a": tag + "_kitchen", "b": tag + "_living", "w": 1.0, "at": xb - dir * 0.75})
	conns.append({"f": f, "a": tag + "_living", "b": tag + "_bath", "w": 0.9, "at": xc - dir * 0.7})
	conns.append({"f": f, "a": tag + "_living", "b": tag + "_bed2", "w": 0.9, "at": xd - dir * 0.7})
	conns.append({"f": f, "a": tag + "_living", "b": tag + "_bed", "w": 1.0})


static func _rect(xa: float, za: float, xb: float, zb: float) -> Array:
	return [minf(xa, xb), minf(za, zb), maxf(xa, xb), maxf(za, zb)]


## Apartment block: floors x 30 x 15 m, central corridor, scissor stairwell at the back centre, 4 units per floor
## (ground floor: 2 back units, 2 front units either side of the entrance lobby).
static func apartments(name: String, pos: Vector2, yaw: float, floors: int, ext: String, label: String) -> Dictionary:
	var w := 30.0
	var d := 15.0
	var hw := w * 0.5
	var hd := d * 0.5
	var zc0 := -0.3      # corridor z range
	var zc1 := 1.9
	var rooms: Array = []
	var conns: Array = []
	for f in floors:
		rooms.append(_room(f, "corridor", -hw, zc0, hw, zc1, "corridor", "lino_beige"))
		rooms.append(_room(f, "stairs", -1.5, -hd, 1.5, zc0, "stairwell", "concrete_floor"))
		conns.append({"f": f, "a": "corridor", "b": "stairs", "w": 1.3})
		_unit(rooms, conns, f, "b1", -hw, -1.5, zc0, -hd, "corridor", true)
		_unit(rooms, conns, f, "b2", 1.5, hw, zc0, -hd, "corridor", false)
		if f == 0:
			rooms.append(_room(f, "lobby", -1.5, zc1, 1.5, hd, "corridor", "tiles_terracotta", {"open_to": "corridor"}))
			_unit(rooms, conns, f, "f1", -hw, -1.5, zc1, hd, "corridor", true)
			_unit(rooms, conns, f, "f2", 1.5, hw, zc1, hd, "corridor", false)
		else:
			_unit(rooms, conns, f, "f1", -hw, 0.0, zc1, hd, "corridor", true)
			_unit(rooms, conns, f, "f2", 0.0, hw, zc1, hd, "corridor", false)
	return {
		"name": name, "type": "apartments", "pos": pos, "yaw": yaw, "w": w, "d": d, "floors": floors, "fh": 3.2,
		"ext": ext, "int_wall": "paint_white", "trim": "trim_white", "roof": "flat", "loot_table": "residential",
		"rooms": rooms, "conns": conns,
		"ext_doors": [{"side": "front", "at": 0.0, "w": 1.8}, {"side": "left", "at": 0.8, "w": 1.2}, {"side": "right", "at": 0.8, "w": 1.2}],
		"stairs": [{"c": Vector2(0.0, (-hd + zc0) * 0.5), "rot": 2}],
		"win": {"spacing": 2.6, "w": 1.3, "sill": 0.9, "head": 2.3},
		"label": {"text": label, "side": "front", "y": 3.0, "size": 72},
		"extras": [{"t": "box", "mat": "concrete", "lo": Vector3(-2.2, 2.55, hd), "hi": Vector3(2.2, 2.7, hd + 1.6), "col": true}],
	}


## Hotel: floors x 32 x 14 m. Ground floor: lobby with reception across the front centre, restaurant/office wings;
## upper floors: rooms both sides of a corridor. Stairwell at the back centre.
static func hotel(name: String, pos: Vector2, yaw: float, floors: int) -> Dictionary:
	var w := 32.0
	var d := 15.0
	var hw := w * 0.5
	var hd := d * 0.5
	var zc0 := -0.3
	var zc1 := 1.9
	var rooms: Array = []
	var conns: Array = []
	for f in floors:
		rooms.append(_room(f, "stairs", -1.5, -hd, 1.5, zc0, "stairwell", "concrete_floor"))
		if f == 0:
			rooms.append(_room(f, "lobby", -6.0, zc0, 6.0, hd, "hotel_lobby", "tiles_terracotta"))
			rooms.append(_room(f, "hall_w", -hw, zc0, -6.0, zc1, "hotel_corridor", "carpet_red"))
			rooms.append(_room(f, "hall_e", 6.0, zc0, hw, zc1, "hotel_corridor", "carpet_red"))
			rooms.append(_room(f, "diner", -hw, zc1, -6.0, hd, "diner", "checker"))
			rooms.append(_room(f, "office", 6.0, zc1, hw, hd, "office", "carpet_grey"))
			rooms.append(_room(f, "kitchen", -hw, -hd, -8.0, zc0, "commercial_kitchen", "tiles_white"))
			rooms.append(_room(f, "laundry", -8.0, -hd, -1.5, zc0, "laundry", "lino_grey"))
			rooms.append(_room(f, "room_g1", 1.5, -hd, 8.5, zc0, "hotel_room", "carpet_beige"))
			rooms.append(_room(f, "room_g2", 8.5, -hd, hw, zc0, "hotel_room", "carpet_beige"))
			conns.append_array([{"a": "lobby", "b": "stairs", "w": 1.3}, {"a": "lobby", "b": "hall_w", "w": 1.6},
				{"a": "lobby", "b": "hall_e", "w": 1.6}, {"a": "hall_w", "b": "diner", "w": 1.4},
				{"a": "hall_e", "b": "office", "w": 1.0}, {"a": "hall_w", "b": "kitchen", "w": 1.0},
				{"a": "hall_w", "b": "laundry", "w": 1.0}, {"a": "hall_e", "b": "room_g1", "w": 1.0},
				{"a": "hall_e", "b": "room_g2", "w": 1.0}, {"a": "diner", "b": "lobby", "w": 1.6}])
		else:
			rooms.append(_room(f, "corridor", -hw, zc0, hw, zc1, "hotel_corridor", "carpet_red"))
			conns.append({"f": f, "a": "corridor", "b": "stairs", "w": 1.3})
			var xs := [-hw, -11.0, -6.25, -1.5]
			for i in 3:
				rooms.append(_room(f, "room_b%d" % i, xs[i], -hd, xs[i + 1], zc0, "hotel_room", "carpet_beige"))
				conns.append({"f": f, "a": "corridor", "b": "room_b%d" % i, "w": 1.0})
				rooms.append(_room(f, "room_c%d" % i, -xs[i + 1], -hd, -xs[i], zc0, "hotel_room", "carpet_beige"))
				conns.append({"f": f, "a": "corridor", "b": "room_c%d" % i, "w": 1.0})
			var fx := [-hw, -10.7, -5.3, 0.0, 5.3, 10.7, hw]
			for i in 6:
				rooms.append(_room(f, "room_f%d" % i, fx[i], zc1, fx[i + 1], hd, "hotel_room", "carpet_beige"))
				conns.append({"f": f, "a": "corridor", "b": "room_f%d" % i, "w": 1.0})
	for c in conns:
		if not c.has("f"):
			c["f"] = 0
	return {
		"name": name, "type": "hotel", "pos": pos, "yaw": yaw, "w": w, "d": d, "floors": floors, "fh": 3.3,
		"ext": "plaster_cream", "int_wall": "paint_beige", "trim": "trim_white", "roof": "flat", "loot_table": "residential",
		"rooms": rooms, "conns": conns,
		"ext_doors": [{"side": "front", "at": 0.0, "w": 2.4}, {"side": "front", "at": -9.0, "w": 1.4}],
		"stairs": [{"c": Vector2(0.0, (-hd + zc0) * 0.5), "rot": 2}],
		"shopfront": [{"f": 0, "side": "front", "from": -5.6, "to": 5.6, "top": 2.7}],
		"win": {"spacing": 2.7, "w": 1.4, "sill": 0.85, "head": 2.4},
		"label": {"text": "GRAND HOTEL", "side": "front", "y": 3.0 + 3.3 * floors - 3.6, "size": 110},
		"extras": [{"t": "box", "mat": "sign_red", "lo": Vector3(-3.5, 2.95, hd), "hi": Vector3(3.5, 3.15, hd + 2.5), "col": true},
			{"t": "box", "mat": "metal_dark", "lo": Vector3(-3.4, 0.0, hd + 2.3), "hi": Vector3(-3.25, 2.95, hd + 2.45), "col": true},
			{"t": "box", "mat": "metal_dark", "lo": Vector3(3.25, 0.0, hd + 2.3), "hi": Vector3(3.4, 2.95, hd + 2.45), "col": true}],
	}


## Police station: 1 floor, 28 x 16 m. Lobby with front desk, offices, briefing office, cells, armory.
static func police(name: String, pos: Vector2, yaw: float) -> Dictionary:
	var w := 28.0
	var d := 16.0
	var hw := w * 0.5
	var hd := d * 0.5
	var rooms := [
		_room(0, "lobby", -4.0, 2.0, 4.0, hd, "police_lobby", "lino_grey"),
		_room(0, "office_w", -hw, 2.0, -4.0, hd, "police_office", "carpet_blue"),
		_room(0, "office_e", 4.0, 2.0, hw, hd, "police_office", "carpet_blue"),
		_room(0, "corridor", -hw, -0.4, hw, 2.0, "corridor", "lino_grey"),
		_room(0, "cells", -hw, -hd, -3.0, -0.4, "police_cells", "concrete_floor", {"wall": "paint_grey"}),
		_room(0, "briefing", -3.0, -hd, 6.0, -0.4, "police_briefing", "carpet_blue"),
		_room(0, "armory", 6.0, -hd, hw, -0.4, "police_armory", "concrete_floor", {"wall": "paint_grey", "no_windows": true}),
	]
	var conns := [
		{"a": "lobby", "b": "corridor", "w": 1.4}, {"a": "office_w", "b": "corridor", "w": 1.0},
		{"a": "office_e", "b": "corridor", "w": 1.0}, {"a": "cells", "b": "corridor", "w": 1.2},
		{"a": "briefing", "b": "corridor", "w": 1.2}, {"a": "armory", "b": "corridor", "w": 1.0},
		{"a": "lobby", "b": "office_e", "w": 1.0},
	]
	for c in conns:
		c["f"] = 0
	return {
		"name": name, "type": "police_station", "pos": pos, "yaw": yaw, "w": w, "d": d, "floors": 1, "fh": 3.6,
		"ext": "brick_brown", "int_wall": "paint_blue", "trim": "trim_white", "roof": "flat", "loot_table": "police",
		"rooms": rooms, "conns": conns,
		"ext_doors": [{"side": "front", "at": 0.0, "w": 2.0}, {"side": "back", "at": 9.5, "w": 1.2}, {"side": "left", "at": 0.8, "w": 1.2}],
		"win": {"spacing": 2.8, "w": 1.3, "sill": 1.0, "head": 2.3},
		"label": {"text": "POLICE", "side": "front", "y": 3.1, "size": 120, "color": Color(0.85, 0.9, 1.0)},
		"extras": [{"t": "box", "mat": "concrete", "lo": Vector3(-3.0, 2.75, hd), "hi": Vector3(3.0, 2.9, hd + 2.0), "col": true},
			{"t": "box", "mat": "sign_blue", "lo": Vector3(-3.0, 2.9, hd + 1.9), "hi": Vector3(3.0, 3.25, hd + 2.0), "col": false}],
	}


## Hospital: 2 floors, 36 x 20 m. Ground: reception (front centre), pharmacy, ER on the east end with its own
## ambulance door, wards at the back. Upper floor: wards around a corridor. Stairwell at the back centre.
static func hospital(name: String, pos: Vector2, yaw: float) -> Dictionary:
	var w := 36.0
	var d := 20.0
	var hw := w * 0.5
	var hd := d * 0.5
	var zc0 := 0.6
	var zc1 := 3.0
	var rooms: Array = []
	var conns: Array = []
	# ground floor
	rooms.append(_room(0, "reception", -5.0, zc1, 5.0, hd, "hospital_reception", "lino_mint"))
	rooms.append(_room(0, "pharmacy", -12.0, zc1, -5.0, hd, "hospital_pharmacy", "lino_mint"))
	rooms.append(_room(0, "office", -hw, zc1, -12.0, hd, "staff_room", "carpet_grey"))
	rooms.append(_room(0, "waiting", 5.0, zc1, 10.0, hd, "hospital_reception", "lino_mint"))
	rooms.append(_room(0, "er", 10.0, -hd, hw, hd, "hospital_er", "lino_mint"))
	rooms.append(_room(0, "corridor", -hw, zc0, 10.0, zc1, "corridor", "lino_mint"))
	rooms.append(_room(0, "stairs", -1.5, zc0 - 7.2, 1.5, zc0, "stairwell", "concrete_floor"))
	rooms.append(_room(0, "store", -1.5, -hd, 1.5, zc0 - 7.2, "storeroom", "lino_grey"))
	rooms.append(_room(0, "ward_g1", -hw, -hd, -9.0, zc0, "hospital_ward", "lino_mint"))
	rooms.append(_room(0, "ward_g2", -9.0, -hd, -1.5, zc0, "hospital_ward", "lino_mint"))
	rooms.append(_room(0, "ward_g3", 1.5, -hd, 10.0, zc0, "hospital_ward", "lino_mint"))
	conns.append_array([{"a": "reception", "b": "corridor", "w": 1.8}, {"a": "pharmacy", "b": "corridor", "w": 1.2},
		{"a": "office", "b": "corridor", "w": 1.0}, {"a": "waiting", "b": "corridor", "w": 1.6},
		{"a": "er", "b": "corridor", "w": 1.8}, {"a": "stairs", "b": "corridor", "w": 1.4},
		{"a": "ward_g1", "b": "corridor", "w": 1.4}, {"a": "ward_g2", "b": "corridor", "w": 1.4},
		{"a": "ward_g3", "b": "corridor", "w": 1.4}, {"a": "reception", "b": "waiting", "w": 2.0},
		{"a": "pharmacy", "b": "reception", "w": 1.2}, {"a": "store", "b": "ward_g2", "w": 0.9}])
	for c in conns:
		c["f"] = 0
	# upper floor
	rooms.append(_room(1, "corridor", -hw, zc0, hw, zc1, "corridor", "lino_mint"))
	rooms.append(_room(1, "stairs", -1.5, zc0 - 7.2, 1.5, zc0, "stairwell", "concrete_floor"))
	rooms.append(_room(1, "store", -1.5, -hd, 1.5, zc0 - 7.2, "storeroom", "lino_grey"))
	var bx := [-hw, -9.0, -1.5]
	for i in 2:
		rooms.append(_room(1, "ward_b%d" % i, bx[i], -hd, bx[i + 1], zc0, "hospital_ward", "lino_mint"))
		conns.append({"f": 1, "a": "corridor", "b": "ward_b%d" % i, "w": 1.4})
	rooms.append(_room(1, "ward_b2", 1.5, -hd, 9.75, zc0, "hospital_ward", "lino_mint"))
	rooms.append(_room(1, "ward_b3", 9.75, -hd, hw, zc0, "hospital_ward", "lino_mint"))
	conns.append({"f": 1, "a": "corridor", "b": "ward_b2", "w": 1.4})
	conns.append({"f": 1, "a": "corridor", "b": "ward_b3", "w": 1.4})
	var fx := [-hw, -9.0, 0.0, 9.0, hw]
	for i in 4:
		rooms.append(_room(1, "ward_f%d" % i, fx[i], zc1, fx[i + 1], hd, "hospital_ward", "lino_mint"))
		conns.append({"f": 1, "a": "corridor", "b": "ward_f%d" % i, "w": 1.4})
	conns.append({"f": 1, "a": "corridor", "b": "stairs", "w": 1.4})
	conns.append({"f": 1, "a": "store", "b": "ward_b1", "w": 0.9})
	return {
		"name": name, "type": "hospital", "pos": pos, "yaw": yaw, "w": w, "d": d, "floors": 2, "fh": 3.6,
		"ext": "plaster_white", "int_wall": "paint_mint", "trim": "trim_grey", "roof": "flat", "loot_table": "hospital",
		"rooms": rooms, "conns": conns,
		"ext_doors": [{"side": "front", "at": 0.0, "w": 2.4}, {"side": "right", "at": 2.0, "w": 2.8, "h": 2.6},
			{"side": "back", "at": -14.0, "w": 1.2}],
		"stairs": [{"c": Vector2(0.0, zc0 - 3.6), "rot": 2}],
		"shopfront": [{"f": 0, "side": "front", "from": -4.4, "to": 4.4, "top": 2.7}],
		"win": {"spacing": 2.6, "w": 1.5, "sill": 0.9, "head": 2.5},
		"label": {"text": "ST. MARY'S HOSPITAL", "side": "front", "y": 6.4, "size": 110, "color": Color(0.95, 0.25, 0.25), "outline": Color(1, 1, 1)},
		"extras": [{"t": "box", "mat": "concrete", "lo": Vector3(-3.5, 2.95, hd), "hi": Vector3(3.5, 3.1, hd + 2.2), "col": true},
			# ER ambulance canopy on the east side
			{"t": "box", "mat": "concrete", "lo": Vector3(hw, 3.3, -3.0), "hi": Vector3(hw + 5.0, 3.5, 7.0), "col": true},
			{"t": "box", "mat": "concrete", "lo": Vector3(hw + 4.6, 0.0, -2.9), "hi": Vector3(hw + 4.9, 3.3, -2.6), "col": true},
			{"t": "box", "mat": "concrete", "lo": Vector3(hw + 4.6, 0.0, 6.6), "hi": Vector3(hw + 4.9, 3.3, 6.9), "col": true},
			{"t": "box", "mat": "sign_red", "lo": Vector3(hw + 4.95, 3.3, -1.0), "hi": Vector3(hw + 5.05, 3.5, 5.0), "col": false}],
	}


## Fire station: 1 tall floor, 22 x 16 m: two-bay apparatus floor, office, kitchen, bunk room.
static func fire_station(name: String, pos: Vector2, yaw: float) -> Dictionary:
	var w := 22.0
	var d := 16.0
	var hw := w * 0.5
	var hd := d * 0.5
	var rooms := [
		_room(0, "bay", -hw, -hd + 4.0, 3.0, hd, "fire_station_bay", "concrete_floor", {"wall": "paint_grey"}),
		_room(0, "office", 3.0, 2.0, hw, hd, "office", "lino_grey"),   # the station office (the kitchen is the break room)
		_room(0, "kitchen", 3.0, -hd + 4.0, hw, 2.0, "house_kitchen", "tiles_white"),
		_room(0, "bunks", 3.0, -hd, hw, -hd + 4.0, "fire_bunks", "lino_grey"),
		_room(0, "store", -hw, -hd, 3.0, -hd + 4.0, "garage", "concrete_floor"),
	]
	var conns := [{"a": "bay", "b": "office", "w": 1.0}, {"a": "bay", "b": "kitchen", "w": 1.0},
		{"a": "kitchen", "b": "bunks", "w": 1.0}, {"a": "bay", "b": "store", "w": 1.4}, {"a": "office", "b": "kitchen", "w": 1.0}]
	for c in conns:
		c["f"] = 0
	return {
		"name": name, "type": "fire_station", "pos": pos, "yaw": yaw, "w": w, "d": d, "floors": 1, "fh": 5.2,
		"ext": "brick_red", "int_wall": "paint_white", "trim": "trim_white", "roof": "flat", "loot_table": "fire_station",
		"rooms": rooms, "conns": conns,
		"ext_doors": [{"side": "front", "at": -7.0, "w": 4.2, "h": 4.3, "kind": "bay"}, {"side": "front", "at": -1.6, "w": 4.2, "h": 4.3, "kind": "bay"},
			{"side": "front", "at": 7.0, "w": 1.2}],
		"win": {"spacing": 2.6, "w": 1.3, "sill": 1.1, "head": 2.6},
		"label": {"text": "FIRE STATION No.1", "side": "front", "y": 4.75, "size": 90},
	}


## Grocery: 1 floor, 28 x 20 m, sales floor with big front windows, stock room and office at the back.
static func grocery(name: String, pos: Vector2, yaw: float) -> Dictionary:
	var w := 28.0
	var d := 20.0
	var hw := w * 0.5
	var hd := d * 0.5
	var rooms := [
		_room(0, "sales", -hw, -hd + 5.0, hw, hd, "grocery", "tiles_white"),
		_room(0, "stock", -hw, -hd, 8.0, -hd + 5.0, "warehouse_floor", "concrete_floor", {"no_windows": true}),
		_room(0, "office", 8.0, -hd, hw, -hd + 5.0, "office", "lino_grey"),
	]
	var conns := [{"a": "sales", "b": "stock", "w": 1.8, "at": -6.0}, {"a": "sales", "b": "office", "w": 1.0}]
	for c in conns:
		c["f"] = 0
	return {
		"name": name, "type": "grocery", "pos": pos, "yaw": yaw, "w": w, "d": d, "floors": 1, "fh": 4.4,
		"ext": "brick_dark", "int_wall": "paint_white", "trim": "trim_grey", "roof": "flat", "loot_table": "grocery",
		"rooms": rooms, "conns": conns,
		"ext_doors": [{"side": "front", "at": -4.0, "w": 2.2}, {"side": "front", "at": 4.0, "w": 2.2},
			{"side": "back", "at": -10.0, "w": 2.8, "h": 3.0, "kind": "bay"}],
		"shopfront": [{"f": 0, "side": "front", "from": -12.5, "to": 12.5, "top": 3.0}],
		"win": {"none": true},
		"label": {"text": "FRESH MART", "side": "front", "y": 3.75, "size": 140, "color": Color(0.3, 0.85, 0.35)},
	}


## Small one-room shop unit with a back room (diner, pharmacy, hardware ...): 1 floor.
static func shop(name: String, type: String, pos: Vector2, yaw: float, w: float, d: float, kind: String, ext: String, label: String, table: String, floor_mat: String) -> Dictionary:
	var hw := w * 0.5
	var hd := d * 0.5
	# back rooms: the diner's kitchen, the bank's vault, every other shop a stock room (shelving + boxes, no till)
	var back_kind := "commercial_kitchen" if kind == "diner" else ("bank_vault" if kind == "bank_hall" else "storeroom")
	var rooms := [
		_room(0, "front", -hw, -hd + 4.0, hw, hd, kind, floor_mat),
		_room(0, "back", -hw, -hd, hw - 2.7, -hd + 4.0, back_kind, "tiles_white" if kind == "diner" else "concrete_floor",
			{"no_windows": true} if kind == "bank_hall" else {}),   # a vault has no windows
		_room(0, "wc", hw - 2.7, -hd, hw, -hd + 4.0, "public_wc", "tiles_blue", {"no_windows": true}),
	]
	var conns := [{"f": 0, "a": "front", "b": "back", "w": 1.0, "at": -hw + 1.6}, {"f": 0, "a": "front", "b": "wc", "w": 0.9}]
	return {
		"name": name, "type": type, "pos": pos, "yaw": yaw, "w": w, "d": d, "floors": 1, "fh": 4.4,
		"ext": ext, "int_wall": "paint_beige", "trim": "trim_dark", "roof": "flat", "loot_table": table,
		"rooms": rooms, "conns": conns,
		# a bank's back room is its vault: no back door to the street
		"ext_doors": [{"side": "front", "at": hw - 2.2, "w": 1.4}] if kind == "bank_hall" else [{"side": "front", "at": hw - 2.2, "w": 1.4}, {"side": "back", "at": -hw + 1.6, "w": 1.1}],
		"shopfront": [{"f": 0, "side": "front", "from": -hw + 0.8, "to": hw - 0.8, "top": 2.8}],
		"win": {"skip": ["front"], "spacing": 3.0, "w": 1.2, "sill": 1.2, "head": 2.4},
		"label": {"text": label, "side": "front", "y": 3.8, "size": 72},
		"extras": [{"t": "box", "mat": "sign_red" if kind == "diner" else ("sign_green" if kind == "hospital_pharmacy" else "sign_blue"),
			"lo": Vector3(-hw + 0.3, 2.95, hd), "hi": Vector3(hw - 0.3, 3.1, hd + 1.4), "col": true}],
	}


## Gas station shop: 1 floor, 14 x 10 m.
static func gas_shop(name: String, pos: Vector2, yaw: float) -> Dictionary:
	var w := 14.0
	var d := 10.0
	var hw := w * 0.5
	var hd := d * 0.5
	var rooms := [
		_room(0, "shop", -hw, -hd + 3.0, hw, hd, "gas_shop", "tiles_white"),
		_room(0, "office", -hw, -hd, 2.0, -hd + 3.0, "office", "lino_grey"),
		_room(0, "wc", 2.0, -hd, hw, -hd + 3.0, "public_wc", "tiles_blue", {"no_windows": true}),
	]
	# the office door lines up with the back door: coming in from the back you see straight through into the shop
	var conns := [{"f": 0, "a": "shop", "b": "office", "w": 1.0, "at": -4.0}, {"f": 0, "a": "shop", "b": "wc", "w": 0.9}]
	return {
		"name": name, "type": "gas_station", "pos": pos, "yaw": yaw, "w": w, "d": d, "floors": 1, "fh": 3.6,
		"ext": "plaster_white", "int_wall": "paint_white", "trim": "trim_grey", "roof": "flat", "loot_table": "gas_station",
		"rooms": rooms, "conns": conns,
		"ext_doors": [{"side": "front", "at": 2.5, "w": 1.6}, {"side": "back", "at": -4.0, "w": 1.0}],
		"shopfront": [{"f": 0, "side": "front", "from": -6.2, "to": 6.2, "top": 2.6}],
		"win": {"skip": ["front"], "spacing": 3.0, "w": 1.0, "sill": 1.3, "head": 2.3},
		"label": {"text": "QUIK GAS", "side": "front", "y": 3.0, "size": 96, "color": Color(1.0, 0.85, 0.2)},
		"cap": "sign_red",
	}


## Warehouse: one 7 m floor, 32 x 20 m: open floor with racks, office + washroom in a corner, two loading-dock
## roll-up doors on the side that faces the yard (local +Z).
static func warehouse(name: String, pos: Vector2, yaw: float) -> Dictionary:
	var w := 32.0
	var d := 20.0
	var hw := w * 0.5
	var hd := d * 0.5
	var rooms := [
		_room(0, "floor", -hw + 7.0, -hd, hw, hd, "warehouse_floor", "concrete_floor", {"wall": "corrugated"}),
		_room(0, "floor_w", -hw, -hd + 6.0, -hw + 7.0, hd, "warehouse_floor", "concrete_floor", {"open_to": "floor", "wall": "corrugated"}),
		_room(0, "office", -hw, -hd, -hw + 4.5, -hd + 6.0, "warehouse_office", "lino_grey"),
		_room(0, "wc", -hw + 4.5, -hd, -hw + 7.0, -hd + 6.0, "public_wc", "tiles_white", {"no_windows": true}),
	]
	var conns := [{"f": 0, "a": "office", "b": "floor_w", "w": 1.0}, {"f": 0, "a": "wc", "b": "floor_w", "w": 0.9}]
	return {
		"name": name, "type": "warehouse", "pos": pos, "yaw": yaw, "w": w, "d": d, "floors": 1, "fh": 7.0,
		"ext": "corrugated_blue", "lining": "corrugated", "int_wall": "paint_white", "trim": "trim_grey", "roof": "gable_x",
		"roof_mat": "metal_roof_grey", "pitch": 0.18, "loot_table": "warehouse", "interior_range": 140.0,
		"rooms": rooms, "conns": conns,
		"ext_doors": [{"side": "front", "at": -4.0, "w": 4.0, "h": 4.4, "kind": "bay"}, {"side": "front", "at": 6.0, "w": 4.0, "h": 4.4, "kind": "bay"},
			{"side": "left", "at": 4.0, "w": 1.2}, {"side": "back", "at": 8.0, "w": 1.2}],
		"win": {"spacing": 4.0, "w": 2.4, "sill": 4.8, "head": 6.0},
		"label": {"text": "RIVERSIDE LOGISTICS", "side": "front", "y": 5.6, "size": 110},
	}


## Office / town hall: 2 floors, 24 x 14 m, offices around a corridor, stairwell at the back centre.
static func office(name: String, pos: Vector2, yaw: float, label: String) -> Dictionary:
	var w := 24.0
	var d := 15.0
	var hw := w * 0.5
	var hd := d * 0.5
	var zc0 := -0.3
	var zc1 := 1.9
	var rooms: Array = []
	var conns: Array = []
	for f in 2:
		rooms.append(_room(f, "corridor", -hw, zc0, hw, zc1, "corridor", "carpet_grey"))
		rooms.append(_room(f, "stairs", -1.5, -hd, 1.5, zc0, "stairwell", "concrete_floor"))
		conns.append({"f": f, "a": "corridor", "b": "stairs", "w": 1.3})
		var bx := [-hw, -6.0, -1.5]
		for i in 2:
			rooms.append(_room(f, "ob%d" % i, bx[i], -hd, bx[i + 1], zc0, "office", "carpet_grey"))
			rooms.append(_room(f, "oc%d" % i, -bx[i + 1], -hd, -bx[i], zc0, "office", "carpet_grey"))
			conns.append({"f": f, "a": "corridor", "b": "ob%d" % i, "w": 1.0})
			conns.append({"f": f, "a": "corridor", "b": "oc%d" % i, "w": 1.0})
		if f == 0:
			rooms.append(_room(f, "foyer", -3.0, zc1, 3.0, hd, "corridor", "tiles_terracotta", {"open_to": "corridor"}))
			rooms.append(_room(f, "of0", -hw, zc1, -3.0, hd, "office", "carpet_grey"))
			rooms.append(_room(f, "of1", 3.0, zc1, hw, hd, "office", "carpet_grey"))
		else:
			rooms.append(_room(f, "of0", -hw, zc1, -4.0, hd, "office", "carpet_grey"))
			rooms.append(_room(f, "of1", -4.0, zc1, 4.0, hd, "office", "carpet_blue"))
			rooms.append(_room(f, "of2", 4.0, zc1, hw, hd, "office", "carpet_grey"))
			conns.append({"f": f, "a": "corridor", "b": "of2", "w": 1.0})
		conns.append({"f": f, "a": "corridor", "b": "of0", "w": 1.0})
		conns.append({"f": f, "a": "corridor", "b": "of1", "w": 1.0})
	return {
		"name": name, "type": "office", "pos": pos, "yaw": yaw, "w": w, "d": d, "floors": 2, "fh": 3.4,
		"ext": "stone", "int_wall": "paint_beige", "trim": "trim_white", "roof": "flat", "loot_table": "office",
		"rooms": rooms, "conns": conns,
		"ext_doors": [{"side": "front", "at": 0.0, "w": 2.0}],
		"stairs": [{"c": Vector2(0.0, (-hd + zc0) * 0.5), "rot": 2}],
		"win": {"spacing": 2.6, "w": 1.3, "sill": 0.9, "head": 2.4},
		"label": {"text": label, "side": "front", "y": 6.3, "size": 100},
		"extras": [{"t": "box", "mat": "stone", "lo": Vector3(-3.0, 0.0, hd), "hi": Vector3(-2.5, 3.2, hd + 1.8), "col": true},
			{"t": "box", "mat": "stone", "lo": Vector3(2.5, 0.0, hd), "hi": Vector3(3.0, 3.2, hd + 1.8), "col": true},
			{"t": "box", "mat": "stone", "lo": Vector3(-3.2, 3.2, hd), "hi": Vector3(3.2, 3.5, hd + 2.0), "col": true}],
	}


## Church: nave 13 x 26 m (gable along the length), vestry at the back, bell tower over the entrance.
static func church(name: String, pos: Vector2, yaw: float) -> Dictionary:
	var w := 13.0
	var d := 26.0
	var hw := w * 0.5
	var hd := d * 0.5
	var rooms := [
		_room(0, "nave", -hw, -hd + 4.0, hw, hd, "church_nave", "tiles_terracotta"),
		_room(0, "vestry", -hw, -hd, hw, -hd + 4.0, "church_vestry", "wood_floor_dark"),
	]
	var conns := [{"f": 0, "a": "nave", "b": "vestry", "w": 1.0, "at": 4.5}]
	return {
		"name": name, "type": "church", "pos": pos, "yaw": yaw, "w": w, "d": d, "floors": 1, "fh": 6.5,
		"ext": "stone", "int_wall": "plaster_cream", "trim": "trim_dark", "roof": "gable_z", "roof_mat": "shingles_dark",
		"pitch": 0.9, "loot_table": "church", "interior_range": 140.0, "rooms": rooms, "conns": conns,
		"ext_doors": [{"side": "front", "at": 0.0, "w": 2.2, "h": 3.2}, {"side": "left", "at": -hd + 2.0, "w": 1.0}],
		"win": {"spacing": 3.6, "w": 1.1, "sill": 2.0, "head": 5.2, "skip": ["front", "back"]},
		"extras": [
			# bell tower over the front door: 4 corner piers, a belfry, and a pyramid spire
			{"t": "box", "mat": "stone", "lo": Vector3(-2.2, 6.58, hd - 4.0), "hi": Vector3(2.2, 13.0, hd), "col": true},
			{"t": "box", "mat": "stone", "lo": Vector3(-2.2, 13.0, hd - 4.0), "hi": Vector3(-1.6, 15.5, hd - 3.4), "col": true},
			{"t": "box", "mat": "stone", "lo": Vector3(1.6, 13.0, hd - 4.0), "hi": Vector3(2.2, 15.5, hd - 3.4), "col": true},
			{"t": "box", "mat": "stone", "lo": Vector3(-2.2, 13.0, hd - 0.6), "hi": Vector3(-1.6, 15.5, hd), "col": true},
			{"t": "box", "mat": "stone", "lo": Vector3(1.6, 13.0, hd - 0.6), "hi": Vector3(2.2, 15.5, hd), "col": true},
			{"t": "box", "mat": "stone", "lo": Vector3(-2.3, 15.5, hd - 4.1), "hi": Vector3(2.3, 16.0, hd + 0.1), "col": true},
			{"t": "pyramid", "mat": "shingles_dark", "x": 0.0, "z": hd - 2.0, "y0": 16.0, "y1": 22.0, "r": 2.3},
			{"t": "box", "mat": "metal_dark", "lo": Vector3(-0.06, 22.0, hd - 2.06), "hi": Vector3(0.06, 23.4, hd - 1.94), "col": false},
			{"t": "box", "mat": "metal_dark", "lo": Vector3(-0.45, 22.75, hd - 2.06), "hi": Vector3(0.45, 22.87, hd - 1.94), "col": false},
		],
	}


## Single-storey suburban house (3 plans), gable roof; rooms: living, kitchen, bedrooms, bathroom.
## opts: roof ("gable_x" ridge along the front, "gable_z" gable end to the street), pitch, porch (front porch roof).
static func house(name: String, pos: Vector2, yaw: float, plan: int, ext: String, roof_mat: String, opts: Dictionary = {}) -> Dictionary:
	var rooms: Array
	var conns: Array
	var w: float
	var d: float
	var doors: Array
	match plan:
		0:
			w = 13.0
			d = 10.0
			rooms = [_room(0, "living", -6.5, 0.0, 0.5, 5.0, "house_living", "wood_floor"),
				_room(0, "kitchen", 0.5, 0.0, 6.5, 5.0, "house_kitchen", "tiles_white"),
				_room(0, "bed1", -6.5, -5.0, -1.5, 0.0, "house_bedroom", "carpet_beige"),
				_room(0, "bath", -1.5, -5.0, 1.5, 0.0, "apartment_bathroom", "tiles_blue", {"no_windows": true}),
				_room(0, "bed2", 1.5, -5.0, 6.5, 0.0, "house_bedroom", "carpet_blue")]
			conns = [{"a": "living", "b": "kitchen", "w": 1.2}, {"a": "living", "b": "bed1", "w": 0.9, "at": -2.2},
				{"a": "living", "b": "bath", "w": 0.9, "at": -0.4}, {"a": "kitchen", "b": "bed2", "w": 0.9, "at": 2.4}]
			doors = [{"side": "front", "at": -3.5, "w": 1.1}, {"side": "right", "at": 2.5, "w": 1.0}]
		1:
			w = 11.0
			d = 10.0
			# hall + bathroom 2.4 m wide (a 2 m bathroom only fits a tub and a toilet, no basin)
			rooms = [_room(0, "hall", -1.2, -1.0, 1.2, 5.0, "corridor", "wood_floor"),
				_room(0, "living", -5.5, 0.5, -1.2, 5.0, "house_living", "wood_floor"),
				_room(0, "kitchen", 1.2, 0.5, 5.5, 5.0, "house_kitchen", "tiles_white"),
				_room(0, "bed1", -5.5, -5.0, -1.2, 0.5, "house_bedroom", "carpet_beige"),
				_room(0, "bath", -1.2, -5.0, 1.2, -1.0, "apartment_bathroom", "tiles_blue", {"no_windows": true}),
				_room(0, "bed2", 1.2, -5.0, 5.5, 0.5, "house_bedroom", "carpet_grey")]
			conns = [{"a": "hall", "b": "living", "w": 1.0}, {"a": "hall", "b": "kitchen", "w": 1.0},
				{"a": "hall", "b": "bed1", "w": 0.9, "at": -0.2}, {"a": "hall", "b": "bed2", "w": 0.9, "at": -0.2},
				{"a": "hall", "b": "bath", "w": 0.9}]
			doors = [{"side": "front", "at": 0.0, "w": 1.1}]
		_:
			w = 14.0
			d = 10.0
			rooms = [_room(0, "living", -7.0, 0.0, 1.0, 5.0, "house_living", "wood_floor"),
				_room(0, "kitchen", 1.0, 0.0, 7.0, 5.0, "house_kitchen", "tiles_terracotta"),
				_room(0, "bed1", -7.0, -5.0, -2.5, 0.0, "house_bedroom", "carpet_beige"),
				_room(0, "bed2", -2.5, -5.0, 2.0, 0.0, "house_bedroom", "carpet_blue"),
				_room(0, "bath", 2.0, -5.0, 4.5, 0.0, "apartment_bathroom", "tiles_blue", {"no_windows": true}),
				_room(0, "util", 4.5, -5.0, 7.0, 0.0, "garage", "concrete_floor")]
			conns = [{"a": "living", "b": "kitchen", "w": 1.4}, {"a": "living", "b": "bed1", "w": 0.9, "at": -6.1},
				{"a": "living", "b": "bed2", "w": 0.9, "at": 0.4}, {"a": "kitchen", "b": "bath", "w": 0.9},
				{"a": "kitchen", "b": "util", "w": 0.9}]
			doors = [{"side": "front", "at": -2.0, "w": 1.1}, {"side": "back", "at": 5.75, "w": 1.0}]
	for c in conns:
		c["f"] = 0
	var roof: String = str(opts.get("roof", "gable_x"))
	var extras: Array = [{"t": "box", "mat": "concrete", "lo": Vector3(-1.5 + float(doors[0]["at"]), -0.2, d * 0.5), "hi": Vector3(1.5 + float(doors[0]["at"]), 0.06, d * 0.5 + 1.6), "col": true}]
	if opts.get("porch", false):
		var pa: float = float(doors[0]["at"])
		var trim: String = "trim_white"
		extras.append({"t": "box", "mat": str(opts.get("porch_roof", roof_mat)), "lo": Vector3(pa - 2.4, 2.55, d * 0.5), "hi": Vector3(pa + 2.4, 2.7, d * 0.5 + 2.0), "col": true})
		extras.append({"t": "box", "mat": trim, "lo": Vector3(pa - 2.3, 0.06, d * 0.5 + 1.75), "hi": Vector3(pa - 2.15, 2.55, d * 0.5 + 1.9), "col": true})
		extras.append({"t": "box", "mat": trim, "lo": Vector3(pa + 2.15, 0.06, d * 0.5 + 1.75), "hi": Vector3(pa + 2.3, 2.55, d * 0.5 + 1.9), "col": true})
	return {
		"name": name, "type": "house", "pos": pos, "yaw": yaw, "w": w, "d": d, "floors": 1, "fh": 2.9,
		"ext": ext, "int_wall": str(opts.get("int_wall", "paint_beige")), "trim": str(opts.get("trim", "trim_white")), "roof": roof, "roof_mat": roof_mat,
		"pitch": float(opts.get("pitch", 0.55)), "loot_table": "residential", "interior_range": 70.0, "rooms": rooms, "conns": conns,
		"ext_doors": doors, "win": {"spacing": 2.4, "w": 1.2, "sill": 0.9, "head": 2.15},
		"extras": extras,
	}


## Single-wide mobile home (trailer park): 14.5 x 4.6 m, living/kitchen at one end, bedroom at the other, bathroom
## between, door on the long side. Low flat roof, metal siding.
static func trailer(name: String, pos: Vector2, yaw: float, ext: String) -> Dictionary:
	var w := 14.5
	var d := 4.6
	var rooms := [_room(0, "living", -7.25, -2.3, -1.0, 2.3, "house_living", "carpet_beige"),
		_room(0, "kitchen", -1.0, -2.3, 2.6, 2.3, "house_kitchen", "lino_beige"),
		_room(0, "bath", 2.6, -2.3, 4.8, 2.3, "small_bathroom", "lino_grey", {"no_windows": true}),
		_room(0, "bed", 4.8, -2.3, 7.25, 2.3, "house_bedroom", "carpet_blue")]
	var conns := [{"f": 0, "a": "living", "b": "kitchen", "w": 1.2}, {"f": 0, "a": "kitchen", "b": "bath", "w": 0.8, "at": 1.4},
		{"f": 0, "a": "bath", "b": "bed", "w": 0.8, "at": 1.4}]
	return {
		"name": name, "type": "trailer", "pos": pos, "yaw": yaw, "w": w, "d": d, "floors": 1, "fh": 2.6, "base_y": 0.08,
		"ext": ext, "int_wall": "paint_beige", "trim": "trim_white", "roof": "flat", "parapet": 0.1, "hvac": false,
		"roof_mat": "metal_roof_grey", "loot_table": "residential", "interior_range": 60.0, "rooms": rooms, "conns": conns,
		"ext_doors": [{"side": "front", "at": -2.6, "w": 0.95}],
		"win": {"spacing": 2.2, "w": 1.0, "sill": 1.0, "head": 1.9},
		"extras": [
			# skirting down to the ground + entry steps
			{"t": "box", "mat": "metal_light", "lo": Vector3(-w * 0.5 + 0.1, -0.08, -d * 0.5 + 0.1), "hi": Vector3(w * 0.5 - 0.1, 0.0, d * 0.5 - 0.1), "col": true},
			{"t": "box", "mat": "boards_grey", "lo": Vector3(-3.6, -0.08, d * 0.5), "hi": Vector3(-1.6, 0.0, d * 0.5 + 1.2), "col": true},
		],
	}


## Small one-room building (concession stand / park kiosk) with a counter window.
static func kiosk(name: String, pos: Vector2, yaw: float, label: String, kind: String, table: String) -> Dictionary:
	return {
		"name": name, "type": "shops", "pos": pos, "yaw": yaw, "w": 7.0, "d": 5.0, "floors": 1, "fh": 3.0,
		"ext": "brick_brown", "int_wall": "paint_white", "trim": "trim_white", "roof": "flat", "parapet": 0.4, "hvac": false,
		"loot_table": table, "interior_range": 60.0,
		"rooms": [_room(0, "kiosk", -3.5, -2.5, 3.5, 2.5, kind, "concrete_floor")], "conns": [],
		"ext_doors": [{"side": "back", "at": 2.0, "w": 1.0}],
		"shopfront": [{"f": 0, "side": "front", "from": -2.8, "to": 2.8, "top": 2.2}],
		"win": {"none": true},
		"label": {"text": label, "side": "front", "y": 2.62, "size": 64},
	}


## Town hall: 2 floors, 24 x 15 m. Ground: reception off the foyer, records room, offices; upper: council chamber
## across the front, offices and a staff room at the back.
static func town_hall(name: String, pos: Vector2, yaw: float, label: String) -> Dictionary:
	var spec := office(name, pos, yaw, label)
	for r in spec["rooms"]:
		var nm: String = r["name"]
		var f: int = r["f"]
		if f == 0 and nm == "of0":
			r["kind"] = "townhall_reception"
		elif f == 0 and nm == "of1":
			r["kind"] = "townhall_records"
		elif f == 0 and nm == "oc1":
			r["kind"] = "townhall_records"
		elif f == 1 and nm == "of1":
			# council chamber: the front of the upper floor from the west end to x = 4
			r["kind"] = "townhall_chamber"
			r["floor"] = "wood_floor"
			r["x0"] = -float(spec["w"]) * 0.5
		elif f == 1 and nm == "ob0":
			r["kind"] = "staff_room"
	var keep: Array = []
	for r in spec["rooms"]:
		if not (int(r["f"]) == 1 and str(r["name"]) == "of0"):
			keep.append(r)
	spec["rooms"] = keep
	var kc: Array = []
	for c in spec["conns"]:
		if not (int(c["f"]) == 1 and (str(c["b"]) == "of0" or str(c["a"]) == "of0")):
			kc.append(c)
	spec["conns"] = kc
	return spec


## Detached single garage (car-sized door on the front).
static func garage(name: String, pos: Vector2, yaw: float, ext: String, roof_mat: String) -> Dictionary:
	return {
		"name": name, "type": "garage", "pos": pos, "yaw": yaw, "w": 4.6, "d": 7.0, "floors": 1, "fh": 2.9,
		"ext": ext, "int_wall": "paint_grey", "lining": "paint_grey", "roof": "gable_z", "roof_mat": roof_mat, "pitch": 0.45,
		"loot_table": "hardware", "interior_range": 60.0,
		"rooms": [_room(0, "garage", -2.3, -3.5, 2.3, 3.5, "garage", "concrete_floor")], "conns": [],
		"ext_doors": [{"side": "front", "at": 0.0, "w": 3.6, "h": 2.4, "kind": "bay"}, {"side": "left", "at": -2.55, "w": 0.9}],   # side door near the back corner leaves room for the parked car; 3.6 m door: Interiors2 parks the car up to 0.7 m off-centre (walkway to the side door) and an SUV must still clear the frame
		"win": {"skip": ["front", "back"], "spacing": 3.0, "w": 0.9, "sill": 1.2, "head": 2.0},
	}


## Farmhouse: 1 floor 14 x 10 m with a porch.
static func farmhouse(name: String, pos: Vector2, yaw: float, ext: String) -> Dictionary:
	var rooms := [_room(0, "living", -7.0, 0.0, 1.0, 5.0, "farmhouse_living", "wood_floor"),
		_room(0, "kitchen", 1.0, 0.0, 7.0, 5.0, "farmhouse_kitchen", "wood_floor"),
		_room(0, "bed1", -7.0, -5.0, -2.0, 0.0, "farmhouse_bedroom", "wood_floor_dark"),
		_room(0, "bath", -2.0, -5.0, 1.0, 0.0, "apartment_bathroom", "tiles_white", {"no_windows": true}),
		_room(0, "bed2", 1.0, -5.0, 7.0, 0.0, "farmhouse_bedroom", "wood_floor_dark")]
	var conns := [{"a": "living", "b": "kitchen", "w": 1.4}, {"a": "living", "b": "bed1", "w": 0.9},
		{"a": "living", "b": "bath", "w": 0.9, "at": -0.5}, {"a": "kitchen", "b": "bed2", "w": 0.9}]
	for c in conns:
		c["f"] = 0
	return {
		"name": name, "type": "farmhouse", "pos": pos, "yaw": yaw, "w": 14.0, "d": 10.0, "floors": 1, "fh": 3.0,
		"ext": ext, "int_wall": "paint_yellow", "trim": "trim_white", "roof": "gable_x", "roof_mat": "metal_roof_green",
		"pitch": 0.65, "loot_table": "farm", "interior_range": 80.0, "rooms": rooms, "conns": conns,
		"ext_doors": [{"side": "front", "at": -3.0, "w": 1.1}, {"side": "back", "at": 4.0, "w": 1.0}],
		"win": {"spacing": 2.5, "w": 1.1, "sill": 0.9, "head": 2.2},
		"extras": [
			{"t": "box", "mat": "wood_floor_dark", "lo": Vector3(-7.0, -0.2, 5.0), "hi": Vector3(7.0, 0.08, 7.2), "col": true},
			{"t": "box", "mat": "shingles_dark", "lo": Vector3(-7.2, 2.75, 5.0), "hi": Vector3(7.2, 2.9, 7.5), "col": true},
			{"t": "box", "mat": "trim_white", "lo": Vector3(-6.9, 0.08, 6.9), "hi": Vector3(-6.7, 2.75, 7.1), "col": true},
			{"t": "box", "mat": "trim_white", "lo": Vector3(6.7, 0.08, 6.9), "hi": Vector3(6.9, 2.75, 7.1), "col": true},
			{"t": "box", "mat": "trim_white", "lo": Vector3(-0.1, 0.08, 6.9), "hi": Vector3(0.1, 2.75, 7.1), "col": true},
		],
	}


## Barn: one open room 14 x 22 m, 5.5 m walls, big doors at both gable ends, red boards, metal roof.
static func barn(name: String, pos: Vector2, yaw: float, w: float = 14.0, d: float = 22.0, ext: String = "boards_red", roof_mat: String = "metal_roof_grey", back_door: bool = true) -> Dictionary:
	var doors: Array = [{"side": "front", "at": 0.0, "w": 4.5, "h": 4.2, "kind": "bay"}]
	if back_door:
		doors.append({"side": "back", "at": 0.0, "w": 4.5, "h": 4.2, "kind": "bay"})
	doors.append({"side": "left", "at": d * 0.18, "w": 1.1})
	return {
		"name": name, "type": "barn", "pos": pos, "yaw": yaw, "w": w, "d": d, "floors": 1, "fh": 5.5,
		"ext": ext, "lining": "boards_grey", "int_wall": "boards_grey", "trim": "trim_white", "roof": "gable_z",
		"roof_mat": roof_mat, "pitch": 0.75, "loot_table": "barn", "interior_range": 120.0,
		"rooms": [_room(0, "barn", -w * 0.5, -d * 0.5, w * 0.5, d * 0.5, "barn", "plowed")], "conns": [],
		"ext_doors": doors,
		"win": {"spacing": 4.5, "w": 1.0, "sill": 3.2, "head": 4.2, "skip": ["front", "back"]},
		"door_trim": "trim_white",
	}


## Equipment shed: long low steel building, 3 wide bays on the front (farm machinery), gable along its length.
static func machine_shed(name: String, pos: Vector2, yaw: float) -> Dictionary:
	var w := 18.0
	var d := 9.0
	return {
		"name": name, "type": "barn", "pos": pos, "yaw": yaw, "w": w, "d": d, "floors": 1, "fh": 4.6,
		"ext": "corrugated", "lining": "corrugated", "int_wall": "corrugated", "trim": "trim_grey", "roof": "gable_x",
		"roof_mat": "metal_roof_grey", "pitch": 0.25, "loot_table": "barn", "interior_range": 110.0,
		"rooms": [_room(0, "shed", -w * 0.5, -d * 0.5, w * 0.5, d * 0.5, "machine_shed", "gravel")], "conns": [],
		"ext_doors": [{"side": "front", "at": -5.0, "w": 4.6, "h": 3.8, "kind": "bay"}, {"side": "front", "at": 1.5, "w": 4.6, "h": 3.8, "kind": "bay"},
			{"side": "right", "at": 0.0, "w": 1.0}],
		"win": {"none": true},
		"door_trim": "trim_grey",
	}

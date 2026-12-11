extends RefCounted
## Tarkov-style gear model (pure logic, no UI). Usage: const InventoryGrid := preload("res://scripts/player/inventory_grid.gd")
##
## A player carries:
##   * equipment: eight slots (ItemDB.EQUIP_SLOTS): helmet, armor, rig, backpack, primary (long gun on the back),
##     sling (second long gun), holster (pistols only), melee. player.equipment = {slot: state}; a state is a Dictionary
##     with at least "id" (ItemDB id, guns as "weapon_m4") and any extra keys (e.g. "durability") that must survive moves.
##   * containers with cell grids (player.grids = {container: [entry, ...]}):
##       pockets  - always there, POCKET_GRID (4 separate 1x1 cells: only 1x1 items)
##       rig      - while a rig is worn: its ItemDB "grid"; small items only (RIG_MAX, no guns / packs / gear)
##       backpack - while a backpack is worn: its ItemDB "grid"; anything that fits
##     An entry is {key, count, x, y, rot, state}: key = the inventory key ("9mm", "medkit", "planks") or a stored gun
##     ("weapon_smg"); footprint ItemDB.footprint(key), swapped when rot.
##
## player.inventory (id -> count, ammo under its reserve key) stays the authoritative COUNT every other system reads and
## writes (crafting, building, reload, loot). sync() reconciles the grids with it: missing units are placed first-fit
## (ammo / meds into the rig, then pockets, then backpack; materials into the backpack), surplus units are taken out of
## the rig first, then pockets, then backpack (so reloading empties rig pouches first, like Tarkov). Units that fit
## nowhere are kept in player.gear_overflow (shown as UNSORTED in the inventory screen) - never lost.
## Owned guns (player.weapons) are either in a gun slot or stored as a grid entry.
##
## Public API (Player wraps these):
##   sync(p), layout(p) -> {containers: {c: {cols, rows, entries}}, equipment, overflow}
##   can_add(p, id, n) -> bool, free_gun_slot(p, weapon_id) -> String
##   move(p, src, dst) -> {ok, reason}      (see move() for the src / dst shapes; also check_move)
##   split(p, c, i, n[, dst_c, x, y, rot]) -> {ok, reason}  (n units of a stack into a new stack)
##   merge_loot(list, id, n) - add to a loot list topping up stacks first (stack caps: ItemDB.stack_size)
##   deconstruct(p, id, units) -> {ok, reason, item, removed, yield}
## Multiplayer: the gear belongs to the owning peer (multiplayer authority), like the inventory always did.

const ItemDB := preload("res://scripts/world/item_db.gd")

const POCKETS := "pockets"
const RIG := "rig"
const BACKPACK := "backpack"
const CONTAINERS := [POCKETS, RIG, BACKPACK]
const POCKET_GRID := Vector2i(4, 1)
const RIG_MAX := Vector2i(2, 2)   ## biggest footprint a rig pouch takes (either orientation)
const GUN_SLOTS := ["primary", "sling", "holster"]
const CONTAINER_SLOTS := [RIG, BACKPACK]
const NO_RIG_TYPES := ["weapon", "backpack", "rig", "armor", "helmet", "melee"]
const GUN_KEY := "weapon_"
## Legacy names kept for old callers.
const DEFAULT_COLS := 4
const DEFAULT_ROWS := 1
const WEAPON_PREFIX := "weapon:"


# ------------------------------------------------------------------ keys

static func is_gun_key(key: String) -> bool:
	return key.begins_with(GUN_KEY)


static func gun_key(weapon_id: String) -> String:
	return GUN_KEY + weapon_id


static func gun_id(key: String) -> String:
	return key.trim_prefix(GUN_KEY)


## Inventory / grid key for an ItemDB id or any alias ("ammo_9mm" -> "9mm", "weapon_m4" stays, "m4" -> "weapon_m4").
static func key_of(id: String) -> String:
	var k := id.strip_edges().to_lower()
	var aliases := {"5.56": "556", "rifle": "m4", "uzi": "smg", "m1911": "pistol", "remington": "shotgun"}
	k = str(aliases.get(k, k))
	if WeaponDB.has_weapon(k):
		return gun_key(k)
	var rk := ItemDB.reserve_key(k)
	if rk != "":
		return rk
	return k


## ItemDB id of a key ("9mm" -> "ammo_9mm"; others unchanged).
static func item_id(key: String) -> String:
	return ItemDB.canonical(key)


static func footprint(key: String, rot: bool = false) -> Vector2i:
	var fp: Vector2i = ItemDB.footprint(item_id(key))
	return Vector2i(fp.y, fp.x) if rot else fp


static func stack_cap(key: String) -> int:
	if is_gun_key(key):
		return 1
	return ItemDB.stack_size(item_id(key))   # materials / valuables: ItemDB.MATERIAL_STACK


static func default_state(key: String) -> Dictionary:
	var d: Dictionary = ItemDB.get_item(item_id(key))
	if d.has("max_durability"):
		return {"durability": float(d["max_durability"]), "max_durability": float(d["max_durability"])}
	return {}


# ------------------------------------------------------------------ state snapshots

## The live gear of a player as a state dict (the dictionaries are the player's own, so edits apply).
static func live(p) -> Dictionary:
	return {
		"equipment": p.equipment, "grids": p.grids, "inventory": p.inventory, "overflow": p.gear_overflow,
		"guns": _owned_guns(p), "ground": [], "loot": null,
	}


static func copy(st: Dictionary) -> Dictionary:
	return {
		"equipment": (st["equipment"] as Dictionary).duplicate(true), "grids": (st["grids"] as Dictionary).duplicate(true),
		"inventory": (st["inventory"] as Dictionary).duplicate(true), "overflow": (st["overflow"] as Dictionary).duplicate(true),
		"guns": (st["guns"] as Array).duplicate(), "ground": (st["ground"] as Array).duplicate(true),
		"loot": (st["loot"] as Array).duplicate(true) if st["loot"] is Array else null,
	}


static func _owned_guns(p) -> Array:
	var wc = p.get("weapons")
	return (wc.weapon_ids() as Array).duplicate() if wc != null and is_instance_valid(wc) else []


# ------------------------------------------------------------------ containers

static func grid_size(st: Dictionary, c: String) -> Vector2i:
	match c:
		POCKETS:
			return POCKET_GRID
		RIG, BACKPACK:
			var s: Dictionary = (st["equipment"] as Dictionary).get(c, {})
			return ItemDB.container_grid(str(s.get("id", ""))) if not s.is_empty() else Vector2i.ZERO
	return Vector2i.ZERO


static func active_containers(st: Dictionary) -> Array:
	var out: Array = []
	for c in CONTAINERS:
		if grid_size(st, c) != Vector2i.ZERO:
			out.append(c)
	return out


## Container rules (independent of free space): pockets take 1x1 items, rigs small kit only, backpacks anything.
static func accepts(c: String, key: String) -> bool:
	var fp := footprint(key)
	match c:
		POCKETS:
			return fp == Vector2i.ONE
		RIG:
			var t := ItemDB.item_type(item_id(key))
			if is_gun_key(key) or NO_RIG_TYPES.has(t):
				return false
			return fp.x <= RIG_MAX.x and fp.y <= RIG_MAX.y or fp.y <= RIG_MAX.x and fp.x <= RIG_MAX.y
		BACKPACK:
			return true
	return false


static func _entries(st: Dictionary, c: String) -> Array:
	var g: Dictionary = st["grids"]
	if not g.has(c):
		g[c] = []
	return g[c]


static func _occ(st: Dictionary, c: String, ignore: int = -1) -> PackedByteArray:
	var sz := grid_size(st, c)
	var occ := PackedByteArray()
	occ.resize(maxi(0, sz.x * sz.y))
	var es: Array = _entries(st, c)
	for i in es.size():
		if i == ignore:
			continue
		var e: Dictionary = es[i]
		var fp := footprint(str(e["key"]), bool(e["rot"]))
		for yy in range(int(e["y"]), int(e["y"]) + fp.y):
			for xx in range(int(e["x"]), int(e["x"]) + fp.x):
				if xx >= 0 and yy >= 0 and xx < sz.x and yy < sz.y:
					occ[yy * sz.x + xx] = 1
	return occ


static func _free(occ: PackedByteArray, sz: Vector2i, x: int, y: int, fp: Vector2i) -> bool:
	if x < 0 or y < 0 or x + fp.x > sz.x or y + fp.y > sz.y:
		return false
	for yy in range(y, y + fp.y):
		for xx in range(x, x + fp.x):
			if occ[yy * sz.x + xx] != 0:
				return false
	return true


## Would `key` fit at (x, y) in container c (rotation rot), ignoring entry `ignore` (the item being moved)?
static func fits_at(st: Dictionary, c: String, key: String, x: int, y: int, rot: bool, ignore: int = -1) -> bool:
	if not accepts(c, key):
		return false
	var sz := grid_size(st, c)
	if sz == Vector2i.ZERO:
		return false
	return _free(_occ(st, c, ignore), sz, x, y, footprint(key, rot))


## First free spot for key in c: {x, y, rot} (unrotated preferred), {} when it does not fit.
static func find_spot(st: Dictionary, c: String, key: String, ignore: int = -1) -> Dictionary:
	if not accepts(c, key):
		return {}
	var sz := grid_size(st, c)
	if sz == Vector2i.ZERO:
		return {}
	var occ := _occ(st, c, ignore)
	for rot in [false, true]:
		var fp := footprint(key, rot)
		if rot and fp.x == fp.y:
			break
		for y in range(0, sz.y - fp.y + 1):
			for x in range(0, sz.x - fp.x + 1):
				if _free(occ, sz, x, y, fp):
					return {"x": x, "y": y, "rot": rot}
	return {}


## Index of the entry covering cell (x, y) in c, or -1.
static func entry_at(st: Dictionary, c: String, x: int, y: int) -> int:
	var es: Array = _entries(st, c)
	for i in es.size():
		var e: Dictionary = es[i]
		var fp := footprint(str(e["key"]), bool(e["rot"]))
		if x >= int(e["x"]) and y >= int(e["y"]) and x < int(e["x"]) + fp.x and y < int(e["y"]) + fp.y:
			return i
	return -1


## Where new units of key go first.
static func priority(key: String) -> Array:
	if is_gun_key(key):
		return [BACKPACK]
	match ItemDB.item_type(item_id(key)):
		"ammo", "medical":
			return [RIG, POCKETS, BACKPACK]
		"consumable":
			return [POCKETS, RIG, BACKPACK]
	return [BACKPACK, POCKETS, RIG]


## Places n units of key (state copied onto every new entry). Tops up existing plain stacks first. Returns the units
## that fit nowhere.
static func place_auto(st: Dictionary, key: String, n: int, state: Dictionary = {}, order: Array = []) -> int:
	if order.is_empty():
		order = priority(key)
	var cap := stack_cap(key)
	var act := active_containers(st)
	if cap > 1 and state.is_empty():
		for c in order:
			if not act.has(c):
				continue
			for e in _entries(st, c):
				if n <= 0:
					break
				if str(e["key"]) == key and (e["state"] as Dictionary).is_empty() and int(e["count"]) < cap:
					var add := mini(n, cap - int(e["count"]))
					e["count"] = int(e["count"]) + add
					n -= add
	for c in order:
		if not act.has(c):
			continue
		while n > 0:
			var spot := find_spot(st, c, key)
			var take := mini(n, cap)
			if spot.is_empty():
				# no single free spot: tidy the container (biggest first) if that makes room - pickups only, a manual
				# move never reshuffles the grid
				if accepts(c, key) and _repack(st, c, {"key": key, "count": take, "x": 0, "y": 0, "rot": false, "state": state.duplicate(true)}):
					n -= take
					continue
				break
			_entries(st, c).append({"key": key, "count": take, "x": spot["x"], "y": spot["y"], "rot": spot["rot"],
				"state": state.duplicate(true)})
			n -= take
	return n


## Re-packs container c with `extra` added (largest footprints first, rotating when needed). Applies and returns true
## only when everything fits.
static func _repack(st: Dictionary, c: String, extra: Dictionary) -> bool:
	var sz := grid_size(st, c)
	if sz == Vector2i.ZERO:
		return false
	var base: Array = (_entries(st, c) as Array).duplicate(true)
	base.append(extra)
	# a few greedy orders (largest area / longest side / widest / tallest first); the first that packs wins
	for mode in 4:
		var es: Array = base.duplicate(true)
		var order: Array = range(es.size())
		order.sort_custom(func(a: int, b: int) -> bool:
			var fa := footprint(str(es[a]["key"]))
			var fb := footprint(str(es[b]["key"]))
			var ka: int = [fa.x * fa.y, maxi(fa.x, fa.y), fa.x, fa.y][mode]
			var kb: int = [fb.x * fb.y, maxi(fb.x, fb.y), fb.x, fb.y][mode]
			if ka == kb:
				return fa.x * fa.y > fb.x * fb.y if fa.x * fa.y != fb.x * fb.y else a < b
			return ka > kb)
		if _pack_into(st, c, sz, es, order):
			return true
	return false


static func _pack_into(st: Dictionary, c: String, sz: Vector2i, es: Array, order: Array) -> bool:
	var occ := PackedByteArray()
	occ.resize(sz.x * sz.y)
	for i in order:
		var e: Dictionary = es[i]
		var placed := false
		for rot in [false, true]:
			var fp := footprint(str(e["key"]), rot)
			for y in range(0, sz.y - fp.y + 1):
				for x in range(0, sz.x - fp.x + 1):
					if _free(occ, sz, x, y, fp):
						for yy in range(y, y + fp.y):
							for xx in range(x, x + fp.x):
								occ[yy * sz.x + xx] = 1
						e["x"] = x
						e["y"] = y
						e["rot"] = rot
						placed = true
						break
				if placed:
					break
			if placed:
				break
		if not placed:
			return false
	(st["grids"] as Dictionary)[c] = es
	return true


static func placed_counts(st: Dictionary) -> Dictionary:
	var out := {}
	for c in (st["grids"] as Dictionary):
		for e in (st["grids"][c] as Array):
			out[str(e["key"])] = int(out.get(str(e["key"]), 0)) + int(e["count"])
	return out


static func equipped_gun(st: Dictionary, weapon_id: String) -> String:
	for s in GUN_SLOTS:
		if str((st["equipment"] as Dictionary).get(s, {}).get("id", "")) == gun_key(weapon_id):
			return s
	return ""


## First free gun slot an auto-placed gun goes into ("" when none): pistols the holster, long guns primary then sling.
static func free_gun_slot_st(st: Dictionary, weapon_id: String) -> String:
	var key := gun_key(weapon_id)
	var order: Array = ["holster"] if ItemDB.equip_slot(key) == "holster" else ["primary", "sling"]
	for s in order:
		if ((st["equipment"] as Dictionary).get(s, {}) as Dictionary).is_empty() and ItemDB.slot_accepts(s, key):
			return s
	return ""


static func free_gun_slot(p, weapon_id: String) -> String:
	return free_gun_slot_st(live(p), weapon_id)


## Reconciles grids with inventory counts and owned guns (see header). Returns total overflow units.
static func sync_st(st: Dictionary) -> int:
	var eq: Dictionary = st["equipment"]
	var grids: Dictionary = st["grids"]
	var act := active_containers(st)
	# containers whose host is gone; entries outside a (resized) grid: their units get placed again below
	for c in grids.keys():
		if not act.has(c):
			grids.erase(c)
			continue
		var sz := grid_size(st, c)
		var keep: Array = []
		var occ := PackedByteArray()
		occ.resize(sz.x * sz.y)
		for e in (grids[c] as Array):
			if int(e["count"]) > stack_cap(str(e["key"])):   # older / bigger stack than the cap: the rest is re-placed below
				e["count"] = stack_cap(str(e["key"]))
			var fp := footprint(str(e["key"]), bool(e["rot"]))
			if accepts(c, str(e["key"])) and _free(occ, sz, int(e["x"]), int(e["y"]), fp) and int(e["count"]) > 0:
				for yy in range(int(e["y"]), int(e["y"]) + fp.y):
					for xx in range(int(e["x"]), int(e["x"]) + fp.x):
						occ[yy * sz.x + xx] = 1
				keep.append(e)
		grids[c] = keep
	for c in act:
		_entries(st, c)
	# gun slots: drop guns no longer owned; slot newly owned guns that are nowhere yet
	var guns: Array = st["guns"]
	for s in GUN_SLOTS:
		var id := str((eq.get(s, {}) as Dictionary).get("id", ""))
		if id != "" and (not is_gun_key(id) or not guns.has(gun_id(id))):
			eq[s] = {}
	var placed := placed_counts(st)
	for g in guns:
		if equipped_gun(st, str(g)) == "" and int(placed.get(gun_key(str(g)), 0)) <= 0:
			var fs := free_gun_slot_st(st, str(g))
			if fs != "":
				eq[fs] = {"id": gun_key(str(g))}
	# wanted units
	var want := {}
	for k in (st["inventory"] as Dictionary):
		if int(st["inventory"][k]) > 0:
			want[str(k)] = int(st["inventory"][k])
	for g in guns:
		if equipped_gun(st, str(g)) == "":
			want[gun_key(str(g))] = 1
	placed = placed_counts(st)
	# surplus: rig first, then pockets, then backpack; newest entries first
	for k in placed:
		var extra: int = int(placed[k]) - int(want.get(k, 0))
		for c in [RIG, POCKETS, BACKPACK]:
			if extra <= 0 or not grids.has(c):
				continue
			var es: Array = grids[c]
			for i in range(es.size() - 1, -1, -1):
				if extra <= 0:
					break
				if str(es[i]["key"]) != k:
					continue
				var take := mini(extra, int(es[i]["count"]))
				es[i]["count"] = int(es[i]["count"]) - take
				extra -= take
				if int(es[i]["count"]) <= 0:
					es.remove_at(i)
	# missing units
	placed = placed_counts(st)
	var over := {}
	var total := 0
	for k in want:
		var miss: int = int(want[k]) - int(placed.get(k, 0))
		if miss > 0:
			var left := place_auto(st, str(k), miss, default_state(str(k)))
			if left > 0:
				over[k] = left
				total += left
	st["overflow"].clear()
	for k in over:
		st["overflow"][k] = over[k]
	return total


static func sync(p) -> int:
	if p == null or not is_instance_valid(p) or p.get("grids") == null:
		return 0
	return sync_st(live(p))


## Current gear of a player (synced first).
static func layout(p) -> Dictionary:
	var out := {"containers": {}, "equipment": {}, "overflow": {}, "ok": true}
	if p == null or not is_instance_valid(p) or p.get("grids") == null:
		return out
	var st := live(p)
	sync_st(st)
	for c in active_containers(st):
		var sz := grid_size(st, c)
		out["containers"][c] = {"cols": sz.x, "rows": sz.y, "entries": (st["grids"][c] as Array).duplicate(true)}
	out["equipment"] = (st["equipment"] as Dictionary).duplicate(true)
	out["overflow"] = (st["overflow"] as Dictionary).duplicate()
	out["ok"] = (st["overflow"] as Dictionary).is_empty()
	return out


static func _overflow_total(st: Dictionary) -> int:
	var t := 0
	for k in (st["overflow"] as Dictionary):
		t += int(st["overflow"][k])
	return t


## Would n of item id fit right now? Mirrors Player.add_item (a gun you do not own needs a free slot or grid room; a
## gun you already own turns into rounds of its ammo). Nothing is changed.
static func can_add(p, id: String, n: int = 1) -> bool:
	if n <= 0:
		return true
	if p == null or not is_instance_valid(p) or p.get("grids") == null:
		return true
	var st := copy(live(p))
	var before := sync_st(st)
	_add_units(st, key_of(id), n)
	return sync_st(st) <= before


static func _add_units(st: Dictionary, key: String, n: int) -> void:
	if is_gun_key(key):
		var gid := gun_id(key)
		if (st["guns"] as Array).has(gid):
			var wd = WeaponDB.get_weapon(gid)
			if wd != null:
				st["inventory"][wd.caliber] = int(st["inventory"].get(wd.caliber, 0)) + WeaponDB.dup_pickup_rounds(wd)
		else:
			st["guns"].append(gid)
		return
	st["inventory"][key] = int(st["inventory"].get(key, 0)) + n


# ------------------------------------------------------------------ moves

## Moves one item (a whole stack / one worn piece) between containers, equipment slots, a loot container and the ground.
##   src: {"from": "grid", "c": container, "i": entry index} | {"from": "slot", "slot": s}
##        | {"from": "loot", "node": loot container, "i": contents index}
##   dst: {"to": "grid", "c": container ("" = auto), "x": x, "y": y, "rot": bool} (x < 0 = first free spot; dropping
##        onto a stack of the same item merges) | {"to": "slot", "slot": s} | {"to": "ground"} | {"to": "loot", "node": n}
## Slot swaps: the item already in a slot goes where the moved item came from (or anywhere it fits). A rig / backpack
## leaving its slot takes its contents along into the replacement, the rest is packed elsewhere and anything that still
## does not fit is dropped at your feet. Returns {ok, reason}. check_move() validates without changing anything.
static func move(p, src: Dictionary, dst: Dictionary) -> Dictionary:
	var r := _simulate(p, src, dst)
	if not bool(r["ok"]):
		return {"ok": false, "reason": str(r["reason"])}
	_commit(p, r["st"], src, dst)
	return {"ok": true, "reason": str(r.get("note", ""))}


## Splits n units off the stack at grids[c][i] into a new stack: at cell (x, y) of container dst_c when given (must be
## free), else the first free spot in the same container, then any other container. The counts do not change.
## Returns {ok, reason}.
static func split(p, c: String, i: int, n: int, dst_c: String = "", x: int = -1, y: int = -1, rot: bool = false) -> Dictionary:
	if p == null or not is_instance_valid(p) or p.get("grids") == null:
		return _fail("No player.")
	if p.has_method("is_multiplayer_authority") and p.is_inside_tree() and not p.is_multiplayer_authority():
		return _fail("Only the owning peer can move its gear.")
	var st := live(p)
	sync_st(st)
	var es: Array = (st["grids"] as Dictionary).get(c, [])
	if i < 0 or i >= es.size():
		return _fail("Nothing there.")
	var e: Dictionary = es[i]
	var key := str(e["key"])
	if n <= 0 or n >= int(e["count"]):
		return _fail("Pick fewer than %d to split." % int(e["count"]))
	var spot := {}
	var tc := dst_c
	if dst_c != "" and x >= 0:
		if not active_containers(st).has(dst_c) or not fits_at(st, dst_c, key, x, y, rot):
			return _fail("Doesn't fit there.")
		spot = {"x": x, "y": y, "rot": rot}
	else:
		for cc in [c] + priority(key):
			if active_containers(st).has(cc):
				spot = find_spot(st, cc, key)
				if not spot.is_empty():
					tc = cc
					break
	if spot.is_empty():
		return _fail("No room to split the stack.")
	e["count"] = int(e["count"]) - n
	_entries(st, tc).append({"key": key, "count": n, "x": int(spot["x"]), "y": int(spot["y"]), "rot": bool(spot["rot"]),
		"state": (e["state"] as Dictionary).duplicate(true)})
	if p.has_signal("inventory_changed"):
		p.emit_signal("inventory_changed")
	return {"ok": true, "reason": ""}


static func check_move(p, src: Dictionary, dst: Dictionary) -> Dictionary:
	var r := _simulate(p, src, dst)
	return {"ok": bool(r["ok"]), "reason": str(r["reason"])}


static func _loot_node(src: Dictionary, dst: Dictionary):
	if str(src.get("from", "")) == "loot":
		return src.get("node")
	if str(dst.get("to", "")) == "loot":
		return dst.get("node")
	return null


static func _fail(reason: String) -> Dictionary:
	return {"ok": false, "reason": reason}


static func _simulate(p, src: Dictionary, dst: Dictionary) -> Dictionary:
	if p == null or not is_instance_valid(p) or p.get("grids") == null:
		return _fail("No player.")
	if p.has_method("is_multiplayer_authority") and p.is_inside_tree() and not p.is_multiplayer_authority():
		return _fail("Only the owning peer can move its gear.")
	var st := copy(live(p))
	sync_st(st)
	var ln = _loot_node(src, dst)
	if ln != null:
		if not is_instance_valid(ln) or not ("contents" in ln):
			return _fail("Container is gone.")
		st["loot"] = (ln.contents as Array).duplicate(true)
	var before := _overflow_total(st)
	# ---- take the item out of its source
	var it := {}          # {key, count, state}
	var hole := {}        # where it came from (swap target): {c, x, y, rot} or {slot}
	var spill: Array = []  # contents of a container that left its slot: [{key, count, state}]
	match str(src.get("from", "")):
		"grid":
			var c := str(src.get("c", ""))
			var es: Array = (st["grids"] as Dictionary).get(c, [])
			var i := int(src.get("i", -1))
			if i < 0 or i >= es.size():
				return _fail("Nothing there.")
			var e: Dictionary = es[i]
			it = {"key": str(e["key"]), "count": int(e["count"]), "state": (e["state"] as Dictionary).duplicate(true)}
			hole = {"c": c, "x": int(e["x"]), "y": int(e["y"]), "rot": bool(e["rot"])}
			es.remove_at(i)
			_take_units(st, it)
		"slot":
			var s := str(src.get("slot", ""))
			var cur: Dictionary = (st["equipment"] as Dictionary).get(s, {})
			if cur.is_empty():
				return _fail("Slot is empty.")
			it = _state_to_item(cur)
			hole = {"slot": s}
			st["equipment"][s] = {}
			if is_gun_key(str(it["key"])):
				st["guns"].erase(gun_id(str(it["key"])))
			if CONTAINER_SLOTS.has(s):
				spill = _empty_container(st, s)
		"loot":
			var i := int(src.get("i", -1))
			if not (st["loot"] is Array) or i < 0 or i >= (st["loot"] as Array).size():
				return _fail("Nothing there.")
			var d: Dictionary = st["loot"][i]
			st["loot"].remove_at(i)
			var state := d.duplicate(true)
			state.erase("id")
			state.erase("count")
			it = {"key": key_of(str(d["id"])), "count": int(d.get("count", 1)), "state": state}
		_:
			return _fail("Bad source.")
	var key := str(it["key"])
	var note := ""
	# ---- put it into its destination
	match str(dst.get("to", "")):
		"grid":
			var c := str(dst.get("c", ""))
			var x := int(dst.get("x", -1))
			var y := int(dst.get("y", -1))
			var rot := bool(dst.get("rot", false))
			if is_gun_key(key) and (st["guns"] as Array).has(gun_id(key)):
				_dup_gun_to_ammo(st, key)
				note = "You already carry one - took its rounds."
			elif c == "":
				if place_auto(st, key, int(it["count"]), it["state"]) > 0:
					return _fail("No room for %s." % ItemDB.item_name(item_id(key)))
				_give_units(st, it)
			else:
				if not active_containers(st).has(c):
					return _fail("Can't put %s into itself." % ItemDB.item_name(item_id(key)) if hole.get("slot", "") == c else "No %s worn." % c)
				if not accepts(c, key):
					return _fail("%s does not fit in the %s." % [ItemDB.item_name(item_id(key)), _cname(c)])
				var tgt := entry_at(st, c, x, y) if x >= 0 else -1
				if tgt >= 0 and str(st["grids"][c][tgt]["key"]) == key and stack_cap(key) > 1 \
						and (it["state"] as Dictionary).is_empty() and (st["grids"][c][tgt]["state"] as Dictionary).is_empty():
					var room := stack_cap(key) - int(st["grids"][c][tgt]["count"])
					if room <= 0:
						return _fail("That stack is full.")
					var add := mini(room, int(it["count"]))
					st["grids"][c][tgt]["count"] = int(st["grids"][c][tgt]["count"]) + add
					_give_units(st, {"key": key, "count": add, "state": {}})
					var rest := int(it["count"]) - add
					if rest > 0:   # what does not fit the stack goes back where it came from
						if str(src.get("from", "")) == "loot":
							(st["loot"] as Array).insert(mini(int(src.get("i", 0)), (st["loot"] as Array).size()),
								{"id": item_id(key), "count": rest})
						elif not _put_back(st, hole, {"key": key, "count": rest, "state": {}}):
							return _fail("No room.")
				else:
					if x < 0:
						var spot := find_spot(st, c, key)
						if spot.is_empty():
							return _fail("No room in the %s." % _cname(c))
						x = int(spot["x"])
						y = int(spot["y"])
						rot = bool(spot["rot"])
					elif not fits_at(st, c, key, x, y, rot):
						return _fail("Doesn't fit there.")
					_entries(st, c).append({"key": key, "count": int(it["count"]), "x": x, "y": y, "rot": rot, "state": it["state"]})
					_give_units(st, it)
		"slot":
			var s := str(dst.get("slot", ""))
			if not ItemDB.EQUIP_SLOTS.has(s):
				return _fail("Bad slot.")
			if not ItemDB.slot_accepts(s, item_id(key)):
				return _fail("%s can't go in the %s slot." % [ItemDB.item_name(item_id(key)), s.to_upper()])
			if int(it["count"]) > 1:   # one piece goes on, the rest returns
				if not _put_back(st, hole, {"key": key, "count": int(it["count"]) - 1, "state": it["state"]}):
					return _fail("No room.")
				it["count"] = 1
			if is_gun_key(key) and (st["guns"] as Array).has(gun_id(key)):
				return _fail("You already carry that gun.")
			var occ: Dictionary = (st["equipment"] as Dictionary).get(s, {})
			var occ_spill: Array = []
			if not occ.is_empty():
				st["equipment"][s] = {}
				if is_gun_key(str(occ["id"])):
					st["guns"].erase(gun_id(str(occ["id"])))
				if CONTAINER_SLOTS.has(s):
					occ_spill = _empty_container(st, s)
			var state: Dictionary = (it["state"] as Dictionary).duplicate(true)
			state["id"] = item_id(key)
			st["equipment"][s] = state
			if is_gun_key(key):
				st["guns"].append(gun_id(key))
			spill.append_array(occ_spill)
			if not occ.is_empty():
				var oit := _state_to_item(occ)
				if not _put_back(st, hole, oit):
					return _fail("No room for %s." % ItemDB.item_name(str(occ["id"])))
		"ground":
			st["ground"].append(it)
		"loot":
			if not (st["loot"] is Array):
				return _fail("No container open.")
			merge_loot(st["loot"], item_id(key), int(it["count"]), it["state"])
			var gsz: Vector2i = ln.call("grid_size") if ln.has_method("grid_size") else Vector2i(8, 8)
			if not loot_fits(st["loot"], gsz):
				return _fail("The container is full.")
		_:
			return _fail("Bad destination.")
	# ---- a container's contents: into the replacement, then anywhere, the rest at your feet
	var dropped := 0
	for sp in spill:
		var order: Array = [str(sp.get("from", BACKPACK))] + priority(str(sp["key"]))
		var left := place_auto(st, str(sp["key"]), int(sp["count"]), sp["state"], order)
		var placed_n := int(sp["count"]) - left
		if placed_n > 0:
			_give_units(st, {"key": sp["key"], "count": placed_n, "state": sp["state"]})
		if left > 0:
			st["ground"].append({"key": sp["key"], "count": left, "state": sp["state"]})
			dropped += left
	if dropped > 0:
		note = "No room for everything - some items were dropped at your feet."
	if sync_st(st) > before:
		return _fail("No room.")
	return {"ok": true, "reason": "", "st": st, "note": note}


static func _cname(c: String) -> String:
	return {"pockets": "pockets", "rig": "rig", "backpack": "backpack"}.get(c, c)


## Adds n of item id to a loot list ([{id, count, ...state}]) like a pickup: tops up existing plain stacks of the same
## item first (up to its stack cap), then appends new stacks of at most the cap.
static func merge_loot(items: Array, id: String, n: int, state: Dictionary = {}) -> void:
	var cap := stack_cap(key_of(id))
	if cap > 1 and state.is_empty():
		for d in items:
			if n <= 0:
				break
			if str(d.get("id", "")) == id and d.size() <= 2 and int(d.get("count", 1)) < cap:
				var add := mini(n, cap - int(d.get("count", 1)))
				d["count"] = int(d.get("count", 1)) + add
				n -= add
	while n > 0:
		var take := mini(n, cap)
		var d := state.duplicate(true)
		d["id"] = id
		d["count"] = take
		items.append(d)
		n -= take


## A loot list ([{id, count}]) auto-packs into a gsz grid.
static func loot_fits(items: Array, gsz: Vector2i) -> bool:
	return bool(pack_loot(items, gsz)["ok"])


## First-fit pack of loot contents for display: {ok, rows, items: [{i, id, count, x, y, w, h, rot}]}. Rows grow past
## gsz.y only when needed (ok is false then).
static func pack_loot(items: Array, gsz: Vector2i) -> Dictionary:
	var rows := gsz.y
	var out: Array = []
	var ok := true
	var occ := PackedByteArray()
	occ.resize(gsz.x * 64)
	var order: Array = range(items.size())
	order.sort_custom(func(a: int, b: int) -> bool:
		var fa := footprint(key_of(str(items[a]["id"])))
		var fb := footprint(key_of(str(items[b]["id"])))
		return a < b if fa.x * fa.y == fb.x * fb.y else fa.x * fa.y > fb.x * fb.y)
	for i in order:
		var key := key_of(str(items[i]["id"]))
		var done := false
		for rot in [false, true]:
			var fp := footprint(key, rot)
			for y in range(0, 64 - fp.y + 1):
				for x in range(0, gsz.x - fp.x + 1):
					if _free(occ, Vector2i(gsz.x, 64), x, y, fp):
						for yy in range(y, y + fp.y):
							for xx in range(x, x + fp.x):
								occ[yy * gsz.x + xx] = 1
						out.append({"i": i, "id": str(items[i]["id"]), "count": int(items[i].get("count", 1)), "x": x, "y": y,
							"w": fp.x, "h": fp.y, "rot": rot})
						rows = maxi(rows, y + fp.y)
						done = true
						break
				if done:
					break
			if done:
				break
	if rows > gsz.y:
		ok = false
	return {"ok": ok, "rows": rows, "items": out}


static func _state_to_item(state: Dictionary) -> Dictionary:
	var s := state.duplicate(true)
	var id := str(s.get("id", ""))
	s.erase("id")
	return {"key": key_of(id), "count": 1, "state": s}


static func _take_units(st: Dictionary, it: Dictionary) -> void:
	var key := str(it["key"])
	if is_gun_key(key):
		st["guns"].erase(gun_id(key))
	else:
		var have := int(st["inventory"].get(key, 0)) - int(it["count"])
		if have > 0:
			st["inventory"][key] = have
		else:
			st["inventory"].erase(key)


static func _give_units(st: Dictionary, it: Dictionary) -> void:
	var key := str(it["key"])
	if is_gun_key(key):
		if not (st["guns"] as Array).has(gun_id(key)):
			st["guns"].append(gun_id(key))
	else:
		st["inventory"][key] = int(st["inventory"].get(key, 0)) + int(it["count"])


static func _dup_gun_to_ammo(st: Dictionary, key: String) -> void:
	var wd = WeaponDB.get_weapon(gun_id(key))
	if wd != null:
		st["inventory"][wd.caliber] = int(st["inventory"].get(wd.caliber, 0)) + WeaponDB.dup_pickup_rounds(wd)


## Removes every entry of a worn container (its units leave the counts too) and returns them for re-placing.
static func _empty_container(st: Dictionary, c: String) -> Array:
	var out: Array = []
	for e in ((st["grids"] as Dictionary).get(c, []) as Array):
		var it := {"key": str(e["key"]), "count": int(e["count"]), "state": (e["state"] as Dictionary).duplicate(true), "from": c}
		_take_units(st, it)
		out.append(it)
	(st["grids"] as Dictionary).erase(c)
	return out


## Puts an item back where another one came from (its old cell / slot), else anywhere it fits. False when nowhere.
static func _put_back(st: Dictionary, hole: Dictionary, it: Dictionary) -> bool:
	var key := str(it["key"])
	if hole.has("slot"):
		var s := str(hole["slot"])
		if ((st["equipment"] as Dictionary).get(s, {}) as Dictionary).is_empty() and ItemDB.slot_accepts(s, item_id(key)) \
				and int(it["count"]) == 1 and not (is_gun_key(key) and (st["guns"] as Array).has(gun_id(key))):
			var state: Dictionary = (it["state"] as Dictionary).duplicate(true)
			state["id"] = item_id(key)
			st["equipment"][s] = state
			if is_gun_key(key):
				st["guns"].append(gun_id(key))
			return true
	elif hole.has("c"):
		var c := str(hole["c"])
		if active_containers(st).has(c) and fits_at(st, c, key, int(hole["x"]), int(hole["y"]), bool(hole["rot"])):
			_entries(st, c).append({"key": key, "count": int(it["count"]), "x": int(hole["x"]), "y": int(hole["y"]),
				"rot": bool(hole["rot"]), "state": it["state"]})
			_give_units(st, it)
			return true
	if is_gun_key(key) and (st["guns"] as Array).has(gun_id(key)):
		return false
	if place_auto(st, key, int(it["count"]), it["state"]) > 0:
		return false
	_give_units(st, it)
	return true


## Writes a simulated state back into the player and performs the side effects (guns, ground drops, loot contents).
static func _commit(p, st: Dictionary, src: Dictionary, dst: Dictionary) -> void:
	var old_eq: Dictionary = (p.equipment as Dictionary).duplicate(true)
	var wc = p.get("weapons")
	var had: Array = _owned_guns(p)
	var now: Array = st["guns"]
	if wc != null:
		for g in had:
			if not now.has(g):
				wc.remove_weapon(str(g))
		for g in now:
			if not had.has(g):
				wc.give_weapon(str(g))
	p.inventory.clear()
	for k in (st["inventory"] as Dictionary):
		p.inventory[k] = st["inventory"][k]
	p.grids.clear()
	for c in (st["grids"] as Dictionary):
		p.grids[c] = st["grids"][c]
	p.equipment.clear()
	for s in (st["equipment"] as Dictionary):
		p.equipment[s] = st["equipment"][s]
	var ln = _loot_node(src, dst)
	if ln != null and st["loot"] is Array:
		if ln.has_method("set_contents"):
			ln.call("set_contents", st["loot"])
		else:
			ln.contents = st["loot"]
	for g in (st["ground"] as Array):
		if p.has_method("drop_to_ground"):
			p.drop_to_ground(item_id(str(g["key"])), int(g["count"]), g["state"])
	sync(p)
	if p.has_method("_gear_changed"):
		p._gear_changed(old_eq)


# ------------------------------------------------------------------ deconstruct

## Breaks `units` of an item down into planks / scrap. Weapons: one per call; ammo: one unit = ItemDB.deconstruct_unit
## rounds. Atomic: nothing changes unless the materials also fit after the item is gone.
static func deconstruct(p, id: String, units: int = 1) -> Dictionary:
	var res := {"ok": false, "reason": "", "item": id, "removed": 0, "yield": {}}
	if p == null or not is_instance_valid(p):
		res["reason"] = "No player."
		return res
	if p.has_method("is_multiplayer_authority") and p.is_inside_tree() and not p.is_multiplayer_authority():
		res["reason"] = "Only the owning peer can deconstruct its inventory."
		return res
	var key := key_of(id)
	var iid := item_id(key)
	res["item"] = iid
	var per: Dictionary = ItemDB.deconstruct_yield(iid)
	if per.is_empty():
		res["reason"] = "%s cannot be deconstructed." % ItemDB.item_name(iid)
		return res
	var st := copy(live(p))
	var before := sync_st(st)
	var have := 0
	var gun := is_gun_key(key)
	if gun:
		have = 1 if (st["guns"] as Array).has(gun_id(key)) else 0
		units = 1
	else:
		have = int(st["inventory"].get(key, 0))
	if have <= 0 or units <= 0:
		res["reason"] = "You do not have %s." % ItemDB.item_name(iid)
		return res
	var unit: int = 1 if gun else ItemDB.deconstruct_unit(iid)
	var removed := mini(have, unit * units)
	var batches := int(ceil(float(removed) / float(unit)))
	var gain := {}
	for m in per:
		gain[str(m)] = int(per[m]) * batches
	if gun:
		st["guns"].erase(gun_id(key))
	else:
		st["inventory"][key] = have - removed
	for m in gain:
		st["inventory"][m] = int(st["inventory"].get(m, 0)) + int(gain[m])
	if sync_st(st) > before:
		res["reason"] = "Not enough room for the materials. Free some space first."
		return res
	var got: int = int(p.remove_item(gun_id(key) if gun else key, removed))
	if got <= 0:
		res["reason"] = "Could not remove %s." % ItemDB.item_name(iid)
		return res
	for m in gain:
		ItemDB.give_to(p, str(m), int(gain[m]))
	res["ok"] = true
	res["removed"] = got
	res["yield"] = gain
	return res

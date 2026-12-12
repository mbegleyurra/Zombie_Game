extends RefCounted
## Where guns and gun ammo really turn up (owner: players start without a gun - a pocket knife at most - and must
## FIND guns, placed where they would really be). Applied by LootContainer._ready to every container (baked or rolled)
## on every peer, deterministic per (loot_id, table, kind, room, label) like ToolLoot / ArmorSystem.bonus_loot:
##   1. filter: guns are taken out of places nobody keeps one (fridges, bathroom sinks, kitchen cupboards, pharmacy
##      shelves, hospital cabinets, grocery shelves, ...). Dungeon chests keep theirs (a reward).
##   2. bonus: places that DO hold guns get a deterministic chance of one, with 1-2 magazines of its own ammo:
##      police armory gun racks / gun cabinets / ammo crates, police evidence lockers, bedroom wardrobes / dressers
##      (a pistol or a home-defence shotgun, rare), farmhouse bedrooms (a shotgun, less rare), barns, garages,
##      shop checkouts (a pistol under the counter), bank deposit boxes.
## World 2 containers carry the room ("interior_kind" meta) and a label; classic-world containers only have kind +
## table, so they are matched by those.
## The census / placement check is tests/t_gun_loot.gd.

const GUNS := ["weapon_pistol", "weapon_smg", "weapon_m4", "weapon_shotgun"]
const AMMO_OF := {"weapon_pistol": "ammo_9mm", "weapon_smg": "ammo_9mm", "weapon_m4": "ammo_556", "weapon_shotgun": "ammo_12ga"}
const MAG := {"weapon_pistol": 9, "weapon_smg": 20, "weapon_m4": 30, "weapon_shotgun": 4}

## World 2 rooms where a gun may be kept (anything else loses its guns).
const GUN_ROOMS := ["police_armory", "police_office", "house_bedroom", "farmhouse_bedroom", "apartment_bedroom",
	"hotel_room", "garage", "barn", "machine_shed", "warehouse_floor", "bank_vault", "gas_shop", "liquor_store", "kiosk",
	"military_armory", "military_barracks"]
## Classic world (no room): container kinds that may hold a gun; the hospital table never does.
const GUN_KINDS := ["locker", "weapon_rack", "evidence_locker", "crate", "pallet_crate", "cupboard", "shelf", "register"]
const NO_GUN_TABLES := ["hospital"]

## Bonus rules, first match wins. key: "room|label" (world 2) or "table|kind" (classic). value:
## [chance of a gun, {gun: weight}, chance of extra ammo only (all calibres the room stocks)]
const BONUS := {
	"police_armory|Gun Rack": [0.85, {"weapon_shotgun": 4, "weapon_m4": 3, "weapon_pistol": 2, "weapon_smg": 1}, 0.5],
	"police_armory|Gun Cabinet": [0.55, {"weapon_pistol": 3, "weapon_shotgun": 2, "weapon_smg": 1, "weapon_m4": 1}, 0.6],
	"police_armory|Ammo Crate": [0.0, {}, 1.0],
	"police_armory|Metal Shelving": [0.2, {"weapon_pistol": 2, "weapon_shotgun": 1}, 0.8],
	"police_office|Evidence Locker": [0.3, {"weapon_pistol": 3, "weapon_smg": 2}, 0.3],
	"house_bedroom|Wardrobe": [0.025, {"weapon_pistol": 3, "weapon_shotgun": 2}, 0.0],
	"house_bedroom|Dresser": [0.025, {"weapon_pistol": 4, "weapon_shotgun": 1}, 0.0],
	"apartment_bedroom|Wardrobe": [0.02, {"weapon_pistol": 4, "weapon_shotgun": 1}, 0.0],
	"apartment_bedroom|Dresser": [0.02, {"weapon_pistol": 1}, 0.0],
	"hotel_room|Wardrobe": [0.015, {"weapon_pistol": 1}, 0.0],
	"farmhouse_bedroom|Wardrobe": [0.15, {"weapon_shotgun": 4, "weapon_pistol": 1}, 0.0],
	"farmhouse_bedroom|Dresser": [0.08, {"weapon_shotgun": 2, "weapon_pistol": 1}, 0.0],
	"barn|Crate": [0.06, {"weapon_shotgun": 1}, 0.1],
	"machine_shed|Metal Shelving": [0.1, {"weapon_shotgun": 1}, 0.2],
	"garage|Metal Shelving": [0.02, {"weapon_shotgun": 2, "weapon_pistol": 1}, 0.05],
	"gas_shop|Checkout": [0.25, {"weapon_pistol": 1}, 0.0],
	"liquor_store|Checkout": [0.3, {"weapon_pistol": 3, "weapon_shotgun": 1}, 0.0],
	"kiosk|Checkout": [0.15, {"weapon_pistol": 1}, 0.0],
	"bank_vault|Deposit Boxes": [0.12, {"weapon_pistol": 1}, 0.0],
	"military_armory|*": [0.9, {"weapon_m4": 5, "weapon_pistol": 2, "weapon_shotgun": 1}, 0.8],
	"military_barracks|*": [0.08, {"weapon_pistol": 2, "weapon_m4": 1}, 0.2],
	# classic world (table|kind)
	"police|weapon_rack": [0.85, {"weapon_shotgun": 4, "weapon_m4": 3, "weapon_pistol": 2, "weapon_smg": 1}, 0.5],
	"police|locker": [0.45, {"weapon_pistol": 3, "weapon_shotgun": 1}, 0.5],
	"police|evidence_locker": [0.3, {"weapon_pistol": 3, "weapon_smg": 2}, 0.3],
	"farm|cupboard": [0.15, {"weapon_shotgun": 4, "weapon_pistol": 1}, 0.1],
	"barn|crate": [0.05, {"weapon_shotgun": 1}, 0.1],
	"gas_station|register": [0.25, {"weapon_pistol": 1}, 0.0],
}
## Ammo stocked by the "ammo only" roll, by room / table.
const STOCK_AMMO := {
	"police_armory": ["ammo_9mm", "ammo_12ga", "ammo_556"], "police": ["ammo_9mm", "ammo_12ga", "ammo_556"],
	"military_armory": ["ammo_556", "ammo_9mm"], "military_barracks": ["ammo_556", "ammo_9mm"],
}


static func gun_allowed(table: String, kind: String, room: String) -> bool:
	if table.begins_with("dungeon"):
		return true
	if room != "":
		return GUN_ROOMS.has(room)
	if NO_GUN_TABLES.has(table):
		return false
	return GUN_KINDS.has(kind)


static func _rule(table: String, kind: String, room: String, label: String) -> Array:
	if room != "":
		for k in ["%s|%s" % [room, label], "%s|*" % room]:
			if BONUS.has(k):
				return BONUS[k]
		return []
	return BONUS.get("%s|%s" % [table, kind], [])


static func _pick(rng: RandomNumberGenerator, weights: Dictionary) -> String:
	var total := 0.0
	for k in weights:
		total += float(weights[k])
	var r := rng.randf() * total
	for k in weights:
		r -= float(weights[k])
		if r <= 0.0:
			return str(k)
	return str(weights.keys()[0])


## Contents after the filter + bonus. `contents` = [{id, count}, ...] (ids as in loot tables).
static func adjust(contents: Array, loot_id: int, table: String, kind: String, room: String = "", label: String = "") -> Array:
	var out: Array = []
	var allowed := gun_allowed(table, kind, room)
	for it in contents:
		if not allowed and GUNS.has(str((it as Dictionary).get("id", ""))):
			continue
		out.append(it)
	if loot_id < 0 or not allowed:
		return out
	var rule := _rule(table, kind, room, label)
	if rule.is_empty():
		return out
	var rng := RandomNumberGenerator.new()
	rng.seed = hash("gun_bonus|%d|%s|%s|%s|%s" % [loot_id, table, kind, room, label])
	if rng.randf() < float(rule[0]) and not (rule[1] as Dictionary).is_empty():
		var g := _pick(rng, rule[1])
		out.append({"id": g, "count": 1})
		out.append({"id": AMMO_OF[g], "count": int(MAG[g]) * rng.randi_range(1, 2)})
	if rng.randf() < float(rule[2]):
		var stock: Array = STOCK_AMMO.get(room if room != "" else table, [])
		if not stock.is_empty():
			var a: String = stock[rng.randi() % stock.size()]
			var per := {"ammo_9mm": 9, "ammo_556": 30, "ammo_12ga": 4}
			out.append({"id": a, "count": int(per[a]) * rng.randi_range(2, 4)})
	return out


## For a container node (reads loot_id / table / kind / label exports and the "interior_kind" meta).
static func adjust_for(c: Node, contents: Array) -> Array:
	return adjust(contents, int(c.get("loot_id")), str(c.get("table")), str(c.get("kind")),
		str(c.get_meta("interior_kind", "")), str(c.get("label")))

extends RefCounted
## Where guns and gun ammo really turn up (owner: players start without a gun - a pocket knife at most - and must
## FIND guns, placed where they would really be). Applied by LootContainer._ready to every container (baked or rolled)
## on every peer, deterministic per (loot_id, table, kind, room, label) like ToolLoot / ArmorSystem.bonus_loot:
##   1. filter: guns are taken out of places nobody keeps one (fridges, bathroom sinks, kitchen cupboards, pharmacy
##      shelves, hospital cabinets, grocery shelves, ...). Dungeon chests keep theirs (a reward).
##   2. bonus: places that DO hold guns get a deterministic chance of one, with GUN_MAGS magazines of its own ammo,
##      the gun chosen by context from all ten: police armory gun racks / gun cabinets / ammo crates (carbines, SMGs,
##      service pistols, a seized AKM), police evidence lockers, bedroom wardrobes / dressers (handguns, now and then a
##      shotgun or deer rifle), farmhouse bedrooms / living rooms and barns (shotguns, the scoped Remington 700, the
##      sawed-off, an old revolver), garages, shop checkouts (a handgun or a sawed-off under the counter), bank
##      deposit boxes. Some places also stock loose ammo of the calibres used there (STOCK_AMMO).
## World 2 containers carry the room ("interior_kind" meta) and a label; classic-world containers only have kind +
## table, so they are matched by those.
## The census / placement check is tests/t_gun_loot.gd.

const GUNS := ["weapon_pistol", "weapon_glock", "weapon_revolver", "weapon_smg", "weapon_apc9", "weapon_m4", "weapon_akm",
	"weapon_rem700", "weapon_shotgun", "weapon_sawedoff"]
const AMMO_OF := {"weapon_pistol": "ammo_9mm", "weapon_glock": "ammo_9mm", "weapon_revolver": "ammo_357",
	"weapon_smg": "ammo_9mm", "weapon_apc9": "ammo_9mm", "weapon_m4": "ammo_556", "weapon_akm": "ammo_762",
	"weapon_rem700": "ammo_308", "weapon_shotgun": "ammo_12ga", "weapon_sawedoff": "ammo_12ga"}
const MAG := {"weapon_pistol": 9, "weapon_glock": 17, "weapon_revolver": 6, "weapon_smg": 20, "weapon_apc9": 30,
	"weapon_m4": 30, "weapon_akm": 30, "weapon_rem700": 5, "weapon_shotgun": 4, "weapon_sawedoff": 2}
## Rounds per "magazine" of loose ammo handed out by the ammo-only roll, by ammo item.
const AMMO_PER := {"ammo_9mm": 9, "ammo_556": 30, "ammo_12ga": 4, "ammo_357": 6, "ammo_762": 30, "ammo_308": 5}
## Magazines of its own ammo that come with a found gun (min, max).
const GUN_MAGS := Vector2i(2, 3)

## World 2 rooms where a gun may be kept (anything else loses its guns).
const GUN_ROOMS := ["police_armory", "police_office", "house_bedroom", "farmhouse_bedroom", "apartment_bedroom",
	"hotel_room", "garage", "barn", "machine_shed", "warehouse_floor", "bank_vault", "gas_shop", "liquor_store", "kiosk",
	"military_armory", "military_barracks", "farmhouse_living", "house_living", "staff_room", "fire_bunks"]
## Classic world (no room): container kinds that may hold a gun; the hospital table never does.
const GUN_KINDS := ["locker", "weapon_rack", "evidence_locker", "crate", "pallet_crate", "cupboard", "shelf", "register"]
const NO_GUN_TABLES := ["hospital"]

## Bonus rules, first match wins. key: "room|label" (world 2) or "table|kind" (classic). value:
## [chance of a gun, {gun: weight}, chance of extra ammo only (all calibres the room stocks)]
const BONUS := {
	# police: service pistols, patrol shotguns and carbines, SWAT SMGs, a seized AK and a marksman's rifle
	"police_armory|Gun Rack": [0.9, {"weapon_shotgun": 3, "weapon_m4": 3, "weapon_apc9": 2, "weapon_akm": 2, "weapon_rem700": 1}, 0.6],
	"police_armory|Gun Cabinet": [0.75, {"weapon_glock": 3, "weapon_pistol": 2, "weapon_apc9": 2, "weapon_smg": 1,
		"weapon_m4": 1, "weapon_revolver": 1}, 0.6],
	"police_armory|Ammo Crate": [0.0, {}, 1.0],
	"police_armory|Metal Shelving": [0.25, {"weapon_glock": 2, "weapon_shotgun": 1}, 0.8],
	"police_office|Evidence Locker": [0.5, {"weapon_pistol": 2, "weapon_revolver": 2, "weapon_smg": 2, "weapon_akm": 1,
		"weapon_sawedoff": 1}, 0.3],
	# homes: a handgun in the bedroom (now and then the shotgun or the deer rifle in the wardrobe)
	"house_bedroom|Wardrobe": [0.04, {"weapon_pistol": 2, "weapon_glock": 2, "weapon_revolver": 2, "weapon_shotgun": 2,
		"weapon_rem700": 1}, 0.03],
	"house_bedroom|Dresser": [0.035, {"weapon_pistol": 3, "weapon_glock": 3, "weapon_revolver": 2, "weapon_shotgun": 1}, 0.03],
	"house_living|Dresser": [0.015, {"weapon_revolver": 1, "weapon_pistol": 1}, 0.0],
	"apartment_bedroom|Wardrobe": [0.03, {"weapon_glock": 2, "weapon_pistol": 2, "weapon_revolver": 1, "weapon_sawedoff": 1}, 0.0],
	"apartment_bedroom|Dresser": [0.025, {"weapon_glock": 1, "weapon_pistol": 1}, 0.0],
	"hotel_room|Wardrobe": [0.03, {"weapon_glock": 1, "weapon_pistol": 1, "weapon_smg": 1}, 0.0],
	# farms: the shotgun and the deer rifle, an old revolver in the dresser; shells and rifle rounds in the barn
	"farmhouse_bedroom|Wardrobe": [0.3, {"weapon_shotgun": 3, "weapon_rem700": 3, "weapon_sawedoff": 1, "weapon_revolver": 1}, 0.2],
	"farmhouse_bedroom|Dresser": [0.15, {"weapon_revolver": 2, "weapon_shotgun": 1, "weapon_pistol": 1}, 0.2],
	"farmhouse_living|Dresser": [0.15, {"weapon_rem700": 1, "weapon_shotgun": 1}, 0.2],
	"barn|Crate": [0.15, {"weapon_shotgun": 1, "weapon_sawedoff": 1, "weapon_rem700": 1}, 0.3],
	"machine_shed|Metal Shelving": [0.2, {"weapon_shotgun": 1, "weapon_sawedoff": 1}, 0.3],
	"warehouse_floor|Crate": [0.5, {"weapon_akm": 2, "weapon_apc9": 1, "weapon_sawedoff": 1, "weapon_m4": 1}, 0.4],
	"staff_room|Lockers": [0.15, {"weapon_glock": 2, "weapon_apc9": 1, "weapon_revolver": 1}, 0.2],
	"fire_bunks|Footlocker": [0.15, {"weapon_shotgun": 1, "weapon_revolver": 1, "weapon_rem700": 1}, 0.2],
	"garage|Tool Chest": [0.02, {"weapon_revolver": 1, "weapon_sawedoff": 1, "weapon_pistol": 1}, 0.02],
	"garage|Metal Shelving": [0.03, {"weapon_shotgun": 2, "weapon_sawedoff": 1, "weapon_pistol": 1}, 0.05],
	# shopkeepers: a handgun or a cut-down shotgun under the counter
	"gas_shop|Checkout": [0.3, {"weapon_pistol": 1, "weapon_glock": 1, "weapon_revolver": 1}, 0.0],
	"liquor_store|Checkout": [0.35, {"weapon_revolver": 2, "weapon_pistol": 2, "weapon_sawedoff": 1, "weapon_glock": 1}, 0.0],
	"kiosk|Checkout": [0.2, {"weapon_pistol": 1, "weapon_glock": 1}, 0.0],
	"bank_vault|Deposit Boxes": [0.15, {"weapon_pistol": 1, "weapon_revolver": 1, "weapon_glock": 1}, 0.0],
	"military_armory|*": [0.9, {"weapon_m4": 5, "weapon_akm": 2, "weapon_glock": 2, "weapon_pistol": 1, "weapon_shotgun": 1}, 0.8],
	"military_barracks|*": [0.08, {"weapon_glock": 2, "weapon_m4": 1}, 0.2],
	# classic world (table|kind)
	"police|weapon_rack": [0.85, {"weapon_shotgun": 3, "weapon_m4": 3, "weapon_apc9": 2, "weapon_akm": 1, "weapon_rem700": 1}, 0.5],
	"police|locker": [0.55, {"weapon_glock": 3, "weapon_pistol": 1, "weapon_shotgun": 1, "weapon_revolver": 1}, 0.5],
	"police|shelf": [0.3, {"weapon_glock": 1, "weapon_apc9": 1, "weapon_revolver": 1}, 0.4],
	"police|crate": [0.3, {"weapon_apc9": 1, "weapon_akm": 1, "weapon_m4": 1}, 0.5],
	"police|evidence_locker": [0.3, {"weapon_pistol": 2, "weapon_smg": 2, "weapon_akm": 1, "weapon_sawedoff": 1}, 0.3],
	"farm|cupboard": [0.2, {"weapon_shotgun": 3, "weapon_rem700": 2, "weapon_revolver": 1, "weapon_sawedoff": 1}, 0.15],
	"barn|crate": [0.15, {"weapon_shotgun": 1, "weapon_sawedoff": 2, "weapon_rem700": 1}, 0.2],
	"church|crate": [0.15, {"weapon_revolver": 2, "weapon_sawedoff": 1}, 0.0],
	# the classic world's dungeons: old caches hold the rarer guns
	"dungeon_chest|crate": [0.3, {"weapon_akm": 2, "weapon_apc9": 2, "weapon_sawedoff": 1, "weapon_revolver": 1, "weapon_glock": 1}, 0.5],
	"dungeon_gold|crate": [0.5, {"weapon_akm": 2, "weapon_apc9": 1, "weapon_rem700": 1, "weapon_glock": 1}, 0.5],
	"gas_station|register": [0.25, {"weapon_pistol": 1, "weapon_glock": 1, "weapon_revolver": 1}, 0.0],
}
## Ammo stocked by the "ammo only" roll, by room / table.
const STOCK_AMMO := {
	"police_armory": ["ammo_9mm", "ammo_12ga", "ammo_556", "ammo_762", "ammo_9mm"],
	"police": ["ammo_9mm", "ammo_12ga", "ammo_556", "ammo_762"], "police_office": ["ammo_9mm", "ammo_357", "ammo_762"],
	"military_armory": ["ammo_556", "ammo_9mm", "ammo_762"], "military_barracks": ["ammo_556", "ammo_9mm", "ammo_762"],
	"house_bedroom": ["ammo_9mm", "ammo_357", "ammo_12ga"],
	"farmhouse_bedroom": ["ammo_12ga", "ammo_308", "ammo_357"], "farmhouse_living": ["ammo_12ga", "ammo_308"],
	"barn": ["ammo_12ga", "ammo_308"], "machine_shed": ["ammo_12ga", "ammo_308"], "garage": ["ammo_12ga", "ammo_9mm"],
	"farm": ["ammo_12ga", "ammo_308"],
	"warehouse_floor": ["ammo_762", "ammo_9mm", "ammo_12ga"],
	"dungeon_chest": ["ammo_762", "ammo_9mm", "ammo_357"], "dungeon_gold": ["ammo_762", "ammo_308"], "church": ["ammo_357"],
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
		out.append({"id": AMMO_OF[g], "count": int(MAG[g]) * rng.randi_range(GUN_MAGS.x, GUN_MAGS.y)})
	if rng.randf() < float(rule[2]):
		var stock: Array = STOCK_AMMO.get(room if room != "" else table, [])
		if not stock.is_empty():
			var a: String = stock[rng.randi() % stock.size()]
			out.append({"id": a, "count": int(AMMO_PER[a]) * rng.randi_range(2, 4)})
	return out


## For a container node (reads loot_id / table / kind / label exports and the "interior_kind" meta).
static func adjust_for(c: Node, contents: Array) -> Array:
	return adjust(contents, int(c.get("loot_id")), str(c.get("table")), str(c.get("kind")),
		str(c.get_meta("interior_kind", "")), str(c.get("label")))

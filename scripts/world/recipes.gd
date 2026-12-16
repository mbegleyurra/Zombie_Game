extends RefCounted
## Crafting recipes. Every recipe is paid for in INVENTORY items (Building._take): not just planks and scrap but the
## components you loot (gunpowder, gun parts, duct tape, rags, rubbing alcohol), smelted metal and machine parts, so
## what you carry home decides what you can make.
## Usage: const Recipes = preload("res://scripts/world/recipes.gd")
##        Recipes.all(), Recipes.get_recipe("ammo_556"), Recipes.can_afford(recipe, {"gunpowder": 2, ...})
##
## A recipe is {id, name, kind, category, give, count, cost, desc, bench}.
##   kind     "weapon" | "ammo" | "material" | "medical" | "gear" | "armor" | "repair"
##   give     id passed to Player.add_item: a weapon id, the caliber reserve key for ammo, else an ItemDB id
##            ("" for the armour repair, which changes the worn pieces instead of handing out an item).
##   count    how many of `give` one craft yields.
##   bench    true = only at a workbench; false = field craft, anywhere from your inventory (T).
## Material flow: ore -> ingots (smelting), ingot + machine parts -> gun parts, gun parts -> guns. Spare guns strip
## back to gun parts and spare ammo pulls back to gunpowder (ItemDB.DECONSTRUCT), at a loss.

const ItemDB := preload("res://scripts/world/item_db.gd")

## [id, kind, give, count, cost, bench, desc]; the order here is the order in the crafting screen (by category).
const LIST := [
	# ---- ammunition: powder is the bottleneck, 5.56 brass needs copper
	# (batch sizes keep the earlier "more ammo" round: 45 / 45 / 18 per craft)
	["ammo_9mm", "ammo", "9mm", 45, {"gunpowder": 1, "scrap": 3}, true, ""],
	["ammo_556", "ammo", "556", 45, {"gunpowder": 2, "copper_ingot": 1, "scrap": 3}, true, ""],
	["ammo_12ga", "ammo", "12ga", 18, {"gunpowder": 1, "scrap": 2, "cloth": 1}, true, ""],
	["ammo_357", "ammo", "357", 30, {"gunpowder": 1, "copper_ingot": 1, "scrap": 2}, true, ""],
	["ammo_762", "ammo", "762", 45, {"gunpowder": 2, "iron_ingot": 1, "scrap": 3}, true, ""],
	["ammo_308", "ammo", "308", 30, {"gunpowder": 3, "copper_ingot": 1, "scrap": 3}, true, ""],
	# ---- guns: built around gun parts, cheapest first
	["gun_pistol", "weapon", "pistol", 1, {"gun_parts": 2, "scrap": 4}, true, ""],
	["gun_smg", "weapon", "smg", 1, {"gun_parts": 3, "iron_ingot": 1, "scrap": 6}, true, ""],
	["gun_shotgun", "weapon", "shotgun", 1, {"gun_parts": 3, "scrap": 5, "planks": 2}, true, ""],
	["gun_m4", "weapon", "m4", 1, {"gun_parts": 5, "iron_ingot": 2, "scrap": 8}, true, ""],
	["gun_glock", "weapon", "glock", 1, {"gun_parts": 2, "scrap": 3}, true, ""],
	["gun_revolver", "weapon", "revolver", 1, {"gun_parts": 2, "iron_ingot": 1, "scrap": 3}, true, ""],
	["gun_sawedoff", "weapon", "sawedoff", 1, {"gun_parts": 2, "scrap": 4, "planks": 1}, true, ""],
	["gun_apc9", "weapon", "apc9", 1, {"gun_parts": 3, "iron_ingot": 1, "scrap": 6}, true, ""],
	["gun_rem700", "weapon", "rem700", 1, {"gun_parts": 4, "iron_ingot": 1, "scrap": 5, "planks": 2}, true, ""],
	["gun_akm", "weapon", "akm", 1, {"gun_parts": 5, "iron_ingot": 2, "scrap": 8, "planks": 1}, true, ""],
	# ---- materials: smelt ore, machine gun parts
	["iron_ingot", "material", "iron_ingot", 1, {"iron_nuggets": 3}, true, "Smelt iron ore into a bar."],
	["copper_ingot", "material", "copper_ingot", 1, {"copper_nuggets": 3}, true, "Smelt copper ore into a bar (cartridge brass)."],
	["gun_parts", "material", "gun_parts", 1, {"iron_ingot": 1, "parts": 2}, true, "File and fit machine parts into springs, pins and a trigger group."],
	# ---- medical: field crafts
	["bandage", "medical", "bandage", 1, {"cloth": 2}, false, ""],
	["medkit", "medical", "medkit", 1, {"bandage": 2, "alcohol": 1, "duct_tape": 1}, false, ""],
	# ---- gear
	["rig_chest", "gear", "rig_chest", 1, {"cloth": 4, "duct_tape": 2}, true, ""],
	["backpack_small", "gear", "backpack_small", 1, {"cloth": 5, "duct_tape": 1}, true, ""],
	["backpack_medium", "gear", "backpack_medium", 1, {"cloth": 9, "duct_tape": 2, "scrap": 3}, true, ""],
	["backpack_large", "gear", "backpack_large", 1, {"cloth": 14, "duct_tape": 3, "scrap": 6, "planks": 2}, true, ""],
	["melee_knife", "gear", "melee_knife", 1, {"scrap": 3, "duct_tape": 1}, true, ""],
	# ---- armour, and keeping it alive
	["armor_tire", "armor", "armor_tire", 1, {"cloth": 3, "duct_tape": 2, "scrap": 2}, true, ""],
	["helmet_scrap", "armor", "helmet_scrap", 1, {"scrap": 10, "duct_tape": 1, "cloth": 1}, true, ""],
	["armor_scrap_plate", "armor", "armor_scrap_plate", 1, {"scrap": 16, "iron_ingot": 2, "duct_tape": 3, "cloth": 4}, true, ""],
	["repair_armor", "repair", "", 0, {"duct_tape": 1, "cloth": 1, "scrap": 3}, true,
		"Patch the helmet and body armour you are wearing back to full. Every repair costs 10% of the piece's maximum."],
]

## Category headings, in screen order.
const CATEGORIES := {
	"ammo": "AMMUNITION", "weapon": "GUNS", "material": "MATERIALS", "medical": "MEDICAL", "gear": "GEAR",
	"armor": "ARMOR", "repair": "ARMOR",
}

## Where each ingredient turns up (crafting screen "find it in" hints, inventory tooltips).
const FOUND_IN := {
	"gunpowder": "garages, tool chests, hardware stores, barns, police stations",
	"gun_parts": "gun cabinets and racks, police armories, strip spare guns",
	"duct_tape": "tool chests, kitchen drawers, hardware stores, gas stations",
	"cloth": "wardrobes, dressers, closets, hospitals",
	"alcohol": "bathroom sinks, medicine cabinets, pharmacies, bars",
	"scrap": "everywhere: shelving, garages, deconstruct junk",
	"planks": "chop trees, barns, warehouses",
	"iron_nuggets": "ore in the wild, barns",
	"copper_nuggets": "ore in the wild",
	"iron_ingot": "smelt iron ore, warehouses, police stations",
	"copper_ingot": "smelt copper ore, warehouses",
	"parts": "warehouses, barns, gas stations, machine sheds",
	"bandage": "bathrooms, hospitals, craft from rags",
}

## Armour repair: each repair lowers the piece's maximum durability by this share of its original, never below
## REPAIR_FLOOR of it (Tarkov-style wear: a repaired vest is never quite new again).
const REPAIR_LOSS := 0.1
const REPAIR_FLOOR := 0.4

## Every item any recipe consumes, sorted (Building mirrors these per peer; storage chests take them).
static var MATERIALS: Array[String] = []

static var _cache: Array = []


static func all() -> Array:
	if _cache.is_empty():
		_cache = _build()
	return _cache


static func get_recipe(id: String) -> Dictionary:
	for r in all():
		if r["id"] == id:
			return r
	return {}


## Ammo recipe id for a caliber reserve key ("" never: every caliber resolves).
static func ammo_id(caliber: String) -> String:
	return "ammo_" + caliber.replace(".", "")


static func can_afford(recipe: Dictionary, stock: Dictionary) -> bool:
	var cost: Dictionary = recipe.get("cost", {})
	for item in cost:
		if int(stock.get(item, 0)) < int(cost[item]):
			return false
	return true


## How many times `recipe` can be paid for from `stock`.
static func max_crafts(recipe: Dictionary, stock: Dictionary) -> int:
	var cost: Dictionary = recipe.get("cost", {})
	var n := 1 << 20
	for item in cost:
		if int(cost[item]) > 0:
			n = mini(n, int(stock.get(item, 0)) / int(cost[item]))
	return 0 if cost.is_empty() else n


## "1 Gunpowder, 2 Scrap Metal" (ingredients in recipe order).
static func cost_text(recipe: Dictionary) -> String:
	var parts: PackedStringArray = []
	var cost: Dictionary = recipe.get("cost", {})
	for item in cost:
		parts.append("%d %s" % [int(cost[item]), ItemDB.item_name(str(item))])
	return ", ".join(parts)


## Recipes that use `item` as an ingredient (names), for tooltips: "Used in: 9mm Rounds x20, Medkit".
static func uses_of(item: String) -> Array:
	var out: Array = []
	var cid := ItemDB.canonical(item)
	for r in all():
		if (r["cost"] as Dictionary).has(cid):
			out.append(String(r["name"]))
	return out


static func is_material(item: String) -> bool:
	all()
	return MATERIALS.has(ItemDB.canonical(item))


## The ItemDB id a recipe produces ("" for the armour repair).
static func output_item(r: Dictionary) -> String:
	var give := String(r.get("give", ""))
	if give == "":
		return ""
	if String(r.get("kind", "")) == "weapon":
		return "weapon_" + give
	return ItemDB.canonical(give)


static func _build() -> Array:
	var out: Array = []
	var mats := {}
	for row in LIST:
		var id: String = row[0]
		var kind: String = row[1]
		var give: String = row[2]
		var count: int = row[3]
		var cost: Dictionary = (row[4] as Dictionary).duplicate()
		var desc: String = row[6]
		var name := ""
		match kind:
			"weapon":
				var wd := WeaponDB.get_weapon(give)
				if wd == null:
					continue
				name = wd.display_name
				if desc == "":
					desc = "%.0f dmg, %.0f rpm, %d round mag, uses %s ammo." % [wd.damage, wd.fire_rate_rpm, wd.mag_size, wd.caliber]
			"ammo":
				var users: PackedStringArray = []
				for wid in WeaponDB.ids():
					var w2 := WeaponDB.get_weapon(wid)
					if w2 != null and w2.caliber == give:
						users.append(w2.display_name)
				name = "%s x%d" % [ItemDB.item_name(ItemDB.canonical(give)), count]
				if desc == "":
					desc = "Hand-loaded. For: " + ", ".join(users)
			"repair":
				name = "Repair worn armor"
			_:
				if not ItemDB.has_item(give):
					continue
				name = ItemDB.item_name(give) + (" x%d" % count if count > 1 else "")
				if desc == "":
					desc = str(ItemDB.get_item(give).get("desc", ""))
		for k in cost:
			mats[str(k)] = true
		out.append({
			"id": id, "name": name, "kind": kind, "category": str(CATEGORIES.get(kind, kind.to_upper())),
			"give": give, "count": count, "cost": cost, "desc": desc, "bench": bool(row[5]),
		})
	# every caliber in WeaponDB gets an ammo recipe, even one added later without a row above
	for wid in WeaponDB.ids():
		var wd := WeaponDB.get_weapon(wid)
		if wd == null:
			continue
		var rid := ammo_id(wd.caliber)
		var have := false
		for r in out:
			if r["id"] == rid:
				have = true
		if not have:
			out.append({"id": rid, "name": "%s ammo x45" % wd.caliber, "kind": "ammo", "category": "AMMUNITION",
				"give": wd.caliber, "count": 45, "cost": {"gunpowder": 1, "scrap": 3}, "desc": "For: " + wd.display_name, "bench": true})
			mats["gunpowder"] = true
			mats["scrap"] = true
	var m: Array[String] = []
	for k in mats:
		m.append(str(k))
	m.sort()
	MATERIALS = m
	return out

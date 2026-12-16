extends RefCounted
## One distinct, recognisable in-world look for every non-weapon pickup. LootItem builds its model from resolve(), the
## inventory grid tints its slots with accent(), and tests/t_pickup_visuals.gd asserts no two items look alike.
##
## An entry is {"models": [[path, height], ...], "tint": Color (optional multiply), "accent": Color (glow + inventory)}.
## Variants are picked from loot_id so every peer shows the same model. The model sets of different items never overlap.
## Anything missing here falls back to the ItemDB "model" (source "item") or a primitive placeholder (source "placeholder");
## the test fails on both for every pickup type.

const ItemDB = preload("res://scripts/world/item_db.gd")
const ModelUtil = preload("res://scripts/world/model_util.gd")

const RES := "res://assets/kaykit/resources/KayKit_ResourceBits_1.0_FREE/Assets/gltf/"
const DUN := "res://assets/kaykit/dungeon/KayKit_Dungeon_Pack_1.1_FREE/Assets/gltf/"
const KUP := "res://assets/kuptchi_weapons/pickups/"
const CAR := "res://assets/kenney/cars/"
const FOOD := "res://assets/kenney/food/"
const SURV := "res://assets/kenney/survival/"
const MINI := "res://assets/kenney/mini/"
const ITH := "res://assets/ithappy_weapons/Meshes/Assets/"
const ITH_MAT := "res://assets/ithappy_weapons/Materials/WeaponsMaterial.tres"   ## the pack's palette material (its .glb files carry none)
const ARM := "res://assets/armor/models/"

## No pickup is wider than this (flat plates would otherwise blow up when fitted by height).
const MAX_SPAN := 0.55

const VISUALS := {
	# Ammo: the Kuptchi pack's own magazines and rounds, matching the 4 pack guns (tools/kuptchi/make_ammo_pickups.gd builds
	# them from the pack's AdditionalMeshes / Projectiles): 9mm = an M1911 or Micro Uzi magazine with loose rounds,
	# 5.56 = an M4 magazine, 12 gauge = a cluster of buckshot shells. Shown at a readable size, not to scale.
	"ammo_9mm": {"models": [[KUP + "ammo_9mm_pistol.scn", 0.2], [KUP + "ammo_9mm_smg.scn", 0.24]], "accent": Color(0.95, 0.75, 0.2)},
	"ammo_556": {"models": [[KUP + "ammo_556.scn", 0.26]], "accent": Color(0.5, 0.8, 0.3)},
	"ammo_12ga": {"models": [[KUP + "ammo_12ga.scn", 0.14]], "accent": Color(0.95, 0.2, 0.15)},
	# the static guns' calibres (tools/kuptchi/make_ammo_pickups_extra.gd, same pack rounds): .357 = a loaded speed
	# loader, 7.62x39 = steel-cased rounds on a stripper clip, .308 = five long rounds in an open cardboard tray.
	"ammo_357": {"models": [[KUP + "ammo_357.scn", 0.1]], "accent": Color(0.95, 0.5, 0.55)},
	"ammo_762": {"models": [[KUP + "ammo_762.scn", 0.12]], "accent": Color(0.3, 0.6, 0.45)},
	"ammo_308": {"models": [[KUP + "ammo_308.scn", 0.08]], "accent": Color(0.9, 0.45, 0.05)},
	# Medkit: a red first-aid case with a white heart (Kenney mini kit), not an open cardboard box.
	"medkit": {"models": [[MINI + "aid-defibrillator-red.glb", 0.26]], "accent": Color(0.95, 0.95, 0.95)},
	"food": {"models": [[FOOD + "can.glb", 0.17], [FOOD + "can-small.glb", 0.1]], "accent": Color(0.85, 0.55, 0.15)},
	"water": {"models": [[FOOD + "soda-bottle.glb", 0.3]], "accent": Color(0.35, 0.7, 1.0)},
	"scrap": {"models": [[CAR + "debris-plate-small-a.glb", 0.12], [CAR + "debris-plate-small-b.glb", 0.12], [CAR + "debris-bolt.glb", 0.12]],
		"accent": Color(0.6, 0.65, 0.7)},
	"parts": {"models": [[RES + "Parts_Pile_Small.gltf", 0.24], [RES + "Parts_Pile_Medium.gltf", 0.32], [RES + "Parts_Cog.gltf", 0.16]],
		"accent": Color(0.8, 0.6, 0.25)},
	"planks": {"models": [[RES + "Wood_Planks_Stack_Small.gltf", 0.2], [RES + "Wood_Plank_A.gltf", 0.1], [RES + "Wood_Planks_Stack_Medium.gltf", 0.3]],
		"accent": Color(0.85, 0.65, 0.35)},
	"wood_logs": {"models": [[RES + "Wood_Log_A.gltf", 0.22], [RES + "Wood_Log_B.gltf", 0.22]], "accent": Color(0.5, 0.3, 0.12)},
	"iron_ingot": {"models": [[RES + "Iron_Bar.gltf", 0.13]], "accent": Color(0.45, 0.48, 0.55)},
	"copper_ingot": {"models": [[RES + "Copper_Bar.gltf", 0.13]], "accent": Color(0.85, 0.4, 0.2)},
	"silver_ingot": {"models": [[RES + "Silver_Bar.gltf", 0.13]], "accent": Color(0.85, 0.92, 1.0)},
	"gold_ingot": {"models": [[RES + "Gold_Bar.gltf", 0.13]], "accent": Color(1.0, 0.82, 0.1)},
	"iron_nuggets": {"models": [[RES + "Iron_Nuggets.gltf", 0.16]], "accent": Color(0.3, 0.33, 0.4)},
	"copper_nuggets": {"models": [[RES + "Copper_Nuggets.gltf", 0.16]], "accent": Color(0.7, 0.3, 0.1)},
	"silver_nuggets": {"models": [[RES + "Silver_Nuggets.gltf", 0.16]], "accent": Color(0.7, 0.78, 0.9)},
	"gold_nuggets": {"models": [[RES + "Gold_Nuggets.gltf", 0.16]], "accent": Color(1.0, 0.65, 0.05)},
	"fuel_can": {"models": [[RES + "Fuel_A_Jerrycan.gltf", 0.36], [RES + "Fuel_B_Jerrycan.gltf", 0.36], [RES + "Fuel_C_Jerrycan.gltf", 0.36]],
		"accent": Color(0.15, 0.85, 0.6)},
	"coin": {"models": [[DUN + "coin_stack_small.gltf", 0.14]], "accent": Color(1.0, 0.95, 0.55)},
	# Crafting components: a dark jar of powder, a suppressor tube for gun parts, a grey ring of tape, a bundle of
	# textiles for rags, a clear bottle of rubbing alcohol.
	"gunpowder": {"models": [[FOOD + "peanut-butter.glb", 0.12]], "tint": Color(0.35, 0.35, 0.38), "accent": Color(0.75, 0.2, 0.9)},
	"gun_parts": {"models": [["res://assets/kenney/blaster-kit/silencer-small.glb", 0.08]], "tint": Color(0.4, 0.4, 0.42), "accent": Color(0.2, 0.85, 0.95)},
	"duct_tape": {"models": [["res://assets/items/duct_tape.tscn", 0.05]], "accent": Color(0.55, 0.55, 0.95)},
	"cloth": {"models": [[RES + "Textiles_A.gltf", 0.12], [RES + "Textiles_B.gltf", 0.12]], "accent": Color(0.95, 0.85, 0.65)},
	"alcohol": {"models": [[FOOD + "wine-white.glb", 0.28]], "accent": Color(0.6, 1.0, 0.8)},
	# Backpacks: the packs have no real backpack model, so Kenney's bag and two luggage pieces stand in (one model each).
	"backpack_small": {"models": [[FOOD + "bag.glb", 0.3]], "accent": Color(0.7, 0.55, 0.3)},
	"backpack_medium": {"models": [[MINI + "item-luggage.glb", 0.28]], "accent": Color(0.45, 0.5, 0.25)},
	"backpack_large": {"models": [[MINI + "item-luggage-upright.glb", 0.36]], "accent": Color(0.55, 0.3, 0.75)},
	# Bandage: a small white gauze carton. Chest rig: no pack has a vest model, so Kenney's flat strapped bag stands in.
	"bandage": {"models": [[FOOD + "carton-small.glb", 0.12]], "accent": Color(1.0, 0.6, 0.75)},
	"rig_chest": {"models": [[FOOD + "bag-flat.glb", 0.14]], "accent": Color(0.25, 0.4, 0.2)},
	# Melee: the ITHappy weapon pack's knife and bat (the game's melee slot, key 4); the axe and hammer are the Kenney
	# survival tools that also hang on hardware-store / fire-station tool walls.
	"melee_knife": {"models": [[ITH + "knife_001.glb", 0.3]], "material": ITH_MAT, "accent": Color(0.2, 0.2, 0.25)},
	"pocket_knife": {"models": [["res://assets/pocket_knife/pocket_knife.tscn", 0.19]], "accent": Color(0.2, 0.2, 0.22)},
	"melee_bat": {"models": [[ITH + "baseball_bat_001.glb", 0.6]], "material": ITH_MAT, "accent": Color(0.9, 0.75, 0.5)},
	"melee_axe": {"models": [[SURV + "tool-axe.glb", 0.5]], "accent": Color(0.55, 0.1, 0.1)},
	"tool_hammer": {"models": [[SURV + "tool-hammer.glb", 0.3]], "accent": Color(0.75, 0.6, 0.35)},
	# Armour: the models the survivor wears (tools/armor/build_armor_models.gd); body armour lies flat (_ground variant).
	"helmet_riot": {"models": [[ARM + "helmet_riot.scn", 0.3]], "accent": Color(0.2, 0.3, 0.75)},
	"helmet_scrap": {"models": [[ARM + "helmet_scrap.scn", 0.28]], "accent": Color(0.7, 0.42, 0.3)},
	"helmet_moto": {"models": [[ARM + "helmet_moto.scn", 0.3]], "accent": Color(0.9, 0.25, 0.35)},
	"armor_police_vest": {"models": [[ARM + "armor_police_vest_ground.scn", 0.2]], "accent": Color(0.3, 0.45, 0.95)},
	"armor_scrap_plate": {"models": [[ARM + "armor_scrap_plate_ground.scn", 0.2]], "accent": Color(1.0, 0.9, 0.2)},
	"armor_tire": {"models": [[ARM + "armor_tire_ground.scn", 0.2]], "accent": Color(0.35, 0.22, 0.1)},
}


## Item ids the table must cover: everything in ItemDB except weapons (guns show their own Kuptchi pack model).
static func pickup_ids() -> Array:
	var out: Array = []
	for id in ItemDB.all_ids():
		if str(ItemDB.get_item(str(id)).get("type", "")) != "weapon":
			out.append(str(id))
	out.sort()
	return out


static func has_visual(id: String) -> bool:
	return VISUALS.has(ItemDB.canonical(id))


## [[path, height], ...] for an item (table first, then the ItemDB model), [] when it only has a placeholder.
static func variants(id: String) -> Array:
	var cid := ItemDB.canonical(id)
	if VISUALS.has(cid):
		return (VISUALS[cid]["models"] as Array)
	var d: Dictionary = ItemDB.get_item(cid)
	if d.has("models"):
		return d["models"] as Array
	if str(d.get("model", "")) != "":
		return [[str(d["model"]), float(d.get("model_height", 0.25))]]
	return []


## Glow / inventory colour for an item (the table, else the ItemDB colour).
static func accent(id: String) -> Color:
	var cid := ItemDB.canonical(id)
	if VISUALS.has(cid):
		return (VISUALS[cid]["accent"] as Color)
	return ItemDB.item_color(cid)


## {model, height, tint (Color, alpha 0 = none), accent, source: "table" | "item" | "placeholder"} for one pickup.
static func resolve(id: String, loot_id: int = 0) -> Dictionary:
	var cid := ItemDB.canonical(id)
	var v: Array = variants(cid)
	var src := "placeholder"
	if not v.is_empty():
		src = "table" if VISUALS.has(cid) else "item"
	var out := {"model": "", "height": 0.25, "tint": Color(1, 1, 1, 0), "accent": accent(cid), "source": src}
	if v.is_empty():
		return out
	var pick: Array = v[absi(loot_id) % v.size()] as Array
	out["model"] = str(pick[0])
	out["height"] = float(pick[1])
	if VISUALS.has(cid) and (VISUALS[cid] as Dictionary).has("tint"):
		out["tint"] = (VISUALS[cid]["tint"] as Color)
	return out


## Loads the resolved model fitted to its height and span, tinted; null when the item has no loadable model.
## The wrapper carries meta "size" like ModelUtil.load_fit.
static func instantiate(id: String, loot_id: int = 0) -> Node3D:
	var r: Dictionary = resolve(id, loot_id)
	if str(r["model"]) == "":
		return null
	var m: Node3D = ModelUtil.load_fit(str(r["model"]), float(r["height"]))
	if m == null:
		return null
	var size: Vector3 = m.get_meta("size") as Vector3
	var span: float = maxf(size.x, size.z)
	if span > MAX_SPAN:
		var k: float = MAX_SPAN / span
		m.scale = Vector3(k, k, k)
		m.set_meta("size", size * k)
	var tint: Color = r["tint"] as Color
	if tint.a > 0.0:
		_tint(m, tint)
	var cid := ItemDB.canonical(id)
	if VISUALS.has(cid) and str((VISUALS[cid] as Dictionary).get("material", "")) != "":
		apply_material(m, str(VISUALS[cid]["material"]))
	return m


## Material override on every mesh under n (packs whose models ship without their material).
static func apply_material(n: Node, path: String) -> void:
	var mat := load(path) as Material if ResourceLoader.exists(path) else null
	if mat == null:
		return
	for mi in n.find_children("*", "MeshInstance3D", true, false):
		(mi as MeshInstance3D).material_override = mat


static func _tint(n: Node, tint: Color) -> void:
	if n is MeshInstance3D:
		var mi := n as MeshInstance3D
		if mi.mesh != null:
			for s in mi.mesh.get_surface_count():
				var base := mi.get_active_material(s) as StandardMaterial3D
				var mat: StandardMaterial3D = base.duplicate() as StandardMaterial3D if base != null else StandardMaterial3D.new()
				mat.albedo_color = Color(mat.albedo_color.r * tint.r, mat.albedo_color.g * tint.g, mat.albedo_color.b * tint.b, mat.albedo_color.a)
				mi.set_surface_override_material(s, mat)
	for c in n.get_children():
		_tint(c, tint)

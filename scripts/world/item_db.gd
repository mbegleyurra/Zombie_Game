extends RefCounted
## Static item database and loot tables for Dead Acres.
## Usage: const ItemDB = preload("res://scripts/world/item_db.gd")
##        ItemDB.get_item("medkit"), ItemDB.roll_table("hospital", rng)

const KayKitRes = preload("res://scripts/world/kaykit_resources.gd")

## Units per inventory stack of every stackable material / valuable (scrap, planks, logs, ingots, nuggets, parts, coin).
## The one place to change it: ItemDB._items() applies it to every such item (an item defined with "stack": 1, like
## the 2x2 fuel can, stays unstackable).
const MATERIAL_STACK := 100
## Item types MATERIAL_STACK applies to.
const MATERIAL_TYPES := ["material", "valuable"]
## The two hand tools: the hammer is needed in hand to build, the axe chops trees (item defs "builds" / "chops").
const HAMMER := "tool_hammer"
const AXE := "melee_axe"

const ITEMS := {
	# The ten guns of the game (Kuptchi Retro Weapon Pack and Quaternius Ultimate Gun Pack models, stats in WeaponDB).
	"weapon_pistol": {
		"name": "M1911 Pistol", "type": "weapon", "weapon_id": "pistol", "equip_slot": "holster", "stack": 1, "weight": 1.1,
		"color": Color(0.2, 0.2, 0.22), "shape": "gun", "desc": "Semi-auto 9mm sidearm, 9 round magazine.",
	},
	"weapon_smg": {
		"name": "Micro Uzi", "type": "weapon", "weapon_id": "smg", "equip_slot": "primary", "stack": 1, "weight": 2.4,
		"color": Color(0.14, 0.14, 0.15), "shape": "gun", "desc": "Suppressed 9mm submachine gun, 20 round magazine. Quiet.",
	},
	"weapon_m4": {
		"name": "M4 Carbine", "type": "weapon", "weapon_id": "m4", "equip_slot": "primary", "stack": 1, "weight": 3.2,
		"color": Color(0.16, 0.17, 0.18), "shape": "gun", "desc": "5.56 carbine, 30 round magazine, full auto.",
	},
	"weapon_shotgun": {
		"name": "Remington 870", "type": "weapon", "weapon_id": "shotgun", "equip_slot": "primary", "stack": 1, "weight": 3.6,
		"color": Color(0.3, 0.22, 0.14), "shape": "gun", "desc": "12 gauge pump action, 4 shell tube.",
	},
	"weapon_glock": {
		"name": "Glock 17", "type": "weapon", "weapon_id": "glock", "equip_slot": "holster", "stack": 1, "weight": 0.9,
		"color": Color(0.12, 0.12, 0.13), "shape": "gun", "desc": "Polymer 9mm service pistol, 17 round magazine. Light and quick.",
	},
	"weapon_revolver": {
		"name": "S&W 686 .357", "type": "weapon", "weapon_id": "revolver", "equip_slot": "holster", "stack": 1, "weight": 1.2,
		"color": Color(0.55, 0.56, 0.58), "shape": "gun", "desc": ".357 Magnum revolver, 6 round cylinder. Hits hard, kicks hard, slow to reload.",
	},
	"weapon_apc9": {
		"name": "B&T APC9", "type": "weapon", "weapon_id": "apc9", "equip_slot": "primary", "stack": 1, "weight": 2.6,
		"color": Color(0.2, 0.2, 0.2), "shape": "gun", "desc": "Police 9mm submachine gun with a folding stock, 30 round magazine, full auto.",
	},
	"weapon_akm": {
		"name": "AKM", "type": "weapon", "weapon_id": "akm", "equip_slot": "primary", "stack": 1, "weight": 3.6,
		"color": Color(0.4, 0.27, 0.16), "shape": "gun", "desc": "7.62x39mm rifle, 30 round magazine, full auto. Hard hitting, rough recoil.",
	},
	"weapon_rem700": {
		"name": "Remington 700", "type": "weapon", "weapon_id": "rem700", "equip_slot": "primary", "stack": 1, "weight": 4.2,
		"color": Color(0.33, 0.24, 0.17), "shape": "gun", "desc": "Scoped .308 bolt-action hunting rifle, 5 round magazine. One shot, one kill.",
	},
	"weapon_sawedoff": {
		"name": "Sawed-off Shotgun", "type": "weapon", "weapon_id": "sawedoff", "equip_slot": "primary", "stack": 1, "weight": 2.6,
		"color": Color(0.36, 0.26, 0.18), "shape": "gun", "desc": "Cut-down 12 gauge double barrel. Two shells, a wide brutal spread.",
	},
	"ammo_9mm": {
		"name": "9mm Rounds", "type": "ammo", "caliber": "9mm", "stack": 120, "weight": 0.012,
		"color": Color(0.86, 0.68, 0.25), "shape": "box", "desc": "Pistol and SMG cartridges.",
	},
	"ammo_556": {
		"name": "5.56x45mm Rounds", "type": "ammo", "caliber": "5.56", "stack": 120, "weight": 0.012,
		"color": Color(0.55, 0.62, 0.3), "shape": "box", "desc": "Rifle cartridges for the M4 carbine.",
	},
	"ammo_12ga": {
		"name": "12 Gauge Shells", "type": "ammo", "caliber": "12ga", "stack": 40, "weight": 0.045,
		"color": Color(0.8, 0.2, 0.18), "shape": "box", "desc": "Shotgun shells.",
	},
	"ammo_357": {
		"name": ".357 Magnum Rounds", "type": "ammo", "caliber": "357", "stack": 60, "weight": 0.016,
		"color": Color(0.8, 0.75, 0.6), "shape": "box", "desc": "Revolver cartridges for the S&W 686.",
	},
	"ammo_762": {
		"name": "7.62x39mm Rounds", "type": "ammo", "caliber": "762", "stack": 120, "weight": 0.016,
		"color": Color(0.42, 0.45, 0.35), "shape": "box", "desc": "Steel-cased rifle cartridges for the AKM.",
	},
	"ammo_308": {
		"name": ".308 Winchester Rounds", "type": "ammo", "caliber": "308", "stack": 40, "weight": 0.025,
		"color": Color(0.72, 0.5, 0.2), "shape": "box", "desc": "Full-power hunting rifle cartridges for the Remington 700.",
	},
	"medkit": {
		"name": "Medkit", "type": "medical", "stack": 1, "weight": 0.8, "heal": 50.0, "cells": [1, 2],
		"color": Color(0.92, 0.92, 0.92), "shape": "medkit", "desc": "A first-aid case. Restores 50 health.",
	},
	"bandage": {
		"name": "Bandage", "type": "medical", "stack": 10, "weight": 0.05, "heal": 15.0, "cells": [1, 1],
		"color": Color(0.95, 0.92, 0.85), "shape": "box", "desc": "Sterile gauze bandage. Restores 15 health.",
	},
	"food": {
		"name": "Canned Food", "type": "consumable", "stack": 10, "weight": 0.4, "hunger": 35.0,
		"color": Color(0.8, 0.55, 0.2), "shape": "can", "desc": "Restores hunger.",
		"model": "res://assets/kenney/food/can.glb", "model_height": 0.17,
		"models": [["res://assets/kenney/food/can.glb", 0.17], ["res://assets/kenney/food/can-small.glb", 0.07]],
	},
	"water": {
		"name": "Water Bottle", "type": "consumable", "stack": 10, "weight": 0.5, "thirst": 40.0, "cells": [1, 2],
		"color": Color(0.35, 0.65, 0.9), "shape": "bottle", "desc": "Restores thirst.",
		"model": "res://assets/kenney/food/soda-bottle.glb", "model_height": 0.3,
	},
	"scrap": {
		"name": "Scrap Metal", "type": "material", "stack": MATERIAL_STACK, "weight": 0.3,
		"color": Color(0.55, 0.55, 0.6), "shape": "scrap", "desc": "Crafting and building material.",
	},
	"planks": {
		"name": "Wood Planks", "type": "material", "stack": MATERIAL_STACK, "weight": 0.6, "cells": [2, 1],
		"color": Color(0.65, 0.47, 0.28), "shape": "long", "desc": "Used for building barricades.",
	},
	# Crafting components (type "material"): found where people really kept them (CraftLoot puts them in baked
	# containers: rags in wardrobes, alcohol under the bathroom sink, gunpowder in garages, gun parts in gun cabinets)
	# and spent at the workbench (scripts/world/recipes.gd). Stack to MATERIAL_STACK like every material.
	"gunpowder": {
		"name": "Gunpowder", "type": "material", "stack": MATERIAL_STACK, "weight": 0.1,
		"color": Color(0.18, 0.18, 0.2), "shape": "can",
		"desc": "A tin of smokeless reloading powder. Loads ammunition at a workbench. Pull it back out of spare rounds by deconstructing them.",
		"model": "res://assets/kenney/food/peanut-butter.glb", "model_height": 0.12,
	},
	"gun_parts": {
		"name": "Gun Parts", "type": "material", "stack": MATERIAL_STACK, "weight": 0.35,
		"color": Color(0.25, 0.27, 0.3), "shape": "scrap",
		"desc": "Springs, pins, a trigger group and a barrel blank. Needed to build or rebuild a firearm. Strip a spare gun for more.",
		"model": "res://assets/kenney/blaster-kit/silencer-small.glb", "model_height": 0.1,
	},
	"duct_tape": {
		"name": "Duct Tape", "type": "material", "stack": MATERIAL_STACK, "weight": 0.15,
		"color": Color(0.62, 0.64, 0.66), "shape": "can",
		"desc": "Holds the world together. Gear, armour repairs and field dressings.",
		"model": "res://assets/items/duct_tape.tscn", "model_height": 0.05,
	},
	"cloth": {
		"name": "Rags", "type": "material", "stack": MATERIAL_STACK, "weight": 0.1,
		"color": Color(0.78, 0.74, 0.62), "shape": "box",
		"desc": "Torn sheets and old clothes. Bandages, packs, rigs and the padding under armour.",
		"model": "res://assets/kaykit/resources/KayKit_ResourceBits_1.0_FREE/Assets/gltf/Textiles_A.gltf", "model_height": 0.12,
	},
	"alcohol": {
		"name": "Rubbing Alcohol", "type": "material", "stack": MATERIAL_STACK, "weight": 0.5, "cells": [1, 2],
		"color": Color(0.75, 0.88, 0.92), "shape": "bottle",
		"desc": "Disinfectant. Turns rags and tape into real medical supplies.",
		"model": "res://assets/kenney/food/wine-white.glb", "model_height": 0.28,
	},
	# Backpacks (type "backpack", equip_slot "backpack"): worn in the BACKPACK slot they give their own "grid": [cols, rows]
	# container (Tarkov style); "cells" is the footprint when the pack itself is carried in a grid. "pack_cols" is legacy. No pack in the asset library has a real
	# backpack model, so Kenney bag / luggage models stand in. "worn_*" is how it sits on the back (bone space, PlayerModel;
	# x 2.32 = metres): worn_size is width, height, depth and grows with the tier so the large pack reads as a frame pack.
	"backpack_small": {
		"name": "Small Backpack", "type": "backpack", "equip_slot": "backpack", "stack": 1, "weight": 0.8, "cells": [2, 2], "grid": [4, 4], "pack_cols": 2,
		"color": Color(0.7, 0.55, 0.3), "shape": "box", "desc": "A small daypack. Worn: a 4x4 grid.",
		"model": "res://assets/kenney/food/bag.glb", "model_height": 0.3,
		"worn_model": "res://assets/kenney/food/bag.glb", "worn_size": Vector3(0.172, 0.181, 0.181), "worn_yaw": 0.0,
		"deconstruct": {"scrap": 3, "planks": 2},
	},
	"backpack_medium": {
		"name": "Hiking Backpack", "type": "backpack", "equip_slot": "backpack", "stack": 1, "weight": 1.2, "cells": [3, 3], "grid": [5, 5], "pack_cols": 4,
		"color": Color(0.45, 0.5, 0.25), "shape": "box", "desc": "A sturdy hiking pack. Worn: a 5x5 grid.",
		"model": "res://assets/kenney/mini/item-luggage.glb", "model_height": 0.28,
		"worn_model": "res://assets/kenney/mini/item-luggage.glb", "worn_size": Vector3(0.233, 0.267, 0.207), "worn_yaw": 90.0,
		"deconstruct": {"scrap": 7, "planks": 4},
	},
	"backpack_large": {
		"name": "Expedition Backpack", "type": "backpack", "equip_slot": "backpack", "stack": 1, "weight": 1.8, "cells": [3, 4], "grid": [6, 7], "pack_cols": 6,
		"color": Color(0.55, 0.3, 0.75), "shape": "box", "desc": "A huge frame pack. Worn: a 6x7 grid.",
		"model": "res://assets/kenney/mini/item-luggage-upright.glb", "model_height": 0.36,
		"worn_model": "res://assets/kenney/mini/item-luggage-upright.glb", "worn_size": Vector3(0.319, 0.388, 0.25), "worn_yaw": 180.0,
		"deconstruct": {"scrap": 13, "planks": 7},
	},
	# Tactical rig (equip_slot "rig"): worn over the torso, its "grid" holds ammo, meds and small kit close at hand.
	# Only small items fit a rig (RIG_MAX_CELLS); reloading and quick slots draw from rig + pockets first.
	"rig_chest": {
		"name": "Scav Chest Rig", "type": "rig", "equip_slot": "rig", "stack": 1, "weight": 0.7, "cells": [2, 2], "grid": [4, 2],
		"icon_flat": ["rig", Color(0.33, 0.37, 0.24), Color(0.2, 0.23, 0.14)],
		"color": Color(0.36, 0.4, 0.28), "shape": "box", "desc": "A cheap chest rig with magazine pouches. Worn: a 4x2 grid for ammo and meds.",
		"deconstruct": {"scrap": 2, "planks": 1},
	},
	# Melee weapons (equip_slot "melee", ITHappy pack models): key 4. "damage" per hit, "reach" in metres, "swing" seconds.
	"melee_knife": {
		"name": "Combat Knife", "type": "melee", "equip_slot": "melee", "stack": 1, "weight": 0.3, "cells": [2, 1],
		"damage": 38.0, "reach": 1.6, "swing": 0.45, "length": 0.3, "model": "res://assets/ithappy_weapons/Meshes/Assets/knife_001.glb", "material": "res://assets/ithappy_weapons/Materials/WeaponsMaterial.tres",
		"color": Color(0.5, 0.5, 0.52), "shape": "long", "desc": "Fixed-blade knife. Fast, short reach.",
		"deconstruct": {"scrap": 1},
	},
	# The survivor's starting weapon: a folding pocket knife (own model, tools/items/make_pocket_knife.gd). Smaller and
	# weaker than the Combat Knife: a 85 mm blade, so less damage and reach, but a quick flick of a swing.
	"pocket_knife": {
		"name": "Pocket Knife", "short": "P.Knife", "type": "melee", "equip_slot": "melee", "stack": 1, "weight": 0.12, "cells": [1, 1],
		"damage": 25.0, "reach": 1.3, "swing": 0.36, "length": 0.19, "model": "res://assets/pocket_knife/pocket_knife.tscn",
		"hold_pos": Vector3(0.2, -0.2, -0.38),
		"color": Color(0.15, 0.15, 0.16), "shape": "long", "desc": "Folding pocket knife, 8 cm blade. Better than bare hands: quick, but short and light.",
		"deconstruct": {"scrap": 1},
	},
	"melee_bat": {
		"name": "Baseball Bat", "type": "melee", "equip_slot": "melee", "stack": 1, "weight": 0.9, "cells": [4, 1],
		"damage": 50.0, "reach": 2.0, "swing": 0.75, "length": 0.84, "model": "res://assets/ithappy_weapons/Meshes/Assets/baseball_bat_001.glb", "material": "res://assets/ithappy_weapons/Materials/WeaponsMaterial.tres",
		"color": Color(0.7, 0.5, 0.3), "shape": "long", "desc": "Wooden bat. Slow, heavy hits.",
		"deconstruct": {"planks": 2},
	},
	# Tools (Kenney survival kit, the same axe / hammer that hang on hardware-store and fire-station tool walls and on the
	# survivor's hip). Both sit in the melee slot (key 4) or a quick slot (5-7) and are swung like melee weapons.
	# "chops": swinging it at a tree chops it down for planks (scripts/world/world_tools.gd). "builds": Building mode (B)
	# only works with it in hand (scripts/building/building_system.gd).
	"melee_axe": {
		"name": "Axe", "type": "melee", "equip_slot": "melee", "stack": 1, "weight": 1.6, "cells": [3, 1], "chops": true,
		"damage": 65.0, "reach": 1.9, "swing": 0.85, "length": 0.62, "model": "res://assets/kenney/survival/tool-axe.glb",
		"hold_pos": Vector3(0.36, -0.4, -0.55), "hold_rot": Vector3(-25.0, 15.0, 20.0),
		"color": Color(0.6, 0.22, 0.18), "shape": "long", "desc": "A wood axe. Swing it at a tree to chop it down for planks; slow, deep cuts on zombies.",
		"deconstruct": {"scrap": 2, "planks": 1},
	},
	"tool_hammer": {
		"name": "Hammer", "type": "melee", "equip_slot": "melee", "stack": 1, "weight": 0.7, "cells": [2, 1], "builds": true,
		"damage": 28.0, "reach": 1.5, "swing": 0.5, "length": 0.32, "model": "res://assets/kenney/survival/tool-hammer.glb",
		"hold_pos": Vector3(0.36, -0.34, -0.5), "hold_rot": Vector3(-30.0, 15.0, 25.0),
		"color": Color(0.5, 0.42, 0.35), "shape": "long", "desc": "A claw hammer. Hold it to build (B) and to take down your base pieces.",
		"deconstruct": {"scrap": 1},
	},
}

## Worn armour (type "armor", scripts/items/armor_system.gd): equip_slot "helmet" / "armor", protection = fraction of
## the damage on a covered part it stops at full durability, max_durability, speed_mult (move speed while worn),
## parts covered. Models: assets/armor/models/<id>.scn (built by tools/armor/build_armor_models.gd), icons
## assets/icons/<id>.png.
const ARMOR_ITEMS := {
	"helmet_riot": {
		"name": "Riot helmet (scuffed)", "type": "armor", "equip_slot": "helmet", "armor_class": 2, "protection": 0.45,
		"max_durability": 60.0, "speed_mult": 0.99, "parts": ["head"], "stack": 1, "weight": 1.5, "cells": [2, 2],
		"color": Color(0.16, 0.2, 0.3), "shape": "box", "deconstruct": {"scrap": 2},
		"desc": "Police riot helmet, visor scratched and cracked. Stops 45% of a hit to the head.",
	},
	"helmet_scrap": {
		"name": "Welded scrap helmet", "type": "armor", "equip_slot": "helmet", "armor_class": 3, "protection": 0.55,
		"max_durability": 80.0, "speed_mult": 0.97, "parts": ["head"], "stack": 1, "weight": 2.8, "cells": [2, 2],
		"color": Color(0.5, 0.33, 0.2), "shape": "box", "deconstruct": {"scrap": 5},
		"desc": "Rusty steel plates welded into a skull cap. Heavy. Stops 55% of a hit to the head.",
	},
	"helmet_moto": {
		"name": "Motorcycle helmet", "type": "armor", "equip_slot": "helmet", "armor_class": 1, "protection": 0.35,
		"max_durability": 45.0, "speed_mult": 1.0, "parts": ["head"], "stack": 1, "weight": 1.4, "cells": [2, 2],
		"color": Color(0.7, 0.15, 0.12), "shape": "box", "deconstruct": {"scrap": 1},
		"desc": "Full-face road helmet, chipped red paint. Stops 35% of a hit to the head.",
	},
	"armor_police_vest": {
		"name": "Duct-taped police vest", "type": "armor", "equip_slot": "armor", "armor_class": 2, "protection": 0.4,
		"max_durability": 70.0, "speed_mult": 0.98, "parts": ["torso", "chest", "stomach"], "stack": 1, "weight": 3.0,
		"cells": [3, 3], "color": Color(0.14, 0.17, 0.26), "shape": "box", "deconstruct": {"scrap": 2},
		"desc": "Soft police body armour, torn panels patched with duct tape. Stops 40% of a hit to the torso.",
	},
	"armor_scrap_plate": {
		"name": "Scrap plate carrier", "type": "armor", "equip_slot": "armor", "armor_class": 4, "protection": 0.6,
		"max_durability": 120.0, "speed_mult": 0.93, "parts": ["torso", "chest", "stomach"], "stack": 1, "weight": 8.0,
		"cells": [3, 3], "color": Color(0.85, 0.7, 0.15), "shape": "box", "deconstruct": {"scrap": 8},
		"desc": "Canvas carrier with a road-sign plate in front and a car-door panel at the back. Stops 60% of a hit to the torso. Slows you down.",
	},
	"armor_tire": {
		"name": "Leather + tire armor", "type": "armor", "equip_slot": "armor", "armor_class": 1, "protection": 0.3,
		"max_durability": 90.0, "speed_mult": 0.96, "parts": ["torso", "chest", "stomach"], "stack": 1, "weight": 4.5,
		"cells": [3, 3], "color": Color(0.36, 0.24, 0.15), "shape": "box", "deconstruct": {"scrap": 1, "planks": 1},
		"desc": "Leather jerkin with strips of tyre tread strapped over it. Tough against bites. Stops 30% of a hit to the torso.",
	},
}

## Loot tables: "rolls" = [min, max] number of weighted picks, "entries" = [item_id, weight, min_count, max_count].
## Maps ammo item ids and caliber strings (both forms) to the canonical item id.
const ALIASES := {
	"9mm": "ammo_9mm", "556": "ammo_556", "5.56": "ammo_556", "12ga": "ammo_12ga",
	"357": "ammo_357", ".357": "ammo_357", "762": "ammo_762", "7.62": "ammo_762", "308": "ammo_308", ".308": "ammo_308",
}
## Ammo item id -> the reserve key weapons read via player.count_item(caliber).
const RESERVE_KEYS := {
	"ammo_9mm": "9mm", "ammo_556": "556", "ammo_12ga": "12ga",
	"ammo_357": "357", "ammo_762": "762", "ammo_308": "308",
}

## Every ammo entry in a loot table (and so every ground pile, container and dungeon drop) is multiplied by this.
const AMMO_LOOT_MULT := 2

const TABLES := {
	"farm": {
		"rolls": [1, 3],
		"entries": [
			["melee_axe", 2, 1, 1], ["tool_hammer", 1.5, 1, 1], ["melee_knife", 1.5, 1, 1], ["bandage", 4, 1, 2], 
			["food", 20, 1, 2], ["water", 18, 1, 2], ["ammo_12ga", 14, 2, 6], ["scrap", 10, 1, 3],
			["planks", 12, 2, 4], ["ammo_9mm", 10, 5, 15], ["medkit", 5, 1, 1],
			["ammo_556", 6, 5, 10], ["weapon_shotgun", 3, 1, 1], ["backpack_small", 2, 1, 1],
			["armor_tire", 0.4, 1, 1], ["ammo_308", 5, 3, 8], ["weapon_rem700", 1.5, 1, 1], ["weapon_sawedoff", 1, 1, 1],
			["ammo_357", 2, 3, 6], ["weapon_revolver", 0.6, 1, 1],
			["cloth", 8, 1, 3], ["duct_tape", 4, 1, 1], ["gunpowder", 4, 1, 2], ["alcohol", 3, 1, 1],
		],
	},
	"barn": {
		"rolls": [1, 3],
		"entries": [
			["melee_axe", 2.5, 1, 1], ["tool_hammer", 2.5, 1, 1], ["melee_bat", 1, 1, 1], 
			["planks", 24, 2, 6], ["scrap", 22, 2, 5], ["ammo_12ga", 12, 2, 5], ["water", 8, 1, 1],
			["food", 6, 1, 1], ["ammo_556", 5, 4, 8], ["medkit", 2, 1, 1], ["backpack_small", 2, 1, 1],
			["weapon_shotgun", 1.5, 1, 1], ["armor_tire", 0.6, 1, 1], ["helmet_scrap", 0.4, 1, 1],
			["ammo_308", 6, 3, 8], ["weapon_rem700", 1.2, 1, 1], ["weapon_sawedoff", 1.2, 1, 1],
			["gunpowder", 6, 1, 3], ["duct_tape", 5, 1, 2], ["cloth", 4, 1, 2], ["gun_parts", 1, 1, 1],
			],
	},
	"gas_station": {
		"rolls": [1, 3],
		"entries": [
			["melee_bat", 2, 1, 1], ["tool_hammer", 1, 1, 1], ["bandage", 6, 1, 2], 
			["food", 26, 1, 3], ["water", 26, 1, 3], ["scrap", 10, 1, 3], ["ammo_9mm", 12, 6, 18],
			["medkit", 5, 1, 1], ["ammo_12ga", 5, 2, 4], ["ammo_556", 3, 5, 10], ["planks", 4, 1, 2],
			["weapon_pistol", 2, 1, 1], ["weapon_smg", 1, 1, 1], ["backpack_small", 2, 1, 1],
			["helmet_moto", 0.8, 1, 1], ["weapon_glock", 1.5, 1, 1], ["weapon_revolver", 1, 1, 1], ["ammo_357", 4, 3, 8],
			["duct_tape", 6, 1, 2], ["alcohol", 4, 1, 1], ["cloth", 3, 1, 2], ["gunpowder", 1.5, 1, 1],
			],
	},
	"hospital": {
		"rolls": [2, 4],
		"entries": [
			["bandage", 30, 1, 3], 
			["medkit", 34, 1, 2], ["water", 14, 1, 2], ["food", 10, 1, 2], ["ammo_9mm", 8, 6, 15],
			["scrap", 6, 1, 2], ["ammo_556", 4, 5, 10],
			["weapon_pistol", 1.5, 1, 1], ["weapon_m4", 1, 1, 1], ["weapon_smg", 0.8, 1, 1], ["weapon_glock", 1, 1, 1],
			["backpack_small", 1.5, 1, 1], ["backpack_medium", 0.8, 1, 1],
			["alcohol", 18, 1, 2], ["cloth", 10, 1, 3], ["duct_tape", 4, 1, 1],
			],
	},
	"police": {
		"rolls": [2, 4],
		"entries": [
			["rig_chest", 3, 1, 1], ["melee_knife", 3, 1, 1], ["melee_bat", 1.5, 1, 1], ["bandage", 8, 1, 2], 
			["ammo_9mm", 20, 8, 20], ["ammo_12ga", 12, 3, 8], ["ammo_556", 8, 6, 15], ["medkit", 8, 1, 1],
			["weapon_pistol", 8, 1, 1], ["weapon_shotgun", 6, 1, 1], ["weapon_m4", 3, 1, 1], ["weapon_smg", 3, 1, 1],
			["weapon_glock", 7, 1, 1], ["weapon_apc9", 3, 1, 1], ["weapon_akm", 1, 1, 1], ["weapon_revolver", 1.5, 1, 1],
			["ammo_762", 3, 6, 15], ["ammo_357", 3, 3, 8],
			["water", 6, 1, 2], ["food", 4, 1, 2], ["scrap", 4, 1, 3], ["ammo_556", 5, 5, 10],
			["backpack_medium", 3, 1, 1], ["backpack_large", 1, 1, 1],
			["armor_police_vest", 1.2, 1, 1], ["helmet_riot", 1.2, 1, 1],
			["gunpowder", 8, 1, 3], ["gun_parts", 6, 1, 2], ["duct_tape", 4, 1, 2], ["alcohol", 2, 1, 1],
		],
	},
	"warehouse": {
		"rolls": [1, 3],
		"entries": [
			["rig_chest", 1.5, 1, 1], ["melee_knife", 1.5, 1, 1], ["melee_axe", 1.5, 1, 1], ["tool_hammer", 2, 1, 1], ["melee_bat", 1.5, 1, 1], 
			["planks", 22, 3, 8], ["scrap", 24, 2, 6], ["food", 10, 1, 3], ["water", 8, 1, 2],
			["ammo_12ga", 6, 2, 5], ["ammo_9mm", 6, 5, 12], ["medkit", 3, 1, 1],
			["weapon_shotgun", 1, 1, 1], ["weapon_pistol", 1, 1, 1], ["weapon_sawedoff", 1, 1, 1], ["ammo_762", 3, 5, 12],
			["backpack_small", 2, 1, 1], ["backpack_medium", 2, 1, 1], ["backpack_large", 0.8, 1, 1],
			["armor_scrap_plate", 0.6, 1, 1], ["helmet_scrap", 0.6, 1, 1], ["armor_tire", 0.5, 1, 1],
			["duct_tape", 10, 1, 3], ["cloth", 8, 2, 4], ["gunpowder", 3, 1, 2], ["gun_parts", 1.5, 1, 1],
		],
	},
	"church": {
		"rolls": [1, 3],
		"entries": [
			["bandage", 12, 1, 2], 
			["medkit", 20, 1, 2], ["water", 18, 1, 3], ["food", 14, 1, 3], ["planks", 12, 2, 5],
			["scrap", 6, 1, 3], ["ammo_9mm", 6, 4, 10], ["ammo_12ga", 10, 2, 5],
			["weapon_shotgun", 2, 1, 1], ["weapon_pistol", 1, 1, 1], ["backpack_small", 1.5, 1, 1], ["weapon_revolver", 0.8, 1, 1],
			["cloth", 12, 1, 3], ["alcohol", 6, 1, 1],
		],
	},
	"wild": {
		"rolls": [1, 2],
		"entries": [
			["bandage", 5, 1, 1], ["rig_chest", 0.5, 1, 1], ["melee_knife", 0.8, 1, 1], 
			["scrap", 25, 1, 2], ["planks", 20, 1, 3], ["food", 12, 1, 1], ["water", 12, 1, 1],
			["ammo_9mm", 12, 4, 10], ["ammo_12ga", 8, 1, 3], ["medkit", 3, 1, 1], ["ammo_556", 6, 4, 8],
			["weapon_pistol", 1, 1, 1], ["weapon_shotgun", 1, 1, 1], ["weapon_m4", 0.5, 1, 1], ["weapon_smg", 0.7, 1, 1],
			["weapon_glock", 0.8, 1, 1], ["weapon_revolver", 0.5, 1, 1], ["weapon_akm", 0.4, 1, 1], ["weapon_sawedoff", 0.5, 1, 1],
			["ammo_762", 4, 4, 8], ["ammo_357", 3, 3, 6], ["ammo_308", 3, 3, 6],
			["backpack_small", 1.5, 1, 1], ["backpack_medium", 0.6, 1, 1], ["helmet_moto", 0.25, 1, 1],
			["cloth", 8, 1, 2], ["duct_tape", 3, 1, 1], ["gunpowder", 2, 1, 1], ["alcohol", 2, 1, 1],
			],
	},
}


static func has_item(id: String) -> bool:
	return _items().has(canonical(id))


static var _items_cache: Dictionary = {}
static var _tables_cache: Dictionary = {}


## ITEMS plus the KayKit resource items, with KayKit model overrides applied to existing items.
static func _items() -> Dictionary:
	if _items_cache.is_empty():
		var m: Dictionary = ITEMS.duplicate(true)
		for id in ARMOR_ITEMS:
			var a: Dictionary = (ARMOR_ITEMS[id] as Dictionary).duplicate(true)
			a["model"] = "res://assets/armor/models/%s.scn" % id
			a["worn_model"] = a["model"]
			a["model_height"] = 0.3 if str(a["equip_slot"]) == "helmet" else 0.22
			a["icon"] = "res://assets/icons/%s.png" % id
			m[id] = a
		for id in KayKitRes.ITEMS:
			m[id] = KayKitRes.ITEMS[id]
		for id in KayKitRes.VISUALS:
			if m.has(id):
				var d: Dictionary = (m[id] as Dictionary).duplicate()
				for k in (KayKitRes.VISUALS[id] as Dictionary):
					d[k] = KayKitRes.VISUALS[id][k]
				m[id] = d
		for id in m:
			var it: Dictionary = m[id]
			if MATERIAL_TYPES.has(str(it.get("type", ""))) and int(it.get("stack", 1)) > 1 \
					and int(it["stack"]) != MATERIAL_STACK:
				it = it.duplicate()
				it["stack"] = MATERIAL_STACK
				m[id] = it
		_items_cache = m
	return _items_cache


## TABLES plus the KayKit tables and extra entries; entries naming an unknown item id are dropped.
static func _tables() -> Dictionary:
	if _tables_cache.is_empty():
		var items: Dictionary = _items()
		var m: Dictionary = TABLES.duplicate(true)
		for name in KayKitRes.TABLES:
			m[name] = (KayKitRes.TABLES[name] as Dictionary).duplicate(true)
		for name in KayKitRes.EXTRA:
			if m.has(name):
				(m[name]["entries"] as Array).append_array((KayKitRes.EXTRA[name] as Array).duplicate(true))
		for name in m:
			var kept: Array = []
			for e in (m[name]["entries"] as Array):
				if items.has(str((e as Array)[0])):
					kept.append(e)
			m[name]["entries"] = kept
		_tables_cache = m
	return _tables_cache


## Resolves caliber strings ("9mm", "5.56", "556") to the ammo item id; other ids pass through.
static func canonical(id: String) -> String:
	return str(ALIASES.get(id, id))


## The reserve key a player's inventory uses for this ammo item ("" if not ammo).
static func reserve_key(id: String) -> String:
	return str(RESERVE_KEYS.get(canonical(id), ""))


## Hands an item to a player the way the rest of the game expects:
## weapons -> player.give_weapon(weapon_id), ammo -> reserve key (9mm/556/762/12ga),
## everything else (planks/scrap included) -> the inventory grid. Returns false if nothing was accepted.
static func give_to(player, id: String, count: int) -> bool:
	var cid: String = canonical(id)
	var d: Dictionary = get_item(cid)
	if player == null:
		return false
	# Grid inventory: an item that does not fit is refused (it stays on the ground) and the player is told.
	if player.has_method("can_fit_item") and not player.can_fit_item(cid, count):
		if player.has_method("inventory_rejected"):
			player.inventory_rejected(cid)
		return false
	match str(d.get("type", "")):
		"weapon":
			var wid: String = str(d.get("weapon_id", ""))
			if player.has_method("add_item"):   # Player decides: free gun slot (drawn) or stored in the backpack
				return bool(player.add_item(wid, 1))
			var wc = player.get("weapons") if "weapons" in player else null
			if wc != null and wc.has_method("pickup_weapon"):
				return int(wc.pickup_weapon(wid)) >= 0
			if player.has_method("give_weapon"):
				return int(player.give_weapon(wid)) >= 0
			if player.has_method("add_item"):
				player.add_item(cid, count)
			return true
		"ammo":
			if player.has_method("add_item"):
				player.add_item(reserve_key(cid), count)
			return true
	# Planks / scrap (and logs, ingots, parts) are plain inventory items: the grid stacks ARE the building materials
	# (Building reads them from the inventory), so nothing is credited anywhere else.
	if player.has_method("add_item"):
		var r = player.add_item(cid, count)
		if r is bool and not r:
			return false
	return true


## How many of `count` units of `id` fit the player's gear right now (tops up existing stacks, then free cells).
## Weapons are all-or-nothing (0 or 1). Nothing is changed. Players without a grid accept everything.
static func fit_count(player, id: String, count: int) -> int:
	if count <= 0 or player == null:
		return 0
	if not player.has_method("can_fit_item"):
		return count
	var cid: String = canonical(id)
	if player.can_fit_item(cid, count):
		return count
	if str(get_item(cid).get("type", "")) == "weapon":
		return 0
	var lo := 0          # fits
	var hi := count      # does not fit
	while hi - lo > 1:
		var mid := (lo + hi) >> 1
		if player.can_fit_item(cid, mid):
			lo = mid
		else:
			hi = mid
	return lo


static func get_item(id: String) -> Dictionary:
	id = canonical(id)
	if _items().has(id):
		return _items()[id] as Dictionary
	return {}


static func item_name(id: String) -> String:
	var d: Dictionary = get_item(id)
	return str(d.get("name", id))


static func item_color(id: String) -> Color:
	var d: Dictionary = get_item(id)
	return d.get("color", Color(0.7, 0.7, 0.7)) as Color


## True for backpack items (type "backpack").
static func is_backpack(id: String) -> bool:
	return str(get_item(id).get("type", "")) == "backpack"


## Grid columns a worn backpack adds (0 for "" and for anything that is not a backpack).
static func backpack_cols(id: String) -> int:
	var d: Dictionary = get_item(id)
	return int(d.get("pack_cols", 0)) if str(d.get("type", "")) == "backpack" else 0


static func all_ids() -> Array:
	return _items().keys()


static func table_names() -> Array:
	return _tables().keys()


## Returns the ammo item id for a caliber string like "9mm", "5.56", "12ga", "7.62" (or "" if none).
static func ammo_item_for(caliber: String) -> String:
	if ALIASES.has(caliber):
		return str(ALIASES[caliber])
	for id in ITEMS:
		var d: Dictionary = ITEMS[id]
		if d.get("type", "") == "ammo" and d.get("caliber", "") == caliber:
			return str(id)
	return ""


## Units of an item one inventory stack holds (1 = does not stack).
static func stack_size(id: String) -> int:
	return maxi(1, int(get_item(id).get("stack", 99)))


static func make_stack(id: String, count: int) -> Dictionary:
	return {"id": id, "count": count}


## Rolls a loot table. Returns Array of {"id": String, "count": int}, duplicates merged.
## rolls_override >= 0 forces the number of picks.
static func roll_table(table: String, rng: RandomNumberGenerator, rolls_override: int = -1) -> Array:
	var t: Dictionary = _tables().get(table, _tables()["wild"]) as Dictionary
	var rr: Array = t["rolls"]
	var rolls: int = rolls_override if rolls_override >= 0 else rng.randi_range(int(rr[0]), int(rr[1]))
	var merged := {}
	var order: Array = []
	for _i in rolls:
		var pick: Dictionary = pick_one(table, rng)
		var id: String = pick["id"]
		if merged.has(id):
			merged[id] = int(merged[id]) + int(pick["count"])
		else:
			merged[id] = int(pick["count"])
			order.append(id)
	var out: Array = []
	for id in order:
		out.append({"id": id, "count": int(merged[id])})
	return out


## One weighted pick from a table: {"id", "count"}.
static func pick_one(table: String, rng: RandomNumberGenerator) -> Dictionary:
	var t: Dictionary = _tables().get(table, _tables()["wild"]) as Dictionary
	var entries: Array = t["entries"]
	var total := 0.0
	for e in entries:
		total += float((e as Array)[1])
	var r: float = rng.randf() * total
	var chosen: Array = entries[entries.size() - 1]
	for e in entries:
		r -= float((e as Array)[1])
		if r <= 0.0:
			chosen = e
			break
	var lo: int = int(chosen[2])
	var hi: int = int(chosen[3])
	if str(get_item(str(chosen[0])).get("type", "")) == "ammo":
		lo *= AMMO_LOOT_MULT
		hi *= AMMO_LOOT_MULT
	return {"id": str(chosen[0]), "count": rng.randi_range(lo, hi)}


# ---------------------------------------------------------------- grid inventory (footprints + deconstruct)

## Cells an item occupies in the player's grid, [w, h]. An item entry may carry its own "cells": [w, h] and wins over
## this table; anything not listed takes the type default in footprint() (weapons 4x2, everything else 1x1).
const FOOTPRINTS := {
	"weapon_pistol": [2, 1], "weapon_smg": [3, 2], "weapon_m4": [5, 2], "weapon_shotgun": [5, 2],
	"weapon_glock": [2, 1], "weapon_revolver": [2, 1], "weapon_apc9": [3, 2], "weapon_akm": [5, 2],
	"weapon_rem700": [6, 2], "weapon_sawedoff": [3, 1],
}

## Base materials an item breaks down into, per unit (see deconstruct_unit): item id -> {planks / scrap: n}.
## An item entry may carry its own "deconstruct" dict. Weapons not listed fall back to a type default in
## deconstruct_yield(); materials, food and water give nothing.
## Guns strip down to gun parts (fewer than building one takes), ammo is pulled for its powder, a medkit is opened up.
const DECONSTRUCT := {
	"weapon_pistol": {"gun_parts": 1, "scrap": 2},
	"weapon_smg": {"gun_parts": 2, "scrap": 3},
	"weapon_m4": {"gun_parts": 3, "scrap": 4},
	"weapon_shotgun": {"gun_parts": 2, "scrap": 3, "planks": 1},
	"weapon_glock": {"gun_parts": 1, "scrap": 2},
	"weapon_revolver": {"gun_parts": 1, "scrap": 3},
	"weapon_apc9": {"gun_parts": 2, "scrap": 3},
	"weapon_akm": {"gun_parts": 3, "scrap": 4, "planks": 1},
	"weapon_rem700": {"gun_parts": 3, "scrap": 3, "planks": 1},
	"weapon_sawedoff": {"gun_parts": 1, "scrap": 2, "planks": 1},
	"medkit": {"cloth": 1, "alcohol": 1},
	"bandage": {"cloth": 1},
	"ammo_9mm": {"gunpowder": 1},
	"ammo_556": {"gunpowder": 1},
	"ammo_12ga": {"gunpowder": 1},
	"ammo_357": {"gunpowder": 1},
	"ammo_762": {"gunpowder": 1},
	"ammo_308": {"gunpowder": 1},
}
## Ammo is broken down in bundles of this many rounds per unit of yield (default 10). Pulling bullets wastes powder:
## a craft loads 45 9mm / 22 5.56 / 18 shells per tin, pulling gets one tin back from 60 / 30 / 24.
const DECONSTRUCT_UNIT := {"ammo_9mm": 60, "ammo_556": 30, "ammo_12ga": 24, "ammo_357": 40, "ammo_762": 30, "ammo_308": 20}


static func footprint(id: String) -> Vector2i:
	var cid: String = canonical(id)
	var d: Dictionary = get_item(cid)
	var c = d.get("cells", FOOTPRINTS.get(cid, null))
	if c is Array and (c as Array).size() == 2:
		return Vector2i(maxi(1, int(c[0])), maxi(1, int(c[1])))
	return Vector2i(4, 2) if str(d.get("type", "")) == "weapon" else Vector2i(1, 1)


## {material: n} per unit, empty when the item cannot be deconstructed. Raw KayKit items (FEED)
## (KayKit wood / metal) break down into what they feed.
static func deconstruct_yield(id: String) -> Dictionary:
	var cid: String = canonical(id)
	var d: Dictionary = get_item(cid)
	if d.is_empty() or cid == "planks" or cid == "scrap":
		return {}
	if d.has("deconstruct"):
		return (d["deconstruct"] as Dictionary).duplicate()
	if DECONSTRUCT.has(cid):
		return (DECONSTRUCT[cid] as Dictionary).duplicate()
	var feed: Array = KayKitRes.feed_for(cid)
	if not feed.is_empty():
		return {str(feed[0]): int(feed[1])}
	match str(d.get("type", "")):
		"weapon":
			return {"scrap": 5, "planks": 1}
		"ammo":
			return {"scrap": 1}
	return {}


## Items consumed per unit of deconstruct_yield (ammo comes in bundles, everything else is 1).
static func deconstruct_unit(id: String) -> int:
	var cid: String = canonical(id)
	var d: Dictionary = get_item(cid)
	if str(d.get("type", "")) != "ammo":
		return 1
	return int(DECONSTRUCT_UNIT.get(cid, 10))


# ---------------------------------------------------------------- equipment (Tarkov-style gear, scripts/player/inventory_grid.gd)

## The eight equipment slots, in paper-doll order. Item defs name theirs with "equip_slot" (one of these).
const EQUIP_SLOTS := ["helmet", "armor", "rig", "backpack", "primary", "sling", "holster", "melee"]


## The item's "equip_slot" ("" when it cannot be worn / slung). Guns: "holster" for pistols, "primary" for long guns.
static func equip_slot(id: String) -> String:
	return str(get_item(id).get("equip_slot", ""))


## Can `id` go into equipment slot `slot`? Long-gun slots (primary, sling) take any gun; the holster takes pistols only;
## every other slot takes exactly the items whose def names it.
static func slot_accepts(slot: String, id: String) -> bool:
	var d: Dictionary = get_item(id)
	if d.is_empty():
		return false
	var es := str(d.get("equip_slot", ""))
	match slot:
		"primary", "sling":
			return str(d.get("type", "")) == "weapon"
		"holster":
			return es == "holster"
	return es != "" and es == slot


## Grid a worn container gives ([cols, rows] in its def "grid"), Vector2i.ZERO when it is not a container.
static func container_grid(id: String) -> Vector2i:
	var g = get_item(id).get("grid", null)
	if g is Array and (g as Array).size() == 2:
		return Vector2i(int(g[0]), int(g[1]))
	return Vector2i.ZERO


static func item_type(id: String) -> String:
	return str(get_item(id).get("type", ""))


## Short category label for the UI (tooltip / fallback icon).
static func category(id: String) -> String:
	var t := item_type(id)
	if t == "":
		return "item"
	return t

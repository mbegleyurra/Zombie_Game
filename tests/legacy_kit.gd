extends RefCounted
## Test helper: strips a freshly spawned player back to the pre-polish starting kit (pistol + 90 rounds 9mm, medkit,
## food, water). Players now spawn with only a pocket knife (Player.give_start_loadout); tests of pickups, backpacks,
## crafting and grid packing that were written against the small kit call LegacyKit.apply(player) right after the
## player is ready. It starts from the old every-gun kit (tests/full_kit.gd), so the chest rig, expedition backpack and
## combat knife are worn as before (Tarkov-style gear has no grid without them) and the pistol stays in the holster;
## primary and sling are free.
## Usage: const LegacyKit := preload("res://tests/legacy_kit.gd") ... LegacyKit.apply(player)

const InventoryGrid := preload("res://scripts/player/inventory_grid.gd")


static func apply(p) -> void:
	preload("res://tests/full_kit.gd").apply(p)
	var w = p.weapons
	for id in (w.weapon_ids() as Array).duplicate():
		if str(id) != "pistol":
			w.remove_weapon(str(id))
	if not w.has_weapon("pistol"):
		w.give_weapon("pistol")
	w.equip(w._find_slot("pistol"))
	p.inventory = {"9mm": WeaponDB.START_RESERVE_9MM, "medkit": 1, "food": 1, "water": 1}
	p.grids.clear()
	for s in ["primary", "sling"]:
		p.equipment[s] = {}
	p.equipment["holster"] = {"id": "weapon_pistol"}
	InventoryGrid.sync(p)
	p._gear_changed({})
	w.ammo_changed.emit()

extends RefCounted
## Test helper: strips a freshly spawned player back to the pre-polish starting kit (revolver + 90 rounds .357, medkit,
## food, water, no backpack, 10 x 6 grid). Players now spawn with every gun and the large backpack
## (Player.give_start_loadout); tests of pickups, backpacks, crafting and grid packing that were written against the
## small kit call LegacyKit.apply(player) right after the player is ready.
## Usage: const LegacyKit := preload("res://tests/legacy_kit.gd") ... LegacyKit.apply(player)

const InventoryGrid := preload("res://scripts/player/inventory_grid.gd")


static func apply(p) -> void:
	var w = p.weapons
	for id in (w.weapon_ids() as Array).duplicate():
		if str(id) != "pistol":
			w.remove_weapon(str(id))
	if not w.has_weapon("pistol"):
		w.give_weapon("pistol")
	w.equip(w._find_slot("pistol"))
	p.inventory = {"9mm": WeaponDB.START_RESERVE_9MM, "medkit": 1, "food": 1, "water": 1}
	p.backpack_id = ""
	p.inv_cols = InventoryGrid.DEFAULT_COLS
	p.inventory_changed.emit()
	w.ammo_changed.emit()

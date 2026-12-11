extends RefCounted
## Test helper: gives a freshly spawned player the OLD every-gun starting kit (before players started with only a
## pocket knife): expedition backpack, chest rig, combat knife in the melee slot, every gun in WeaponDB with full
## magazines (M4 primary, R870 sling, M1911 holster drawn, Micro Uzi in the pack), WeaponDB.START_RESERVE of every
## calibre, medkit / water / 2 bandages / food, 20 planks + 10 scrap. Tests of the Tarkov inventory, hotbar, HUD and
## co-op gear sync that were written against that kit call FullKit.apply(player) right after the player is ready.
## Usage: const FullKit := preload("res://tests/full_kit.gd") ... FullKit.apply(player)

const InventoryGrid := preload("res://scripts/player/inventory_grid.gd")


static func apply(p) -> void:
	var old: Dictionary = p.equipment.duplicate(true)
	if p.melee != null:
		p.melee.put_away()
	p.equipment["backpack"] = {"id": WeaponDB.START_BACKPACK}
	p.equipment["rig"] = {"id": "rig_chest"}
	p.equipment["melee"] = {"id": "melee_knife"}
	p.remove_item("pocket_knife", p.count_item("pocket_knife"))
	for it in ["food", "bandage"]:   # the new start's pocket items: re-added below in the old kit's order
		p.remove_item(it, p.count_item(it))
	for id in WeaponDB.ids():
		p.weapons.give_weapon(id)
	var kit := {"holster": "pistol", "primary": "m4", "sling": "shotgun"}
	for s in kit:
		if (p.equipment.get(s, {}) as Dictionary).is_empty() and InventoryGrid.equipped_gun(InventoryGrid.live(p), kit[s]) == "":
			p.equipment[s] = {"id": InventoryGrid.gun_key(kit[s])}
	for cal in WeaponDB.START_RESERVE:
		p.inventory[cal] = maxi(int(p.inventory.get(cal, 0)), int(WeaponDB.START_RESERVE[cal]))
	for it in ["medkit", "water", "bandage", "bandage", "food"]:   # water lies across the rig's last two cells
		p.add_item(it, 1)
	p.add_item("planks", 20)
	p.add_item("scrap", 10)
	p.weapons.refill_all_mags()
	InventoryGrid.sync(p)
	p._gear_changed(old)
	var idx: int = p.weapons._find_slot("pistol")
	p.weapons.equip(idx if idx >= 0 else 0)
	p.weapons.ammo_changed.emit()

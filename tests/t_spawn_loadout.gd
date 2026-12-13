extends SceneTree
## Spawn kit + home spawn of the playable characters (owner: "the player starts off with no gun and they can have a
## pocket knife", then "you choose between one of three characters": Hillbilly = Remington 870 out in the far
## countryside by the map edge, City Folk = no gun in the middle of the city next to the most loot, Suburbs = M1911
## in the suburban ring between the city and the farms). scripts/player/characters.gd.
##   pocket knife item: weaker / shorter than the combat knife, 1 cell, own model + icon.
##   part 1 (standalone player.tscn, per character): pocket knife in the melee slot, food + bandage in the pockets, no
##          backpack, no building materials; the character's guns loaded in their gear slots, the first one drawn, its
##          spare ammo; hillbilly: the shotgun only, city: no gun at all (knife drawn), suburbs: the pistol only;
##          everything fits the gear; key 4 draws the pocket knife.
##   respawn: inventory kept, guns NOT re-given, magazines / reserves NOT refilled; a player left with no melee weapon
##          gets a pocket knife back (but not one who still carries a hammer).
##   part 2 (real game, Net.host_solo + main.tscn, both worlds, every character): the player starts at its
##          character's home, under open sky, no vehicle on it, no zombie within 40 m of any home; the homes go outward
##          city -> suburbs -> hillbilly (distance from the town centre), the city home in central downtown, the
##          suburbs home in the suburban ring, the hillbilly home near the map wall (with a margin) and farther out than
##          every farm; all 4 co-op slots of every home distinct and apart;
##          dying and respawning through the death screen returns to that home with nothing re-given.
## Run: godot --headless --path . --script res://tests/t_spawn_loadout.gd

const InventoryGrid := preload("res://scripts/player/inventory_grid.gd")
const Characters := preload("res://scripts/player/characters.gd")
const ItemDB := preload("res://scripts/world/item_db.gd")
const DeathUI := preload("res://scripts/ui/death_ui.gd")

var fails := 0


func check(cond: bool, label: String) -> void:
	print(("PASS  " if cond else "FAIL  ") + label)
	if not cond:
		fails += 1


func _initialize() -> void:
	_run.call_deferred()


func _frames(n: int = 2) -> void:
	for _i in n:
		await process_frame


func _key(code: int) -> InputEventKey:
	var ev := InputEventKey.new()
	ev.physical_keycode = code as Key
	ev.pressed = true
	return ev


func _full_mag(w: WeaponController, id: String) -> bool:
	var s: Dictionary = w.slots[w._find_slot(id)]
	var wd := WeaponDB.get_weapon(id)
	return int(s["mag"]) + (1 if bool(s["chambered"]) else 0) == wd.mag_size


## The kit every character shares + this character's own part.
func _check_kit(p, c: String, tag: String) -> void:
	var kit := Characters.get_data(c)
	var w: WeaponController = p.weapons
	check(str(p.character) == c, "%s: character is %s (%s)" % [tag, c, p.character])
	check(p.get_equipped("melee").get("id", "") == "pocket_knife", "%s: pocket knife in the melee slot" % tag)
	check(p.count_item("food") == 1 and p.count_item("bandage") == 1, "%s: a can of food and a bandage (%d / %d)" % [tag, p.count_item("food"), p.count_item("bandage")])
	check(p.backpack_id == "" and p.get_equipped("backpack").is_empty(), "%s: no backpack (%s)" % [tag, p.backpack_id])
	check(p.count_item("planks") == 0 and p.count_item("scrap") == 0 and p.count_item("medkit") == 0,
		"%s: no building materials / medkit (planks %d, scrap %d, medkit %d)" % [tag, p.count_item("planks"), p.count_item("scrap"), p.count_item("medkit")])
	var want_guns: Array = []
	for g in (kit["guns"] as Array):
		want_guns.append(str(g[0]))
		check(p.get_equipped(str(g[1])).get("id", "") == "weapon_" + str(g[0]), "%s: %s in the %s slot" % [tag, g[0], g[1]])
		check(w.has_weapon(str(g[0])) and _full_mag(w, str(g[0])), "%s: %s loaded" % [tag, g[0]])
	var have: Array = (w.weapon_ids() as Array).duplicate()
	have.sort()
	want_guns.sort()
	check(have == want_guns, "%s: exactly the character's guns %s (%s)" % [tag, str(want_guns), str(have)])
	for cal in ["9mm", "556", "12ga"]:
		var n := int((kit["ammo"] as Dictionary).get(cal, 0))
		check(p.count_item(cal) == n, "%s: %d spare %s (%d)" % [tag, n, cal, p.count_item(cal)])
	var rig := str(kit["rig"])
	check(str(p.get_equipped("rig").get("id", "")) == rig, "%s: rig '%s' (%s)" % [tag, rig, str(p.get_equipped("rig"))])
	for it in (kit["items"] as Array):
		check(p.count_item(str(it)) >= 1, "%s: carries %s" % [tag, it])
	check(bool(InventoryGrid.layout(p)["ok"]), "%s: everything fits the gear (%s)" % [tag, str(InventoryGrid.layout(p)["overflow"])])
	var drawn: String = str(kit["guns"][0][0]) if not (kit["guns"] as Array).is_empty() else ""
	check(p.hand_gun() == drawn, "%s: %s drawn (%s)" % [tag, drawn, p.hand_gun()])


func _run() -> void:
	await physics_frame
	# ---------- pocket knife item
	var pk: Dictionary = ItemDB.get_item("pocket_knife")
	var ck: Dictionary = ItemDB.get_item("melee_knife")
	check(str(pk.get("name", "")) == "Pocket Knife" and str(pk.get("type", "")) == "melee" and str(pk.get("equip_slot", "")) == "melee",
		"Pocket Knife is a melee item for the melee slot")
	check(float(pk["damage"]) < float(ck["damage"]) and float(pk["reach"]) < float(ck["reach"]) and float(pk["swing"]) <= float(ck["swing"]),
		"pocket knife: less damage and reach than the combat knife, swing as quick (%s/%s/%s vs %s/%s/%s)" % [pk["damage"], pk["reach"], pk["swing"], ck["damage"], ck["reach"], ck["swing"]])
	check(ItemDB.footprint("pocket_knife") == Vector2i(1, 1), "pocket knife takes 1 cell")
	check(ResourceLoader.exists(str(pk["model"])) and preload("res://scripts/ui/item_icons.gd").has_own_icon("pocket_knife"), "pocket knife has its own model and icon")

	# ---------- part 1: standalone player, every character
	for c in Characters.IDS:
		var p = (load("res://scenes/player/player.tscn") as PackedScene).instantiate()
		p.name = "1"
		p.character = c
		p.position = Vector3(0, 0.2, 0)
		root.add_child(p)
		await _frames(5)
		_check_kit(p, c, "first spawn " + c)
		if c == "city":
			check(p.weapons.slots.is_empty() and p.hand_gun() == "" and p.melee.is_drawn(), "city: no gun at all, the pocket knife drawn (%s)" % str(p.weapons.weapon_ids()))
			check(p.count_item("9mm") + p.count_item("556") + p.count_item("12ga") == 0, "city: no ammo")
		if c == "hillbilly":
			check(p.weapons.weapon_ids() == ["shotgun"] and p.count_item("12ga") >= 6, "hillbilly: the shotgun only, with spare 12 gauge (%s, %d)" % [str(p.weapons.weapon_ids()), p.count_item("12ga")])
		if c == "suburbs":
			check(p.weapons.weapon_ids() == ["pistol"] and p.count_item("9mm") >= 9, "suburbs: the pistol only, with spare 9mm (%s, %d)" % [str(p.weapons.weapon_ids()), p.count_item("9mm")])
			p.weapons._unhandled_input(_key(KEY_4))
			await _frames(1)
			check(p.weapons.weapon_data() == null and p.melee.is_drawn() and p.melee.item_id == "pocket_knife", "key 4 draws the pocket knife (gun put away)")
			p.weapons._unhandled_input(_key(KEY_3))
			await _frames(1)
			check(p.hand_gun() == "pistol", "key 3 draws the holstered pistol again")
			# pockets only: a picked-up hammer (2x1) goes on the belt (melee slot), the pocket knife into a pocket
			check(p.add_item("tool_hammer", 1), "pockets-only survivor can pick up a hammer")
			check(p.get_equipped("melee").get("id", "") == "tool_hammer" and p.count_item("pocket_knife") == 1 and bool(InventoryGrid.layout(p)["ok"]),
				"the hammer takes the melee slot, the pocket knife moves into a pocket (melee %s, knives %d)" % [str(p.get_equipped("melee")), p.count_item("pocket_knife")])
			check(not p.add_item("melee_axe", 1), "an axe is then refused: the hammer on the belt fits nowhere else (no backpack)")
		if c == "hillbilly":
			# ---- respawn: inventory kept, nothing re-given or refilled
			var w: WeaponController = p.weapons
			w.slots[w._find_slot("shotgun")]["mag"] = 0
			w.slots[w._find_slot("shotgun")]["chambered"] = false
			p.remove_item("12ga", 7)
			p.add_item("scrap", 4)
			p.take_damage(1000.0)
			await _frames(2)
			check(p.is_dead, "hillbilly died")
			p.respawn(Vector3(0, 0.2, 0))
			await _frames(2)
			var s: Dictionary = w.slots[w._find_slot("shotgun")] if w.has_weapon("shotgun") else {}
			check(not s.is_empty() and int(s["mag"]) == 0 and not bool(s["chambered"]), "respawn: the shotgun is kept but NOT reloaded (%s)" % str(s))
			check(p.count_item("12ga") == 3, "respawn: spare shells NOT refilled (%d)" % p.count_item("12ga"))
			check(p.count_item("scrap") == 4 and p.count_item("food") == 1, "respawn: other inventory kept")
			check(p.get_equipped("melee").get("id", "") == "pocket_knife", "respawn: the knife is still there")
			# lose every gun and the knife: respawn hands back only a pocket knife
			for g in (w.weapon_ids() as Array).duplicate():
				p.remove_item(str(g), 1)
			p.equipment["melee"] = {}
			InventoryGrid.sync(p)
			p.take_damage(1000.0)
			await _frames(2)
			p.respawn(Vector3(0, 0.2, 0))
			await _frames(2)
			check(w.slots.is_empty(), "respawn after losing every gun: no gun re-given (%s)" % str(w.weapon_ids()))
			check(p.get_equipped("melee").get("id", "") == "pocket_knife" and p.melee.is_drawn(), "respawn without a melee weapon: pocket knife given back and drawn")
			# carrying a hammer counts as a melee weapon: no extra knife
			p.equipment["melee"] = {}
			p.equipment["backpack"] = {"id": "backpack_small"}   # the hammer (2x1) does not fit the pockets
			InventoryGrid.sync(p)
			p._gear_changed({})
			check(p.add_item("tool_hammer", 1), "hammer stowed in the daypack")
			p.take_damage(1000.0)
			await _frames(2)
			p.respawn(Vector3(0, 0.2, 0))
			await _frames(2)
			check(p.get_equipped("melee").get("id", "") != "pocket_knife" and p.count_item("pocket_knife") == 0 and p.count_item("tool_hammer") == 1,
				"respawn while carrying a hammer: no pocket knife added (melee %s)" % str(p.get_equipped("melee")))
		p.queue_free()
		await _frames(3)

	# ---------- part 2: the real game, both worlds, every character
	var net: Node = root.get_node_or_null("Net")
	for wid in [1, 2]:
		for c in Characters.IDS:
			await _game(net, wid, c)
	net.character = ""
	print("---- t_spawn_loadout: %d FAIL" % fails)
	quit(1 if fails > 0 else 0)


func _flat(v: Vector3) -> Vector2:
	return Vector2(v.x, v.z)


## Loot entries (container entries + ground piles) within 60 m of p.
func _loot_near(p: Vector2) -> int:
	var n := 0
	for c in get_nodes_in_group("loot_container"):
		if _flat((c as Node3D).global_position).distance_to(p) <= 60.0:
			n += maxi(1, (c.get("contents") as Array).size())
	for li in get_nodes_in_group("loot_item"):
		if _flat((li as Node3D).global_position).distance_to(p) <= 60.0:
			n += 1
	return n


func _game(net: Node, wid: int, c: String) -> void:
	var tag := "w%d %s" % [wid, c]
	net.world_id = wid
	net.character = c
	check(net.host_solo(31371) == OK, "%s: Net.host_solo ok" % tag)
	var main: Node = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	current_scene = main
	for _i in 40:
		await physics_frame
	var hp = net.players.get(1)
	check(hp != null, "%s: host player spawned" % tag)
	if hp == null:
		return
	_check_kit(hp, c, tag)
	var w = main.world
	var homes: Dictionary = preload("res://scripts/world/character_spawns.gd").homes(w)
	var home: Vector3 = w.character_spawn_point(c, net.spawn_slot_for(1))
	var d := _flat(hp.global_position).distance_to(_flat(home))
	print("INFO  %s home %s (%s, %s), player at %s" % [tag, str(home.snapped(Vector3.ONE)), homes[c]["place"], homes[c]["source"], str(hp.global_position.snapped(Vector3.ONE))])
	check(d < 3.0, "%s: starts at the character's home (%.1f m off)" % [tag, d])
	check(hp.global_position.y > home.y - 2.5, "%s: standing on the ground (y %.1f, home %.1f)" % [tag, hp.global_position.y, home.y])
	# open ground: nothing solid above the head, no vehicle on the spot
	var space: PhysicsDirectSpaceState3D = hp.get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(hp.global_position + Vector3(0, 40, 0), hp.global_position + Vector3(0, 2.0, 0), 1)
	var hit := space.intersect_ray(q)
	check(hit.is_empty(), "%s: open sky over the spawn (hit %s)" % [tag, str(hit.get("collider", ""))])
	var near_veh := INF
	for v in w.find_children("*", "VehicleBody3D", true, false):
		near_veh = minf(near_veh, (v as Node3D).global_position.distance_to(hp.global_position))
	check(near_veh > 3.0, "%s: no vehicle on the spawn (nearest %.1f m)" % [tag, near_veh])
	# where the homes are (zones measured from the world, scripts/world/character_spawns.gd)
	var CS := preload("res://scripts/world/character_spawns.gd")
	var zn: Dictionary = CS.zones(w)
	var cen: Vector2 = zn["cen"]
	var hc: Vector3 = homes["city"]["pos"]
	var hs: Vector3 = homes["suburbs"]["pos"]
	var hh: Vector3 = homes["hillbilly"]["pos"]
	var dc := _flat(hc).distance_to(cen)
	var ds := _flat(hs).distance_to(cen)
	var dh := _flat(hh).distance_to(cen)
	if c == "city":
		check(dh > ds and ds > dc, "%s: homes go outward: city %.0f m < suburbs %.0f m < hillbilly %.0f m from the centre" % [tag, dc, ds, dh])
		check(CS.in_downtown(w, hc) and dc <= 0.5 * float(zn["downtown_r"]) + 30.0,
			"%s: city home %s in central downtown (%.0f m from the centre, downtown %.0f m)" % [tag, homes["city"]["place"], dc, zn["downtown_r"]])
		var best := 0
		var mine := 0
		for l in zn["downtown"]:
			var sc := _loot_near(_flat(l["pos"]))
			best = maxi(best, sc)
		mine = _loot_near(_flat(hc))
		check(mine >= int(best * 0.5), "%s: plenty of loot round the city home (%d within 60 m, best downtown place %d)" % [tag, mine, best])
	if c == "suburbs":
		check(CS.in_suburbs(w, hs) and not CS.in_downtown(w, hs), "%s: suburbs home %s in the suburban ring (%.0f m; ring %.0f..%.0f m)" % [tag, homes["suburbs"]["place"], ds, zn["downtown_r"], zn["farm_r"]])
		var mid := (float(zn["downtown_r"]) + float(zn["farm_r"])) * 0.5
		var span := float(zn["farm_r"]) - float(zn["downtown_r"])
		check(absf(ds - mid) <= span * 0.4, "%s: suburbs home roughly midway between downtown and the farms (%.0f m, middle %.0f m)" % [tag, ds, mid])
		var near_house := INF
		for hp2 in zn["houses"]:
			near_house = minf(near_house, (hp2 as Vector2).distance_to(_flat(hs)))
		check(wid == 1 or near_house < 40.0, "%s: suburbs home by a house (nearest %.0f m)" % [tag, near_house])
	if c == "hillbilly":
		var edge := CS.edge_distance(w, hh)
		var half := float(zn["half"])
		check(edge >= CS.edge_margin(w) - 6.0 and edge <= 0.3 * half,
			"%s: hillbilly home %s near the map edge, inside the wall (%.0f m in; margin %.0f, max %.0f)" % [tag, homes["hillbilly"]["place"], edge, CS.edge_margin(w), 0.3 * half])
		var far := true
		for l in w.get_locations("farm"):
			if _flat(l["pos"]).distance_to(cen) > dh + 5.0:
				far = false
		check(far and dh > float(zn["farm_r"]), "%s: hillbilly home out past the farms (%.0f m from the centre)" % [tag, dh])
		var nrm: Vector3 = w.terrain.normal_at(hh.x, hh.z)
		check(nrm.y > 0.9, "%s: hillbilly home on walkable ground (normal y %.2f)" % [tag, nrm.y])
	# 4 co-op players with the same character: distinct slots, apart from each other
	var slots: Array = []
	for sidx in 4:
		slots.append(w.character_spawn_point(c, sidx))
	var min_gap := INF
	for i in 4:
		for j in range(i + 1, 4):
			min_gap = minf(min_gap, _flat(slots[i]).distance_to(_flat(slots[j])))
	check(min_gap >= 2.0, "%s: the 4 co-op slots are distinct and apart (closest %.1f m)" % [tag, min_gap])
	# no zombie started near any character home
	var nearest_z := INF
	var all_homes: Array = w.character_spawn_points()
	for z in get_nodes_in_group("zombies"):
		for h in all_homes:
			nearest_z = minf(nearest_z, _flat((z as Node3D).global_position).distance_to(_flat(h)))
	check(nearest_z >= 40.0, "%s: no zombie within 40 m of any character home at the start (nearest %.0f m)" % [tag, nearest_z])
	# die far away, respawn through the death screen: back home, nothing re-given
	hp.global_position = home + Vector3(60, 2, 60)
	var guns_before: Array = (hp.weapons.weapon_ids() as Array).duplicate()
	var ammo_kit: Dictionary = Characters.get_data(c)["ammo"]
	var cal := str(ammo_kit.keys()[0]) if not ammo_kit.is_empty() else "bandage"   # city: no ammo, check an item
	hp.inventory[cal] = 1
	hp.take_damage(1000.0)
	await _frames(2)
	var ui = DeathUI.new()
	ui.standalone = true
	root.add_child(ui)
	ui.bind_player(hp)
	await _frames(2)
	check(ui.respawn(), "%s: death screen respawn" % tag)
	for _i in 10:
		await physics_frame
	var d2 := _flat(hp.global_position).distance_to(_flat(home))
	check(d2 < 3.0 and not hp.is_dead, "%s: respawned at the character's home (%.1f m off)" % [tag, d2])
	check(hp.weapons.weapon_ids() == guns_before and hp.count_item(cal) == 1, "%s: respawn keeps the guns, no ammo refill (%s %d)" % [tag, cal, hp.count_item(cal)])
	ui.queue_free()
	main.queue_free()
	await _frames(3)
	net.leave()
	await _frames(3)

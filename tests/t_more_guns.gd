extends SceneTree
## The six guns added on Quaternius CC0 models (Glock 17, S&W 686 .357, B&T APC9, AKM, scoped Remington 700,
## sawed-off double barrel) next to the four Kuptchi guns: ten in all.
## Checks: registry / calibres / ammo items / loot tables / recipes / deconstruct yields / icons / pickup visuals;
## every static gun builds with its model, a muzzle at the front, a sight line along the bore and a pack arms style;
## the Remington is scoped (the viewmodel shows the scope picture at full ADS and hides the 3D gun); the revolver and
## the sawed-off reload the whole cylinder / both barrels with no extra chambered round; every new gun fires and
## reloads in a player's hands; world-2 placement tables (GunSpots / GunLoot) name every gun.
## Run: godot --headless --path . --script res://tests/t_more_guns.gd

const ItemDB = preload("res://scripts/world/item_db.gd")
const Recipes = preload("res://scripts/world/recipes.gd")
const PickupVisuals = preload("res://scripts/world/pickup_visuals.gd")
const GunAudio = preload("res://scripts/weapons/gun_audio.gd")
const GunLoot = preload("res://scripts/world/gun_loot.gd")
const GunSpots = preload("res://scripts/world/gun_spots.gd")
const InventoryGrid := preload("res://scripts/player/inventory_grid.gd")

const NEW := {
	# id: [caliber, magazine, automatic, holster/primary, revolver-style load]
	"glock": ["9mm", 17, false, "holster", false],
	"revolver": ["357", 6, false, "holster", true],
	"apc9": ["9mm", 30, true, "primary", false],
	"akm": ["762", 30, true, "primary", false],
	"rem700": ["308", 5, false, "primary", false],
	"sawedoff": ["12ga", 2, false, "primary", true],
}
const STYLES := ["pistol", "smg", "rifle", "shotgun"]

var fails := 0


func check(cond: bool, label: String) -> void:
	if cond:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label)


func _initialize() -> void:
	_run.call_deferred()


func _frames(n: int) -> void:
	for _i in range(n):
		await physics_frame


func _run() -> void:
	_test_data()
	_test_models()
	_test_world_tables()
	await _test_in_hand()
	print("RESULT  failures=%d" % fails)
	quit(1 if fails > 0 else 0)


func _test_data() -> void:
	check(WeaponDB.GUN_IDS.size() == 10 and WeaponDB.ids().size() == 10, "ten guns %s" % str(WeaponDB.GUN_IDS))
	var models := {}
	for id in WeaponDB.ids():
		var m := str(WeaponDB.get_weapon(str(id)).model)
		check(not models.has(m), "%s has its own model" % id)
		models[m] = true
	for cal in ["357", "762", "308"]:
		check(WeaponDB.CALIBERS.has(cal), "calibre %s is in the game" % cal)
		var aid: String = "ammo_" + str(cal)
		check(ItemDB.has_item(aid) and ItemDB.reserve_key(aid) == cal, "%s is an ammo item for %s" % [aid, cal])
		check(PickupVisuals.VISUALS.has(aid), "%s has a pickup model" % aid)
		check(ResourceLoader.exists("res://assets/icons/%s.png" % aid), "%s has a baked icon" % aid)
		check(not Recipes.get_recipe(aid).is_empty() or _has_ammo_recipe(cal), "ammo %s can be crafted" % cal)
		check(not ItemDB.deconstruct_yield(aid).is_empty(), "%s deconstructs" % aid)
	for id in NEW:
		var spec: Array = NEW[id]
		var wd: WeaponData = WeaponDB.get_weapon(id)
		check(wd != null, "%s is registered" % id)
		if wd == null:
			continue
		check(wd.caliber == str(spec[0]) and wd.mag_size == int(spec[1]) and wd.automatic == bool(spec[2]),
			"%s: %s, %d rounds, %s" % [id, wd.caliber, wd.mag_size, "auto" if wd.automatic else "semi"])
		check(wd.revolver == bool(spec[4]), "%s revolver-style load = %s" % [id, str(spec[4])])
		check(not wd.per_round_reload, "%s reloads in one go (cylinder / break-open / magazine)" % id)
		check(wd.damage > 0.0 and wd.fire_rate_rpm > 0.0 and wd.muzzle_velocity > 100.0 and wd.reload_tactical > 0.5,
			"%s has believable stats (dmg %.0f, %.0f rpm, %.0f m/s, reload %.1fs)" % [id, wd.damage, wd.fire_rate_rpm, wd.muzzle_velocity, wd.reload_tactical])
		var iid: String = "weapon_" + str(id)
		check(ItemDB.has_item(iid) and ItemDB.equip_slot(iid) == str(spec[3]), "%s is a %s item" % [iid, spec[3]])
		check(ResourceLoader.exists("res://assets/icons/%s.png" % iid), "%s has a baked icon" % iid)
		check(not Recipes.get_recipe("gun_" + id).is_empty() and int(Recipes.get_recipe("gun_" + id)["cost"].get("gun_parts", 0)) > 0,
			"gun_%s workbench recipe uses gun_parts" % id)
		check(int(ItemDB.deconstruct_yield(iid).get("gun_parts", 0)) > 0, "%s deconstructs into gun_parts" % iid)
		check(GunAudio.stream(id, "fire") != null and GunAudio.stream(id, "reload") != null, "%s has fire + reload sounds" % id)
	check(WeaponDB.get_weapon("rem700").ads_fov < 25.0, "the Remington's scope zooms (ADS fov %.0f)" % WeaponDB.get_weapon("rem700").ads_fov)
	check(WeaponDB.get_weapon("akm").damage > WeaponDB.get_weapon("m4").damage, "7.62 hits harder than 5.56")
	check(WeaponDB.get_weapon("rem700").damage > WeaponDB.get_weapon("akm").damage, ".308 hits harder than 7.62x39")
	check(WeaponDB.get_weapon("revolver").damage > WeaponDB.get_weapon("glock").damage, ".357 hits harder than 9mm")


func _has_ammo_recipe(cal: String) -> bool:
	for r in Recipes.all():
		if str(r["kind"]) == "ammo" and str(r["give"]) == cal:
			return true
	return false


func _test_models() -> void:
	for id in NEW:
		var wd: WeaponData = WeaponDB.get_weapon(id)
		var m := str(wd.model)
		check(GunMesh.is_static(m) and STYLES.has(GunMesh.style(m)), "%s: static model on the '%s' arms" % [id, GunMesh.style(m)])
		check(ResourceLoader.exists("res://assets/kuptchi_weapons/anims/arms_%s.res" % GunMesh.style(m)), "%s arms library exists" % id)
		var g := GunMesh.build(m)
		root.add_child(g)
		var mesh := g.get_node_or_null("Model/Mesh")
		check(mesh != null and str(mesh.scene_file_path).begins_with("res://assets/quaternius_guns/"), "%s model from assets/quaternius_guns (%s)" % [id, mesh.scene_file_path if mesh else "?"])
		var mz := GunMesh.muzzle_of(g)
		check(mz != null, "%s has a muzzle" % id)
		var ext: Dictionary = g.get_meta("extent", {})
		var span: Vector3 = (ext.get("hi", Vector3.ZERO) as Vector3) - (ext.get("lo", Vector3.ZERO) as Vector3)
		check(span.length() > 0.12, "%s has bounds (%.2f m across)" % [id, span.length()])
		var front: Vector3 = g.get_meta("sight_front", Vector3.ZERO)
		var rear: Vector3 = g.get_meta("sight_rear", Vector3.ZERO)
		var line := front - rear
		check(line.length() > 0.05, "%s sight radius %.3f m" % [id, line.length()])
		if mz != null and line.length() > 0.0:
			var gm := (g.get_node("Model") as Node3D)
			var mz_l := gm.global_transform.affine_inverse() * mz.global_position
			check(mz_l.x > front.x - 0.06, "%s muzzle is at the front (%.3f vs sight %.3f)" % [id, mz_l.x, front.x])
			check(absf(line.normalized().y) < 0.06 and absf(line.normalized().z) < 0.03, "%s sight line runs along the bore within ~3 deg (a side-by-side rib slopes) %s" % [id, str(line.normalized())])
			check(front.y > mz_l.y, "%s sights sit above the bore" % id)
		check(str(g.get_meta("sight_kind", "")) == ("scope" if id == "rem700" else str(g.get_meta("sight_kind", ""))) and str(g.get_meta("sight_kind", "")) != "",
			"%s sight kind '%s'" % [id, g.get_meta("sight_kind", "")])
		var p := GunMesh.world_pickup(m)
		check(p != null and p.get_child_count() > 0, "%s has a world pickup model" % id)
		if p != null:
			p.free()
		g.free()
	check(GunMesh.sight_kind("rem700") == "scope", "the Remington 700 is scoped")


func _test_world_tables() -> void:
	var on_spots := {}
	for k in GunSpots.RULES:
		for gid in (GunSpots.RULES[k][1] as Dictionary):
			on_spots[str(gid)] = true
	var in_bonus := {}
	for k in GunLoot.BONUS:
		for gid in (GunLoot.BONUS[k][1] as Dictionary):
			in_bonus[str(gid)] = true
	for id in WeaponDB.GUN_IDS:
		var iid: String = "weapon_" + str(id)
		check(GunLoot.GUNS.has(iid) and GunLoot.AMMO_OF.has(iid) and GunLoot.MAG.has(iid), "%s is in GunLoot's gun list" % iid)
		check(on_spots.has(iid), "%s is laid out on furniture tops (GunSpots)" % iid)
		check(in_bonus.has(iid), "%s can turn up in containers (GunLoot)" % iid)
		check(GunLoot.AMMO_PER.has(str(GunLoot.AMMO_OF[iid])), "%s ammo has a loose-ammo size" % iid)
	for k in GunLoot.STOCK_AMMO:
		for a in GunLoot.STOCK_AMMO[k]:
			check(GunLoot.AMMO_PER.has(str(a)), "stocked ammo %s at %s is known" % [a, k])
	# context: hunting guns at farms, the AKM / APC9 with the police
	check((GunSpots.RULES["barn|workbench"][1] as Dictionary).has("weapon_rem700"), "the deer rifle lies on the barn bench")
	check((GunSpots.RULES["police_armory|desk_steel"][1] as Dictionary).has("weapon_apc9"), "the police armory has the APC9")


func _test_in_hand() -> void:
	var floor_body := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(200, 1, 200)
	cs.shape = box
	floor_body.add_child(cs)
	floor_body.position = Vector3(0, -0.5, 0)
	root.add_child(floor_body)
	var player = (load("res://scenes/player/player.tscn") as PackedScene).instantiate()
	player.name = "1"
	player.position = Vector3(0, 0.2, 0)
	root.add_child(player)
	await _frames(10)
	player.equipment["backpack"] = {"id": "backpack_large"}
	InventoryGrid.sync(player)
	var w: WeaponController = player.weapons
	w.realism_enabled = false
	for id in NEW:
		w.give_weapon(id)
	for id in NEW:
		var wd: WeaponData = WeaponDB.get_weapon(id)
		var idx := w.weapon_ids().find(id)
		check(idx >= 0, "[%s] in the player's slots" % id)
		if idx < 0:
			continue
		if w.current_slot != idx:
			w.equip(idx)
		await _frames(100)
		check(w.state == WeaponController.State.READY, "[%s] drawn and ready" % id)
		var h: Node3D = w._hands
		check(h != null and h.style() == GunMesh.style(wd.model), "[%s] on the %s arms" % [id, GunMesh.style(wd.model)])
		var s: Dictionary = w.slots[idx]
		var loaded := int(s["mag"]) + (1 if bool(s["chambered"]) else 0)
		check(loaded == wd.mag_size, "[%s] comes loaded with %d (%d)" % [id, wd.mag_size, loaded])
		# fire two shots
		var before := loaded
		w._cooldown = 0.0
		w._try_fire(wd)
		await _frames(int(ceil(wd.seconds_between_shots() * 60.0)) + 2)
		w._cooldown = 0.0
		w._try_fire(wd)
		loaded = int(s["mag"]) + (1 if bool(s["chambered"]) else 0)
		check(loaded == before - 2, "[%s] two shots fired (%d -> %d)" % [id, before, loaded])
		# empty it and reload from the bag
		s["mag"] = 0
		s["chambered"] = false
		player.add_item(wd.caliber, wd.mag_size * 2)
		await _frames(30)
		check(w.start_reload(), "[%s] reload starts" % id)
		var t := 0
		while w.state == WeaponController.State.RELOADING and t < 600:
			await physics_frame
			t += 1
		loaded = int(s["mag"]) + (1 if bool(s["chambered"]) else 0)
		check(loaded == wd.mag_size, "[%s] empty reload fills it to %d (got %d after %.1fs)" % [id, wd.mag_size, loaded, t / 60.0])
		if wd.revolver:
			check(not bool(s["chambered"]) and int(s["mag"]) == wd.mag_size, "[%s] cylinder / barrels hold every round, none chambered extra" % id)
		if id == "rem700":
			var vm = h
			w.state = WeaponController.State.READY
			vm.set("_ads", 1.0)
			vm.call("_update_scope")
			check(vm.scope_up(), "[rem700] at full ADS the scope picture is up")
			vm.set("_ads", 0.0)
			vm.call("_update_scope")
			check(not vm.scope_up(), "[rem700] off ADS the scope picture is down")
	player.queue_free()
	await _frames(2)

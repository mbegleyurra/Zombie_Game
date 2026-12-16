extends SceneTree
## The Kuptchi gun swap: the four original guns are the Kuptchi Retro Weapon Pack's, each built from the pack's own
## model, animated with the pack's first-person arms, firing with the CC0 military SFX pack sounds. (Six more guns on
## Quaternius CC0 models ride the same arms - tests/t_more_guns.gd; here they only count towards the ten.)
## Checks: WeaponDB / ItemDB / recipes / loot list only game guns, every pack model loads from assets/kuptchi_weapons,
## magazine sizes match the models, fire + reload (incl. shotgun per-shell) work, a gunfire AudioStreamPlayer plays
## on every shot for the shooter and an AudioStreamPlayer3D for other peers, loot never yields a removed gun, the
## (test kit) player carries all four, the arms clips cover draw / hide / fire / reload / ADS and ADS lines the sights up.
## Run: godot --headless --path . --script res://tests/t_kuptchi_guns.gd

const FullKit := preload("res://tests/full_kit.gd")   ## the old every-gun kit (players now start with their character kit)
const ItemDB = preload("res://scripts/world/item_db.gd")
const Recipes = preload("res://scripts/world/recipes.gd")
const PickupVisuals = preload("res://scripts/world/pickup_visuals.gd")
const GunAudio = preload("res://scripts/weapons/gun_audio.gd")
const LootItem = preload("res://scripts/world/loot_item.gd")

const GUNS := {
	# id: [pack gun, magazine capacity the model shows, caliber, automatic]
	"pistol": ["Pistol_01", 9, "9mm", false],
	"smg": ["SMG_01", 20, "9mm", true],
	"m4": ["Rifle_01", 30, "556", true],
	"shotgun": ["Shotgun_01", 4, "12ga", false],
}
const REMOVED := ["ak", "hunting", "ar", "ar_t1", "ar_t2", "ar_t3"]
const REMOVED_AMMO := ["545", "68", "300"]   # (7.62 came back with the AKM)
const ALL_GUNS := ["pistol", "glock", "revolver", "smg", "apc9", "m4", "akm", "rem700", "shotgun", "sawedoff"]
const ARMS_CLIPS := ["draw", "hide", "idle", "idle_aim", "walk", "walk_aim", "run", "fire", "fire_aim", "aim_start", "aim_end"]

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
	_test_registry()
	_test_models()
	_test_loot()
	_test_audio_assets()
	await _test_player()
	print("RESULT  failures=%d" % fails)
	quit(1 if fails > 0 else 0)


# ------------------------------------------------------------------ data

func _test_registry() -> void:
	var ids: Array = WeaponDB.ids()
	ids.sort()
	var want: Array = GUNS.keys()
	want.sort()
	var all_sorted: Array = ALL_GUNS.duplicate()
	all_sorted.sort()
	check(ids == all_sorted and want.all(func(k): return ids.has(k)), "WeaponDB ids are the ten game guns, the four Kuptchi guns among them %s" % str(ids))
	check(Array(WeaponDB.GUN_IDS) == ALL_GUNS, "GUN_IDS lists them in slot order")
	for r in REMOVED:
		check(not WeaponDB.has_weapon(r), "removed gun '%s' is gone from WeaponDB" % r)
	var models := {}
	for id in GUNS:
		var wd: WeaponData = WeaponDB.get_weapon(id)
		var spec: Array = GUNS[id]
		check(wd.mag_size == int(spec[1]), "%s magazine holds %d (what the %s model shows)" % [id, wd.mag_size, spec[0]])
		check(wd.caliber == str(spec[2]) and wd.automatic == bool(spec[3]), "%s fires %s, %s" % [id, wd.caliber, "full auto" if wd.automatic else "semi / pump"])
		check(GunMesh.has_model(wd.model) and str(GunMesh.MODELS[wd.model]["gun"]) == str(spec[0]), "%s uses the pack's %s" % [id, spec[0]])
		check(not models.has(wd.model), "%s has its own model (no two guns share one)" % id)
		models[wd.model] = id
		check(wd.draw_time > 0.0 and wd.ads_time > 0.0, "%s draw %.2fs / ADS %.2fs set" % [id, wd.draw_time, wd.ads_time])
	check(GunMesh.MODELS.size() == 4 and GunMesh.models().size() == 10, "GunMesh knows the four pack models + six static models %s" % str(GunMesh.models()))
	var sg: WeaponData = WeaponDB.get_weapon("shotgun")
	check(sg.per_round_reload and sg.pellets > 1, "shotgun is tube fed and fires buckshot")
	check(is_equal_approx(sg.reload_time(true, 4), sg.reload_start_time + 4 * sg.round_time + sg.chamber_time), "shotgun empty reload = ReloadStart + 4 x ReloadStep + ReloadEnd (pump)")
	# items, recipes: only the four guns and their three ammo types
	var weapon_items := []
	for iid in ItemDB.all_ids():
		var d: Dictionary = ItemDB.get_item(str(iid))
		if str(d.get("type", "")) == "weapon":
			weapon_items.append(str(d.get("weapon_id", "")))
		if str(d.get("type", "")) == "ammo":
			check(WeaponDB.CALIBERS.has(ItemDB.reserve_key(str(iid))), "ammo item %s feeds a gun in the game" % iid)
	weapon_items.sort()
	check(weapon_items == all_sorted, "ItemDB weapon items are exactly the ten guns %s" % str(weapon_items))
	for a in REMOVED_AMMO:
		check(not ItemDB.has_item("ammo_" + a), "removed ammo ammo_%s is gone" % a)
	for rc in Recipes.all():
		if str(rc["kind"]) == "weapon":
			check(WeaponDB.has_weapon(str(rc["give"])), "workbench recipe %s builds a game gun" % rc["id"])
		elif str(rc["kind"]) == "ammo":
			check(WeaponDB.CALIBERS.has(str(rc["give"])), "ammo recipe %s is for a game caliber" % rc["id"])
	for vid in PickupVisuals.VISUALS:
		check(ItemDB.has_item(str(vid)), "pickup visual %s belongs to an existing item" % vid)


func _test_models() -> void:
	for id in GUNS:
		var wd: WeaponData = WeaponDB.get_weapon(id)
		var g := GunMesh.build(wd.model)
		var model := g.get_node_or_null("Model") as Node3D
		check(model != null and model.scene_file_path.begins_with("res://assets/kuptchi_weapons/Guns/" + str(GUNS[id][0])), "%s model loads from %s" % [id, model.scene_file_path if model else "?"])
		check(GunMesh.is_kuptchi(g), "%s is tagged as a Kuptchi model" % id)
		var skinned := 0
		var nearest := true
		for mi in g.find_children("*", "MeshInstance3D", true, false):
			var m := mi as MeshInstance3D
			if m.mesh == null:
				continue
			if m.skin != null:
				skinned += 1
			for s in m.mesh.get_surface_count():
				var mat := m.get_active_material(s) as StandardMaterial3D
				nearest = nearest and mat != null and mat.texture_filter == BaseMaterial3D.TEXTURE_FILTER_NEAREST and mat.albedo_texture != null
		check(skinned >= 2, "%s has the pack's skinned parts (%d)" % [id, skinned])
		check(nearest, "%s textures are drawn with nearest filtering (PSX look)" % id)
		if str(GunMesh.MODELS[wd.model]["mag"]) != "":
			check(g.find_child("MagazineAttach", true, false) != null, "%s magazine mesh rides the Magazine bone" % id)
		var muz := GunMesh.muzzle_of(g)
		var ext: Dictionary = g.get_meta("extent")
		var mz: Vector3 = model.transform * muz.position
		check(muz != null and muz.get_parent() == model and absf(mz.z - (ext["lo"] as Vector3).z) < 0.02, "%s muzzle is at the front of the gun (z %.3f, front %.3f)" % [id, mz.z, (ext["lo"] as Vector3).z])
		check(g.has_meta("sight_front") and g.has_meta("sight_dir"), "%s carries its sight line" % id)
		var pk := GunMesh.world_pickup(wd.model)
		check(pk != null and (pk.get_meta("size") as Vector3).x > 0.15, "%s dropped pickup uses the pack model" % id)
		pk.free()
		g.free()
		var lib := load("res://assets/kuptchi_weapons/anims/arms_%s.res" % wd.model) as AnimationLibrary
		var missing := []
		for c in ARMS_CLIPS:
			if lib == null or not lib.has_animation(c):
				missing.append(c)
		if wd.per_round_reload:
			for c in ["reload_start", "reload_step", "reload_end"]:
				if not lib.has_animation(c):
					missing.append(c)
		elif not lib.has_animation("reload"):
			missing.append("reload")
		check(missing.is_empty(), "%s arms clips present (missing %s)" % [id, str(missing)])
		var glib := load("res://assets/kuptchi_weapons/anims/gun_%s.res" % wd.model) as AnimationLibrary
		check(glib != null and glib.has_animation("fire") and (glib.has_animation("reload") or glib.has_animation("reload_step")), "%s gun clips (fire, reload) present" % id)


func _test_loot() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 4242
	var bad := {}
	var guns_seen := {}
	var tables: Array = ItemDB.table_names()
	for t in tables:
		for _i in 600:
			var it: Dictionary = ItemDB.pick_one(str(t), rng)
			if it.is_empty():
				continue
			var iid := str(it["id"])
			if not ItemDB.has_item(iid):
				bad[iid] = true
				continue
			var d: Dictionary = ItemDB.get_item(iid)
			if str(d.get("type", "")) == "weapon":
				var wid := str(d.get("weapon_id", ""))
				guns_seen[wid] = true
				if not WeaponDB.has_weapon(wid):
					bad[iid] = true
	check(bad.is_empty(), "rolling every loot table (%d tables x 600) never yields a removed / unknown item %s" % [tables.size(), str(bad.keys())])
	check(guns_seen.size() >= 3 and guns_seen.keys().all(func(k): return ALL_GUNS.has(k)), "loot rolls the game's guns %s" % str(guns_seen.keys()))
	var txt := FileAccess.get_file_as_string("res://data/hand_map/placements.json")
	var stale := []
	for r in REMOVED:
		if txt.contains("\"weapon_%s\"" % r):
			stale.append("weapon_" + r)
	for a in REMOVED_AMMO:
		if txt.contains("\"ammo_%s\"" % a):
			stale.append("ammo_" + a)
	check(stale.is_empty(), "hand-placed map loot names no removed gun or ammo %s" % str(stale))


func _test_audio_assets() -> void:
	for id in GUNS:
		var st := GunAudio.stream(id, "fire")
		check(st is AudioStreamRandomizer and (st as AudioStreamRandomizer).streams_count >= 1, "%s has gunfire sounds (%d variants)" % [id, (st as AudioStreamRandomizer).streams_count if st is AudioStreamRandomizer else 0])
		var r := st as AudioStreamRandomizer
		var ok := r != null and r.random_pitch > 1.0
		for i in (r.streams_count if r else 0):
			ok = ok and r.get_stream(i) != null and r.get_stream(i).resource_path.begins_with("res://assets/audio/guns/")
		check(ok, "%s shots come from assets/audio/guns with pitch jitter" % id)
	check(GunAudio.stream("pistol", "reload") != null and GunAudio.stream("smg", "reload") != null and GunAudio.stream("m4", "reload") != null, "magazine guns have reload sounds")
	check(GunAudio.stream("shotgun", "pump") != null, "the shotgun has its pump sound")
	check(GunAudio.stream("", "dry") != null, "dry-fire click exists")


# ------------------------------------------------------------------ in play

func _player(pname: String, pos: Vector3) -> Node:
	var p = (load("res://scenes/player/player.tscn") as PackedScene).instantiate()
	p.name = pname
	p.position = pos
	root.add_child(p)
	return p


func _played(id: String, kind: String, positional: bool, since: int) -> bool:
	for i in range(since, GunAudio.play_log.size()):
		var e: Dictionary = GunAudio.play_log[i]
		if str(e["id"]) == id and str(e["kind"]) == kind and bool(e["positional"]) == positional:
			return true
	return false


func _test_player() -> void:
	var floor_body := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(300, 1, 300)
	cs.shape = box
	floor_body.add_child(cs)
	floor_body.position = Vector3(0, -0.5, 0)
	root.add_child(floor_body)
	var cam := Camera3D.new()
	root.add_child(cam)
	var player = _player("1", Vector3(0, 0.2, 0))
	await _frames(10)
	var w: WeaponController = player.weapons
	check(w.weapon_ids() == ["pistol"] and w.weapon_data().id == "pistol", "the default (City) player spawns with the pistol in hand %s" % str(w.weapon_ids()))
	# the old every-gun kit (players now start with their character's kit) for the per-gun checks below
	FullKit.apply(player)
	check(w.weapon_ids() == ["pistol", "smg", "m4", "shotgun"], "full test kit: all four guns %s" % str(w.weapon_ids()))
	check(player.count_item("9mm") > 0 and player.count_item("556") > 0 and player.count_item("12ga") > 0, "full test kit: ammo for every gun")
	for id in GUNS:
		var s: Dictionary = w.slots[w._find_slot(id)]
		check(int(s["mag"]) + (1 if bool(s["chambered"]) else 0) == WeaponDB.get_weapon(id).mag_size, "%s loaded with a full magazine" % id)
	var h: Node3D = w._hands
	check(h != null and h.current_arms_anim() == "draw", "equip plays the arms Draw clip")

	for id in GUNS:
		var wd: WeaponData = WeaponDB.get_weapon(id)
		w.equip(w._find_slot(id))
		await _frames(90)
		h = w._hands
		check(h != null and w.state == WeaponController.State.READY and w.weapon_data().id == id, "[%s] drawn and ready" % id)
		if h == null:
			continue
		check(h.current_arms_anim() in ["idle", "walk"], "[%s] breathing idle after the draw (%s)" % [id, h.current_arms_anim()])
		player.add_item(wd.caliber, 100)
		# ---- fire: ammo, arms + gun clips, muzzle flash, sound
		w._cooldown = 0.0
		w.state = WeaponController.State.READY
		var s: Dictionary = w.slots[w.current_slot]
		var before := int(s["mag"]) + (1 if bool(s["chambered"]) else 0)
		var log0 := GunAudio.play_log.size()
		w._try_fire(wd)
		var after := int(s["mag"]) + (1 if bool(s["chambered"]) else 0)
		check(after == before - 1, "[%s] a shot uses one round (%d -> %d)" % [id, before, after])
		check(h.current_arms_anim() == "fire" and h.current_gun_anim() == "fire", "[%s] arms Fire + gun Fire clips play on the shot (%s / %s)" % [id, h.current_arms_anim(), h.current_gun_anim()])
		var sfx := w.get_node_or_null("GunSfx_fire") as AudioStreamPlayer
		check(sfx != null and sfx.stream == GunAudio.stream(id, "fire") and sfx.max_polyphony >= 6, "[%s] gunfire AudioStreamPlayer with the gun's sounds and polyphony %d" % [id, sfx.max_polyphony if sfx else 0])
		check(sfx != null and sfx.playing and _played(id, "fire", false, log0), "[%s] the gunfire sound plays for the shooter" % id)
		var fl: Node3D = w._flash_rig
		var star := fl.get_node_or_null("Star") as MeshInstance3D if fl != null else null
		check(fl != null and fl.visible and star != null and ((star.material_override as StandardMaterial3D).albedo_texture as Texture2D).resource_path.ends_with("FX/MuzzleFlash.png"), "[%s] the pack's MuzzleFlash.png star shows at the muzzle" % id)
		check(fl != null and fl.get_parent() == GunMesh.muzzle_of(w._gun), "[%s] flash sits on the muzzle marker" % id)
		if wd.automatic:
			var n0 := GunAudio.play_log.size()
			for _k in 5:
				w._cooldown = 0.0
				w._try_fire(wd)
			check(GunAudio.play_log.size() - n0 == 5, "[%s] rapid fire: one gunfire sound per shot (%d)" % [id, GunAudio.play_log.size() - n0])
		if id == "shotgun":
			await create_timer(1.0).timeout
			check(_played("shotgun", "pump", false, log0), "[shotgun] the pump sound follows the shot")
		# ---- ADS: aim clips + sights on the view axis. Headless has no mouse capture, so the arms are driven
		# exactly as WeaponController._update_arms drives them while the aim button is held.
		w.set_process(false)
		w._vm.position = Vector3.ZERO
		w._vm.rotation = Vector3.ZERO
		var saw_start := false
		for k in 45:
			h.set_motion(true, minf(1.0, (k + 1) / 8.0), 0.0, false, false)
			h.advance(1.0 / 30.0)
			saw_start = saw_start or h.current_arms_anim() == "aim_start"
		await process_frame   # (two frames: the hand BoneAttachment3D follows the skeleton pose a frame late)
		await process_frame
		# the live front sight (follows the gun bone carrying it: the 870's Fire clip leaves the Main bone a few mm off)
		var fg: Vector3 = (w._gun.get_node("Model") as Node3D).global_transform * (w._gun.get_meta("sight_front") as Vector3)
		if h.has_method("sight_points_global"):
			fg = h.sight_points_global()["front"]
		var f: Vector3 = player.camera.to_local(fg)
		var info: Dictionary = h.sight_screen_offset(player.camera)
		check(saw_start and h.current_arms_anim() == "idle_aim", "[%s] AimStart then the aiming cycle play (%s)" % [id, h.current_arms_anim()])
		check(absf(f.x) < 0.002 and absf(f.y) < 0.002 and f.z < -0.1, "[%s] ADS puts the front sight on the view axis (%.4f, %.4f, %.3f m)" % [id, f.x, f.y, f.z])
		check(float(info["angle"]) < 0.6, "[%s] ADS sight line parallel to the view axis (%.2f deg)" % [id, float(info["angle"])])
		h.play_fire(false, wd.seconds_between_shots())
		check(h.current_arms_anim() == "fire_aim", "[%s] a shot while aiming plays Fire_Aiming" % id)
		var saw_end := false
		for k in 45:
			h.set_motion(false, maxf(0.0, 1.0 - (k + 1) / 8.0), 0.0, false, false)
			h.advance(1.0 / 30.0)
			saw_end = saw_end or h.current_arms_anim() == "aim_end"
		check(saw_end and h.current_arms_anim() == "idle", "[%s] AimEnd back to the hip idle (%s)" % [id, h.current_arms_anim()])
		w.set_process(true)
		await _frames(5)
		# ---- reload: clip length = the controller's reload time
		s = w.slots[w.current_slot]
		s["mag"] = 0
		s["chambered"] = false
		w.state = WeaponController.State.READY
		log0 = GunAudio.play_log.size()
		check(w.start_reload(), "[%s] empty reload starts" % id)
		var missing := mini(wd.mag_size, player.count_item(wd.caliber))
		var want := wd.reload_time(true, missing if wd.per_round_reload else -1)
		check(h.is_playing() and absf(h.duration() - want) < 0.01, "[%s] reload clip lasts the reload time (%.2f vs %.2f s)" % [id, h.duration(), want])
		check(h.current_arms_anim() == ("reload_start" if wd.per_round_reload else "reload"), "[%s] arms reload clip plays (%s)" % [id, h.current_arms_anim()])
		if not wd.per_round_reload:
			check(_played(id, "reload", false, log0) or w.get_node_or_null("GunSfx_reload") != null or w.get_children().any(func(c): return c is Timer), "[%s] reload sound plays (or is timed to the hands)" % id)
		var g := 0
		var steps := 0
		while w.state == WeaponController.State.RELOADING and g < 400:
			g += 1
			w._update_timers(0.05, wd)
			h.advance(0.05)
			if h.current_arms_anim() == "reload_step":
				steps += 1
		s = w.slots[w.current_slot]
		check(w.state == WeaponController.State.READY and int(s["mag"]) + (1 if bool(s["chambered"]) else 0) == wd.mag_size, "[%s] reload completes to a full %d" % [id, wd.mag_size])
		if wd.per_round_reload:
			check(steps > 0, "[shotgun] ReloadStep plays for the shells")
			var t0 := Time.get_ticks_msec()
			while not _played("shotgun", "pump", false, log0) and Time.get_ticks_msec() - t0 < 6000:
				await process_frame
			check(_played("shotgun", "pump", false, log0), "[shotgun] the empty tube reload ends with the pump")

	# ---- dry fire click
	var wd2 := w.weapon_data()
	var s2: Dictionary = w.slots[w.current_slot]
	s2["mag"] = 0
	s2["chambered"] = false
	player.remove_item(wd2.caliber, 9999)
	w.state = WeaponController.State.READY
	w._cooldown = 0.0
	var l0 := GunAudio.play_log.size()
	w._try_fire(wd2)
	check(_played("", "dry", false, l0), "empty gun, no reserve: dry-fire click")

	# ---- holster plays Hide
	w.state = WeaponController.State.READY
	var old_h: Node3D = w._hands
	w.equip(w._find_slot("pistol"))
	check(old_h.current_arms_anim() == "hide", "switching guns plays the Hide clip on the old gun")
	await _frames(60)

	# ---- other peers: 3D gunshot + flash from the replicated shot event, third-person gun model
	var remote = _player("2", Vector3(6, 0.2, 0))
	await _frames(10)
	check(not remote.is_multiplayer_authority() and remote.weapons._hands == null, "remote player has no first-person arms")
	remote.equipped_id = "m4"
	remote.third_person = false
	var tp: Node3D = null
	for _k in 60:   # the avatar re-equips on its own process tick
		await process_frame
		tp = remote._avatar_gun
		if tp != null and is_instance_valid(tp) and GunMesh.is_kuptchi(tp) and str(tp.get_meta("kuptchi")) == "Rifle_01":
			break
	check(tp != null and GunMesh.is_kuptchi(tp) and str(tp.get_meta("kuptchi")) == "Rifle_01", "other players see the pack's Rifle_01 in the remote player's hands")
	var l1 := GunAudio.play_log.size()
	remote._rpc_shot_fx(remote.global_position + Vector3(0, 1.4, -0.6), PackedVector3Array([Vector3(0, 0, -880)]), 9.81, 400.0, "m4")
	var p3 := remote.get_node_or_null("GunSfx3D_fire") as AudioStreamPlayer3D
	check(p3 != null and p3.playing and p3.max_polyphony >= 6 and _played("m4", "fire", true, l1), "a remote shot plays a 3D gunshot (AudioStreamPlayer3D) at that player")
	remote._rpc_gun_sfx("m4", "reload", 3.3, true)
	await create_timer(0.7).timeout
	check(_played("m4", "reload", true, l1), "a remote reload is heard in 3D too")
	remote.queue_free()
	await _frames(3)

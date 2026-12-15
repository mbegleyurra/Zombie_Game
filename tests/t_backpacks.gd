extends SceneTree
## Backpacks: three tiers in ItemDB, found as loot, crafted at the workbench, worn to add grid columns (never losing
## an item: a take-off that would not fit is refused), shown on the player's back (local and remote peers) and
## operated from the inventory overlay.
## Run: xvfb-run -a godot --headless --path . --script res://tests/t_backpacks.gd

const LegacyKit := preload("res://tests/legacy_kit.gd")   # players spawn with every gun; these checks use the small kit

const ItemDB := preload("res://scripts/world/item_db.gd")
const InvGrid := preload("res://scripts/player/inventory_grid.gd")
const Recipes := preload("res://scripts/world/recipes.gd")
const ModelUtil := preload("res://scripts/world/model_util.gd")
const InvUI := preload("res://scripts/ui/inventory_ui.gd")

const PACKS := ["backpack_small", "backpack_medium", "backpack_large"]

var fails := 0
var notices: Array = []


func check(cond: bool, label: String) -> void:
	if cond:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label)


func _initialize() -> void:
	_run.call_deferred()


func _frames(n: int = 2) -> void:
	for _i in n:
		await process_frame


func _spawn(peer: String, pos: Vector3) -> Player:
	var p := (load("res://scenes/player/player.tscn") as PackedScene).instantiate() as Player
	p.name = peer
	p.position = pos
	root.add_child(p)
	LegacyKit.apply(p)
	return p


func _rolled_id(it) -> String:
	if it is Dictionary:
		return str(it.get("id", it.get("item", "")))
	if it is Array and (it as Array).size() > 0:
		return str(it[0])
	return str(it)


func _run() -> void:
	await physics_frame
	var floor_body := StaticBody3D.new()
	floor_body.collision_layer = 1
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(200, 1, 200)
	cs.shape = box
	floor_body.add_child(cs)
	floor_body.position = Vector3(0, -0.5, 0)
	root.add_child(floor_body)

	# ---- item data
	var grids: Array = []
	for id in PACKS:
		var d: Dictionary = ItemDB.get_item(id)
		check(not d.is_empty() and str(d["type"]) == "backpack" and ItemDB.is_backpack(id), "%s is a backpack item" % id)
		check(str(d.get("equip_slot", "")) == "backpack", "%s is worn in the BACKPACK slot" % id)
		grids.append(ItemDB.container_grid(id))
		check(int(d["stack"]) == 1, "%s does not stack" % id)
		var fp: Vector2i = ItemDB.footprint(id)
		check(fp.x >= 2 and fp.y >= 2, "%s has a multi-cell footprint (%dx%d)" % [id, fp.x, fp.y])
		check(ResourceLoader.exists(str(d["worn_model"])) and ResourceLoader.exists(str(d["model"])), "%s worn and pickup models exist in assets" % id)
		var m: Node3D = ModelUtil.fit_box(str(d["worn_model"]), d["worn_size"] as Vector3)
		check(m != null and m.find_children("*", "MeshInstance3D", true, false).size() > 0, "%s worn model loads with meshes (downloaded asset)" % id)
		if m != null:
			m.free()
	var areas: Array = []
	for g in grids:
		areas.append((g as Vector2i).x * (g as Vector2i).y)
	check(areas[0] > 0 and areas[0] < areas[1] and areas[1] < areas[2], "tiers hold 4x4 < 5x5 < 6x7 cells (%s)" % str(grids))
	check(ItemDB.container_grid("") == Vector2i.ZERO and ItemDB.container_grid("medkit") == Vector2i.ZERO and not ItemDB.is_backpack("medkit"), "non-packs have no grid")

	# ---- loot: every tier is rollable from at least one table
	var seen := {}
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	for t in ItemDB.table_names():
		for _i in 400:
			for it in ItemDB.roll_table(t, rng):
				var iid := _rolled_id(it)
				if PACKS.has(iid):
					seen[iid] = int(seen.get(iid, 0)) + 1
	for id in PACKS:
		check(int(seen.get(id, 0)) > 0, "%s drops from loot tables (%d rolls)" % [id, int(seen.get(id, 0))])

	# ---- workbench recipes (the crafting flow itself is exercised for every recipe by t_crafting.gd)
	var last_cost := 0
	for id in PACKS:
		var rc: Dictionary = Recipes.get_recipe(id)
		check(not rc.is_empty() and rc["kind"] == "gear" and rc["give"] == id and int(rc["count"]) == 1, "%s has a workbench recipe" % id)
		var total := 0   # every ingredient unit (rags, tape, scrap, planks)
		for k in rc.get("cost", {}):
			total += int(rc["cost"][k])
		check(total > last_cost, "%s costs more than the tier below (%d)" % [id, total])
		last_cost = total

	# ---- wearing (LegacyKit keeps the expedition pack; start from no pack)
	var local := _spawn("1", Vector3(0, 0.2, 0))
	var remote := _spawn("2", Vector3(6, 0.0, 0))
	await _frames(8)
	local.set_equipped("backpack", {})
	local.notice.connect(func(t: String) -> void: notices.append(t))
	var changed := [0]
	local.inventory_changed.connect(func() -> void: changed[0] += 1)
	check(local.backpack_id == "" and not local.grids.has("backpack"), "no backpack: no backpack grid")
	check(not bool(local.equip_backpack("backpack_small")["ok"]), "cannot wear a pack you are not carrying")
	check(not bool(local.equip_backpack("medkit")["ok"]), "cannot wear a non-backpack")
	check(local.backpack_id == "", "refused equips change nothing")

	# packed backpacks only fit inside another backpack, so start by wearing the small one (contract setter)
	local.set_equipped("backpack", {"id": "backpack_small"})
	check(local.backpack_id == "backpack_small" and InvGrid.grid_size(InvGrid.live(local), "backpack") == Vector2i(4, 4), "set_equipped wears the small pack: 4x4")
	local.add_item("backpack_medium", 1)
	check(local.count_item("backpack_medium") == 1, "a found backpack lands in the carried pack")
	var c0: int = changed[0]
	check(bool(local.equip_backpack("backpack_medium")["ok"]), "equip medium")
	check(local.backpack_id == "backpack_medium" and InvGrid.grid_size(InvGrid.live(local), "backpack") == Vector2i(5, 5), "medium gives a 5x5 grid")
	check(local.count_item("backpack_medium") == 0, "the worn pack leaves the grid")
	check(local.count_item("backpack_small") == 1, "swapping returns the old pack into the gear")
	check(changed[0] > c0, "inventory_changed fires")
	check(bool(local.use_item("backpack_small")), "use_item wears a backpack")
	check(local.backpack_id == "backpack_small" and local.count_item("backpack_medium") == 1, "swap back to the small one")

	# ---- take-off safety: with only pockets + rig left, a pack does not fit -> refused, nothing lost
	check(bool(local.equip_backpack("backpack_medium")["ok"]), "re-equip medium")
	var guard := 0
	while InvGrid.can_add(local, "scrap", 1) and guard < 3000:
		local.add_item("scrap", 1)
		guard += 1
	var scrap_before: int = local.count_item("scrap")
	var small_before: int = local.count_item("backpack_small")
	check(not InvGrid.can_add(local, "scrap", 1), "gear is full (%d scrap)" % scrap_before)
	notices.clear()
	var r: Dictionary = local.unequip_backpack()
	check(not bool(r["ok"]) and str(r["reason"]) != "", "take-off refused while it would not fit (%s)" % str(r["reason"]))
	check(local.backpack_id == "backpack_medium", "refused take-off keeps the pack")
	check(local.count_item("scrap") == scrap_before and local.count_item("backpack_small") == small_before, "refused take-off loses nothing")
	check(notices.size() > 0, "refusal shows a HUD notice")
	check(bool(InvGrid.layout(local)["ok"]), "layout still packs after the refusal")
	# a downgrading swap keeps what fits and drops the rest at your feet (never lost)
	var loot_n := get_nodes_in_group("loot_item").size()
	var swap: Dictionary = local.equip_backpack("backpack_small")
	await _frames(1)
	var dropped := get_nodes_in_group("loot_item").size() - loot_n
	check(bool(swap["ok"]) and local.backpack_id == "backpack_small", "downgrading swap works")
	check(dropped > 0 and local.count_item("scrap") < scrap_before, "what no longer fits is dropped on the ground (%d piles)" % dropped)
	local.remove_item("scrap", 9999)
	local.remove_item("backpack_medium", 9)

	# ---- visible on the player (local third person / remote peer)
	local.add_item("backpack_large", 1)
	check(bool(local.equip_backpack("backpack_large")["ok"]), "equip large for the visual checks")
	remote.backpack_id = "backpack_medium"   # the replicated var the remote peer receives
	await _frames(4)
	var rm: PlayerModel = remote._model
	check(rm != null and rm._pack_att != null and rm._pack_meshes.size() > 0, "remote peer draws the replicated backpack")
	if rm != null and rm._pack_att != null:
		check(rm._pack_att.get_parent() == rm._skel and rm._pack_att.bone_name == "torso", "pack is attached to the torso bone")
		var torso := rm._skel.global_transform * rm._skel.get_bone_global_pose(rm._skel.find_bone("torso"))
		var node := rm._pack_att.get_child(0) as Node3D
		var off: Vector3 = node.global_position - torso.origin
		check(off.dot(torso.basis * Vector3(0, 0, 1)) < 0.0, "pack sits behind the torso (%.2f)" % off.dot(torso.basis * Vector3(0, 0, 1)))
		check(off.length() < 0.9, "pack is on the body (%.2f m from the hip joint)" % off.length())
		var on := true
		for mi in rm._pack_meshes:
			on = on and mi.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON and rm._meshes.has(mi)
		check(on, "remote pack meshes are visible and tracked with the body")
	var lm: PlayerModel = local._model
	check(lm != null and lm._pack_att != null, "local player has its pack on the model")
	if lm != null and lm._pack_att != null:
		var hidden := true
		for mi in lm._pack_meshes:
			hidden = hidden and (mi.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY) == lm.local_view
		check(hidden, "first-person: the pack only casts a shadow (never blocks the camera)")
		lm.set_local_view(false)
		var shown := true
		for mi in lm._pack_meshes:
			shown = shown and mi.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
		check(shown, "third person: the local pack is drawn")
		# the large pack rides between the shoulders and up behind the head, not at the hips
		var bb := AABB()
		for k in lm._pack_meshes.size():
			var mb: AABB = lm._pack_meshes[k].global_transform * lm._pack_meshes[k].mesh.get_aabb()
			bb = mb if k == 0 else bb.merge(mb)
		var shoulder_y: float = (lm._skel.global_transform * lm._skel.get_bone_global_pose(lm._skel.find_bone("arm-left"))).origin.y
		var hips_y: float = (lm._skel.global_transform * lm._skel.get_bone_global_pose(lm._skel.find_bone("torso"))).origin.y
		check(bb.end.y > shoulder_y + 0.3 and bb.position.y > hips_y - 0.01, "large pack spans the back from above the hips (%.2f) to well above the shoulders (%.2f)" % [bb.position.y, bb.end.y])
	var hs: Array = []
	for id in PACKS:
		hs.append((ItemDB.get_item(id)["worn_size"] as Vector3).y)
	check(hs[0] < hs[1] and hs[1] < hs[2], "worn size grows with the tier %s" % str(hs))
	remote.backpack_id = "backpack_small"
	await _frames(3)
	check(rm._pack_id == "backpack_small" and rm._pack_att != null, "remote swaps to another tier")
	var old_att := rm._pack_att
	remote.backpack_id = ""
	await _frames(3)
	check(rm._pack_att == null and rm._pack_meshes.is_empty() and not is_instance_valid(old_att), "remote pack removed when taken off")

	# ---- inventory screen
	var ui: Control = InvUI.new()
	ui.standalone = true
	root.add_child(ui)
	ui.bind_player(local)
	root.size = Vector2i(1280, 720)   # headless root viewport is 64x64; the target resolution
	await _frames(2)
	ui.open()
	await _frames(3)
	ui.refresh()
	var vr := ui.get_viewport_rect()
	check(vr.encloses(ui._panel.get_global_rect()), "inventory panel with the 6x7 pack fits the viewport (%s in %s, cell %d)" % [ui._panel.get_global_rect(), vr.size, ui.cell])
	check(ui._slot_boxes.has("backpack") and ui.find_item("backpack_large", "slot:backpack") >= 0, "the worn pack shows in the BACKPACK slot")
	local.add_item("backpack_medium", 1)
	ui.refresh()
	var idx: int = ui.find_item("backpack_medium")
	check(idx >= 0 and str(ui.entries()[idx]["c"]) == "backpack", "a carried backpack is listed in the backpack grid")
	ui.use_slot(idx)
	check(local.backpack_id == "backpack_medium", "double-clicking a carried backpack wears it")
	check(ui._grids.has("backpack") and (ui._grids["backpack"] as Control).cols == 5, "the screen's backpack grid follows the 5x5 pack")
	ui.close(false)

	print("RESULT  failures=", fails)
	quit(1 if fails > 0 else 0)

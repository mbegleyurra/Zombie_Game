extends Node3D
## Dead Acres building system. Autoload name: "Building".
##
## Grid: CELL (2 m) squares in X/Z, vertical snap of YSTEP. A piece lives in a
## slot, keyed by Vector4i(cell_x, y_step, cell_z, slot):
##   slot 0 = floor (cell centre)
##   slot 1 = wall-type piece on the cell's min-Z edge (runs along X)
##   slot 2 = wall-type piece on the cell's min-X edge (runs along Z)
## Wall-type kinds: wall, door, window, barricade (one per slot).
##
## The server validates every request (kind, slot, occupancy, reach, materials)
## and broadcasts the result by RPC. Late joiners receive a full snapshot.
##
## Keys (read directly, no InputMap changes): B build mode, 1-9 / 0 / wheel select, R rotate,
## LMB place, X or RMB remove, F open/close the door you are looking at.
## Player/weapon code should not fire (or reload: R) while Building.build_mode is true.
##
## Hammer: building needs the Hammer (ItemDB.HAMMER) in hand. B without it takes a carried hammer out (else it says
## why and stays off); build mode switches off when the hammer leaves the hand; the host refuses placing / removing
## for a peer whose replicated Player.hand_tool is not the hammer (bare harnesses without a player node may build).
## Rotation: R turns the ghost (build_rot). Floors and cell-centre pieces (workbench, chest, assembler, core) turn in
## 90 degree steps, walls / windows / barricades flip to face the other way, doors cycle facing and hinge side, stairs
## turn their climb direction (which lives in the stair slot). A piece's rot rides along with it in _rpc_place and the
## late-join snapshot (pieces[id]["rot"]); its colliders are children of the rotated piece, so they turn with it.
## Removing a piece returns its FULL cost as real items to whoever took it down (overflow lands at their feet).

signal piece_placed(id: int, kind: String)
signal piece_removed(id: int)
signal mode_changed(on: bool)
signal selection_changed(kind: String)
signal stock_changed(stock: Dictionary)
signal build_rejected(reason: String)
signal prompt_changed(text: String)
signal crafted(recipe_id: String)

const CELL := 2.0
const WALL_H := 2.5
const YSTEP := 0.25
const REACH := 8.0
const USE_REACH := 4.0
const SLOT_FLOOR := 0
const SLOT_EDGE_X := 1
const SLOT_EDGE_Z := 2
const SLOT_BENCH := 3   ## workbench on the cell centre; shares the cell with a floor piece

const Recipes := preload("res://scripts/world/recipes.gd")
const ArmorSystem := preload("res://scripts/items/armor_system.gd")
const ItemDB := preload("res://scripts/world/item_db.gd")
const CraftingUI := preload("res://scripts/ui/crafting_ui.gd")
const Extras := preload("res://scripts/building/building_extras.gd")
const BaseSystem := preload("res://scripts/building/base_system.gd")
const WorldTools := preload("res://scripts/world/world_tools.gd")
const NEED_HAMMER := "You need a hammer in your hand to build"

const KINDS: Array[String] = ["wall", "floor", "door", "window", "barricade", "workbench", "stairs", "base_core", "chest", "assembler"]
const DEFS := {
	"wall": {"cost": {"planks": 4}, "hp": 200.0, "slot": "edge"},
	"floor": {"cost": {"planks": 3}, "hp": 150.0, "slot": "floor"},
	"door": {"cost": {"planks": 4, "scrap": 2}, "hp": 120.0, "slot": "edge"},
	"window": {"cost": {"planks": 3, "scrap": 1}, "hp": 150.0, "slot": "edge"},
	"barricade": {"cost": {"planks": 2, "scrap": 1}, "hp": 80.0, "slot": "edge"},
	"workbench": {"cost": {"planks": 8, "scrap": 6}, "hp": 250.0, "slot": "bench"},
	"stairs": Extras.DEFS["stairs"],
	"base_core": Extras.DEFS["base_core"],
	"chest": Extras.DEFS["chest"],
	"assembler": Extras.DEFS["assembler"],
}

const COL_WOOD := Color(0.55, 0.38, 0.2)
const COL_WOOD_DARK := Color(0.4, 0.27, 0.14)
const COL_WOOD_LIGHT := Color(0.64, 0.47, 0.27)
const COL_SCRAP := Color(0.45, 0.47, 0.5)

## id -> {kind, key, hp, open, node}
var pieces := {}
## slot key (Vector4i) -> piece id
var slots := {}
## Building materials ARE inventory items: the planks / scrap stacks in each player's grid are the only source.
## Server only: peer id -> {planks, scrap}, a MIRROR of that peer's inventory totals (host: read from its own player;
## clients: reported by _rpc_report_stock whenever their totals change). The host validates costs against it, then
## tells the owning peer to remove the real items (_rpc_spend) / add refunds (_rpc_grant); the client re-reports.
## Without a local player node (bare headless harnesses) the host keeps stock[1] as a plain ledger instead.
var stock := {}
## This peer's own planks / scrap = its inventory totals (HUD readout, ghost tint, crafting / chest UI).
## Holds every crafting material (Recipes.MATERIALS), not only planks / scrap.
var local_stock := {"planks": 0, "scrap": 0}
## Starting materials: none. Survivors start with only a pocket knife and pocket items (Player.give_start_loadout):
## planks and scrap would fill the 1x1 pockets, and building needs a hammer that has to be found first anyway.
## Materials come from loot, deconstruction and felling trees. (Also seeds the bare-harness ledger stock[1].)
var starting_stock := {"planks": 0, "scrap": 0}
## Optional external inventory. take_hook(peer, cost: Dictionary, commit: bool) -> bool
## checks (commit=false) or spends (commit=true). give_hook(peer, item, n) refunds.
var take_hook := Callable()
var give_hook := Callable()
var build_mode := false
var selected := 0
## Ghost orientation step (R). Meaning per kind: see piece_yaw / rot_steps.
var build_rot := 0
## Trees and hung tools (scripts/world/world_tools.gd), child "WorldTools".
var tools: Node = null
## Base layer (core, chests, assemblers): scripts/building/base_system.gd
var base: Node = null

var _net = null
var _next_id := 1
var _ghost: Node3D = null
var _ghost_kind := ""
var _ghost_key := Vector4i.ZERO
var _ghost_valid := false
var _tint_state := -1
const ModelUtil = preload("res://scripts/world/model_util.gd")
const SURV := "res://assets/kenney/survival/"

var _ghost_ok_mat: StandardMaterial3D
var _ghost_bad_mat: StandardMaterial3D
var _mats := {}
var _prompt := ""
var _craft_ui: Control = null
var _inv_player: Node = null     ## local player whose inventory_changed we listen to
var _reported := {}              ## client: last totals sent to the host


func _ready() -> void:
	_ghost_ok_mat = _make_ghost_mat(Color(0.2, 1.0, 0.3, 0.45))
	_ghost_bad_mat = _make_ghost_mat(Color(1.0, 0.2, 0.2, 0.45))
	_net = get_node_or_null("/root/Net")
	base = BaseSystem.new()
	base.name = "BaseSystem"
	add_child(base)
	tools = WorldTools.new()
	tools.name = "WorldTools"
	add_child(tools)
	if _net != null:
		_net.hosted.connect(_on_hosted)
		_net.player_connected.connect(_on_player_connected)
		_net.player_disconnected.connect(_on_player_left)
		_net.left.connect(clear_all)


# ---------------------------------------------------------------- public API

func current_kind() -> String:
	return KINDS[selected]


func set_build_mode(on: bool) -> void:
	if build_mode == on:
		return
	build_mode = on
	if not on:
		_hide_ghost()
	mode_changed.emit(on)


func select_kind(kind: String) -> void:
	var idx := KINDS.find(kind)
	if idx < 0 or idx == selected:
		return
	selected = idx
	selection_changed.emit(kind)


func cycle(dir: int) -> void:
	selected = posmod(selected + dir, KINDS.size())
	selection_changed.emit(KINDS[selected])


func key_position(key: Vector4i) -> Vector3:
	var y := key.y * YSTEP
	if Extras.is_stair_slot(key.w):
		return Vector3((key.x + 0.5) * CELL, y, (key.z + 0.5) * CELL)
	match key.w:
		SLOT_FLOOR, SLOT_BENCH:
			return Vector3((key.x + 0.5) * CELL, y, (key.z + 0.5) * CELL)
		SLOT_EDGE_X:
			return Vector3((key.x + 0.5) * CELL, y, key.z * CELL)
		_:
			return Vector3(key.x * CELL, y, (key.z + 0.5) * CELL)


func key_yaw(key: Vector4i) -> float:
	if Extras.is_stair_slot(key.w):
		return Extras.stair_yaw(key.w - Extras.SLOT_STAIR)
	return PI * 0.5 if key.w == SLOT_EDGE_Z else 0.0


## Orientations R cycles through for a kind: doors 4 (facing x hinge side), walls / windows / barricades 2 (facing),
## everything else 4 quarter turns (stairs: climb direction).
static func rot_steps(kind: String) -> int:
	if kind == "door":
		return 4
	if kind == "wall" or kind == "window" or kind == "barricade":
		return 2
	return 4


## Final yaw of a piece in slot `key` with orientation `rot`.
func piece_yaw(key: Vector4i, rot: int) -> float:
	var y := key_yaw(key)
	if Extras.is_stair_slot(key.w):
		return y   # the climb direction is the slot itself
	if key.w == SLOT_EDGE_X or key.w == SLOT_EDGE_Z:
		return y + PI * float(posmod(rot, 2))   # face the other way (door: hinge side is rot bit 1, see _make_piece)
	return y + PI * 0.5 * float(posmod(rot, 4))


## R: next orientation of the build ghost.
func rotate_ghost(step: int = 1) -> void:
	build_rot = posmod(build_rot + step, 4)


func request_place(kind: String, key: Vector4i, rot: int = -1) -> void:
	if not _in_game():
		return
	if rot < 0:
		rot = build_rot
	rot = 0 if Extras.is_stair_slot(key.w) else posmod(rot, rot_steps(kind))
	if _net.is_host():
		_server_place(1, kind, key, rot)
	else:
		_rpc_request_place.rpc_id(1, kind, key, rot)


func request_remove(id: int) -> void:
	if not _in_game():
		return
	if _net.is_host():
		_server_remove(1, id)
	else:
		_rpc_request_remove.rpc_id(1, id)


func request_toggle(id: int) -> void:
	if not _in_game():
		return
	if _net.is_host():
		_server_toggle(1, id)
	else:
		_rpc_request_toggle.rpc_id(1, id)


## Server only. Zombies call this to chew through barricades and walls.
func damage_piece(id: int, amount: float) -> void:
	if not _server() or not pieces.has(id):
		return
	pieces[id]["hp"] = float(pieces[id]["hp"]) - amount
	if pieces[id]["hp"] <= 0.0:
		_rpc_remove.rpc(id)


## Hands planks / scrap to a player as real inventory items: give("planks", 3) on any peer adds them to the local
## player's grid (what does not fit is dropped at its feet). Host form give(item, n, peer) / give(peer, item, n) routes
## to that peer (refunds, chest withdrawals). Only planks/scrap count.
func give(a, b, c = 0) -> void:
	var item: String
	var n: int
	var peer := 0
	if a is String:
		item = a
		n = int(b)
		peer = int(c)
	else:
		peer = int(a)
		item = String(b)
		n = int(c)
	if not _in_game() or n <= 0 or not _is_material(item):
		return
	if peer == 0 or peer == _net.local_id():
		if _server() and give_hook.is_valid():
			give_hook.call(1, item, n)
			return
		if _grant_local(item, n):
			return
		if not _server():
			return
		peer = 1
	if not _server():
		return
	if give_hook.is_valid():
		give_hook.call(peer, item, n)
		return
	var s: Dictionary = stock.get(peer, {"planks": 0, "scrap": 0})
	s[item] = int(s.get(item, 0)) + n
	stock[peer] = s
	if peer == 1:
		_push_stock(1)   # ledger mode (no local player)
	else:
		_rpc_grant.rpc_id(peer, item, n)


## Adds planks / scrap to the local player's inventory; what does not fit lands at its feet. False = no player.
func _grant_local(item: String, n: int) -> bool:
	var pl := _local_player()
	if pl == null:
		return false
	var fit := ItemDB.fit_count(pl, item, n)
	if fit > 0:
		pl.add_item(item, fit)
	var rest := n - fit
	while rest > 0 and pl.has_method("drop_to_ground"):
		var part := mini(rest, ItemDB.MATERIAL_STACK)
		pl.drop_to_ground(item, part)
		rest -= part
	if n - fit > 0 and pl.has_method("notice_msg"):
		pl.notice_msg("No room - %d %s dropped at your feet" % [n - fit, ItemDB.item_name(item)])
	_refresh_local_stock()
	return true


## Planks, scrap and every other crafting ingredient (Recipes.MATERIALS) move through stock / give / refunds.
static func _is_material(item: String) -> bool:
	return item == "planks" or item == "scrap" or Recipes.is_material(item)


## This peer's material totals: one entry per Recipes.MATERIALS id (planks / scrap always).
static func _stock_of(pl: Node) -> Dictionary:
	var s := {"planks": int(pl.count_item("planks")), "scrap": int(pl.count_item("scrap"))}
	Recipes.all()
	for m in Recipes.MATERIALS:
		s[m] = int(pl.count_item(m))
	return s


## Removes planks / scrap from the local player's inventory (host-approved spend). False = no player.
func _spend_local(cost: Dictionary) -> bool:
	var pl := _local_player()
	if pl == null:
		return false
	for item in cost:
		if int(cost[item]) > 0:
			pl.remove_item(String(item), int(cost[item]))
	_refresh_local_stock()
	return true


func _local_player() -> Node:
	if _net == null or not _net.active:
		return null
	var pl: Node = _net.get_local_player()
	if pl != null and pl.has_method("count_item") and pl.has_method("remove_item"):
		return pl
	return null


## This peer's planks / scrap from its inventory -> local_stock (+ stock[1] on the host, + a report to the host on
## a client). Called on every inventory change of the local player and once per physics frame as a safety net.
func _refresh_local_stock() -> void:
	var pl := _local_player()
	if pl == null:
		return
	if pl != _inv_player:
		_inv_player = pl
		if pl.has_signal("inventory_changed") and not pl.inventory_changed.is_connected(_refresh_local_stock):
			pl.inventory_changed.connect(_refresh_local_stock)
	var s := _stock_of(pl)
	if _server():
		stock[1] = s.duplicate()
	elif s != _reported:
		_reported = s.duplicate()
		_rpc_report_stock.rpc_id(1, s)
	if s != local_stock:
		_set_local_stock(s)


func clear_all() -> void:
	for id in pieces.keys():
		var n = pieces[id]["node"]
		if is_instance_valid(n):
			n.queue_free()
	pieces.clear()
	slots.clear()
	stock.clear()
	_reported = {}
	base.clear()
	_next_id = 1
	_set_local_stock({"planks": 0, "scrap": 0})
	if _ghost != null:
		_ghost.queue_free()
		_ghost = null
		_ghost_kind = ""
	build_mode = false
	if _craft_ui != null:
		_craft_ui.close(false)
	_set_prompt("")


# --------------------------------------------------------------------- input

func _input(event: InputEvent) -> void:
	if not _in_game() or _ui_open():
		return
	if event is InputEventKey:
		var ke := event as InputEventKey
		if not ke.pressed or ke.echo:
			return
		if ke.physical_keycode == KEY_B:
			if build_mode:
				set_build_mode(false)
			elif _local_hammer_ok(true):
				set_build_mode(true)
			else:
				build_rejected.emit(NEED_HAMMER)
		elif build_mode and ke.physical_keycode == KEY_R:
			rotate_ghost(1)
			get_viewport().set_input_as_handled()
		elif ke.physical_keycode == KEY_F:
			_try_toggle_door()
		elif ke.physical_keycode == KEY_E:
			_try_use_bench()
		elif ke.physical_keycode == KEY_T and not build_mode:
			open_crafting(near_bench_local())   # field crafting anywhere; the full bench list when one is in reach
		elif build_mode and ke.physical_keycode == KEY_X:
			_try_remove()
		elif build_mode:
			var idx: int = 9 if ke.physical_keycode == KEY_0 else ke.physical_keycode - KEY_1   # KEY_0 picks the 10th kind
			if idx >= 0 and idx < KINDS.size():
				select_kind(KINDS[idx])
	elif build_mode and event is InputEventMouseButton:
		var me := event as InputEventMouseButton
		if not me.pressed:
			return
		match me.button_index:
			MOUSE_BUTTON_LEFT:
				if _ghost_valid:
					request_place(KINDS[selected], _ghost_key, build_rot)
					_swing_hammer()
				else:
					build_rejected.emit(place_problem(KINDS[selected], _ghost_key))
				get_viewport().set_input_as_handled()
			MOUSE_BUTTON_RIGHT:
				_try_remove()
				get_viewport().set_input_as_handled()
			MOUSE_BUTTON_WHEEL_UP:
				cycle(-1)
			MOUSE_BUTTON_WHEEL_DOWN:
				cycle(1)


func _physics_process(_delta: float) -> void:
	_refresh_local_stock()
	if not _in_game():
		_hide_ghost()
		_set_prompt("")
		return
	if build_mode and not _local_hammer_ok(false):
		set_build_mode(false)   # the hammer left the hand (gun drawn, tool dropped / swapped)
		build_rejected.emit(NEED_HAMMER)
	var hit := _aim(REACH)
	_update_prompt(hit)
	if not build_mode or hit.is_empty():
		_hide_ghost()
		return
	var kind := KINDS[selected]
	_ghost_key = _compute_key(hit, kind)
	var grot := 0 if Extras.is_stair_slot(_ghost_key.w) else posmod(build_rot, rot_steps(kind))
	_ensure_ghost(kind, grot)
	_ghost.position = key_position(_ghost_key)
	_ghost.rotation.y = piece_yaw(_ghost_key, grot)
	_ghost.visible = true
	_ghost_valid = not slots.has(_ghost_key) and _local_can_afford(kind)
	var state := 1 if _ghost_valid else 0
	if state != _tint_state:
		_tint_state = state
		_tint(_ghost, _ghost_ok_mat if _ghost_valid else _ghost_bad_mat)


func _try_toggle_door() -> void:
	var id := _aimed_piece_id(USE_REACH)
	if id != 0 and pieces.has(id) and pieces[id]["kind"] == "door":
		request_toggle(id)


func _try_remove() -> void:
	var id := _aimed_piece_id(REACH)
	if id != 0:
		request_remove(id)
		_swing_hammer()


## The local player's hammer swings (look only) when a piece is placed or taken down.
func _swing_hammer() -> void:
	var pl := _local_player()
	var m = pl.get("melee") if pl != null else null
	if m != null and m.has_method("play_swing"):
		m.play_swing()


## True when the local player holds the hammer (or there is no player node: bare harnesses). auto_draw: a carried
## hammer is taken out first (B pressed with a gun or another tool in hand).
func _local_hammer_ok(auto_draw: bool) -> bool:
	var pl: Node = _net.get_local_player() if _net != null and _net.active else null
	if pl == null or not pl.has_method("draw_tool"):
		return true
	var m = pl.get("melee")
	if m != null and str(m.get("item_id")) == ItemDB.HAMMER:
		return true
	if auto_draw and pl.draw_tool(ItemDB.HAMMER):
		if pl.has_method("notice_msg"):
			pl.notice_msg("You take out your hammer")
		return true
	return false


## Host: may `peer` build / take pieces down? Its player must hold the hammer (replicated Player.hand_tool).
func peer_has_hammer(peer: int) -> bool:
	var pl = _net.players.get(peer) if _net != null else null
	if pl == null or not is_instance_valid(pl) or not ("hand_tool" in pl):
		return true   # no player node to check (headless harnesses, ledger mode)
	var m = pl.get("melee")
	if peer == _net.local_id() and m != null:
		return str(m.get("item_id")) == ItemDB.HAMMER
	return str(pl.get("hand_tool")) == ItemDB.HAMMER


func _try_use_bench() -> void:
	var id := _aimed_piece_id(USE_REACH)
	if id == 0 or not pieces.has(id):
		return
	if pieces[id]["kind"] == "workbench":
		open_crafting()
	else:
		base.use_piece(id)


## Opens the crafting overlay (scripts/ui/crafting_ui.gd), creating it on first use. bench = false: field crafting.
func open_crafting(bench: bool = true) -> void:
	if _craft_ui == null:
		var layer := CanvasLayer.new()
		layer.layer = 60
		add_child(layer)
		_craft_ui = CraftingUI.new()
		layer.add_child(_craft_ui)
	_refresh_local_stock()
	_craft_ui.open(bench)


## True when this peer's own stock (or the external take_hook) can pay `cost`.
func can_afford_cost(cost: Dictionary) -> bool:
	if take_hook.is_valid():
		return true
	for item in cost:
		if int(local_stock.get(item, 0)) < int(cost[item]):
			return false
	return true


## times = crafts in one go (the x5 / max buttons); the host does as many as the materials pay for.
func request_craft(recipe_id: String, times: int = 1) -> void:
	if not _in_game():
		return
	times = clampi(times, 1, MAX_BATCH)
	if _server():
		_server_craft(1, recipe_id, times)
	else:
		_rpc_request_craft.rpc_id(1, recipe_id, times)


## Most crafts one request may run (a stack of ammo, a pile of bandages).
const MAX_BATCH := 50


## Server only: materials are taken here, then the owning peer is told to add the result. Field recipes
## (bench = false) work anywhere; the rest need a workbench in reach.
func _server_craft(peer: int, recipe_id: String, times: int = 1) -> void:
	var r := Recipes.get_recipe(recipe_id)
	if r.is_empty():
		_reject(peer, "Unknown recipe")
		return
	if bool(r.get("bench", true)) and not _near_bench(peer):
		_reject(peer, "Need a workbench nearby")
		return
	var cost: Dictionary = r["cost"]
	var done := 0
	for _i in clampi(times, 1, MAX_BATCH):
		if not _take(peer, cost, false):
			break
		_take(peer, cost, true)
		done += 1
	if done == 0:
		_reject(peer, "Not enough materials")
		return
	if peer == 1:
		_deliver(recipe_id, done)
	else:
		_rpc_crafted.rpc_id(peer, recipe_id, done)


func _near_bench(peer: int) -> bool:
	for id in pieces:
		if pieces[id]["kind"] == "workbench" and not _too_far(peer, key_position(pieces[id]["key"]), USE_REACH + 3.0):
			return true
	return false


## Runs on the crafting peer: hands the result to its own player (inventory is peer-owned). What does not fit is
## dropped at its feet instead of being lost; the armour repair patches the worn pieces.
func _deliver(recipe_id: String, times: int = 1) -> void:
	var r := Recipes.get_recipe(recipe_id)
	var pl: Node = _net.get_local_player() if _net != null else null
	if not r.is_empty() and pl != null:
		if String(r["kind"]) == "repair":
			for _i in times:
				repair_worn_armor(pl)
		elif pl.has_method("add_item"):
			var give := String(r["give"])
			var each := int(r["count"])
			for _i in times:
				var ok := true
				if String(r["kind"]) == "weapon" or each == 1 or not pl.has_method("drop_to_ground"):
					ok = bool(pl.add_item(give, each))
				else:
					var fit := ItemDB.fit_count(pl, give, each)
					if fit > 0:
						pl.add_item(give, fit)
					if fit < each:
						pl.drop_to_ground(ItemDB.canonical(give), each - fit)
				if not ok and pl.has_method("drop_to_ground"):
					pl.drop_to_ground(Recipes.output_item(r), each)
					if pl.has_method("notice_msg"):
						pl.notice_msg("No room - %s dropped at your feet" % String(r["name"]))
	crafted.emit(recipe_id)


## Patches the helmet and body armour `pl` wears back to full durability; each repair takes Recipes.REPAIR_LOSS of
## the piece's original maximum off its maximum (never below REPAIR_FLOOR). Returns how many pieces were patched.
static func repair_worn_armor(pl: Node) -> int:
	var n := 0
	for slot in ["helmet", "armor"]:
		var st: Dictionary = ArmorSystem.get_equipped(pl, slot)
		if st.is_empty():
			continue
		var id := str(st.get("id", ""))
		var orig := ArmorSystem.max_durability(id)
		var mx := float(st.get("max_durability", orig))
		var dur := float(st.get("durability", mx))
		if dur >= mx - 0.01:
			continue
		var ns := st.duplicate()
		ns["max_durability"] = maxf(orig * Recipes.REPAIR_FLOOR, mx - orig * Recipes.REPAIR_LOSS)
		ns["durability"] = float(ns["max_durability"])
		ArmorSystem.set_equipped(pl, slot, ns)
		n += 1
	if pl.has_method("notice_msg"):
		pl.notice_msg("Armor patched (%d piece%s)" % [n, "" if n == 1 else "s"] if n > 0 else "Nothing to repair")
	return n


## True when a worn helmet or body armour has lost durability (the repair recipe is worth paying for).
static func armor_needs_repair(pl: Node) -> bool:
	for slot in ["helmet", "armor"]:
		var st: Dictionary = ArmorSystem.get_equipped(pl, slot)
		if st.is_empty():
			continue
		var mx := float(st.get("max_durability", ArmorSystem.max_durability(str(st.get("id", "")))))
		if float(st.get("durability", mx)) < mx - 0.01:
			return true
	return false


## True when this peer's player stands within reach of a workbench (the crafting screen shows bench recipes).
func near_bench_local() -> bool:
	return _near_bench(_net.local_id() if _net != null else 1)


# ------------------------------------------------------------------- aiming

func _in_game() -> bool:
	return _net != null and _net.active


## The pause menu / loot panel own the mouse; clicks must not place or remove pieces.
func _ui_open() -> bool:
	var hud := get_node_or_null("/root/Hud")
	return hud != null and hud.has_method("is_ui_open") and bool(hud.is_ui_open())


func _server() -> bool:
	return _net != null and _net.is_host()


func _aim(reach: float) -> Dictionary:
	var vp := get_viewport()
	if vp == null:
		return {}
	var cam := vp.get_camera_3d()
	if cam == null:
		return {}
	var center := vp.get_visible_rect().size * 0.5
	var from := cam.project_ray_origin(center)
	var to := from + cam.project_ray_normal(center) * reach
	var q := PhysicsRayQueryParameters3D.create(from, to)
	var lp: Node = _net.get_local_player() if _net != null else null
	if lp is CollisionObject3D:
		q.exclude = [(lp as CollisionObject3D).get_rid()]
	var hit := get_world_3d().direct_space_state.intersect_ray(q)
	if not hit.is_empty():
		hit["from"] = from
	return hit


func _aimed_piece_id(reach: float) -> int:
	var hit := _aim(reach)
	if hit.is_empty():
		return 0
	return _piece_id_of(hit["collider"])


func _piece_id_of(node: Node) -> int:
	var n: Node = node
	while n != null and n != self:
		if n.has_meta("piece_id"):
			return int(n.get_meta("piece_id"))
		n = n.get_parent()
	return 0


func _update_prompt(hit: Dictionary) -> void:
	var text := ""
	if not hit.is_empty() and Vector3(hit["from"]).distance_to(hit["position"]) <= USE_REACH:
		var id := _piece_id_of(hit["collider"])
		if id != 0 and pieces.has(id) and pieces[id]["kind"] == "door":
			text = "[F] Close door" if pieces[id]["open"] else "[F] Open door"
		elif id != 0 and pieces.has(id) and pieces[id]["kind"] == "workbench":
			text = "[E] Use workbench"
		elif id != 0 and pieces.has(id):
			text = base.prompt_for(String(pieces[id]["kind"]))
		_set_prompt(text)


func _set_prompt(text: String) -> void:
	if text != _prompt:
		_prompt = text
		prompt_changed.emit(text)


func _compute_key(hit: Dictionary, kind: String) -> Vector4i:
	var p: Vector3 = hit["position"]
	var nrm: Vector3 = hit["normal"]
	p.x += nrm.x * 0.1
	p.z += nrm.z * 0.1
	var yk := roundi(p.y / YSTEP)
	var other := _piece_id_of(hit["collider"])
	if other != 0 and nrm.y < 0.5 and pieces.has(other):
		yk = (pieces[other]["key"] as Vector4i).y
	var gx := floori(p.x / CELL)
	var gz := floori(p.z / CELL)
	if other != 0 and pieces.has(other) and pieces[other]["kind"] == "stairs" and (kind == "floor" or kind == "stairs"):
		var sk: Vector4i = pieces[other]["key"]
		return Extras.landing_key(sk) if kind == "floor" else Extras.chain_key(sk)
	if DEFS[kind]["slot"] == "stair":
		var sk := Extras.stair_key(gx, yk, gz, hit["from"], hit["position"])
		return Vector4i(sk.x, sk.y, sk.z, Extras.SLOT_STAIR + posmod(sk.w - Extras.SLOT_STAIR + build_rot, 4))   # R turns it
	if DEFS[kind]["slot"] == "bench":
		return Vector4i(gx, yk, gz, SLOT_BENCH)
	if DEFS[kind]["slot"] == "floor":
		return Vector4i(gx, yk, gz, SLOT_FLOOR)
	var fx := p.x / CELL - gx
	var fz := p.z / CELL - gz
	var d: Array[float] = [fz, 1.0 - fz, fx, 1.0 - fx]
	var best := 0
	for i in 4:
		if d[i] < d[best]:
			best = i
	match best:
		0:
			return Vector4i(gx, yk, gz, SLOT_EDGE_X)
		1:
			return Vector4i(gx, yk, gz + 1, SLOT_EDGE_X)
		2:
			return Vector4i(gx, yk, gz, SLOT_EDGE_Z)
		_:
			return Vector4i(gx + 1, yk, gz, SLOT_EDGE_Z)


## Why `kind` cannot go into slot `key` for this peer, in words ("Occupied", "Not enough materials - need 4 planks
## (have 2)", "You need a hammer in your hand to build", a placement rule); "Cannot place there" when nothing specific.
func place_problem(kind: String, key: Vector4i) -> String:
	if not _local_hammer_ok(false):
		return NEED_HAMMER
	if slots.has(key):
		return "Occupied"
	var why := Extras.validate(self, kind, key)
	if why != "":
		return why
	if not _local_can_afford(kind):
		return shortfall_text(DEFS[kind]["cost"], local_stock)
	return "Cannot place there"


## "Not enough materials - need 4 planks (have 2)" for the first material `have` lacks ("" when it covers `cost`).
static func shortfall_text(cost: Dictionary, have: Dictionary) -> String:
	for item in cost:
		var h := int(have.get(item, 0))
		if h < int(cost[item]):
			var nm := "planks" if String(item) == "planks" else ("scrap" if String(item) == "scrap" else ItemDB.item_name(String(item)))
			return "Not enough materials - need %d %s (have %d)" % [int(cost[item]), nm, h]
	return ""


func _local_can_afford(kind: String) -> bool:
	if take_hook.is_valid():
		return true
	var cost: Dictionary = DEFS[kind]["cost"]
	for item in cost:
		if int(local_stock.get(item, 0)) < int(cost[item]):
			return false
	return true


# ------------------------------------------------------------ server logic

func _reject(peer: int, reason: String) -> void:
	if peer == 1:
		build_rejected.emit(reason)
	else:
		_rpc_reject.rpc_id(peer, reason)


func _too_far(peer: int, pos: Vector3, reach: float) -> bool:
	var pl = _net.players.get(peer)
	if pl != null and is_instance_valid(pl) and pl is Node3D:
		return (pl as Node3D).global_position.distance_to(pos) > reach
	return false  # no player node to measure against (e.g. headless tests)


func _server_place(peer: int, kind: String, key: Vector4i, rot: int = 0) -> void:
	if not DEFS.has(kind):
		_reject(peer, "Unknown piece")
		return
	if not peer_has_hammer(peer):
		_reject(peer, NEED_HAMMER)
		return
	rot = 0 if Extras.is_stair_slot(key.w) else posmod(rot, rot_steps(kind))
	var slot_kind: String = DEFS[kind]["slot"]
	var bad_slot := false
	if slot_kind == "floor":
		bad_slot = key.w != SLOT_FLOOR
	elif slot_kind == "bench":
		bad_slot = key.w != SLOT_BENCH
	elif slot_kind == "stair":
		bad_slot = not Extras.is_stair_slot(key.w)
	else:
		bad_slot = key.w != SLOT_EDGE_X and key.w != SLOT_EDGE_Z
	if bad_slot:
		_reject(peer, "Bad slot")
		return
	if absi(key.x) > 4096 or absi(key.z) > 4096 or absi(key.y) > 4000:
		_reject(peer, "Out of bounds")
		return
	if slots.has(key):
		_reject(peer, "Occupied")
		return
	var why := Extras.validate(self, kind, key)
	if why != "":
		_reject(peer, why)
		return
	if _too_far(peer, key_position(key), REACH + 4.0):
		_reject(peer, "Too far")
		return
	var cost: Dictionary = DEFS[kind]["cost"]
	if not _take(peer, cost, false):
		var short := shortfall_text(cost, stock.get(peer, {})) if not take_hook.is_valid() else ""
		_reject(peer, short if short != "" else "Not enough materials")
		return
	_take(peer, cost, true)
	var id := _next_id
	_next_id += 1
	_rpc_place.rpc(id, kind, key, float(DEFS[kind]["hp"]), false, rot)


func _server_remove(peer: int, id: int) -> void:
	if not pieces.has(id):
		return
	if not peer_has_hammer(peer):
		_reject(peer, NEED_HAMMER)
		return
	var info: Dictionary = pieces[id]
	if _too_far(peer, key_position(info["key"]), REACH + 4.0):
		_reject(peer, "Too far")
		return
	var blocked: String = base.remove_blocked(id)
	if blocked != "":
		_reject(peer, blocked)
		return
	# Taking a piece down returns everything it cost (it used to be int(cost * 0.5): 2 of a wall's 4 planks, and 0 of a
	# single scrap, so small pieces returned nothing) as real items to whoever took it down.
	var cost: Dictionary = (DEFS[info["kind"]]["cost"] as Dictionary).duplicate()
	_refund(peer, cost, String(info["kind"]))
	_rpc_dismantle.rpc(id)


## Host: hands `cost` back to `peer` as real inventory items (overflow at their feet) with a toast naming it.
func _refund(peer: int, cost: Dictionary, kind: String) -> void:
	var local: bool = peer == 1 or (_net != null and peer == int(_net.local_id()))
	if local:
		if not give_hook.is_valid() and _local_player() != null:
			_grant_refund(cost, kind)
			return
		for item in cost:
			give(String(item), int(cost[item]), peer)   # hook / ledger mode
		return
	if give_hook.is_valid():
		for item in cost:
			give_hook.call(peer, String(item), int(cost[item]))
		return
	var s: Dictionary = stock.get(peer, {"planks": 0, "scrap": 0})
	for item in cost:
		s[item] = int(s.get(item, 0)) + int(cost[item])
	stock[peer] = s
	_rpc_refund.rpc_id(peer, cost, kind)


## This peer: puts a refund into the local player's inventory and says what came back.
func _grant_refund(cost: Dictionary, kind: String) -> void:
	var parts: Array[String] = []
	for item in cost:
		var n := mini(int(cost[item]), ItemDB.MATERIAL_STACK * 10)
		if _is_material(String(item)) and n > 0:
			_grant_local(String(item), n)
			parts.append("+%d %s" % [n, ItemDB.item_name(String(item))])
	_reported = {}
	_refresh_local_stock()
	var pl := _local_player()
	if pl != null and pl.has_method("notice_msg") and not parts.is_empty():
		pl.notice_msg("%s taken down: %s" % [kind.replace("_", " ").capitalize(), ", ".join(parts)])


## Host -> the peer that took a piece down: its full cost back into your inventory.
@rpc("authority", "call_remote", "reliable")
func _rpc_refund(cost: Dictionary, kind: String) -> void:
	_grant_refund(cost, kind)


func _server_toggle(peer: int, id: int) -> void:
	if not pieces.has(id) or pieces[id]["kind"] != "door":
		return
	if _too_far(peer, key_position(pieces[id]["key"]), USE_REACH + 3.0):
		return
	_rpc_door.rpc(id, not pieces[id]["open"])


## Checks (commit=false) or spends (commit=true) `cost` from the peer's INVENTORY planks / scrap. Host: its own
## player's grid directly. Remote peer: validated against the mirrored totals, then the peer is told to remove the
## real items (it re-reports its totals afterwards).
func _take(peer: int, cost: Dictionary, commit: bool) -> bool:
	if take_hook.is_valid():
		return take_hook.call(peer, cost, commit)
	if peer == 1:
		_refresh_local_stock()
	var s: Dictionary = stock.get(peer, {})
	for item in cost:
		if int(s.get(item, 0)) < int(cost[item]):
			return false
	if commit:
		for item in cost:
			s[item] = int(s.get(item, 0)) - int(cost[item])
		stock[peer] = s
		if peer == 1:
			if not _spend_local(cost):
				_push_stock(1)   # ledger mode (no local player)
		else:
			_rpc_spend.rpc_id(peer, cost)
	return true


## Ledger mode only (host without a player node): show stock[1] as this peer's materials.
func _push_stock(peer: int) -> void:
	if take_hook.is_valid() or give_hook.is_valid() or peer != 1 or _local_player() != null:
		return
	_set_local_stock(stock.get(1, {"planks": 0, "scrap": 0}))


func _set_local_stock(s: Dictionary) -> void:
	var ls := {"planks": int(s.get("planks", 0)), "scrap": int(s.get("scrap", 0))}
	for k in s:
		ls[str(k)] = int(s[k])
	local_stock = ls
	stock_changed.emit(local_stock)


func _on_hosted(_port: int) -> void:
	# The host's player gets starting_stock as inventory items (Player.give_start_loadout). Until a player node
	# exists (or in bare harnesses that never spawn one) stock[1] is a ledger seeded with the same amounts.
	stock[1] = starting_stock.duplicate()
	_push_stock(1)


func _on_player_connected(id: int) -> void:
	if not _server():
		return
	stock[id] = {"planks": 0, "scrap": 0}   # filled by the client's _rpc_report_stock (its inventory totals)
	_rpc_full_sync.rpc_id(id, snapshot())
	_rpc_request_report.rpc_id(id)


## Every piece as [id, kind, key, hp, open, rot] (what a late joiner receives in _rpc_full_sync).
func snapshot() -> Array:
	var out := []
	for pid in pieces:
		var info: Dictionary = pieces[pid]
		out.append([pid, info["kind"], info["key"], info["hp"], info["open"], int(info.get("rot", 0))])
	return out


func _on_player_left(id: int) -> void:
	stock.erase(id)


# ---------------------------------------------------------------------- RPCs

@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_place(kind: String, key: Vector4i, rot: int) -> void:
	if _server():
		_server_place(multiplayer.get_remote_sender_id(), kind, key, rot)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_remove(id: int) -> void:
	if _server():
		_server_remove(multiplayer.get_remote_sender_id(), id)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_toggle(id: int) -> void:
	if _server():
		_server_toggle(multiplayer.get_remote_sender_id(), id)


## Client -> host: my inventory's planks / scrap totals changed.
@rpc("any_peer", "call_remote", "reliable")
func _rpc_report_stock(totals: Dictionary) -> void:
	if not _server():
		return
	var s := {"planks": 0, "scrap": 0}
	for k in totals:
		if _is_material(str(k)):
			s[str(k)] = maxi(int(totals[k]), 0)
	stock[multiplayer.get_remote_sender_id()] = s


## Host -> joining client: send your totals (also re-sent on every change).
@rpc("authority", "call_remote", "reliable")
func _rpc_request_report() -> void:
	_reported = {}
	_refresh_local_stock()


## Host -> paying client: the host approved a build / craft / deposit; remove these items from your inventory.
@rpc("authority", "call_remote", "reliable")
func _rpc_spend(cost: Dictionary) -> void:
	_spend_local(cost)
	_reported = {}
	_refresh_local_stock()


## Host -> client: refund (removed piece) - add these planks / scrap to your inventory.
@rpc("authority", "call_remote", "reliable")
func _rpc_grant(item: String, n: int) -> void:
	if _is_material(item) and n > 0:
		_grant_local(item, mini(n, ItemDB.MATERIAL_STACK * 10))
		_reported = {}
		_refresh_local_stock()


@rpc("authority", "call_local", "reliable")
func _rpc_place(id: int, kind: String, key: Vector4i, hp: float, open: bool, rot: int) -> void:
	_add_piece(id, kind, key, hp, open, rot)
	if pieces.has(id) and is_instance_valid(pieces[id]["node"]):
		WorldTools.play_sfx(self, (pieces[id]["node"] as Node3D).global_position + Vector3.UP, WorldTools.SND_HAMMER, WorldTools.HAMMER_DB)


@rpc("authority", "call_local", "reliable")
func _rpc_remove(id: int) -> void:
	_drop_piece(id)


## A piece taken down with the hammer (not broken by zombies): the hammering sound, then it is gone.
@rpc("authority", "call_local", "reliable")
func _rpc_dismantle(id: int) -> void:
	if pieces.has(id) and is_instance_valid(pieces[id]["node"]):
		WorldTools.play_sfx(self, (pieces[id]["node"] as Node3D).global_position + Vector3.UP, WorldTools.SND_HAMMER, WorldTools.HAMMER_DB)
	_drop_piece(id)


@rpc("authority", "call_local", "reliable")
func _rpc_door(id: int, open: bool) -> void:
	if not pieces.has(id):
		return
	pieces[id]["open"] = open
	_apply_door(pieces[id]["node"], open, true)


@rpc("authority", "call_remote", "reliable")
func _rpc_full_sync(snapshot: Array) -> void:
	# The snapshot is authoritative: drop anything the host no longer has.
	var keep := {}
	for e in snapshot:
		keep[int(e[0])] = true
	for id in pieces.keys():
		if not keep.has(id):
			_drop_piece(id)
	for e in snapshot:
		_add_piece(int(e[0]), String(e[1]), e[2], float(e[3]), bool(e[4]), int(e[5]) if e.size() > 5 else 0)


@rpc("authority", "call_remote", "reliable")
func _rpc_reject(reason: String) -> void:
	build_rejected.emit(reason)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_craft(recipe_id: String, times: int) -> void:
	if _server():
		_server_craft(multiplayer.get_remote_sender_id(), recipe_id, times)


@rpc("authority", "call_remote", "reliable")
func _rpc_crafted(recipe_id: String, times: int) -> void:
	_deliver(recipe_id, times)


# --------------------------------------------------------------- piece nodes

func _add_piece(id: int, kind: String, key: Vector4i, hp: float, open: bool, rot: int = 0) -> void:
	if pieces.has(id) or not DEFS.has(kind):
		return
	var node := _make_piece(kind, false, rot)
	node.set_meta("piece_id", id)
	node.add_to_group("building")
	if kind == "workbench":
		node.add_to_group("workbench")
	if kind == "barricade" or kind == "wall" or kind == "door" or kind == "window":
		node.add_to_group("breakable_" + kind)
	add_child(node)
	node.position = key_position(key)
	node.rotation.y = piece_yaw(key, rot)
	pieces[id] = {"kind": kind, "key": key, "hp": hp, "open": open, "node": node, "rot": rot}
	slots[key] = id
	if open:
		_apply_door(node, true, false)
	piece_placed.emit(id, kind)


func _drop_piece(id: int) -> void:
	if not pieces.has(id):
		return
	var info: Dictionary = pieces[id]
	slots.erase(info["key"])
	if is_instance_valid(info["node"]):
		info["node"].queue_free()
	pieces.erase(id)
	piece_removed.emit(id)


func _apply_door(node: Node3D, open: bool, animate: bool) -> void:
	var hinge := node.get_node_or_null("Hinge") as Node3D
	if hinge == null:
		return
	var target := deg_to_rad(-100.0) * float(node.get_meta("hinge_sign", 1.0)) if open else 0.0
	if animate and is_inside_tree():
		create_tween().tween_property(hinge, "rotation:y", target, 0.25)
	else:
		hinge.rotation.y = target


func _make_piece(kind: String, ghost: bool, rot: int = 0) -> Node3D:
	var root: Node3D
	if ghost:
		root = Node3D.new()
	else:
		root = StaticBody3D.new()
	var half := WALL_H * 0.5
	match kind:
		"wall":
			_box(root, Vector3(CELL, WALL_H, 0.2), Vector3(0, half, 0), SURV + "structure-metal-wall.glb", ghost)
		"floor":
			_box(root, Vector3(CELL, 0.15, CELL), Vector3(0, -0.075, 0), SURV + "floor.glb", ghost)
		"window":
			_box(root, Vector3(CELL, 0.9, 0.2), Vector3(0, 0.45, 0), SURV + "structure-metal-wall.glb", ghost)
			_box(root, Vector3(CELL, 0.5, 0.2), Vector3(0, WALL_H - 0.25, 0), SURV + "structure-metal-wall.glb", ghost)
			_box(root, Vector3(0.3, 1.1, 0.2), Vector3(-0.85, 1.45, 0), SURV + "structure-metal-wall.glb", ghost)
			_box(root, Vector3(0.3, 1.1, 0.2), Vector3(0.85, 1.45, 0), SURV + "structure-metal-wall.glb", ghost)
		"door":
			_box(root, Vector3(0.4, WALL_H, 0.2), Vector3(-0.8, half, 0), SURV + "structure-metal-wall.glb", ghost)
			_box(root, Vector3(0.4, WALL_H, 0.2), Vector3(0.8, half, 0), SURV + "structure-metal-wall.glb", ghost)
			_box(root, Vector3(1.2, 0.5, 0.2), Vector3(0, WALL_H - 0.25, 0), SURV + "structure-metal-wall.glb", ghost)
			# rot bit 1: the hinge on the other jamb (the leaf mirrored, it swings the other way)
			var hs := -1.0 if posmod(rot, 4) >= 2 else 1.0
			root.set_meta("hinge_sign", hs)
			var hinge := Node3D.new()
			hinge.name = "Hinge"
			hinge.position = Vector3(-0.6 * hs, 0, 0)
			root.add_child(hinge)
			var leaf: Node3D
			if ghost:
				leaf = Node3D.new()
			else:
				leaf = StaticBody3D.new()
			leaf.name = "Leaf"
			hinge.add_child(leaf)
			_box(leaf, Vector3(1.2, 2.0, 0.1), Vector3(0.6 * hs, 1.0, 0), SURV + "metal-panel.glb", ghost)
		"barricade":
			_box(root, Vector3(1.9, 1.5, 0.15), Vector3(0, 0.85, 0), SURV + "fence-fortified.glb", ghost, false)
			if not ghost:
				var cs := CollisionShape3D.new()
				var bs := BoxShape3D.new()
				bs.size = Vector3(CELL - 0.1, 1.6, 0.3)
				cs.shape = bs
				cs.position = Vector3(0, 0.9, 0)
				root.add_child(cs)
		"workbench":
			_box(root, Vector3(1.5, 1.0, 0.8), Vector3(0, 0.5, 0), SURV + "workbench.glb", ghost, false)   # visual only
			_box(root, Vector3(1.5, 0.1, 0.8), Vector3(0, 0.9, 0), "", ghost)          # top slab collider
			for sx in [-0.65, 0.65]:
				for sz in [-0.3, 0.3]:
					_box(root, Vector3(0.12, 0.85, 0.12), Vector3(sx, 0.425, sz), "", ghost)  # leg colliders
		"stairs", "base_core", "chest", "assembler":
			Extras.build_piece(self, root, kind, ghost)
	return root


## One piece part: the downloaded `model` stretched to fill the box (visual; "" = none) plus, on a real piece, a box
## collider of the same size. The ghost keeps the models only and is tinted by _tint.
func _box(parent: Node3D, size: Vector3, pos: Vector3, model: String, ghost: bool, collide := true) -> void:
	if model != "":
		var m: Node3D = ModelUtil.fit_box(model, size)
		if m != null:
			m.position = pos
			parent.add_child(m)
	if not ghost and collide and parent is CollisionObject3D:
		var cs := CollisionShape3D.new()
		var bs := BoxShape3D.new()
		bs.size = size
		cs.shape = bs
		cs.position = pos
		parent.add_child(cs)


func _mat(color: Color) -> StandardMaterial3D:
	if not _mats.has(color):
		var m := StandardMaterial3D.new()
		m.albedo_color = color
		m.roughness = 1.0
		_mats[color] = m
	return _mats[color]


func _make_ghost_mat(color: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	return m


func _ensure_ghost(kind: String, rot: int = 0) -> void:
	var gk := kind + ("|mirror" if kind == "door" and posmod(rot, 4) >= 2 else "")
	if _ghost != null and _ghost_kind == gk:
		return
	if _ghost != null:
		_ghost.queue_free()
	_ghost = _make_piece(kind, true, rot)
	_ghost_kind = gk
	_tint_state = -1
	add_child(_ghost)


func _hide_ghost() -> void:
	_ghost_valid = false
	if _ghost != null:
		_ghost.visible = false


func _tint(node: Node, mat: Material) -> void:
	if node is MeshInstance3D:
		(node as MeshInstance3D).material_override = mat
	for c in node.get_children():
		_tint(c, mat)

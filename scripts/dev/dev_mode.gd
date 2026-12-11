extends Node
## Developer mode. Autoload "DevMode" (project.godot). Off by default; see docs/DEV_MODE.md.
##
## Availability (is_allowed):
##   * debug builds (editor runs, `godot --path .`, debug exports): always available, toggled with F3;
##   * exported RELEASE builds: only when the project setting dead_acres/dev_mode/allow_in_release is true.
## Auto-enable at startup: command-line flag `--dev` (before or after `--`) or the project setting
## dead_acres/dev_mode/auto_enable (both still require is_allowed()).
## Multiplayer: solo and host only. A client cannot enable it (and loses it on joining); every cheat runs on the
## host, which owns zombies / spawning / time / vehicles. Spawned cars are created on every connected peer by RPC
## (late joiners do not get them).
##
## Hotkeys while dev mode is on: ` panel, F5 god, F6 noclip, F7 infinite ammo, F8 overlay, F9 spawn zombie,
## F10 kill all zombies. F3 toggles dev mode itself.
##
## Public API (also used by the panel and tests/t_dev_mode.gd):
##   set_enabled(on) -> bool, toggle(), is_allowed(), can_use()
##   set_god(on), set_noclip(on), set_infinite_ammo(on), set_speed_mult(f), set_overlay(on), set_collision_debug(on)
##   give_all_weapons(), give_ammo(n), give_items(), give_every_item(), give_armor()
##   spawn_zombies(count, kind=-1) -> Array, kill_all_zombies(), set_zombie_spawning(on)
##   set_time(h), set_clock_paused(on), locations() -> Array, teleport_to_location(i), teleport_to_nearest_vehicle()
##   teleport(pos), spawn_car(kind="sedan") -> Node
## Player hooks (scripts/player/player.gd): dev_god, dev_noclip, dev_speed_mult.

signal changed   ## any flag or the enabled state changed (panel / HUD tag refresh)

const SETTING_ALLOW_RELEASE := "dead_acres/dev_mode/allow_in_release"
const SETTING_AUTO_ENABLE := "dead_acres/dev_mode/auto_enable"
const VEHICLE_SCRIPT := preload("res://scripts/vehicles/vehicle.gd")
const ItemDB := preload("res://scripts/world/item_db.gd")
const ArmorSystem := preload("res://scripts/items/armor_system.gd")
const DevPanel := preload("res://scripts/dev/dev_panel.gd")
const CollisionView := preload("res://scripts/dev/dev_collision_view.gd")

const KEY_TOGGLE := KEY_F3
const KEY_PANEL := KEY_QUOTELEFT
const KEY_GOD := KEY_F5
const KEY_NOCLIP := KEY_F6
const KEY_AMMO := KEY_F7
const KEY_OVERLAY := KEY_F8
const KEY_SPAWN := KEY_F9
const KEY_KILL := KEY_F10

const FLY_SPEED := 10.0
const FLY_FAST := 4.0   ## Shift multiplier while flying
const CAR_KINDS := DevPanel.CAR_KINDS

var enabled := false
var god := false
var noclip := false
var infinite_ammo := false
var overlay := false
var collision_debug := false
var speed_mult := 1.0
## Tests: a local fly direction (x right, y up, z back) used instead of the keyboard while not Vector3.INF.
var fly_override := Vector3.INF

var _panel: CanvasLayer
var _cview: Node3D
var _wired_weapons: Object = null
var _car_seq := 0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_panel = DevPanel.new()
	_panel.name = "DevPanel"
	add_child(_panel)
	_panel.setup(self)
	_cview = CollisionView.new()
	_cview.name = "CollisionView"
	add_child(_cview)
	if _auto_enable_requested() and is_allowed():
		print("[DevMode] auto-enabled (--dev / %s)" % SETTING_AUTO_ENABLE)
		enabled = true
		changed.emit()


static func _auto_enable_requested() -> bool:
	if bool(ProjectSettings.get_setting(SETTING_AUTO_ENABLE, false)):
		return true
	return "--dev" in OS.get_cmdline_args() or "--dev" in OS.get_cmdline_user_args()


## Debug builds always; release exports only with the project setting.
func is_allowed() -> bool:
	return OS.is_debug_build() or bool(ProjectSettings.get_setting(SETTING_ALLOW_RELEASE, false))


## Allowed, and this peer is solo/host (clients never get dev mode).
func can_use() -> bool:
	if not is_allowed():
		return false
	var mp := multiplayer
	return not mp.has_multiplayer_peer() or mp.multiplayer_peer is OfflineMultiplayerPeer or mp.is_server()


func set_enabled(on: bool) -> bool:
	if on and not can_use():
		_say("Dev mode is only available in solo / host games" if is_allowed() else "Dev mode is disabled in this build")
		return false
	if on == enabled:
		return true
	enabled = on
	if not on:
		_reset_cheats()
		_panel.set_open(false)
	_say("DEV MODE ON  (` panel, F3 off)" if on else "Dev mode off")
	changed.emit()
	return true


func toggle() -> bool:
	return set_enabled(not enabled)


func _reset_cheats() -> void:
	god = false
	noclip = false
	infinite_ammo = false
	overlay = false
	speed_mult = 1.0
	set_collision_debug(false)
	_apply_player_flags()


# ================================================================== frame loop

func _input(event: InputEvent) -> void:
	if enabled and _panel.is_open() and event.is_action_pressed("ui_cancel"):
		_panel.set_open(false)   # before the Hud sees Esc (it would open the pause menu)
		get_viewport().set_input_as_handled()
		return
	if not (event is InputEventKey) or not event.pressed or event.echo:
		return
	var k := (event as InputEventKey).physical_keycode
	if k == KEY_TOGGLE:
		toggle()
		get_viewport().set_input_as_handled()
		return
	if not enabled or not _in_game():
		return
	var handled := true
	match k:
		KEY_PANEL:
			_panel.set_open(not _panel.is_open())
		KEY_GOD:
			set_god(not god)
		KEY_NOCLIP:
			set_noclip(not noclip)
		KEY_AMMO:
			set_infinite_ammo(not infinite_ammo)
		KEY_OVERLAY:
			set_overlay(not overlay)
		KEY_SPAWN:
			spawn_zombies(1)
		KEY_KILL:
			kill_all_zombies()
		_:
			handled = false
	if handled:
		get_viewport().set_input_as_handled()


func _process(_delta: float) -> void:
	if enabled and not can_use():
		set_enabled(false)   # became a client (joined a game): drop dev mode
	if not enabled:
		return
	_apply_player_flags()
	var p = player()
	if p == null:
		return
	if god:
		p.health = p.max_health
		p.hunger = 100.0
		p.thirst = 100.0
	if infinite_ammo:
		_refill_ammo()


func _physics_process(delta: float) -> void:
	if not enabled or not noclip:
		return
	var p = player()
	if p == null or bool(p.is_dead) or p.vehicle != null:
		return
	_fly(p, delta)


func _apply_player_flags() -> void:
	var p = player()
	if p == null:
		return
	p.dev_god = enabled and god
	p.dev_noclip = enabled and noclip and p.vehicle == null
	p.dev_speed_mult = speed_mult if enabled else 1.0
	_wire_weapons(p)


func _in_game() -> bool:
	var net := get_node_or_null("/root/Net")
	return net != null and bool(net.active)


## The local player (Net's, else the first authority-owned node in group "players").
func player():
	var net := get_node_or_null("/root/Net")
	if net != null and bool(net.active):
		var lp: Node = net.get_local_player()
		if lp != null:
			return lp
	if not is_inside_tree():
		return null
	for n in get_tree().get_nodes_in_group("players"):
		if n.is_multiplayer_authority() and "dev_god" in n:
			return n
	return null


func world():
	var m := get_tree().get_first_node_in_group("main_world")
	return m.get("world") if m != null else null


func spawner():
	return get_tree().get_first_node_in_group("spawner")


func day_night():
	return get_tree().get_first_node_in_group("daynight")


func _say(text: String) -> void:
	print("[DevMode] ", text)
	if _panel != null:
		_panel.message(text)


# ================================================================== player cheats

func set_god(on: bool) -> void:
	god = on
	_apply_player_flags()
	_say("God mode " + ("ON" if on else "off"))
	changed.emit()


func set_noclip(on: bool) -> void:
	noclip = on
	var p = player()
	if p != null:
		p.velocity = Vector3.ZERO
	_apply_player_flags()
	_say("Noclip " + ("ON  (WASD, Space up, Ctrl down, Shift fast)" if on else "off"))
	changed.emit()


func set_speed_mult(f: float) -> void:
	speed_mult = clampf(f, 0.1, 20.0)
	_apply_player_flags()
	changed.emit()


func set_overlay(on: bool) -> void:
	overlay = on
	changed.emit()


func set_collision_debug(on: bool) -> void:
	collision_debug = on
	if _cview != null:
		_cview.set_active(on, self)
	changed.emit()


## Noclip flight: position is moved directly, so nothing collides. Camera-relative (look up + W climbs).
func _fly(p, delta: float) -> void:
	var input := Vector3.ZERO
	var fast := false
	if fly_override != Vector3.INF:
		input = fly_override
	elif Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var v := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
		input = Vector3(v.x, 0.0, v.y)
		if Input.is_action_pressed("jump"):
			input.y += 1.0
		if Input.is_key_pressed(KEY_CTRL):
			input.y -= 1.0
		fast = Input.is_action_pressed("sprint")
	p.velocity = Vector3.ZERO
	if input == Vector3.ZERO:
		return
	var cam: Node3D = p.camera
	var b: Basis = cam.global_basis if cam != null else p.global_basis
	var dir: Vector3 = b.x * input.x + b.z * input.z
	dir.y += input.y
	var spd := FLY_SPEED * speed_mult * (FLY_FAST if fast else 1.0)
	p.global_position += dir.normalized() * spd * delta


## Keeps every gun's magazine full and chambered (mag >= mag_size also makes start_reload refuse).
func _refill_ammo() -> void:
	var p = player()
	if p == null:
		return
	var w = p.weapons
	if w == null:
		return
	for s in w.slots:
		var wd: WeaponData = WeaponDB.get_weapon(str(s["id"]))
		if wd != null:
			s["mag"] = wd.mag_size
			s["chambered"] = not wd.revolver   # a revolver's six are all in the cylinder
	if int(w.state) == int(WeaponController.State.RELOADING):
		w.cancel_reload()


func _wire_weapons(p) -> void:
	var w = p.weapons
	if w == null or w == _wired_weapons:
		return
	_wired_weapons = w
	# refill right after a shot, before the HUD reads the magazine
	w.ammo_changed.connect(func() -> void:
		if enabled and infinite_ammo and is_instance_valid(p) and p == player():
			_refill_ammo())


func set_infinite_ammo(on: bool) -> void:
	infinite_ammo = on
	if on and enabled:
		_refill_ammo()
		var p = player()
		if p != null:
			p.weapons.ammo_changed.emit()
	_say("Infinite ammo + no reload " + ("ON" if on else "off"))
	changed.emit()


# ================================================================== items

## Large backpack first (more grid room), then every gun in WeaponDB. Guns bypass the grid check on purpose.
func give_all_weapons() -> int:
	var p = player()
	if p == null:
		return 0
	_ensure_backpack(p)
	var n := 0
	for id in WeaponDB.ids():
		if not p.weapons.has_weapon(str(id)):
			p.weapons.pickup_weapon(str(id), false)
			n += 1
	p.inventory_changed.emit()
	p.weapons.ammo_changed.emit()
	_say("Gave %d weapons" % n)
	return n


## n rounds of every ammo type ItemDB knows.
func give_ammo(n: int = 200) -> void:
	var p = player()
	if p == null:
		return
	_ensure_backpack(p)
	for id in ItemDB.all_ids():
		if str(ItemDB.get_item(id).get("type", "")) == "ammo":
			_force_give(p, str(id), n)
	_say("Gave %d rounds of every ammo type" % n)


## Survival kit: medkits, food, water, building materials and the hammer / axe.
func give_items() -> void:
	var p = player()
	if p == null:
		return
	_ensure_backpack(p)
	for pair in [["medkit", 5], ["food", 5], ["water", 5], ["planks", 50], ["scrap", 50]]:
		_force_give(p, str(pair[0]), int(pair[1]))
	for tool in [ItemDB.HAMMER, ItemDB.AXE]:   # building needs the hammer in hand; the axe chops trees
		if not (p.has_method("carries_tool") and bool(p.carries_tool(tool))):
			_force_give(p, tool, 1)
	_say("Gave medkits, food, water, planks, scrap, hammer, axe")


## One of every non-weapon ItemDB item (backpacks included).
func give_every_item() -> void:
	var p = player()
	if p == null:
		return
	_ensure_backpack(p)
	for id in ItemDB.all_ids():
		var t := str(ItemDB.get_item(id).get("type", ""))
		if t != "weapon":
			_force_give(p, str(id), 1)
	_say("Gave one of every item")


## Armour: wears the best helmet and body armour at full durability and puts one of every other armour piece in the
## inventory (scripts/items/armor_system.gd; equipment via get_equipped/set_equipped or the fallback meta).
func give_armor() -> void:
	var p = player()
	if p == null:
		return
	_ensure_backpack(p)
	ArmorSystem.wear(p, "helmet_scrap")
	ArmorSystem.wear(p, "armor_scrap_plate")
	for id in ArmorSystem.all_armor_ids():
		if id != "helmet_scrap" and id != "armor_scrap_plate":
			_force_give(p, str(id), 1)
	_say("Wearing scrap helmet + plate carrier; other armour in the inventory")


func _ensure_backpack(p) -> void:
	if str(p.backpack_id) == "backpack_large":
		return
	if p.has_method("set_equipped"):   # Tarkov-style gear: wear it straight on (the old pack's contents re-pack)
		p.set_equipped("backpack", {"id": "backpack_large"})
		return
	p.inventory["backpack_large"] = int(p.inventory.get("backpack_large", 0)) + 1
	if not bool(p.equip_backpack("backpack_large")["ok"]):
		p.inventory.erase("backpack_large")


## ItemDB.give_to (planks / scrap become building materials as inventory items); when the grid is full the inventory is written directly.
func _force_give(p, id: String, n: int) -> void:
	if ItemDB.give_to(p, id, n):
		return
	var key: String = ItemDB.reserve_key(id)
	if key == "":
		key = p.normalize_id(id)
	p.inventory[key] = int(p.inventory.get(key, 0)) + n
	p.inventory_changed.emit()
	p.weapons.ammo_changed.emit()


# ================================================================== zombies

## Spawns `count` zombies 7 m in front of the player (spread sideways). Host only (spawner API).
func spawn_zombies(count: int = 1, kind: int = -1) -> Array:
	var out: Array = []
	var sp = spawner()
	var p = player()
	if sp == null or p == null:
		_say("No zombie spawner in this scene")
		return out
	var fwd: Vector3 = -p.global_basis.z
	fwd.y = 0.0
	fwd = fwd.normalized()
	var right := fwd.cross(Vector3.UP)
	for i in count:
		var side := (float(i) - float(count - 1) * 0.5) * 1.6
		var pos: Vector3 = _ground(p.global_position + fwd * 7.0 + right * side, p) + Vector3.UP * 0.3
		var z = sp.spawn_zombie_at(pos, false, sp.pick_kind() if kind < 0 else kind)
		if z != null:
			out.append(z)
	_say("Spawned %d zombie(s)" % out.size())
	return out


func kill_all_zombies() -> int:
	var sp = spawner()
	if sp == null:
		return 0
	var n: int = sp.alive_count()
	sp.kill_all()
	_say("Killed %d zombie(s)" % n)
	return n


func set_zombie_spawning(on: bool) -> void:
	var sp = spawner()
	if sp != null:
		sp.enabled = on
	_say("Zombie spawning " + ("ON" if on else "OFF"))
	changed.emit()


func zombie_spawning() -> bool:
	var sp = spawner()
	return sp != null and bool(sp.enabled)


func zombie_count() -> int:
	var sp = spawner()
	return int(sp.alive_count()) if sp != null else 0


# ================================================================== time

func set_time(hours: float) -> void:
	var dn = day_night()
	if dn != null:
		dn.set_time(hours)
		_say("Time set to %s" % dn.get_time_string())
	changed.emit()


func set_clock_paused(on: bool) -> void:
	var dn = day_night()
	if dn != null:
		dn.paused = on
	_say("Clock " + ("paused" if on else "running"))
	changed.emit()


func clock_paused() -> bool:
	var dn = day_night()
	return dn != null and bool(dn.paused)


# ================================================================== teleport / vehicles

## [{name, type, pos}] from the baked Markers/Locations (world_builder.gd).
func locations() -> Array:
	var w = world()
	if w == null:
		return []
	var out: Array = []
	for l in w.locations:
		var nm := str(l.get("name", ""))
		if nm == "":
			nm = "%s %d" % [str(l.get("type", "?")).replace("_", " "), int(l.get("id", 0))]
		out.append({"name": nm, "type": str(l.get("type", "")), "pos": l["pos"]})
	return out


func teleport_to_location(i: int) -> bool:
	var ls := locations()
	if i < 0 or i >= ls.size():
		return false
	var p = player()
	if p == null:
		return false
	teleport(_free_spot(ls[i]["pos"] as Vector3, p))
	_say("Teleported to " + str(ls[i]["name"]))
	return true


func teleport(pos: Vector3) -> void:
	var p = player()
	if p == null:
		return
	if p.vehicle != null:
		p.vehicle.call("interact", p)   # leave the car first
	p.velocity = Vector3.ZERO
	p.global_position = pos


func nearest_vehicle() -> Node3D:
	var p = player()
	if p == null:
		return null
	var best: Node3D = null
	var bd := INF
	for v in get_tree().get_nodes_in_group("vehicles"):
		if v is Node3D and v != p.vehicle:
			var d: float = (v as Node3D).global_position.distance_to(p.global_position)
			if d < bd:
				bd = d
				best = v
	return best


func teleport_to_nearest_vehicle() -> Node3D:
	var v := nearest_vehicle()
	if v == null:
		_say("No vehicles in the world")
		return null
	var pos: Vector3 = v.call("_exit_pos") if v.has_method("_exit_pos") else v.global_position + Vector3.UP * 3.0
	teleport(pos)
	_say("Teleported to %s" % str(v.get("kind")))
	return v


## A drivable car 7 m in front of the player, facing the way the player looks. Built exactly like the baked cars
## (vehicle.gd on a VehicleBody3D, same physics settings; vehicle.gd joins group "vehicles" itself) under the same
## parent (World/Vehicles), and created on every connected peer with the same name so its sync path matches.
func spawn_car(kind: String = "sedan") -> Node:
	var p = player()
	if p == null:
		return null
	var parent = _car_parent()
	if parent == null:
		return null
	var fwd: Vector3 = -p.global_basis.z
	fwd.y = 0.0
	fwd = fwd.normalized()
	var pos := _ground(p.global_position + fwd * 7.0, p) + Vector3.UP * 0.4
	var xf := Transform3D(Basis(Vector3.UP, p.global_rotation.y), pos)
	_car_seq += 1
	var nm := "DevCar_%d" % _car_seq
	if _online():
		_rpc_spawn_car.rpc(get_path_to(parent), nm, kind, xf)
	else:
		_spawn_car_local(get_path_to(parent), nm, kind, xf)
	var car = parent.get_node_or_null(nm)
	_say("Spawned %s" % kind)
	return car


@rpc("authority", "call_local", "reliable")
func _rpc_spawn_car(parent_path: NodePath, nm: String, kind: String, xf: Transform3D) -> void:
	_spawn_car_local(parent_path, nm, kind, xf)


func _spawn_car_local(parent_path: NodePath, nm: String, kind: String, xf: Transform3D) -> void:
	var parent := get_node_or_null(parent_path)
	if parent == null or parent.has_node(NodePath(nm)):
		return
	var car := VehicleBody3D.new()
	car.name = nm
	# same exported values as the baked Car_N nodes in scenes/world/baked/vehicles.tscn
	car.center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	car.center_of_mass = Vector3(0.0, 0.25, 0.0)
	car.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	car.linear_damp = 0.05
	car.angular_damp = 0.6
	car.brake = 25.0
	car.set_script(VEHICLE_SCRIPT)
	car.set("kind", kind)
	car.add_to_group("vehicles")
	car.transform = xf
	parent.add_child(car)


func _car_parent():
	for v in get_tree().get_nodes_in_group("vehicles"):
		if v.get_parent() != null:
			return v.get_parent()
	return world()


func _online() -> bool:
	var peer := multiplayer.multiplayer_peer
	return peer != null and not (peer is OfflineMultiplayerPeer) \
		and peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED and multiplayer.get_peers().size() > 0


# ================================================================== helpers

## Ground (world layer) below/above a point, ignoring the player.
func _ground(at: Vector3, p) -> Vector3:
	var space: PhysicsDirectSpaceState3D = p.get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(at + Vector3.UP * 30.0, at + Vector3.DOWN * 60.0, 1, [p.get_rid()])
	var hit := space.intersect_ray(q)
	if not hit.is_empty():
		return hit["position"]
	var w = world()
	if w != null and w.has_method("get_height"):
		return Vector3(at.x, float(w.get_height(at.x, at.z)), at.z)
	return at


## Terrain height at the marker, then a ring search for a spot where the player's capsule is free.
func _free_spot(target: Vector3, p) -> Vector3:
	var w = world()
	var space: PhysicsDirectSpaceState3D = p.get_world_3d().direct_space_state
	var shape := CapsuleShape3D.new()
	shape.radius = 0.4
	shape.height = 1.8
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = shape
	q.collision_mask = 1
	q.exclude = [p.get_rid()]
	var offsets: Array = [Vector2.ZERO]
	for r in [5.0, 10.0, 16.0, 24.0]:
		for i in 8:
			offsets.append(Vector2.from_angle(TAU * i / 8.0) * r)
	for o in offsets:
		var x: float = target.x + o.x
		var z: float = target.z + o.y
		var y: float = float(w.get_height(x, z)) if w != null else target.y
		var pos := Vector3(x, y + 0.15, z)
		q.transform = Transform3D(Basis.IDENTITY, pos + Vector3.UP * 0.95)
		if space.intersect_shape(q, 1).is_empty():
			return pos
	return Vector3(target.x, (float(w.get_height(target.x, target.z)) if w != null else target.y) + 0.3, target.z)


func panel_open() -> bool:
	return _panel != null and _panel.is_open()


func open_panel(on: bool) -> void:
	if enabled and _panel != null:
		_panel.set_open(on)

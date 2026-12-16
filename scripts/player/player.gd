class_name Player
extends CharacterBody3D
## First-person survival controller. The node NAME is the owning peer id
## ("1" for the host, offline play can use any name). Only the node with
## multiplayer authority reads input, owns inventory/stats and enables its camera.
##
## Public API (used by world / net / building / zombies):
##   add_item(id, n) / remove_item(id, n) -> removed / count_item(id) / has_item(id, n)
##   use_item(id) -> bool            (medkit, food, water)
##   give_weapon(id) -> slot         ("pistol","smg","m4","shotgun": the four Kuptchi pack guns)
##   request_damage(amount, headshot, attacker_peer)   (routes to the owning peer)
##   emit_noise(pos, radius)         (zombies hear it; routed to the server)
##   respawn(pos) / net_respawn(pos) (rpc, call from server)
##   is_head_hit(world_pos), speed_ratio(), apply_look_delta(yaw_deg, pitch_deg)
##   get_hud_state() -> Dictionary
## Gear (Tarkov-style, rules in scripts/player/inventory_grid.gd; screen in scripts/ui/inventory_ui.gd):
##   get_equipped(slot) -> Dictionary  item state in an equipment slot ({} when empty; has "id", may carry "durability")
##   set_equipped(slot, state)         raw setter (owning peer); emits equipment_changed(slot); replicated via equip_net
##   move_gear(src, dst) -> {ok, reason}, equip_backpack(id), hotbar_select(1..7), use_med_slot(0..2)
##   Slots: helmet, armor, rig, backpack, primary, sling, holster, melee. Containers: pockets (4 x 1x1), rig, backpack.
##   Hotbar: 1 primary, 2 sling, 3 holster, 4 melee, 5-7 quick slots (items in rig / pockets); 8 9 0 medical slots.
## Replication: this scene adds its own MultiplayerSynchronizer ("PlayerSync")
## for position, yaw, pitch, crouch, health, death, equipped weapon and worn gear (equip_net).

signal died(peer_id: int)
signal respawned
signal inventory_changed
signal stats_changed
signal damaged(amount: float)
signal item_used(id: String)
signal inventory_full(item_id: String)   ## a pickup / add was refused because it does not fit the grid
signal notice(text: String)              ## short HUD message (also shown as a toast for the local player)
signal equipment_changed(slot: String)   ## an equipment slot changed (on the owner and, through equip_net, on every peer)
signal hotbar_changed

const WALK_SPEED := 4.2
const SPRINT_SPEED := 7.2
const CROUCH_SPEED := 2.0
const JUMP_VELOCITY := 5.2
const GRAVITY := 17.0
const STAND_HEIGHT := 1.8
const CROUCH_HEIGHT := 1.1
const EYE_STAND := 1.62
const EYE_CROUCH := 1.0
const BASE_FOV := 75.0
const TP_DISTANCE := 2.6      ## third-person boom length (m); the spring arm shortens it on collision
const TP_SHOULDER := 0.95     ## camera sits this far to the right of the head: over the right shoulder, so the body
                              ## stands left of the crosshair and the area under it (and the tracer) stays clear
const TP_HEIGHT := 0.55       ## and this far above it: looks over the (big) head and shoulder down onto the gun
const TP_MARGIN := 0.12
const LEAN_OFFSET := 0.35     ## head slides this far sideways (m) at full lean
const LEAN_ROLL_DEG := 14.0   ## and rolls this much
const LEAN_SPEED := 10.0      ## lerp rate toward the target lean
const LEAN_PROBE_RADIUS := 0.2   ## sphere swept from the head toward the lean side; the camera never enters a wall
const HUNGER_RATE := 0.045   ## per second (about 37 minutes from full to empty)
const THIRST_RATE := 0.07

## Loot/ItemDB ids and weapon_db ids differ ("ammo_9mm" vs "9mm", "weapon_m4" vs "m4").
## Every inventory call funnels through normalize_id so both forms work.
const InventoryGrid := preload("res://scripts/player/inventory_grid.gd")
const GunAudio := preload("res://scripts/weapons/gun_audio.gd")
const ItemDB := preload("res://scripts/world/item_db.gd")
const Melee := preload("res://scripts/weapons/melee.gd")
const START_RIG := "rig_chest"
const START_MELEE := "pocket_knife"   ## the only weapon a new survivor carries
const START_POCKETS := ["food", "bandage"]
const Characters := preload("res://scripts/player/characters.gd")   ## 1x1 items: the pockets take nothing bigger (a water bottle is 1x2)
const HOTBAR_GUN_SLOTS := ["primary", "sling", "holster", "melee"]   ## keys 1-4
const QUICK_KEYS := 3   ## keys 5-7
const MED_KEYS := [KEY_8, KEY_9, KEY_0]
const ArmorSystem := preload("res://scripts/items/armor_system.gd")
const ID_ALIASES := {
	"ammo_9mm": "9mm", "ammo_556": "556", "ammo_12ga": "12ga",
	"5.56": "556", "ammo_5.56": "556",
	"rifle": "m4", "m4a1": "m4", "carbine": "m4", "uzi": "smg", "micro_uzi": "smg", "m1911": "pistol",
	"remington": "shotgun", "remington_870": "shotgun",
	"ammo_357": "357", "ammo_762": "762", "ammo_308": "308", ".357": "357", "7.62": "762", ".308": "308",
	"glock17": "glock", "glock_17": "glock", "s&w_686": "revolver", "ak47": "akm", "remington_700": "rem700",
	"double_barrel": "sawedoff",
}

@export var start_with_loadout: bool = true
## Playable character ("hillbilly" / "city" / "suburbs", scripts/player/characters.gd): set by the owning peer from
## Net.local_character() before the start kit, replicated. Decides the kit and the home spawn (respawns go there too).
var character := ""
@export var mouse_sensitivity: float = 0.0022
@export var max_health: float = 100.0

var peer_id: int = 1
var health: float = 100.0
var stamina: float = 100.0   ## legacy: stamina is removed, so this stays full. Kept for get_hud_state/tests/netcode compatibility.
var hunger: float = 100.0
var thirst: float = 100.0
var is_dead: bool = false
var is_sprinting: bool = false
var crouching: bool = false
var look_pitch: float = 0.0
var lean: float = 0.0   ## -1 full left .. +1 full right (eased, wall-limited). Replicated; remote bodies tilt with it
var _lean_input: float = 0.0
var _lean_forced: bool = false   ## set_lean_input() overrides the keys (tests / automation)
var equipped_id: String = ""
var base_fov: float = BASE_FOV
var inventory: Dictionary = {}
var backpack_id: String = ""   ## worn backpack (ItemDB id, "" = none). Mirrors equipment["backpack"]; replicated (PlayerModel draws it)
## Tarkov-style gear (scripts/player/inventory_grid.gd): equipment {slot: state}, container grids {container: [entry]},
## units of `inventory` that fit nowhere (shown as UNSORTED).
var equipment: Dictionary = {}
var grids: Dictionary = {}
var gear_overflow: Dictionary = {}
## Worn gear as JSON ({slot: {id, durability, max_durability}}), written by the owner, replicated to every peer.
var equip_net: String = ""
var _equip_net_seen: String = ""
var quick_slots: Array = ["food", "water", ""]   ## keys 5-7: item keys bound like Tarkov quick slots (used from rig / pockets)
var med_slots: Array = ["medkit", "bandage", ""] ## keys 8, 9, 0: medical items
var melee: Node3D = null
## Item id of the hand tool / melee weapon in hand ("" = none): melee.item_id on the owner, replicated so the host can
## check the hammer (building) and the axe (chopping) and remote peers draw it in the body's hands.
var hand_tool: String = ""
var _shown_tool: String = "?"
var _gear_timer: float = 0.0
var armor_look: String = "|"   ## worn "helmet_id|armor_id" (ArmorSystem.look_of), replicated so remote peers draw it
var _toast: Label
var _toast_panel: PanelContainer   ## dark backing of the toast (centred row under the interact prompt)
var _toast_gen: int = 0

var third_person: bool = false   ## local view only (not replicated); toggled with the toggle_camera action (V)
var _tp_arm: SpringArm3D
var _tp_camera: Camera3D
var _step_timer: float = 0.0
var _interact_timer: float = 0.0
var _hurt_flash: float = 0.0
var _anim_t: float = 0.0
var _last_pos: Vector3 = Vector3.ZERO
var _remote_speed: float = 0.0
var _shown_gun_id: String = "?"
var relay: DamageRelay
var vehicle: Node = null   ## set by scripts/vehicles/vehicle.gd while seated: this body then stops walking
## Developer mode hooks, set every frame by the DevMode autoload (scripts/dev/dev_mode.gd); defaults = normal play.
var dev_god: bool = false        ## _hurt ignores all damage
var dev_noclip: bool = false     ## normal movement is skipped; DevMode flies the body (no collision)
var dev_speed_mult: float = 1.0  ## walk/sprint/crouch speed multiplier

@onready var head: Node3D = $Head
@onready var camera: Camera3D = $Head/Camera3D
@onready var weapons: WeaponController = $Head/Camera3D/Weapons
@onready var body_shape: CollisionShape3D = $Collision

var _avatar: Node3D
var _avatar_gun: Node3D
var _model: PlayerModel   ## Kenney body (null when the asset is missing: the box avatar is used)
var _legs: Array[Node3D] = []
var _arms: Array[Node3D] = []
var _hud: CanvasLayer
var _lbl_prompt: Label
var _prompt_panel: PanelContainer
var _lbl_dead: Label
var _crosshair: Control   ## dynamic spread crosshair (scripts/ui/crosshair.gd)
var _hurt_rect: ColorRect
var _hovered: Object = null


# ================================================================== setup

## Registers every input action in code so project.godot needs no edits.
static func register_inputs() -> void:
	_key("move_forward", [KEY_W, KEY_UP])
	_key("move_back", [KEY_S, KEY_DOWN])
	_key("move_left", [KEY_A, KEY_LEFT])
	_key("move_right", [KEY_D, KEY_RIGHT])
	_key("sprint", [KEY_SHIFT])
	_key("crouch", [KEY_CTRL, KEY_C])
	_key("jump", [KEY_SPACE])
	_key("reload", [KEY_R])
	_key("interact", [KEY_E])
	_key("use_medkit", [KEY_H])
	_key("use_food", [KEY_J])
	_key("use_water", [KEY_K])
	_key("toggle_camera", [KEY_V])
	_key("lean_left", [KEY_Q])
	_key("lean_right", [KEY_G])   # E is interact, so lean right is G
	_mouse("fire", MOUSE_BUTTON_LEFT)
	_mouse("aim", MOUSE_BUTTON_RIGHT)
	for i in range(WeaponController.MAX_SLOT_KEYS):   # 1..7: hotbar (primary, sling, holster, melee, 3 quick slots)
		_key("slot_%d" % (i + 1), [KEY_1 + i])
	for i in MED_KEYS.size():   # 8, 9, 0: medical quick slots
		_key("med_%d" % (i + 1), [MED_KEYS[i]])


static func _key(action: String, keys: Array) -> void:
	if InputMap.has_action(action):
		return
	InputMap.add_action(action, 0.2)
	for k in keys:
		var ev := InputEventKey.new()
		ev.physical_keycode = k as Key
		InputMap.action_add_event(action, ev)


static func _mouse(action: String, button: MouseButton) -> void:
	if InputMap.has_action(action):
		return
	InputMap.add_action(action, 0.2)
	var ev := InputEventMouseButton.new()
	ev.button_index = button
	InputMap.action_add_event(action, ev)


func _enter_tree() -> void:
	var n := str(name)
	peer_id = n.to_int() if n.is_valid_int() else 1
	set_multiplayer_authority(peer_id)


func _ready() -> void:
	register_inputs()
	add_to_group("players")
	collision_layer = 2
	collision_mask = 1
	relay = DamageRelay.new()
	relay.name = "DamageRelay"
	add_child(relay)
	var local := is_multiplayer_authority()
	camera.current = local
	head.position.y = EYE_STAND
	weapons.setup(self, camera, local)
	melee = Melee.new()
	melee.name = "Melee"
	camera.add_child(melee)
	melee.setup(self)
	inventory_changed.connect(_on_inventory_changed_gear)
	_build_avatar(local)
	_setup_sync()
	_last_pos = global_position
	if local:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		_build_hud()
		_build_third_person()
		weapons.ammo_changed.connect(_refresh_hud)
		weapons.weapon_changed.connect(func(id: String) -> void: equipped_id = id)
		weapons.hit_confirmed.connect(_on_hit_confirmed)
		if character == "":
			var net := get_node_or_null("/root/Net")
			character = str(net.local_character()) if net != null and net.has_method("local_character") else Characters.DEFAULT
		if start_with_loadout:
			give_start_loadout(true)
		_refresh_hud()


func _setup_sync() -> void:
	var cfg := SceneReplicationConfig.new()
	for prop in ["position", "rotation", "look_pitch", "crouching", "is_dead", "health", "equipped_id", "is_sprinting", "backpack_id", "lean", "equip_net", "armor_look", "hand_tool", "character"]:
		var path := NodePath(".:" + prop)
		cfg.add_property(path)
		cfg.property_set_spawn(path, true)
		cfg.property_set_replication_mode(path, SceneReplicationConfig.REPLICATION_MODE_ON_CHANGE if prop == "equip_net" \
			else SceneReplicationConfig.REPLICATION_MODE_ALWAYS)
	var sync := MultiplayerSynchronizer.new()
	sync.name = "PlayerSync"
	sync.replication_config = cfg
	# Hidden from every peer until that peer confirms it has spawned this node;
	# Net grants visibility per peer (network.gd _rpc_spawned).
	sync.public_visibility = false
	sync.set_multiplayer_authority(peer_id)
	add_child(sync)


# ================================================================== frame loops

func _unhandled_input(event: InputEvent) -> void:
	if not is_multiplayer_authority():
		return
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED and not is_dead:
		_look_motion((event as InputEventMouseMotion).relative)
	elif event.is_action_pressed("ui_cancel"):
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	elif event is InputEventMouseButton and event.pressed and Input.mouse_mode == Input.MOUSE_MODE_VISIBLE:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	elif event.is_action_pressed("interact") and not is_dead:
		_interact()
	elif event.is_action_pressed("toggle_camera"):
		if vehicle != null and vehicle.has_method("toggle_view"):
			vehicle.call("toggle_view")   # chase <-> cockpit; the player's own cameras stay off while seated
		else:
			set_third_person(not third_person)
	elif event.is_action_pressed("use_medkit") and not is_dead:
		use_item("medkit")
	elif not is_dead and _med_key(event) >= 0 and not _build_mode_on():
		use_med_slot(_med_key(event))
	elif event.is_action_pressed("use_food") and not is_dead:
		use_item("food")
	elif event.is_action_pressed("use_water") and not is_dead:
		use_item("water")


## Mouse look (relative pixels). Seated in a vehicle, the motion turns the car's free-look camera instead of the
## (hidden) body, so the car's heading is untouched and steering stays on A/D.
## One mouse-look mapping for on foot and in vehicles: relative pixels -> (yaw, pitch) in radians, +yaw = turn left,
## +pitch = look up. Mouse right turns right, mouse up looks up (not inverted).
func look_delta(rel: Vector2, scale: float = 1.0) -> Vector2:
	var s := mouse_sensitivity * scale
	return Vector2(-rel.x * s, -rel.y * s)


func _look_motion(rel: Vector2) -> void:
	if vehicle != null and vehicle.has_method("add_look"):
		var dv := look_delta(rel)
		vehicle.call("add_look", dv.x, dv.y)
		return
	var d := look_delta(rel, 0.6 if weapons.aiming else 1.0)
	rotate_y(d.x)
	look_pitch = clampf(look_pitch + rad_to_deg(d.y), -89.0, 89.0)
	head.rotation_degrees.x = look_pitch


func _physics_process(delta: float) -> void:
	if not is_multiplayer_authority():
		return
	_update_stats(delta)
	if vehicle != null and not is_dead:
		return
	if dev_noclip and not is_dead:
		return   # dev mode noclip: scripts/dev/dev_mode.gd moves the body
	if is_dead:
		velocity.x = move_toward(velocity.x, 0.0, 20.0 * delta)
		velocity.z = move_toward(velocity.z, 0.0, 20.0 * delta)
		if not is_on_floor():
			velocity.y -= GRAVITY * delta
		move_and_slide()
		return
	_update_crouch(delta)
	var input := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		input = Vector2.ZERO
	var on_floor := is_on_floor()
	var want_sprint := Input.is_action_pressed("sprint") and input.y < -0.1 and not crouching \
		and on_floor and not weapons.aiming
	is_sprinting = want_sprint
	var speed := CROUCH_SPEED if crouching else (SPRINT_SPEED if is_sprinting else WALK_SPEED)
	if weapons.aiming:
		speed *= 0.65
	if hunger <= 0.0 or thirst <= 0.0:
		speed *= 0.8
	speed *= dev_speed_mult * ArmorSystem.speed_mult(self)
	var dir := (transform.basis * Vector3(input.x, 0.0, input.y)).normalized()
	var accel := 45.0 if on_floor else 6.0
	velocity.x = move_toward(velocity.x, dir.x * speed, accel * delta)
	velocity.z = move_toward(velocity.z, dir.z * speed, accel * delta)
	if on_floor:
		if Input.is_action_just_pressed("jump") and not crouching \
				and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
			velocity.y = JUMP_VELOCITY
	else:
		velocity.y -= GRAVITY * delta
	move_and_slide()
	_footsteps(delta)
	var target_fov := BASE_FOV + (8.0 if is_sprinting else 0.0)
	base_fov = lerpf(base_fov, target_fov, clampf(delta * 8.0, 0.0, 1.0))


func _process(delta: float) -> void:
	_anim_t += delta
	if is_multiplayer_authority():
		_process_local(delta)
	else:
		_process_remote(delta)
	_update_avatar(delta)


func _process_local(delta: float) -> void:
	_update_lean(delta)
	if melee != null and melee.is_drawn() and not carries_tool(melee.item_id):
		melee.put_away()   # dropped / moved out of the gear while in hand
	hand_tool = melee.item_id if melee != null and melee.is_drawn() else ""
	armor_look = ArmorSystem.look_of(self)
	if is_dead:
		head.position.y = lerpf(head.position.y, 0.35, clampf(delta * 3.0, 0.0, 1.0))
		head.rotation.z = lerpf(head.rotation.z, 0.9, clampf(delta * 3.0, 0.0, 1.0))
	else:
		head.rotation.z = lerpf(head.rotation.z, -lean * deg_to_rad(LEAN_ROLL_DEG), clampf(delta * 8.0, 0.0, 1.0))
	_interact_timer -= delta
	if _interact_timer <= 0.0:
		_interact_timer = 0.1
		_update_hover()
	_hurt_flash = maxf(0.0, _hurt_flash - delta * 1.6)
	_gear_timer -= delta
	if _gear_timer <= 0.0:
		_gear_timer = 0.25
		InventoryGrid.sync(self)   # catches guns added / removed straight through the weapon controller
	_update_third_person()
	if _hurt_rect:
		_hurt_rect.color.a = _hurt_flash * 0.45
	_refresh_hud()


func _process_remote(delta: float) -> void:
	if equip_net != _equip_net_seen:
		_apply_equip_net()
	head.rotation_degrees.x = look_pitch
	head.position.x = lean * LEAN_OFFSET
	head.rotation.z = -lean * deg_to_rad(LEAN_ROLL_DEG)
	var moved := global_position - _last_pos
	moved.y = 0.0
	_remote_speed = lerpf(_remote_speed, moved.length() / maxf(delta, 0.0001), clampf(delta * 8.0, 0.0, 1.0))
	_last_pos = global_position
	var eye := EYE_CROUCH if crouching else EYE_STAND
	head.position.y = lerpf(head.position.y, eye, clampf(delta * 10.0, 0.0, 1.0))
	_apply_shape(crouching, delta)


func _update_crouch(delta: float) -> void:
	# Crouch only reads the key while the mouse is captured (playing). With the inventory / loot / any menu open
	# the cursor is free and Ctrl is a UI modifier (Ctrl+click quick-moves a stack), so the stance is left as it was.
	var want := Input.is_action_pressed("crouch") if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED else crouching
	if want:
		crouching = true
	elif crouching:
		# only stand if there is headroom
		var up := Vector3.UP * (STAND_HEIGHT - CROUCH_HEIGHT + 0.05)
		if not test_move(global_transform, up):
			crouching = false
	head.position.y = lerpf(head.position.y, EYE_CROUCH if crouching else EYE_STAND, clampf(delta * 12.0, 0.0, 1.0))
	_apply_shape(crouching, delta)


## Hold-to-lean (Q / G). Off while sprinting, seated in a vehicle or dead. A sphere swept from the unleaned head toward
## the lean side limits how far the head may go, so the camera never ends up inside a wall.
func set_lean_input(v: float) -> void:
	_lean_forced = true
	_lean_input = clampf(v, -1.0, 1.0)


func _update_lean(delta: float) -> void:
	var want := _lean_input
	if not _lean_forced:
		want = 0.0
		if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
			want = Input.get_action_strength("lean_right") - Input.get_action_strength("lean_left")
	if is_dead or is_sprinting or vehicle != null:
		want = 0.0
	var limit := lean_room(signf(want)) if absf(want) > 0.001 else 1.0
	var target := clampf(want, -limit, limit)
	lean = lerpf(lean, target, clampf(delta * LEAN_SPEED, 0.0, 1.0))
	if absf(lean - target) < 0.002:
		lean = target
	# never ease into a wall: a wall that appears mid-lean clamps at once
	if absf(lean) > 0.001:
		var room := lean_room(signf(lean))
		lean = clampf(lean, -room, room)
	head.position.x = lean * LEAN_OFFSET


## Fraction (0..1) of a full lean to side (-1 left / +1 right) that is free of world geometry.
func lean_room(side: float) -> float:
	if side == 0.0 or not is_inside_tree():
		return 1.0
	var shape := SphereShape3D.new()
	shape.radius = LEAN_PROBE_RADIUS
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = shape
	q.collision_mask = 1
	q.exclude = [get_rid()]
	q.transform = Transform3D(Basis.IDENTITY, global_transform * Vector3(0.0, head.position.y, 0.0))
	q.motion = global_basis.x.normalized() * side * LEAN_OFFSET
	var res := get_world_3d().direct_space_state.cast_motion(q)
	if res.is_empty():
		return 1.0
	return clampf(res[0], 0.0, 1.0)


func _apply_shape(crouch: bool, delta: float) -> void:
	var cap := body_shape.shape as CapsuleShape3D
	var h := lerpf(cap.height, CROUCH_HEIGHT if crouch else STAND_HEIGHT, clampf(delta * 12.0, 0.0, 1.0))
	cap.height = h
	body_shape.position.y = h * 0.5


# ================================================================== stats

func _update_stats(delta: float) -> void:
	if is_dead:
		return
	hunger = maxf(0.0, hunger - HUNGER_RATE * delta)
	thirst = maxf(0.0, thirst - THIRST_RATE * delta)
	if hunger <= 0.0 or thirst <= 0.0:
		_hurt(0.8 * delta, false)
	elif hunger > 60.0 and thirst > 60.0 and health < max_health:
		health = minf(max_health, health + 0.6 * delta)


func speed_ratio() -> float:
	return clampf(Vector2(velocity.x, velocity.z).length() / SPRINT_SPEED, 0.0, 1.0)


func _footsteps(delta: float) -> void:
	var spd := Vector2(velocity.x, velocity.z).length()
	if spd < 0.8 or not is_on_floor():
		_step_timer = 0.0
		return
	_step_timer -= delta
	if _step_timer <= 0.0:
		_step_timer = 0.55
		var radius := 12.0 if is_sprinting else (2.5 if crouching else 6.5)
		emit_noise(global_position, radius)


# ================================================================== damage / death

func request_damage(amount: float, _headshot: bool = false, _attacker: int = 0) -> void:
	var part := ArmorSystem.pick_part(self, _headshot, _attacker)   # struck body part, rolled once on the sender
	if is_multiplayer_authority():
		_hurt(amount, true, part)
	else:
		# Not rpc_id on this node: a peer that has not confirmed our spawn cannot "see"
		# it. The relay child has no synchronizer, retries and is acked (damage_relay.gd).
		relay.send(get_multiplayer_authority(), amount, part)


func take_damage(amount: float) -> void:
	request_damage(amount)


## Legacy entry point, kept so the RPC table is unchanged; request_damage uses the relay.
@rpc("any_peer", "call_remote", "reliable")
func _rpc_hurt(amount: float) -> void:
	if is_multiplayer_authority():
		_hurt(amount, true)


func _hurt(amount: float, flash: bool = true, part: String = "") -> void:
	if is_dead or amount <= 0.0 or dev_god:
		return
	amount = ArmorSystem.absorb(self, amount, part)   # worn helmet / body armour on the struck part ("" = none)
	health -= amount
	if flash:
		_hurt_flash = 1.0
		damaged.emit(amount)
	if health <= 0.0:
		health = 0.0
		_die()


func _die() -> void:
	is_dead = true
	is_sprinting = false
	weapons.cancel_reload()
	if melee != null:
		melee.put_away()
	if _lbl_dead:
		_lbl_dead.visible = true
	died.emit(peer_id)


func is_head_hit(world_pos: Vector3) -> bool:
	var top := 1.45 if not crouching else 0.95
	return world_pos.y > global_position.y + top


## Called by the owning peer (or via net_respawn from the server).
func respawn(pos: Vector3) -> void:
	health = max_health
	hunger = maxf(hunger, 60.0)
	thirst = maxf(thirst, 60.0)
	is_dead = false
	crouching = false
	lean = 0.0
	_lean_input = 0.0
	head.position.x = 0.0
	velocity = Vector3.ZERO
	global_position = pos
	head.rotation.z = 0.0
	head.position.y = EYE_STAND
	if _lbl_dead:
		_lbl_dead.visible = false
	if start_with_loadout and is_multiplayer_authority():
		give_start_loadout(false)
	respawned.emit()
	_refresh_hud()


@rpc("any_peer", "call_local", "reliable")
func net_respawn(pos: Vector3) -> void:
	if is_multiplayer_authority():
		respawn(pos)


# ================================================================== inventory

## Maps any loot/ItemDB spelling to the id the weapon code uses ("weapon_m4" and "m4" both -> "m4").
static func normalize_id(id: String) -> String:
	var k := id.strip_edges().to_lower()
	k = str(ID_ALIASES.get(k, k))
	if k.begins_with("weapon_") and WeaponDB.has_weapon(k.trim_prefix("weapon_")):
		return k.trim_prefix("weapon_")
	return k


## Weapon items ("pistol", "smg", "m4", "shotgun") are not stored in `inventory`; they go to the weapon controller and
## into a free gun slot (drawn, like before) or, with no free slot, into the backpack (not drawn).
## Picking up a gun you already own gives two magazines of its ammo instead.
## Returns false (and changes nothing) when the item does not fit your gear.
func add_item(id: String, n: int = 1) -> bool:
	if n <= 0:
		return true
	id = normalize_id(id)
	if not InventoryGrid.can_add(self, id, n):
		if _equip_melee_pickup(id, n):
			return true
		inventory_rejected(id)
		return false
	if WeaponDB.has_weapon(id):
		if weapons.has_weapon(id):
			var wd := WeaponDB.get_weapon(id)
			inventory[wd.caliber] = int(inventory.get(wd.caliber, 0)) + WeaponDB.dup_pickup_rounds(wd)
		else:
			var slotted := InventoryGrid.free_gun_slot(self, id) != ""
			weapons.pickup_weapon(id, slotted)
			InventoryGrid.sync(self)
			if slotted and melee != null:
				melee.put_away()
		inventory_changed.emit()
		weapons.ammo_changed.emit()
		return true
	inventory[id] = int(inventory.get(id, 0)) + n
	inventory_changed.emit()
	weapons.ammo_changed.emit()
	_auto_bind_tool(id)
	return true


## Adds one stateful item (e.g. armor with "durability"): {"id": ItemDB id, ...extra keys kept on the grid entry}.
func add_item_state(state: Dictionary, n: int = 1) -> bool:
	var id := str(state.get("id", ""))
	var extra := state.duplicate(true)
	extra.erase("id")
	extra.erase("count")
	if extra.is_empty():
		return add_item(id, n)
	var key := InventoryGrid.key_of(id)
	var st := InventoryGrid.copy(InventoryGrid.live(self))
	InventoryGrid.sync_st(st)
	if InventoryGrid.place_auto(st, key, n, extra) > 0:
		inventory_rejected(id)
		return false
	InventoryGrid.place_auto(InventoryGrid.live(self), key, n, extra)
	inventory[key] = int(inventory.get(key, 0)) + n
	inventory_changed.emit()
	return true


## Removes up to n; returns how many were actually removed.
func remove_item(id: String, n: int = 1) -> int:
	id = normalize_id(id)
	if WeaponDB.has_weapon(id):
		if n > 0 and weapons.has_weapon(id):
			weapons.remove_weapon(id)
			InventoryGrid.sync(self)
			inventory_changed.emit()
			return 1
		return 0
	var have := int(inventory.get(id, 0))
	var take := mini(have, n)
	if take <= 0:
		return 0
	if have - take <= 0:
		inventory.erase(id)
	else:
		inventory[id] = have - take
	inventory_changed.emit()
	return take


func count_item(id: String) -> int:
	id = normalize_id(id)
	if WeaponDB.has_weapon(id):
		return 1 if weapons.has_weapon(id) else 0
	return int(inventory.get(id, 0))


func has_item(id: String, n: int = 1) -> bool:
	return count_item(id) >= n


## Units of an item in the given containers (default: rig + pockets, what quick slots draw from).
func count_in(id: String, containers: Array = ["rig", "pockets"]) -> int:
	var key := InventoryGrid.key_of(id)
	var t := 0
	for c in containers:
		for e in (grids.get(c, []) as Array):
			if str(e["key"]) == key:
				t += int(e["count"])
	return t


## Gear API (rules live in scripts/player/inventory_grid.gd).
## Would n of this item fit right now? Nothing is changed.
func can_fit_item(id: String, n: int = 1) -> bool:
	return InventoryGrid.can_add(self, normalize_id(id), n)


## Adds the item only when it fits. Returns false (HUD message, item stays where it was) when it does not.
func try_add(id: String, n: int = 1) -> bool:
	return add_item(id, n)


## Breaks `units` of an item (ItemDB id, weapon id or ammo key) down into planks and scrap, which land in the
## inventory (they are the building materials). Returns {ok, reason, item, removed, yield: {material: n}}.
func deconstruct_item(id: String, units: int = 1) -> Dictionary:
	var r: Dictionary = InventoryGrid.deconstruct(self, id, units)
	if not bool(r["ok"]):
		notice_msg(str(r["reason"]))
	return r


## Moves an item between containers / equipment slots / an open loot container / the ground (InventoryGrid.move).
func move_gear(src: Dictionary, dst: Dictionary) -> Dictionary:
	var r: Dictionary = InventoryGrid.move(self, src, dst)
	if str(r.get("reason", "")) != "":
		notice_msg(str(r["reason"]))
	return r


## Item state in an equipment slot ({} when empty). Has at least "id" (ItemDB id; guns "weapon_m4") and keeps any extra
## keys such as "durability". Works on every peer (remote peers read the replicated equip_net).
func get_equipped(slot: String) -> Dictionary:
	if is_multiplayer_authority():
		InventoryGrid.sync(self)
	return (equipment.get(slot, {}) as Dictionary).duplicate(true)


## Raw setter for an equipment slot ({} clears it; the old item is not returned anywhere). Guns are added to the weapon
## controller if needed. Containers keep whatever still fits; the rest is re-packed (or UNSORTED). Replicates.
func set_equipped(slot: String, state: Dictionary) -> void:
	if not ItemDB.EQUIP_SLOTS.has(slot):
		return
	var old := equipment.duplicate(true)
	var st := state.duplicate(true)
	var id := str(st.get("id", ""))
	if id != "" and InventoryGrid.is_gun_key(InventoryGrid.key_of(id)):
		var gid := InventoryGrid.gun_id(InventoryGrid.key_of(id))
		st["id"] = InventoryGrid.gun_key(gid)
		for s in InventoryGrid.GUN_SLOTS:
			if s != slot and str((equipment.get(s, {}) as Dictionary).get("id", "")) == st["id"]:
				equipment[s] = {}
		if not weapons.has_weapon(gid):
			weapons.give_weapon(gid)
	equipment[slot] = st if id != "" else {}
	InventoryGrid.sync(self)
	_gear_changed(old)


## Wears a carried backpack ("" takes the worn one off into your other containers). The worn pack's contents move into
## the new one (rest packed elsewhere, then dropped). Owning peer only. Returns {ok, reason}.
func equip_backpack(id: String) -> Dictionary:
	return _equip_from_grid("backpack", normalize_id(id))


func unequip_backpack() -> Dictionary:
	return equip_backpack("")


## Puts a carried item into an equipment slot ("" = take the slot's item off into the grids).
func _equip_from_grid(slot: String, id: String) -> Dictionary:
	var res := {"ok": false, "reason": ""}
	if is_inside_tree() and not is_multiplayer_authority():
		res["reason"] = "Only the owning peer can change its gear."
		return res
	InventoryGrid.sync(self)
	if id == "":
		if (equipment.get(slot, {}) as Dictionary).is_empty():
			res["reason"] = "Nothing worn."
			return res
		res = InventoryGrid.move(self, {"from": "slot", "slot": slot}, {"to": "grid", "c": "", "x": -1})
		if not bool(res["ok"]):
			res["reason"] = "Not enough room to take it off - drop it on the ground instead."
			notice_msg(str(res["reason"]))
		return res
	if str((equipment.get(slot, {}) as Dictionary).get("id", "")) == id:
		res["ok"] = true
		return res
	if not ItemDB.slot_accepts(slot, id):
		res["reason"] = "%s can't be worn there." % ItemDB.item_name(id)
		notice_msg(res["reason"])
		return res
	var key := InventoryGrid.key_of(id)
	for c in grids:
		var es: Array = grids[c]
		for i in es.size():
			if str(es[i]["key"]) == key:
				res = InventoryGrid.move(self, {"from": "grid", "c": c, "i": i}, {"to": "slot", "slot": slot})
				if not bool(res["ok"]):
					notice_msg(str(res["reason"]))
				return res
	res["reason"] = "You are not carrying %s." % ItemDB.item_name(id)
	notice_msg(res["reason"])
	return res


## After any gear change: signals, backpack_id / equip_net replication, holster a gun that left its slot.
func _gear_changed(old: Dictionary) -> void:
	var changed: Array = []
	for s in ItemDB.EQUIP_SLOTS:
		if (old.get(s, {}) as Dictionary) != (equipment.get(s, {}) as Dictionary):
			changed.append(s)
	backpack_id = str((equipment.get("backpack", {}) as Dictionary).get("id", ""))
	_write_equip_net()
	var cur := hand_gun()
	if cur != "" and InventoryGrid.equipped_gun(InventoryGrid.live(self), cur) == "":
		weapons.holster()   # the gun in hand went into a bag (or away): hands empty
	if melee != null and melee.is_drawn() and not carries_tool(melee.item_id):
		melee.put_away()   # the drawn melee weapon / tool left the melee slot and is not carried anywhere else
	for s in changed:
		equipment_changed.emit(s)
	inventory_changed.emit()
	weapons.ammo_changed.emit()
	hotbar_changed.emit()


func _write_equip_net() -> void:
	var out := {}
	for s in ItemDB.EQUIP_SLOTS:
		var st: Dictionary = equipment.get(s, {})
		if st.is_empty():
			continue
		var d := {"id": str(st.get("id", ""))}
		for k in ["durability", "max_durability"]:
			if st.has(k):
				d[k] = st[k]
		out[s] = d
	equip_net = JSON.stringify(out, "", true)
	_equip_net_seen = equip_net


## Remote peers: worn gear from the replicated equip_net (ids + durability), one equipment_changed per changed slot.
func _apply_equip_net() -> void:
	_equip_net_seen = equip_net
	var parsed = JSON.parse_string(equip_net) if equip_net != "" else {}
	if not (parsed is Dictionary):
		return
	var old := equipment.duplicate(true)
	equipment.clear()
	for s in (parsed as Dictionary):
		if parsed[s] is Dictionary:
			equipment[str(s)] = (parsed[s] as Dictionary).duplicate(true)
	for s in ItemDB.EQUIP_SLOTS:
		if (old.get(s, {}) as Dictionary) != (equipment.get(s, {}) as Dictionary):
			equipment_changed.emit(s)


func _on_inventory_changed_gear() -> void:
	InventoryGrid.sync(self)


## Leaves an item on the ground at your feet (state such as durability rides along on the pickup).
func drop_to_ground(item_id: String, n: int, state: Dictionary = {}) -> Node:
	var world: Node = null
	var m := get_tree().get_first_node_in_group("main_world") if is_inside_tree() else null
	if m != null and m.get("world") != null and (m.get("world") as Node).has_method("spawn_ground_item"):
		world = m.get("world")
	var fwd := -global_transform.basis.z
	fwd.y = 0.0
	var pos := global_position + fwd.normalized() * 0.7 + Vector3(randf_range(-0.2, 0.2), 0.05, randf_range(-0.2, 0.2))
	var item: Node = null
	if world != null:
		item = world.spawn_ground_item(item_id, n, pos)
	elif is_inside_tree():
		item = preload("res://scripts/world/loot_item.gd").create(item_id, n, -1)
		get_parent().add_child(item)
		item.global_position = pos
	if item != null and not state.is_empty():
		item.set("state", state.duplicate(true))
	return item


# ------------------------------------------------------------------ hotbar (1-7) and medical slots (8, 9, 0)

func _build_mode_on() -> bool:
	var b := get_node_or_null("/root/Building")
	return b != null and bool(b.get("build_mode"))


func _med_key(event: InputEvent) -> int:
	for i in MED_KEYS.size():
		if event.is_action_pressed("med_%d" % (i + 1)):
			return i
	return -1


## Hotbar key 1..7: 1-3 draw the gun in primary / sling / holster, 4 the melee weapon, 5-7 use the quick-slot item.
func hotbar_select(n: int) -> bool:
	if is_dead or n < 1 or n > 7:
		return false
	if n <= 3:
		var id := str((equipment.get(HOTBAR_GUN_SLOTS[n - 1], {}) as Dictionary).get("id", ""))
		if id == "" or not InventoryGrid.is_gun_key(id):
			return false
		var idx: int = weapons._find_slot(InventoryGrid.gun_id(id))
		if idx < 0:
			return false
		if melee != null:
			melee.put_away()
		if weapons.current_slot != idx:
			weapons.equip(idx)
		hotbar_changed.emit()
		return true
	if n == 4:
		var mid := str((equipment.get("melee", {}) as Dictionary).get("id", ""))
		if mid == "" or melee == null:
			return false
		weapons.holster()
		melee.draw(mid)
		hotbar_changed.emit()
		return true
	return use_quick_slot(n - 5)


## Hotbar slot (1-4) currently in hand, 0 when nothing is drawn.
func hotbar_active() -> int:
	if melee != null and melee.is_drawn():
		if str((equipment.get("melee", {}) as Dictionary).get("id", "")) != melee.item_id:
			var q := quick_slots.find(melee.item_id)
			if q >= 0:
				return 5 + q
		return 4
	var g := hand_gun()
	if g == "":
		return 0
	for i in 3:
		if str((equipment.get(HOTBAR_GUN_SLOTS[i], {}) as Dictionary).get("id", "")) == InventoryGrid.gun_key(g):
			return i + 1
	return 0


## Weapon id of the gun in hand ("" when holstered).
func hand_gun() -> String:
	if weapons == null or weapons.current_slot < 0 or weapons.current_slot >= weapons.slots.size():
		return ""
	return str(weapons.slots[weapons.current_slot]["id"])


## Mouse wheel: next / previous filled slot of 1-4.
func hotbar_cycle(step: int) -> void:
	var filled: Array = []
	for i in 4:
		if not (equipment.get(HOTBAR_GUN_SLOTS[i], {}) as Dictionary).is_empty():
			filled.append(i + 1)
	if filled.size() < 2:
		return
	var cur := filled.find(hotbar_active())
	var nxt: int = filled[posmod((cur if cur >= 0 else 0) + step, filled.size())]
	hotbar_select(nxt)


## Weapon controller slot to fall back to when the gun in hand is removed (-1 = empty hands).
func fallback_weapon_slot() -> int:
	for s in ["primary", "sling", "holster"]:
		var id := str((equipment.get(s, {}) as Dictionary).get("id", ""))
		if InventoryGrid.is_gun_key(id) and InventoryGrid.gun_id(id) != hand_gun():
			var idx: int = weapons._find_slot(InventoryGrid.gun_id(id))
			if idx >= 0:
				return idx
	return -1


## Binds an item to quick slot i (0..2 = keys 5-7) or medical slot i (med = true, 0..2 = keys 8, 9, 0). "" unbinds.
## Medical slots take medical items only. Returns false when refused.
func bind_slot(i: int, id: String, med: bool = false) -> bool:
	var arr: Array = med_slots if med else quick_slots
	if i < 0 or i >= arr.size():
		return false
	var key := InventoryGrid.key_of(id) if id != "" else ""
	if key != "":
		var t := ItemDB.item_type(InventoryGrid.item_id(key))
		if med and t != "medical":
			return false
		if not med and not (t in ["medical", "consumable", "melee"]):
			return false
	arr[i] = key
	hotbar_changed.emit()
	return true


## Keys 5-7: uses one of the bound item from the rig / pockets (Tarkov: quick slots only reach your rig and pockets).
func use_quick_slot(i: int) -> bool:
	if i < 0 or i >= quick_slots.size() or str(quick_slots[i]) == "":
		return false
	if ItemDB.item_type(InventoryGrid.item_id(str(quick_slots[i]))) == "melee":
		return draw_tool(str(quick_slots[i]))   # a hand tool on the belt: take it in hand
	return _use_from_rig(str(quick_slots[i]))


## True while the player carries this melee weapon / tool: in the melee slot or anywhere in the bags.
func carries_tool(id: String) -> bool:
	if id == "":
		return false
	return str((equipment.get("melee", {}) as Dictionary).get("id", "")) == id or count_item(id) > 0


## Takes a carried melee weapon / tool (hammer, axe) in hand: the gun is put away. False when not carried.
func draw_tool(id: String) -> bool:
	id = normalize_id(id)
	if is_dead or melee == null or not carries_tool(id):
		return false
	if melee.item_id != id:
		weapons.holster()
		melee.draw(id)
		hand_tool = id
	hotbar_changed.emit()
	return true


## A newly carried tool gets a free quick slot (5-7) so it can be taken in hand without opening the inventory.
func _auto_bind_tool(id: String) -> void:
	if ItemDB.item_type(id) != "melee" or not (bool(ItemDB.get_item(id).get("builds", false)) or bool(ItemDB.get_item(id).get("chops", false))):
		return
	if quick_slots.has(id) or str((equipment.get("melee", {}) as Dictionary).get("id", "")) == id:
		return
	for i in quick_slots.size():
		if str(quick_slots[i]) == "":
			quick_slots[i] = id
			hotbar_changed.emit()
			notice_msg("%s on your belt - press %d to take it in hand" % [ItemDB.item_name(id), i + 5])
			return


## Keys 8, 9, 0: uses one of the bound medical item from the rig / pockets.
func use_med_slot(i: int) -> bool:
	if i < 0 or i >= med_slots.size() or str(med_slots[i]) == "":
		return false
	return _use_from_rig(str(med_slots[i]))


func _use_from_rig(key: String) -> bool:
	if count_in(key) <= 0:
		notice_msg("No %s in your rig or pockets" % ItemDB.item_name(InventoryGrid.item_id(key)))
		return false
	var ok := use_item(key)
	if ok:
		hotbar_changed.emit()
	return ok


func inventory_rejected(id: String) -> void:
	inventory_full.emit(id)
	notice_msg("No room - can't carry %s" % ItemDB.item_name(InventoryGrid.item_id(InventoryGrid.key_of(id))))


## Short message for the local player's HUD (toast for 2.5 s) and a `notice` signal for anything listening.
func notice_msg(text: String) -> void:
	notice.emit(text)
	if _hud == null or text == "":
		return
	if _toast == null:
		_build_toast()
	_toast.text = text
	# Long messages wrap at TOAST_MAX_W so the toast never runs into the ammo panel (bottom right) or the minimap.
	var tw: float = _toast.get_theme_font("font").get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, _toast.get_theme_font_size("font_size")).x
	_toast.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART if tw > TOAST_MAX_W else TextServer.AUTOWRAP_OFF
	_toast.custom_minimum_size = Vector2(TOAST_MAX_W if tw > TOAST_MAX_W else 0.0, 0.0)
	_toast_panel.visible = true
	_toast_gen += 1
	var gen := _toast_gen
	get_tree().create_timer(2.5).timeout.connect(func() -> void:
		if gen == _toast_gen and is_instance_valid(_toast_panel):
			_toast_panel.visible = false)


const TOAST_MAX_W := 500.0


## Toast row: full screen width, anchored to the vertical centre, ~110-150 px ABOVE the crosshair, so the dark panel
## is centred at any window size whatever the text length. Below the crosshair is taken: the interact prompt (+48) and
## the Hud's building prompt / build-message panel (+110), then the build readout and hotbar. (A CENTER_TOP preset
## label with grow-both stayed pinned to the left edge, under the health panel, once its text changed.)
func _build_toast() -> void:
	var row := HBoxContainer.new()
	row.name = "ToastRow"
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.anchor_left = 0.0
	row.anchor_right = 1.0
	row.anchor_top = 0.5
	row.anchor_bottom = 0.5
	row.offset_top = -150.0
	row.offset_bottom = -60.0
	_hud.add_child(row)
	_toast_panel = PanelContainer.new()
	_toast_panel.name = "Toast"
	_toast_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_toast_panel.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0, 0, 0, 0.65)
	sb.set_corner_radius_all(6)
	sb.content_margin_left = 16
	sb.content_margin_right = 16
	sb.content_margin_top = 6
	sb.content_margin_bottom = 6
	_toast_panel.add_theme_stylebox_override("panel", sb)
	row.add_child(_toast_panel)
	_toast = Label.new()
	_toast.add_theme_font_size_override("font_size", 26)
	_toast.add_theme_color_override("font_color", Color(1.0, 0.75, 0.3))
	_toast.add_theme_color_override("font_outline_color", Color.BLACK)
	_toast.add_theme_constant_override("outline_size", 5)
	_toast.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_toast.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_toast_panel.add_child(_toast)


## Starting kit. Base (owner: "starts off with no gun ... a pocket knife"): a survivor in everyday clothes - no
## backpack - with the pocket knife (START_MELEE) in the melee slot and a can of food + a bandage in the pockets
## (4 x 1x1). No building materials (Building.starting_stock is 0): they would fill the pockets, and building needs a
## hammer that is found too. On top comes the chosen character's kit (owner: "choose between one of three
## characters", scripts/player/characters.gd): Hillbilly - Remington 870 + 10 shells; Office Worker - no gun;
## Suburbs - M1911 + 18 x 9mm. Guns are loaded; the first one is drawn
## (no gun: the knife is drawn). More guns and ammo are found in the world (scripts/world/gun_loot.gd).
## first = false (respawn): the inventory is kept as it was on death (no guns re-given, no ammo refilled); only a
## player left without any melee weapon gets a pocket knife back, so nobody respawns empty-handed.
## Runs on the owning peer, like every other inventory change (the inventory belongs to the multiplayer authority),
## so every co-op player gets their own character's start.
func give_start_loadout(first: bool) -> void:
	var old := equipment.duplicate(true)
	var gave_knife := false
	if (equipment.get("melee", {}) as Dictionary).is_empty() and (first or not _carries_melee_weapon()):
		equipment["melee"] = {"id": START_MELEE}
		gave_knife = true
	var draw_gun := ""
	if first:
		var kit: Dictionary = Characters.get_data(character)
		if str(kit.get("rig", "")) != "" and (equipment.get("rig", {}) as Dictionary).is_empty():
			equipment["rig"] = {"id": str(kit["rig"])}
		for g in (kit.get("guns", []) as Array):
			var gid := str(g[0])
			if weapons.has_weapon(gid):
				continue
			weapons.give_weapon(gid)
			var slot := str(g[1])
			if (equipment.get(slot, {}) as Dictionary).is_empty():
				equipment[slot] = {"id": InventoryGrid.gun_key(gid)}
			if draw_gun == "":
				draw_gun = gid
		if draw_gun != "":
			weapons.refill_all_mags()
		InventoryGrid.sync(self)
		for it in START_POCKETS:
			add_item(str(it), 1)
		for cal in (kit.get("ammo", {}) as Dictionary):
			add_item(str(cal), int(kit["ammo"][cal]))
		for it in (kit.get("items", []) as Array):
			add_item(str(it), 1)
	InventoryGrid.sync(self)
	_gear_changed(old)
	if draw_gun != "":
		if melee != null:
			melee.put_away()
		weapons.equip(weapons._find_slot(draw_gun))
	# nothing in hand (no gun): draw the knife
	elif (first or gave_knife) and weapons.current_slot < 0 and melee != null and not melee.is_drawn():
		hotbar_select(4)


## A melee weapon / tool picked up with no room for it in the bags (a new survivor has only pockets) goes into the
## melee slot, carried on the belt (key 4); the item that was there (the 1x1 pocket knife) moves into a free pocket.
## False when the old one fits nowhere either (then the pickup is refused as before).
func _equip_melee_pickup(id: String, n: int) -> bool:
	if n != 1 or ItemDB.item_type(id) != "melee" or ItemDB.equip_slot(id) != "melee":
		return false
	var cur := str((equipment.get("melee", {}) as Dictionary).get("id", ""))
	if cur != "" and not InventoryGrid.can_add(self, cur, 1):
		return false
	var old := equipment.duplicate(true)
	var was_drawn: bool = melee != null and melee.is_drawn() and melee.item_id == cur
	equipment["melee"] = {"id": id}
	if cur != "":
		inventory[cur] = int(inventory.get(cur, 0)) + 1
	InventoryGrid.sync(self)
	_gear_changed(old)
	if was_drawn:
		melee.put_away()
		melee.draw(id)
	inventory_changed.emit()
	if cur != "":
		notice_msg("%s on the belt (4), %s in your pocket" % [ItemDB.item_name(id), ItemDB.item_name(cur)])
	return true


## True while a melee weapon / tool is in the melee slot or anywhere in the bags.
func _carries_melee_weapon() -> bool:
	if not (equipment.get("melee", {}) as Dictionary).is_empty():
		return true
	for k in inventory:
		if int(inventory[k]) > 0 and ItemDB.item_type(str(k)) == "melee":
			return true
	return false


## Gives a weapon (no duplicates): into a free gun slot and drawn, else stored in the backpack. Returns the slot or -1.
func give_weapon(id: String) -> int:
	id = normalize_id(id)
	if weapons.has_weapon(id):
		return weapons._find_slot(id)
	var slotted := InventoryGrid.free_gun_slot(self, id) != ""
	var r := weapons.pickup_weapon(id, slotted)
	InventoryGrid.sync(self)
	inventory_changed.emit()
	return r


func use_item(id: String) -> bool:
	id = normalize_id(id)
	if is_dead or count_item(id) <= 0:
		return false
	if ItemDB.is_backpack(id):
		return bool(equip_backpack(id)["ok"])
	var es := ItemDB.equip_slot(id)
	if es != "" and not WeaponDB.has_weapon(id):
		return bool(_equip_from_grid(es, id)["ok"])
	var d: Dictionary = ItemDB.get_item(id)
	match id:
		"medkit":
			if health >= max_health:
				return false
			health = minf(max_health, health + 50.0)
		"food":
			if hunger >= 100.0:
				return false
			hunger = minf(100.0, hunger + 35.0)
			health = minf(max_health, health + 3.0)
		"water":
			if thirst >= 100.0:
				return false
			thirst = minf(100.0, thirst + 40.0)
		_:
			if str(d.get("type", "")) != "medical" or not d.has("heal"):
				return false
			if health >= max_health:
				return false
			health = minf(max_health, health + float(d["heal"]))
	remove_item(id, 1)
	item_used.emit(id)
	stats_changed.emit()
	return true


# ================================================================== interaction

func _hover_target() -> Object:
	var from := camera.global_position
	var to := from + (-camera.global_transform.basis.z) * 3.0
	var q := PhysicsRayQueryParameters3D.create(from, to, 0xFFFFFFFF, [get_rid()])
	var res := get_world_3d().direct_space_state.intersect_ray(q)
	if res.is_empty():
		return null
	var node: Node = res["collider"] as Node
	for _i in range(4):
		if node == null:
			break
		if node.has_method("interact"):
			return node
		node = node.get_parent()
	return null


func _update_hover() -> void:
	_hovered = _hover_target() if not is_dead and vehicle == null else null   # seated: no on-foot prompts
	if _lbl_prompt:
		var text := ""
		if _hovered != null:
			text = "E - " + (str(_hovered.call("get_prompt")) if _hovered.has_method("get_prompt") else "Interact")
		_lbl_prompt.text = text
		_prompt_panel.visible = text != ""


func _interact() -> void:
	if vehicle != null:
		vehicle.call("interact", self)
		return
	var t := _hover_target()
	if t != null:
		# Tarkov-style looting: containers open in the inventory screen next to your gear
		if t.is_in_group("loot_container") and t.has_method("grid_size"):
			var hud := get_node_or_null("/root/Hud")
			if hud != null and hud.has_method("open_loot") and bool(hud.open_loot(t)):
				return
		t.call("interact", self)


# ================================================================== noise / shot fx

## Zombies hear this. Clients route it to the server, which owns all AI.
func emit_noise(pos: Vector3, radius: float) -> void:
	if multiplayer.is_server():
		get_tree().call_group("zombies", "hear_noise", pos, radius)
	else:
		rpc_id(1, "_rpc_noise", pos, radius)


@rpc("any_peer", "call_remote", "unreliable")
func _rpc_noise(pos: Vector3, radius: float) -> void:
	if multiplayer.is_server():
		get_tree().call_group("zombies", "hear_noise", pos, radius)


## Sends a shot's launch (start point plus each pellet's velocity) so other peers fly identical,
## visual-only Bullets and hear the gun; damage stays with the shooter's own bullets.
func broadcast_shot(origin: Vector3, velocities: PackedVector3Array, gravity: float, max_range: float, weapon_id: String = "") -> void:
	if multiplayer.has_multiplayer_peer() and multiplayer.get_peers().size() > 0:
		rpc("_rpc_shot_fx", origin, velocities, gravity, max_range, weapon_id if weapon_id != "" else equipped_id)


## Remote side of broadcast_shot: spawns the harmless visual copies of the shooter's bullets.
@rpc("authority", "call_remote", "unreliable")
func _rpc_shot_fx(origin: Vector3, velocities: PackedVector3Array, gravity: float, max_range: float, weapon_id: String = "") -> void:
	var vis := shot_visual_origin()
	for v in velocities:
		var b := Bullet.launch(self, origin, v, gravity, max_range)
		b.exclude = [get_rid()]
		if vis != Vector3.INF:
			b.set_visual_start(vis)
	var wid := weapon_id if weapon_id != "" else equipped_id
	GunAudio.shot(self, wid, true)   # the gunshot, 3D at this player
	# flash, smoke and brass at the gun this peer actually sees in the shooter's hands
	var gun := shot_visual_gun()
	if gun != null and velocities.size() > 0:
		var dir := velocities[0].normalized()
		var fx := preload("res://scripts/weapons/shot_fx.gd")
		var wd := WeaponDB.get_weapon(wid) if WeaponDB.has_weapon(wid) else null
		fx.world_flash(self, vis, dir, WeaponController.flash_size(wd) * 0.75)
		fx.muzzle_smoke(self, vis, dir, 2)
		if wd != null and not wd.revolver:
			fx.eject_casing(self, gun, wd.caliber, velocity)


## The body-held gun other players see (and the local player in third person); null when it is not shown.
func shot_visual_gun() -> Node3D:
	if _avatar_gun == null or not is_instance_valid(_avatar_gun) or not _avatar_gun.is_inside_tree():
		return null
	if is_multiplayer_authority() and not third_person:
		return null   # first person: the viewmodel is the visible gun
	if not _avatar_gun.is_visible_in_tree():
		return null
	return _avatar_gun


## World muzzle of shot_visual_gun() (where a tracer should visibly start), or Vector3.INF.
func shot_visual_origin() -> Vector3:
	var g := shot_visual_gun()
	if g == null:
		return Vector3.INF
	var m := GunMesh.muzzle_of(g)
	return m.global_position if m != null else Vector3.INF


## Reload / pump sounds of this player's gun on the other peers.
func broadcast_gun_sfx(weapon_id: String, kind: String, seconds: float, empty: bool) -> void:
	if multiplayer.has_multiplayer_peer() and multiplayer.get_peers().size() > 0 and is_multiplayer_authority():
		rpc("_rpc_gun_sfx", weapon_id, kind, seconds, empty)


@rpc("authority", "call_remote", "reliable")
func _rpc_gun_sfx(weapon_id: String, kind: String, seconds: float, empty: bool) -> void:
	if kind == "rack":
		GunAudio.play(self, weapon_id, "pump", true, seconds * 0.26)
	elif kind == "shell":
		GunAudio.play(self, weapon_id, "shell", true)
	else:
		GunAudio.reload_sfx(self, weapon_id, true, seconds, empty)


func apply_look_delta(yaw_deg: float, pitch_deg: float) -> void:
	if yaw_deg != 0.0:
		rotate_y(-deg_to_rad(yaw_deg))
	look_pitch = clampf(look_pitch + pitch_deg, -89.0, 89.0)
	head.rotation_degrees.x = look_pitch


# ================================================================== avatar (what other players see)

## Local-only third-person camera: a SpringArm3D on the Head (so it follows pitch), offset to
## the right shoulder, that pulls the camera in when world geometry is in the way. The first-person
## Camera3D stays the "aim camera" the weapons and hover ray read; _update_third_person points it
## at whatever the third-person crosshair is over, so shots land where the crosshair is.
func _build_third_person() -> void:
	_tp_arm = SpringArm3D.new()
	_tp_arm.name = "ThirdPersonArm"
	var shape := SphereShape3D.new()
	shape.radius = 0.25
	_tp_arm.shape = shape
	_tp_arm.spring_length = TP_DISTANCE
	_tp_arm.margin = TP_MARGIN
	_tp_arm.collision_mask = 1
	_tp_arm.position = Vector3(TP_SHOULDER, TP_HEIGHT, 0.0)
	head.add_child(_tp_arm)
	_tp_arm.add_excluded_object(get_rid())
	_tp_camera = Camera3D.new()
	_tp_camera.name = "ThirdPersonCamera"
	_tp_camera.current = false
	_tp_arm.add_child(_tp_camera)


## Local player only. Third person shows the full body (and its gun) and hides the viewmodel.
func set_third_person(on: bool) -> void:
	if not is_multiplayer_authority() or _tp_camera == null:
		return
	third_person = on
	_tp_camera.current = on
	camera.current = not on
	weapons.visible = not on
	if _model != null:
		_model.set_local_view(not on)
	elif _avatar != null:
		_avatar.visible = on
	if _avatar_gun != null:
		_avatar_gun.visible = on
	if on:
		_shown_gun_id = "?"   # rebuild the body's gun for the current weapon
		_sync_avatar_gun()
	else:
		camera.rotation = Vector3.ZERO


func _update_third_person() -> void:
	if not third_person or _tp_camera == null:
		return
	_tp_camera.fov = camera.fov
	var from := _tp_camera.global_position
	var dir := -_tp_camera.global_transform.basis.z
	var q := PhysicsRayQueryParameters3D.create(from, from + dir * 200.0, 0xFFFFFFFF, [get_rid()])
	var res := get_world_3d().direct_space_state.intersect_ray(q)
	var target: Vector3 = res["position"] if not res.is_empty() else from + dir * 200.0
	var eye := head.global_position
	var to_target := target - eye
	if to_target.length() < 0.6:
		to_target = dir   # target hugging the head: keep the camera's own direction
	camera.global_basis = Basis.looking_at(to_target.normalized(), head.global_basis.y)


func _build_avatar(local: bool) -> void:
	_avatar = Node3D.new()
	_avatar.name = "Avatar"
	add_child(_avatar)
	# Kenney body; the local player's copy is shadows-only so the first-person view is unchanged
	var model := PlayerModel.new()
	if model.build(peer_id, local):
		_model = model
		_avatar.add_child(model)
		return
	model.free()
	var rng := RandomNumberGenerator.new()
	rng.seed = peer_id
	var shirt := Color.from_hsv(rng.randf(), 0.55, 0.6)
	var skin := Color(0.85, 0.66, 0.5)
	var pants := Color(0.2, 0.22, 0.3)
	_part(_avatar, BoxMesh.new(), Vector3(0.5, 0.6, 0.26), Vector3(0, 1.15, 0), shirt)
	var head_mesh := SphereMesh.new()
	head_mesh.radius = 0.15
	head_mesh.height = 0.3
	head_mesh.radial_segments = 10
	head_mesh.rings = 6
	_part(_avatar, head_mesh, Vector3.ONE, Vector3(0, 1.6, 0), skin)
	for side in [-1.0, 1.0]:
		var leg := Node3D.new()
		leg.position = Vector3(0.12 * side, 0.8, 0)
		_avatar.add_child(leg)
		_part(leg, BoxMesh.new(), Vector3(0.18, 0.8, 0.2), Vector3(0, -0.4, 0), pants)
		_legs.append(leg)
		var arm := Node3D.new()
		arm.position = Vector3(0.33 * side, 1.4, 0)
		_avatar.add_child(arm)
		_part(arm, BoxMesh.new(), Vector3(0.14, 0.6, 0.14), Vector3(0, -0.3, 0), shirt)
		_arms.append(arm)
	# Local players see their own viewmodel, not their body.
	_avatar.visible = not local


func _part(parent: Node3D, mesh: Mesh, size: Vector3, pos: Vector3, color: Color) -> void:
	var mi := MeshInstance3D.new()
	if mesh is BoxMesh:
		(mesh as BoxMesh).size = size
	mi.mesh = mesh
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = 0.9
	mi.material_override = m
	mi.position = pos
	parent.add_child(mi)


func _update_avatar(delta: float) -> void:
	if _model != null:
		var spd := Vector2(velocity.x, velocity.z).length() if is_multiplayer_authority() else _remote_speed
		if not is_multiplayer_authority() or third_person:
			_sync_avatar_gun()
		_model.animate(delta, spd, look_pitch, crouching, is_sprinting, is_dead, equipped_id != "" or hand_tool != "", lean)
		# the axe hangs on the hip only while it is carried in the melee slot and not in hand
		_model.set_hip_tool(str((equipment.get("melee", {}) as Dictionary).get("id", "")) == ItemDB.AXE and hand_tool != ItemDB.AXE)
		_model.set_backpack(backpack_id)
		_model.set_armor(armor_look)
		return
	if is_multiplayer_authority() and not third_person:
		return
	# lie down when dead, otherwise swing legs by measured speed
	var tilt := -PI * 0.5 if is_dead else 0.0
	_avatar.rotation.x = lerpf(_avatar.rotation.x, tilt, clampf(delta * 6.0, 0.0, 1.0))
	var swing := sin(_anim_t * 9.0) * clampf(_remote_speed / 4.0, 0.0, 1.0) * 0.7
	if _legs.size() == 2:
		_legs[0].rotation.x = swing
		_legs[1].rotation.x = -swing
	if _arms.size() == 2:
		var aim_up := -look_pitch * PI / 180.0
		_arms[1].rotation.x = -1.2 + aim_up if equipped_id != "" else -swing
		_arms[0].rotation.x = -1.0 + aim_up if equipped_id != "" else swing
	_sync_avatar_gun()
	_avatar.position.y = 0.0 if not crouching else -0.35


## Remote peers see the gun the player has equipped (or the hand tool / melee weapon when no gun is out).
func _sync_avatar_gun() -> void:
	var tool := hand_tool if equipped_id == "" else ""
	if equipped_id == _shown_gun_id and tool == _shown_tool:
		return
	_shown_gun_id = equipped_id
	_shown_tool = tool
	if _avatar_gun != null:
		_avatar_gun.queue_free()
		_avatar_gun = null
	if tool != "" and _model != null:
		_avatar_gun = held_tool_model(tool)
		_model.hold(_avatar_gun)
		if _avatar_gun == null:
			_model.hold(null)
		return
	if equipped_id != "" and WeaponDB.has_weapon(equipped_id):
		_avatar_gun = GunMesh.build(WeaponDB.get_weapon(equipped_id).model)
		if _model != null:
			# the body holds it: PlayerModel puts the grip in the right fist and aims the barrel with look pitch
			_model.hold(_avatar_gun)
			return
		# The Kenney body's "holding-both" clip puts both hands at about y 0.65 m, 0.7 m ahead of the chest
		# (the rig is scaled 2.3x), so the grip sits there; the gun is scaled up to read against the chunky body.
		_avatar_gun.position = Vector3(0.0, 0.64 if not crouching else 0.45, -0.7)
		_avatar_gun.scale = Vector3.ONE * 1.5
		_avatar.add_child(_avatar_gun)
	elif _model != null:
		_model.hold(null)


## Third-person model of a hand tool / melee weapon, built so PlayerModel.hold() places it like a gun: the holder's
## origin is the fist and its -Z the forward aim. The handle (model +Y) leans forward-up out of the fist, the head
## (axe blade, hammer head) on top, as when walking with a tool at the ready. Holder scale compensates GUN_SCALE.
static func held_tool_model(id: String) -> Node3D:
	var d: Dictionary = ItemDB.get_item(id)
	var path := str(d.get("model", ""))
	if path == "":
		return null
	var length := float(d.get("length", 0.4))
	var m: Node3D = load("res://scripts/world/model_util.gd").load_fit(path, length)
	if m == null:
		return null
	if str(d.get("material", "")) != "":
		preload("res://scripts/world/pickup_visuals.gd").apply_material(m, str(d["material"]))
	var holder := Node3D.new()
	holder.name = "HeldTool"
	var tilt := Node3D.new()
	tilt.rotation_degrees = Vector3(-55.0, 0.0, 0.0)   # model +Y (handle) -> forward and up
	holder.add_child(tilt)
	tilt.add_child(m)
	m.position = Vector3(0.0, -length * 0.18, 0.0)   # the fist closes on the lower handle, not the very end
	var k := 1.0 / PlayerModel.GUN_SCALE
	tilt.scale = Vector3(k, k, k)
	return holder


# ================================================================== HUD (minimal; the full UI lives in scenes/ui)

func _build_hud() -> void:
	_hud = CanvasLayer.new()
	_hud.name = "PlayerHUD"
	add_child(_hud)
	_hurt_rect = ColorRect.new()
	_hurt_rect.color = Color(0.8, 0.0, 0.0, 0.0)
	_hurt_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hurt_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	_hud.add_child(_hurt_rect)
	_crosshair = preload("res://scripts/ui/crosshair.gd").new()
	_crosshair.name = "Crosshair"
	_crosshair.set("weapons", weapons)
	_hud.add_child(_crosshair)
	# Vitals, weapon and ammo are drawn by the Hud autoload (scripts/ui/hud.gd), not here.
	_prompt_panel = PanelContainer.new()
	_prompt_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_prompt_panel.visible = false
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0, 0, 0, 0.6)
	sb.set_corner_radius_all(6)
	sb.content_margin_left = 14
	sb.content_margin_right = 14
	sb.content_margin_top = 6
	sb.content_margin_bottom = 6
	_prompt_panel.add_theme_stylebox_override("panel", sb)
	# Centred ~60 px under the crosshair at any window size: a full-width row anchored to the screen's vertical
	# centre that centres the panel horizontally (a CENTER preset + fixed position put it off-screen top-left).
	var prompt_row := HBoxContainer.new()
	prompt_row.name = "PromptRow"
	prompt_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	prompt_row.alignment = BoxContainer.ALIGNMENT_CENTER
	prompt_row.anchor_left = 0.0
	prompt_row.anchor_right = 1.0
	prompt_row.anchor_top = 0.5
	prompt_row.anchor_bottom = 0.5
	prompt_row.offset_top = 48.0
	prompt_row.offset_bottom = 100.0
	_hud.add_child(prompt_row)
	_prompt_panel.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	prompt_row.add_child(_prompt_panel)
	_lbl_prompt = Label.new()
	_lbl_prompt.add_theme_font_size_override("font_size", 26)
	_lbl_prompt.add_theme_color_override("font_outline_color", Color.BLACK)
	_lbl_prompt.add_theme_constant_override("outline_size", 6)
	_lbl_prompt.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.8))
	_lbl_prompt.add_theme_constant_override("shadow_offset_x", 2)
	_lbl_prompt.add_theme_constant_override("shadow_offset_y", 2)
	_lbl_prompt.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_lbl_prompt.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_prompt_panel.add_child(_lbl_prompt)
	_lbl_dead = _make_label("YOU DIED", Control.PRESET_CENTER, 56)
	_lbl_dead.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_lbl_dead.position = Vector2(-220, -80)
	_lbl_dead.size = Vector2(440, 90)
	_lbl_dead.modulate = Color(0.8, 0.1, 0.1)
	_lbl_dead.visible = false


func _make_label(text: String, preset: int, font_size: int) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_outline_color", Color.BLACK)
	l.add_theme_constant_override("outline_size", 4)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hud.add_child(l)
	l.set_anchors_preset(preset as Control.LayoutPreset)
	return l


func _refresh_hud() -> void:
	if _crosshair == null:
		return
	_crosshair.visible = not is_dead and vehicle == null   # no gun crosshair while seated in a vehicle
	_crosshair.set("aiming", weapons.aiming)


func _on_hit_confirmed(headshot: bool) -> void:
	if _crosshair:
		_crosshair.modulate = Color(1, 0.2, 0.2) if headshot else Color(1, 0.9, 0.5)
		get_tree().create_timer(0.12).timeout.connect(func() -> void:
			if is_instance_valid(_crosshair):
				_crosshair.modulate = Color.WHITE)


func get_hud_state() -> Dictionary:
	return {
		"health": health, "stamina": stamina, "hunger": hunger, "thirst": thirst,
		"dead": is_dead, "inventory": inventory.duplicate(), "weapon": weapons.status(),
	}

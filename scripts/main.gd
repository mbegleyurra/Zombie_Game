extends Node3D
## Entry scene for Dead Acres. Loads the baked world (scenes/world/world_baked.tscn via world_builder.gd) and spawns
## the local player. Command line (after "--"): --no-player skips the local player. --seed=N is still accepted and
## kept as the session seed, but it no longer changes the world: every peer loads the same baked scenes.
##
## Public API:
##   build_world(seed)               loads the baked world (done automatically in _ready; seed is ignored)
##   spawn_player(slot, peer_id)     instances res://scenes/player/player.tscn (or a fallback camera), returns the node
## Nodes in group "spawner" that implement on_world_ready(world, main) are called once the world exists.
## Signal: world_ready(world)

signal world_ready(world)

const WORLD_SCENE := "res://scenes/world/world.tscn"
const PLAYER_SCENE := "res://scenes/player/player.tscn"
const FallbackCamera = preload("res://scripts/world/fallback_camera.gd")
const SPAWNER_SCRIPT := "res://scripts/zombies/spawner.gd"
const SOLO_SEED := 20260101
const ItemDB := preload("res://scripts/world/item_db.gd")

@export var world_seed: int = 20260101
@export var spawn_local_player: bool = true

var world: Node3D
var players: Node3D
var local_player: Node = null
var spawner: Node = null


func _ready() -> void:
	add_to_group("main_world")
	for arg in OS.get_cmdline_args() + OS.get_cmdline_user_args():
		if arg.begins_with("--seed="):
			world_seed = int(arg.substr(7))
		elif arg == "--no-player":
			spawn_local_player = false
	var net := _net()
	var net_active: bool = net != null and bool(net.active)
	if net_active and int(net.world_seed) != 0:
		world_seed = int(net.world_seed)
	players = Node3D.new()
	players.name = "Players"
	add_child(players)
	build_world(world_seed)
	if net_active:
		# Net spawns every player (host included); place them on the world's spawn points.
		net.spawn_position_provider = Callable(self, "_net_spawn_position")
	elif spawn_local_player:
		local_player = spawn_player(0, 1)
	_add_spawner()
	if net_active:
		net.notify_scene_ready.call_deferred()   # host starts replicating zombies to us only now
	_notify_spawners.call_deferred()
	world_ready.emit(world)


func _exit_tree() -> void:
	var net := _net()
	if net != null and net.spawn_position_provider == Callable(self, "_net_spawn_position"):
		net.spawn_position_provider = Callable()


func _net() -> Node:
	return get_node_or_null("/root/Net")


func _net_spawn_position(peer_id: int) -> Vector3:
	var net := _net()
	var slot: int = net.spawn_slot_for(peer_id) if net != null else peer_id % 4
	# our own player starts at its character's home (other peers' players move there through their PlayerSync)
	if net != null and peer_id == int(net.local_id()) and world.has_method("character_spawn_point"):
		return world.character_spawn_point(net.local_character(), slot)
	return world.get_spawn_point(slot)


## Zombie spawner. Present on every peer (its MultiplayerSpawner needs the same path
## everywhere); only the multiplayer server actually spawns.
const WORLD3_POPULATION := 500


func _add_spawner() -> void:
	spawner = (load(SPAWNER_SCRIPT) as GDScript).new()
	spawner.name = "Spawner"
	# Dead Acres 3: most of its population starts indoors (spawner INDOOR_SHARE). 500 measured fine; 1000 cost a big
	# fight about 2x the CPU of 500 (tests/p_population_scale.gd), so the town holds 500.
	if world != null and int(world.get("world_id")) == 3 and int(spawner.get("population_override")) < 0:
		spawner.set("population_override", WORLD3_POPULATION)
	add_child(spawner)


## Legacy hook: hands planks / scrap to the LOCAL player as real inventory items (Building.give). Pickups no longer
## call this: the picked-up stack itself is the building material.
func give_materials(item: String, n: int) -> void:
	var net := _net()
	if net == null or not net.active or n <= 0:
		return
	var b := get_node_or_null("/root/Building")
	if b != null:
		b.give(item, n)


## World pickups taken on this peer (whole or partly) are mirrored on every other peer, so the same pile cannot be
## picked up twice and a partial pickup leaves the same remainder everywhere. Dropped items (ids >= DYN_LOOT_BASE)
## exist only on the dropping peer and are not mirrored.
const DYN_LOOT_BASE := 1000000


func _wire_loot_sync() -> void:
	if world == null:
		return
	if world.has_signal("loot_picked_up") and not world.loot_picked_up.is_connected(_on_loot_picked):
		world.loot_picked_up.connect(_on_loot_picked)
	if world.has_signal("loot_count_changed") and not world.loot_count_changed.is_connected(_on_loot_count):
		world.loot_count_changed.connect(_on_loot_count)


func _on_loot_picked(loot_id: int, _by) -> void:
	_send_loot_count(loot_id, "", 0)


func _on_loot_count(loot_id: int, count: int, _by) -> void:
	var n = world.get_loot(loot_id) if world.has_method("get_loot") else null
	_send_loot_count(loot_id, str(n.get("item_id")) if n != null else "", count)


func _send_loot_count(loot_id: int, item_id: String, count: int) -> void:
	var net := _net()
	if loot_id < 0 or loot_id >= DYN_LOOT_BASE or net == null or not net.active or multiplayer.get_peers().is_empty():
		return
	_rpc_loot_count.rpc(loot_id, item_id, count)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_loot_count(loot_id: int, item_id: String, count: int) -> void:
	if world == null or loot_id < 0 or loot_id >= DYN_LOOT_BASE:
		return
	if count <= 0:
		if world.has_method("apply_loot_removed"):
			world.apply_loot_removed(loot_id)
	elif world.has_method("apply_loot_count"):
		world.apply_loot_count(loot_id, item_id, count)


func build_world(p_seed: int) -> void:
	world_seed = p_seed
	var packed: PackedScene = load(WORLD_SCENE)
	world = packed.instantiate()
	world.name = "World"
	# Net.world_id: 3 = Dead Acres 3, 2 = Dead Acres 2, 1 = classic (menu choice / --world=N; clients get the host's choice)
	var net := _net()
	var wid: int = int(net.world_id) if net != null and "world_id" in net else 1
	if wid == 2 and "baked_scene" in world:
		world.baked_scene = world.WORLD2_SCENE
	elif wid == 3 and "baked_scene" in world:
		world.baked_scene = world.WORLD3_SCENE
	add_child(world)
	world.build(world_seed)
	_wire_loot_sync()


func spawn_player(slot: int = 0, peer_id: int = 1) -> Node:
	var net := _net()
	var pos: Vector3 = world.character_spawn_point(net.local_character(), slot) \
		if net != null and world.has_method("character_spawn_point") else world.get_spawn_point(slot)
	var node: Node = null
	if ResourceLoader.exists(PLAYER_SCENE):
		var packed = load(PLAYER_SCENE)
		if packed is PackedScene:
			node = packed.instantiate()
	var fallback := false
	if node == null:
		node = FallbackCamera.new()
		fallback = true
	node.name = "Player_%d" % peer_id
	players.add_child(node)
	if node is Node3D:
		(node as Node3D).global_position = pos + (Vector3(0, 6, 0) if fallback else Vector3.ZERO)
	print("[Main] spawned %s at %s (%s)" % [node.name, pos, "fallback camera" if fallback else "player scene"])
	return node


func _notify_spawners() -> void:
	for n in get_tree().get_nodes_in_group("spawner"):
		if n.has_method("on_world_ready"):
			n.on_world_ready(world, self)

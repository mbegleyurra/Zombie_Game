class_name SkeletonSpawner
extends Node
## Spawns KayKit skeletons. Normally created by ZombieSpawner._ready as its child
## "SkeletonSpawner" (so the node path is identical on every peer); it can also be added
## standalone. Only the multiplayer server spawns.
##
## Dungeon guards only, a fixed set: any Node3D in group "dungeon_skeleton_spawn" with meta "type" = warrior /
## minion / rogue / mage gets ONE skeleton of that type at its position the first time a living player is within
## ACTIVATE_DIST (40 m). The marker is tagged with meta "skeleton_spawned" and never spawns again, so a killed guard
## stays dead (the classic world's dungeon has 13 markers; Dead Acres 2 has none). There is no open-world /
## timed / refill spawning (owner: "remove the skeletons from the open worlds", "no continuous spawning").
##
## API: spawn_skeleton_at(pos, type) -> SkeletonEnemy, poll_markers() -> int, pick_type(),
##      alive_count(), kill_all(), signals skeleton_spawned(s) / skeleton_killed(s)

signal skeleton_spawned(s: SkeletonEnemy)
signal skeleton_killed(s: SkeletonEnemy)

const SCENE := "res://scenes/zombies/skeleton.tscn"
const MARKER_GROUP := "dungeon_skeleton_spawn"
const ACTIVATE_DIST := 40.0
const SpawnMarkers = preload("res://scripts/world/spawn_markers.gd")

@export var enabled: bool = true

var container: Node
var night_factor: float = 0.0
var kills: int = 0
var _seq: int = 0                 ## deterministic round-robin counter; no random draws
var _last_row: Array = []         ## authored row [x, z, yaw, roll, variant_seed] for the next skeleton
var _mp_spawner: MultiplayerSpawner
var _packed: PackedScene
var _marker_timer: float = 0.5


func _ready() -> void:
	add_to_group("skeleton_spawner")
	if container != null:
		return
	_packed = load(SCENE) as PackedScene
	if _packed == null:
		push_error("SkeletonSpawner: cannot load " + SCENE)
	container = Node.new()
	container.name = "SkeletonContainer"
	add_child(container)
	_mp_spawner = MultiplayerSpawner.new()
	_mp_spawner.name = "SkeletonMP"
	add_child(_mp_spawner)
	_mp_spawner.spawn_path = NodePath("../SkeletonContainer")
	_mp_spawner.add_spawnable_scene(SCENE)
	var net := get_node_or_null("/root/Net")
	if net != null:
		net.peer_scene_ready.connect(_on_peer_scene_ready)


func _gate_visibility(s: SkeletonEnemy) -> void:
	var sync := s.get_node_or_null("ZombieSync") as MultiplayerSynchronizer
	var net := get_node_or_null("/root/Net")
	if sync == null or net == null:
		return
	sync.public_visibility = false
	for id in net.scene_ready_peers:
		sync.set_visibility_for(id, true)


func _on_peer_scene_ready(id: int) -> void:
	if container == null or not multiplayer.is_server():
		return
	for c in container.get_children():
		var sync := c.get_node_or_null("ZombieSync") as MultiplayerSynchronizer
		if sync != null:
			sync.set_visibility_for(id, true)


func alive_count(include_guards: bool = true) -> int:
	var n := 0
	if container == null:
		return 0
	for c in container.get_children():
		var s := c as SkeletonEnemy
		if s != null and s.state_id != Zombie.State.DEAD and (include_guards or not s.guard):
			n += 1
	return n


func kill_all() -> void:
	if container == null or not multiplayer.is_server():
		return
	for c in container.get_children():
		c.queue_free()


func _physics_process(delta: float) -> void:
	if not enabled or container == null or not multiplayer.is_server():
		return
	var zs := get_parent()
	if zs != null and "night_factor" in zs:
		night_factor = float(zs.get("night_factor"))
	_marker_timer -= delta
	if _marker_timer <= 0.0:
		_marker_timer = 1.0
		poll_markers()


func _alive_players() -> Array[Player]:
	var out: Array[Player] = []
	for n in get_tree().get_nodes_in_group("players"):
		var p := n as Player
		if p != null and not p.is_dead:
			out.append(p)
	return out


## The authored row for the next skeleton: the one just picked, else the next skeleton_spawn marker in index order.
func _row() -> Array:
	if _last_row.is_empty():
		var rows: Array = []
		var zs := get_parent()
		if zs != null and zs.has_method("spawn_rows"):
			rows = zs.call("spawn_rows", "SKELETON_SPAWNS")
		elif is_inside_tree():
			rows = SpawnMarkers.rows(get_tree(), "SKELETON_SPAWNS")
		if rows.is_empty():
			_last_row = [0.0, 0.0, 0.0, 0.5, 1]
		else:
			_last_row = rows[_seq % rows.size()]
			_seq += 1
	return _last_row


## Open-world type from the authored row's roll: mostly melee, mages are the rarest.
func pick_type(roll: float = -1.0) -> String:
	var r: float = roll if roll >= 0.0 else float(_row()[3])
	if r < 0.35:
		return "warrior"
	if r < 0.7:
		return "minion"
	if r < 0.9:
		return "rogue"
	return "mage"


## Server only. `type_name` is warrior / minion / rogue / mage (unknown -> warrior).
func spawn_skeleton_at(pos: Vector3, type_name: String = "warrior", yaw: float = NAN) -> SkeletonEnemy:
	if not multiplayer.is_server() or _packed == null or container == null:
		return null
	var s := _packed.instantiate() as SkeletonEnemy
	s.kind = SkeletonEnemy.kind_for_type(type_name)
	s.night_mult = night_factor
	var row: Array = _row()
	_last_row = []
	s.variant_seed = int(row[4])
	s.position = pos
	s.rotation.y = float(row[2]) if is_nan(yaw) else yaw
	container.add_child(s, true)
	_gate_visibility(s)
	s.died.connect(_on_skeleton_died)
	skeleton_spawned.emit(s)
	return s


## Spawns the skeleton for every marker that has a living player within ACTIVATE_DIST.
## Returns how many were spawned. Runs once a second from _physics_process.
func poll_markers() -> int:
	if not multiplayer.is_server() or container == null:
		return 0
	var players := _alive_players()
	if players.is_empty():
		return 0
	var made := 0
	for n in get_tree().get_nodes_in_group(MARKER_GROUP):
		var m := n as Node3D
		if m == null or not m.is_inside_tree() or m.has_meta("skeleton_spawned"):
			continue
		var pos := m.global_position
		var near := false
		for p in players:
			if p.global_position.distance_to(pos) <= ACTIVATE_DIST:
				near = true
				break
		if not near:
			continue
		var s := spawn_skeleton_at(pos + Vector3.UP * 0.05, str(m.get_meta("type", "warrior")), m.global_rotation.y)
		if s == null:
			continue
		s.guard = true
		m.set_meta("skeleton_spawned", true)
		m.set_meta("skeleton", s)
		made += 1
	return made


func _on_skeleton_died(s: Zombie) -> void:
	kills += 1
	skeleton_killed.emit(s as SkeletonEnemy)

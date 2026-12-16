class_name ZombieSpawner
extends Node
## Zombie population. Add ONE node with this script to the world scene (main.gd creates it as Main/Spawner, same
## path on every peer). It joins group "spawner"; only the multiplayer server creates zombies. Zombies live under a
## child container that a MultiplayerSpawner replicates to clients.
##
## FIXED POPULATION (owner: "a set number of zombies spread out throughout the map and no continuous spawning"):
##   - Once per world load (main.gd -> on_world_ready), the server places POPULATION[world_id] zombies on the world's
##     baked zombie spawn markers (scenes/world2/baked/markers.tscn `ZombieSpawns`, scenes/world/baked/markers.tscn),
##     every SPREAD_CELL area getting its share of the population in proportion to its markers (the markers are
##     spread over every zone: dense downtown, sparser in the fields), skipping every marker within
##     SAFE_SPAWN_RADIUS of a player spawn point.
##   - Nothing ever adds zombies afterwards: no timer, no nightfall horde, no refill, no despawn-and-replace. Killed
##     zombies stay dead (corpse handling unchanged), so alive_count() only goes down. The only other source is an
##     explicit spawn_zombie_at() call (dev mode F9 / dev panel, tests).
##   - Dormancy instead of despawning (see the dormancy section): zombies within ACTIVE_DIST of a player, and any
##     zombie that is chasing / investigating / hurt, run their full AI. Calm ones farther away FREEZE (no AI or
##     animation, still drawn and shootable) and beyond HIDE_DIST they are also hidden and leave the physics space.
##     They wake when a player comes within ACTIVE_DIST, when hit, or when they hear a siren / gunshot, with their
##     position, health and lost limbs untouched. Clients run the same tiers around their own player.
##   - Night makes zombies faster / sharper (Zombie.night_mult is updated live on every zombie); it never adds any.
##
## Night factor: read from a node in group "daynight" (or "day_night") that offers get_night_factor() -> 0..1, a
## `night_factor` property, get_darkness() or is_night(). Otherwise call set_night_factor(f) yourself.
##
## Public API:
##   on_world_ready(world, main), populate(world) -> int, population_target(world_id) -> int,
##   set_night_factor(f), spawn_zombie_at(pos, runner, kind=-1) -> Zombie, pick_kind(), alive_count(),
##   is_dormant(z), is_hidden(z), tier_of(z), set_tier(z, t), dormant_count(), hidden_count(), update_dormancy(),
##   kill_all(),
##   signals zombie_spawned(z), zombie_killed(z), population_placed(count)

signal zombie_spawned(z: Zombie)
signal zombie_killed(z: Zombie)
signal population_placed(count: int)

const ZOMBIE_SCENE := "res://scenes/zombies/zombie.tscn"
const MASK_WORLD := 1
const SpawnMarkers = preload("res://scripts/world/spawn_markers.gd")

## ---- THE POPULATION SETTING: zombies placed at world start, per world (world_id 1 = classic, 2 = Dead Acres 2).
## World 2 has 300 zombie markers (299 usable: ~101 downtown, ~87 suburbs, ~111 farmland incl. woods), the classic
## world 253 (247 usable; 6 lie inside SAFE_SPAWN_RADIUS of the spawn). Values above the usable count are capped to it.
## Change the number here; change WHERE they stand by editing the worlds' zombie spawn markers.
const POPULATION := {1: 200, 2: 400}   # world2: 960 m map (was 220 on the 640 m map)
const SAFE_SPAWN_RADIUS := 45.0   ## no zombie is placed within this many metres of any player spawn point
## ---- INDOORS (worlds with furnished buildings: Dead Acres 2 / 3). Most of the population starts inside: shuffling
## about the ground-floor rooms of houses, shops, offices, the police station, ... and dressed for the place (cops in
## the police station, chefs in restaurant kitchens, farmers in overalls out in the country; see THEMES). They stay
## in their room until something disturbs them, then walk out through the doors (Zombie.exit_path).
const INDOOR_SHARE := 0.72        ## share of the population placed inside buildings (the rest on the outdoor markers)
const INDOOR_SAFE_RADIUS := 25.0  ## indoors (behind walls) zombies may start this close to a player spawn
const ROOM_AREA_PER_ZOMBIE := 12.0 ## a room holds one zombie per this many m2 of floor (at most ROOM_MAX)
const ROOM_MAX := 5
const SKIP_ROOMS := ["stairwell", "bank_vault"]
## Which zombies are found where: [location_type or room kind prefix, models]. First match wins; room kinds are
## checked before the building's location type. Kinds whose pool lacks every listed model (runners) fall back to walkers.
const THEMES := [
	["police", ["zombie_cop"]],
	["commercial_kitchen", ["zombie_chef", "zombie_chef", "zombie_butcher"]],
	["diner", ["zombie_chef", "zombie_red_dress", "zombie_grocer", "zombie_rotten_suit"]],
	["grocery", ["zombie_grocer", "zombie_grocer", "zombie_butcher", "zombie_yellow_hoodie", "zombie_red_dress"]],
	["gas_shop", ["zombie_grocer", "zombie_red_hoodie", "zombie_ragged"]],
	["liquor_store", ["zombie_grocer", "zombie_ragged"]],
	["kiosk", ["zombie_grocer"]],
	["hardware_store", ["zombie_grocer", "zombie_overalls"]],
	["bookstore", ["zombie_grocer", "zombie_green_sweater"]],
	["office", ["zombie_office_clerk", "zombie_office_clerk", "zombie_rotten_suit"]],
	["warehouse_office", ["zombie_office_clerk"]],
	["bank", ["zombie_office_clerk", "zombie_rotten_suit"]],
	["townhall", ["zombie_office_clerk", "zombie_rotten_suit"]],
	["church", ["zombie_rotten_suit", "zombie_red_dress", "zombie_bathrobe"]],
	["hospital", ["zombie_bathrobe", "zombie_bathrobe", "zombie_ragged", "zombie_office_clerk"]],
	["staff_room", ["zombie_office_clerk", "zombie_bathrobe"]],
	["hotel_room", ["zombie_bathrobe", "zombie_rotten_suit", "zombie_red_dress"]],
	["hotel", ["zombie_rotten_suit", "zombie_office_clerk", "zombie_red_dress"]],
	["fire", ["zombie_ragged", "zombie_overalls"]],
	["warehouse", ["zombie_overalls", "zombie_ragged", "zombie_red_hoodie"]],
	["garage", ["zombie_overalls", "zombie_ragged", "zombie_red_hoodie"]],
	["barn", ["zombie_overalls"]],
	["machine_shed", ["zombie_overalls"]],
	["farmhouse", ["zombie_overalls", "zombie_overalls", "zombie_overalls", "zombie_bathrobe", "zombie_green_sweater"]],
	["trailer", ["zombie_ragged", "zombie_overalls", "zombie_red_hoodie", "zombie_bathrobe"]],
	["house_bedroom", ["zombie_bathrobe", "zombie_red_dress", "zombie_green_sweater", "zombie_yellow_hoodie"]],
	["apartment_bedroom", ["zombie_bathrobe", "zombie_red_dress", "zombie_ragged"]],
	["house", ["zombie_green_sweater", "zombie_yellow_hoodie", "zombie_red_hoodie", "zombie_red_dress", "zombie_bathrobe", "zombie_ragged"]],
	["apartment", ["zombie_ragged", "zombie_red_hoodie", "zombie_bathrobe", "zombie_yellow_hoodie", "zombie_green_sweater"]],
	["shops", ["zombie_grocer", "zombie_yellow_hoodie", "zombie_red_dress", "zombie_office_clerk"]],
]
## Outdoors away from town (no non-farm building within COUNTRY_DIST): farm hands.
const COUNTRY_MODELS := ["zombie_overalls", "zombie_overalls", "zombie_overalls", "zombie_ragged", "zombie_red_hoodie"]
const COUNTRY_DIST := 90.0
## Homes: filled after the public places (see _indoor_slots).
const HOMES := ["house", "garage", "apartments", "trailer", "farmhouse", "barn"]
const SPREAD_CELL := 60.0         ## populate(): cell size of the per-area share (see _pick_spread)
## Night factor used for the population's variant mix (pick_kind): 0 = day mix (5 % runners), 1 = night mix.
const POPULATION_MIX := 0.35
## Dormancy distances (see the dormancy section): full AI only near players, so ~250 zombies cost about what the old
## spawner's 20-40 live zombies did.
const ACTIVE_DIST := 70.0         ## every zombie within this of a player is awake (full AI)
const FREEZE_DIST := 85.0         ## a calm zombie farther than this from every player freezes (drawn, no AI)
const SHOW_DIST := 135.0          ## a hidden zombie closer than this is drawn again (frozen)
const HIDE_DIST := 150.0          ## a calm zombie farther than this is hidden and leaves the physics space
const DORMANCY_TICK := 0.25       ## seconds between dormancy passes
const AWAKE_SYNC_INTERVAL := 0.05 ## ZombieSync.replication_interval of an awake zombie (zombie.gd's value)
const DORMANT_SYNC_INTERVAL := 4.0
const REVEAL_PER_TICK := 4        ## zombies replicated per physics tick to a joining peer
const REVEAL_WINDOW := 6          ## ... and at most this many beyond what the peer has acknowledged building
const REVEAL_STALL_MS := 3000

## Gates the start population only (false before on_world_ready -> no zombies are placed). There is no other
## spawning left to switch off.
@export var enabled: bool = true
@export var dormancy_enabled: bool = true
## Overrides POPULATION for this spawner when >= 0 (tests).
@export var population_override: int = -1
## Zombies the last populate() placed inside buildings.
var indoor_count: int = 0

var night_factor: float = 0.0
var container: Node
var skeletons: Node   ## SkeletonSpawner child (dungeon guards in the classic world)
var populated: bool = false        ## the start population was placed (once per world load)
var initial_population: int = 0    ## how many zombies the start population placed
var spawned_total: int = 0         ## every zombie this spawner ever created (population + explicit spawns)
var kills: int = 0
var _mp_spawner: MultiplayerSpawner
var _packed: PackedScene
var _night_poll: float = 0.0
var _dorm_timer: float = 0.0
var _seq: int = 0                 ## deterministic round-robin counter; no random draws
var _last_row: Array = []         ## authored row [x, z, yaw, roll, variant_seed, y] for the next spawn
var _rows: Dictionary = {}        ## section -> rows read from the baked spawn markers (cached once non-empty)
var _reveal_queue: Dictionary = {} ## peer id -> zombies not yet replicated to that late joiner
var _revealed: Dictionary = {}     ## peer id -> zombies revealed to it by the stream so far
var _acked: Dictionary = {}        ## peer id -> zombies it reported built (_rpc_reveal_ack)
var _ack_ms: Dictionary = {}       ## peer id -> time of its last acknowledgement
var _received_total: int = 0       ## client: zombies received from the host so far
var _ack_dirty: bool = false


func _ready() -> void:
	add_to_group("spawner")
	if container != null:
		return   # already built: safe against a second _ready / re-parenting
	_packed = load(ZOMBIE_SCENE) as PackedScene
	if _packed == null:
		push_error("ZombieSpawner: cannot load " + ZOMBIE_SCENE)
	container = Node.new()
	container.name = "ZombieContainer"
	add_child(container)
	container.child_entered_tree.connect(_on_zombie_entered)
	_mp_spawner = MultiplayerSpawner.new()
	_mp_spawner.name = "ZombieMP"
	add_child(_mp_spawner)
	_mp_spawner.spawn_path = NodePath("../ZombieContainer")
	_mp_spawner.add_spawnable_scene(ZOMBIE_SCENE)
	var net := get_node_or_null("/root/Net")
	if net != null:
		net.peer_scene_ready.connect(_on_peer_scene_ready)
	skeletons = SkeletonSpawner.new()
	skeletons.name = "SkeletonSpawner"   # child of this node: same path on every peer
	add_child(skeletons)


## Zombies are hidden from every peer until that peer reports its main scene is built
## (Net.peer_scene_ready); otherwise the spawn packet hits a missing Main/Spawner/ZombieMP.
func _gate_visibility(z: Zombie) -> void:
	var sync := z.get_node_or_null("ZombieSync") as MultiplayerSynchronizer
	var net := get_node_or_null("/root/Net")
	if sync == null or net == null:
		return
	sync.public_visibility = false
	for id in net.scene_ready_peers:
		sync.set_visibility_for(id, true)


## A late joiner gets every zombie that still exists (awake or dormant), so it sees the same remaining population.
## Streamed nearest-first and flow-controlled: at most REVEAL_WINDOW zombies are in flight to that peer beyond what it
## has acknowledged building (_rpc_reveal_ack), REVEAL_PER_TICK per physics tick. 200+ spawns in one burst make the
## joiner build every zombie in one multi-second frame (and can make ENet drop the connection).
func _on_peer_scene_ready(id: int) -> void:
	if container == null or not multiplayer.is_server():
		return
	var net := get_node_or_null("/root/Net")
	var from := Vector3.ZERO
	var pl = net.players.get(id) if net != null and "players" in net else null
	if pl is Node3D and is_instance_valid(pl):
		from = (pl as Node3D).global_position
	elif not _alive_players().is_empty():
		from = _alive_players()[0].global_position
	var zs: Array = container.get_children()
	zs.sort_custom(func(a: Node, b: Node) -> bool:
		return (a as Node3D).global_position.distance_squared_to(from) < (b as Node3D).global_position.distance_squared_to(from))
	_reveal_queue[id] = zs
	_revealed[id] = 0
	_acked[id] = 0
	_ack_ms[id] = Time.get_ticks_msec()


func _reveal_step() -> void:
	if _reveal_queue.is_empty():
		return
	var net := get_node_or_null("/root/Net")
	var now := Time.get_ticks_msec()
	for id in _reveal_queue.keys():
		if net != null and "scene_ready_peers" in net and not (net.scene_ready_peers as Array).has(id):
			_end_reveal(id)   # left again
			continue
		var allowed: int = int(_acked[id]) + REVEAL_WINDOW - int(_revealed[id])
		if allowed <= 0 and now - int(_ack_ms[id]) > REVEAL_STALL_MS:
			allowed = REVEAL_WINDOW   # no acknowledgement for a while: keep going slowly, never stall for good
			_ack_ms[id] = now
		var q: Array = _reveal_queue[id]
		var n := 0
		while not q.is_empty() and n < mini(allowed, REVEAL_PER_TICK):
			var z = q.pop_front()
			if not is_instance_valid(z) or (z as Node).is_queued_for_deletion():
				continue
			var sync := (z as Node).get_node_or_null("ZombieSync") as MultiplayerSynchronizer
			if sync != null:
				sync.set_visibility_for(id, true)
				n += 1
		_revealed[id] = int(_revealed[id]) + n
		if q.is_empty():
			_end_reveal(id)


func _end_reveal(id: int) -> void:
	_reveal_queue.erase(id)
	_revealed.erase(id)
	_acked.erase(id)
	_ack_ms.erase(id)


## Client -> host: how many zombies this peer has received (built) so far.
@rpc("any_peer", "call_remote", "reliable")
func _rpc_reveal_ack(total: int) -> void:
	if not multiplayer.is_server():
		return
	var id := multiplayer.get_remote_sender_id()
	if _acked.has(id):
		_acked[id] = maxi(int(_acked[id]), total)
		_ack_ms[id] = Time.get_ticks_msec()


## True while the population is still being streamed to peer `id` (tests).
func revealing(id: int) -> bool:
	return _reveal_queue.has(id)


func set_night_factor(f: float) -> void:
	night_factor = clampf(f, 0.0, 1.0)
	_apply_night()


func alive_count() -> int:
	var n := 0
	if container == null:
		return 0
	for c in container.get_children():
		var z := c as Zombie
		if z != null and z.state_id != Zombie.State.DEAD and not z.is_queued_for_deletion():
			n += 1
	return n


## Explicit removal of every zombie (dev mode "kill all", tests). Never refilled.
func kill_all() -> void:
	if container == null or not multiplayer.is_server():
		return
	for c in container.get_children():
		c.queue_free()
	if skeletons != null:
		skeletons.call("kill_all")


# ================================================================== start population

## World size -> zombies to place (POPULATION, or population_override when set).
func population_target(world_id: int) -> int:
	if population_override >= 0:
		return population_override
	return int(POPULATION.get(world_id, POPULATION[1]))


## main.gd calls this once the world exists (deferred, every peer). The server places the start population once.
func on_world_ready(world: Node, _main: Node = null) -> void:
	if populated or not enabled or not multiplayer.is_server() or world == null:
		return
	populated = true
	# let the world's static colliders reach the physics space before the ground rays
	await get_tree().physics_frame
	await get_tree().physics_frame
	if is_inside_tree() and is_instance_valid(world):
		populate(world)


## Player spawn points of `world` (all slots).
func _spawn_points(world: Node) -> Array:
	var out: Array = []
	if world != null and world.has_method("get_spawn_point"):
		for i in 8:
			var p: Vector3 = world.call("get_spawn_point", i)
			if not out.has(p):
				out.append(p)
	if world != null and world.has_method("character_spawn_points"):   # every playable character's home spawn
		for p in world.call("character_spawn_points"):
			if not out.has(p):
				out.append(p)
	return out


## Places the start population on the baked markers; returns how many zombies it placed. Server only.
## Deterministic: the same markers on every run (spread per area in proportion to the markers, see _pick_spread).
func populate(world: Node) -> int:
	if not multiplayer.is_server() or container == null:
		return 0
	populated = true
	var t0 := Time.get_ticks_msec()
	var wid: int = int(world.get("world_id")) if world != null and "world_id" in world else 1
	var want := population_target(wid)
	var spawns := _spawn_points(world)
	var cands: Array = []
	for row in spawn_rows("ZOMBIE_SPAWNS"):
		var ok := true
		for s in spawns:
			if Vector2((s as Vector3).x, (s as Vector3).z).distance_to(Vector2(float(row[0]), float(row[1]))) < SAFE_SPAWN_RADIUS:
				ok = false
				break
		if ok:
			cands.append(row)
	var space := (world as Node3D).get_world_3d().direct_space_state if world is Node3D else null
	var anchors := _dormancy_anchors()
	for s in spawns:
		anchors.append(s)
	var made := 0
	# indoors first: most of the town's dead are still where they turned
	var blds := _buildings(world)
	var slots: Array = _indoor_slots(blds, space, spawns, want) if not blds.is_empty() else []
	if want > cands.size() + slots.size():
		push_warning("ZombieSpawner: population %d > %d usable spots in world %d (%d markers + %d indoors); placing %d" % [
			want, cands.size() + slots.size(), wid, cands.size(), slots.size(), cands.size() + slots.size()])
		want = cands.size() + slots.size()
	var n_in := mini(int(round(float(want) * INDOOR_SHARE)), slots.size()) if not blds.is_empty() else 0
	n_in = maxi(n_in, want - cands.size())   # too few outdoor markers: the rest go indoors too
	n_in = mini(n_in, slots.size())
	indoor_count = 0
	for i in n_in:
		var sl: Dictionary = slots[i]
		var kind := _kind_for_roll(float(sl["roll"]), POPULATION_MIX)
		var ks := _themed(kind, sl["models"], int(sl["seed"]))
		_last_row = [sl["pos"].x, sl["pos"].z, float(sl["yaw"]), float(sl["roll"]), int(ks[1]), sl["pos"].y]
		var z := spawn_zombie_at(sl["pos"], false, int(ks[0]), anchors)
		if z != null:
			z.set_indoor(sl["room"], sl["path"], sl["box"])
			made += 1
			indoor_count += 1
	var country := _country_test(blds)
	for row in _pick_spread(cands, want - n_in):
		var kind := _kind_for_roll(float(row[3]), POPULATION_MIX)
		var r2: Array = (row as Array).duplicate()
		if not blds.is_empty() and country.call(float(row[0]), float(row[1])):
			var ks := _themed(kind, COUNTRY_MODELS, int(row[4]))
			kind = int(ks[0])
			r2[4] = int(ks[1])
		_last_row = r2
		var z := spawn_zombie_at(_ground_at(r2, world, space), false, kind, anchors)
		if z != null:
			made += 1
	initial_population = made
	print("[Spawner] world %d: placed a fixed population of %d zombies (%d indoors) in %d ms (%d dormant, %d of them hidden; %d markers usable, none within %.0f m of a player spawn)" % [
		wid, made, indoor_count, Time.get_ticks_msec() - t0, dormant_count(), hidden_count(), cands.size(), SAFE_SPAWN_RADIUS])
	population_placed.emit(made)
	return made


# ================================================================== indoors

## Building roots of a generated world (meta "rooms" / "footprint" / "entrances"), in tree order.
func _buildings(world: Node) -> Array:
	var out: Array = []
	if world == null:
		return out
	for n in world.find_children("*", "Node3D", true, false):
		if n.has_meta("rooms") and n.has_meta("footprint") and n.has_meta("entrances"):
			out.append(n)
	return out


## The models for a room: THEMES by room kind, then by the building's location type, else the default pools.
static func theme_models(location_type: String, room_kind: String) -> Array:
	for t in THEMES:
		if room_kind.begins_with(str(t[0])):
			return t[1]
	for t in THEMES:
		if location_type.begins_with(str(t[0])):
			return t[1]
	return []


## [kind, variant_seed] for a zombie of `kind` dressed as one of `models` (Zombie.model_name picks
## pool[variant_seed % pool.size()]). Runners only wear the lean runner models: a runner drawn an outfit that is
## not one becomes a walker in it. Bloaters and brutes keep their own model. Empty `models`: unchanged.
static func _themed(kind: int, models: Array, base_seed: int) -> Array:
	if models.is_empty() or kind == Zombie.KIND_BLOATER or kind == Zombie.KIND_BRUTE:
		return [kind, base_seed]
	var m: String = models[posmod(base_seed, models.size())]
	var k := kind
	if k == Zombie.KIND_RUNNER and not Zombie.RUNNER_MODELS.has(m):
		k = Zombie.KIND_WALKER   # the outfit of the place wins over the lean runner build
	var pool: Array[String] = Zombie.RUNNER_MODELS if k == Zombie.KIND_RUNNER else Zombie.WALKER_MODELS
	var idx := pool.find(m)
	if idx < 0:
		return [kind, base_seed]
	return [k, idx + pool.size() * (absi(base_seed) % 997)]


## Callable(x, z) -> bool: an outdoor spot out in the country (no town building within COUNTRY_DIST).
func _country_test(blds: Array) -> Callable:
	var town: Array = []
	for b in blds:
		var lt := str(b.get_meta("location_type", ""))
		if lt != "farmhouse" and lt != "barn" and lt != "garage" and lt != "trailer":
			var o: Vector3 = (b as Node3D).global_position
			town.append(Vector2(o.x, o.z))
	return func(x: float, z: float) -> bool:
		var p := Vector2(x, z)
		for t in town:
			if p.distance_squared_to(t) < COUNTRY_DIST * COUNTRY_DIST:
				return false
		return true


## Every indoor spot for up to `want` zombies, best first: one zombie per ground-floor room in a shuffled
## (deterministic) order, then a second in the rooms big enough for two, and so on. Each slot:
## {pos, yaw, roll, seed, room (world AABB of the floor), path (door points out), xf, fp, models}.
func _indoor_slots(blds: Array, space: PhysicsDirectSpaceState3D, spawns: Array, want: int) -> Array:
	var rooms: Array = []   # [order key, building, room dict, capacity, exit path]
	for b in blds:
		var bn := b as Node3D
		var xf := bn.global_transform
		var lt := str(bn.get_meta("location_type", ""))
		var paths := _exit_paths(bn)
		var rl: Array = bn.get_meta("rooms")
		var box := AABB()
		for r0 in rl:
			if int((r0 as Dictionary).get("f", 0)) == 0:
				var a0: AABB = xf * ((r0 as Dictionary)["aabb"] as AABB)
				box = a0 if box.size == Vector3.ZERO else box.merge(a0)
		box = box.grow(0.25)
		for ri in rl.size():
			var r: Dictionary = rl[ri]
			if int(r.get("f", 0)) != 0 or SKIP_ROOMS.has(str(r["kind"])) or not paths.has(ri):
				continue
			var wa: AABB = xf * (r["aabb"] as AABB)
			var area := wa.size.x * wa.size.z
			if wa.size.x < 1.6 or wa.size.z < 1.6:
				continue
			var c := wa.get_center()
			var near := false
			for s in spawns:
				if Vector2(c.x, c.z).distance_to(Vector2((s as Vector3).x, (s as Vector3).z)) < INDOOR_SAFE_RADIUS:
					near = true
					break
			if near:
				continue
			var cap := clampi(int(area / ROOM_AREA_PER_ZOMBIE), 1, ROOM_MAX)
			rooms.append({"b": bn, "r": r, "wa": wa, "cap": cap, "path": paths[ri], "lt": lt, "box": box,
				"public": not HOMES.has(lt), "key": "%s|%d" % [str(bn.get_path()), ri]})
	var out: Array = []
	var placed := {}   # room key -> Array of spots
	for k in ROOM_MAX:
		var pass_rooms: Array = []
		for rm in rooms:
			if int(rm["cap"]) > k:
				pass_rooms.append(rm)
		# first pass: every public place (police station, diners, shops, offices, ...) gets its staff before the homes
		pass_rooms.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			if k == 0 and bool(a["public"]) != bool(b["public"]):
				return bool(a["public"])
			return hash("%s#%d" % [a["key"], k]) < hash("%s#%d" % [b["key"], k]))
		for rm in pass_rooms:
			if out.size() >= want:
				return out
			var sl := _room_spot(rm, space, placed.get(rm["key"], []), k)
			if sl.is_empty():
				continue
			if not placed.has(rm["key"]):
				placed[rm["key"]] = []
			(placed[rm["key"]] as Array).append(sl["pos"])
			out.append(sl)
	return out


## A free floor spot in room `rm` (not inside furniture, not on another zombie), or {}.
func _room_spot(rm: Dictionary, space: PhysicsDirectSpaceState3D, taken: Array, k: int) -> Dictionary:
	var wa: AABB = rm["wa"]
	var rng := RandomNumberGenerator.new()
	rng.seed = hash("%s~%d" % [rm["key"], k])
	var fy := wa.position.y
	for _t in 14:
		var x := rng.randf_range(wa.position.x + 0.55, wa.end.x - 0.55)
		var z := rng.randf_range(wa.position.z + 0.55, wa.end.z - 0.55)
		var spot := Vector3(x, fy + 0.1, z)
		if space != null:
			var res := space.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(x, fy + 1.0, z), Vector3(x, fy - 0.8, z), MASK_WORLD))
			if res.is_empty() or absf((res["position"] as Vector3).y - fy) > 0.35:
				continue   # furniture (bed, counter) or no floor under the spot
			spot = (res["position"] as Vector3) + Vector3.UP * 0.1
			if not _clear(spot, space):
				continue
		var crowded := false
		for o in taken:
			if (o as Vector3).distance_to(spot) < 1.0:
				crowded = true
				break
		if crowded:
			continue
		var r: Dictionary = rm["r"]
		return {"pos": spot, "yaw": rng.randf() * TAU, "roll": rng.randf(), "seed": rng.randi() % 100000,
			"room": AABB(Vector3(wa.position.x, fy, wa.position.z), Vector3(wa.size.x, 2.0, wa.size.z)),
			"path": rm["path"], "box": rm["box"],
			"models": theme_models(str(rm["lt"]), str(r["kind"]))}
	return {}


## Ground-floor room index -> door points (world) leading out of the building from that room, ending 1.4 m outside
## an entrance. Rooms are linked by the door points they share; a door at an entrance leads out. Rooms with no way
## out (none in a sound building) are left out.
static func _exit_paths(b: Node3D) -> Dictionary:
	var xf := b.global_transform
	var inv := xf.affine_inverse()
	var rl: Array = b.get_meta("rooms")
	var ents: Array = b.get_meta("entrances")
	var ext: Array = []   # [local door point, world outside point]
	for e in ents:
		var o: Vector3 = e[0]
		var i: Vector3 = e[1]
		var d := inv * (i + (o - i) * (1.6 / 3.0))
		ext.append([d, o])
	var ground: Array = []
	for ri in rl.size():
		if int((rl[ri] as Dictionary).get("f", 0)) == 0:
			ground.append(ri)
	# door -> rooms
	var near := func(a: Vector3, c: Vector3, tol: float) -> bool:
		return Vector2(a.x - c.x, a.z - c.z).length() < tol
	var prev := {}     # room -> [previous room (toward the exit), door point] ; exits have [-1, door, outside]
	var queue: Array = []
	for ri in ground:
		for d in (rl[ri] as Dictionary)["doors"]:
			for e in ext:
				if near.call(d, e[0], 0.7):
					if not prev.has(ri):
						prev[ri] = [-1, d, e[1]]
						queue.append(ri)
	var qi := 0
	while qi < queue.size():
		var cur: int = queue[qi]
		qi += 1
		for d in (rl[cur] as Dictionary)["doors"]:
			for ri in ground:
				if prev.has(ri):
					continue
				for d2 in (rl[ri] as Dictionary)["doors"]:
					if near.call(d, d2, 0.4):
						prev[ri] = [cur, d]
						queue.append(ri)
						break
	var out := {}
	for ri in prev.keys():
		var path := PackedVector3Array()
		var cur: int = ri
		var guard := 0
		while guard < 64:
			guard += 1
			var st: Array = prev[cur]
			var dp: Vector3 = xf * (st[1] as Vector3)
			path.append(dp)
			if int(st[0]) < 0:
				path.append(st[2] as Vector3)
				break
			cur = int(st[0])
		out[ri] = path
	return out


## `want` rows out of `cands`, spread over the whole map in proportion to the authored marker density: the markers are
## binned into SPREAD_CELL x SPREAD_CELL m cells, every cell gets its share of `want` (largest remainder), and each
## cell's share is taken evenly through its markers in index order. So a district with 10 % of the markers gets 10 % of
## the zombies, and nowhere is skipped. Deterministic (no random draws).
func _pick_spread(cands: Array, want: int) -> Array:
	if want >= cands.size():
		return cands.duplicate()
	if want <= 0:
		return []
	var cells := {}
	for row in cands:
		var key := Vector2i(floori(float(row[0]) / SPREAD_CELL), floori(float(row[1]) / SPREAD_CELL))
		if not cells.has(key):
			cells[key] = []
		(cells[key] as Array).append(row)
	var keys: Array = cells.keys()
	keys.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return a.x < b.x or (a.x == b.x and a.y < b.y))
	if want < keys.size() * 2:
		# few zombies for many cells (most of the population is indoors): largest-remainder quotas would hand
		# nearly all of them to the densest cells. Take every (n / want)-th marker through the cells in order
		# instead: each area still gets its marker share, to within one zombie per stride.
		var ordered: Array = []
		for key in keys:
			ordered.append_array(cells[key])
		var picked: Array = []
		for k in want:
			picked.append(ordered[int(floor((float(k) + 0.5) * float(ordered.size()) / float(want)))])
		return picked
	var quota := {}
	var rem: Array = []
	var given := 0
	for key in keys:
		var exact := float((cells[key] as Array).size()) * float(want) / float(cands.size())
		quota[key] = int(floor(exact))
		given += int(quota[key])
		rem.append([exact - floor(exact), key])
	rem.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) > float(b[0]))
	for i in want - given:
		quota[rem[i][1]] = int(quota[rem[i][1]]) + 1
	var out: Array = []
	for key in keys:
		var rows: Array = cells[key]
		var q: int = quota[key]
		for k in q:
			out.append(rows[int(floor((float(k) + 0.5) * float(rows.size()) / float(q)))])
	return out


## Ground point for a marker row: the ground surface at the marker (terrain height, or the walkable surface just
## below it), never the top of a fence / car / roof the marker happens to sit under, and nudged up to 2 m sideways
## when the body would start inside a fence, wall or prop.
func _ground_at(row: Array, world: Node, space: PhysicsDirectSpaceState3D) -> Vector3:
	var x := float(row[0])
	var z := float(row[1])
	var my: float = float(row[5]) if row.size() > 5 else 0.0
	var spot := _surface(x, z, my, world, space)
	if space == null or _clear(spot, space):
		return spot
	for r in [1.0, 2.0]:
		for k in 8:
			var a := TAU * float(k) / 8.0
			var c := _surface(x + cos(a) * r, z + sin(a) * r, my, world, space)
			if _clear(c, space):
				return c
	return spot


func _surface(x: float, z: float, my: float, world: Node, space: PhysicsDirectSpaceState3D) -> Vector3:
	var base := my
	if world != null and world.has_method("get_height"):
		base = float(world.call("get_height", x, z))
	if space != null:
		# start just above the ground, so fence tops / car roofs / eaves above it are not hit
		var res := space.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(x, base + 0.6, z), Vector3(x, base - 6.0, z), MASK_WORLD))
		if not res.is_empty():
			return (res["position"] as Vector3) + Vector3.UP * 0.1
	return Vector3(x, base + 0.1, z)


## No world collider where the zombie's body would stand.
func _clear(spot: Vector3, space: PhysicsDirectSpaceState3D) -> bool:
	var sh := CapsuleShape3D.new()
	sh.radius = 0.35
	sh.height = 1.4
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = sh
	q.transform = Transform3D(Basis(), spot + Vector3.UP * 1.0)
	q.collision_mask = MASK_WORLD
	return space.intersect_shape(q, 1).is_empty()


# ================================================================== loop

func _physics_process(delta: float) -> void:
	if container == null:
		return
	_dorm_timer -= delta
	if _dorm_timer <= 0.0:
		_dorm_timer = DORMANCY_TICK
		update_dormancy()
	if not multiplayer.is_server():
		if _ack_dirty and multiplayer.has_multiplayer_peer():
			_ack_dirty = false
			_rpc_reveal_ack.rpc_id(1, _received_total)
		return
	_reveal_step()
	_night_poll -= delta
	if _night_poll <= 0.0:
		_night_poll = 1.0
		_poll_night()


func _poll_night() -> void:
	for g in ["daynight", "day_night"]:
		var n := get_tree().get_first_node_in_group(g)
		if n == null:
			continue
		if n.has_method("get_night_factor"):
			night_factor = clampf(float(n.call("get_night_factor")), 0.0, 1.0)
		elif "night_factor" in n:
			night_factor = clampf(float(n.get("night_factor")), 0.0, 1.0)
		elif n.has_method("get_darkness"):
			night_factor = clampf(float(n.call("get_darkness")), 0.0, 1.0)
		elif n.has_method("is_night"):
			night_factor = 1.0 if bool(n.call("is_night")) else 0.0
		break
	_apply_night()


## Night makes the existing zombies faster / sharper-eared / harder-hitting (Zombie.night_mult); it adds none.
func _apply_night() -> void:
	if container == null:
		return
	for c in container.get_children():
		var z := c as Zombie
		if z != null:
			z.night_mult = night_factor


func _alive_players() -> Array[Player]:
	var out: Array[Player] = []
	for n in get_tree().get_nodes_in_group("players"):
		var p := n as Player
		if p != null and not p.is_dead:
			out.append(p)
	return out


# ================================================================== dormancy
#
# Three tiers per zombie (meta "dorm_tier"), re-evaluated every DORMANCY_TICK on every peer against that peer's
# anchors (server: all living players; client: its own player):
#   TIER_AWAKE   full AI / physics / animation. Every zombie within ACTIVE_DIST, and every zombie that is not calm
#                (chasing, investigating a noise, knocked down, freshly hurt, or - on a client - being moved by the host).
#   TIER_FROZEN  calm and FREEZE_DIST..HIDE_DIST away: process DISABLED (no AI, animation, IK, voice), still drawn
#                where it stands and still shootable (its body + limb hitboxes stay in the physics space), synced only
#                every DORMANT_SYNC_INTERVAL. A hit, a noise it hears, or a player within ACTIVE_DIST wakes it.
#   TIER_HIDDEN  calm and beyond HIDE_DIST: like frozen, but not drawn and its bodies leave the physics space.
# Nothing is ever freed or replaced: position, health, kind, lost limbs stay on the node.

const TIER_AWAKE := 0
const TIER_FROZEN := 1
const TIER_HIDDEN := 2


func is_dormant(z: Node) -> bool:
	return z != null and z.process_mode == Node.PROCESS_MODE_DISABLED


func is_hidden(z: Node) -> bool:
	return tier_of(z) == TIER_HIDDEN


func tier_of(z: Node) -> int:
	if z == null or not is_dormant(z):
		return TIER_AWAKE
	return int(z.get_meta("dorm_tier", TIER_HIDDEN))


func dormant_count() -> int:
	var n := 0
	if container != null:
		for c in container.get_children():
			if is_dormant(c):
				n += 1
	return n


func hidden_count() -> int:
	var n := 0
	if container != null:
		for c in container.get_children():
			if is_hidden(c):
				n += 1
	return n


## Positions zombies stay awake around. Server: every living player (zombies near ANY player keep their AI).
## Client: its own living player(s) (dormancy there only saves this peer's CPU / draw calls), else the camera.
func _dormancy_anchors() -> Array:
	var out: Array = []
	if not is_inside_tree():
		return out
	var server := multiplayer.is_server()
	for p in _alive_players():
		if server or p.is_multiplayer_authority():
			out.append(p.global_position)
	if out.is_empty() and not server:
		var cam := get_viewport().get_camera_3d() if get_viewport() != null else null
		if cam != null:
			out.append(cam.global_position)
	return out


func _min_dist_sq(pos: Vector3, anchors: Array) -> float:
	var best := INF
	for a in anchors:
		best = minf(best, pos.distance_squared_to(a as Vector3))
	return best


## Calm = may freeze: idle or wandering and on its feet. A zombie chasing, attacking, investigating a noise or
## knocked down finishes that first (it gives up within ~20 s once no player is near), so leaving the area never
## freezes a chase mid-stride.
func _calm(z: Zombie) -> bool:
	return not z.downed and (z.state_id == Zombie.State.IDLE or z.state_id == Zombie.State.WANDER)


## The tier a zombie should be in. `moved`: (client) the host moved it since the last pass.
func _want_tier(z: Zombie, d2: float, cur: int, moved: bool) -> int:
	var dead := z.state_id == Zombie.State.DEAD
	if cur != TIER_AWAKE:
		# disturbed while dormant: hit (health changed), alerted by Zombie.hear_noise (siren / gunshot), or moving
		if not is_equal_approx(float(z.get_meta("dorm_hp", z.health)), z.health) or moved:
			return TIER_AWAKE
		if not dead and not _calm(z):
			return TIER_AWAKE
	if dead:
		# corpses: drawn while anyone could see them (freed after Zombie.corpse_time as before), hidden far away
		if cur == TIER_HIDDEN and d2 > SHOW_DIST * SHOW_DIST:
			return TIER_HIDDEN
		return TIER_HIDDEN if d2 > HIDE_DIST * HIDE_DIST else TIER_AWAKE
	if not _calm(z) or moved:
		return TIER_AWAKE
	if d2 < ACTIVE_DIST * ACTIVE_DIST:
		return TIER_AWAKE
	match cur:
		TIER_AWAKE:
			if d2 > HIDE_DIST * HIDE_DIST:
				return TIER_HIDDEN
			return TIER_FROZEN if d2 > FREEZE_DIST * FREEZE_DIST else TIER_AWAKE
		TIER_FROZEN:
			return TIER_HIDDEN if d2 > HIDE_DIST * HIDE_DIST else TIER_FROZEN
		_:
			return TIER_FROZEN if d2 < SHOW_DIST * SHOW_DIST else TIER_HIDDEN


## One dormancy pass over every zombie. No anchors (no living player yet / everyone dead): nothing changes.
func update_dormancy() -> void:
	if container == null or not dormancy_enabled:
		return
	var anchors := _dormancy_anchors()
	if anchors.is_empty():
		return
	var server := multiplayer.is_server()
	for c in container.get_children():
		var z := c as Zombie
		if z == null or z.is_queued_for_deletion():
			continue
		var pos := z.global_position
		var moved := false
		if not server:
			# the host owns the AI: a zombie it moves since the last pass must animate here too
			moved = z.has_meta("dorm_pos") and (z.get_meta("dorm_pos") as Vector3).distance_squared_to(pos) > 0.0025
			z.set_meta("dorm_pos", pos)
		var cur := tier_of(z)
		var want := _want_tier(z, _min_dist_sq(pos, anchors), cur, moved)
		if want != cur:
			set_tier(z, want)


## Puts `z` into a dormancy tier (TIER_AWAKE / TIER_FROZEN / TIER_HIDDEN). Keeps every bit of its state.
func set_tier(z: Zombie, t: int) -> void:
	if z == null:
		return
	if t == TIER_AWAKE:
		if not is_dormant(z):
			return
		if "_last_pos" in z:
			z.set("_last_pos", z.global_position)   # no walk-speed spike from the frozen frames
		_set_disable_mode(z, CollisionObject3D.DISABLE_MODE_REMOVE)   # the engine default again
		z.process_mode = Node.PROCESS_MODE_INHERIT
		z.visible = true
		z.set_meta("dorm_tier", TIER_AWAKE)
		_set_sync_interval(z, AWAKE_SYNC_INTERVAL)
		return
	z.velocity = Vector3.ZERO
	# frozen: bodies + limb hitboxes stay in the physics space (a far shot still lands); hidden: they leave it
	_set_disable_mode(z, CollisionObject3D.DISABLE_MODE_KEEP_ACTIVE if t == TIER_FROZEN else CollisionObject3D.DISABLE_MODE_REMOVE)
	z.process_mode = Node.PROCESS_MODE_DISABLED   # no _process / _physics_process / animation / voice
	z.visible = t == TIER_FROZEN
	z.set_meta("dorm_tier", t)
	z.set_meta("dorm_hp", z.health)
	_set_sync_interval(z, DORMANT_SYNC_INTERVAL)


## Back-compat names: sleep = the tier its distance calls for (at least frozen), wake = awake.
func sleep(z: Zombie) -> void:
	var anchors := _dormancy_anchors()
	var far := anchors.is_empty() or _min_dist_sq(z.global_position, anchors) > HIDE_DIST * HIDE_DIST
	set_tier(z, TIER_HIDDEN if far else TIER_FROZEN)


func wake(z: Zombie) -> void:
	set_tier(z, TIER_AWAKE)


func _set_disable_mode(z: Zombie, mode: int) -> void:
	z.disable_mode = mode
	for c in z.get_children():
		if c is CollisionObject3D:
			(c as CollisionObject3D).disable_mode = mode


func _set_sync_interval(z: Zombie, iv: float) -> void:
	if not multiplayer.is_server():
		return
	var sync := z.get_node_or_null("ZombieSync") as MultiplayerSynchronizer
	if sync != null:
		sync.replication_interval = iv


## Every peer: a zombie that arrives far from the anchors starts dormant (clients receive the whole population on
## join; it must not run 200 animation players). Deferred: after the spawner's own setup of the node.
func _on_zombie_entered(n: Node) -> void:
	if n is Zombie:
		if not multiplayer.is_server():
			_received_total += 1
			_ack_dirty = true
		_settle_new.call_deferred(n)


func _settle_new(z: Zombie) -> void:
	if not is_instance_valid(z) or not z.is_inside_tree() or not dormancy_enabled or is_dormant(z):
		return
	var anchors := _dormancy_anchors()
	if anchors.is_empty():
		return
	var want := _want_tier(z, _min_dist_sq(z.global_position, anchors), TIER_AWAKE, false)
	if want != TIER_AWAKE:
		set_tier(z, want)


# ================================================================== spawning

## Spawn rows [x, z, yaw, roll, variant_seed, y] from the baked markers of `section`, in marker index order.
func spawn_rows(section: String) -> Array:
	var rows: Array = _rows.get(section, []) as Array
	if rows.is_empty() and is_inside_tree():
		rows = SpawnMarkers.rows(get_tree(), section)
		_rows[section] = rows
	return rows


## The authored row for the next spawn: the one populate just chose, else the next marker in index order.
func _row() -> Array:
	if _last_row.is_empty():
		var rows: Array = spawn_rows("ZOMBIE_SPAWNS")
		if rows.is_empty():
			_last_row = [0.0, 0.0, 0.0, 0.5, 1]
		else:
			_last_row = rows[_seq % rows.size()]
			_seq += 1
	return _last_row


## Variant mix from the authored row's roll (0..1), scaled by the night factor: by day mostly walkers, by
## night many more runners, bloaters and brutes. (Dev-mode spawns use the current night factor.)
func pick_kind(roll: float = -1.0) -> int:
	var r: float = roll if roll >= 0.0 else float(_row()[3])
	return _kind_for_roll(r, night_factor)


func _kind_for_roll(r: float, nf: float) -> int:
	var bloater_p := 0.04 + 0.12 * nf
	var brute_p := 0.02 + 0.06 * nf
	var runner_p := 0.05 + 0.35 * nf
	if r < bloater_p:
		return Zombie.KIND_BLOATER
	if r < bloater_p + brute_p:
		return Zombie.KIND_BRUTE
	if r < bloater_p + brute_p + runner_p:
		return Zombie.KIND_RUNNER
	return Zombie.KIND_WALKER


## Explicit spawn (start population, dev mode, tests). `kind` < 0 means "walker, or runner when `runner` is true"
## (back-compat); otherwise Zombie.KIND_WALKER / KIND_RUNNER / KIND_BLOATER / KIND_BRUTE. `anchors` (positions):
## when given, the zombie starts in the dormancy tier its distance to them calls for (start population).
func spawn_zombie_at(pos: Vector3, runner: bool = false, kind: int = -1, anchors: Array = []) -> Zombie:
	if not multiplayer.is_server() or _packed == null:
		return null
	var z := _packed.instantiate() as Zombie
	z.night_mult = night_factor
	z.kind = (Zombie.KIND_RUNNER if runner else Zombie.KIND_WALKER) if kind < 0 else kind
	z.runner = z.kind == Zombie.KIND_RUNNER
	var row: Array = _row()
	_last_row = []
	z.variant_seed = int(row[4])
	z.position = pos
	z.rotation.y = float(row[2])
	container.add_child(z, true)
	_gate_visibility(z)
	if dormancy_enabled and not anchors.is_empty():
		var t := _want_tier(z, _min_dist_sq(pos, anchors), TIER_AWAKE, false)
		if t != TIER_AWAKE:
			set_tier(z, t)
	z.died.connect(_on_zombie_died)
	spawned_total += 1
	zombie_spawned.emit(z)
	return z


func _on_zombie_died(z: Zombie) -> void:
	kills += 1
	zombie_killed.emit(z)

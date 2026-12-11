extends Node
## Things the hand tools do to the world (owner: "pick up the axe and chop down trees for planks"; "the assets with
## axes and hammers can be used"). Child "WorldTools" of the Building autoload, so its RPC path
## (/root/Building/WorldTools) is the same on every peer.
##
## Trees: every baked tree (both worlds) is a Node3D with meta kind = "tree" and a StaticBody3D "Body" child, so no
## re-bake is needed: a tree is identified by its node path relative to the World node (identical on every peer).
## Swinging the Axe (ItemDB.AXE, "chops") into a tree asks the host for a chop. The host checks reach and that the
## chopper really holds the axe (Player.hand_tool, replicated), counts the hits (chops_needed: 4-8 by tree height)
## and on the last one fells the tree for everyone (_rpc_fell): it tips over away from the chopper, lies there a
## moment, sinks into the ground and is gone for the rest of the session; a stump (Quaternius TreeStump) stays. The
## chopper gets planks (planks_for: 3-8 by height) straight into the inventory through Building.give (overflow is
## dropped at their feet). Felled trees are sent to late joiners (_rpc_sync) and applied once their world exists.
##
## Hung tools: the hammers and axes on world 2's hardware-store / fire-station tool walls (nodes "Hung_*" holding a
## Kenney tool-hammer / tool-axe model) get a pickup body (hung_tool.gd): E takes the real item; taken tools are
## mirrored to every peer and to late joiners.

signal tree_chopped(path: String, hits: int, need: int)
signal tree_felled(path: String, by: int)

const ItemDB := preload("res://scripts/world/item_db.gd")
const ModelUtil := preload("res://scripts/world/model_util.gd")
const ImpactFx := preload("res://scripts/weapons/impact_fx.gd")
const HungTool := preload("res://scripts/world/hung_tool.gd")

const CHOP_REACH := 3.6        ## metres from the chopper to the trunk (host check, horizontal)
const FALL_TIME := 2.0         ## seconds to tip over
const LIE_TIME := 2.5          ## seconds lying on the ground before it sinks away
const SINK_TIME := 1.8
const STUMP_MODEL := "res://assets/quaternius_nature/TreeStump.fbx"
const SND := "res://assets/audio/tools/"
const SND_CHOP := ["impactWood_heavy_000", "impactWood_heavy_001", "impactWood_heavy_002", "impactWood_heavy_003", "impactWood_heavy_004"]
const SND_FALL := ["impactSoft_heavy_000", "impactSoft_heavy_002"]
const SND_HAMMER := ["impactPlank_medium_000", "impactPlank_medium_001", "impactPlank_medium_002"]
## Loudness (dB) of the tool sounds: well under gunfire (guns play at ~0 dB).
const CHOP_DB := -6.0
const FALL_DB := -3.0
const HAMMER_DB := -8.0
const WOOD := Color(0.62, 0.45, 0.26)
const HUNG_MODELS := {"tool-hammer.glb": ItemDB.HAMMER, "tool-axe.glb": ItemDB.AXE}

var felled := {}     ## tree path -> true (host authoritative, mirrored)
var hits := {}       ## host: tree path -> chops so far
var taken := {}      ## hung tool path -> true
var _net: Node = null
var _world_iid := 0
var _applied := {}   ## tree / hung paths already applied to the current world
var _poll := 0.0


func _ready() -> void:
	_net = get_node_or_null("/root/Net")
	if _net != null:
		_net.player_connected.connect(_on_player_connected)
		_net.left.connect(clear)


func clear() -> void:
	felled.clear()
	hits.clear()
	taken.clear()
	_applied.clear()
	_world_iid = 0


func _server() -> bool:
	return _net != null and bool(_net.active) and _net.is_host()


func _in_game() -> bool:
	return _net != null and bool(_net.active)


## The loaded World node (scripts/world/world_builder.gd), or null.
func world() -> Node:
	if not is_inside_tree():
		return null
	var m := get_tree().get_first_node_in_group("main_world")
	if m == null:
		return null
	var w = m.get("world")
	return w if w is Node and is_instance_valid(w) else null


# ------------------------------------------------------------------ trees

## The tree a collider belongs to (its Node3D with meta kind "tree"), or null.
static func tree_root(n: Node) -> Node3D:
	for _i in 4:
		if n == null:
			return null
		if n is Node3D and str(n.get_meta("kind", "")) == "tree":
			return n as Node3D
		n = n.get_parent()
	return null


func tree_path(t: Node) -> String:
	var w := world()
	if w == null or t == null or not w.is_ancestor_of(t):
		return ""
	return str(w.get_path_to(t))


func tree_node(path: String) -> Node3D:
	var w := world()
	if w == null or path == "":
		return null
	return w.get_node_or_null(NodePath(path)) as Node3D


## Height of a tree in metres (baked meta "size" in world 2, else the model bounds).
static func tree_height(t: Node3D) -> float:
	if t.has_meta("chop_h"):
		return float(t.get_meta("chop_h"))
	var h := 0.0
	if t.has_meta("size") and t.get_meta("size") is Vector3:
		h = (t.get_meta("size") as Vector3).y
	else:
		h = ModelUtil.bounds(t).size.y
	h = clampf(h, 2.0, 20.0) if h > 0.0 else 6.0
	t.set_meta("chop_h", h)
	return h


## Axe hits a tree takes: 4 for a sapling, up to 8 for a big one.
static func chops_needed(t: Node3D) -> int:
	return clampi(roundi(tree_height(t) * 0.7), 4, 8)


## Planks a felled tree gives: 3 to 8 by height.
static func planks_for(t: Node3D) -> int:
	return clampi(roundi(tree_height(t) * 0.75), 3, 8)


func is_felled(t: Node) -> bool:
	return felled.has(tree_path(t))


## Local player's axe struck `tree` at hit_pos (Melee._strike). Host: counts it; client: asks the host.
func request_chop(tree: Node3D, hit_pos: Vector3) -> void:
	if not _in_game():
		return
	var path := tree_path(tree)
	if path == "" or felled.has(path):
		return
	if _server():
		_server_chop(1, path, hit_pos)
	else:
		_rpc_req_chop.rpc_id(1, path, hit_pos)


func _server_chop(peer: int, path: String, hit_pos: Vector3) -> void:
	var t := tree_node(path)
	if t == null or felled.has(path):
		return
	var pl = _net.players.get(peer) if _net != null else null
	var from := hit_pos
	if pl != null and is_instance_valid(pl) and pl is Node3D:
		from = (pl as Node3D).global_position
		var d := Vector2(from.x - t.global_position.x, from.z - t.global_position.z).length()
		if d > CHOP_REACH:
			return
		if "hand_tool" in pl and str(pl.get("hand_tool")) != ItemDB.AXE:
			return
	var n := int(hits.get(path, 0)) + 1
	var need := chops_needed(t)
	var away := Vector2(t.global_position.x - from.x, t.global_position.z - from.z)
	if away.length() < 0.01:
		away = Vector2(1, 0)
	away = away.normalized()
	if n < need:
		hits[path] = n
		_rpc_chop.rpc(path, hit_pos, n, need)
		return
	hits.erase(path)
	felled[path] = true
	var planks := planks_for(t)
	_rpc_chop.rpc(path, hit_pos, n, need)
	_rpc_fell.rpc(path, away, peer, planks)
	var b := get_parent()
	if b != null and b.has_method("give"):
		b.give(peer, "planks", planks)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_req_chop(path: String, hit_pos: Vector3) -> void:
	if _server():
		_server_chop(multiplayer.get_remote_sender_id(), path, hit_pos)


## Every peer: a chop landed (sound, wood chips, the crown shivers).
@rpc("authority", "call_local", "reliable")
func _rpc_chop(path: String, hit_pos: Vector3, n: int, need: int) -> void:
	var t := tree_node(path)
	tree_chopped.emit(path, n, need)
	if t == null:
		return
	play_sfx(t, hit_pos, SND_CHOP, CHOP_DB)
	var nrm := Vector3(hit_pos.x - t.global_position.x, 0.0, hit_pos.z - t.global_position.z)
	nrm = nrm.normalized() if nrm.length_squared() > 1e-6 else Vector3.UP
	var fx := ImpactFx.manager(t)
	if fx != null:
		fx.call("_chips", hit_pos + nrm * 0.02, nrm, WOOD)
		fx.call("_chips", hit_pos + nrm * 0.02, (nrm + Vector3.UP * 0.6).normalized(), WOOD.lightened(0.25))
		fx.call("_puff", hit_pos + nrm * 0.05, 0.05, 0.35, Color(0.7, 0.6, 0.45, 0.5), 0.6)
	if not t.has_meta("chop_shiver") and t.is_inside_tree() and n < need:
		t.set_meta("chop_shiver", true)
		var r0 := t.rotation
		var tw := t.create_tween()
		tw.tween_property(t, "rotation", r0 + Vector3(0.012, 0.0, -0.01), 0.07)
		tw.tween_property(t, "rotation", r0, 0.18)
		tw.tween_callback(t.remove_meta.bind("chop_shiver"))


## Every peer: the tree comes down. `by` gets a toast with the planks it earned (the planks themselves come through
## Building.give on the host).
@rpc("authority", "call_local", "reliable")
func _rpc_fell(path: String, away: Vector2, by: int, planks: int) -> void:
	felled[path] = true
	_applied[path] = true
	var t := tree_node(path)
	if t != null:
		_fell(t, away, false)
	tree_felled.emit(path, by)
	if _net != null and by == int(_net.local_id()):
		var pl = _net.get_local_player()
		if pl != null and pl.has_method("notice_msg"):
			pl.notice_msg("Timber! +%d %s" % [planks, ItemDB.item_name("planks")])


## Fells a tree: collision off at once, a stump at the base, then (animated) it tips over away from the chopper,
## lies for a moment and sinks into the ground. instant = late join / world reload: just gone.
func _fell(t: Node3D, away: Vector2, instant: bool) -> void:
	if t.has_meta("felled"):
		return
	t.set_meta("felled", true)
	var parent := t.get_parent()
	# street trees: the iron grate in the pavement stays where it is
	for c in t.get_children():
		if str(c.name).begins_with("Grate") and parent != null:
			c.reparent(parent, true)
	for b in t.find_children("*", "CollisionObject3D", true, false):
		(b as CollisionObject3D).collision_layer = 0
		(b as CollisionObject3D).collision_mask = 0
		for cs in b.find_children("*", "CollisionShape3D", true, false):
			(cs as CollisionShape3D).set_deferred("disabled", true)
	_add_stump(t)
	if instant or not t.is_inside_tree():
		t.visible = false
		return
	var axis := Vector3(away.y, 0.0, -away.x).normalized()
	var base := t.global_transform
	var h := tree_height(t)
	var tip := func(a: float) -> void:
		if is_instance_valid(t):
			t.global_transform = Transform3D(Basis(axis, a) * base.basis, base.origin)
	var landed := func() -> void:
		if not is_instance_valid(t):
			return
		var land := base.origin + Vector3(away.x, 0.0, away.y) * h * 0.55
		play_sfx(t, land, SND_FALL, FALL_DB)
		var fx := ImpactFx.manager(t)
		if fx != null:
			fx.call("_puff", land + Vector3.UP * 0.2, 0.5, 2.2, Color(0.6, 0.55, 0.45, 0.55), 1.6)
	var gone := func() -> void:
		if is_instance_valid(t):
			t.visible = false
	var tw := t.create_tween()
	tw.tween_method(tip, 0.0, deg_to_rad(86.0), FALL_TIME).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tw.tween_callback(landed)
	tw.tween_interval(LIE_TIME)
	tw.tween_property(t, "global_position", base.origin + Vector3.DOWN * 1.6, SINK_TIME)
	tw.tween_callback(gone)


## A cut stump at the tree's base, sized to the trunk (no collision: it is knee high at most).
func _add_stump(t: Node3D) -> void:
	var parent := t.get_parent() as Node3D
	if parent == null or not ResourceLoader.exists(STUMP_MODEL):
		return
	var h := tree_height(t)
	var stump := ModelUtil.load_fit(STUMP_MODEL, clampf(h * 0.06, 0.3, 0.55))
	if stump == null:
		return
	stump.name = str(t.name) + "_Stump"
	stump.set_meta("kind", "stump")
	parent.add_child(stump)
	stump.global_position = t.global_position
	stump.rotation.y = t.rotation.y


# ------------------------------------------------------------------ hung tools (tool walls)

func hung_path(n: Node) -> String:
	var w := world()
	return str(w.get_path_to(n)) if w != null and w.is_ancestor_of(n) else ""


## Called by hung_tool.gd after the local player took the tool: hide it here and on every other peer.
func take_hung(path: String) -> void:
	_apply_taken(path)
	if _in_game() and not multiplayer.get_peers().is_empty():
		_rpc_taken.rpc(path)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_taken(path: String) -> void:
	_apply_taken(path)


func _apply_taken(path: String) -> void:
	taken[path] = true
	var w := world()
	var n := w.get_node_or_null(NodePath(path)) as Node3D if w != null else null
	if n != null:
		n.visible = false
		for b in n.find_children("*", "CollisionObject3D", true, false):
			(b as CollisionObject3D).collision_layer = 0
			b.remove_from_group("interactable")


## Gives every hung Kenney hammer / axe in the world a pickup body. Returns how many.
func _setup_hung(w: Node) -> int:
	var n := 0
	for h in w.find_children("Hung_*", "Node3D", true, false):
		var model := h.get_node_or_null("Model")
		if model == null or model.get_node_or_null("TakeTool") != null:
			continue
		var item := ""
		for k in HUNG_MODELS:
			if model.scene_file_path.ends_with(str(k)):
				item = str(HUNG_MODELS[k])
		if item == "" or h.get_node_or_null("TakeTool") != null:
			continue
		var body := HungTool.new()
		body.name = "TakeTool"
		body.item_id = item
		var size: Vector3 = h.get_meta("size") if h.get_meta("size", null) is Vector3 else ModelUtil.bounds(model as Node3D).size
		body.setup(size.max(Vector3(0.12, 0.12, 0.12)))
		h.add_child(body)
		body.position = Vector3(0.0, size.y * 0.5, 0.0)
		n += 1
	return n


# ------------------------------------------------------------------ late join / world reload

func _on_player_connected(id: int) -> void:
	if _server():
		_rpc_sync.rpc_id(id, felled.keys(), taken.keys())


@rpc("authority", "call_remote", "reliable")
func _rpc_sync(trees: Array, tools: Array) -> void:
	for p in trees:
		felled[str(p)] = true
	for p in tools:
		taken[str(p)] = true
	_apply_pending()


func _process(delta: float) -> void:
	_poll -= delta
	if _poll > 0.0:
		return
	_poll = 0.5
	_apply_pending()


## Brings the current world in line with the state: felled trees gone (no animation), taken tools hidden; sets up the
## hung-tool pickups once per loaded world.
func _apply_pending() -> void:
	var w := world()
	if w == null:
		return
	if w.get_instance_id() != _world_iid:
		_world_iid = w.get_instance_id()
		_applied.clear()
		_setup_hung(w)
	for p in felled:
		if not _applied.has(p):
			_applied[p] = true
			var t := tree_node(str(p))
			if t != null:
				_fell(t, Vector2.ZERO, true)
	for p in taken:
		if not _applied.has("tool|" + str(p)):
			_applied["tool|" + str(p)] = true
			_apply_taken(str(p))


# ------------------------------------------------------------------ sound

## One-shot positional sound (random variant, slight pitch jitter) at `pos`, parented to ctx's scene.
static func play_sfx(ctx: Node, pos: Vector3, names: Array, db: float) -> void:
	if ctx == null or not ctx.is_inside_tree() or names.is_empty():
		return
	var path := SND + str(names[randi() % names.size()]) + ".ogg"
	if not ResourceLoader.exists(path):
		return
	var p := AudioStreamPlayer3D.new()
	p.stream = load(path)
	p.volume_db = db
	p.unit_size = 6.0
	p.max_distance = 70.0
	p.pitch_scale = randf_range(0.92, 1.08)
	var tree := ctx.get_tree()
	var host: Node = tree.current_scene if tree.current_scene != null else tree.root
	host.add_child(p)
	p.global_position = pos
	p.finished.connect(p.queue_free)
	p.play()

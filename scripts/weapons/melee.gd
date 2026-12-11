extends Node3D
## Melee weapon in first person (hotbar key 4): the ITHappy knife / bat or a Kenney tool (axe, hammer) held low-right in view, LMB
## swings it. A hit is a short shape sweep in front of the eye at the item's "reach"; zombies take the item's "damage"
## through the same request_hit path bullets use (host-authoritative zombie health). Child of the player's camera.
## Owned by Player (player.melee): draw(item_id), put_away(), is_drawn(), swing() -> bool, play_swing() (look only).
## Tools ride the same node: the Axe ("chops") swung into a tree asks WorldTools for a chop; the Hammer ("builds")
## swings when a build piece is placed / taken down (Building calls play_swing).

signal swung(item_id: String)
signal hit(target: Object)

const ItemDB := preload("res://scripts/world/item_db.gd")
const ModelUtil := preload("res://scripts/world/model_util.gd")
const ZOMBIE_MASK := 4
const WORLD_MASK := 1
const REST_POS := Vector3(0.22, -0.22, -0.42)
const HIT_AT := 0.45   ## fraction of the swing where the blade connects

var player: Node = null
var item_id := ""
var _model: Node3D = null
var _swing_t := -1.0
var _swing_len := 0.6
var _hit_done := false
var _draw_t := 0.0
var _rest := REST_POS   ## per item: ItemDB "hold_pos" (tools sit lower and farther out than a knife)


func setup(p: Node) -> void:
	player = p
	position = REST_POS
	visible = false


func is_drawn() -> bool:
	return item_id != ""


func draw(id: String) -> void:
	if id == item_id:
		return
	put_away()
	var d: Dictionary = ItemDB.get_item(id)
	if d.is_empty():
		return
	item_id = id
	_swing_len = float(d.get("swing", 0.6))
	var path := str(d.get("model", ""))
	var length := float(d.get("length", 0.4))
	_model = ModelUtil.load_fit(path, length) if path != "" else null
	if _model != null and str(d.get("material", "")) != "":
		preload("res://scripts/world/pickup_visuals.gd").apply_material(_model, str(d["material"]))
	_rest = d.get("hold_pos", REST_POS) as Vector3
	if _model != null:
		_model.rotation_degrees = d.get("hold_rot", Vector3(-60.0, 15.0, 0.0)) as Vector3   # blade up and forward, handle in the lower right
		for mi in _model.find_children("*", "MeshInstance3D", true, false):
			(mi as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(_model)
	visible = true
	_draw_t = 0.25
	_swing_t = -1.0


func put_away() -> void:
	item_id = ""
	_swing_t = -1.0
	if _model != null:
		_model.queue_free()
		_model = null
	visible = false


## Starts a swing (false while one is running or nothing is drawn).
func swing() -> bool:
	if item_id == "" or _swing_t >= 0.0 or _draw_t > 0.0:
		return false
	_swing_t = 0.0
	_hit_done = false
	swung.emit(item_id)
	return true


## The swing motion only, no strike (the hammer driving in nails when a piece is placed).
func play_swing() -> void:
	if item_id == "" or _swing_t >= 0.0:
		return
	_swing_t = 0.0
	_hit_done = true


func _process(delta: float) -> void:
	if player == null or item_id == "":
		return
	if not player.is_multiplayer_authority():
		return
	delta = minf(delta, 1.0 / 30.0)
	_draw_t = maxf(0.0, _draw_t - delta)
	var captured := Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
	var b := get_node_or_null("/root/Building")
	var building := b != null and bool(b.get("build_mode"))
	if captured and not building and not bool(player.get("is_dead")) and Input.is_action_pressed("fire"):
		swing()
	var k := 0.0
	if _swing_t >= 0.0:
		_swing_t += delta
		var f := _swing_t / maxf(_swing_len, 0.05)
		if f >= HIT_AT and not _hit_done:
			_hit_done = true
			_strike()
		if f >= 1.0:
			_swing_t = -1.0
		else:
			k = sin(f * PI)
	# swing: wind back up-right, then cut down-left across the view
	position = _rest + Vector3(-0.22 * k, 0.08 * k - 0.15 * (_draw_t / 0.25), -0.12 * k)
	rotation_degrees = Vector3(-50.0 * k, 25.0 * k, 35.0 * k)


func _strike() -> void:
	var cam := get_parent() as Node3D
	if cam == null or not cam.is_inside_tree():
		return
	var d: Dictionary = ItemDB.get_item(item_id)
	var reach := float(d.get("reach", 1.6))
	var dmg := float(d.get("damage", 30.0))
	var from := cam.global_position
	var fwd := -cam.global_transform.basis.z
	var shape := SphereShape3D.new()
	shape.radius = 0.25
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = shape
	q.collision_mask = ZOMBIE_MASK | WORLD_MASK
	q.exclude = [player.get_rid()]
	q.transform = Transform3D(Basis.IDENTITY, from)
	q.motion = fwd * reach
	var space := cam.get_world_3d().direct_space_state
	var frac: PackedFloat32Array = space.cast_motion(q)
	if frac.size() < 2 or frac[1] >= 1.0:
		return
	q.transform = Transform3D(Basis.IDENTITY, from + fwd * reach * frac[1])
	q.motion = Vector3.ZERO
	var res := space.get_rest_info(q)
	if res.is_empty():
		return
	var col: Object = instance_from_id(int(res["collider_id"]))
	var node := col as Node
	if bool(d.get("chops", false)) and _try_chop(node, res["point"]):
		return
	for _i in 3:
		if node == null or node.has_method("request_hit") or node.has_method("request_damage"):
			break
		node = node.get_parent()
	if node == null:
		return
	var hit_pos: Vector3 = res["point"]
	var attacker: int = player.get_multiplayer_authority()
	var head: bool = node.has_method("is_head_hit") and bool(node.call("is_head_hit", hit_pos))
	if node.has_method("request_hit"):
		node.call("request_hit", dmg, head, attacker, hit_pos, fwd)
	elif node.has_method("request_damage") and node != player:
		node.call("request_damage", dmg, head, attacker)
	else:
		return
	if player.has_method("emit_noise"):
		player.emit_noise(hit_pos, 4.0)
	hit.emit(node)


## Axe into a tree: the host counts the chop (scripts/world/world_tools.gd). False when `node` is not a standing tree.
func _try_chop(node: Node, point: Vector3) -> bool:
	var wt := get_node_or_null("/root/Building/WorldTools")
	if wt == null:
		return false
	var tree: Node3D = wt.tree_root(node)
	if tree == null or tree.has_meta("felled"):
		return false
	wt.request_chop(tree, point)
	if player.has_method("emit_noise"):
		player.emit_noise(point, 12.0)
	hit.emit(tree)
	return true

extends StaticBody3D
## A pickup lying on the ground. Group "interactable" + "loot_item".
## Player interaction contract:
##   item.get_prompt() -> String
##   item.interact(player) -> bool   (calls player.add_item(id, count) if present; a bool false return = inventory full)
## Collision layer is ITEM_LAYER (bit 4, value 8) so items never block movement but ray casts can hit them.

signal picked_up(item, by)
signal count_changed(item, by)   ## partial pickup: some units taken, `count` is what is left

const ItemDB = preload("res://scripts/world/item_db.gd")
const ModelUtil = preload("res://scripts/world/model_util.gd")
const PickupVisuals = preload("res://scripts/world/pickup_visuals.gd")
const SELF_PATH := "res://scripts/world/loot_item.gd"
const ITEM_LAYER := 8

@export var item_id: String = "scrap"
@export var count: int = 1
@export var loot_id: int = -1
## Extra item state carried by a dropped stateful item (e.g. armor "durability"); handed back on pickup.
var state: Dictionary = {}

var _visual: Node3D
var _t: float = 0.0


## Factory: LootItem.create("medkit", 1, loot_id)
static func create(p_item_id: String, p_count: int, p_loot_id: int = -1) -> StaticBody3D:
	var script: GDScript = load(SELF_PATH)
	var it = script.new()
	it.item_id = p_item_id
	it.count = p_count
	it.loot_id = p_loot_id
	it.name = "Loot_%d" % p_loot_id if p_loot_id >= 0 else "Loot"
	return it


func _ready() -> void:
	add_to_group("interactable")
	add_to_group("loot_item")
	collision_layer = ITEM_LAYER
	collision_mask = 0
	_build_visual()
	_t = float(abs(loot_id) % 100) * 0.3


func get_prompt() -> String:
	return "Pick up %s x%d" % [ItemDB.item_name(item_id), count]


func interact(by = null) -> bool:
	if by != null and not state.is_empty() and by.has_method("add_item_state"):
		var st := state.duplicate(true)
		st["id"] = item_id
		if not bool(by.add_item_state(st, count)):
			return false
	elif by != null:
		# Partial pickup: fill existing stacks / free cells with what fits, leave the rest lying here.
		var fit: int = ItemDB.fit_count(by, item_id, count)
		if fit > 0 and fit < count and ItemDB.give_to(by, item_id, fit):
			set_count(count - fit)
			if by.has_method("notice_msg"):
				by.notice_msg("Took %d %s - no room for the other %d" % [fit, ItemDB.item_name(item_id), count])
			count_changed.emit(self, by)
			return true
		if not ItemDB.give_to(by, item_id, count):
			return false
	picked_up.emit(self, by)
	queue_free()
	return true


## Sets how many units lie here (partial pickups, network sync); 0 or less removes the pickup.
func set_count(n: int) -> void:
	if n <= 0:
		queue_free()
		return
	count = n


func _process(delta: float) -> void:
	_t += delta
	if _visual:
		_visual.rotation.y = _t * 1.2
		_visual.position.y = 0.05 + (sin(_t * 2.4) * 0.5 + 0.5) * 0.05


func _build_visual() -> void:
	var info: Dictionary = ItemDB.get_item(item_id)
	var col: Color = ItemDB.item_color(item_id)
	var shape_kind: String = str(info.get("shape", "box"))
	_visual = Node3D.new()
	_visual.name = "Visual"
	add_child(_visual)
	var model_path: String = str(info.get("model", ""))
	var model_height: float = float(info.get("model_height", 0.25))
	# Optional "models": [[path, height], ...]. The variant is chosen from loot_id, so every peer
	# (and the world seed) shows the same model for the same pickup.
	var variants: Array = info.get("models", []) as Array
	if not variants.is_empty():
		var pick: Array = variants[absi(loot_id) % variants.size()] as Array
		model_path = str(pick[0])
		model_height = float(pick[1])
	# Weapons lie on the ground as their ITHappy pack model (GunMesh); falls through to the old box gun if absent.
	if shape_kind == "gun" and model_path == "" and WeaponDB.has_weapon(str(info.get("weapon_id", ""))):
		var gm: Node3D = GunMesh.world_pickup(WeaponDB.get_weapon(str(info["weapon_id"])).model)
		if gm != null:
			_visual.add_child(gm)
			_add_box_collision(gm.get_meta("size") as Vector3)
			return
	# Every other pickup gets its own model + colour from PickupVisuals, with a coloured glow disc under it.
	if shape_kind != "gun":
		var pm: Node3D = PickupVisuals.instantiate(item_id, loot_id)
		if pm != null:
			_visual.add_child(pm)
			_add_box_collision(pm.get_meta("size") as Vector3)
			_add_glow(PickupVisuals.accent(item_id))
			return
	if model_path != "":
		var m: Node3D = ModelUtil.load_fit(model_path, model_height)
		if m != null:
			_visual.add_child(m)
			_add_box_collision(m.get_meta("size") as Vector3)
			return
	var size := Vector3(0.22, 0.12, 0.16)
	_add_box_collision(size)


func _add_box_collision(size: Vector3) -> void:
	var cs := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = size + Vector3(0.12, 0.12, 0.12)
	cs.shape = bs
	cs.position = Vector3(0, size.y * 0.5, 0)
	add_child(cs)


## Faint coloured disc under the pickup so its type reads up close (subtle: lit like the ground, no glow, so 1000+
## world items do not each carry a bright halo); it bobs and spins with the model.
func _add_glow(col: Color) -> void:
	var cm := CylinderMesh.new()
	cm.top_radius = 0.2
	cm.bottom_radius = 0.2
	cm.height = 0.005
	cm.radial_segments = 16
	cm.rings = 1
	var mi := MeshInstance3D.new()
	mi.name = "Glow"
	mi.mesh = cm
	mi.material_override = _glow_mat(col)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.position = Vector3(0, 0.004, 0)
	_visual.add_child(mi)


static var _glow_mats: Dictionary = {}


## One shared material per accent colour (1000+ pickups would otherwise each own a material).
static func _glow_mat(col: Color) -> StandardMaterial3D:
	var key := col.to_html()
	if not _glow_mats.has(key):
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(col.r, col.g, col.b, 0.22)
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.roughness = 1.0
		_glow_mats[key] = mat
	return _glow_mats[key]

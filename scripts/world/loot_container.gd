extends StaticBody3D
## A searchable container (cupboard, fridge, crate, shelf, locker, ...). Group "interactable" + "loot_container".
## Contents are the exported `contents` ([{id, count}]) baked into scenes/world/baked/markers.tscn, so every peer loads
## identical contents. A container created at runtime (setup()) or placed in the editor with empty contents gets a
## default roll of its `table`, seeded only by (loot_id, table) so every peer rolls the same items.
## Player interaction contract:
##   c.get_prompt() -> String
##   c.interact(player) -> bool   (gives contents via player.add_item(id, count) if present; leftovers drop on the ground)
## Network hooks: signal opened(container, by); c.apply_open_state(true) marks it opened without giving items.
## Tarkov-style looting (the local player's E key): the inventory screen opens with this container's grid next to your
## gear (Hud.open_loot) and items are dragged across. Grid API: grid_size() -> Vector2i, set_contents(arr),
## mark_searched(by). Contents stay per peer, like the rest of the loot (no host sync of container contents).

signal opened(container, by)

const ItemDB = preload("res://scripts/world/item_db.gd")
const LootItem = preload("res://scripts/world/loot_item.gd")
const ModelFit = preload("res://scripts/world/model_util.gd")
const ArmorSystem = preload("res://scripts/items/armor_system.gd")
const ToolLoot = preload("res://scripts/world/tool_loot.gd")
const GunLoot = preload("res://scripts/world/gun_loot.gd")
const CraftLoot = preload("res://scripts/world/craft_loot.gd")


## kind -> [downloaded model]. All Kenney (mini-shop, mini-arcade, survival, graveyard).
const K := "res://assets/kenney/"
const MODELS := {
	"cupboard": [K + "mini-shop/shelf-boxes.glb"],
	"fridge": [K + "mini-arcade/vending-machine.glb"],
	"crate": [K + "survival/box-large.glb"],
	"shelf": [K + "mini-shop/shelf-bags.glb"],
	"locker": [K + "mini-arcade/vending-machine.glb"],
	"med_cabinet": [K + "mini-shop/shelf-boxes.glb"],
	"register": [K + "mini-shop/cash-register.glb"],
	"toolbox": [K + "survival/chest.glb"],
	"weapon_rack": [K + "mini-shop/shelf-bags.glb"],
	"evidence_locker": [K + "mini-arcade/vending-machine.glb"],
	"altar_chest": [K + "graveyard/altar-stone.glb"],
	"donation_box": [K + "graveyard/pillar-square.glb"],
	"pallet_crate": [K + "survival/box-large.glb"],
}

const KINDS := {
	"cupboard": {"size": Vector3(0.9, 1.8, 0.5), "color": Color(0.5, 0.33, 0.2), "label": "Cupboard"},
	"fridge": {"size": Vector3(0.8, 1.8, 0.7), "color": Color(0.85, 0.88, 0.9), "label": "Fridge"},
	"crate": {"size": Vector3(0.9, 0.7, 0.9), "color": Color(0.72, 0.55, 0.3), "label": "Crate"},
	"shelf": {"size": Vector3(1.6, 1.9, 0.5), "color": Color(0.45, 0.45, 0.52), "label": "Shelf"},
	"locker": {"size": Vector3(0.6, 1.9, 0.6), "color": Color(0.3, 0.42, 0.55), "label": "Locker"},
	"med_cabinet": {"size": Vector3(1.0, 1.8, 0.5), "color": Color(0.82, 0.92, 0.93), "label": "Medical Cabinet"},
	"register": {"size": Vector3(0.6, 0.35, 0.5), "color": Color(0.2, 0.2, 0.24), "label": "Cash Register"},
	"toolbox": {"size": Vector3(0.7, 0.4, 0.35), "color": Color(0.8, 0.2, 0.15), "label": "Toolbox"},
	"weapon_rack": {"size": Vector3(1.4, 1.6, 0.4), "color": Color(0.2, 0.22, 0.25), "label": "Weapon Rack"},
	"evidence_locker": {"size": Vector3(0.8, 1.2, 0.5), "color": Color(0.35, 0.38, 0.42), "label": "Evidence Locker"},
	"altar_chest": {"size": Vector3(1.0, 0.8, 0.55), "color": Color(0.42, 0.18, 0.16), "label": "Altar Chest"},
	"donation_box": {"size": Vector3(0.4, 1.1, 0.4), "color": Color(0.55, 0.5, 0.4), "label": "Donation Box"},
	"pallet_crate": {"size": Vector3(1.2, 1.1, 1.2), "color": Color(0.6, 0.45, 0.25), "label": "Pallet Crate"},
}

@export var loot_id: int = -1
@export var kind: String = "crate"
@export var table: String = "wild"
@export var is_open: bool = false
@export var contents: Array = []   # [{"id": String, "count": int}]
## Prompt name override (e.g. "Wardrobe", "Gun Rack" for a furniture piece baked as a container); "" = the kind's label.
@export var label: String = ""

## Grid (cols x rows) shown when the container is looted through the inventory screen.
const GRID_SIZES := {
	"cupboard": Vector2i(5, 6), "fridge": Vector2i(4, 6), "crate": Vector2i(6, 4), "shelf": Vector2i(6, 5),
	"locker": Vector2i(4, 6), "med_cabinet": Vector2i(4, 4), "register": Vector2i(3, 2), "toolbox": Vector2i(4, 3),
	"weapon_rack": Vector2i(6, 4), "evidence_locker": Vector2i(5, 4), "altar_chest": Vector2i(6, 4),
	"donation_box": Vector2i(3, 3), "pallet_crate": Vector2i(8, 6),
}

## True while `contents` is the default roll (not authored or baked); the bake replaces a default roll with the
## authored row for this loot id.
var contents_rolled := false
var _body_model: Node3D
var _base_color: Color = Color(0.7, 0.55, 0.3)
static var _overlay: StandardMaterial3D


static func _open_overlay() -> StandardMaterial3D:
	if _overlay == null:
		_overlay = StandardMaterial3D.new()
		_overlay.albedo_color = Color(0, 0, 0, 0.45)
		_overlay.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_overlay.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	return _overlay


## Call BEFORE adding to the tree. Builds visuals/collision and, if `contents` is empty, rolls the default contents
## (roll_default_contents). Baked containers do not run this: their exported `contents` are loaded as saved. The bake
## tool overwrites the roll with the authored row. world_seed is kept for API compatibility and is not used.
func setup(p_loot_id: int, p_kind: String, p_table: String, world_seed: int) -> void:
	loot_id = p_loot_id
	kind = p_kind if KINDS.has(p_kind) else "crate"
	table = p_table
	name = "Container_%d" % loot_id
	var def: Dictionary = KINDS[kind]
	var size: Vector3 = def["size"]
	_base_color = def["color"]
	if contents.is_empty():
		roll_default_contents()

	# Visual is a downloaded Kenney model fitted to the container's footprint (no primitive meshes).
	var spec: Array = MODELS.get(kind, MODELS["crate"]) as Array
	var model: Node3D = ModelFit.load_fit(str(spec[0]), size.y)
	if model != null:
		var msz: Vector3 = model.get_meta("size") as Vector3
		model.scale = Vector3(clampf(size.x / maxf(msz.x, 0.01), 0.6, 1.8), 1.0, clampf(size.z / maxf(msz.z, 0.01), 0.6, 1.8))
		model.name = "Body"
		add_child(model)
		_body_model = model
	var cs := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = size
	cs.shape = bs
	cs.position = Vector3(0, size.y * 0.5, 0)
	add_child(cs)


func _ready() -> void:
	add_to_group("interactable")
	add_to_group("loot_container")
	if _body_model == null:   # loaded from a baked scene: setup() did not run, the model is the saved "Body" child
		_body_model = get_node_or_null("Body") as Node3D
		if is_open:   # a container baked (or hand-set) as already searched: nothing left in it
			_set_open(true)
			contents = []
		elif contents.is_empty():   # placed in the editor without contents: same default roll as setup()
			roll_default_contents()
		else:   # baked contents are fixed in the scene: rare armour and hand tools are rolled on top, the same on every peer
			contents = contents + ArmorSystem.bonus_loot(loot_id, table, kind) + ToolLoot.bonus_for(self) \
				+ CraftLoot.bonus_for(self)   # crafting components where people kept them (rags, powder, tape...)
	if not is_open:   # guns only where they would really be kept, plus the deterministic gun bonus (GunLoot)
		contents = GunLoot.adjust_for(self, contents)


## Deterministic default contents from the loot table, seeded by (loot_id, table) only.
func roll_default_contents() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash("%d|%s" % [loot_id, table])
	contents = ItemDB.roll_table(table, rng)
	contents_rolled = true


func get_prompt() -> String:
	var lab := display_name()
	if is_open:
		return ("%s (empty)" % lab) if contents.is_empty() else ("Open %s" % lab)
	return "Search %s" % lab


func display_name() -> String:
	return label if label != "" else str((KINDS.get(kind, KINDS["crate"]) as Dictionary)["label"])


## Loot grid size (grows in rows when the rolled contents need more room).
func grid_size() -> Vector2i:
	var g: Vector2i = GRID_SIZES.get(kind, Vector2i(6, 6))
	var r: Dictionary = preload("res://scripts/player/inventory_grid.gd").pack_loot(contents, g)
	return Vector2i(g.x, maxi(g.y, int(r["rows"])))


func set_contents(arr: Array) -> void:
	contents = arr.duplicate(true)


## First look inside through the inventory screen: marks it searched (darkened, opened signal) without handing out items.
func mark_searched(by = null) -> void:
	if is_open:
		return
	_set_open(true)
	opened.emit(self, by)


func interact(by = null) -> bool:
	if is_open:
		return false
	_set_open(true)
	var leftover: Array = []
	for it in contents:
		var d: Dictionary = it
		if by != null:
			if not ItemDB.give_to(by, str(d["id"]), int(d["count"])):
				leftover.append(d)
		else:
			leftover.append(d)
	contents = []   # everything was handed out or dropped: the grid view must not show it again
	_drop(leftover)
	opened.emit(self, by)
	return true


## Network/state sync: mark opened (or closed) without handing out any items.
func apply_open_state(open: bool) -> void:
	_set_open(open)
	if open:
		contents = []   # opened elsewhere: its loot is gone (same as before Tarkov-style looting)


func _set_open(open: bool) -> void:
	is_open = open
	if _body_model == null:
		return
	# Opened containers are darkened with a translucent overlay so the model keeps its own textures.
	for mi in _body_model.find_children("*", "MeshInstance3D", true, false):
		(mi as MeshInstance3D).material_overlay = _open_overlay() if open else null


func _drop(items: Array) -> void:
	var parent: Node = get_parent()
	if parent == null:
		return
	var i := 0
	for it in items:
		var d: Dictionary = it
		var item = LootItem.create(str(d["id"]), int(d["count"]), -1)
		parent.add_child(item)
		var a := float(i) * 1.9
		item.global_position = global_position + global_transform.basis.z * 0.9 + Vector3(cos(a) * 0.35, 0.05, sin(a) * 0.35)
		if parent.has_method("register_loot"):
			parent.register_loot(item)
		i += 1

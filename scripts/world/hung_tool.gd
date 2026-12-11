extends StaticBody3D
## Pickup body on a hammer / axe hanging on a tool wall (added at runtime by world_tools.gd). Same interaction
## contract as loot_item.gd: group "interactable", get_prompt(), interact(player). Collision layer 8 (items: ray casts
## hit it, players walk through).

const ItemDB := preload("res://scripts/world/item_db.gd")
const ITEM_LAYER := 8
const FRONT := 0.22   ## metres the pickup box reaches out in front of the tool

var item_id: String = ""


func setup(size: Vector3) -> void:
	collision_layer = ITEM_LAYER
	collision_mask = 0
	var cs := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	# The rack's own collision box encloses the hung tools, so the pickup box sticks out in front of it (local +Z is
	# the board's front face): the interact ray meets the tool first.
	bs.size = size + Vector3(0.06, 0.06, FRONT * 2.0)
	cs.shape = bs
	cs.position = Vector3(0.0, 0.0, FRONT)
	add_child(cs)


func _ready() -> void:
	add_to_group("interactable")
	add_to_group("hung_tool")


func get_prompt() -> String:
	return "Take %s" % ItemDB.item_name(item_id)


func interact(by = null) -> bool:
	if by == null or not is_in_group("interactable"):
		return false
	if not ItemDB.give_to(by, item_id, 1):
		return false
	var wt := get_node_or_null("/root/Building/WorldTools")
	var hung := get_parent()
	if wt != null and hung != null:
		wt.take_hung(wt.hung_path(hung))
	return true

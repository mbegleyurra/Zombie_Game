extends RefCounted
## Item pictures for the inventory screen and the HUD hotbar. Baked offline by tools/icons/bake_icons.gd into
## res://assets/icons/<ItemDB id>.png (rendered from each item's own 3D model, transparent background, aspect = grid
## footprint). Items without a baked picture (e.g. new gear added later) get a flat category silhouette
## (_cat_<category>.png), so a slot is never a blank box.
## Usage: const ItemIcons := preload("res://scripts/ui/item_icons.gd"); ItemIcons.icon("ammo_9mm") -> Texture2D

const ItemDB := preload("res://scripts/world/item_db.gd")
const DIR := "res://assets/icons/"
const CATS := ["armor", "helmet", "rig", "backpack", "weapon", "pistol", "melee", "ammo", "medical", "consumable", "material", "item"]
## Empty equipment slot -> silhouette shown faintly inside it.
const SLOT_SILHOUETTE := {
	"helmet": "helmet", "armor": "armor", "rig": "rig", "backpack": "backpack",
	"primary": "weapon", "sling": "weapon", "holster": "pistol", "melee": "melee",
}

static var _cache: Dictionary = {}


## Picture for an item id or inventory key ("9mm", "weapon_m4", "medkit", ...). Never null.
static func icon(id: String) -> Texture2D:
	var cid := ItemDB.canonical(id)
	if _cache.has(cid):
		return _cache[cid]
	var tex: Texture2D = null
	var p := DIR + cid + ".png"
	if ResourceLoader.exists(p):
		tex = load(p) as Texture2D
	if tex == null:
		tex = category_icon(category_of(cid))
	_cache[cid] = tex
	return tex


## True when the item has its own baked picture (not a category fallback).
static func has_own_icon(id: String) -> bool:
	return ResourceLoader.exists(DIR + ItemDB.canonical(id) + ".png")


static func category_of(id: String) -> String:
	var d: Dictionary = ItemDB.get_item(id)
	var es := str(d.get("equip_slot", ""))
	if es == "helmet" or es == "armor":
		return es
	if es == "holster":
		return "pistol"
	var t := str(d.get("type", "item"))
	match t:
		"weapon", "melee", "ammo", "medical", "consumable", "material", "backpack", "rig", "armor", "helmet":
			return t
		"valuable":
			return "material"
	return "item"


static func category_icon(cat: String) -> Texture2D:
	var key := "_cat_" + cat
	if _cache.has(key):
		return _cache[key]
	var p := DIR + key + ".png"
	var tex: Texture2D = load(p) as Texture2D if ResourceLoader.exists(p) else null
	if tex == null and cat != "item":
		tex = category_icon("item")
	if tex == null:
		var img := Image.create(8, 8, false, Image.FORMAT_RGBA8)
		img.fill(Color(0.6, 0.6, 0.6, 0.8))
		tex = ImageTexture.create_from_image(img)
	_cache[key] = tex
	return tex


static func slot_silhouette(slot: String) -> Texture2D:
	return category_icon(str(SLOT_SILHOUETTE.get(slot, "item")))

extends RefCounted
## Crafting components added on top of a BAKED container's fixed contents, where people really kept them: rags in
## wardrobes and dressers, rubbing alcohol under the bathroom sink, duct tape in kitchen drawers and tool chests,
## reloading powder in garages and gun cabinets, gun parts in gun racks and police lockers. Deterministic per
## (loot_id, label, kind, table, room) so every peer agrees, like ToolLoot and ArmorSystem.bonus_loot.
## Runtime-rolled containers get the same items from the ItemDB loot tables instead.

## Container label (world 2 furniture: "Wardrobe", "Tool Chest", ...) -> [[item, chance, min, max], ...].
const BY_LABEL := {
	"Wardrobe": [["cloth", 0.45, 1, 3], ["duct_tape", 0.03, 1, 1]],
	"Robe Cupboard": [["cloth", 0.5, 2, 3]],
	"Dresser": [["cloth", 0.35, 1, 2], ["alcohol", 0.03, 1, 1], ["gunpowder", 0.02, 1, 1], ["gun_parts", 0.012, 1, 1]],
	"Bathroom Sink": [["alcohol", 0.4, 1, 1], ["cloth", 0.15, 1, 1]],
	"Medical Cabinet": [["alcohol", 0.6, 1, 2], ["cloth", 0.35, 1, 3]],
	"Crash Cart": [["alcohol", 0.8, 1, 2], ["cloth", 0.6, 2, 3], ["duct_tape", 0.4, 1, 1]],
	"Kitchen Cupboard": [["duct_tape", 0.18, 1, 1], ["alcohol", 0.12, 1, 1], ["cloth", 0.2, 1, 2]],
	"Tool Chest": [["duct_tape", 0.45, 1, 2], ["gunpowder", 0.22, 1, 2], ["gun_parts", 0.06, 1, 1]],
	"Metal Shelving": [["duct_tape", 0.18, 1, 2], ["gunpowder", 0.08, 1, 2], ["cloth", 0.08, 1, 2]],
	"Wall Shelf": [["duct_tape", 0.1, 1, 1], ["cloth", 0.08, 1, 1]],
	"Shelf Unit": [["duct_tape", 0.12, 1, 1], ["cloth", 0.1, 1, 2]],
	"Filing Cabinet": [["duct_tape", 0.12, 1, 1]],
	"Bottle Shelf": [["alcohol", 0.5, 1, 2]],
	"Drinks Cooler": [["alcohol", 0.1, 1, 1]],
	"Checkout": [["duct_tape", 0.15, 1, 1], ["alcohol", 0.05, 1, 1]],
	"Crate": [["duct_tape", 0.2, 1, 2], ["gunpowder", 0.1, 1, 2], ["cloth", 0.2, 1, 3]],
	"Gun Rack": [["gun_parts", 0.6, 1, 2], ["gunpowder", 0.5, 1, 3]],
	"Gun Cabinet": [["gun_parts", 0.6, 1, 2], ["gunpowder", 0.5, 1, 3]],
	"Ammo Crate": [["gunpowder", 0.8, 2, 4], ["gun_parts", 0.2, 1, 1]],
	"Gear Lockers": [["cloth", 0.3, 1, 2], ["duct_tape", 0.2, 1, 1], ["gunpowder", 0.1, 1, 1], ["gun_parts", 0.08, 1, 1]],
	"Lockers": [["cloth", 0.3, 1, 2], ["duct_tape", 0.2, 1, 1]],
	"Footlocker": [["cloth", 0.4, 1, 2], ["gunpowder", 0.15, 1, 2], ["gun_parts", 0.1, 1, 1]],
	"Evidence Locker": [["gun_parts", 0.4, 1, 2], ["gunpowder", 0.3, 1, 2]],
	"Deposit Boxes": [["gun_parts", 0.05, 1, 1]],
	"Candle Chest": [["cloth", 0.3, 1, 2]],
	"Altar": [["cloth", 0.3, 1, 2]],
}
## Container kind when there is no label (classic world, editor-placed containers).
const BY_KIND := {
	"toolbox": [["duct_tape", 0.4, 1, 2], ["gunpowder", 0.2, 1, 2], ["gun_parts", 0.05, 1, 1]],
	"med_cabinet": [["alcohol", 0.5, 1, 2], ["cloth", 0.3, 1, 2]],
	"weapon_rack": [["gun_parts", 0.5, 1, 2], ["gunpowder", 0.4, 1, 3]],
	"evidence_locker": [["gun_parts", 0.3, 1, 1], ["gunpowder", 0.2, 1, 2]],
	"cupboard": [["cloth", 0.2, 1, 2], ["duct_tape", 0.08, 1, 1]],
	"locker": [["cloth", 0.2, 1, 2], ["duct_tape", 0.1, 1, 1]],
	"crate": [["duct_tape", 0.15, 1, 1], ["gunpowder", 0.06, 1, 1], ["cloth", 0.12, 1, 2]],
	"pallet_crate": [["duct_tape", 0.2, 1, 2], ["gunpowder", 0.08, 1, 2]],
	"shelf": [["duct_tape", 0.12, 1, 1], ["cloth", 0.08, 1, 1]],
	"register": [["duct_tape", 0.1, 1, 1]],
}
## Rooms (world 2 meta "interior_kind") that make an item likelier: reloaders keep powder in the garage, the
## armory keeps spares.
const ROOM_MULT := {
	"garage": {"gunpowder": 1.8, "duct_tape": 1.3},
	"machine_shed": {"gunpowder": 1.6, "gun_parts": 1.5},
	"barn": {"gunpowder": 1.5},
	"hardware_store": {"gunpowder": 2.0, "duct_tape": 1.6},
	"police_armory": {"gun_parts": 2.0, "gunpowder": 2.0},
	"police_office": {"gun_parts": 1.4},
	"hospital_ward": {"alcohol": 1.5, "cloth": 1.5},
	"pharmacy": {"alcohol": 1.8},
}


static func rules(label: String, kind: String) -> Array:
	if BY_LABEL.has(label):
		return BY_LABEL[label]
	return BY_KIND.get(kind, [])


## [] or [{"id", "count"}, ...] for a baked container.
static func bonus(loot_id: int, table: String, kind: String, label: String = "", room: String = "") -> Array:
	if loot_id < 0:
		return []
	var rs: Array = rules(label, kind)
	if rs.is_empty():
		return []
	var mult: Dictionary = ROOM_MULT.get(room, {})
	var rng := RandomNumberGenerator.new()
	rng.seed = hash("craft_bonus|%d|%s|%s|%s|%s" % [loot_id, table, kind, label, room])
	var out: Array = []
	for r in rs:
		var chance := minf(0.95, float(r[1]) * float(mult.get(str(r[0]), 1.0)))
		if rng.randf() < chance:
			out.append({"id": str(r[0]), "count": rng.randi_range(int(r[2]), int(r[3]))})
	return out


## Bonus for a container node (its loot_id / table / kind / label exports and the "interior_kind" meta).
static func bonus_for(c: Node) -> Array:
	return bonus(int(c.get("loot_id")), str(c.get("table")), str(c.get("kind")), str(c.get("label")),
		str(c.get_meta("interior_kind", "")))

extends RefCounted
## Hand tools (hammer, axe) added on top of a BAKED container's fixed contents, where a survivor would really find
## them: toolboxes (mostly hammers), garage / machine-shed / barn / hardware-store / fire-bay shelving, barn and
## warehouse storage. Deterministic per (loot_id, table, kind, room) so every peer agrees, like ArmorSystem.bonus_loot.
## Runtime-rolled containers get tools from the ItemDB loot tables instead.

const ItemDB := preload("res://scripts/world/item_db.gd")

## [hammer chance, axe chance] by container kind (checked first), then by the room it stands in (world 2 meta
## "interior_kind"), then by loot table.
const BY_KIND := {
	"toolbox": [0.55, 0.12],
}
const BY_ROOM := {
	"garage": [0.12, 0.1], "machine_shed": [0.3, 0.3], "barn": [0.2, 0.3], "hardware_store": [0.3, 0.25],
	"fire_station_bay": [0.25, 0.35], "storeroom": [0.05, 0.03], "warehouse_floor": [0.15, 0.1],
}
const BY_TABLE := {
	"barn": [0.2, 0.25], "warehouse": [0.12, 0.08], "farm": [0.04, 0.04],
}


static func chances(table: String, kind: String, room: String) -> Array:
	if BY_KIND.has(kind):
		return BY_KIND[kind]
	if BY_ROOM.has(room):
		return BY_ROOM[room]
	return BY_TABLE.get(table, [0.0, 0.0])


## [] or [{"id": "tool_hammer", "count": 1}, ...] for a baked container.
static func bonus(loot_id: int, table: String, kind: String, room: String = "") -> Array:
	if loot_id < 0:
		return []
	var c: Array = chances(table, kind, room)
	var rng := RandomNumberGenerator.new()
	rng.seed = hash("tool_bonus|%d|%s|%s|%s" % [loot_id, table, kind, room])
	var out: Array = []
	if rng.randf() < float(c[0]):
		out.append({"id": ItemDB.HAMMER, "count": 1})
	if rng.randf() < float(c[1]):
		out.append({"id": ItemDB.AXE, "count": 1})
	return out


## Bonus for a container node (reads its loot_id / table / kind exports and the "interior_kind" meta).
static func bonus_for(c: Node) -> Array:
	return bonus(int(c.get("loot_id")), str(c.get("table")), str(c.get("kind")), str(c.get_meta("interior_kind", "")))

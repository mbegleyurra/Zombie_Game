extends RefCounted
## Worn armour: damage reduction, durability, movement penalty, loot bonus rolls. Static functions only.
## Usage: const ArmorSystem = preload("res://scripts/items/armor_system.gd")
##
## Items live in ItemDB (type "armor", keys below); a worn piece is an item STATE dictionary
##   {"id": String, "durability": float (optional, default max), "max_durability": float (optional)}
## held in an equipment slot ("helmet" or "armor").
##
## Equipment access (contract with the inventory/equipment branch):
##   * player.get_equipped(slot) -> Dictionary / player.set_equipped(slot, state) when the player has them;
##   * otherwise the fallback meta player.get_meta("equipped", {}) = {slot: state} (this branch, tests).
##
## Damage: Player.request_damage picks the struck part (pick_part) on the sender (the host for zombies), the
## part travels with the hit to the owning peer, and Player._hurt calls absorb() once before health drops.
## absorb() applies every worn piece covering that part, wears it down and writes the state back.
##
## Item keys (ItemDB): "equip_slot" ("helmet" / "armor"), "armor_class" (1-4, display), "protection" (0..1 damage
## fraction stopped at full durability), "max_durability", "speed_mult" (<= 1), "parts" (body parts covered),
## "cells" [w, h], "worn_model" / "model" (assets/armor/models/<id>.scn).

const ItemDB = preload("res://scripts/world/item_db.gd")

const SLOTS := ["helmet", "armor"]
const META_KEY := "equipped"
## Zombie swipes / bites carry no body part: this fraction of them land on the head (seeded per player + hit count).
const ZOMBIE_HEAD_CHANCE := 0.25
## Bullets that are not head shots: this fraction hits arms / legs (unprotected), the rest the torso.
const BULLET_LIMB_CHANCE := 0.3
## Durability lost per point of INCOMING damage on a covered part.
const WEAR_PER_DAMAGE := 0.6
## Protection left at 1 durability as a fraction of full protection (linear in between; 0 durability = none).
const WORN_FLOOR := 0.35
## Parts each body region name covers (a vest listing "torso" also covers chest / stomach and vice versa).
const TORSO_PARTS := ["torso", "chest", "stomach", "back"]

## Extra rare armour rolled into BAKED containers (their contents are fixed in the scene, so the loot tables alone
## cannot reach them): table -> [chance per container, [[item_id, weight], ...]]. Kind multipliers below.
const BONUS_LOOT := {
	"police": [0.10, [["armor_police_vest", 5], ["helmet_riot", 5], ["helmet_moto", 1]]],
	"warehouse": [0.05, [["armor_scrap_plate", 4], ["helmet_scrap", 4], ["armor_tire", 3]]],
	"barn": [0.05, [["armor_tire", 4], ["helmet_scrap", 3], ["armor_scrap_plate", 2]]],
	"farm": [0.02, [["armor_tire", 3], ["helmet_moto", 2], ["helmet_scrap", 1]]],
	"gas_station": [0.025, [["helmet_moto", 5], ["armor_tire", 1]]],
	"residential": [0.02, [["helmet_moto", 5], ["armor_tire", 1]]],
}
## Container kinds where armour is actually kept get a higher chance (police lockers, tool chests, crates).
const KIND_MULT := {
	"locker": 2.5, "evidence_locker": 2.0, "weapon_rack": 2.0, "toolbox": 2.0, "pallet_crate": 1.5, "crate": 1.5,
	"fridge": 0.0, "register": 0.0, "med_cabinet": 0.0, "donation_box": 0.0,
}

static var _hit_counter: Dictionary = {}   ## peer id -> hits rolled (seeded part rolls)


# ------------------------------------------------------------------ item data

static func is_armor(id: String) -> bool:
	return str(ItemDB.get_item(id).get("type", "")) == "armor"


static func slot_of(id: String) -> String:
	return str(ItemDB.get_item(id).get("equip_slot", ""))


static func all_armor_ids() -> Array:
	var out: Array = []
	for id in ItemDB.all_ids():
		if is_armor(str(id)):
			out.append(str(id))
	out.sort()
	return out


static func max_durability(id: String) -> float:
	return float(ItemDB.get_item(id).get("max_durability", 0.0))


static func base_protection(id: String) -> float:
	return float(ItemDB.get_item(id).get("protection", 0.0))


## Body parts an item covers ("torso" stands for chest / stomach / back too).
static func covers(id: String, part: String) -> bool:
	var parts: Array = ItemDB.get_item(id).get("parts", []) as Array
	if parts.has(part):
		return true
	if TORSO_PARTS.has(part):
		for p in parts:
			if TORSO_PARTS.has(str(p)):
				return true
	return false


## A fresh item state at full durability.
static func new_state(id: String) -> Dictionary:
	var m := max_durability(id)
	return {"id": id, "durability": m, "max_durability": m}


## Protection fraction of a worn state right now: full at max durability, WORN_FLOOR x full near 0, none when broken.
static func protection_of(state: Dictionary) -> float:
	var id := str(state.get("id", ""))
	if id == "" or not is_armor(id):
		return 0.0
	var mx := float(state.get("max_durability", max_durability(id)))
	var dur := float(state.get("durability", mx))
	if dur <= 0.0 or mx <= 0.0:
		return 0.0
	var frac := clampf(dur / mx, 0.0, 1.0)
	return base_protection(id) * lerpf(WORN_FLOOR, 1.0, frac)


# ------------------------------------------------------------------ equipment access (contract + fallback)

static func get_equipped(player: Object, slot: String) -> Dictionary:
	if player == null:
		return {}
	if player.has_method("get_equipped"):
		var st = player.call("get_equipped", slot)
		return st if st is Dictionary else {}
	var eq = player.get_meta(META_KEY, {}) if player.has_meta(META_KEY) else {}
	return (eq as Dictionary).get(slot, {}) as Dictionary if eq is Dictionary else {}


static func set_equipped(player: Object, slot: String, state: Dictionary) -> void:
	if player == null:
		return
	if player.has_method("set_equipped"):
		player.call("set_equipped", slot, state)
		return
	var eq: Dictionary = (player.get_meta(META_KEY, {}) as Dictionary).duplicate() if player.has_meta(META_KEY) else {}
	if state.is_empty():
		eq.erase(slot)
	else:
		eq[slot] = state
	player.set_meta(META_KEY, eq)


## Puts a fresh (or given) armour state straight into its slot. Returns the previous state ({} if none).
static func wear(player: Object, id: String, state: Dictionary = {}) -> Dictionary:
	var slot := slot_of(id)
	if slot == "":
		return {}
	var old := get_equipped(player, slot)
	set_equipped(player, slot, state if not state.is_empty() else new_state(id))
	return old


## Fallback equip from the grid inventory (used by Player.use_item until the equipment UI lands): takes one `id`
## out of the inventory and wears it; a piece already in that slot goes back into the inventory (an inventory stack
## holds no durability, so a worn piece taken off this way comes back repaired - the equipment UI keeps the state).
static func equip_from_inventory(player: Object, id: String) -> bool:
	if not is_armor(id) or player == null or not player.has_method("remove_item"):
		return false
	if int(player.call("remove_item", id, 1)) <= 0:
		return false
	var old := wear(player, id)
	if not old.is_empty() and player.has_method("add_item"):
		player.call("add_item", str(old.get("id", "")), 1)
	if player.has_method("notice_msg"):
		player.call("notice_msg", "Wearing %s" % ItemDB.item_name(id))
	return true


# ------------------------------------------------------------------ damage

## Struck body part for a hit without a hit point. Head shots are "head"; zombie hits (attacker 0) land on the head
## ZOMBIE_HEAD_CHANCE of the time, otherwise the torso; other bullets hit the torso or (unprotected) limbs. The roll is
## seeded by (peer id, hit number), so it is reproducible and made once, on the sender (the host for zombies).
static func pick_part(player: Object, headshot: bool, attacker: int) -> String:
	if headshot:
		return "head"
	var pid := 1
	if player != null and "peer_id" in player:
		pid = int(player.get("peer_id"))
	var n := int(_hit_counter.get(pid, 0)) + 1
	_hit_counter[pid] = n
	var rng := RandomNumberGenerator.new()
	rng.seed = hash("armor_hit|%d|%d" % [pid, n])
	var r := rng.randf()
	if attacker == 0:
		return "head" if r < ZOMBIE_HEAD_CHANCE else "torso"
	return "limbs" if r < BULLET_LIMB_CHANCE else "torso"


## Reduces `damage` landing on `part` by every worn piece covering it (multiplicative), wears each piece down by
## WEAR_PER_DAMAGE x incoming damage and writes the new state back. Broken pieces (0 durability) stop nothing.
## Returns the damage that gets through. Call on the peer that owns the player's equipment (the owning peer).
static func absorb(player: Node, damage: float, part: String) -> float:
	if player == null or damage <= 0.0 or part == "":
		return damage
	var out := damage
	for slot in SLOTS:
		var st := get_equipped(player, slot)
		var id := str(st.get("id", ""))
		if id == "" or not covers(id, part):
			continue
		var prot := protection_of(st)
		if prot <= 0.0:
			continue
		var incoming := out
		out = incoming * (1.0 - prot)
		var mx := float(st.get("max_durability", max_durability(id)))
		var ns := st.duplicate()
		ns["max_durability"] = mx
		ns["durability"] = maxf(0.0, float(st.get("durability", mx)) - incoming * WEAR_PER_DAMAGE)
		set_equipped(player, slot, ns)
		if float(ns["durability"]) <= 0.0 and player.has_method("notice_msg"):
			player.call("notice_msg", "%s is broken" % ItemDB.item_name(id))
	return out


## Movement speed multiplier from everything worn (product of the items' speed_mult; broken armour still weighs).
static func speed_mult(player: Object) -> float:
	var m := 1.0
	for slot in SLOTS:
		var id := str(get_equipped(player, slot).get("id", ""))
		if id != "":
			m *= float(ItemDB.get_item(id).get("speed_mult", 1.0))
	return m


## Replicated look string "helmet_id|armor_id" for the third-person model on every peer.
static func look_of(player: Object) -> String:
	return "%s|%s" % [str(get_equipped(player, "helmet").get("id", "")), str(get_equipped(player, "armor").get("id", ""))]


## HUD rows: [{slot, id, name, frac (0..1 durability), protection}], only worn slots.
static func hud_rows(player: Object) -> Array:
	var rows: Array = []
	for slot in SLOTS:
		var st := get_equipped(player, slot)
		var id := str(st.get("id", ""))
		if id == "":
			continue
		var mx := float(st.get("max_durability", max_durability(id)))
		var dur := float(st.get("durability", mx))
		rows.append({"slot": slot, "id": id, "name": ItemDB.item_name(id), "frac": clampf(dur / maxf(mx, 0.001), 0.0, 1.0),
			"protection": protection_of(st)})
	return rows


# ------------------------------------------------------------------ loot

## Rare armour added to a baked container's fixed contents, deterministic per (loot_id, table, kind) so every peer
## agrees. [] for most containers.
static func bonus_loot(loot_id: int, table: String, kind: String) -> Array:
	if not BONUS_LOOT.has(table) or loot_id < 0:
		return []
	var spec: Array = BONUS_LOOT[table]
	var chance := float(spec[0]) * float(KIND_MULT.get(kind, 1.0))
	if chance <= 0.0:
		return []
	var rng := RandomNumberGenerator.new()
	rng.seed = hash("armor_bonus|%d|%s|%s" % [loot_id, table, kind])
	if rng.randf() >= chance:
		return []
	var entries: Array = spec[1]
	var total := 0.0
	for e in entries:
		total += float(e[1])
	var r := rng.randf() * total
	for e in entries:
		r -= float(e[1])
		if r <= 0.0:
			return [{"id": str(e[0]), "count": 1}]
	return [{"id": str(entries[entries.size() - 1][0]), "count": 1}]

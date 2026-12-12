extends RefCounted
## Playable characters (owner: "you choose between one of three characters"). Each player picks one per game session
## on the character screen (scripts/ui/character_select.gd, shown by the main menu after Play Solo / Host / Join);
## the choice is Net.character on that peer and Player.character (replicated). It decides the starting kit
## (Player.give_start_loadout) and the home spawn (first spawn AND every respawn, scripts/world/character_spawns.gd).
## Every kit has the pocket knife in the melee slot and a can of food + a bandage in the pockets.
##   farmer  - Country: Remington 870 (4 in the tube + 10 spare shells); the farm farthest from town, on its road
##   soldier - Military: M4 + 2 spare magazines (60 x 5.56) and M1911 + 1 spare magazine (9 x 9mm) carried in a chest
##             rig (with a water bottle); the military base (world marker, see character_spawns.gd)
##   city    - Resident: M1911 + 2 spare magazines (18 x 9mm) in a pocket; downtown next to the most loot
## No choice (tests, dev, `--solo` autostart): DEFAULT, or `--character=farmer|soldier|city` on the command line.

const DEFAULT := "city"
const IDS := ["farmer", "soldier", "city"]

## name, role, blurb, start area text, guns (WeaponDB ids, first = drawn) with equipment slots, spare ammo
## (inventory key -> rounds), worn gear, extra items.
const DATA := {
	"farmer": {
		"name": "Farmer", "role": "Country", "color": Color(0.55, 0.42, 0.22),
		"desc": "Lives out on the farms. Knows the land, keeps the old pump shotgun by the door.",
		"area": "The farm farthest from town, out on the country road.",
		"guns": [["shotgun", "primary"]], "ammo": {"12ga": 10}, "rig": "", "items": [],
	},
	"soldier": {
		"name": "Soldier", "role": "Military", "color": Color(0.32, 0.38, 0.24),
		"desc": "Stationed at the base when it all went down. Rifle, sidearm and a rig to carry the spare magazines.",
		"area": "The military base.",
		"guns": [["m4", "primary"], ["pistol", "holster"]], "ammo": {"556": 60, "9mm": 9}, "rig": "rig_chest",
		"items": ["water"],
	},
	"city": {
		"name": "City Resident", "role": "Survivor", "color": Color(0.3, 0.36, 0.48),
		"desc": "A townie with a pistol in the nightstand. Starts light, but right where the most loot is.",
		"area": "Downtown, next to the area with the most loot.",
		"guns": [["pistol", "holster"]], "ammo": {"9mm": 18}, "rig": "", "items": [],
	},
}


static func is_valid(id: String) -> bool:
	return DATA.has(id)


static func get_data(id: String) -> Dictionary:
	return DATA.get(id if DATA.has(id) else DEFAULT, {})


## `--character=farmer|soldier|city` from the command line ("" when absent or unknown).
static func cmdline() -> String:
	for arg in OS.get_cmdline_args() + OS.get_cmdline_user_args():
		if arg.begins_with("--character="):
			var c := arg.substr(12).strip_edges().to_lower()
			if DATA.has(c):
				return c
	return ""


## One line per kit entry, for the select screen.
static func kit_lines(id: String) -> Array:
	var d := get_data(id)
	var out: Array = []
	for g in (d["guns"] as Array):
		var wd = WeaponDB.get_weapon(str(g[0]))
		out.append("%s (loaded)" % (wd.display_name if wd != null and "display_name" in wd else str(g[0])))
	for cal in (d["ammo"] as Dictionary):
		out.append("%d x %s spare" % [int(d["ammo"][cal]), {"9mm": "9mm", "556": "5.56", "12ga": "12 gauge"}.get(cal, cal)])
	if str(d["rig"]) != "":
		out.append("Chest rig")
	for it in (d["items"] as Array):
		out.append({"water": "Water bottle"}.get(it, it))
	out.append("Pocket knife")
	out.append("Canned food, bandage")
	return out

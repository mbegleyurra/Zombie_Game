extends RefCounted
## Playable characters (owner: "you choose between one of three characters"). Each player picks one per game session
## on the character screen (scripts/ui/character_select.gd, shown by the main menu after Play Solo / Host / Join);
## the choice is Net.character on that peer and Player.character (replicated). It decides the starting kit
## (Player.give_start_loadout) and the home spawn (first spawn AND every respawn, scripts/world/character_spawns.gd).
## Every kit has the pocket knife in the melee slot and a can of food + a bandage in the pockets.
##   hillbilly - Remington 870 (4 in the tube + 10 spare 12 gauge); out in the far countryside near the map edge
##   suburbs   - M1911 (loaded) + 18 spare 9mm (2 magazines); the suburban ring, by a house midway between downtown and the farms
##   city      - no gun (pocket knife only); the middle of the city, right where the most loot is
## Zones go outward city -> suburbs -> farms -> map edge, and so do the three homes.
## No choice (tests, dev, `--solo` autostart): DEFAULT, or `--character=hillbilly|city|suburbs` on the command line.

const DEFAULT := "suburbs"   ## the middle option: pistol, between town and farms (also the old default kit)
const IDS := ["hillbilly", "city", "suburbs"]

## name, role, blurb, start area text, guns (WeaponDB ids, first = drawn) with equipment slots, spare ammo
## (inventory key -> rounds), worn gear, extra items.
const DATA := {
	"hillbilly": {
		"name": "Hillbilly", "role": "Backcountry", "color": Color(0.55, 0.38, 0.2),
		"desc": "Lives way out past the last farm, by the edge of the county. Never goes anywhere without the old pump shotgun.",
		"area": "The far countryside, out by the edge of the map.",
		"guns": [["shotgun", "primary"]], "ammo": {"12ga": 10}, "rig": "", "items": [],
	},
	"city": {
		"name": "City Folk", "role": "Downtown", "color": Color(0.3, 0.36, 0.5),
		"desc": "Downtown apartment dweller. No gun, just a pocket knife, but starts right in the middle of the city, where the most loot is.",
		"area": "The middle of the city, next to the most loot.",
		"guns": [], "ammo": {}, "rig": "", "items": [],
	},
	"suburbs": {
		"name": "Suburbs", "role": "Suburban", "color": Color(0.32, 0.48, 0.34),
		"desc": "Family home on a quiet street between town and the farms. Kept a pistol in the nightstand.",
		"area": "The suburbs, by a house between the city and the farms.",
		"guns": [["pistol", "holster"]], "ammo": {"9mm": 18}, "rig": "", "items": [],
	},
}


static func is_valid(id: String) -> bool:
	return DATA.has(id)


static func get_data(id: String) -> Dictionary:
	return DATA.get(id if DATA.has(id) else DEFAULT, {})


## `--character=hillbilly|city|suburbs` from the command line ("" when absent or unknown).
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
	if (d["guns"] as Array).is_empty():
		out.append("No gun")
	out.append("Pocket knife")
	out.append("Canned food, bandage")
	return out

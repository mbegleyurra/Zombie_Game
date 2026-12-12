class_name WeaponDB
extends RefCounted
## Static registry of every firearm. The game has exactly the four guns of the Kuptchi Retro Weapon Pack
## (assets/kuptchi_weapons): each WeaponData.model is one of its guns (GunMesh key) and the stats follow the
## real firearm the model is. Numbers are tuned for a 100 hp zombie, not copied from energy tables.
##   pistol  - Pistol_01  = Colt M1911 (9mm Luger, single-stack 9 round magazine), semi-auto
##   smg     - SMG_01     = suppressed Micro Uzi (9mm, 20 round magazine, folding stock), full auto
##   m4      - Rifle_01   = M4 carbine / AR-15 flat-top (5.56x45mm, 30 round STANAG magazine), full auto
##   shotgun - Shotgun_01 = Remington 870 pump (12 gauge, 4 round tube), loads one shell at a time
## Reload / draw times are the lengths of the pack's first-person animations, so the hands finish when the gun does.

static var _cache: Dictionary = {}

## Picking up a gun you already own hands over this many magazines of its ammo (was 1).
const DUP_PICKUP_MAGS := 2
## 9mm reserve of the old pistol starting kit (players now start with no gun; tests/legacy_kit.gd still uses it).
const START_RESERVE_9MM := 90
## Every gun id, in slot order. Players start with none of them: guns are found in the world.
const GUN_IDS := ["pistol", "smg", "m4", "shotgun"]
## Ammo item each gun feeds from (WeaponData.caliber values that exist).
const CALIBERS := ["9mm", "556", "12ga"]
## A full kit's reserve of every calibre (about three magazines each, one grid stack each): the old every-gun spawn
## kit, now only used by test kits (tests/full_kit.gd). Players start with no ammo.
const START_RESERVE := {
	"9mm": START_RESERVE_9MM, "556": 120, "12ga": 24,
}
## Backpack of the test full kit (tests/full_kit.gd): the whole arsenal fits its grid. Players start without a pack.
const START_BACKPACK := "backpack_large"


## Rounds granted for picking up a gun that is already owned.
static func dup_pickup_rounds(wd: WeaponData) -> int:
	return int(wd.mag_size) * DUP_PICKUP_MAGS


static func ids() -> Array:
	_ensure()
	return _cache.keys()


static func has_weapon(id: String) -> bool:
	_ensure()
	return _cache.has(id)


static func get_weapon(id: String) -> WeaponData:
	_ensure()
	return _cache.get(id, null)


## Spec sheet for every gun: {id: WeaponData.inspect() dictionary}.
static func inspect_all() -> Dictionary:
	_ensure()
	var out: Dictionary = {}
	for k in _cache.keys():
		out[k] = (_cache[k] as WeaponData).inspect()
	return out


static func _ensure() -> void:
	if not _cache.is_empty():
		return
	_cache["pistol"] = _pistol()
	_cache["smg"] = _smg()
	_cache["m4"] = _m4()
	_cache["shotgun"] = _shotgun()


static func _pistol() -> WeaponData:
	# Colt M1911 chambered in 9x19mm: 9 round single-stack magazine, ~360 m/s from a 5" barrel, semi-auto.
	var w := WeaponData.new()
	w.id = "pistol"
	w.display_name = "M1911 Pistol"
	w.caliber = "9mm"
	w.model = "pistol"
	w.damage = 27.0
	w.headshot_mult = 3.0
	w.penetration = 0.5
	w.max_penetrations = 1
	w.falloff_start = 20.0
	w.falloff_end = 90.0
	w.min_damage_frac = 0.45
	w.muzzle_velocity = 360.0
	w.mag_size = 9
	w.fire_rate_rpm = 380.0
	w.automatic = false
	w.reload_tactical = 1.3    # arms Reload clip (1.5 s) played a little faster: no slide release
	w.reload_empty = 1.5       # arms Reload clip at 1x, ends with the slide release
	w.draw_time = 0.46
	w.spread_deg = 1.1
	w.move_spread_deg = 2.2
	w.recoil_pitch = 1.3
	w.recoil_yaw = 0.5
	w.recoil_scale = 0.5   # halved: pistol kick was too strong
	# snappy muzzle flip that stacks a little, with slight alternating yaw
	w.recoil_pattern = PackedVector2Array([
		Vector2(0.0, 1.7), Vector2(0.25, 1.5), Vector2(-0.3, 1.4), Vector2(0.2, 1.3),
	])
	w.zero_range = 25.0
	w.recoil_recovery = 9.0
	w.sway = 0.8
	w.ads_fov = 62.0
	w.ads_time = 0.18
	w.noise_radius = 45.0
	w.weight = 1.1
	return w


static func _smg() -> WeaponData:
	# Micro Uzi, 9x19mm, suppressed: 20 round magazine, ~350 m/s from the short barrel, full auto ~1100 rpm.
	# The suppressor keeps it quiet (small zombie hearing radius) and soft-shooting.
	var w := WeaponData.new()
	w.id = "smg"
	w.display_name = "Micro Uzi (suppressed)"
	w.caliber = "9mm"
	w.model = "smg"
	w.damage = 22.0
	w.headshot_mult = 3.0
	w.penetration = 0.45
	w.max_penetrations = 1
	w.falloff_start = 15.0
	w.falloff_end = 70.0
	w.min_damage_frac = 0.4
	w.max_range = 200.0
	w.muzzle_velocity = 350.0
	w.mag_size = 20
	w.fire_rate_rpm = 1100.0
	w.automatic = true
	w.reload_tactical = 2.3
	w.reload_empty = 2.75      # arms Reload clip at 1x (mag swap + charging knob)
	w.draw_time = 0.63
	w.spread_deg = 1.9
	w.ads_spread_mult = 0.45
	w.move_spread_deg = 2.4
	w.recoil_pitch = 0.7
	w.recoil_yaw = 0.6
	w.recoil_scale = 0.45
	w.recoil_pattern = PackedVector2Array([
		Vector2(0.0, 1.0), Vector2(0.15, 0.9), Vector2(-0.2, 0.8), Vector2(0.25, 0.75),
		Vector2(-0.3, 0.7), Vector2(0.3, 0.65), Vector2(-0.25, 0.6),
	])
	w.zero_range = 25.0
	w.recoil_recovery = 8.5
	w.sway = 0.9
	w.ads_fov = 60.0
	w.ads_time = 0.22
	w.noise_radius = 22.0
	w.weight = 2.4
	return w


static func _m4() -> WeaponData:
	# 5.56x45mm M4 carbine: 30 rd STANAG magazine, ~880 m/s (14.5" barrel), full auto, flatter recoil.
	var w := WeaponData.new()
	w.id = "m4"
	w.display_name = "M4 Carbine"
	w.caliber = "556"
	w.model = "rifle"
	w.damage = 34.0
	w.headshot_mult = 3.5
	w.penetration = 0.6
	w.max_penetrations = 2
	w.falloff_start = 70.0
	w.falloff_end = 250.0
	w.min_damage_frac = 0.6
	w.max_range = 400.0
	w.muzzle_velocity = 880.0
	w.mag_size = 30
	w.fire_rate_rpm = 750.0
	w.automatic = true
	w.reload_tactical = 2.8
	w.reload_empty = 3.3       # arms Reload clip at 1x (mag swap + charging handle)
	w.draw_time = 0.79
	w.spread_deg = 1.2
	w.move_spread_deg = 2.6
	w.recoil_pitch = 0.9
	w.recoil_yaw = 0.45
	w.recoil_scale = 0.5   # halved: rifle kick was too strong
	w.recoil_pattern = PackedVector2Array([
		Vector2(0.0, 1.3), Vector2(0.05, 1.1), Vector2(-0.1, 0.95), Vector2(0.2, 0.85),
		Vector2(0.3, 0.75), Vector2(0.25, 0.7), Vector2(-0.2, 0.65), Vector2(-0.35, 0.6),
	])
	w.zero_range = 100.0
	w.recoil_recovery = 9.0
	w.sway = 1.0
	w.ads_fov = 54.0
	w.ads_time = 0.25
	w.noise_radius = 85.0
	w.weight = 3.2
	return w


static func _shotgun() -> WeaponData:
	# Remington 870, 12 gauge 00 buckshot: 8 pellets, ~400 m/s, 4 round tube (+1 chambered).
	var w := WeaponData.new()
	w.id = "shotgun"
	w.display_name = "Remington 870"
	w.caliber = "12ga"
	w.model = "shotgun"
	w.damage = 13.0           # per pellet
	w.pellets = 8
	w.headshot_mult = 2.0
	w.penetration = 0.25
	w.max_penetrations = 1
	w.falloff_start = 8.0
	w.falloff_end = 40.0
	w.min_damage_frac = 0.1
	w.max_range = 80.0
	w.muzzle_velocity = 400.0
	w.mag_size = 4
	w.fire_rate_rpm = 63.0    # shot + pump: the arms Fire clip (0.96 s) at 1x
	w.automatic = false
	w.per_round_reload = true
	w.reload_start_time = 0.42  # arms ReloadStart: support hand leaves the pump for the shell pouch
	w.round_time = 0.67         # arms ReloadStep: one shell pushed into the loading port
	w.reload_end_time = 1.0     # arms ReloadEnd: hand back on the pump (played a little faster)
	w.chamber_time = 1.0        # same clip; it racks the pump, which chambers a shell when empty
	w.reload_tactical = 0.67
	w.reload_empty = 0.67
	w.draw_time = 0.96
	w.spread_deg = 3.8
	w.ads_spread_mult = 0.75
	w.move_spread_deg = 1.5
	w.recoil_pitch = 6.0
	w.recoil_yaw = 1.2
	w.recoil_scale = 0.5   # halved like the other guns: 4 quick shots used to leave the view 20-26 deg up
	w.recoil_permanent = 0.12   # a big shove that the shooter brings back down before the next pump
	# one heavy kick per pump cycle, drifting right
	w.recoil_pattern = PackedVector2Array([Vector2(0.45, 6.2)])
	w.zero_range = 30.0
	w.recoil_recovery = 14.0
	w.sway = 1.1
	w.ads_fov = 64.0
	w.ads_time = 0.28
	w.noise_radius = 100.0
	w.weight = 3.6
	return w

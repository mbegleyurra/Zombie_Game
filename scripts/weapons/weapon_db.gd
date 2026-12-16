class_name WeaponDB
extends RefCounted
## Static registry of every firearm: ten real-world guns. Four are the rigged guns of the Kuptchi Retro Weapon Pack
## (assets/kuptchi_weapons), six are static models from Quaternius' Ultimate Gun Pack (assets/quaternius_guns, CC0)
## held with the closest Kuptchi arms animation set (GunMesh.style). Each WeaponData.model is a GunMesh key and the
## stats follow the real firearm the model is. Numbers are tuned for a 100 hp zombie, not copied from energy tables.
##   pistol  - Pistol_01  = Colt M1911 (9mm Luger, single-stack 9 round magazine), semi-auto
##   smg     - SMG_01     = suppressed Micro Uzi (9mm, 20 round magazine, folding stock), full auto
##   m4      - Rifle_01   = M4 carbine / AR-15 flat-top (5.56x45mm, 30 round STANAG magazine), full auto
##   shotgun - Shotgun_01 = Remington 870 pump (12 gauge, 4 round tube), loads one shell at a time
##   glock    - Pistol_5         = Glock 17 (9mm, 17 round magazine), semi-auto service pistol
##   revolver - Revolver_2       = S&W 686 4" (.357 Magnum, 6 round cylinder), double action, speed-loader reload
##   apc9     - SubmachineGun_2  = B&T APC9 (9mm, 30 round magazine, folding stock), full auto police SMG
##   akm      - AssaultRifle_2   = AKM (7.62x39mm, 30 round magazine, wood furniture), full auto
##   rem700   - SniperRifle_6    = Remington 700 hunting rifle (.308 Win, 5 round box, 3-9x40 scope), bolt action
##   sawedoff - Shotgun_SawedOff = sawed-off side-by-side double barrel (12 gauge, 2 barrels), break action
## Reload / draw times are the lengths of the pack's first-person animations, so the hands finish when the gun does
## (the static guns play their style's clips stretched to their own times).

static var _cache: Dictionary = {}

## Picking up a gun you already own hands over this many magazines of its ammo (was 1).
const DUP_PICKUP_MAGS := 2
## 9mm reserve of the old pistol starting kit (players now start with no gun; tests/legacy_kit.gd still uses it).
const START_RESERVE_9MM := 90
## Every gun id, in slot order. Players start with none of them: guns are found in the world.
const GUN_IDS := ["pistol", "glock", "revolver", "smg", "apc9", "m4", "akm", "rem700", "shotgun", "sawedoff"]
## Ammo item each gun feeds from (WeaponData.caliber values that exist).
const CALIBERS := ["9mm", "357", "556", "762", "308", "12ga"]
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
	_cache["glock"] = _glock()
	_cache["revolver"] = _revolver()
	_cache["apc9"] = _apc9()
	_cache["akm"] = _akm()
	_cache["rem700"] = _rem700()
	_cache["sawedoff"] = _sawedoff()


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


static func _glock() -> WeaponData:
	# Glock 17, 9x19mm: 17 round double-stack magazine, ~375 m/s from the 4.5" barrel, semi-auto. Lighter, flatter and
	# quicker to follow up than the M1911 (polymer frame, low bore axis), same round.
	var w := WeaponData.new()
	w.id = "glock"
	w.display_name = "Glock 17"
	w.caliber = "9mm"
	w.model = "glock"
	w.damage = 26.0
	w.headshot_mult = 3.0
	w.penetration = 0.5
	w.max_penetrations = 1
	w.falloff_start = 20.0
	w.falloff_end = 90.0
	w.min_damage_frac = 0.45
	w.muzzle_velocity = 375.0
	w.mag_size = 17
	w.fire_rate_rpm = 450.0
	w.automatic = false
	w.reload_tactical = 1.35   # pistol arms Reload clip (1.5 s), a little faster
	w.reload_empty = 1.6       # plus the slide release
	w.draw_time = 0.46
	w.spread_deg = 1.05
	w.move_spread_deg = 2.2
	w.recoil_pitch = 1.1
	w.recoil_yaw = 0.45
	w.recoil_scale = 0.45
	w.recoil_pattern = PackedVector2Array([
		Vector2(0.0, 1.5), Vector2(-0.2, 1.35), Vector2(0.25, 1.25), Vector2(-0.15, 1.2),
	])
	w.zero_range = 25.0
	w.recoil_recovery = 9.5
	w.sway = 0.75
	w.ads_fov = 62.0
	w.ads_time = 0.17
	w.noise_radius = 45.0
	w.weight = 0.9
	return w


static func _revolver() -> WeaponData:
	# Smith & Wesson 686, 4" barrel, .357 Magnum: six round cylinder, ~440 m/s, heavy double-action pull. Hits hard,
	# kicks hard, slow to reload (eject the empties, speed loader, close the cylinder).
	var w := WeaponData.new()
	w.id = "revolver"
	w.display_name = "S&W 686 .357"
	w.caliber = "357"
	w.model = "revolver"
	w.revolver = true
	w.damage = 52.0
	w.headshot_mult = 3.0
	w.penetration = 0.7
	w.max_penetrations = 1
	w.falloff_start = 25.0
	w.falloff_end = 110.0
	w.min_damage_frac = 0.5
	w.muzzle_velocity = 440.0
	w.mag_size = 6
	w.fire_rate_rpm = 160.0    # double-action trigger pull
	w.automatic = false
	w.reload_tactical = 2.4    # pistol arms Reload clip stretched: no tactical reload on a revolver, the cylinder is emptied
	w.reload_empty = 2.4
	w.draw_time = 0.5
	w.spread_deg = 0.95
	w.move_spread_deg = 2.4
	w.recoil_pitch = 3.0
	w.recoil_yaw = 0.8
	w.recoil_scale = 0.5
	w.recoil_permanent = 0.15
	w.recoil_pattern = PackedVector2Array([Vector2(0.2, 3.4), Vector2(-0.3, 3.2)])
	w.zero_range = 25.0
	w.recoil_recovery = 8.0
	w.sway = 0.9
	w.ads_fov = 60.0
	w.ads_time = 0.2
	w.noise_radius = 70.0
	w.weight = 1.2
	return w


static func _apc9() -> WeaponData:
	# B&T APC9 (police / SWAT SMG), 9x19mm: 30 round magazine, ~380 m/s, full auto ~900 rpm, stock extended.
	# Soft shooting and steady (straight-blowback with a heavy bolt and a stock), but loud: no suppressor.
	var w := WeaponData.new()
	w.id = "apc9"
	w.display_name = "B&T APC9"
	w.caliber = "9mm"
	w.model = "apc9"
	w.damage = 23.0
	w.headshot_mult = 3.0
	w.penetration = 0.45
	w.max_penetrations = 1
	w.falloff_start = 20.0
	w.falloff_end = 85.0
	w.min_damage_frac = 0.42
	w.max_range = 220.0
	w.muzzle_velocity = 380.0
	w.mag_size = 30
	w.fire_rate_rpm = 900.0
	w.automatic = true
	w.reload_tactical = 2.5    # rifle arms Reload clip (3.3 s) played faster: short gun, short magazine
	w.reload_empty = 2.9
	w.draw_time = 0.7
	w.spread_deg = 1.5
	w.ads_spread_mult = 0.4
	w.move_spread_deg = 2.3
	w.recoil_pitch = 0.6
	w.recoil_yaw = 0.45
	w.recoil_scale = 0.42
	w.recoil_pattern = PackedVector2Array([
		Vector2(0.0, 0.95), Vector2(0.1, 0.85), Vector2(-0.15, 0.75), Vector2(0.2, 0.7),
		Vector2(-0.2, 0.65), Vector2(0.15, 0.6),
	])
	w.zero_range = 50.0
	w.recoil_recovery = 9.0
	w.sway = 0.9
	w.ads_fov = 58.0
	w.ads_time = 0.22
	w.noise_radius = 70.0
	w.weight = 2.6
	return w


static func _akm() -> WeaponData:
	# AKM, 7.62x39mm: 30 round magazine, ~715 m/s, full auto 600 rpm. Heavier bullet than the M4's 5.56 (more damage
	# and penetration, more drop), with a rougher, climbing and wandering recoil.
	var w := WeaponData.new()
	w.id = "akm"
	w.display_name = "AKM"
	w.caliber = "762"
	w.model = "akm"
	w.damage = 40.0
	w.headshot_mult = 3.5
	w.penetration = 0.7
	w.max_penetrations = 2
	w.falloff_start = 60.0
	w.falloff_end = 220.0
	w.min_damage_frac = 0.55
	w.max_range = 380.0
	w.muzzle_velocity = 715.0
	w.mag_size = 30
	w.fire_rate_rpm = 600.0
	w.automatic = true
	w.reload_tactical = 2.9
	w.reload_empty = 3.4       # rifle arms Reload clip (3.3 s) at about 1x, plus the charging handle
	w.draw_time = 0.85
	w.spread_deg = 1.4
	w.move_spread_deg = 2.8
	w.recoil_pitch = 1.2
	w.recoil_yaw = 0.7
	w.recoil_scale = 0.55
	w.recoil_pattern = PackedVector2Array([
		Vector2(0.0, 1.6), Vector2(0.15, 1.4), Vector2(-0.25, 1.25), Vector2(0.35, 1.1),
		Vector2(0.45, 1.0), Vector2(-0.4, 0.95), Vector2(-0.5, 0.9), Vector2(0.45, 0.85),
	])
	w.zero_range = 100.0
	w.recoil_recovery = 8.0
	w.sway = 1.1
	w.ads_fov = 55.0
	w.ads_time = 0.27
	w.noise_radius = 95.0
	w.weight = 3.6
	return w


static func _rem700() -> WeaponData:
	# Remington 700 deer rifle, .308 Winchester: 5 round box magazine, ~850 m/s, bolt action, 3-9x40 scope (ADS ~4x:
	# the view narrows to ads_fov and the scope picture comes up). One body hit nearly drops a zombie and the round
	# goes through several; every shot is a bolt cycle (fire_rate), and from the hip it is clumsy.
	var w := WeaponData.new()
	w.id = "rem700"
	w.display_name = "Remington 700 (scoped)"
	w.caliber = "308"
	w.model = "rem700"
	w.damage = 95.0
	w.headshot_mult = 4.0
	w.penetration = 0.8
	w.max_penetrations = 3
	w.falloff_start = 150.0
	w.falloff_end = 500.0
	w.min_damage_frac = 0.7
	w.max_range = 800.0
	w.muzzle_velocity = 850.0
	w.mag_size = 5
	w.fire_rate_rpm = 45.0     # bolt worked between shots
	w.automatic = false
	w.reload_tactical = 3.0
	w.reload_empty = 3.4
	w.draw_time = 0.95
	w.spread_deg = 2.4
	w.ads_spread_mult = 0.04
	w.move_spread_deg = 3.5
	w.recoil_pitch = 4.0
	w.recoil_yaw = 0.6
	w.recoil_scale = 0.55
	w.recoil_permanent = 0.15
	w.recoil_pattern = PackedVector2Array([Vector2(0.3, 4.5)])
	w.zero_range = 100.0
	w.recoil_recovery = 10.0
	w.sway = 1.25
	w.ads_fov = 18.0
	w.ads_time = 0.35
	w.noise_radius = 130.0
	w.weight = 4.2
	return w


static func _sawedoff() -> WeaponData:
	# Sawed-off side-by-side 12 gauge, 00 buckshot: two barrels, two triggers, ~360 m/s from the short tubes, wide
	# pattern. Break open, both shells in, snap shut: the whole load goes in at once (no "+1": revolver rules).
	var w := WeaponData.new()
	w.id = "sawedoff"
	w.display_name = "Sawed-off Double Barrel"
	w.caliber = "12ga"
	w.model = "sawedoff"
	w.revolver = true
	w.damage = 13.0           # per pellet
	w.pellets = 8
	w.headshot_mult = 2.0
	w.penetration = 0.25
	w.max_penetrations = 1
	w.falloff_start = 6.0
	w.falloff_end = 30.0
	w.min_damage_frac = 0.1
	w.max_range = 60.0
	w.muzzle_velocity = 360.0
	w.mag_size = 2
	w.fire_rate_rpm = 240.0   # second trigger right after the first
	w.automatic = false
	w.reload_tactical = 2.4   # Micro Uzi arms Reload clip (2.75 s) played a little faster: break, two shells, close
	w.reload_empty = 2.4
	w.draw_time = 0.7
	w.spread_deg = 5.2
	w.ads_spread_mult = 0.8
	w.move_spread_deg = 1.5
	w.recoil_pitch = 7.0
	w.recoil_yaw = 1.5
	w.recoil_scale = 0.5
	w.recoil_permanent = 0.12
	w.recoil_pattern = PackedVector2Array([Vector2(-0.5, 7.0), Vector2(0.6, 7.0)])
	w.zero_range = 20.0
	w.recoil_recovery = 13.0
	w.sway = 1.0
	w.ads_fov = 66.0
	w.ads_time = 0.24
	w.noise_radius = 105.0
	w.weight = 2.6
	return w

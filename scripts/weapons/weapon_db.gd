class_name WeaponDB
extends RefCounted
## Static registry of every firearm. Real-world references in comments;
## numbers are tuned for a 100 hp zombie, not copied from energy tables.

static var _cache: Dictionary = {}

## Picking up a gun you already own hands over this many magazines of its ammo (was 1).
const DUP_PICKUP_MAGS := 2
## Rounds in the reserve the player starts with for the starting pistol (was 45).
const START_RESERVE_9MM := 90
## Starting reserve of every calibre (players spawn with every gun): about three magazines each, one grid stack each.
const START_RESERVE := {
	"9mm": START_RESERVE_9MM, "762": 80, "556": 120, "12ga": 24, "545": 72, "68": 90, "300": 120,
}
## Worn from the first spawn so the whole arsenal fits the grid (16 x 6 cells).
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
	_cache["ak"] = _ak()
	_cache["m4"] = _m4()
	_cache["shotgun"] = _shotgun()
	_cache["hunting"] = _hunting()
	_cache["ar"] = _ar()
	_cache["ar_t1"] = _ar_tier(1)
	_cache["ar_t2"] = _ar_tier(2)
	_cache["ar_t3"] = _ar_tier(3)


static func _pistol() -> WeaponData:
	# .357 Magnum double-action revolver (the model is a revolver: pistol_001 + its swing-out drum). Six rounds in the
	# cylinder and nothing else: no "+1" chamber (WeaponData.revolver). ~440 m/s from a 4" barrel, double-action pull,
	# speedloader reload (the same time whether 1 or 6 were fired: the cylinder is always dumped).
	# The weapon id stays "pistol" and the ammo item key stays "9mm" (saves, baked loot markers and recipes use them);
	# the item is named ".357 Magnum Rounds" for the player.
	var w := WeaponData.new()
	w.id = "pistol"
	w.display_name = ".357 Revolver"
	w.caliber = "9mm"
	w.model = "pistol"
	w.revolver = true
	w.damage = 44.0
	w.headshot_mult = 3.0
	w.penetration = 0.6
	w.max_penetrations = 1
	w.falloff_start = 25.0
	w.falloff_end = 100.0
	w.min_damage_frac = 0.5
	w.muzzle_velocity = 440.0
	w.mag_size = 6
	w.fire_rate_rpm = 170.0   # heavy double-action trigger
	w.automatic = false
	w.reload_tactical = 2.8
	w.reload_empty = 2.8
	w.spread_deg = 1.0
	w.move_spread_deg = 2.2
	w.recoil_pitch = 2.6
	w.recoil_yaw = 0.6
	w.recoil_scale = 0.5   # halved like every gun
	# a magnum's big muzzle flip, settling a little over the cylinder
	w.recoil_pattern = PackedVector2Array([
		Vector2(0.0, 2.6), Vector2(0.3, 2.4), Vector2(-0.3, 2.3),
	])
	w.zero_range = 25.0
	w.recoil_recovery = 9.0
	w.sway = 0.8
	w.ads_fov = 62.0
	w.ads_time = 0.12
	w.sight_height = 0.07
	w.ads_eye_relief = 0.42   # two-handed, arms extended: rear sight well out in front of the eye
	w.noise_radius = 45.0
	w.weight = 0.9
	return w


static func _ak() -> WeaponData:
	# 7.62x39mm AK-style: 30 rd mag, ~715 m/s, full auto, hard climbing recoil.
	var w := WeaponData.new()
	w.id = "ak"
	w.display_name = "AK-47"
	w.caliber = "762"
	w.model = "ak"
	w.damage = 42.0
	w.headshot_mult = 3.5
	w.penetration = 0.65
	w.max_penetrations = 2
	w.falloff_start = 60.0
	w.falloff_end = 220.0
	w.min_damage_frac = 0.6
	w.muzzle_velocity = 715.0
	w.mag_size = 30
	w.fire_rate_rpm = 600.0
	w.automatic = true
	w.reload_tactical = 2.3
	w.reload_empty = 3.0
	w.spread_deg = 1.6
	w.move_spread_deg = 3.0
	w.recoil_pitch = 1.1
	w.recoil_yaw = 0.8
	w.recoil_scale = 0.5   # halved: rifle kick was too strong
	w.recoil_pattern = PackedVector2Array([
		Vector2(0.0, 1.9), Vector2(0.1, 1.6), Vector2(-0.1, 1.4), Vector2(0.3, 1.2),
		Vector2(0.5, 1.0), Vector2(0.6, 0.9), Vector2(0.3, 0.8), Vector2(-0.4, 0.8),
		Vector2(-0.7, 0.7), Vector2(-0.5, 0.7), Vector2(0.2, 0.6),
	])
	w.zero_range = 100.0
	w.recoil_recovery = 7.0
	w.sway = 1.2
	w.ads_fov = 56.0
	w.ads_time = 0.2
	w.sight_height = 0.085
	w.ads_eye_relief = 0.0   # shouldered: eye at the cheek weld
	w.noise_radius = 90.0
	w.weight = 3.6
	return w


static func _m4() -> WeaponData:
	# 5.56x45mm M4-style: 30 rd mag, ~880 m/s (carbine), full auto, flatter recoil.
	var w := WeaponData.new()
	w.id = "m4"
	w.display_name = "M4 Carbine"
	w.caliber = "556"
	w.model = "m4"
	w.damage = 34.0
	w.headshot_mult = 3.5
	w.penetration = 0.6
	w.max_penetrations = 2
	w.falloff_start = 70.0
	w.falloff_end = 250.0
	w.min_damage_frac = 0.6
	w.muzzle_velocity = 880.0
	w.mag_size = 30
	w.fire_rate_rpm = 750.0
	w.automatic = true
	w.reload_tactical = 2.0
	w.reload_empty = 2.7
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
	w.ads_time = 0.17
	w.sight_height = 0.09
	w.ads_eye_relief = 0.0   # shouldered: eye at the cheek weld
	w.noise_radius = 85.0
	w.weight = 3.2
	return w


static func _shotgun() -> WeaponData:
	# 12 gauge pump, 00 buckshot: 8 pellets, ~400 m/s, tube of 6 + 1 chambered.
	var w := WeaponData.new()
	w.id = "shotgun"
	w.display_name = "Pump Shotgun"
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
	w.mag_size = 6
	w.fire_rate_rpm = 72.0    # pump cycle
	w.automatic = false
	w.per_round_reload = true
	w.round_time = 0.6
	w.chamber_time = 0.55
	w.reload_tactical = 0.6
	w.reload_empty = 0.6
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
	w.ads_time = 0.2
	w.sight_height = 0.075
	w.ads_eye_relief = 0.0   # shouldered: eye at the cheek weld
	w.noise_radius = 100.0
	w.weight = 3.4
	return w


static func _hunting() -> WeaponData:
	# 7.62x51mm bolt-action hunting rifle with scope: 5 rd, ~850 m/s.
	var w := WeaponData.new()
	w.id = "hunting"
	w.display_name = "Hunting Rifle"
	w.caliber = "762"
	w.model = "hunting"
	w.damage = 95.0
	w.headshot_mult = 4.0
	w.penetration = 0.8
	w.max_penetrations = 3
	w.falloff_start = 200.0
	w.falloff_end = 600.0
	w.min_damage_frac = 0.7
	w.max_range = 600.0
	w.muzzle_velocity = 850.0
	w.mag_size = 5
	w.fire_rate_rpm = 48.0    # bolt cycle
	w.automatic = false
	w.reload_tactical = 3.0
	w.reload_empty = 3.4
	w.spread_deg = 0.9
	w.ads_spread_mult = 0.08
	w.move_spread_deg = 3.5
	w.recoil_pitch = 3.4
	w.recoil_yaw = 0.5
	# bolt gun: one big, slow kick with a rolling yaw
	w.recoil_pattern = PackedVector2Array([Vector2(-0.3, 3.6)])
	w.recoil_scale = 0.5   # halved like the other guns (was ~10 deg of climb after 4 shots)
	w.recoil_permanent = 0.12   # sharp kick that settles back onto the target during the bolt cycle
	w.zero_range = 150.0
	w.recoil_recovery = 9.0
	w.sway = 1.5
	w.ads_fov = 22.0
	w.ads_time = 0.28
	w.sight_height = 0.115
	w.ads_eye_relief = 0.0   # cheek weld puts the scope eyepiece ~16 cm from the eye: its rim frames the view
	w.noise_radius = 130.0
	w.weight = 4.0
	return w


static func _ar() -> WeaponData:
	# 5.56x45mm battle/assault rifle (SCAR-L / AR-15 class): 20 rd mag, ~940 m/s, selective-fire run as full auto.
	# Hits harder and reaches further than the pistol and the M4; slower rate and heavier kick than the M4.
	var w := WeaponData.new()
	w.id = "ar"
	w.display_name = "Assault Rifle"
	w.caliber = "556"
	w.model = "ar"
	w.damage = 46.0
	w.headshot_mult = 3.5
	w.penetration = 0.65
	w.max_penetrations = 2
	w.falloff_start = 90.0
	w.falloff_end = 320.0
	w.min_damage_frac = 0.65
	w.max_range = 400.0
	w.muzzle_velocity = 940.0
	w.mag_size = 20
	w.fire_rate_rpm = 540.0
	w.automatic = true
	w.reload_tactical = 2.4
	w.reload_empty = 3.1
	w.spread_deg = 1.0
	w.ads_spread_mult = 0.3
	w.move_spread_deg = 2.8
	w.recoil_pitch = 1.4
	w.recoil_yaw = 0.55
	w.recoil_scale = 0.5   # halved: rifle kick was too strong (AR tiers inherit)
	# firm climb that settles into a slow left/right drift
	w.recoil_pattern = PackedVector2Array([
		Vector2(0.0, 1.8), Vector2(0.1, 1.5), Vector2(-0.15, 1.3), Vector2(0.25, 1.15),
		Vector2(0.35, 1.0), Vector2(0.3, 0.9), Vector2(-0.25, 0.85), Vector2(-0.4, 0.8),
	])
	w.zero_range = 120.0
	w.recoil_recovery = 7.5
	w.sway = 1.15
	w.ads_fov = 50.0
	w.ads_time = 0.19
	w.sight_height = 0.1
	w.ads_eye_relief = 0.0   # shouldered: eye at the cheek weld behind the compact optic
	w.noise_radius = 95.0
	w.weight = 3.8
	return w


## Workbench-crafted assault rifles. Each tier is the base "ar" retuned: more damage, faster fire,
## bigger magazine, and its own ammo type (545 / 68 / 300) that is crafted at the workbench.
static func _ar_tier(tier: int) -> WeaponData:
	var w := _ar()
	w.id = "ar_t%d" % tier
	w.model = w.id
	match tier:
		1:
			w.display_name = "Scrapper AR (Mk1)"
			w.caliber = "545"
			w.damage = 44.0
			w.fire_rate_rpm = 560.0
			w.mag_size = 24
			w.weight = 3.6
		2:
			w.display_name = "Marauder AR (Mk2)"
			w.caliber = "68"
			w.damage = 56.0
			w.penetration = 0.7
			w.fire_rate_rpm = 640.0
			w.mag_size = 30
			w.muzzle_velocity = 960.0
			w.reload_tactical = 2.2
			w.reload_empty = 2.9
			w.weight = 3.9
		_:
			w.display_name = "Reaper AR (Mk3)"
			w.caliber = "300"
			w.damage = 68.0
			w.penetration = 0.75
			w.max_penetrations = 3
			w.fire_rate_rpm = 720.0
			w.mag_size = 40
			w.muzzle_velocity = 1000.0
			w.reload_tactical = 2.1
			w.reload_empty = 2.8
			w.weight = 4.2
	return w

extends SceneTree
## QA gate regression (RAT): "recoil halved", extended to every gun after the tester found the shotgun and hunting rifle
## left out (4 quick shotgun shots left the view 20-26 deg up, the hunting rifle about 10 deg).
## OLD_* are the shot-0 pitch kicks of the original tuning (b2f39f0..634bfb3). The raw per-weapon kick (recoil_scale
## times the pattern, before the global WeaponData.RECOIL_GAIN feel multiplier the owner added later) must be ~50% of
## that for every gun. Then a rapid-fire check: 4 shots at the gun's max rate through WeaponController's recoil model
## (permanent share + recoverable share that springs back at recoil_recovery) must leave the view less than
## MAX_CLIMB_4 degrees up a second after the last shot, while each single kick stays a real kick (>= MIN_KICK deg).
## Run: godot --headless --path . --script res://tests/t_qa_recoil.gd
## pistol: the sidearm is now a .357 revolver; its reference is the revolver's own unhalved kick (2.6), not the 9 mm's.
const OLD := {"pistol": 2.6, "ak": 1.9, "m4": 1.3, "ar": 1.8, "ar_t1": 1.8, "ar_t2": 1.8, "ar_t3": 1.8, "shotgun": 6.2, "hunting": 3.6}
const MAX_CLIMB_4 := 4.0
const MIN_KICK := 0.9   ## the 5.56 carbine is the softest at 0.97 deg
var fails := 0

func check(cond: bool, label: String) -> void:
	if cond:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label)


## Mirrors WeaponController._fire_shot / _update_recoil at 60 fps: degrees of pitch left `settle` s after `shots`
## shots fired back to back at the gun's max rate.
func _climb(wd: WeaponData, shots: int, settle: float) -> float:
	var dt := 1.0 / 60.0
	var gap := wd.seconds_between_shots()
	var pitch := 0.0
	var target := 0.0
	var cur := 0.0
	var idle := 0.0
	var t := 0.0
	var next_shot := 0.0
	var fired := 0
	var end_t := gap * float(shots - 1) + settle
	while t <= end_t:
		if fired < shots and t >= next_shot:
			var k := wd.kick_for_shot(fired).y
			pitch += k * wd.recoil_permanent
			target += k * (1.0 - wd.recoil_permanent)
			idle = 0.0
			fired += 1
			next_shot += gap
		var prev := cur
		cur = lerpf(cur, target, clampf(dt * 30.0, 0.0, 1.0))
		pitch += cur - prev
		if idle > 0.05:
			target = move_toward(target, 0.0, wd.recoil_recovery * dt)
		idle += dt
		t += dt
	return pitch


func _init() -> void:
	for id in OLD.keys():
		var wd: WeaponData = WeaponDB.get_weapon(id)
		if wd == null:
			check(false, "%s exists" % id)
			continue
		var raw: float = wd.kick_for_shot(0).y / WeaponData.RECOIL_GAIN
		var ratio: float = raw / float(OLD[id])
		check(ratio >= 0.45 and ratio <= 0.55, "%s kick is ~50%% of the old value (ratio %.2f)" % [id, ratio])
		var kick := wd.kick_for_shot(0).y
		check(kick >= MIN_KICK, "%s still kicks visibly (%.2f deg per shot)" % [id, kick])
		var climb := _climb(wd, 4, 1.0)
		check(climb < MAX_CLIMB_4, "%s: 4 quick shots leave the view %.2f deg up after 1 s (< %.1f)" % [id, climb, MAX_CLIMB_4])
	quit(1 if fails > 0 else 0)

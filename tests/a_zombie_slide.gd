extends SceneTree
## Zombie foot slide, measured like the tester: for each kind, the stance foot's (the lower foot's) horizontal world
## speed vs the body's ground speed over 4 s of chasing a standing player (and of wandering). slip = stance-foot
## travel / body travel (0 % = feet planted, 100 % = pure skating). Also prints each model's clip ground speeds.
## REAL TIME (no --fixed-fps). Run: godot --headless --path . --script res://tests/a_zombie_slide.gd

var player
var sp
var fails := 0
const TARGET_SLIP := 0.35


func check(cond: bool, label: String) -> void:
	if cond:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label)


func _initialize() -> void:
	_run.call_deferred()


func _pf(n: int) -> void:
	for _i in n:
		await physics_frame


func _foot(z: Zombie, side: String) -> Vector3:
	return z._rig.joint(z._rig.b(side + "Foot"))


var _probe: Node


func _make_probe() -> void:
	var gs := GDScript.new()
	gs.source_code = "extends Node\nsignal tick\nfunc _process(_d: float) -> void:\n\ttick.emit()\n"
	gs.reload()
	_probe = Node.new()
	_probe.set_script(gs)
	_probe.process_priority = 1000000
	root.add_child(_probe)


func _slide(z: Zombie, secs: float) -> Dictionary:
	var pl := _foot(z, "Left")
	var pr := _foot(z, "Right")
	var pb: Vector3 = z.global_position
	var slide := 0.0
	var body := 0.0
	var t0 := Time.get_ticks_msec()
	var clips := {}
	var rate := 0.0
	var n := 0
	# sampled at the end of each rendered frame's _process (a probe node with the highest process_priority, after physics
	# moved the body and the zombie posed its skeleton): what a viewer sees. SLIDE_SAMPLE=physics samples at physics ticks instead (tester's method; inconsistent under CPU load:
	# two ticks in one frame see a moved body with last frame's pose).
	var per_tick := OS.get_environment("SLIDE_SAMPLE") == "physics"
	while Time.get_ticks_msec() - t0 < int(secs * 1000.0):
		if per_tick:
			await physics_frame
		else:
			await _probe.tick
		player.health = 100.0
		var l := _foot(z, "Left")
		var r := _foot(z, "Right")
		var b: Vector3 = z.global_position
		var dl := Vector2(l.x - pl.x, l.z - pl.z).length()
		var dr := Vector2(r.x - pr.x, r.z - pr.z).length()
		slide += dl if l.y < r.y else dr
		body += Vector2(b.x - pb.x, b.z - pb.z).length()
		pl = l
		pr = r
		pb = b
		clips[z._clip] = int(clips.get(z._clip, 0)) + 1
		rate += z._anim_player.speed_scale
		n += 1
	return {"body": body / secs, "slip": slide / maxf(body, 0.001), "clips": clips, "rate": rate / maxf(n, 1)}


func _run() -> void:
	var floor_body := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(800, 1, 800)
	cs.shape = box
	floor_body.add_child(cs)
	floor_body.position = Vector3(0, -0.5, 0)
	root.add_child(floor_body)
	player = (load("res://scenes/player/player.tscn") as PackedScene).instantiate()
	player.name = "1"
	player.position = Vector3(0, 0.2, 0)
	root.add_child(player)
	await _pf(10)
	_make_probe()
	sp = ZombieSpawner.new()
	root.add_child(sp)
	sp.enabled = false
	await _pf(3)
	var worst := {}
	var specs := [[Zombie.KIND_WALKER, 0, "walker cop"], [Zombie.KIND_WALKER, 6, "walker bathrobe"], [Zombie.KIND_WALKER, 10, "walker red_dress"],
		[Zombie.KIND_WALKER, 3, "walker ragged"], [Zombie.KIND_RUNNER, 0, "runner"], [Zombie.KIND_BLOATER, 0, "bloater"], [Zombie.KIND_BRUTE, 0, "brute"]]
	for s in specs:
		# chase from 40 m (the player stands still; the zombie walks straight at it)
		var z: Zombie = sp.spawn_zombie_at(Vector3(0, 0.1, -40), false, s[0])
		z.variant_seed = s[1]
		await _pf(5)
		var info: Dictionary = Zombie._model_info.get(z._model_path, {})
		var sp_txt := ""
		for c in (info.get("speeds", {}) as Dictionary):
			if str(c).begins_with("mean:"):
				continue
			sp_txt += "%s %.2f  " % [str(c).trim_prefix("Zombie "), z._clip_speed(c)]
		print("MODEL %-18s %s h %.2f  clip m/s at 1x: %s" % [s[2], z.model_name(), z._height, sp_txt])
		z.alert_to(player)
		await _pf(60)
		var c: Dictionary = await _slide(z, 4.0)
		print("SLIDE %-18s CHASE  body %.2f m/s  slip %3.0f%%  anim x%.2f stride x%.2f  clips %s" % [s[2], c["body"], c["slip"] * 100.0, c["rate"], z._stride_cur, c["clips"]])
		var k := str(s[2]).split(" ")[0]
		worst[k] = maxf(float(worst.get(k, 0.0)), float(c["slip"]))
		z.queue_free()
		await _pf(3)
		# wander
		z = sp.spawn_zombie_at(Vector3(30, 0.1, -40), false, s[0])
		z.variant_seed = s[1]
		await _pf(5)
		z.sight_range = 0.0
		z._home = z.global_position
		z._set_state(Zombie.State.WANDER)
		z._wander_target = z.global_position + Vector3(0, 0, -60)
		z._state_limit = 999.0
		await _pf(60)
		var w: Dictionary = await _slide(z, 3.0)
		print("SLIDE %-18s WANDER body %.2f m/s  slip %3.0f%%  anim x%.2f  clips %s" % [s[2], w["body"], w["slip"] * 100.0, w["rate"], w["clips"]])
		z.queue_free()
		await _pf(3)
	for k in worst:
		check(float(worst[k]) < TARGET_SLIP, "%s chase slip under %.0f%% (worst %.0f%%)" % [k, TARGET_SLIP * 100.0, float(worst[k]) * 100.0])
	print("---- a_zombie_slide: %d FAIL" % fails)
	quit(1 if fails > 0 else 0)

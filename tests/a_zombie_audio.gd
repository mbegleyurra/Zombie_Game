extends SceneTree
## Zombie voice loudness, measured like the tester does: records the Master bus (AudioEffectRecord) in the real game
## (main.tscn, solo host) and reports the peak dBFS of a walker groan at 5 m / 10 m, an attack grunt at 1.5 m (walker
## and runner, several takes: the files and pitch vary) and one pistol / M4 shot for scale. REAL TIME (no --fixed-fps).
## Targets (owner: clearly audible, under gunfire): groan at 5 m ~ -18 dBFS, attack at 1.5 m ~ -12 dBFS, gunshot ~ -2.
## Run: godot --headless --path . --script res://tests/a_zombie_audio.gd

var main: Node
var p
var rec: AudioEffectRecord
var fails := 0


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


func _wait(s: float) -> void:
	await create_timer(s, true, false, true).timeout


func _peak() -> float:
	rec.set_recording_active(false)
	var wav: AudioStreamWAV = rec.get_recording()
	if wav == null:
		return -200.0
	var data := wav.data
	var peak := 0.0
	for i in data.size() / 2:
		peak = maxf(peak, absf(float(data.decode_s16(i * 2)) / 32768.0))
	return linear_to_db(maxf(peak, 1e-9))


func _voice_peak(sp, kind: int, what: int, dist: float) -> Array:
	var fwd: Vector3 = -p.camera.global_transform.basis.z
	fwd.y = 0.0
	fwd = fwd.normalized()
	var z: Zombie = sp.spawn_zombie_at(p.global_position + fwd * dist, false, kind)
	z.set_physics_process(false)
	await _pf(5)
	z._groan_t = 999.0
	z._voice.stop()
	Zombie._voices.clear()
	rec.set_recording_active(true)
	await _pf(2)
	var ok: bool = z.play_voice(what)
	var len_s: float = z._voice.stream.get_length() if z._voice.stream != null else 0.0
	var file: String = z._voice.stream.resource_path.get_file() if z._voice.stream != null else "-"
	var pitch: float = z._voice.pitch_scale
	await _wait(minf(len_s / maxf(pitch, 0.5) + 0.3, 4.0))
	var pk := _peak()
	z.queue_free()
	await _pf(3)
	return [pk, file, pitch, ok]


func _run() -> void:
	await physics_frame
	var net: Node = root.get_node_or_null("Net")
	net.host_solo(31371)
	main = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	current_scene = main
	await _pf(90)
	p = net.players.get(1)
	var sp = get_first_node_in_group("spawner")
	sp.enabled = false
	sp.kill_all()
	rec = AudioEffectRecord.new()
	AudioServer.add_bus_effect(0, rec)
	print("INFO  audio driver=%s mix_rate=%d" % [AudioServer.get_driver_name(), AudioServer.get_mix_rate()])
	# gunshots for scale
	var w: WeaponController = p.weapons
	var gun := {}
	for id in ["pistol", "m4"]:
		w.equip(w._find_slot(id))
		await _wait(1.4)
		w.state = WeaponController.State.READY
		w._cooldown = 0.0
		rec.set_recording_active(true)
		await _pf(2)
		w._try_fire(w.weapon_data())
		await _wait(1.0)
		gun[id] = _peak()
		print("AUDIO gun %-7s one shot             peak %6.1f dBFS" % [id, gun[id]])
	var res := {}
	for spec in [[Zombie.KIND_WALKER, Zombie.VOICE_GROAN, 5.0, "walker groan 5 m", 3], [Zombie.KIND_WALKER, Zombie.VOICE_GROAN, 10.0, "walker groan 10 m", 2],
			[Zombie.KIND_WALKER, Zombie.VOICE_AGGRO, 10.0, "walker aggro 10 m", 1], [Zombie.KIND_WALKER, Zombie.VOICE_ATTACK, 1.5, "walker attack 1.5 m", 4],
			[Zombie.KIND_RUNNER, Zombie.VOICE_ATTACK, 1.5, "runner attack 1.5 m", 2], [Zombie.KIND_RUNNER, Zombie.VOICE_GROAN, 5.0, "runner groan 5 m", 2]]:
		var peaks: Array = []
		var files := {}
		for _k in int(spec[4]):
			var r: Array = await _voice_peak(sp, spec[0], spec[1], spec[2])
			peaks.append(r[0])
			files[r[1]] = true
			print("AUDIO zombie %-20s peak %6.1f dBFS  [%s pitch %.2f played=%s]" % [spec[3], r[0], r[1], r[2], r[3]])
		var mx := -200.0
		var sum := 0.0
		for v in peaks:
			mx = maxf(mx, v)
			sum += v
		res[spec[3]] = [sum / peaks.size(), mx, files.size()]
		print("AUDIO zombie %-20s mean peak %6.1f dBFS, loudest %6.1f, %d different file(s)" % [spec[3], sum / peaks.size(), mx, files.size()])
	var g5: float = res["walker groan 5 m"][0]
	var a15: float = res["walker attack 1.5 m"][0]
	check(g5 > -21.0 and g5 < -15.0, "walker groan at 5 m peaks near -18 dBFS (%.1f)" % g5)
	check(a15 > -15.0 and a15 < -9.0, "walker attack grunt at 1.5 m peaks near -12 dBFS (%.1f)" % a15)
	check(float(res["walker groan 10 m"][0]) > -30.0, "a groan 10 m away is still clearly there (%.1f dBFS)" % res["walker groan 10 m"][0])
	check(a15 < float(gun["pistol"]) - 6.0 and a15 < float(gun["m4"]) - 6.0, "zombies stay under gunfire (attack %.1f vs pistol %.1f / M4 %.1f)" % [a15, gun["pistol"], gun["m4"]])
	check(int(res["walker attack 1.5 m"][2]) >= 2, "walker attack varies between recordings (%d files in 4 takes)" % res["walker attack 1.5 m"][2])
	print("---- a_zombie_audio: %d FAIL" % fails)
	quit(1 if fails > 0 else 0)

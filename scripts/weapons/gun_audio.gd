extends RefCounted
## Gun sounds (CC0 "Military SFX Pack v0.2", cut by tools/audio/make_gun_sfx.py into assets/audio/guns).
##
## The shooter hears a plain AudioStreamPlayer (no panning, always full level); every other peer hears an
## AudioStreamPlayer3D on the shooter's body, so co-op players hear where shots come from. Players are created
## once per host node and sound kind ("GunSfx_fire", "GunSfx3D_reload", ...) with max_polyphony so rapid
## full-auto shots overlap instead of cutting each other off. Shots draw from an AudioStreamRandomizer over the
## gun's recordings with a small random pitch / volume jitter.
## Delayed sounds (shotgun pump after the shot, reload clicks timed to the hands) use a one-shot Timer under the
## host, so nothing fires after the host is freed.
## play_log keeps the last plays ({"id", "kind", "positional", "host"}) for tests; it never grows past 64.

const DIR := "res://assets/audio/guns/"
const POLYPHONY := 8
const MAX_DISTANCE_3D := 220.0

## weapon id -> sound files (without .wav) and timing. "shell" = one shell pushed into the tube (quiet click). "reload_delay" lines the recording's clicks up with the
## hands' magazine swap; "pump_delay" puts the pump on the Remington's Fire clip pump stroke (0.47 s of 0.96 s).
const SFX := {
	"pistol": {"fire": ["pistol_fire_01", "pistol_fire_02"], "reload": "pistol_reload", "reload_delay": 0.0, "db": 0.0},
	"smg": {"fire": ["smg_fire_01"], "reload": "smg_reload", "reload_delay": 0.0, "db": 0.0},
	"m4": {"fire": ["rifle_fire_01", "rifle_fire_02", "rifle_fire_03"], "reload": "rifle_reload", "reload_delay": 0.45, "db": 0.0},
	"shotgun": {"fire": ["shotgun_fire_01", "shotgun_fire_02"], "pump": "shotgun_pump", "pump_delay": 0.45, "shell": "shotgun_shell", "db": 0.0},
	# the six static guns borrow the recordings of their nearest kin (same pack, no new files)
	"glock": {"fire": ["pistol_fire_01", "pistol_fire_02"], "reload": "pistol_reload", "reload_delay": 0.0, "db": -1.0},
	"revolver": {"fire": ["pistol_fire_02", "pistol_fire_01"], "reload": "pistol_reload", "reload_delay": 0.5, "db": 3.0},
	"apc9": {"fire": ["pistol_fire_01", "pistol_fire_02"], "reload": "smg_reload", "reload_delay": 0.0, "db": 0.0},
	"akm": {"fire": ["rifle_fire_02", "rifle_fire_03", "rifle_fire_01"], "reload": "rifle_reload", "reload_delay": 0.45, "db": 1.5},
	"rem700": {"fire": ["rifle_fire_01", "rifle_fire_03"], "pump": "shotgun_pump", "pump_delay": 0.4, "reload": "rifle_reload",
		"reload_delay": 0.6, "db": 3.0},   # "pump" = the bolt worked after the shot
	"sawedoff": {"fire": ["shotgun_fire_02", "shotgun_fire_01"], "reload": "shotgun_shell", "reload_delay": 1.2, "db": 1.5},
}
const DRY := "dry_click"

static var play_log: Array = []
static var _streams: Dictionary = {}


static func has_sfx(id: String, kind: String) -> bool:
	if kind == "dry":
		return true
	return SFX.has(id) and (SFX[id] as Dictionary).has(kind)


## The stream for a gun sound: fire = AudioStreamRandomizer over the recordings, others = the single WAV.
static func stream(id: String, kind: String) -> AudioStream:
	var key := id + "/" + kind
	if _streams.has(key):
		return _streams[key]
	var s: AudioStream = null
	if kind == "dry":
		s = load(DIR + DRY + ".wav") as AudioStream
	elif has_sfx(id, kind):
		var v: Variant = SFX[id][kind]
		if kind == "fire":
			var r := AudioStreamRandomizer.new()
			r.playback_mode = AudioStreamRandomizer.PLAYBACK_RANDOM_NO_REPEATS if (v as Array).size() > 2 else AudioStreamRandomizer.PLAYBACK_RANDOM
			for f in v:
				r.add_stream(-1, load(DIR + str(f) + ".wav") as AudioStream)
			r.random_pitch = 1.07
			r.random_volume_offset_db = 1.5
			s = r
		else:
			s = load(DIR + str(v) + ".wav") as AudioStream
	_streams[key] = s
	return s


## The (created on first use) player for `kind` under `host`; positional = AudioStreamPlayer3D.
static func player(host: Node, id: String, kind: String, positional: bool) -> Node:
	var nm := ("GunSfx3D_" if positional else "GunSfx_") + kind
	var p := host.get_node_or_null(NodePath(nm))
	if p == null:
		if positional:
			var p3 := AudioStreamPlayer3D.new()
			p3.max_polyphony = POLYPHONY
			p3.unit_size = 12.0
			p3.max_distance = MAX_DISTANCE_3D
			p3.attenuation_filter_cutoff_hz = 9000.0
			p3.position = Vector3(0.0, 1.4, 0.0)
			p = p3
		else:
			var p2 := AudioStreamPlayer.new()
			p2.max_polyphony = POLYPHONY
			p = p2
		p.name = nm
		host.add_child(p)
	var st := stream(id, kind)
	if p.get("stream") != st:
		p.set("stream", st)
	var db := float((SFX.get(id, {}) as Dictionary).get("db", 0.0))
	p.set("volume_db", db + (-4.0 if kind == "dry" else (-3.0 if kind == "shell" else 0.0)))
	return p


## Plays `kind` of gun `id` at `host` now, or after `delay` seconds.
static func play(host: Node, id: String, kind: String, positional: bool, delay: float = 0.0) -> void:
	if host == null or not is_instance_valid(host) or not host.is_inside_tree() or not has_sfx(id, kind):
		return
	var p := player(host, id, kind, positional)
	if delay > 0.001:
		var t := Timer.new()
		t.one_shot = true
		t.wait_time = delay
		host.add_child(t)
		t.timeout.connect(p.play)
		t.timeout.connect(_log.bind(id, kind, positional, host))
		t.timeout.connect(t.queue_free)
		t.start()
		return
	p.call("play")
	_log(id, kind, positional, host)


## One shot: the report, and on the pump gun the pump stroke after it (scaled with the shot interval).
static func shot(host: Node, id: String, positional: bool) -> void:
	play(host, id, "fire", positional)
	if has_sfx(id, "pump"):
		var wd := WeaponDB.get_weapon(id)
		var k := wd.seconds_between_shots() / 0.952 if wd != null else 1.0
		play(host, id, "pump", positional, float(SFX[id]["pump_delay"]) * k)


## Reload sounds: magazine guns play their reload recording (offset to the hands); the pump gun racks at the end
## when it had to chamber a shell. `seconds` = the reload's length, `empty` = nothing was chambered.
static func reload_sfx(host: Node, id: String, positional: bool, seconds: float, empty: bool) -> void:
	if has_sfx(id, "reload"):
		var wd := WeaponDB.get_weapon(id)
		var full := wd.reload_empty if wd != null else seconds
		play(host, id, "reload", positional, float(SFX[id].get("reload_delay", 0.0)) * seconds / maxf(full, 0.01))
	elif has_sfx(id, "pump") and empty:
		# ReloadEnd racks the pump about a quarter into the clip
		var wd2 := WeaponDB.get_weapon(id)
		var end := wd2.chamber_time if wd2 != null else 1.0
		play(host, id, "pump", positional, maxf(seconds - end * 0.74, 0.0))


static func dry(host: Node, positional: bool) -> void:
	play(host, "", "dry", positional)


static func _log(id: String, kind: String, positional: bool, host: Node) -> void:
	play_log.append({"id": id, "kind": kind, "positional": positional, "host": host.get_instance_id()})
	if play_log.size() > 64:
		play_log.pop_front()

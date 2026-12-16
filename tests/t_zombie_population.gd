extends SceneTree
## Fixed zombie population (owner: "a set number of zombies spread out throughout the map and no continuous
## spawning"). Headless, both worlds, run unthrottled:
##   godot --headless --fixed-fps 60 --path . --script res://tests/t_zombie_population.gd [-- 1|2]
## Per world (classic = 1, Dead Acres 2 = 2), on the real main.tscn:
##   - start population == ZombieSpawner.POPULATION[world] exactly; spread over every zone / quadrant; none within
##     SAFE_SPAWN_RADIUS of any player spawn point; standing on the ground; distinct spots
##   - dormancy tiers: near zombies awake, calm far ones frozen (no AI, drawn, shootable), farthest hidden (slow sync)
##   - a long play run (3+ full day/night cycles, fast day length) with the player travelling the whole map at car
##     speed: alive count NEVER increases, no zombie is ever created, no horde at nightfall, zombies wake as the
##     player approaches (no dormant zombie inside ACTIVE_DIST), night_mult follows the night
##   - killing N zombies lowers the count by exactly N, permanently (also after the corpses are freed)
##   - a damaged zombie (health + lost arm) goes dormant when the player leaves, keeps its position / health / limbs
##     while asleep and wakes with them when the player returns
##   - a noise (siren / gunshot) within hearing range wakes a dormant zombie, which investigates it
##   - player death + respawn adds no zombie

const ZS = preload("res://scripts/zombies/spawner.gd")

var fails := 0
var net: Node
var main: Node
var world: Node3D
var sp
var p
var label := ""


func check(cond: bool, msg: String) -> void:
	if cond:
		print("PASS  [w%s] %s" % [label, msg])
	else:
		fails += 1
		print("FAIL  [w%s] %s" % [label, msg])


func info(msg: String) -> void:
	print("INFO  [w%s] %s" % [label, msg])


func _initialize() -> void:
	_run.call_deferred()


func _frames(n: int) -> void:
	for _i in n:
		await physics_frame


func _run() -> void:
	await physics_frame
	net = root.get_node("Net")
	var worlds := [1, 2]
	var a := OS.get_cmdline_user_args()
	if a.size() > 0:
		worlds = [int(a[0])]
	for w in worlds:
		await _world(int(w))
	print("RESULT  failures=%d" % fails)
	quit(1 if fails > 0 else 0)


func _ground(x: float, z: float) -> Vector3:
	return Vector3(x, float(world.get_height(x, z)) + 1.0, z)


func _place_player(pos: Vector3) -> void:
	p.global_position = pos
	p.velocity = Vector3.ZERO


func _zombies() -> Array:
	var out: Array = []
	for c in sp.container.get_children():
		if c is Zombie and not c.is_queued_for_deletion():
			out.append(c)
	return out


func _zone(w: int, x: float, z: float) -> String:
	if w == 2:
		var m := maxf(absf(x), absf(z))
		return "downtown" if m < 186.0 else ("suburbs" if m < 287.0 else "farmland")
	var r := Vector2(x, z).length()
	return "inner" if r < 100.0 else ("middle" if r < 170.0 else "outer")


func _world(w: int) -> void:
	label = str(w)
	net.world_id = w
	check(net.host_solo(424200 + w) == OK, "Net.host_solo")
	main = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	current_scene = main
	world = main.world
	sp = main.spawner
	var placed_signal := [0]
	sp.population_placed.connect(func(n: int) -> void: placed_signal[0] = n)
	var t0 := Time.get_ticks_msec()
	for _i in 600:
		await physics_frame
		if sp.populated and sp.initial_population > 0:
			break
	await _frames(5)
	info("population placed after %d ms" % (Time.get_ticks_msec() - t0))
	p = net.get_local_player()
	check(world != null and int(world.world_id) == w, "world %d loaded" % w)
	check(p != null, "local player exists")
	if p == null:
		return
	p.dev_god = true

	# ---------------------------------------------------------------- start population
	var want: int = int(ZS.POPULATION[w])
	var zs := _zombies()
	check(sp.population_target(w) == want, "population setting for world %d = %d" % [w, want])
	check(sp.initial_population == want and placed_signal[0] == want, "placed exactly %d zombies (placed %d, signal %d)" % [want, sp.initial_population, placed_signal[0]])
	check(zs.size() == want and sp.alive_count() == want, "alive_count == %d (%d nodes, alive %d)" % [want, zs.size(), sp.alive_count()])
	check(sp.spawned_total == want, "spawner created exactly the population (spawned_total %d)" % sp.spawned_total)
	var spawns: Array = []
	for i in 8:
		spawns.append(world.get_spawn_point(i))
	var min_sp := INF
	var min_in := INF
	var n_in := 0
	var zones := {}
	var quads := {}
	var off_ground := 0
	var spots := {}
	var kinds := {}
	for z in zs:
		var zp: Vector3 = z.global_position
		var indoors: bool = not (z as Zombie).exit_path.is_empty()
		for s in spawns:
			var dd := Vector2(zp.x, zp.z).distance_to(Vector2(s.x, s.z))
			if indoors:
				min_in = minf(min_in, dd)
			else:
				min_sp = minf(min_sp, dd)
		if indoors:
			n_in += 1
		else:
			var zn := _zone(w, zp.x, zp.z)
			zones[zn] = int(zones.get(zn, 0)) + 1
		var q := ("N" if zp.z < 0.0 else "S") + ("E" if zp.x >= 0.0 else "W")
		quads[q] = int(quads.get(q, 0)) + 1
		spots[Vector2i(roundi(zp.x), roundi(zp.z))] = true
		kinds[int(z.kind)] = int(kinds.get(int(z.kind), 0)) + 1
		var gh: float = world.get_height(zp.x, zp.z)
		if absf(zp.y - gh) > 1.5 and absf(zp.y - (gh + 0.1)) > 1.5:
			off_ground += 1
	info("zones %s quadrants %s kinds %s (0 walker 1 runner 2 bloater 3 brute)" % [zones, quads, kinds])
	check(min_sp >= ZS.SAFE_SPAWN_RADIUS, "no outdoor zombie within %.0f m of a player spawn (closest %.1f m)" % [ZS.SAFE_SPAWN_RADIUS, min_sp])
	check(n_in == 0 or min_in >= ZS.INDOOR_SAFE_RADIUS - 6.0, "no indoor zombie near a player spawn (closest %.1f m; rooms within %.0f m of one are skipped)" % [min_in, ZS.INDOOR_SAFE_RADIUS])
	if w >= 2:
		check(float(n_in) >= 0.6 * zs.size(), "most of the population starts indoors (%d of %d)" % [n_in, zs.size()])
	var want_out := want - n_in   # the outdoor rest follows the authored marker density
	var zone_names: Array = ["downtown", "suburbs", "farmland"] if w == 2 else ["inner", "middle", "outer"]
	# every zone gets (about) its share of the usable markers: the authored marker density is the intended density
	var mk_zone := {}
	var mk_total := 0
	for row in sp.spawn_rows("ZOMBIE_SPAWNS"):
		var near := false
		for s in spawns:
			if Vector2(s.x, s.z).distance_to(Vector2(float(row[0]), float(row[1]))) < ZS.SAFE_SPAWN_RADIUS:
				near = true
		if near:
			continue
		var mz := _zone(w, float(row[0]), float(row[1]))
		mk_zone[mz] = int(mk_zone.get(mz, 0)) + 1
		mk_total += 1
	var zone_ok := true
	var zone_txt := ""
	for zn in zone_names:
		var share: float = float(want_out) * float(mk_zone.get(zn, 0)) / float(maxi(mk_total, 1))
		zone_txt += "%s %d (marker share %.1f) " % [zn, int(zones.get(zn, 0)), share]
		# outdoors is now ~30 % of the population: a few zombies either way per zone is noise
		if int(zones.get(zn, 0)) < 8 or absf(float(zones.get(zn, 0)) - share) > maxf(6.0, share * 0.25):
			zone_ok = false
	check(zone_ok, "every zone holds its share of the population: %s" % zone_txt)
	var quad_ok := quads.size() == 4
	for q in quads:
		if int(quads[q]) < want / 8:
			quad_ok = false
	check(quad_ok, "all four quadrants populated %s" % str(quads))
	check(spots.size() >= want * 0.97, "zombies stand on their own spots (%d distinct metre cells of %d; room-mates stand 1 m apart)" % [spots.size(), want])
	check(off_ground == 0, "every zombie stands on the ground (%d off)" % off_ground)
	var blocked := 0
	var space0: PhysicsDirectSpaceState3D = world.get_world_3d().direct_space_state
	for z in zs:
		if not sp._clear(z.global_position, space0):
			blocked += 1
	check(blocked == 0, "no zombie starts inside a fence / wall / prop (%d)" % blocked)
	if w == 2:
		# denser in town than in the fields (per km2)
		var dt: float = float(zones.get("downtown", 0)) / (372.0 * 372.0)
		var fm: float = float(zones.get("farmland", 0)) / (900.0 * 900.0 - 574.0 * 574.0)
		check(dt > fm * 2.0, "downtown is denser than farmland (%.0f vs %.0f per km2)" % [dt * 1e6, fm * 1e6])

	# ---------------------------------------------------------------- dormancy at start
	await _frames(20)
	var pp: Vector3 = p.global_position
	var bad_d := 0
	var bad_a := 0
	var hidden_ok := true
	var frozen_ok := true
	var n_frozen := 0
	for z in _zombies():
		var d: float = z.global_position.distance_to(pp)
		if sp.is_dormant(z):
			if d < ZS.ACTIVE_DIST:
				bad_d += 1
			if z.get_node("ZombieSync").replication_interval < ZS.DORMANT_SYNC_INTERVAL - 0.01:
				hidden_ok = false
			if sp.is_hidden(z):
				if z.visible or d < ZS.SHOW_DIST:
					hidden_ok = false
			else:
				n_frozen += 1
				if not z.visible or d > ZS.HIDE_DIST + 1.0:
					frozen_ok = false
		elif d > ZS.FREEZE_DIST + 5.0:
			bad_a += 1
	info("at spawn: %d dormant (%d frozen, %d hidden), %d awake" % [sp.dormant_count(), n_frozen, sp.hidden_count(), sp.alive_count() - sp.dormant_count()])
	check(sp.dormant_count() > want / 2, "most of the map's zombies are dormant at spawn (%d)" % sp.dormant_count())
	check(bad_d == 0 and bad_a == 0, "dormant only beyond ACTIVE_DIST, awake only within FREEZE_DIST (%d / %d wrong)" % [bad_d, bad_a])
	check(hidden_ok, "hidden zombies are beyond SHOW_DIST, not drawn, synced slowly")
	check(frozen_ok, "frozen zombies are drawn and within HIDE_DIST")

	# ---------------------------------------------------------------- long play: 3+ day/night cycles, whole map
	var dn = get_first_node_in_group("daynight")
	check(dn != null, "DayNight present")
	var day_len := 40.0
	dn.day_length_seconds = day_len
	dn.set_time(12.0)
	var route: Array
	if w == 2:
		route = [Vector2(-225, 225), Vector2(-90, 90), Vector2(0, 0), Vector2(90, -90), Vector2(225, -225), Vector2(360, -90),
			Vector2(345, 195), Vector2(225, 225), Vector2(-60, 330), Vector2(-375, 75), Vector2(-225, -225), Vector2(0, -360),
			Vector2(135, -135), Vector2(135, 135), Vector2(-135, 135), Vector2(-225, 225)]
	else:
		route = [Vector2(0, 0), Vector2(90, -90), Vector2(178, -146), Vector2(170, 20), Vector2(130, 160), Vector2(-30, 168),
			Vector2(-160, 120), Vector2(-128, -30), Vector2(-50, -150), Vector2(60, -12), Vector2(0, 0)]
	var speed := 9.0   # m/s (between running and driving)
	var path_len := 0.0
	for i in route.size() - 1:
		path_len += (route[i] as Vector2).distance_to(route[i + 1])
	var sim_secs := maxf(3.3 * day_len, path_len / speed)
	var frames := int(sim_secs * 60.0)
	info("route %.0f m, %.0f s simulated (%d frames), day length %.0f s" % [path_len, sim_secs, frames, day_len])
	var made_during := [0]
	var on_spawn := func(_z) -> void: made_during[0] += 1
	sp.zombie_spawned.connect(on_spawn)
	var start_alive: int = sp.alive_count()
	var prev: int = start_alive
	var increases := 0
	var nightfalls := 0
	var was_night := false
	var woke := {}
	var dormant_inside := 0
	var max_awake := 0
	var phys_ms := 0.0
	var phys_n := 0
	var night_mult_ok := true
	var night_alive_at_fall: Array = []
	# the player now spawns at its character's home (not at the route start): stand on the route start for a
	# dormancy pass first, or the frame-0 sample sees zombies there that had no chance to wake yet
	_place_player(_ground((route[0] as Vector2).x, (route[0] as Vector2).y))
	for _i in 30:
		await physics_frame
	var dormant_start := {}
	for z in _zombies():
		if sp.is_dormant(z):
			dormant_start[z.get_instance_id()] = true
	var total_frames := frames
	for f in total_frames:
		# position along the route (ping-pong if the cycles need more time than the route)
		var dist := fmod(float(f) / 60.0 * speed, path_len * 2.0)
		if dist > path_len:
			dist = path_len * 2.0 - dist
		var acc := 0.0
		var pos2: Vector2 = route[0]
		for i in route.size() - 1:
			var seg: float = (route[i] as Vector2).distance_to(route[i + 1])
			if acc + seg >= dist:
				pos2 = (route[i] as Vector2).lerp(route[i + 1], (dist - acc) / maxf(seg, 0.001))
				break
			acc += seg
		_place_player(_ground(pos2.x, pos2.y))
		p.health = p.max_health
		await physics_frame
		var alive: int = sp.alive_count()
		if alive > prev:
			increases += 1
		prev = alive
		var night: bool = sp.night_factor > 0.6
		if night and not was_night:
			nightfalls += 1
			night_alive_at_fall.append(alive)
		was_night = night
		if f % 15 == 0:
			var awake := 0
			for z in _zombies():
				if sp.is_dormant(z):
					if z.global_position.distance_to(p.global_position) < ZS.ACTIVE_DIST - 6.0:
						dormant_inside += 1
				else:
					awake += 1
					if dormant_start.has(z.get_instance_id()):
						woke[z.get_instance_id()] = true
				if absf(z.night_mult - sp.night_factor) > 0.001 and f > 120:
					night_mult_ok = false
			max_awake = maxi(max_awake, awake)
			phys_ms += Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0
			phys_n += 1
	sp.zombie_spawned.disconnect(on_spawn)
	info("long play: alive %d -> %d, nightfalls %d (alive at each: %s), woke %d of %d start-dormant, max awake %d, avg physics %.2f ms" % [
		start_alive, sp.alive_count(), nightfalls, str(night_alive_at_fall), woke.size(), dormant_start.size(), max_awake, phys_ms / maxf(phys_n, 1)])
	check(nightfalls >= 3, "3+ full day/night cycles simulated (%d nightfalls)" % nightfalls)
	check(increases == 0, "alive count never increased during play (%d increases)" % increases)
	check(made_during[0] == 0, "no zombie created during play, nightfall included (%d)" % made_during[0])
	check(sp.alive_count() <= start_alive, "alive count did not grow (%d -> %d)" % [start_alive, sp.alive_count()])
	check(sp.spawned_total == want, "spawned_total unchanged (%d)" % sp.spawned_total)
	check(woke.size() > want / 4, "zombies wake as the player approaches (%d woke)" % woke.size())
	check(dormant_inside == 0, "no dormant zombie inside ACTIVE_DIST of the player (%d samples)" % dormant_inside)
	check(night_mult_ok, "every zombie's night_mult follows the night factor")
	dn.day_length_seconds = 0.0   # freeze time for the rest
	dn.set_time(12.0)

	# ---------------------------------------------------------------- kills are permanent
	var before: int = sp.alive_count()
	var victims: Array = []
	var cand := _zombies().filter(func(z): return z.state_id != Zombie.State.DEAD and not sp.is_dormant(z))
	cand.sort_custom(func(a, b): return a.global_position.distance_to(p.global_position) < b.global_position.distance_to(p.global_position))
	for z in cand.slice(0, 5):
		victims.append(z)
	check(victims.size() == 5, "5 awake zombies to kill (%d)" % victims.size())
	for z in victims:
		z.request_damage(100000.0, true, 1)
	await _frames(5)
	var dead := victims.filter(func(z): return is_instance_valid(z) and z.state_id == Zombie.State.DEAD).size()
	check(dead == victims.size(), "all %d victims dead (%d)" % [victims.size(), dead])
	check(sp.alive_count() == before - victims.size(), "killing %d lowers the count by exactly %d (%d -> %d)" % [victims.size(), victims.size(), before, sp.alive_count()])
	var after_kill: int = sp.alive_count()
	var t_end := (Zombie.new().corpse_time + 6.0) * 60.0   # corpse_time (30 s) + margin
	var grew := false
	for f in int(t_end):
		p.health = p.max_health
		await physics_frame
		if sp.alive_count() > after_kill:
			grew = true
	var freed := victims.filter(func(z): return not is_instance_valid(z)).size()
	check(not grew and sp.alive_count() <= after_kill, "count stays down after the kills (%d, %d corpses freed)" % [sp.alive_count(), freed])
	check(freed == victims.size(), "corpses removed as before (corpse_time), not revived (%d freed)" % freed)

	# ---------------------------------------------------------------- dormant zombies keep their state
	var far_z = null
	for z in _zombies():
		if sp.is_dormant(z) and z.state_id != Zombie.State.DEAD and z.global_position.distance_to(p.global_position) > 200.0:
			far_z = z
			break
	check(far_z != null, "a far dormant zombie to visit")
	if far_z != null:
		var zp0: Vector3 = far_z.global_position
		var dir := Vector3(1, 0, 0) if zp0.x < 0.0 else Vector3(-1, 0, 0)
		var near_spot: Vector3 = zp0 + dir * 30.0
		_place_player(_ground(near_spot.x, near_spot.z))
		var woke_up := false
		for _i in 60:
			_place_player(_ground(near_spot.x, near_spot.z))
			await physics_frame
			if not sp.is_dormant(far_z):
				woke_up = true
				break
		check(woke_up, "dormant zombie wakes when the player comes within %.0f m" % ZS.ACTIVE_DIST)
		check(far_z.visible and far_z.process_mode == Node.PROCESS_MODE_INHERIT, "woken zombie is visible and processing")
		far_z.health = 55.0
		far_z.severed = Zombie.PART_ARM_L
		await _frames(10)
		# leave: far away
		# the map corner farthest from it (inside the walkable area)
		var rr := 250.0 if w == 2 else 180.0
		var away := Vector3(rr, 0, rr)
		for c in [Vector3(rr, 0, rr), Vector3(-rr, 0, rr), Vector3(rr, 0, -rr), Vector3(-rr, 0, -rr)]:
			if Vector2(c.x, c.z).distance_to(Vector2(zp0.x, zp0.z)) > Vector2(away.x, away.z).distance_to(Vector2(zp0.x, zp0.z)):
				away = c
		var slept := false
		for _i in 70 * 60:
			_place_player(_ground(away.x, away.z))
			p.health = p.max_health
			await physics_frame
			if sp.is_dormant(far_z):
				slept = true
				break
		check(slept, "zombie goes dormant once the player is far and it has calmed down (%.0f m away)" % far_z.global_position.distance_to(p.global_position))
		var zp1: Vector3 = far_z.global_position
		for _i in 300:
			_place_player(_ground(away.x, away.z))
			await physics_frame
		check(sp.is_dormant(far_z) and sp.is_hidden(far_z) and not far_z.visible, "stays dormant + hidden while the player is far away (%.0f m)" % far_z.global_position.distance_to(p.global_position))
		check(far_z.global_position.distance_to(zp1) < 0.01, "dormant zombie does not move (%.3f m)" % far_z.global_position.distance_to(zp1))
		check(is_equal_approx(far_z.health, 55.0) and far_z.severed == Zombie.PART_ARM_L, "dormant zombie keeps health %.1f and lost limbs %d" % [far_z.health, far_z.severed])
		check(sp.alive_count() == after_kill, "count unchanged while it sleeps (%d)" % sp.alive_count())
		# come back
		var back: Vector3 = zp1 + (Vector3(1, 0, 0) if zp1.x < 0.0 else Vector3(-1, 0, 0)) * 40.0
		var woke2 := false
		var wake_pos := Vector3.ZERO
		for _i in 60:
			_place_player(_ground(back.x, back.z))
			await physics_frame
			if not sp.is_dormant(far_z):
				woke2 = true
				wake_pos = far_z.global_position
				break
		check(woke2, "wakes again when the player returns")
		check(wake_pos.distance_to(zp1) < 0.5, "wakes where it fell asleep (%.2f m)" % wake_pos.distance_to(zp1))
		check(is_equal_approx(far_z.health, 55.0) and far_z.severed == Zombie.PART_ARM_L, "wakes with the same health / limbs (%.1f, %d)" % [far_z.health, far_z.severed])

	# ---------------------------------------------------------------- frozen zombies can be shot, hidden ones are out of the space
	var fz = null
	var hz = null
	for z in _zombies():
		if z.state_id == Zombie.State.DEAD:
			continue
		if fz == null and sp.tier_of(z) == ZS.TIER_FROZEN:
			fz = z
		if hz == null and sp.tier_of(z) == ZS.TIER_HIDDEN:
			hz = z
	check(fz != null and hz != null, "a frozen and a hidden zombie exist (%s / %s)" % [fz, hz])
	if fz != null and hz != null:
		var space: PhysicsDirectSpaceState3D = world.get_world_3d().direct_space_state
		var hit_of := func(z) -> Object:
			var c: Vector3 = z.global_position + Vector3(0, 1.1, 0)
			var q := PhysicsRayQueryParameters3D.create(c + Vector3(6, 0, 0), c - Vector3(1, 0, 0), 4)
			var r := space.intersect_ray(q)
			return r.get("collider") if not r.is_empty() else null
		var fh = hit_of.call(fz)
		check(fh != null and (fh == fz or fz.is_ancestor_of(fh)), "a shot at a frozen (far, drawn) zombie hits it (%s)" % fh)
		var hh = hit_of.call(hz)
		check(hh == null or not (hh == hz or hz.is_ancestor_of(hh)), "a hidden zombie is out of the physics space")
		var hp0: float = fz.health
		fz.request_damage(10.0, false, 1)
		var fw := false
		for _i in 30:
			await physics_frame
			if not sp.is_dormant(fz):
				fw = true
				break
		check(fw and fz.health < hp0, "a hit wakes the frozen zombie (health %.0f -> %.0f)" % [hp0, fz.health])

	# ---------------------------------------------------------------- noise wakes a dormant zombie
	var nz = null
	for z in _zombies():
		if sp.is_dormant(z) and z.state_id != Zombie.State.DEAD and z.global_position.distance_to(p.global_position) > 180.0:
			nz = z
			break
	check(nz != null, "a dormant zombie for the noise check")
	if nz != null:
		var npos: Vector3 = nz.global_position + Vector3(12, 0, 0)
		get_tree_call_noise(npos, 60.0)   # what a siren (vehicle.gd) / gunshot (player.emit_noise) does
		var nw := false
		for _i in 30:
			await physics_frame
			if not sp.is_dormant(nz):
				nw = true
				break
		check(nw and nz.state_id == Zombie.State.INVESTIGATE, "a noise in hearing range wakes the dormant zombie, which investigates (state %d)" % nz.state_id)

	# ---------------------------------------------------------------- death + respawn adds nothing
	var before_death: int = sp.alive_count()
	var made_before: int = sp.spawned_total
	p.dev_god = false
	p.request_damage(100000.0, false, 0)
	await _frames(10)
	check(p.is_dead, "player died")
	await _frames(120)
	p.respawn(world.get_spawn_point(0))
	await _frames(240)
	check(not p.is_dead, "player respawned")
	check(sp.alive_count() <= before_death and sp.spawned_total == made_before, "death + respawn added no zombie (%d -> %d, spawned_total %d -> %d)" % [before_death, sp.alive_count(), made_before, sp.spawned_total])

	# ---------------------------------------------------------------- explicit dev spawn still works (only source)
	var dev = root.get_node_or_null("DevMode")
	if dev != null and dev.has_method("spawn_zombies"):
		var c0: int = sp.alive_count()
		var made: Array = dev.spawn_zombies(2)
		await _frames(3)
		check(made.size() == 2 and sp.alive_count() == c0 + 2, "dev-mode spawn is the only way to add zombies (%d -> %d)" % [c0, sp.alive_count()])

	main.queue_free()
	await _frames(5)
	net.leave()
	await _frames(10)


func get_tree_call_noise(pos: Vector3, radius: float) -> void:
	call_group("zombies", "hear_noise", pos, radius)

extends SceneTree
## Car speed/handling and free look while driving. Run:
##   godot --headless --fixed-fps 60 --path . --script res://tests/t_vehicle_speed_look.gd
## (--fixed-fps 60 runs the simulation unthrottled, ~1 min; without it the run takes real time, ~12 min)
## On a big flat floor, per kind: time to 100 km/h, top speed (full throttle for SPRINT_S), braking to a stop;
## asserts every kind's top speed is 25% under commit 3d85f9d's (V3D85) and that cars turn sharper than on 3d85f9d (TURN3D85). Then: a car stays
## upright through a full-lock turn at speed, and across a strip of small bumps at top speed; mouse motion while
## driving turns the camera but not the car, the view holds where it was put when the mouse goes idle (optional
## auto recentre only after a long idle at speed), C / middle mouse recentres; a car the driver leaves at speed brakes to a stop. Last, on the real
## world (world.tscn, seed 1): flat out along the longest straight road segments, the car stays upright and on its wheels.
## Pass `-- --kinds=sedan,police` to limit the kinds, `-- --measure` to only print numbers (no asserts).

const Vehicle = preload("res://scripts/vehicles/vehicle.gd")
const SPRINT_S := 22.0
const KMH100 := 100.0 / 3.6
## Measured on commit 3d85f9d (before the 25% slow-down): [s to 60 km/h, s to 100 km/h (-1 = never), top m/s].
const V3D85 := {
	"ambulance": [4.00, 5.90, 43.6],
	"delivery": [4.22, 6.68, 36.7],
	"delivery-flat": [4.30, 6.75, 36.7],
	"firetruck": [4.65, 7.48, 34.7],
	"garbage-truck": [4.93, 8.38, 28.8],
	"hatchback-sports": [2.85, 4.07, 55.5],
	"police": [3.30, 4.52, 57.5],
	"race": [2.23, 3.22, 65.2],
	"race-future": [2.27, 3.20, 69.1],
	"sedan": [3.58, 5.27, 47.6],
	"sedan-sports": [2.87, 4.03, 59.5],
	"suv": [3.67, 5.43, 44.7],
	"suv-luxury": [3.73, 5.33, 48.6],
	"taxi": [3.67, 5.37, 47.6],
	"tractor": [4.20, -1.00, 18.0],
	"tractor-police": [4.20, -1.00, 20.9],
	"tractor-shovel": [-1.00, -1.00, 16.0],
	"truck": [4.48, 6.98, 37.7],
	"truck-flat": [4.48, 6.98, 37.7],
	"van": [4.28, 6.52, 39.7],
}
## Turning on commit 3d85f9d with the same speed-holding method (_turn_metrics): [full-lock radius at 15 km/h (m),
## s to turn 90 deg at 40 km/h, at 90 km/h (-1 = cannot reach 90)].
const TURN3D85 := {
	"ambulance": [5.39, 2.38, 5.17],
	"delivery": [5.76, 2.48, 5.12],
	"delivery-flat": [7.06, 2.52, 5.23],
	"firetruck": [7.48, 2.97, 6.32],
	"garbage-truck": [7.51, 2.90, 6.00],
	"hatchback-sports": [3.80, 1.67, 3.60],
	"police": [3.77, 1.78, 3.85],
	"race": [5.18, 1.62, 3.57],
	"race-future": [4.57, 1.63, 3.70],
	"sedan": [3.01, 1.88, 4.08],
	"sedan-sports": [3.28, 1.67, 3.60],
	"suv": [3.73, 2.08, 4.38],
	"suv-luxury": [4.28, 2.13, 4.67],
	"taxi": [2.97, 1.87, 4.07],
	"tractor": [2.77, 2.68, -1.00],
	"tractor-police": [2.62, 2.73, -1.00],
	"tractor-shovel": [3.50, 3.23, -1.00],
	"truck": [7.71, 2.58, 5.57],
	"truck-flat": [6.85, 2.57, 5.55],
	"van": [5.29, 2.42, 5.28],
}
## Turning on agent/carfix (commit 6593a2c, before the owner's "turn about 25% more"), same method and layout.
const TURN_CARFIX := {
	"ambulance": [4.37, 1.62, 3.45],
	"delivery": [4.34, 1.68, 3.43],
	"delivery-flat": [5.32, 1.72, 3.50],
	"firetruck": [5.74, 2.00, 4.22],
	"garbage-truck": [5.70, 1.97, -1.00],
	"hatchback-sports": [3.29, 1.15, 2.42],
	"police": [3.25, 1.20, 2.58],
	"race": [4.49, 1.13, 2.40],
	"race-future": [3.96, 1.10, 2.48],
	"sedan": [2.59, 1.28, 2.73],
	"sedan-sports": [2.85, 1.13, 2.42],
	"suv": [3.19, 1.42, 2.93],
	"suv-luxury": [3.67, 1.45, 3.12],
	"taxi": [2.55, 1.27, 2.72],
	"tractor": [2.53, 1.80, -1.00],
	"tractor-police": [2.39, 1.83, -1.00],
	"tractor-shovel": [3.22, 2.18, -1.00],
	"truck": [5.83, 1.75, 3.72],
	"truck-flat": [5.21, 1.75, 3.72],
	"van": [4.31, 1.63, 3.53],
}
## Turning must now be about 25% sharper than TURN_CARFIX: radius at 15 km/h at most TURN_R_FRAC of it, 90 deg turns at
## 40 / 90 km/h at most TURN_T_FRAC of the time (steer-in time is part of it, so ~0.8-0.85 is the expected range).
const TURN_R_FRAC := 0.9
const TURN_T_FRAC := 0.9
const SLOWER := 0.75   ## top speeds are 25% lower than V3D85

var fails := 0
var measure_only := false
var results := {}


func check(cond: bool, label: String) -> void:
	if measure_only:
		print("INFO  ", label, "  ->  ", "ok" if cond else "no")
		return
	if cond:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label)


func _initialize() -> void:
	_run.call_deferred()


func _frames(n: int) -> void:
	for _i in n:
		await physics_frame


func _down(car: Node) -> int:
	var n := 0
	for vw in car.find_children("*", "VehicleWheel3D", false, false):
		if (vw as VehicleWheel3D).is_in_contact():
			n += 1
	return n


## Height of the car's origin above whatever collider is under it (road, terrain).
func _ground_gap(car: Node3D) -> float:
	var space := car.get_world_3d().direct_space_state
	var from := car.global_position + Vector3.UP * 1.5
	var r := space.intersect_ray(PhysicsRayQueryParameters3D.create(from, from + Vector3.DOWN * 8.0, 1, [car.get_rid()]))
	return 0.0 if r.is_empty() else car.global_position.y - (r["position"] as Vector3).y


func _floor() -> void:
	var floor_body := StaticBody3D.new()
	floor_body.collision_layer = 1
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(400, 1, 4000)
	cs.shape = box
	floor_body.add_child(cs)
	floor_body.position = Vector3(0, -0.5, -1700)
	root.add_child(floor_body)


func _spawn(kind: String, pos: Vector3, player: Node3D) -> Node:
	var car = Vehicle.new()
	car.setup(kind)
	car.name = "Car_" + kind.replace("-", "_")
	car.position = pos
	root.add_child(car)
	await _frames(60)
	# the run is long (many simulated minutes): keep the test player fed and alive, a dead player cannot drive
	for k in ["health", "hunger", "thirst"]:
		if k in player:
			player.set(k, 100.0)
	player.global_position = pos + Vector3(3, 0.5, 0)
	await _frames(2)
	car.interact(player)
	await _frames(2)
	car.scripted = true
	return car


func _drop(car: Node, player: Node3D) -> void:
	car.scripted = false
	car.set("_last_toggle", -100000)
	car.interact(player)
	await _frames(2)
	car.queue_free()
	await _frames(2)


func _run() -> void:
	for a in OS.get_cmdline_user_args():
		if a == "--measure":
			measure_only = true
	var kinds: Array = Vehicle.SPECS.keys()
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--kinds="):
			kinds = Array(a.trim_prefix("--kinds=").split(","))
	print("INFO  physics engine: ", ProjectSettings.get_setting("physics/3d/physics_engine"), "  tick ", Engine.physics_ticks_per_second)
	await physics_frame
	_floor()
	var player = (load("res://scenes/player/player.tscn") as PackedScene).instantiate()
	player.name = "1"
	player.position = Vector3(3, 0.5, 0)
	root.add_child(player)
	await _frames(5)

	for kind in kinds:
		await _speed_run(str(kind), player)
	print("SPEEDS  ", JSON.stringify(results))
	await _turn_test("sedan", player)
	await _turn_test("police", player)
	await _turn_test("truck", player)
	await _bump_test("race-future", player)
	await _bump_test("police", player)
	await _look_test(player)
	await _exit_brake_test(player)
	await _mouse_dir_test(player)
	var turns := {}
	for kind in kinds:
		var m: Dictionary = await _turn_metrics(str(kind), player)
		turns[kind] = m
		if TURN3D85.has(kind):
			var ref: Array = TURN3D85[kind]
			check(float(m.get("r15", 99.0)) <= float(ref[0]) * 0.95 + 0.05, "%s turns tighter at 15 km/h (radius %.2f m, was %.2f)" % [kind, float(m.get("r15", 99.0)), float(ref[0])])
			for k in [["t90_40", 1], ["t90_90", 2]]:
				var now := float(m.get(k[0], -1.0))
				var was := float(ref[k[1]])
				if now > 0.0 and was > 0.0:
					check(now < was * 0.85, "%s turns 90 deg faster at %s km/h (%.2f s, was %.2f)" % [kind, str(k[0]).trim_prefix("t90_"), now, was])
		if TURN_CARFIX.has(kind):
			var cf: Array = TURN_CARFIX[kind]
			check(float(m.get("r15", 99.0)) <= float(cf[0]) * TURN_R_FRAC, "%s turns ~25%% tighter than carfix at 15 km/h (radius %.2f m, was %.2f)" % [kind, float(m.get("r15", 99.0)), float(cf[0])])
			for k in [["t90_40", 1], ["t90_90", 2]]:
				var now2 := float(m.get(k[0], -1.0))
				var was2 := float(cf[k[1]])
				if now2 > 0.0 and was2 > 0.0:
					check(now2 <= was2 * TURN_T_FRAC, "%s turns 90 deg ~25%% faster than carfix at %s km/h (%.2f s, was %.2f)" % [kind, str(k[0]).trim_prefix("t90_"), now2, was2])
		if TURN3D85.has(kind):
			for k in ["40", "90"]:
				if m.has("up" + k):
					check(float(m["up" + k]) > 0.8 and float(m["slip" + k]) < 20.0, "%s full-lock turn at %s km/h stays upright, no spin-out (up.y %.2f, slip %.0f deg)" % [kind, k, float(m["up" + k]), float(m["slip" + k])])
	print("TURNS  ", JSON.stringify(turns))
	for kind in kinds:
		await _steer_test(str(kind), player)
	await _map_road_test(player)
	print("RESULT  fails=%d" % fails)
	quit(1 if fails > 0 else 0)


func _speed_run(kind: String, player: Node3D) -> void:
	var car = await _spawn(kind, Vector3(0, 1.2, 0), player)
	car.throttle_in = 1.0
	var dt := 1.0 / Engine.physics_ticks_per_second
	var t := 0.0
	var t100 := -1.0
	var t60 := -1.0
	var top := 0.0
	var min_up := 1.0
	while t < SPRINT_S:
		await physics_frame
		t += dt
		var v: float = car.forward_speed()
		top = maxf(top, v)
		min_up = minf(min_up, car.global_transform.basis.y.y)
		if t100 < 0.0 and v >= KMH100:
			t100 = t
		if t60 < 0.0 and v >= 60.0 / 3.6:
			t60 = t
	# braking from top speed
	car.throttle_in = -1.0
	var bt := 0.0
	var p0: Vector3 = car.global_position
	while bt < 12.0 and car.forward_speed() > 0.5:
		await physics_frame
		bt += dt
	var bdist: float = car.global_position.distance_to(p0)
	# reverse
	var rv := 0.0
	var rt := 0.0
	while rt < 6.0:
		await physics_frame
		rt += dt
		rv = minf(rv, car.forward_speed())
	car.throttle_in = 0.0
	results[kind] = {"t60": snappedf(t60, 0.01), "t100": snappedf(t100, 0.01), "top": snappedf(top, 0.1), "brake_s": snappedf(bt, 0.01),
		"brake_m": snappedf(bdist, 0.1), "reverse": snappedf(-rv, 0.1)}
	print("INFO  %-16s 0-100 %5.2f s  top %5.1f m/s (%3d km/h)  brake %4.1f s / %5.1f m  reverse %4.1f m/s  min_up %.2f"
		% [kind, t100, top, int(top * 3.6), bt, bdist, -rv, min_up])
	check(min_up > 0.9, "%s stays level on a straight sprint (min up.y %.2f)" % [kind, min_up])
	check(bt < 6.0, "%s brakes to a stop from top speed in < 6 s (%.1f s)" % [kind, bt])
	check(-rv > 5.0 and -rv < 16.0, "%s reverse speed sensible (%.1f m/s)" % [kind, -rv])
	if V3D85.has(kind):
		var ref: Array = V3D85[kind]
		var want := float(ref[2]) * SLOWER
		check(absf(top - want) < want * 0.06, "%s top speed %.1f m/s = 75%% of 3d85f9d's %.1f (want %.1f +-6%%)" % [kind, top, float(ref[2]), want])
		if float(ref[0]) > 0.0 and want > 60.0 / 3.6 * 1.15:
			check(t60 > 0.0 and t60 < float(ref[0]) * 1.6, "%s 0-60 km/h %.2f s stays brisk (3d85f9d %.2f s)" % [kind, t60, float(ref[0])])
	await _drop(car, player)


func _turn_test(kind: String, player: Node3D) -> void:
	var car = await _spawn(kind, Vector3(0, 1.2, -400), player)
	car.throttle_in = 1.0
	var target: float = minf(float(car.spec.get("speed", 30.0)) * 0.8, 35.0)
	var guard := 0
	while car.forward_speed() < target and guard < 1500:
		await physics_frame
		guard += 1
	var v0: float = car.forward_speed()
	var yaw0: float = car.rotation.y
	car.steer_in = 1.0
	var min_up := 1.0
	var max_rate := 0.0
	var turned := 0.0
	var prev_yaw: float = car.rotation.y
	var max_slip := 0.0
	var v_dir0: Vector3 = car.linear_velocity
	for i in 240:
		await physics_frame
		min_up = minf(min_up, car.global_transform.basis.y.y)
		var vel: Vector3 = car.linear_velocity
		var nose: Vector3 = -car.global_transform.basis.z
		if vel.length() > 3.0:
			max_slip = maxf(max_slip, rad_to_deg(absf(Vector2(nose.x, nose.z).angle_to(Vector2(vel.x, vel.z)))))
		turned += absf(angle_difference(prev_yaw, car.rotation.y))
		prev_yaw = car.rotation.y
		max_rate = maxf(max_rate, absf(car.angular_velocity.y))
	var v1: float = car.forward_speed()
	var vel_turn := absf(Vector2(v_dir0.x, v_dir0.z).angle_to(Vector2(car.linear_velocity.x, car.linear_velocity.z)))
	print("INFO  turn %s: max slip angle %.1f deg, velocity heading changed %.2f rad (last-frame mod PI)" % [kind, absf(max_slip), vel_turn])
	check(absf(max_slip) < 25.0, "%s does not spin out in a full-lock turn at speed (max slip %.1f deg)" % [kind, absf(max_slip)])
	car.steer_in = 0.0
	car.throttle_in = 0.0
	print("INFO  turn %s at %.1f m/s: turned %.2f rad in 4 s (end speed %.1f), min up.y %.2f, max yaw rate %.2f, steering now %.3f"
		% [kind, v0, turned, v1, min_up, max_rate, car.steering])
	check(min_up > 0.75, "%s stays upright through a full-lock turn at %.0f m/s (min up.y %.2f)" % [kind, v0, min_up])
	check(turned > 0.6, "%s actually turns at speed (%.2f rad)" % [kind, turned])
	await _drop(car, player)


## A strip of low bumps (10 cm ridges) across the floor; drive over them flat out.
func _bump_test(kind: String, player: Node3D) -> void:
	var x0 := 120.0
	var bumps := Node3D.new()
	root.add_child(bumps)
	for i in 60:
		var sb := StaticBody3D.new()
		var cs := CollisionShape3D.new()
		var cyl := CylinderShape3D.new()
		cyl.radius = 0.4 + 0.15 * float(i % 3)
		cyl.height = 30.0
		cs.shape = cyl
		cs.rotation = Vector3(0, 0, PI * 0.5)
		sb.add_child(cs)
		sb.position = Vector3(x0, -cyl.radius + 0.10 + 0.05 * float(i % 2), -700.0 - float(i) * 9.0 - float(i % 4) * 1.7)
		bumps.add_child(sb)
	var car = await _spawn(kind, Vector3(x0, 1.2, -100), player)
	var y_rest: float = car.global_position.y
	car.throttle_in = 1.0
	var min_up := 1.0
	var max_air := 0.0
	var vmax := 0.0
	var max_vy := 0.0
	var air_frames := 0
	var strip_frames := 0
	for i in 60 * 60:
		await physics_frame
		var z: float = car.global_position.z
		if z < -690.0 and z > -1250.0:
			strip_frames += 1
			min_up = minf(min_up, car.global_transform.basis.y.y)
			max_air = maxf(max_air, car.global_position.y - y_rest)
			max_vy = maxf(max_vy, absf(car.linear_velocity.y))
			vmax = maxf(vmax, car.forward_speed())
			if _down(car) == 0:
				air_frames += 1
		if z < -1260.0:
			break
	print("INFO  bumps %s: v up to %.1f m/s, min up.y %.2f, max rise %.2f m, max |vy| %.2f, all wheels off %d/%d frames, end z %.0f"
		% [kind, vmax, min_up, max_air, max_vy, air_frames, strip_frames, car.global_position.z])
	check(car.global_position.z < -1250.0, "%s crossed the bump strip" % kind)
	check(min_up > 0.8, "%s stays upright over bumps at speed (min up.y %.2f)" % [kind, min_up])
	check(max_air < 0.6, "%s does not launch off small bumps (max rise %.2f m)" % [kind, max_air])
	check(air_frames < strip_frames / 10, "%s keeps wheels on the road over bumps (%d/%d airborne frames)" % [kind, air_frames, strip_frames])
	await _drop(car, player)
	bumps.queue_free()


func _look_test(player: Node3D) -> void:
	var car = await _spawn("sedan", Vector3(-100, 1.2, -100), player)
	if not car.has_method("add_look"):
		check(false, "vehicle has free look (add_look)")
		await _drop(car, player)
		return
	car.throttle_in = 0.6
	await _frames(60)
	var cam: Camera3D = car.get_node_or_null("ChaseCam")
	check(cam != null and cam.current, "driving camera is current")
	var car_yaw0: float = car.rotation.y
	var cam_fwd0: Vector3 = -cam.global_transform.basis.z
	# mouse motion through the player's real input path (headless cannot capture the mouse, so call the handler)
	for i in 20:
		player.call("_look_motion", Vector2(40.0, -6.0))
		await process_frame
	await _frames(20)
	var cam_fwd1: Vector3 = -cam.global_transform.basis.z
	var cam_turn := rad_to_deg(absf(angle_difference(atan2(cam_fwd0.x, cam_fwd0.z), atan2(cam_fwd1.x, cam_fwd1.z))))
	var car_turn := rad_to_deg(absf(angle_difference(car_yaw0, car.rotation.y)))
	print("INFO  look: camera yaw moved %.1f deg, car heading moved %.1f deg, look_yaw %.1f deg pitch %.1f deg"
		% [cam_turn, car_turn, rad_to_deg(car.look_yaw), rad_to_deg(car.look_pitch)])
	check(cam_turn > 45.0, "mouse motion turns the driving camera (%.1f deg)" % cam_turn)
	check(car_turn < 3.0, "mouse motion does not steer the car (%.1f deg)" % car_turn)
	check(car.look_yaw < 0.0, "mouse right looks right (look_yaw %.2f)" % car.look_yaw)
	# limits
	for i in 80:
		player.call("_look_motion", Vector2(80.0, -80.0))
	check(absf(car.look_yaw) <= deg_to_rad(150.5), "yaw clamped to +-150 deg (%.1f)" % rad_to_deg(car.look_yaw))
	check(absf(car.look_pitch) <= deg_to_rad(70.5), "pitch clamped (%.1f)" % rad_to_deg(car.look_pitch))
	# first-person cockpit view also honours the look offset
	car.call("toggle_view")
	await _frames(5)
	var fp_fwd: Vector3 = -cam.global_transform.basis.z
	var car_fwd: Vector3 = -car.global_transform.basis.z
	var fp_ang := rad_to_deg(car_fwd.angle_to(fp_fwd))
	check(car.first_person and fp_ang > 60.0, "cockpit view looks along the free-look offset (%.0f deg off the nose)" % fp_ang)
	car.call("toggle_view")
	# idle -> the view stays where the player put it (hold a look out of the side window); no auto recentre by default
	var held_yaw: float = car.look_yaw
	var held_pitch: float = car.look_pitch
	await _frames(300)   # 5 s at 60 fps, no mouse input, car moving
	print("INFO  after %d frames idle at %.0f km/h: look_yaw %.1f pitch %.1f" % [300, absf(car.forward_speed()) * 3.6, rad_to_deg(car.look_yaw), rad_to_deg(car.look_pitch)])
	check(absf(car.forward_speed()) > 3.0, "car is moving during the idle look (%.1f m/s)" % car.forward_speed())
	check(absf(car.look_yaw - held_yaw) < deg_to_rad(0.5) and absf(car.look_pitch - held_pitch) < deg_to_rad(0.5),
		"free look holds after 5 s without mouse input (yaw %.1f -> %.1f deg)" % [rad_to_deg(held_yaw), rad_to_deg(car.look_yaw)])
	if "auto_recenter" in car:
		check(not bool(car.get("auto_recenter")), "auto recentre is off by default")
		# optional setting: a gentle return only after a long idle (> 8 s) while driving fast (> 40 km/h)
		car.set("auto_recenter", true)
		car.set("_look_idle", 0.0)
		await _frames(60 * 6)
		check(absf(car.look_yaw - held_yaw) < deg_to_rad(0.5), "auto recentre (setting on) still waits through 6 s idle (%.1f deg)" % rad_to_deg(car.look_yaw))
		await _frames(60 * 5)
		var kmh: float = absf(car.forward_speed()) * 3.6
		print("INFO  auto recentre on, 11 s idle at %.0f km/h: look_yaw %.1f deg" % [kmh, rad_to_deg(car.look_yaw)])
		check(kmh > 40.0, "car above 40 km/h for the auto recentre check (%.0f)" % kmh)
		check(absf(car.look_yaw) < absf(held_yaw) * 0.5, "auto recentre (setting on) eases the view back after a long idle at speed (%.1f deg)" % rad_to_deg(car.look_yaw))
		car.set("auto_recenter", false)
	# recentre key
	player.call("_look_motion", Vector2(-300.0, 0.0))
	check(car.look_yaw > 0.3, "look left (%.2f)" % car.look_yaw)
	car.call("recenter_look")
	await create_timer(0.8).timeout
	check(absf(car.look_yaw) < deg_to_rad(5.0), "recentre key snaps the view back (%.1f deg)" % rad_to_deg(car.look_yaw))
	# exit faces the camera direction
	player.call("_look_motion", Vector2(-500.0, 0.0))
	await _frames(5)
	var look_dir: Vector3 = -cam.global_transform.basis.z
	car.throttle_in = 0.0
	car.handbrake_in = 1.0
	await _frames(120)
	car.scripted = false
	car.set("_last_toggle", -100000)
	look_dir = -cam.global_transform.basis.z
	car.interact(player)
	await _frames(3)
	var pf: Vector3 = -player.global_transform.basis.z
	var exit_ang := rad_to_deg(Vector2(pf.x, pf.z).angle_to(Vector2(look_dir.x, look_dir.z)))
	check(player.vehicle == null, "exited the car")
	check(absf(exit_ang) < 10.0, "on exit the player faces where the camera looked (%.1f deg)" % exit_ang)
	check(player.camera.current or player.third_person, "player camera current after exit")
	car.queue_free()
	await _frames(2)


## Mouse direction in the car matches on foot: the same InputEventMouseMotion through Player._unhandled_input turns the
## on-foot view and the car's view (chase AND cockpit) the same way: mouse right -> right, mouse up -> up.
func _mouse_ev(rel: Vector2) -> InputEventMouseMotion:
	var e := InputEventMouseMotion.new()
	e.relative = rel
	return e


func _send_mouse(player: Node3D, rel: Vector2) -> void:
	# the real input path (Player._unhandled_input) when the mouse can be captured; headless usually cannot capture it,
	# then call the handler the captured branch calls, with the same event payload
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		player.call("_unhandled_input", _mouse_ev(rel))
	else:
		player.call("_look_motion", _mouse_ev(rel).relative)


## Signed yaw of `to` relative to `from` seen from above: + = counter-clockwise = turned LEFT.
static func _yaw_left(from: Vector3, to: Vector3) -> float:
	return atan2(from.z * to.x - from.x * to.z, from.x * to.x + from.z * to.z)


func _mouse_dir_test(player: Node3D) -> void:
	# on foot reference
	player.vehicle = null
	player.global_position = Vector3(60, 1.0, -60)
	await _frames(5)
	var cam0: Camera3D = player.camera
	var f0: Vector3 = -cam0.global_transform.basis.z
	_send_mouse(player, Vector2(50, 0))
	await _frames(2)
	var f1: Vector3 = -cam0.global_transform.basis.z
	var foot_yaw := _yaw_left(f0, f1)
	_send_mouse(player, Vector2(0, -50))
	await _frames(2)
	var f2: Vector3 = -cam0.global_transform.basis.z
	var foot_pitch := f2.y - f1.y
	print("INFO  on foot: mouse +50 x -> yaw %.2f deg (+ = left), mouse -50 y -> forward.y %+.3f" % [rad_to_deg(foot_yaw), foot_pitch])
	check(foot_yaw < 0.0, "on foot: mouse right turns the view right")
	check(foot_pitch > 0.0, "on foot: mouse up looks up")
	player.call("apply_look_delta", 0.0, -player.look_pitch)   # level again
	var car = await _spawn("sedan", Vector3(60, 1.2, -80), player)
	car.throttle_in = 0.5
	await _frames(60)
	for view in ["chase", "cockpit"]:
		if (view == "cockpit") != bool(car.first_person):
			car.call("toggle_view")
		car.call("recenter_look")
		await _frames(40)
		var cam: Camera3D = car.get_node("ChaseCam")
		var heading: Vector3 = -car.global_transform.basis.z
		var c0: Vector3 = -cam.global_transform.basis.z
		_send_mouse(player, Vector2(50, 0))
		await _frames(2)
		var c1: Vector3 = -cam.global_transform.basis.z
		var car_yaw := _yaw_left(c0, c1) - _yaw_left(heading, -car.global_transform.basis.z)
		_send_mouse(player, Vector2(0, -50))
		await _frames(2)
		var c2: Vector3 = -cam.global_transform.basis.z
		var car_pitch := c2.y - c1.y
		print("INFO  %s: mouse +50 x -> view yaw %.2f deg (+ = left), mouse -50 y -> forward.y %+.3f" % [view, rad_to_deg(car_yaw), car_pitch])
		check(car_yaw < 0.0 and signf(car_yaw) == signf(foot_yaw), "%s view: mouse right turns the view right, same as on foot (%.2f deg)" % [view, rad_to_deg(car_yaw)])
		check(car_pitch > 0.0 and signf(car_pitch) == signf(foot_pitch), "%s view: mouse up looks up, same as on foot (forward.y %+.3f)" % [view, car_pitch])
		check(absf(absf(car_yaw) - absf(foot_yaw)) < absf(foot_yaw) * 0.25 + 0.002, "%s view: same mouse sensitivity as on foot (%.2f vs %.2f deg)" % [view, rad_to_deg(car_yaw), rad_to_deg(foot_yaw)])
	if car.first_person:
		car.call("toggle_view")
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	await _drop(car, player)


## Rolling direction of a front wheel MESH in the car's frame (flat, pointing to the car's front): its x < 0 means the
## visible wheel points to the car's left (car front is -Z, its left is -X).
func _wheel_roll_dir(car: Node3D, mesh: Node3D) -> Vector3:
	var a: Vector3 = car.global_transform.basis.orthonormalized().inverse() * mesh.global_transform.basis.x
	var r := Vector3(a.z, 0.0, -a.x).normalized()
	return -r if r.z > 0.0 else r


func _steer_test(kind: String, player: Node3D) -> void:
	for side in [1.0, -1.0]:   # +1 = A (steer_in +1 = left), -1 = D
		var car = await _spawn(kind, Vector3(150.0 if side > 0.0 else 175.0, 1.2, -100), player)
		var w_list: Array = car.get("_wheels")
		car.throttle_in = 1.0
		var n := 0
		var spin_ok := 0
		var spin_bad := 0
		var meshes: Array = []
		for w in w_list:
			if w["mesh"] != null:
				meshes.append(w)
		var prev_up := {}
		while car.forward_speed() < 10.0 and n < 600:
			await physics_frame
			n += 1
			var spd: float = car.forward_speed()
			if spd > 1.0 and spd < 6.0:
				var inv: Basis = car.global_transform.basis.orthonormalized().inverse()
				for w in meshes:
					var up: Vector3 = inv * (w["mesh"] as Node3D).global_transform.basis.y
					if prev_up.has(w["mesh"]):
						# tyre rolling forward (car front is -Z): top goes to -Z -> rotation about -X: (up0 x up1).x < 0
						if prev_up[w["mesh"]].cross(up).x < 0.0:
							spin_ok += 1
						else:
							spin_bad += 1
					prev_up[w["mesh"]] = up
		var h0: Vector3 = -car.global_transform.basis.z
		car.throttle_in = 0.4
		car.steer_in = side
		await _frames(30)
		var front_x := 0.0
		var nf := 0
		for w in meshes:
			if bool(w["front"]):
				front_x += _wheel_roll_dir(car, w["mesh"]).x
				nf += 1
		await _frames(30)
		var h1: Vector3 = -car.global_transform.basis.z
		var turned := rad_to_deg(_yaw_left(h0, h1))
		var nm := "A (left)" if side > 0.0 else "D (right)"
		print("INFO  steer %s %s: heading %+.1f deg (+ = left), front wheel mesh roll-dir x %+.2f (- = left), spin fwd %d/%d frames" % [kind, nm, turned, front_x / maxf(nf, 1), spin_ok, spin_ok + spin_bad])
		check(turned * side > 3.0, "%s: %s turns the car %s (%+.1f deg)" % [kind, nm, "left" if side > 0.0 else "right", turned])
		if nf > 0:
			check(front_x * side < 0.0, "%s: %s points the visible front wheels %s" % [kind, nm, "left" if side > 0.0 else "right"])
		if side > 0.0 and spin_ok + spin_bad > 0:
			check(spin_ok > spin_bad * 4, "%s: wheel meshes roll forward when driving forward (%d/%d frames)" % [kind, spin_ok, spin_ok + spin_bad])
		await _drop(car, player)


## Turning metrics with a speed-holding throttle: turning radius at full lock (from v / yaw rate), and time from
## pressing A to a 90 deg change of heading. Returns {r15, t90_40, t90_90, up40, up90, slip40, slip90}.
func _turn_metrics(kind: String, player: Node3D) -> Dictionary:
	var out := {}
	for target_kmh in [15.0, 40.0, 90.0]:
		var car = await _spawn(kind, Vector3(0, 1.2, -2000), player)
		var target: float = target_kmh / 3.6
		var n := 0
		while n < 1200 and car.forward_speed() < target - 0.3:
			car.throttle_in = 1.0
			await physics_frame
			n += 1
		if car.forward_speed() < target - 1.0:
			out["t90_%d" % int(target_kmh)] = -1.0
			await _drop(car, player)
			continue
		for _i in 30:   # settle at the target speed, straight
			car.throttle_in = clampf((target - car.forward_speed()) * 0.6, -1.0, 1.0)
			await physics_frame
		var h0: Vector3 = -car.global_transform.basis.z
		car.steer_in = 1.0
		var t := 0.0
		var t90 := -1.0
		var min_up := 1.0
		var max_slip := 0.0
		var rates: Array = []
		while t < 12.0:
			car.throttle_in = clampf((target - car.forward_speed()) * 0.6, -1.0, 1.0)
			await physics_frame
			t += 1.0 / 60.0
			min_up = minf(min_up, car.global_transform.basis.y.y)
			var vel: Vector3 = car.linear_velocity
			var nose: Vector3 = -car.global_transform.basis.z
			if vel.length() > 2.0:
				max_slip = maxf(max_slip, rad_to_deg(absf(Vector2(nose.x, nose.z).angle_to(Vector2(vel.x, vel.z)))))
			if t > 1.0:
				rates.append([car.linear_velocity.length(), absf(car.angular_velocity.y)])
			if t90 < 0.0 and _yaw_left(h0, nose) >= PI * 0.5:
				t90 = t
				if target_kmh > 20.0:
					break
		if target_kmh < 20.0:
			var vs := 0.0
			var ws := 0.0
			for r in rates:
				vs += float(r[0])
				ws += float(r[1])
			out["r15"] = vs / maxf(ws, 0.001)
		else:
			out["t90_%d" % int(target_kmh)] = t90
			out["up%d" % int(target_kmh)] = min_up
			out["slip%d" % int(target_kmh)] = max_slip
		await _drop(car, player)
	print("TURN  %-16s radius@15 %.2f m   90deg@40 %.2f s   90deg@90 %.2f s   min_up %.2f/%.2f   max slip %.0f/%.0f deg" % [kind,
		float(out.get("r15", -1.0)), float(out.get("t90_40", -1.0)), float(out.get("t90_90", -1.0)),
		float(out.get("up40", 1.0)), float(out.get("up90", 1.0)), float(out.get("slip40", 0.0)), float(out.get("slip90", 0.0))])
	return out


## A driver who gets out of a moving car leaves the handbrake on: the car pulls up instead of coasting on.
func _exit_brake_test(player: Node3D) -> void:
	var car = await _spawn("sedan", Vector3(100, 1.2, -100), player)
	car.throttle_in = 1.0
	var n := 0
	while car.forward_speed() < 60.0 / 3.6 and n < 600:
		await physics_frame
		n += 1
	var v0: float = car.forward_speed()
	var p0: Vector3 = car.global_position
	car.throttle_in = 0.0
	car.scripted = false
	car.set("_last_toggle", -100000)
	car.interact(player)   # out at speed, no brake input
	var frames := 0
	while frames < 600 and car.linear_velocity.length() > 0.3:
		await physics_frame
		frames += 1
	var dist: float = car.global_position.distance_to(p0)
	print("INFO  exit at %.0f km/h: stopped in %.2f s over %.1f m" % [v0 * 3.6, frames / 60.0, dist])
	check(player.vehicle == null, "got out of the moving car")
	check(frames < 60 * 2.5, "car left at %.0f km/h stops within 2.5 s of the driver getting out (%.2f s)" % [v0 * 3.6, frames / 60.0])
	car.queue_free()
	await _frames(2)


## Real terrain: the longest road segments of the built world, flat out with a lane-keeping steer.
func _map_road_test(player: Node3D) -> void:
	var w: Node3D = (load("res://scenes/world/world.tscn") as PackedScene).instantiate()
	w.position = Vector3(0, 0, 0)
	root.add_child(w)
	w.build(1)
	await _frames(2)
	# only the test car: parked map cars on the road would end the run early
	for c in get_nodes_in_group("vehicles"):
		if w.is_ancestor_of(c):
			c.queue_free()
	await _frames(2)
	var t = w.terrain
	var segs: Array = []
	for i in t.road_a.size():
		segs.append([t.road_a[i], t.road_b[i]])
	segs.sort_custom(func(x, y): return (x[0] as Vector2).distance_to(x[1]) > (y[0] as Vector2).distance_to(y[1]))
	for kind in ["police", "sedan", "truck"]:
		var seg: Array = segs[0] if kind != "sedan" else segs[1]
		var a: Vector2 = seg[0]
		var b: Vector2 = seg[1]
		var dir := (b - a).normalized()
		var length := a.distance_to(b)
		var s0 := a + dir * 8.0
		var car = Vehicle.new()
		car.setup(kind)
		car.position = Vector3(s0.x, t.height_at(s0.x, s0.y) + 1.0, s0.y)
		car.rotation.y = atan2(-dir.x, -dir.y)
		w.add_child(car)
		await _frames(150)   # drop onto the road and settle before the run
		player.global_position = car.global_position + Vector3(0, 2.5, 0)
		car.interact(player)
		await _frames(2)
		car.scripted = true
		car.throttle_in = 1.0
		var clearance: float = _ground_gap(car)
		var max_hop := 0.0
		var min_up := 1.0
		var air := 0
		var frames := 0
		var vmax := 0.0
		var max_vy := 0.0
		while frames < 60 * 25:
			await physics_frame
			frames += 1
			var p2 := Vector2(car.global_position.x, car.global_position.z)
			var along := (p2 - a).dot(dir)
			if along > length - 25.0:
				break
			var lateral := dir.cross(p2 - a)   # + = right of the line (map x/z, looking along dir)
			var nose: Vector3 = -car.global_transform.basis.z
			var head_err := dir.angle_to(Vector2(nose.x, nose.z))
			car.steer_in = clampf(lateral * 0.15 + head_err * 2.0, -1.0, 1.0)
			min_up = minf(min_up, car.global_transform.basis.y.y)
			vmax = maxf(vmax, car.forward_speed())
			max_vy = maxf(max_vy, absf(car.linear_velocity.y))
			max_hop = maxf(max_hop, _ground_gap(car) - clearance)
			if _down(car) == 0:
				air += 1
				if OS.get_cmdline_user_args().has("--verbose"):
					print("  air  along %.1f  v %.1f  vy %.2f  y %.2f  ground %.2f" % [along, car.forward_speed(), car.linear_velocity.y, car.global_position.y, t.height_at(car.global_position.x, car.global_position.z)])
		var travelled := (Vector2(car.global_position.x, car.global_position.z) - s0).length()
		print("INFO  map road %s: %.0f m segment, travelled %.0f m in %.1f s, v max %.1f m/s, min up.y %.2f, max |vy| %.2f, max hop %.2f m, all wheels off %d/%d frames"
			% [kind, length, travelled, frames / 60.0, vmax, min_up, max_vy, max_hop, air, frames])
		check(min_up > 0.8, "map road %s: stays upright flat out on real terrain (min up.y %.2f)" % [kind, min_up])
		check(max_hop < 0.5, "map road %s: no launches off crests (max hop %.2f m above its ride height)" % [kind, max_hop])
		check(air < frames / 8, "map road %s: wheels mostly on the road (%d/%d frames with all wheels off)" % [kind, air, frames])
		check(travelled > 60.0, "map road %s: covered ground (%.0f m)" % [kind, travelled])
		car.scripted = false
		car.set("_last_toggle", -100000)
		car.interact(player)
		await _frames(2)
		car.queue_free()
		await _frames(2)
	w.queue_free()
	await _frames(2)

extends SceneTree
## Car speed/handling and free look while driving. Run:
##   godot --headless --fixed-fps 60 --path . --script res://tests/t_vehicle_speed_look.gd
## (--fixed-fps 60 runs the simulation unthrottled, ~1 min; without it the run takes real time, ~12 min)
## On a big flat floor, per kind: time to 100 km/h, top speed (full throttle for SPRINT_S), braking to a stop;
## asserts every kind is clearly faster than the values recorded on the pre-change code (OLD). Then: a car stays
## upright through a full-lock turn at speed, and across a strip of small bumps at top speed; mouse motion while
## driving turns the camera but not the car, and the camera recentres when the mouse goes idle. Last, on the real
## world (world.tscn, seed 1): flat out along the longest straight road segments, the car stays upright and on its wheels.
## Pass `-- --kinds=sedan,police` to limit the kinds, `-- --measure` to only print numbers (no asserts).

const Vehicle = preload("res://scripts/vehicles/vehicle.gd")
const SPRINT_S := 22.0
const KMH100 := 100.0 / 3.6
## Measured on the code before the speed change (commit d0c5059): [seconds to 100 km/h (-1 = never), top m/s].
const OLD := {
	"sedan": [8.30, 30.1], "taxi": [8.32, 30.1], "sedan-sports": [5.72, 38.1], "hatchback-sports": [5.93, 36.1],
	"race": [4.65, 42.1], "race-future": [4.45, 44.1], "police": [6.28, 36.1], "suv": [8.77, 29.1],
	"suv-luxury": [7.85, 31.1], "van": [-1.0, 25.1], "ambulance": [9.45, 28.1], "delivery": [-1.0, 23.1],
	"delivery-flat": [-1.0, 23.1], "truck": [-1.0, 24.1], "truck-flat": [-1.0, 24.1], "garbage-truck": [-1.0, 18.1],
	"firetruck": [-1.0, 22.0], "tractor": [-1.0, 11.1], "tractor-police": [-1.0, 13.1], "tractor-shovel": [-1.0, 10.1],
}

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
	await _map_road_test(player)
	print("RESULT  fails=%d" % fails)
	quit(1 if fails > 0 else 0)


func _speed_run(kind: String, player: Node3D) -> void:
	var car = await _spawn(kind, Vector3(0, 1.2, 0), player)
	car.throttle_in = 1.0
	var dt := 1.0 / Engine.physics_ticks_per_second
	var t := 0.0
	var t100 := -1.0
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
	results[kind] = {"t100": snappedf(t100, 0.01), "top": snappedf(top, 0.1), "brake_s": snappedf(bt, 0.01),
		"brake_m": snappedf(bdist, 0.1), "reverse": snappedf(-rv, 0.1)}
	print("INFO  %-16s 0-100 %5.2f s  top %5.1f m/s (%3d km/h)  brake %4.1f s / %5.1f m  reverse %4.1f m/s  min_up %.2f"
		% [kind, t100, top, int(top * 3.6), bt, bdist, -rv, min_up])
	check(min_up > 0.9, "%s stays level on a straight sprint (min up.y %.2f)" % [kind, min_up])
	check(bt < 6.0, "%s brakes to a stop from top speed in < 6 s (%.1f s)" % [kind, bt])
	check(-rv > 5.0 and -rv < 16.0, "%s reverse speed sensible (%.1f m/s)" % [kind, -rv])
	if OLD.has(kind):
		var old: Array = OLD[kind]
		check(top > float(old[1]) * 1.4, "%s top speed %.1f > 1.4 x old %.1f m/s" % [kind, top, float(old[1])])
		if float(old[0]) > 0.0:
			check(t100 > 0.0 and t100 < float(old[0]) * 0.85, "%s 0-100 km/h %.2f s quicker than old %.2f s" % [kind, t100, float(old[0])])
		else:
			check(t100 > 0.0 or top > float(old[1]) * 1.5, "%s reaches 100 km/h now or is far faster (old never did)" % kind)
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
	# idle -> recentre
	var t0 := Time.get_ticks_msec()
	await create_timer(3.5).timeout
	print("INFO  after %.1f s idle: look_yaw %.1f pitch %.1f" % [(Time.get_ticks_msec() - t0) / 1000.0, rad_to_deg(car.look_yaw), rad_to_deg(car.look_pitch)])
	check(absf(car.look_yaw) < deg_to_rad(3.0) and absf(car.look_pitch) < deg_to_rad(3.0), "camera recentres after the mouse is idle")
	cam_fwd1 = -cam.global_transform.basis.z
	var behind: Vector3 = -car.global_transform.basis.z
	behind.y = 0.0
	var flat := Vector3(cam_fwd1.x, 0.0, cam_fwd1.z)
	check(rad_to_deg(behind.angle_to(flat)) < 8.0, "recentred camera looks along the car again (%.1f deg)" % rad_to_deg(behind.angle_to(flat)))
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

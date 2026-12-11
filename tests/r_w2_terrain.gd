extends SceneTree
## Dead Acres 2 terrain renders (needs a renderer: xvfb-run, NOT --headless):
##   xvfb-run -a -s '-screen 0 1280x720x24' godot --path . --script res://tests/r_w2_terrain.gd -- /abs/outdir [names...]
## Loads the baked world2 like the game (no player, no camera light; sun at 10:30) and saves views of the graded
## terrain: aerial overview, farm and suburb hills, a house on a slope with its pad + driveway, downtown, the south road
## cutting through the ridge, the east road on fill over the creek valley, a long country road.

var out := "/tmp/w2_terrain"
var only: Array = []
var world: Node3D
var cam: Camera3D


func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	if a.size() > 0:
		out = a[0]
	for i in range(1, a.size()):
		only.append(a[i])
	DirAccess.make_dir_recursive_absolute(out)
	_run.call_deferred()


func H(x: float, z: float) -> float:
	return float(world.get_height(x, z))


## Camera `up` m above the ground at (x, z), looking at a point `look_up` m above the ground at (lx, lz).
func _shot(name: String, x: float, z: float, up: float, lx: float, lz: float, look_up: float, fov: float = 65.0) -> void:
	if not only.is_empty() and not only.has(name):
		return
	cam.projection = Camera3D.PROJECTION_PERSPECTIVE
	cam.fov = fov
	var pos := Vector3(x, H(x, z) + up, z)
	var look := Vector3(lx, H(lx, lz) + look_up, lz)
	cam.global_position = pos
	cam.look_at(look, Vector3.UP)
	for i in 4:
		await process_frame
	root.get_viewport().get_texture().get_image().save_png("%s/%s.png" % [out, name])
	print("SAVED %s cam %s -> %s" % [name, pos.snapped(Vector3.ONE * 0.1), look.snapped(Vector3.ONE * 0.1)])


func _run() -> void:
	var w: Node3D = (load("res://scenes/world/world.tscn") as PackedScene).instantiate()
	w.baked_scene = w.WORLD2_SCENE
	w.name = "World"
	root.add_child(w)
	w.build(0)
	world = w
	cam = Camera3D.new()
	cam.far = 1500.0
	root.add_child(cam)
	cam.current = true
	var dn = w.get_node_or_null("DayNight")
	if dn != null:
		dn.set("time_hours", 10.5)
		dn.set("paused", true)
	for i in 10:
		await physics_frame
	var env: Environment = dn.env if dn != null else null
	if env != null:
		env.fog_enabled = false
	await _shot("00_aerial_overview", 250.0, 330.0, 260.0, 0.0, -20.0, 0.0, 60.0)
	await _shot("01_aerial_west", -330.0, 120.0, 140.0, -150.0, 0.0, 0.0, 60.0)
	if env != null:
		env.fog_enabled = true
	# the house on the steepest lot (largest natural fall across its lot) with its pad and driveway
	var best: Node3D = null
	var best_fall := -1.0
	for n in w.find_children("House_*", "Node3D", true, false):
		if not n.has_meta("pad_h") or n.get_parent().name != "Suburbs":
			continue
		var hb: Node3D = n.get_node_or_null(String(n.name)) as Node3D
		if hb == null:
			continue
		var p := hb.global_position
		var fall := 0.0
		for o in [Vector2(14, 0), Vector2(-14, 0), Vector2(0, 14), Vector2(0, -14)]:
			fall = maxf(fall, absf(H(p.x + o.x, p.z + o.y) - float(n.get_meta("pad_h"))))
		if fall > best_fall:
			best_fall = fall
			best = hb
	if best != null:
		var bp := best.global_position
		var fwd: Vector3 = best.global_transform.basis.z   # front facade faces local +Z (the street)
		var side: Vector3 = best.global_transform.basis.x
		var c1: Vector3 = bp + fwd * 20.0 + side * 9.0
		print("INFO house on slope: %s pad %.2f fall %.2f" % [best.get_parent().name, float(best.get_parent().get_meta("pad_h")), best_fall])
		await _shot("10_house_slope_front", c1.x, c1.z, 3.0, bp.x, bp.z, 1.5, 60.0)
		var c2: Vector3 = bp + side * 22.0 + fwd * 6.0
		await _shot("11_house_slope_side", c2.x, c2.z, 2.2, bp.x - side.x * 2.0, bp.z - side.z * 2.0, 1.0, 60.0)
		var c3: Vector3 = bp + fwd * 26.0 - side * 14.0
		await _shot("12_house_slope_aerial", c3.x, c3.z, 14.0, bp.x, bp.z, 0.0, 60.0)
	# suburbs: graded streets between the rows of houses
	await _shot("20_suburb_low_north", -100.0, -150.0, 2.0, -30.0, -185.0, 1.0, 65.0)
	await _shot("21_suburb_ring_west", -185.0, 40.0, 2.5, -185.0, -60.0, 1.0, 60.0)
	await _shot("22_suburb_aerial", -90.0, -95.0, 40.0, -150.0, -165.0, 0.0, 60.0)
	# downtown
	await _shot("30_downtown_street", 4.5, 55.0, 1.7, 4.5, -40.0, 1.6, 70.0)
	# farmland hills
	await _shot("40_farm_hills_west", -200.0, 30.0, 4.0, -300.0, 60.0, 0.0, 65.0)
	await _shot("41_farm_miller", -10.0, -205.0, 8.0, 40.0, -250.0, 0.0, 65.0)
	await _shot("42_country_road_long_w", -195.0, -1.5, 1.8, -300.0, 0.0, 1.5, 60.0)
	await _shot("43_farm_hills_north", 120.0, -205.0, 6.0, 170.0, -290.0, 0.0, 65.0)
	# the south road cutting through the ridge, from the road and from the field beside it
	await _shot("50_ridge_cut_road", 1.8, 240.0, 1.8, 0.0, 300.0, 1.0, 60.0)
	await _shot("51_ridge_cut_side", 45.0, 268.0, 5.0, 0.0, 285.0, 0.0, 60.0)
	# the east road on fill over the creek valley, from the valley floor and from the road
	await _shot("52_creek_fill_side", 214.0, -45.0, 1.8, 213.0, 0.0, 1.0, 55.0)
	await _shot("53_creek_fill_road", 250.0, 1.5, 1.8, 180.0, 0.0, 1.0, 60.0)
	await _shot("54_orchard_road_creek", 250.0, 52.0, 3.0, 236.0, 52.0, 0.5, 60.0)
	# culvert headwalls where the creek passes under the road fills (looking up the creek bed at the embankment)
	await _shot("55_culvert_east_road", 211.0, -26.0, 1.7, 213.0, 0.0, 0.5, 60.0)
	await _shot("56_culvert_orchard_road", 257.0, 66.0, 1.7, 236.0, 52.0, 0.5, 60.0)
	quit(0)

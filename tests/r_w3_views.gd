extends SceneTree
## Dead Acres 3 layout renders (needs a renderer: xvfb-run, NOT --headless):
##   xvfb-run -a -s '-screen 0 1280x720x24' godot --path . --resolution 1280x720 --script res://tests/r_w3_views.gd -- /abs/outdir [view ...]
## Loads scenes/world3/world3.tscn through the world builder and saves a top-down map of the whole world, a town
## close-up, aerial obliques and street-level views (downtown square, old town, subdivision, strip, farm road).

const Layout = preload("res://tools/worldgen3/w3_layout.gd")
var out := "/tmp/w3_views"
var only: Array = []
var world: Node3D


func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	if a.size() > 0:
		out = a[0]
	only = a.slice(1)
	DirAccess.make_dir_recursive_absolute(out)
	_run.call_deferred()


func _fr(n: int) -> void:
	for _i in n:
		await process_frame


func _g(x: float, z: float) -> float:
	return float(world.get_height(x, z))


## Street-level camera at (x, z) eye height e above ground, looking at (tx, tz) th above ground.
func _street(cam: Camera3D, x: float, z: float, tx: float, tz: float, e: float = 1.8, th: float = 1.6) -> void:
	cam.projection = Camera3D.PROJECTION_PERSPECTIVE
	cam.fov = 70
	cam.global_position = Vector3(x, _g(x, z) + e, z)
	cam.look_at(Vector3(tx, _g(tx, tz) + th, tz), Vector3.UP)


func _road_view(cam: Camera3D, name: String, s: float, ahead: float, side: float, e: float = 1.8) -> void:
	var rd: Dictionary = Layout.road_by(name)
	var pts: PackedVector2Array = rd["pts"]
	var a: Vector2 = _at(pts, s)
	var b: Vector2 = _at(pts, s + ahead)
	var d: Vector2 = (b - a).normalized()
	var off := Vector2(d.y, -d.x) * side
	_street(cam, a.x + off.x, a.y + off.y, b.x + off.x * 0.3, b.y + off.y * 0.3, e)


static func _at(pts: PackedVector2Array, s: float) -> Vector2:
	var acc := 0.0
	for k in pts.size() - 1:
		var l: float = pts[k].distance_to(pts[k + 1])
		if s <= acc + l or k == pts.size() - 2:
			return pts[k].lerp(pts[k + 1], clampf((s - acc) / maxf(l, 0.001), 0.0, 1.0))
		acc += l
	return pts[pts.size() - 1]


func _shot(cam: Camera3D, nm: String) -> void:
	await _fr(14)
	root.get_viewport().get_texture().get_image().save_png(out + "/" + nm + ".png")
	print("R_W3 saved ", nm)


## Aerial shots: no visibility-range culling (the game culls small things past a few hundred metres) and no fog.
var _saved := {}
func _far(on: bool) -> void:
	for g in root.find_children("*", "GeometryInstance3D", true, false):
		var gi := g as GeometryInstance3D
		if on:
			_saved[gi] = gi.visibility_range_end
			gi.visibility_range_end = 0.0
		elif _saved.has(gi):
			gi.visibility_range_end = _saved[gi]
	for e in root.find_children("*", "WorldEnvironment", true, false):
		var env: Environment = (e as WorldEnvironment).environment
		if env != null:
			env.fog_enabled = not on
			env.volumetric_fog_enabled = false


func _want(nm: String) -> bool:
	return only.is_empty() or only.has(nm)


func _run() -> void:
	world = (load("res://scenes/world/world.tscn") as PackedScene).instantiate()
	world.baked_scene = world.WORLD3_SCENE
	root.add_child(world)
	world.build(0)
	if world.has_method("set_hour"):
		world.call("set_hour", 13.0)
	var cam := Camera3D.new()
	cam.far = 2500
	root.add_child(cam)
	cam.current = true
	await _fr(30)
	_far(true)
	if _want("00_top"):
		cam.projection = Camera3D.PROJECTION_ORTHOGONAL
		cam.size = 920.0
		cam.global_position = Vector3(0, 700, 0)
		cam.look_at(Vector3(0, 0, 0.001), Vector3(0, 0, -1))
		cam.rotation = Vector3(-PI * 0.5, 0, 0)
		await _shot(cam, "00_top")
	if _want("01_town"):
		cam.projection = Camera3D.PROJECTION_ORTHOGONAL
		cam.size = 420.0
		cam.global_position = Vector3(-60, 700, -40)
		cam.rotation = Vector3(-PI * 0.5, 0, 0)
		await _shot(cam, "01_town")
	if _want("02_aerial_sw"):
		cam.projection = Camera3D.PROJECTION_PERSPECTIVE
		cam.fov = 60
		cam.global_position = Vector3(-330, 170, 260)
		cam.look_at(Vector3(-40, 0, -90), Vector3.UP)
		await _shot(cam, "02_aerial_sw")
	if _want("03_aerial_ne"):
		cam.projection = Camera3D.PROJECTION_PERSPECTIVE
		cam.fov = 60
		cam.global_position = Vector3(330, 190, -380)
		cam.look_at(Vector3(-60, 0, -20), Vector3.UP)
		await _shot(cam, "03_aerial_ne")
	if _want("04_square_aerial"):
		cam.projection = Camera3D.PROJECTION_PERSPECTIVE
		cam.fov = 60
		cam.global_position = Vector3(-140, 55, -125)
		cam.look_at(Vector3(-70, 0, -50), Vector3.UP)
		await _shot(cam, "04_square_aerial")
	_far(false)
	if _want("10_downtown_street"):
		_street(cam, -112.0, -83.0, -30.0, -76.0)
		await _shot(cam, "10_downtown_street")
	if _want("11_square_corner"):
		_street(cam, -106.0, -86.0, -70.0, -50.0, 1.8, 4.0)
		await _shot(cam, "11_square_corner")
	if _want("12_main_south"):
		_street(cam, -37.0, -150.0, -37.0, -40.0)
		await _shot(cam, "12_main_south")
	if _want("20_old_town"):
		_street(cam, -215.0, -137.5, -110.0, -137.5)
		await _shot(cam, "20_old_town")
	if _want("21_subdivision"):
		_road_view(cam, "PRAIRIE_DR", 60.0, 40.0, -2.0)
		await _shot(cam, "21_subdivision")
	if _want("22_willow"):
		_road_view(cam, "WILLOW_DR", 30.0, 40.0, -2.0)
		await _shot(cam, "22_willow")
	if _want("23_subdiv_aerial"):
		cam.projection = Camera3D.PROJECTION_PERSPECTIVE
		cam.fov = 60
		cam.global_position = Vector3(90, 80, -60)
		cam.look_at(Vector3(220, 0, -200), Vector3.UP)
		await _shot(cam, "23_subdiv_aerial")
	if _want("30_strip"):
		_street(cam, 82.0, 37.0, 250.0, 40.0, 2.0)
		await _shot(cam, "30_strip")
	if _want("31_rail"):
		_street(cam, -20.0, 160.0, -120.0, 128.0, 2.5, 6.0)
		await _shot(cam, "31_rail")
	if _want("40_farm_road"):
		_street(cam, 40.0, -367.0, 200.0, -372.0, 1.9)
		await _shot(cam, "40_farm_road")
	if _want("41_section_road"):
		_street(cam, 327.0, 60.0, 330.0, 250.0, 1.9)
		await _shot(cam, "41_section_road")
	if _want("42_farm_aerial"):
		cam.projection = Camera3D.PROJECTION_PERSPECTIVE
		cam.fov = 60
		cam.global_position = Vector3(240, 90, 420)
		cam.look_at(Vector3(120, 0, 300), Vector3.UP)
		await _shot(cam, "42_farm_aerial")
	if _want("43_creek"):
		_street(cam, -360.0, 30.0, -392.0, 70.0, 2.2, 0.0)
		await _shot(cam, "43_creek")
	print("R_W3 DONE")
	quit(0)

extends SceneTree
## Top-down sidewalk close-ups of the baked world2 (needs a renderer: xvfb-run, NOT --headless):
##   xvfb-run -a -s '-screen 0 1280x720x24' godot --path . --script res://tests/r_w2_sidewalks.gd -- /abs/outdir
## Ortho shots (40 m tall) over the city edge corners, the 12 m -> 8 m avenue narrowing, ring-road T junctions and
## corners, a cul-de-sac mouth and an inner city junction; plus a 160 m view of a suburb quadrant.

var out := "/tmp/w2_sidewalks"


func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	if a.size() > 0:
		out = a[0]
	DirAccess.make_dir_recursive_absolute(out)
	_run.call_deferred()


func _run() -> void:
	var w: Node3D = (load("res://scenes/world/world.tscn") as PackedScene).instantiate()
	w.baked_scene = w.WORLD2_SCENE
	root.add_child(w)
	w.build(0)
	var cam := Camera3D.new()
	cam.far = 1000.0
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	root.add_child(cam)
	cam.current = true
	var dn = w.get_node_or_null("DayNight")
	if dn != null:
		dn.set("time_hours", 12.0)
		dn.set("paused", true)
		if dn.get("env") != null:
			(dn.env as Environment).fog_enabled = false
	for i in 8:
		await physics_frame
	var c: float = 120.0
	var ring: float = 185.0
	var swn = w.find_child("Sidewalks", true, false)
	if swn != null and swn.has_meta("layout"):
		var lay: Dictionary = swn.get_meta("layout")
		c = float(lay.get("city_edge", c))
		ring = float(lay.get("ring", ring))
	var shots := [
		["city_corner_nw", Vector2(-c - 4.0, -c - 4.0), 40.0],
		["city_edge_narrowing", Vector2(-60.0, -c - 6.0), 40.0],
		["city_edge_mid", Vector2(-90.0, -c - 6.0), 40.0],
		["ring_t", Vector2(-60.0, -ring + 4.0), 40.0],
		["ring_corner", Vector2(-ring + 4.0, -ring + 4.0), 40.0],
		["inner_junction", Vector2(-60.0, -60.0), 40.0],
		["culdesac_w", Vector2(-c - 34.0, -45.0), 50.0],
		["culdesac_e", Vector2(c + 34.0, 45.0), 50.0],
		["mid_ring_t", Vector2(-60.0, -245.0), 40.0],
		["mid_ring_corner", Vector2(-245.0, -245.0), 40.0],
		["park_spawn", Vector2(-c - 33.0, c + 14.0), 40.0],
		["suburb_quadrant", Vector2(-c - 30.0, -c - 30.0), 160.0],
	]
	for s in shots:
		var p: Vector2 = s[1]
		var h: float = float(w.get_height(p.x, p.y))
		cam.size = float(s[2])
		cam.global_position = Vector3(p.x, h + 60.0, p.y)
		cam.look_at(Vector3(p.x, h, p.y), Vector3.FORWARD)
		for i in 4:
			await process_frame
		root.get_viewport().get_texture().get_image().save_png("%s/%s.png" % [out, s[0]])
		print("SAVED ", s[0])
	quit(0)

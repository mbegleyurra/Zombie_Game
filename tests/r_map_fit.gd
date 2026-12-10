extends SceneTree
## Map screen fit + minimap edge render proof (real game, Hud autoload):
##   xvfb-run -a -s '-screen 0 1920x1080x24' godot --path . --resolution 1280x720 --script res://tests/r_map_fit.gd -- /abs/out_dir [world]
## Opens the full map (M) at several window sizes and checks the whole world square and the whole legend column
## (incl. the close hint) lie inside the window; then stands the player near the north and the east map edge and
## saves the minimap (no black band past the world edge: the minimap window is clamped to the world).
## Prints MAPFIT_OK / MAPFIT_FAIL lines; exit code 1 on any failure.

const MapUI := preload("res://scripts/ui/map_ui.gd")
var out_dir := "/tmp/mapfit"
var world_id := 2
var fails := 0


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out_dir = args[0]
	if args.size() > 1:
		world_id = int(args[1])
	DirAccess.make_dir_recursive_absolute(out_dir)
	_run.call_deferred()


func _check(ok: bool, msg: String) -> void:
	if ok:
		print("MAPFIT_OK   " + msg)
	else:
		fails += 1
		print("MAPFIT_FAIL " + msg)


func _save(name: String) -> void:
	await RenderingServer.frame_post_draw
	var path := "%s/%s.png" % [out_dir, name]
	root.get_viewport().get_texture().get_image().save_png(path)
	print("SAVED " + path)


func _pf(n: int) -> void:
	for _i in n:
		await physics_frame


func _frames(n: int) -> void:
	for _i in n:
		await process_frame


func _map() -> Node:
	for n in get_nodes_in_group(MapUI.GROUP_ALL):
		if n.get_script() == MapUI:
			return n
	return null


func _run() -> void:
	await physics_frame
	var net: Node = root.get_node_or_null("Net")
	net.world_id = world_id
	net.host_solo(5151)
	var main: Node = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	current_scene = main
	await _pf(150)
	var sp = get_first_node_in_group("spawner")
	if sp != null:
		sp.enabled = false
		sp.kill_all()
	var p = net.players.get(1)
	var map = _map()
	_check(map != null, "map UI found")
	if map == null:
		quit(1)
		return
	var pre := "w%d_" % world_id
	for sz in [Vector2i(1280, 720), Vector2i(1024, 768), Vector2i(1920, 1080), Vector2i(800, 600), Vector2i(1600, 900)]:
		DisplayServer.window_set_size(sz)
		root.size = sz
		await _frames(6)
		map.open()
		await _frames(8)
		var vp := Rect2(Vector2.ZERO, Vector2(root.get_visible_rect().size))
		var full: Control = map.full
		var fr := full.get_global_rect()
		var half: float = map.full.half_world()
		var a: Vector2 = full.global_position + full.world_to_map(Vector2(-half, -half))
		var b: Vector2 = full.global_position + full.world_to_map(Vector2(half, half))
		var world_rect := Rect2(a, b - a)
		_check(vp.grow(0.5).encloses(world_rect) and fr.grow(0.5).encloses(world_rect),
			"%dx%d: whole world square %s inside the window and its canvas" % [sz.x, sz.y, str(world_rect)])
		var legend: Control = full.get_parent().get_child(1)
		var lr := legend.get_global_rect()
		_check(vp.grow(0.5).encloses(lr), "%dx%d: legend column %s inside the window" % [sz.x, sz.y, str(lr)])
		var close_lbl: Control = legend.get_child(legend.get_child_count() - 1)
		_check(vp.grow(0.5).encloses(close_lbl.get_global_rect()), "%dx%d: 'M or Esc - Close' visible" % [sz.x, sz.y])
		var scroll: ScrollContainer = legend.get_node_or_null("LegendScroll")
		if scroll != null:
			var inner: Control = scroll.get_child(0)
			var fits: bool = inner.size.y <= scroll.size.y + 0.5
			print("  legend content %.0f px in a %.0f px column (%s)" % [inner.size.y, scroll.size.y, "fits" if fits else "scrolls"])
			if sz == Vector2i(1280, 720):
				_check(fits, "1280x720: the whole legend fits without scrolling")
		await _save("%smap_%dx%d" % [pre, sz.x, sz.y])
		map.close(false)
		await _frames(3)
	DisplayServer.window_set_size(Vector2i(1280, 720))
	root.size = Vector2i(1280, 720)
	await _frames(6)
	# minimap near the edges: the window stays inside the world texture (no black band)
	var half2: float = map.full.half_world()
	for spot in [["north", Vector3(0, 0, -half2 + 30.0)], ["east", Vector3(half2 - 30.0, 0, 40.0)]]:
		var pos: Vector3 = spot[1]
		var space: PhysicsDirectSpaceState3D = p.get_world_3d().direct_space_state
		var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(pos + Vector3(0, 120, 0), pos + Vector3(0, -50, 0), 1))
		if not hit.is_empty():
			pos = hit["position"] + Vector3(0, 0.2, 0)
		p.global_position = pos
		p.velocity = Vector3.ZERO
		p.rotation.y = 0.0 if spot[0] == "north" else -PI * 0.5
		await _pf(20)
		await _frames(4)
		var vc: Vector2 = map.mini.view_center
		var lim: float = half2 - MapUI.MINI_HALF
		_check(absf(vc.x) <= lim + 0.01 and absf(vc.y) <= lim + 0.01,
			"minimap at the %s edge: window centre %s kept within +-%.0f (world +-%.0f)" % [spot[0], str(vc), lim, half2])
		await _save("%sminimap_%s_edge" % [pre, spot[0]])
	# world 2: the ROAD CLOSED boards at the map edge - lettering inside the 2.44 m white face
	if world_id == 2:
		var signs: Array = []
		for n in root.find_children("Text", "Label3D", true, false):
			if (n as Label3D).text == "ROAD CLOSED":
				signs.append(n)
		_check(signs.size() >= 2, "world 2 has ROAD CLOSED signs (%d)" % signs.size())
		for l in signs:
			var lab := l as Label3D
			var font: Font = lab.font if lab.font != null else ThemeDB.fallback_font
			var wm: float = font.get_string_size(lab.text, HORIZONTAL_ALIGNMENT_LEFT, -1, lab.font_size).x * lab.pixel_size
			_check(wm <= 2.3, "%s: lettering %.2f m wide on a 2.44 m face" % [lab.get_parent().name, wm])
		if signs.size() > 0:
			var sg: Node3D = (signs[0] as Node3D).get_parent()
			var fwd: Vector3 = sg.global_basis.z
			var pos: Vector3 = sg.global_position + fwd * 5.5
			var space2: PhysicsDirectSpaceState3D = p.get_world_3d().direct_space_state
			var hit2 := space2.intersect_ray(PhysicsRayQueryParameters3D.create(pos + Vector3(0, 60, 0), pos + Vector3(0, -60, 0), 1))
			if not hit2.is_empty():
				pos = hit2["position"] + Vector3(0, 0.2, 0)
			p.global_position = pos
			p.velocity = Vector3.ZERO
			p.rotation.y = atan2(fwd.x, fwd.z)
			p.look_pitch = 0.0
			p.head.rotation_degrees.x = 0.0
			await _pf(20)
			await _frames(4)
			await _save("%sroad_closed" % pre)
	print("---- r_map_fit %s: %d FAIL" % [pre, fails])
	quit(1 if fails > 0 else 0)

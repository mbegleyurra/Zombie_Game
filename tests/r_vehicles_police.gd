extends SceneTree
## Renders the police station parking area (and a few other car spots). Needs a real renderer (xvfb-run, not --headless):
##   xvfb-run -a -s '-screen 0 1280x720x24' godot --path . --script res://tests/r_vehicles_police.gd -- /abs/out_dir [tag]

var out_dir := "/tmp/vehicles_render"
var tag := "shot"


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out_dir = args[0]
	if args.size() > 1:
		tag = args[1]
	DirAccess.make_dir_recursive_absolute(out_dir)
	_run.call_deferred()


func _shot(name: String, cam: Camera3D, pos: Vector3, look: Vector3) -> void:
	cam.global_position = pos
	cam.look_at(look, Vector3.UP)
	for _i in 8:
		await process_frame
	var img := root.get_viewport().get_texture().get_image()
	img.save_png("%s/%s_%s.png" % [out_dir, tag, name])
	print("SAVED %s/%s_%s.png" % [out_dir, tag, name])


func _run() -> void:
	var w: Node3D = (load("res://scenes/world/world_baked.tscn") as PackedScene).instantiate()
	root.add_child(w)
	for _i in 150:   # let the cars settle
		await physics_frame
	var cam := Camera3D.new()
	cam.fov = 60
	root.add_child(cam)
	cam.current = true
	var ps: Node3D = w.find_child("police_station_1", true, false)
	var c: Vector3 = ps.global_position
	await _shot("police_front", cam, ps.to_global(Vector3(0, 9, 30)), ps.to_global(Vector3(0, 0, 9)))
	await _shot("police_top", cam, ps.to_global(Vector3(0.5, 32, 12)), ps.to_global(Vector3(0, 0, 11)))
	await _shot("police_side", cam, ps.to_global(Vector3(20, 6, 18)), ps.to_global(Vector3(0, 0.5, 11)))
	await _shot("warehouse_yard", cam, Vector3(146, 9, -148), Vector3(164, 1.6, -148))
	print("POLICE root ", c, " yaw ", ps.global_rotation.y)
	quit()

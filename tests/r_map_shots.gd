extends SceneTree
## Renders named camera shots of the baked world. Needs a real renderer (xvfb-run, NOT --headless).
## xvfb-run -a -s '-screen 0 1280x720x24' godot --path . --script res://tests/r_map_shots.gd -- /abs/out_dir /abs/shots.json
## shots.json = [{"name": "x", "pos": [x,y,z], "look": [x,y,z], "fov": 70}, ...]

var out_dir := "/tmp/map_shots"
var cam: Camera3D


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out_dir = args[0]
	var shots: Array = JSON.parse_string(FileAccess.get_file_as_string(args[1])) if args.size() > 1 else []
	DirAccess.make_dir_recursive_absolute(out_dir)
	await physics_frame
	var w: Node3D = (load("res://scenes/world/world_baked.tscn") as PackedScene).instantiate()
	root.add_child(w)
	cam = Camera3D.new()
	cam.far = 600.0
	root.add_child(cam)
	cam.current = true
	for _i in 10:
		await process_frame
	for s in shots:
		var p: Array = s["pos"]
		var l: Array = s["look"]
		cam.fov = float(s.get("fov", 70.0))
		cam.global_position = Vector3(p[0], p[1], p[2])
		var up := Vector3.UP if absf(float(p[0]) - float(l[0])) + absf(float(p[2]) - float(l[2])) > 0.01 else Vector3.FORWARD
		cam.look_at(Vector3(l[0], l[1], l[2]), up)
		for _i in 6:
			await process_frame
		var img := root.get_viewport().get_texture().get_image()
		img.save_png("%s/%s.png" % [out_dir, s["name"]])
		print("SAVED ", s["name"])
	print("DONE")
	quit(0)

extends SceneTree
## Renders close-ups of guns GunSpots put on furniture (world 2): one of each common kind of top, plus a moved floor gun.
## Needs a real renderer:
##   xvfb-run -a -s '-screen 0 1280x720x24' godot --path . --script res://tests/r_gun_spots.gd -- /abs/out_dir

const GunSpots := preload("res://scripts/world/gun_spots.gd")
var out_dir := "/tmp/gun_spots"
var dist := 0.75


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out_dir = args[0]
	if args.size() > 1:
		dist = float(args[1])
	DirAccess.make_dir_recursive_absolute(out_dir)
	_run.call_deferred()


func _run() -> void:
	await physics_frame
	var net: Node = root.get_node_or_null("Net")
	net.world_id = 2
	net.host_solo(31337)
	var main: Node = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	current_scene = main
	for _i in 120:
		await physics_frame
	var sp = get_first_node_in_group("spawner")
	if sp != null:
		sp.set("enabled", false)
		if sp.has_method("kill_all"):
			sp.kill_all()
	var dn = get_first_node_in_group("daynight")
	if dn != null and "time_hours" in dn:
		dn.set("time_hours", 13.0)
	var cam := Camera3D.new()
	cam.fov = 55
	cam.near = 0.02
	root.add_child(cam)
	cam.current = true
	var lamp := OmniLight3D.new()
	lamp.omni_range = 4.0
	lamp.light_energy = 1.6
	cam.add_child(lamp)
	var want := ["house_bedroom|nightstand", "house_bedroom|dresser", "garage|workbench", "farmhouse_kitchen|table_rustic",
		"police_office|desk_steel", "kiosk|checkout", "house_living|tv_cabinet", "barn|workbench", "hardware_store|checkout", "MOVED"]
	var done := {}
	for s in GunSpots.last_report.get("spots", []):
		var k: String = "MOVED" if bool(s["moved"]) else str(s["key"])
		if not want.has(k) or done.has(k):
			continue
		done[k] = true
		var p: Vector3 = s["pos"]
		var item: Node3D = main.world.get_loot(int(s["id"]))
		var yaw := item.global_rotation.y if item != null else 0.0
		var side := Basis(Vector3.UP, yaw) * Vector3(0, 0, 1)
		# small rooms: an angled camera ends up inside a wall, so look down from just above (dist < 0 = top view)
		if dist < 0.0:
			cam.global_position = p + side * 0.12 + Vector3(0, -dist, 0)
		else:
			cam.global_position = p + side * dist + Vector3(0, dist * 0.7, 0)
		cam.look_at(p + Vector3(0, 0.05, 0), Vector3.UP)
		# room culling (vis_ranges.gd) follows the camera every 0.2 s: let it catch up before the shot
		await create_timer(0.8).timeout
		for _i in 4:
			await process_frame
		await RenderingServer.frame_post_draw
		var nm := k.replace("|", "_") + "_" + str(s["item"]).trim_prefix("weapon_")
		root.get_viewport().get_texture().get_image().save_png("%s/%s.png" % [out_dir, nm])
		print("SAVED %s/%s.png at %s" % [out_dir, nm, p])
	quit(0)

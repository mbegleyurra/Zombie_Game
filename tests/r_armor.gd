extends SceneTree
## Armour renders: each helmet + body armour worn on survivor bodies (front / side / back close-ups), a line-up of
## different bodies wearing helmets (hair fit), and every armour pickup on the ground (LootItem).
## xvfb-run -a -s '-screen 0 1280x720x24' godot --path . --script res://tests/r_armor.gd -- /abs/out_dir

const LootItem = preload("res://scripts/world/loot_item.gd")

var out_dir := "/home/kali/Documents/zg_wt/shots_armor3"
const SETS := [["helmet_riot", "armor_police_vest", 4], ["helmet_scrap", "armor_scrap_plate", 11], ["helmet_moto", "armor_tire", 1]]


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out_dir = args[0]
	DirAccess.make_dir_recursive_absolute(out_dir)
	_run.call_deferred()


func _studio() -> Camera3D:
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.42, 0.45, 0.48)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.55, 0.56, 0.6)
	e.ambient_light_energy = 0.8
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.environment = e
	root.add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-40, 35, 0)
	sun.light_energy = 1.3
	sun.shadow_enabled = true
	root.add_child(sun)
	var fill := DirectionalLight3D.new()
	fill.rotation_degrees = Vector3(-20, 200, 0)
	fill.light_energy = 0.35
	root.add_child(fill)
	var ground := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(30, 30)
	ground.mesh = pm
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.33, 0.3, 0.25)
	gm.roughness = 1.0
	ground.material_override = gm
	root.add_child(ground)
	var cam := Camera3D.new()
	cam.fov = 40.0
	root.add_child(cam)
	cam.current = true
	return cam


func _run() -> void:
	var cam := _studio()
	var models: Array = []
	for s in SETS:
		var pm := PlayerModel.new()
		root.add_child(pm)
		pm.build(int(s[2]), false)
		pm.set_armor("%s|%s" % [s[0], s[1]])
		models.append(pm)
	for i in models.size():
		(models[i] as Node3D).position = Vector3(i * 6.0, 0, 0)
	await _idle(models)
	for i in SETS.size():
		var c := Vector3(i * 6.0, 1.15, 0)
		# models face -Z
		cam.position = c + Vector3(0.0, 0.25, -2.6)
		cam.look_at(c)
		await _save("worn_%s_front" % SETS[i][0])
		cam.position = c + Vector3(2.6, 0.25, -0.3)
		cam.look_at(c)
		await _save("worn_%s_side" % SETS[i][0])
		cam.position = c + Vector3(-1.2, 0.4, 2.4)
		cam.look_at(c)
		await _save("worn_%s_back" % SETS[i][0])
		cam.position = c + Vector3(-0.6, 0.45, -1.3)
		cam.look_at(c + Vector3(0, 0.25, 0))
		await _save("worn_%s_head" % SETS[i][0])
	for m in models:
		m.queue_free()
	# hair / hat fit line-up: every body with a helmet
	var line: Array = []
	var helmets := ["helmet_riot", "helmet_scrap", "helmet_moto"]
	for k in 12:
		var pm := PlayerModel.new()
		root.add_child(pm)
		pm.build(k, false)
		pm.set_armor("%s|%s" % [helmets[k % 3], ["armor_police_vest", "armor_scrap_plate", "armor_tire"][k % 3]])
		pm.position = Vector3(20 + (k % 6) * 1.25, 0, (k / 6) * 2.2)
		pm.rotation.y = PI + 0.5
		line.append(pm)
	await _idle(line)
	cam.position = Vector3(23.1, 1.9, -4.6)
	cam.look_at(Vector3(23.1, 1.0, 1.1))
	cam.fov = 55.0
	await _save("worn_lineup")
	for m in line:
		m.queue_free()
	# pickups on the ground
	var ids := ["helmet_riot", "helmet_scrap", "helmet_moto", "armor_police_vest", "armor_scrap_plate", "armor_tire"]
	for k in ids.size():
		var it = LootItem.create(ids[k], 1, k)
		root.add_child(it)
		it.global_position = Vector3(40 + (k % 3) * 0.75, 0.0, (k / 3) * 0.8)
	cam.fov = 40.0
	cam.position = Vector3(40.75, 1.3, -1.6)
	cam.look_at(Vector3(40.75, 0.1, 0.45))
	for _i in 4:
		await process_frame
	await _save("pickups_ground")
	quit()


func _idle(models: Array) -> void:
	for _k in 12:
		for pm in models:
			pm.animate(0.016, 0.0, 0.0, false, false, false, false)
		await process_frame


func _save(n: String) -> void:
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var path := "%s/%s.png" % [out_dir, n]
	root.get_viewport().get_texture().get_image().save_png(path)
	print("SAVED ", path)

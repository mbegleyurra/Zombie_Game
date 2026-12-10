extends SceneTree
## Offline inventory icons for the armour items: each worn model rendered 3/4 front on a transparent background,
## 256 x 256, saved to assets/icons/armor/<id>.png and copied to assets/icons/<id>.png (the inventory looks there).
##   xvfb-run -a -s '-screen 0 1280x720x24' godot --path . --script res://tools/armor/render_armor_icons.gd

const ArmorSystem = preload("res://scripts/items/armor_system.gd")
const ItemDB = preload("res://scripts/world/item_db.gd")
const SIZE := 256


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://assets/icons/armor"))
	var vp := SubViewport.new()
	vp.size = Vector2i(SIZE, SIZE)
	vp.transparent_bg = true
	vp.own_world_3d = true
	vp.msaa_3d = Viewport.MSAA_4X
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(vp)
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_CLEAR_COLOR
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.62, 0.62, 0.66)
	e.ambient_light_energy = 0.9
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.environment = e
	vp.add_child(env)
	var key := DirectionalLight3D.new()
	key.rotation_degrees = Vector3(-35, -30, 0)
	key.light_energy = 1.4
	vp.add_child(key)
	var rim := DirectionalLight3D.new()
	rim.rotation_degrees = Vector3(-15, 150, 0)
	rim.light_energy = 0.6
	vp.add_child(rim)
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	vp.add_child(cam)
	cam.current = true
	for id in ArmorSystem.all_armor_ids():
		var path := str(ItemDB.get_item(id).get("worn_model", ""))
		var inst := (load(path) as PackedScene).instantiate() as Node3D
		vp.add_child(inst)
		var bb := _bounds(inst)
		var c := bb.get_center()
		inst.rotation_degrees.y = 0.0
		# 3/4 front view from slightly above (models face +Z)
		var dir := (Vector3(0.75, 0.45, 1.0) if ArmorSystem.slot_of(id) == "helmet" else Vector3(0.38, 0.22, 1.0)).normalized()
		cam.size = maxf(bb.size.x, maxf(bb.size.y, bb.size.z)) * 1.32
		cam.position = c + dir * 3.0
		cam.look_at(c)
		for _i in 4:
			await process_frame
		await RenderingServer.frame_post_draw
		var img := vp.get_texture().get_image()
		img.convert(Image.FORMAT_RGBA8)
		for out in ["res://assets/icons/armor/%s.png" % id, "res://assets/icons/%s.png" % id]:
			img.save_png(ProjectSettings.globalize_path(out))
			print("ICON ", out)
		inst.queue_free()
		await process_frame
	quit()


func _bounds(n: Node3D) -> AABB:
	var out := AABB()
	var first := true
	for m in n.find_children("*", "MeshInstance3D", true, false):
		var mi := m as MeshInstance3D
		var b := mi.global_transform * mi.get_aabb()
		out = b if first else out.merge(b)
		first = false
	return out

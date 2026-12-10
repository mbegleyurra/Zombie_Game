extends SceneTree
## Offline icon baker for the inventory / HUD (Tarkov-style item pictures on a transparent background).
## Renders every ItemDB item from its own 3D model (guns: the Kuptchi pack gun, everything else: the PickupVisuals /
## ItemDB model) with an orthographic camera into a PNG whose aspect matches the item's grid footprint (CELL_PX per
## cell), plus flat category silhouettes (_cat_<category>.png) used for items without a model and for empty
## equipment slots. Needs a real renderer:
##   xvfb-run -a -s '-screen 0 1280x720x24' godot --path . --script res://tools/icons/bake_icons.gd [-- id1 id2 ...]
## then import the PNGs: godot --headless --path . --import
## Output: res://assets/icons/<item id>.png (scripts/ui/item_icons.gd loads them).

const ItemDB := preload("res://scripts/world/item_db.gd")
const PickupVisuals := preload("res://scripts/world/pickup_visuals.gd")
const ModelUtil := preload("res://scripts/world/model_util.gd")
const OUT := "res://assets/icons/"
const CELL_PX := 96
const MARGIN := 1.14
const GREY := Color(0.62, 0.64, 0.6, 1.0)


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	var only: Array = []
	for a in OS.get_cmdline_user_args():
		only.append(a)
	var ids: Array = ItemDB.all_ids() if only.is_empty() else only
	ids.sort()
	var n := 0
	for id in ids:
		if await _bake_item(str(id)):
			n += 1
	if only.is_empty():
		for cat in CAT_SHAPES:
			await _bake_category(str(cat))
	print("baked %d item icons into %s" % [n, OUT])
	quit(0)


# ------------------------------------------------------------------ 3D item icons

func _model_for(id: String) -> Node3D:
	var d: Dictionary = ItemDB.get_item(id)
	if str(d.get("type", "")) == "weapon" and WeaponDB.has_weapon(str(d.get("weapon_id", ""))):
		var g: Node3D = GunMesh.world_pickup(WeaponDB.get_weapon(str(d["weapon_id"])).model)
		if g == null:
			g = GunMesh.build(WeaponDB.get_weapon(str(d["weapon_id"])).model)
		return g
	if str(d.get("icon_model", "")) != "":
		return ModelUtil.load_fit(str(d["icon_model"]), 0.3)
	var m: Node3D = PickupVisuals.instantiate(id, 0)
	if m == null and str(d.get("model", "")) != "":
		m = ModelUtil.load_fit(str(d["model"]), 0.3)
	return m


func _bake_item(id: String) -> bool:
	var flat = ItemDB.get_item(id).get("icon_flat", null)
	if flat is Array:
		await _bake_flat(id, str(flat[0]), flat[1] as Color, flat[2] as Color)
		return true
	var model := _model_for(id)
	if model == null:
		print("no model for %s (category icon is used)" % id)
		return false
	var fp: Vector2i = ItemDB.footprint(id)
	var vp := _viewport(Vector2i(fp.x * CELL_PX, fp.y * CELL_PX))
	vp.add_child(model)
	await process_frame
	var bb := _aabb(model)
	if bb.size == Vector3.ZERO:
		vp.queue_free()
		return false
	var t := ItemDB.item_type(id)
	var long := t == "weapon" or t == "melee"
	var basis: Basis
	if long:
		basis = _side_basis(bb)
		var mz: Node3D = GunMesh.muzzle_of(model.get_child(0) as Node3D) if t == "weapon" and model.get_child_count() > 0 else null
		if mz == null and t == "weapon":
			mz = GunMesh.muzzle_of(model)
		var c := bb.get_center()
		if mz != null and (basis.inverse() * (mz.global_position - c)).x < 0.0:
			basis = Basis(-basis.x, basis.y, -basis.z)   # muzzle to the right
	else:
		# three-quarter view from the front right, looking down ~30 degrees
		var dir := Vector3(0.55, 0.6, 1.0).normalized()
		basis = Basis.looking_at(-dir, Vector3.UP)
		# lay wide items flat across the cell: turn the model so its long side faces the camera when the cell is wide
		var aspect := float(fp.x) / float(fp.y)
		var w := _extent(bb, basis)
		if (aspect > 1.15 and w.x < w.y) or (aspect < 0.87 and w.x > w.y):
			model.rotation.y += PI * 0.5
			await process_frame
			bb = _aabb(model)
	_frame(vp, bb, basis, float(fp.x) / float(fp.y))
	for _i in 4:
		await process_frame
	await RenderingServer.frame_post_draw
	var img := vp.get_texture().get_image()
	img.save_png(ProjectSettings.globalize_path(OUT + id + ".png"))
	vp.queue_free()
	await process_frame
	return true


func _viewport(sz: Vector2i) -> SubViewport:
	var vp := SubViewport.new()
	vp.size = sz
	vp.transparent_bg = true
	vp.own_world_3d = true
	vp.msaa_3d = Viewport.MSAA_4X
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(vp)
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_CLEAR_COLOR
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.75, 0.76, 0.8)
	e.ambient_light_energy = 0.55
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.environment = e
	vp.add_child(env)
	var key := DirectionalLight3D.new()
	key.light_energy = 1.25
	key.rotation_degrees = Vector3(-40, 35, 0)
	vp.add_child(key)
	var fill := DirectionalLight3D.new()
	fill.light_energy = 0.45
	fill.rotation_degrees = Vector3(-15, -140, 0)
	vp.add_child(fill)
	var cam := Camera3D.new()
	cam.name = "Cam"
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.current = true
	vp.add_child(cam)
	return vp


static func _aabb(n: Node) -> AABB:
	var out := AABB()
	var first := true
	for mi in n.find_children("*", "MeshInstance3D", true, false):
		var m := mi as MeshInstance3D
		if m.mesh == null or not m.is_visible_in_tree():
			continue
		var a: AABB = m.global_transform * m.mesh.get_aabb()
		out = a if first else out.merge(a)
		first = false
	return out


## Side view of a long item: look along its thinnest axis, its longest axis across the picture. Guns: muzzle (-Z) right.
static func _side_basis(bb: AABB) -> Basis:
	var axes := [Vector3.RIGHT, Vector3.UP, Vector3.BACK]
	var dims := [bb.size.x, bb.size.y, bb.size.z]
	var order := [0, 1, 2]
	order.sort_custom(func(a: int, b: int) -> bool: return dims[a] < dims[b])
	var x: Vector3 = axes[order[2]]
	var y: Vector3 = axes[order[1]]
	if order[1] != 1 and order[2] != 1:
		y = Vector3.UP
	if y.dot(Vector3.UP) < 0.0:
		y = -y
	var z := x.cross(y)
	return Basis(x, y, z).orthonormalized()


static func _extent(bb: AABB, basis: Basis) -> Vector2:
	var inv := basis.inverse()
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for i in 8:
		var p: Vector3 = inv * bb.get_endpoint(i)
		lo = Vector2(minf(lo.x, p.x), minf(lo.y, p.y))
		hi = Vector2(maxf(hi.x, p.x), maxf(hi.y, p.y))
	return hi - lo


static func _frame(vp: SubViewport, bb: AABB, basis: Basis, aspect: float) -> void:
	var cam := vp.get_node("Cam") as Camera3D
	var inv := basis.inverse()
	var lo := Vector3(INF, INF, INF)
	var hi := Vector3(-INF, -INF, -INF)
	for i in 8:
		var p: Vector3 = inv * bb.get_endpoint(i)
		lo = Vector3(minf(lo.x, p.x), minf(lo.y, p.y), minf(lo.z, p.z))
		hi = Vector3(maxf(hi.x, p.x), maxf(hi.y, p.y), maxf(hi.z, p.z))
	var c := (lo + hi) * 0.5
	var ext := hi - lo
	cam.keep_aspect = Camera3D.KEEP_HEIGHT
	cam.size = maxf(ext.y, ext.x / aspect) * MARGIN
	cam.near = 0.01
	cam.far = ext.z + 20.0
	cam.global_transform = Transform3D(basis, basis * Vector3(c.x, c.y, hi.z + 5.0))


# ------------------------------------------------------------------ flat category silhouettes (128 x 128 design space)

const CAT_SHAPES := {
	"armor": [[30, 18, 48, 18, 54, 30, 74, 30, 80, 18, 98, 18, 104, 40, 100, 112, 28, 112, 24, 40]],
	"helmet": [[18, 84, 22, 58, 34, 38, 52, 26, 76, 26, 94, 38, 106, 58, 110, 84, 118, 92, 92, 92, 88, 80, 40, 80, 36, 92, 10, 92]],
	"rig": [[28, 22, 46, 22, 52, 34, 76, 34, 82, 22, 100, 22, 104, 54, 104, 106, 24, 106, 24, 54], [30, 62, 46, 62, 46, 98, 30, 98], [56, 62, 72, 62, 72, 98, 56, 98], [82, 62, 98, 62, 98, 98, 82, 98]],
	"backpack": [[40, 22, 88, 22, 102, 36, 106, 112, 22, 112, 26, 36], [48, 12, 80, 12, 80, 22, 48, 22]],
	"weapon": [[6, 58, 52, 54, 58, 46, 92, 46, 96, 52, 122, 52, 122, 58, 96, 60, 92, 66, 70, 66, 64, 84, 54, 84, 56, 66, 34, 70, 22, 84, 8, 82, 16, 66, 6, 66]],
	"pistol": [[24, 40, 104, 40, 104, 54, 64, 56, 60, 92, 40, 92, 44, 56, 24, 54]],
	"melee": [[10, 70, 48, 62, 52, 56, 110, 40, 118, 44, 60, 72, 56, 76, 14, 80]],
	"ammo": [[50, 24, 58, 14, 70, 14, 78, 24, 78, 108, 50, 108]],
	"medical": [[52, 20, 76, 20, 76, 52, 108, 52, 108, 76, 76, 76, 76, 108, 52, 108, 52, 76, 20, 76, 20, 52, 52, 52]],
	"consumable": [[38, 26, 90, 26, 94, 34, 94, 102, 90, 108, 38, 108, 34, 102, 34, 34]],
	"material": [[14, 50, 114, 50, 114, 70, 14, 70], [22, 78, 106, 78, 106, 98, 22, 98]],
	"item": [[26, 34, 102, 34, 108, 44, 108, 102, 20, 102, 20, 44]],
}


## Flat two-tone picture from a category silhouette (items without a usable model, e.g. the chest rig): first polygon in
## `body`, the rest (pouches, details) in `detail`, scaled to the item's footprint.
func _bake_flat(id: String, cat: String, body: Color, detail: Color) -> void:
	var fp: Vector2i = ItemDB.footprint(id)
	var sz := Vector2i(fp.x * CELL_PX, fp.y * CELL_PX)
	var vp := SubViewport.new()
	vp.size = sz
	vp.transparent_bg = true
	vp.msaa_2d = Viewport.MSAA_4X
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(vp)
	var k := minf(sz.x, sz.y) / 128.0
	var off := (Vector2(sz) - Vector2(128, 128) * k) * 0.5
	var polys: Array = CAT_SHAPES[cat]
	for pi in polys.size():
		var poly: Array = polys[pi]
		var pts := PackedVector2Array()
		for i in range(0, poly.size(), 2):
			pts.append(off + Vector2(float(poly[i]), float(poly[i + 1])) * k)
		var p := Polygon2D.new()
		p.polygon = pts
		p.color = body if pi == 0 else detail
		p.antialiased = true
		vp.add_child(p)
		var line := Line2D.new()
		line.points = pts
		line.closed = true
		line.width = 2.0 * k
		line.default_color = (body if pi == 0 else detail).darkened(0.45)
		line.antialiased = true
		vp.add_child(line)
	for _i in 3:
		await process_frame
	await RenderingServer.frame_post_draw
	vp.get_texture().get_image().save_png(ProjectSettings.globalize_path(OUT + id + ".png"))
	vp.queue_free()
	await process_frame


func _bake_category(cat: String) -> void:
	var vp := SubViewport.new()
	vp.size = Vector2i(128, 128)
	vp.transparent_bg = true
	vp.msaa_2d = Viewport.MSAA_4X
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(vp)
	for poly in (CAT_SHAPES[cat] as Array):
		var pts := PackedVector2Array()
		for i in range(0, (poly as Array).size(), 2):
			pts.append(Vector2(float(poly[i]), float(poly[i + 1])))
		var p := Polygon2D.new()
		p.polygon = pts
		p.color = GREY
		p.antialiased = true
		vp.add_child(p)
	for _i in 3:
		await process_frame
	await RenderingServer.frame_post_draw
	vp.get_texture().get_image().save_png(ProjectSettings.globalize_path(OUT + "_cat_" + cat + ".png"))
	vp.queue_free()
	await process_frame

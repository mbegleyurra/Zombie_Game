extends Node3D
## Dev mode collision-shape drawing (scripts/dev/dev_mode.gd). Godot's own "Visible Collision Shapes" only builds its
## debug meshes when shapes enter the tree, so it cannot be switched on mid-game; instead this draws
## Shape3D.get_debug_mesh() line meshes for every CollisionShape3D within RADIUS of the local player, refreshed
## every REFRESH seconds. Terrain-sized shapes (height maps, big concave meshes) are skipped to keep it cheap.

const RADIUS := 35.0
const REFRESH := 0.5
const MAX_SHAPES := 600
const MAX_CONCAVE_FACES := 6000

var _dev: Node
var _active := false
var _t := 0.0
var _pool: Array[MeshInstance3D] = []
var _mat: StandardMaterial3D
var _mat_dyn: StandardMaterial3D
var _fill: StandardMaterial3D
var _fill_dyn: StandardMaterial3D
var _mesh_cache := {}   ## Shape3D instance id -> ArrayMesh
var drawn := 0          ## shapes drawn on the last refresh (tests)
var _shapes: Array = []  ## every CollisionShape3D in the scene, re-scanned every RESCAN refreshes
var _scan_left := 0
const RESCAN := 4


func _ready() -> void:
	top_level = true
	_mat = _make_mat(Color(0.2, 1.0, 0.9), false)
	_mat_dyn = _make_mat(Color(1.0, 0.55, 0.15), false)
	_fill = _make_mat(Color(0.2, 1.0, 0.9, 0.12), true)
	_fill_dyn = _make_mat(Color(1.0, 0.55, 0.15, 0.12), true)


## Lines opaque; the solid faces some debug meshes also carry are a faint see-through fill.
static func _make_mat(c: Color, fill: bool) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = c
	m.disable_receive_shadows = true
	if fill:
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
		m.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	return m


func set_active(on: bool, dev: Node) -> void:
	_dev = dev
	_active = on
	_t = 0.0
	_scan_left = 0
	if not on:
		for mi in _pool:
			mi.visible = false
		drawn = 0
	else:
		refresh()


func _process(delta: float) -> void:
	if not _active:
		return
	_t -= delta
	if _t <= 0.0:
		_t = REFRESH
		refresh()


func refresh() -> void:
	var p = _dev.player() if _dev != null else null
	var scene := get_tree().current_scene
	if p == null or scene == null:
		return
	var center: Vector3 = p.global_position
	var n := 0
	_scan_left -= 1
	if _scan_left <= 0:
		_scan_left = RESCAN
		_shapes = scene.find_children("*", "CollisionShape3D", true, false)
	for cs in _shapes:
		if n >= MAX_SHAPES:
			break
		if not is_instance_valid(cs):
			continue
		var c := cs as CollisionShape3D
		if c.disabled or c.shape == null or not c.is_inside_tree():
			continue
		if c.global_position.distance_to(center) > RADIUS or c.get_parent() == p:
			continue   # far away, or the local player's own capsule (the camera sits inside it)
		var mesh := _mesh_for(c.shape)
		if mesh == null:
			continue
		var mi := _get_mi(n)
		var dyn := c.get_parent() is RigidBody3D or c.get_parent() is CharacterBody3D
		mi.mesh = mesh
		for si in mesh.get_surface_count():
			var am := mesh as ArrayMesh
			var lines: bool = am == null or am.surface_get_primitive_type(si) == Mesh.PRIMITIVE_LINES
			mi.set_surface_override_material(si, (_mat_dyn if dyn else _mat) if lines else (_fill_dyn if dyn else _fill))
		mi.global_transform = c.global_transform
		mi.visible = true
		n += 1
	for i in range(n, _pool.size()):
		_pool[i].visible = false
	drawn = n


func _mesh_for(shape: Shape3D) -> Mesh:
	if shape is HeightMapShape3D or shape is WorldBoundaryShape3D:
		return null
	if shape is ConcavePolygonShape3D and (shape as ConcavePolygonShape3D).get_faces().size() / 3 > MAX_CONCAVE_FACES:
		return null
	var id := shape.get_instance_id()
	if not _mesh_cache.has(id):
		_mesh_cache[id] = shape.get_debug_mesh()
	return _mesh_cache[id]


func _get_mi(i: int) -> MeshInstance3D:
	while _pool.size() <= i:
		var mi := MeshInstance3D.new()
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mi)
		_pool.append(mi)
	return _pool[i]

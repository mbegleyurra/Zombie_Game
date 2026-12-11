extends SceneTree
## Builds the Pocket Knife model (ItemDB "pocket_knife"): a small folding knife shown OPEN, as a survivor holds it.
## No free model of a folding knife fits the game's packs (ITHappy knife_001 is a big fixed-blade combat knife, the
## Kenney food knives are kitchen utensils), so the knife is modelled here from extruded profiles:
##   - drop-point blade, 85 mm, flat-ground (thick spine tapering to a thin edge), thumb stud near the pivot
##   - handle 108 mm x 23 mm x 13 mm: black G10 scales over a steel liner (visible as a bright line round the edge),
##     pivot pin and a steel pocket clip on the right-hand scale
## Axes match the other melee models (ModelUtil.load_fit): length along +Y (handle at y = 0, tip at the top),
## blade width along X (edge -X, spine +X), thickness along Z.
## Output: res://assets/pocket_knife/pocket_knife_mesh.res + pocket_knife.tscn (the scene ItemDB / PickupVisuals load).
## Run: godot --headless --path . --script res://tools/items/make_pocket_knife.gd

const OUT_DIR := "res://assets/pocket_knife/"

var _st: Dictionary = {}   # surface name -> SurfaceTool


func _initialize() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	for s in ["blade", "scales", "steel"]:
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		_st[s] = st
	_blade()
	_handle()
	var mesh := ArrayMesh.new()
	# blade satin steel: moderately metallic so it stays bright without a reflection probe (the open worlds have none)
	var mats := {"blade": _mat(Color(0.78, 0.79, 0.8), 0.35, 0.42), "scales": _mat(Color(0.08, 0.08, 0.08), 0.0, 0.9),
		"steel": _mat(Color(0.62, 0.63, 0.65), 0.85, 0.35)}
	for s in ["blade", "scales", "steel"]:
		var st: SurfaceTool = _st[s]
		st.set_material(mats[s])
		st.commit(mesh)
		mesh.surface_set_name(mesh.get_surface_count() - 1, s)
	var mesh_path := OUT_DIR + "pocket_knife_mesh.res"
	ResourceSaver.save(mesh, mesh_path)
	mesh = load(mesh_path)
	var root_n := Node3D.new()
	root_n.name = "PocketKnife"
	var mi := MeshInstance3D.new()
	mi.name = "Mesh"
	mi.mesh = mesh
	root_n.add_child(mi)
	mi.owner = root_n
	var ps := PackedScene.new()
	ps.pack(root_n)
	ResourceSaver.save(ps, OUT_DIR + "pocket_knife.tscn")
	print("pocket knife: %d surfaces, aabb %s" % [mesh.get_surface_count(), mesh.get_aabb()])
	quit(0)


func _mat(c: Color, metal: float, rough: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.metallic = metal
	m.roughness = rough
	m.metallic_specular = 0.6 if metal > 0.0 else 0.25   # matte G10 scales: no sky-blue sheen
	return m


## One triangle with a flat normal; winding fixed so the face points along `out` (Godot: clockwise = front).
func _tri(s: String, a: Vector3, b: Vector3, c: Vector3, out: Vector3) -> void:
	var n := (b - a).cross(c - a)
	if n.length_squared() < 1e-16:
		return
	if n.dot(out) > 0.0:
		var t := b
		b = c
		c = t
		n = -n
	var st: SurfaceTool = _st[s]
	var nn := -n.normalized()
	for v in [a, b, c]:
		st.set_normal(nn)
		st.set_uv(Vector2(v.x, v.y) * 10.0)
		st.add_vertex(v)


## Extrudes a 2D (x, y) polygon between z = z_of(x, y) on the +Z face and -z_of on the -Z face (z_of: Callable or
## a constant half-thickness), with side walls. `zc` shifts the whole slab along Z.
func _extrude(s: String, poly: PackedVector2Array, half, zc: float = 0.0) -> void:
	var hz := func(p: Vector2) -> float:
		return float(half.call(p)) if half is Callable else float(half)
	var idx := Geometry2D.triangulate_polygon(poly)
	for i in range(0, idx.size(), 3):
		var p0 := poly[idx[i]]
		var p1 := poly[idx[i + 1]]
		var p2 := poly[idx[i + 2]]
		_tri(s, Vector3(p0.x, p0.y, zc + hz.call(p0)), Vector3(p1.x, p1.y, zc + hz.call(p1)), Vector3(p2.x, p2.y, zc + hz.call(p2)), Vector3.BACK)
		_tri(s, Vector3(p0.x, p0.y, zc - hz.call(p0)), Vector3(p1.x, p1.y, zc - hz.call(p1)), Vector3(p2.x, p2.y, zc - hz.call(p2)), Vector3.FORWARD)
	var cen := Vector2.ZERO
	for p in poly:
		cen += p
	cen /= poly.size()
	for i in poly.size():
		var a := poly[i]
		var b := poly[(i + 1) % poly.size()]
		var e := b - a
		var out2 := Vector2(e.y, -e.x)
		if out2.dot((a + b) * 0.5 - cen) < 0.0:
			out2 = -out2
		var out := Vector3(out2.x, out2.y, 0.0)
		var a1 := Vector3(a.x, a.y, zc + hz.call(a))
		var b1 := Vector3(b.x, b.y, zc + hz.call(b))
		var a0 := Vector3(a.x, a.y, zc - hz.call(a))
		var b0 := Vector3(b.x, b.y, zc - hz.call(b))
		_tri(s, a0, b0, b1, out)
		_tri(s, a0, b1, a1, out)


## Cylinder along Z (pins, studs).
func _pin(s: String, c: Vector2, r: float, z0: float, z1: float, seg: int = 12) -> void:
	var poly := PackedVector2Array()
	for i in seg:
		var a := TAU * float(i) / float(seg)
		poly.append(c + Vector2(cos(a), sin(a)) * r)
	_extrude(s, poly, (z1 - z0) * 0.5, (z0 + z1) * 0.5)


func _rounded_rect(x0: float, x1: float, y0: float, y1: float, r: float, seg: int = 5) -> PackedVector2Array:
	var p := PackedVector2Array()
	var corners := [[Vector2(x1 - r, y0 + r), -PI * 0.5], [Vector2(x1 - r, y1 - r), 0.0], [Vector2(x0 + r, y1 - r), PI * 0.5],
		[Vector2(x0 + r, y0 + r), PI]]
	for c in corners:
		for i in seg + 1:
			var a: float = float(c[1]) + PI * 0.5 * float(i) / float(seg)
			p.append((c[0] as Vector2) + Vector2(cos(a), sin(a)) * r)
	return p


## Side profile of the handle, inset by `inset`: a slight belly on the edge side (-X) with a finger groove behind the
## pivot, straight spine (+X), rounded butt and head.
func _handle_outline(inset: float) -> PackedVector2Array:
	var pts := PackedVector2Array()
	var n := 40
	for i in n + 1:   # edge side, butt -> head
		var y := 0.006 + 0.094 * float(i) / float(n)
		var x := -0.0105 - 0.0012 * sin(PI * clampf((y - 0.01) / 0.06, 0.0, 1.0))
		x += 0.0022 * exp(-pow((y - 0.082) / 0.007, 2.0))   # finger groove
		pts.append(Vector2(x + inset, y))
	for i in range(1, 9):   # rounded head over the pivot, edge side -> spine side
		var a := PI - PI * float(i) / 9.0
		pts.append(Vector2(0.0, 0.1) + Vector2(cos(a) * (0.0107 - inset), sin(a) * (0.0062 - inset)))
	for i in n + 1:   # spine side, head -> butt
		var y := 0.1 - 0.094 * float(i) / float(n)
		pts.append(Vector2(0.0108 - inset, y))
	for i in range(1, 9):   # rounded butt, spine side -> edge side
		var a := -PI * float(i) / 9.0
		pts.append(Vector2(0.0, 0.006) + Vector2(cos(a) * (0.0107 - inset), sin(a) * (0.0058 - inset)))
	return pts


const EDGE_X := -0.0095
const SPINE_X := 0.0085


func _blade() -> void:
	# drop-point profile, edge on -X, spine on +X; starts inside the handle (the tang round the pivot)
	var poly := PackedVector2Array([
		Vector2(-0.0075, 0.094), Vector2(EDGE_X, 0.106), Vector2(EDGE_X, 0.148), Vector2(-0.0088, 0.160),
		Vector2(-0.0068, 0.171), Vector2(-0.0038, 0.180), Vector2(0.0012, 0.1885), Vector2(0.0038, 0.179),
		Vector2(0.0062, 0.168), Vector2(SPINE_X, 0.157), Vector2(SPINE_X, 0.094),
	])
	# flat grind: 1.3 mm half-thickness at the spine down to 0.2 mm at the edge
	var half := func(p: Vector2) -> float:
		var k := clampf((p.x - EDGE_X) / (SPINE_X - EDGE_X), 0.0, 1.0)
		return lerpf(0.00025, 0.0013, smoothstep(0.0, 0.75, k))
	_extrude("blade", poly, half)
	# thumb stud on the spine side near the pivot (both faces)
	_pin("steel", Vector2(0.0045, 0.112), 0.0021, -0.0035, 0.0035, 10)


func _handle() -> void:
	var outline := _handle_outline(0.0)
	# steel liner in the middle (shows as a bright seam round the edge), black G10 scales either side
	_extrude("steel", _handle_outline(0.0006), 0.0016)
	_extrude("scales", outline, 0.0024, 0.0042)
	_extrude("scales", outline, 0.0024, -0.0042)
	# pivot pin through the handle at the blade end, a back pin at the butt
	_pin("steel", Vector2(0.0, 0.098), 0.0036, -0.0072, 0.0072, 14)
	_pin("steel", Vector2(0.0, 0.009), 0.0022, -0.0070, 0.0070, 10)
	# pocket clip on the +Z scale along the spine side
	_extrude("steel", _rounded_rect(0.0045, 0.0095, 0.012, 0.080, 0.0022, 3), 0.0005, 0.0071)

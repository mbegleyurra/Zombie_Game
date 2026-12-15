extends SceneTree
## Builds the Duct Tape model (ItemDB "duct_tape"): a roll of silver-grey tape lying flat, cardboard core showing.
## No pack has a tape roll, so it is lathed here: tape 96 mm across x 48 mm tall, 3 mm of the cardboard core
## inside it and the hole through the middle, with the loose end flap peeling off the side.
## Output: res://assets/items/duct_tape_mesh.res + duct_tape.tscn (the scene ItemDB / PickupVisuals load).
## Run: godot --headless --path . --script res://tools/items/make_duct_tape.gd

const OUT_DIR := "res://assets/items/"
const SEG := 40
const R_OUT := 0.048
const R_CORE := 0.034      ## tape inner radius = cardboard outer radius
const R_HOLE := 0.031
const H := 0.048


func _initialize() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	var tape := SurfaceTool.new()
	tape.begin(Mesh.PRIMITIVE_TRIANGLES)
	var core := SurfaceTool.new()
	core.begin(Mesh.PRIMITIVE_TRIANGLES)
	_tube(tape, R_OUT, 0.0, H, true)          # outside wall
	_ring(tape, R_CORE, R_OUT, H, true)       # top face of the tape
	_ring(tape, R_CORE, R_OUT, 0.0, false)    # bottom face
	_tube(core, R_CORE, 0.0, H, false)        # inside of the tape = outside of the core (seen from the hole)
	_tube(core, R_HOLE, -0.001, H + 0.001, false)
	_ring(core, R_HOLE, R_CORE, H + 0.001, true)
	_ring(core, R_HOLE, R_CORE, -0.001, false)
	_flap(tape)
	var mesh := ArrayMesh.new()
	for pair in [[tape, _mat(Color(0.62, 0.64, 0.67), 0.55, 0.45)], [core, _mat(Color(0.55, 0.42, 0.26), 0.0, 0.9)]]:
		var st: SurfaceTool = pair[0]
		st.generate_normals()
		st.commit(mesh)
		mesh.surface_set_material(mesh.get_surface_count() - 1, pair[1])
	var mesh_path := OUT_DIR + "duct_tape_mesh.res"
	ResourceSaver.save(mesh, mesh_path)
	var root := Node3D.new()
	root.name = "DuctTape"
	var mi := MeshInstance3D.new()
	mi.name = "Mesh"
	mi.mesh = load(mesh_path)
	root.add_child(mi)
	mi.owner = root
	var ps := PackedScene.new()
	ps.pack(root)
	ResourceSaver.save(ps, OUT_DIR + "duct_tape.tscn")
	root.free()
	print("duct tape model saved")
	quit(0)


func _mat(c: Color, metal: float, rough: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.metallic = metal
	m.roughness = rough
	return m


func _p(r: float, a: float, y: float) -> Vector3:
	return Vector3(cos(a) * r, y, sin(a) * r)


## Cylinder wall of radius r between y0 and y1; out = faces point away from the axis.
func _tube(st: SurfaceTool, r: float, y0: float, y1: float, out: bool) -> void:
	for i in SEG:
		var a0 := TAU * float(i) / SEG
		var a1 := TAU * float(i + 1) / SEG
		var q := [_p(r, a0, y0), _p(r, a1, y0), _p(r, a1, y1), _p(r, a0, y1)]
		_quad(st, q, out)


## Flat annulus at height y between radii r0 and r1; up = faces point up.
func _ring(st: SurfaceTool, r0: float, r1: float, y: float, up: bool) -> void:
	for i in SEG:
		var a0 := TAU * float(i) / SEG
		var a1 := TAU * float(i + 1) / SEG
		var q := [_p(r0, a0, y), _p(r0, a1, y), _p(r1, a1, y), _p(r1, a0, y)]
		_quad(st, q, not up)


## The loose end: a thin strip curling off the outside of the roll.
func _flap(st: SurfaceTool) -> void:
	var a := 0.4
	var n := 6
	for i in n:
		var t0 := float(i) / n
		var t1 := float(i + 1) / n
		var r0 := R_OUT + 0.0015 + t0 * t0 * 0.022
		var r1 := R_OUT + 0.0015 + t1 * t1 * 0.022
		var b0 := a + t0 * 0.55
		var b1 := a + t1 * 0.55
		var q := [_p(r0, b0, 0.004), _p(r1, b1, 0.004), _p(r1, b1, H - 0.004), _p(r0, b0, H - 0.004)]
		_quad(st, q, true)
		_quad(st, q, false)


func _quad(st: SurfaceTool, q: Array, flip: bool) -> void:
	var idx := [0, 1, 2, 0, 2, 3] if flip else [0, 2, 1, 0, 3, 2]
	for k in idx:
		st.add_vertex(q[k])

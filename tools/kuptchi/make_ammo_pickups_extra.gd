extends SceneTree
## Ammo pickups for the three calibres the static (Quaternius) guns brought in, built from the Kuptchi pack's round
## meshes (Projectiles.fbx, same look as tools/kuptchi/make_ammo_pickups.gd) plus a few plain boxes:
##   ammo_357.scn  six .357 Magnum rounds standing in a speed loader (9mm round mesh, longer)
##   ammo_762.scn  ten steel-cased 7.62x39 rounds standing on a stripper clip (5.56 round mesh, fatter, lacquered)
##   ammo_308.scn  five .308 rounds lying in an open cardboard tray (5.56 round mesh, longer and fatter)
## Re-run only if the pack changes: godot --headless --path . --script res://tools/kuptchi/make_ammo_pickups_extra.gd

const K := "res://assets/kuptchi_weapons/"
const OUT := "res://assets/kuptchi_weapons/pickups/"


func _initialize() -> void:
	var proj := _meshes(K + "Projectiles/Projectiles.fbx")
	var brass := _mat(K + "Projectiles/Projectiles_Albedo.png", Color(1, 1, 1))
	var steel := _mat(K + "Projectiles/Projectiles_Albedo.png", Color(0.55, 0.6, 0.45))
	var dark := _flat(Color(0.12, 0.12, 0.13))
	var card := _flat(Color(0.62, 0.48, 0.3))
	var up := Basis(Vector3(0, 0, 1), PI * 0.5)   # round axis X -> +Y
	var lie := Basis(Vector3(0, 1, 0), PI * 0.5)  # round axis X -> Z
	# .357: speed loader body + six rounds in a ring
	var p357: Array = [[_box(Vector3(0.034, 0.012, 0.034)), dark, Transform3D(Basis(), Vector3(0, 0.006, 0))]]
	for i in 6:
		var a := TAU * i / 6.0
		var at := Vector3(cos(a) * 0.012, 0.004, sin(a) * 0.012)
		p357.append([proj["9mm_Bullet_Mesh"], brass, Transform3D(up * Basis().scaled(Vector3(1.2, 1.08, 1.08)), at)])
	_save("ammo_357", p357)
	# 7.62x39: stripper clip + ten rounds standing in a row
	var p762: Array = [[_box(Vector3(0.006, 0.004, 0.11)), dark, Transform3D(Basis(), Vector3(0, 0.002, 0))]]
	for i in 10:
		p762.append([proj["5_56mm_Bullet_Mesh"], steel, Transform3D(up * Basis().scaled(Vector3(0.98, 1.3, 1.3)), Vector3(0, 0.002, -0.05 + i * 0.011))])
	_save("ammo_762", p762)
	# .308: open tray + five rounds lying side by side
	var p308: Array = [[_box(Vector3(0.09, 0.008, 0.075)), card, Transform3D(Basis(), Vector3(0.0, 0.004, 0.0))]]
	for i in 5:
		p308.append([proj["5_56mm_Bullet_Mesh"], brass, Transform3D(lie * Basis().scaled(Vector3(1.12, 1.4, 1.5)), Vector3(-0.032 + i * 0.016, 0.015, -0.036))])
	_save("ammo_308", p308)
	quit(0)


func _box(size: Vector3) -> Array:
	var b := BoxMesh.new()
	b.size = size
	return [b, Transform3D.IDENTITY]


func _meshes(path: String) -> Dictionary:
	var out := {}
	var n := (load(path) as PackedScene).instantiate()
	for c in n.find_children("*", "MeshInstance3D", true, false):
		var mi := c as MeshInstance3D
		out[str(mi.name)] = [mi.mesh, mi.transform]
	n.free()
	return out


func _mat(tex: String, tint: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_texture = load(tex) as Texture2D
	m.albedo_color = tint
	m.roughness = 0.55
	m.metallic = 0.0
	return m


func _flat(c: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = 0.8
	return m


func _save(name: String, parts: Array) -> void:
	var root := Node3D.new()
	root.name = name
	var i := 0
	for p in parts:
		var src: Array = p[0]
		var mi := MeshInstance3D.new()
		mi.name = "Part%d" % i
		var mesh := (src[0] as Mesh).duplicate(true) as Mesh
		mesh.resource_path = ""
		mesh.resource_name = ""
		mi.mesh = mesh
		mi.material_override = p[1]
		mi.transform = (p[2] as Transform3D) * (src[1] as Transform3D)
		root.add_child(mi)
		mi.owner = root
		i += 1
	var ps := PackedScene.new()
	ps.pack(root)
	var err := ResourceSaver.save(ps, OUT + name + ".scn")
	print("saved ", OUT + name + ".scn", " err=", err)
	root.free()

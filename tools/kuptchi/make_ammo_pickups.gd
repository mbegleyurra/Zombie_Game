extends SceneTree
## Builds the ammo pickup models from the Kuptchi Retro pack's own extra meshes (CC0, assets/kuptchi_weapons/):
##   ammo_9mm_pistol.scn  M1911 magazine (full) standing up, with two loose 9mm rounds
##   ammo_9mm_smg.scn     Micro Uzi magazine (rounds showing) standing up, with two loose 9mm rounds
##   ammo_556.scn         M4 magazine (rounds showing) standing up, with two loose 5.56 rounds
##   ammo_12ga.scn        six 12 gauge buckshot shells standing in a cluster
## Meshes are copied into the scenes (binary .scn) with a plain StandardMaterial3D on the pack's albedo atlas, so the
## pickups don't depend on the FBX import layout. Re-run only if the pack changes:
##   godot --headless --path . --script res://tools/kuptchi/make_ammo_pickups.gd

const K := "res://assets/kuptchi_weapons/"
const OUT := "res://assets/kuptchi_weapons/pickups/"


func _initialize() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	var proj := _meshes(K + "Projectiles/Projectiles.fbx")
	var proj_mat := _mat(K + "Projectiles/Projectiles_Albedo.png")
	# rounds: the pack models them along +X; stand up = X -> +Y; lying = along Z
	var up := Basis(Vector3(0, 0, 1), PI * 0.5)
	var lie := Basis(Vector3(0, 1, 0), PI * 0.5)
	# magazines: long axis is Z (pistol/SMG: +Z, rifle: -Z); stand up = Z -> +Y
	var mag_up := Basis(Vector3(1, 0, 0), -PI * 0.5)
	var mag_up_neg := Basis(Vector3(1, 0, 0), PI * 0.5)
	var pistol := _meshes(K + "Guns/Pistol_01/Pistol_01_AdditionalMeshes.fbx")
	var smg := _meshes(K + "Guns/SMG_01/SMG_01_AdditionalMeshes.fbx")
	var rifle := _meshes(K + "Guns/Rifle_01/Rifle_01_AdditionalMeshes.fbx")
	_save("ammo_9mm_pistol", [
		[pistol["Pistol_01_Magazine_Full_Mesh"], _mat(K + "Guns/Pistol_01/Pistol_01_Albedo.png"), Transform3D(mag_up, Vector3.ZERO)],
		[proj["9mm_Bullet_Mesh"], proj_mat, Transform3D(lie, Vector3(0.05, 0.006, 0.0))],
		[proj["9mm_Bullet_Mesh"], proj_mat, Transform3D(Basis(Vector3.UP, 0.7) * lie, Vector3(0.065, 0.006, 0.03))],
	])
	_save("ammo_9mm_smg", [
		[smg["SMG_01_Magazine2+Bullets_Mesh"], _mat(K + "Guns/SMG_01/SMG_01_Albedo.png"), Transform3D(mag_up, Vector3.ZERO)],
		[proj["9mm_Bullet_Mesh"], proj_mat, Transform3D(lie, Vector3(0.04, 0.006, 0.0))],
		[proj["9mm_Bullet_Mesh"], proj_mat, Transform3D(Basis(Vector3.UP, -0.6) * lie, Vector3(0.05, 0.006, -0.03))],
	])
	_save("ammo_556", [
		[rifle["Rifle_01_Magazine_2+Bullets"], _mat(K + "Guns/Rifle_01/Rifle_01_Albedo.png"), Transform3D(mag_up_neg, Vector3.ZERO)],
		[proj["5_56mm_Bullet_Mesh"], proj_mat, Transform3D(lie, Vector3(0.07, 0.005, -0.06))],
		[proj["5_56mm_Bullet_Mesh"], proj_mat, Transform3D(Basis(Vector3.UP, 0.5) * lie, Vector3(0.085, 0.005, -0.02))],
	])
	var shells: Array = []
	var spots := [Vector2(0, 0), Vector2(0.018, 0), Vector2(0.036, 0), Vector2(0.009, 0.016), Vector2(0.027, 0.016), Vector2(0.018, -0.016)]
	for sp in spots:
		shells.append([proj["BuckShot_Shell_Mesh"], proj_mat, Transform3D(up, Vector3(sp.x, 0.0, sp.y))])
	_save("ammo_12ga", shells)
	quit(0)


func _meshes(path: String) -> Dictionary:
	var out := {}
	var n := (load(path) as PackedScene).instantiate()
	for c in n.find_children("*", "MeshInstance3D", true, false):
		var mi := c as MeshInstance3D
		out[str(mi.name)] = [mi.mesh, mi.transform]
	n.free()
	return out


func _mat(tex: String) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_texture = load(tex) as Texture2D
	m.roughness = 0.55
	m.metallic = 0.0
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

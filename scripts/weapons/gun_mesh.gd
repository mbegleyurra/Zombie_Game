class_name GunMesh
extends RefCounted
## Gun models: the four guns of the Kuptchi Retro Weapon Pack (assets/kuptchi_weapons, free for any use).
## No other gun models exist in the game; WeaponData.model is one of the MODELS keys below.
##
## build(model) returns a Node3D "Gun_<model>" in the game's gun convention: barrel down -Z, +Y up, +X the gun's
## right side, the right-hand grip near gun-local (0, -0.03, -0.03) (PlayerModel closes the third-person fist there).
## Its child "Model" is the pack FBX (skinned: Main + moving parts as bones). The pack files point down +X with the
## Main bone at the bottom of the grip; "Model" is turned MODEL_YAW about Y and offset so the grip lands on the
## convention point. The first-person viewmodel (viewmodel.gd) re-parents "Model" onto the arms' hand_item_r bone
## with an identity transform, which is how the pack rigs the gun to the hands.
## Under "Model": a Marker3D "Muzzle" at the bore exit (silencer tip on the SMG; its -Z points down the bore), the magazine mesh on the
## Magazine bone (AdditionalMeshes FBX) and, on the shotgun, a buckshot shell on the BulletInChamber bone (the
## shell the hand pushes into the tube during ReloadStep).
## Meta on the root: "kuptchi" (pack gun name), "extent" {lo, hi} (root-space bounds), "sight_front"
## (Model-space tip of the front sight), "sight_rear" (Model-space rear sight point: aperture centre / blade tops),
## "sight_dir" (Model-space direction of the sight line rear -> front, toward the muzzle), "sight_kind" and
## "sight" {front, rear, kind} (the same two points in root space).
## Textures are the pack's low-res albedos drawn with NEAREST filtering (the intended PSX look).

const DIR := "res://assets/kuptchi_weapons/"
const MODEL_YAW := PI * 0.5  ## turns the pack's +X muzzle direction onto -Z
const GRIP_Z := -0.03        ## gun-local z of the right-hand grip (PlayerModel holds the gun there)
const GRIP_Y := -0.03        ## gun-local y of the right-hand grip

## model key -> pack gun folder, magazine mesh (AdditionalMeshes, "" = none), meshes whose front is the muzzle,
## the mesh that carries the front sight and the share of its length where the front-sight search starts,
## and the hand grip in pack space (forward, up) from the Main bone (bottom rear of the grip).
## Sight line = the line the eye looks along when aiming: from the REAR sight point over the front sight tip.
## "rear" says what the rear sight is (read from the model geometry, see _rear_sight):
##   "aperture": a ring (M4 flip-up, Uzi): the rear point is the centre of the hole, seen down the bore;
##   "notch"   : a notch between two blades (M1911): the rear point is the top of the blades at the centre line (the
##               front post top sits flush with the blade tops, centred in the notch);
##   "bead"    : no rear sight (870 bead): from the bead over the highest point of the receiver behind it plus
##               "rear_lift" (the eye looks along the receiver top at the bead).
## The pack's rear sights are NOT at the front-tip height (the M4's aperture centre is 7.7 mm above the front post
## tip): a sight line drawn parallel to the bore through the front tip runs through the solid rear sight base.
const MODELS := {
	"pistol": {"gun": "Pistol_01", "mag": "Pistol_01_Magazine_Full_Mesh", "muzzle": ["Slide_Mesh", "Main_Mesh"],
		"sight": "Slide_Mesh", "sight_from": 0.8, "grip": Vector2(0.02, 0.055), "rear": "notch"},
	"smg": {"gun": "SMG_01", "mag": "SMG_01_Magazine2+Bullets_Mesh", "muzzle": ["Silencer_Mesh"],
		"sight": "Main_Mesh", "sight_from": 0.64, "grip": Vector2(0.0, 0.1), "rear": "aperture"},
	"rifle": {"gun": "Rifle_01", "mag": "Rifle_01_Magazine_2+Bullets", "muzzle": ["Main_Mesh"],
		"sight": "Sights_Mesh", "sight_from": 0.6, "grip": Vector2(0.03, 0.07), "rear": "aperture"},
	"shotgun": {"gun": "Shotgun_01", "mag": "", "muzzle": ["Main_Mesh"],
		"sight": "Main_Mesh", "sight_from": 0.93, "grip": Vector2(0.0, 0.03), "shell": "BuckShot_Shell_Mesh",
		"rear": "bead", "rear_lift": 0.015},
}
const PROJECTILES := DIR + "Projectiles/"

static var _mat_cache: Dictionary = {}
static var _info_cache: Dictionary = {}


static func models() -> Array:
	return MODELS.keys()


static func has_model(model: String) -> bool:
	return MODELS.has(model)


## Folder of a pack gun ("res://assets/kuptchi_weapons/Guns/Pistol_01/").
static func gun_dir(model: String) -> String:
	return DIR + "Guns/%s/" % str(MODELS[model]["gun"])


static func fbx_path(model: String) -> String:
	var g := str(MODELS[model]["gun"])
	return gun_dir(model) + g + ".fbx"


static func build(model: String) -> Node3D:
	if not MODELS.has(model):
		push_warning("GunMesh: unknown model '%s', using the pistol" % model)
		model = "pistol"
	var spec: Dictionary = MODELS[model]
	var root := Node3D.new()
	root.name = "Gun_" + model
	var ps := load(fbx_path(model)) as PackedScene
	if ps == null:
		push_error("GunMesh: cannot load " + fbx_path(model))
		var m := Marker3D.new()
		m.name = "Muzzle"
		root.add_child(m)
		return root
	var inst := ps.instantiate() as Node3D
	inst.name = "Model"
	root.add_child(inst)
	var gun_mat := material(gun_dir(model) + str(spec["gun"]) + "_Albedo.png")
	_apply_material(inst, gun_mat)
	var skel := inst.find_child("Skeleton3D", true, false) as Skeleton3D
	if str(spec["mag"]) != "" and skel != null:
		_attach_mesh(inst, skel, "Magazine", gun_dir(model) + str(spec["gun"]) + "_AdditionalMeshes.fbx", str(spec["mag"]), gun_mat)
	if spec.has("shell") and skel != null:
		var shell := _attach_mesh(inst, skel, "BulletInChamber", PROJECTILES + "Projectiles.fbx", str(spec["shell"]), null)
		if shell != null:
			# the shell is modelled lying along +X at the pack origin: put its base on the bone (shell axis = bone Y)
			shell.transform = Transform3D(Basis(Vector3.FORWARD, -PI * 0.5), Vector3.ZERO)
	_no_shadow(inst)
	var info := _info(model, inst)
	var muzzle := Marker3D.new()
	muzzle.name = "Muzzle"
	muzzle.position = info["muzzle"]
	# -Z along the bore (pack +X), like every other node in the game: the muzzle flash rig (ShotFx.build_flash_rig)
	# jets its flames down the marker's -Z, which without this pointed out of the gun's left side
	muzzle.basis = Basis(Vector3.UP, -MODEL_YAW)
	inst.add_child(muzzle)
	var grip: Vector2 = spec["grip"]
	var basis := Basis(Vector3.UP, MODEL_YAW)
	inst.transform = Transform3D(basis, Vector3(0.0, GRIP_Y, GRIP_Z) - basis * Vector3(grip.x, grip.y, 0.0))
	root.set_meta("kuptchi", str(spec["gun"]))
	root.set_meta("sight_front", info["sight_front"])
	root.set_meta("sight_rear", info["sight_rear"])
	root.set_meta("sight_dir", info["sight_dir"])
	root.set_meta("sight_kind", info["sight_kind"])
	root.set_meta("sight_bones", info["sight_bones"])
	# the same sight line in gun-root space (tests / WeaponController.front_sight_global)
	root.set_meta("sight", {"front": inst.transform * (info["sight_front"] as Vector3),
		"rear": inst.transform * (info["sight_rear"] as Vector3), "kind": info["sight_kind"]})
	var lo: Vector3 = info["lo"]
	var hi: Vector3 = info["hi"]
	var a := AABB(inst.transform * lo, Vector3.ZERO).expand(inst.transform * hi)
	root.set_meta("extent", {"lo": a.position, "hi": a.end})
	return root


## The Marker3D at the bore exit (under "Model", so it follows the gun when the viewmodel re-parents it).
static func muzzle_of(gun: Node3D) -> Node3D:
	if gun == null:
		return null
	var m := gun.get_node_or_null("Model/Muzzle") as Node3D
	if m != null:
		return m
	return gun.get_node_or_null("Muzzle") as Node3D


## True when `gun` (from build) is a Kuptchi pack model.
static func is_kuptchi(gun: Node3D) -> bool:
	return gun != null and gun.has_meta("kuptchi")


## A lying-down copy for a dropped pickup: length along X, resting on y = 0, centred on x/z.
## meta "size" = bounding size.
static func world_pickup(model: String) -> Node3D:
	var g := build(model)
	if not is_kuptchi(g):
		g.free()
		return null
	var ext: Dictionary = g.get_meta("extent")
	var lo: Vector3 = ext["lo"]
	var hi: Vector3 = ext["hi"]
	var zc := (lo.z + hi.z) * 0.5
	var xc := (lo.x + hi.x) * 0.5
	var basis := Basis(Vector3.UP, PI * 0.5)
	g.rotation.y = PI * 0.5
	g.position = -(basis * Vector3(xc, lo.y, zc))
	var wrap := Node3D.new()
	wrap.name = "Pickup_" + model
	wrap.add_child(g)
	wrap.set_meta("size", Vector3(hi.z - lo.z, hi.y - lo.y, hi.x - lo.x))
	return wrap


## Pack-look material for an albedo texture: nearest filtering, roughness 1, no specular (Readme.pdf).
static func material(tex_path: String) -> StandardMaterial3D:
	if _mat_cache.has(tex_path):
		return _mat_cache[tex_path]
	var m := StandardMaterial3D.new()
	m.albedo_texture = load(tex_path) as Texture2D
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	m.roughness = 1.0
	m.metallic_specular = 0.0
	_mat_cache[tex_path] = m
	return m


static func _apply_material(n: Node, m: Material) -> void:
	if n is MeshInstance3D:
		var mi := n as MeshInstance3D
		if mi.mesh != null:
			for s in mi.mesh.get_surface_count():
				# second slot on magazines / shells = the shared Projectiles texture (Readme.pdf)
				var sm := mi.mesh.surface_get_material(s)
				var proj := s > 0 or (sm != null and sm.resource_name.begins_with("Projectiles"))
				mi.set_surface_override_material(s, material(PROJECTILES + "Projectiles_Albedo.png") if proj or m == null else m)
	for c in n.get_children():
		_apply_material(c, m)


static func _no_shadow(n: Node) -> void:
	if n is GeometryInstance3D:
		(n as GeometryInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for c in n.get_children():
		_no_shadow(c)


## Copies mesh `mesh_name` out of `file` onto `bone` so it sits where the pack places it at rest and follows the bone.
static func _attach_mesh(inst: Node3D, skel: Skeleton3D, bone: String, file: String, mesh_name: String, mat: Material) -> MeshInstance3D:
	var bi := skel.find_bone(bone)
	var ps := load(file) as PackedScene
	if bi < 0 or ps == null:
		return null
	var src := ps.instantiate()
	var mi := src.get_node_or_null(NodePath(mesh_name)) as MeshInstance3D
	if mi == null:
		src.free()
		return null
	var xf := mi.transform
	src.remove_child(mi)
	src.free()
	mi.owner = null
	var att := BoneAttachment3D.new()
	att.name = bone + "Attach"
	att.bone_name = bone
	skel.add_child(att)
	att.add_child(mi)
	mi.name = mesh_name.replace("+", "_")
	# the pack authors these meshes with their origin at the bone's pivot (magazine top / base), axes in pack root
	# space: keep the root-space orientation at the bone's rest, origin on the bone
	var bone_rest := _rel_xf(inst, skel) * skel.get_bone_global_rest(bi)
	mi.transform = Transform3D(bone_rest.basis.inverse(), Vector3.ZERO) * xf
	_apply_material(mi, mat)
	return mi


static func _rel_xf(top: Node3D, n: Node3D) -> Transform3D:
	var xf := Transform3D.IDENTITY
	var cur: Node = n
	while cur != null and cur != top:
		if cur is Node3D:
			xf = (cur as Node3D).transform * xf
		cur = cur.get_parent()
	return xf


## Geometry facts of a model in pack root space (+X muzzle, +Y up, +Z right), cached per model:
## muzzle (bore exit), sight_front (front sight tip on the centre line), lo/hi (bounds incl. magazine).
static func _info(model: String, inst: Node3D) -> Dictionary:
	if _info_cache.has(model):
		return _info_cache[model]
	var spec: Dictionary = MODELS[model]
	var per_mesh := {}
	var all := PackedVector3Array()
	_collect(inst, inst, per_mesh, all)
	var lo := Vector3(INF, INF, INF)
	var hi := -lo
	for v in all:
		lo = lo.min(v)
		hi = hi.max(v)
	# muzzle: centre of the front face of the muzzle meshes
	var mv := PackedVector3Array()
	for nm in spec["muzzle"]:
		mv.append_array(per_mesh.get(nm, PackedVector3Array()))
	if mv.is_empty():
		mv = all
	var fx := -INF
	for v in mv:
		fx = maxf(fx, v.x)
	var flo := Vector2(INF, INF)
	var fhi := -flo
	for v in mv:
		if v.x > fx - 0.004:
			flo = flo.min(Vector2(v.y, v.z))
			fhi = fhi.max(Vector2(v.y, v.z))
	var muzzle := Vector3(fx, (flo.x + fhi.x) * 0.5, (flo.y + fhi.y) * 0.5)
	# front sight: highest centre-line vertex in the front part of the sight mesh
	var sv: PackedVector3Array = per_mesh.get(str(spec["sight"]), all)
	var sx0 := INF
	var sx1 := -INF
	for v in sv:
		sx0 = minf(sx0, v.x)
		sx1 = maxf(sx1, v.x)
	var from := lerpf(sx0, sx1, float(spec["sight_from"]))
	var best := Vector3(sx1, -INF, 0.0)
	for v in sv:
		if v.x >= from and absf(v.z) < 0.004 and v.y > best.y:
			best = Vector3(v.x, v.y, 0.0)
	if best.y == -INF:
		best = Vector3(muzzle.x, hi.y, 0.0)
	var rs := _rear_sight(spec, inst, sv, best)
	var rear: Vector3 = rs["point"]
	var dir := (best - rear).normalized() if best.x - rear.x > 0.05 else Vector3.RIGHT
	# the bones that carry the two sight points: gun clips move them (the 870's Fire clip leaves the Main bone a few
	# mm off its rest pose, the M1911 slide locks back), and the viewmodel follows them live
	var bones := [_point_bone(inst, str(spec["sight"]), best), _point_bone(inst, str(spec["sight"]), rear)]
	var info := {"muzzle": muzzle, "sight_front": best, "sight_rear": rear, "sight_kind": rs["kind"], "sight_dir": dir,
		"sight_bones": bones, "lo": lo, "hi": hi}
	_info_cache[model] = info
	return info


## The rear sight point (pack space) the eye looks through, from the model geometry. The rear sight is the
## highest centre-line part of the sight mesh well behind the front tip. Looking down the bore (+X), the slab of
## triangles around it is scanned along the centre line (z = 0) from the top: an aperture is the first gap between
## two filled runs (ring top, hole, ring bottom); a notch sight uses the top of the blades. Falls back to a line
## parallel to the bore through the front tip when nothing is found.
static func _rear_sight(spec: Dictionary, inst: Node3D, sv: PackedVector3Array, front: Vector3) -> Dictionary:
	var kind := str(spec.get("rear", "notch"))
	var fallback := {"point": front - Vector3(0.2, 0.0, 0.0), "kind": "parallel"}
	if kind == "bead":
		var rear := Vector3(-INF, -INF, 0.0)
		for v in sv:
			if v.x < front.x - 0.1 and absf(v.z) < 0.004 and v.y > rear.y:
				rear = Vector3(v.x, v.y, 0.0)
		if rear.y == -INF:
			return fallback
		rear.y += float(spec.get("rear_lift", 0.0))
		return {"point": rear, "kind": "bead"}
	# the rear sight's top on the centre line
	var top := Vector3(0.0, -INF, 0.0)
	for v in sv:
		if v.x < front.x - 0.08 and absf(v.z) < 0.006 and v.y > top.y:
			top = v
	if top.y == -INF:
		return fallback
	var x0 := top.x - 0.015
	var x1 := top.x + 0.015
	var tris := _tris_yz(inst, str(spec["sight"]), x0, x1)
	var blade := -INF
	for i in range(0, tris.size(), 3):
		for k in 3:
			if absf(tris[i + k].y) < 0.03:
				blade = maxf(blade, tris[i + k].x)
	if kind == "aperture":
		# centre column from above the ring down to below the front tip: filled, open (the hole), filled
		const STEP := 0.0002
		var y := blade + 0.001
		var runs: Array = []   # [filled?, y_start]
		while y > front.y - 0.02:
			var hit := _covered(tris, Vector2(y, 0.0003))   # just off the centre plane: edge-on faces there are slivers
			if runs.is_empty() or bool(runs[-1][0]) != hit:
				runs.append([hit, y])
			y -= STEP
		for r in range(1, runs.size() - 1):
			if not bool(runs[r][0]) and bool(runs[r - 1][0]) and bool(runs[r + 1][0]):
				var hole_top: float = float(runs[r][1])
				var hole_bot: float = float(runs[r + 1][1]) + STEP
				return {"point": Vector3(top.x, (hole_top + hole_bot) * 0.5, 0.0), "kind": "aperture"}
	if blade == -INF:
		return fallback
	return {"point": Vector3(top.x, blade, 0.0), "kind": "notch"}


## Name of the skeleton bone that mostly drives the vertex of skinned mesh `mesh_name` nearest to pack-space point
## `p` ("" when the mesh is not skinned).
static func _point_bone(inst: Node3D, mesh_name: String, p: Vector3) -> String:
	for n in inst.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi.mesh == null or mi.skin == null or str(mi.name) != mesh_name:
			continue
		var xf := _rel_xf(inst, mi)
		var arr := mi.mesh.surface_get_arrays(0)
		var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		if arr[Mesh.ARRAY_BONES] == null or arr[Mesh.ARRAY_WEIGHTS] == null or vs.is_empty():
			return ""
		var bones: PackedInt32Array = arr[Mesh.ARRAY_BONES]
		var wts: PackedFloat32Array = arr[Mesh.ARRAY_WEIGHTS]
		var nb := bones.size() / vs.size()
		var best := 0
		var bd := INF
		for i in vs.size():
			var d := (xf * vs[i]).distance_squared_to(p)
			if d < bd:
				bd = d
				best = i
		var bi := bones[best * nb]
		var bw := -1.0
		for k in nb:
			if wts[best * nb + k] > bw:
				bw = wts[best * nb + k]
				bi = bones[best * nb + k]
		var bname := str(mi.skin.get_bind_name(bi))
		if bname == "":
			var sk := inst.find_child("Skeleton3D", true, false) as Skeleton3D
			var bb := mi.skin.get_bind_bone(bi)
			bname = sk.get_bone_name(bb) if sk != null and bb >= 0 and bb < sk.get_bone_count() else ""
		return bname
	return ""


## Triangles of mesh `mesh_name` (pack space) touching x0..x1, flattened to (y, z): the view down the bore.
static func _tris_yz(inst: Node3D, mesh_name: String, x0: float, x1: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	for mi in inst.find_children("*", "MeshInstance3D", true, false):
		var m := (mi as MeshInstance3D).mesh
		if m == null or str(mi.name) != mesh_name:
			continue
		var xf := _rel_xf(inst, mi as Node3D)
		for s in m.get_surface_count():
			var arr := m.surface_get_arrays(s)
			var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var idx := PackedInt32Array()
			if arr[Mesh.ARRAY_INDEX] != null:
				idx = arr[Mesh.ARRAY_INDEX]
			var n := idx.size() if idx.size() > 0 else vs.size()
			for i in range(0, n - 2, 3):
				var a := xf * vs[idx[i] if idx.size() > 0 else i]
				var b := xf * vs[idx[i + 1] if idx.size() > 0 else i + 1]
				var c := xf * vs[idx[i + 2] if idx.size() > 0 else i + 2]
				if maxf(a.x, maxf(b.x, c.x)) < x0 or minf(a.x, minf(b.x, c.x)) > x1:
					continue
				if absf((b.y - a.y) * (c.z - a.z) - (b.z - a.z) * (c.y - a.y)) < 1e-9:
					continue   # edge-on to the bore: covers nothing seen from behind
				out.append(Vector2(a.y, a.z))
				out.append(Vector2(b.y, b.z))
				out.append(Vector2(c.y, c.z))
	return out


static func _covered(tris: PackedVector2Array, q: Vector2) -> bool:
	for i in range(0, tris.size(), 3):
		if Geometry2D.point_is_inside_triangle(q, tris[i], tris[i + 1], tris[i + 2]):
			return true
	return false


static func _collect(top: Node3D, n: Node, per_mesh: Dictionary, all: PackedVector3Array) -> void:
	if n is MeshInstance3D and (n as MeshInstance3D).mesh != null:
		var mi := n as MeshInstance3D
		var xf := _rel_xf(top, mi)
		var att := mi.get_parent() as BoneAttachment3D
		if att != null:
			# attached parts: place them at their bone's rest
			var sk := att.get_parent() as Skeleton3D
			xf = _rel_xf(top, sk) * sk.get_bone_global_rest(sk.find_bone(att.bone_name)) * mi.transform
		var pts := PackedVector3Array()
		for s in mi.mesh.get_surface_count():
			var arr := mi.mesh.surface_get_arrays(s)
			for v in (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array):
				pts.append(xf * v)
		per_mesh[str(mi.name)] = pts
		all.append_array(pts)
	for c in n.get_children():
		_collect(top, c, per_mesh, all)


## Returns a copy of `src` with one flat normal per triangle (faceted low-poly
## shading). Works for any single-surface triangle mesh (sphere, capsule, cylinder).
static func faceted(src: Mesh) -> ArrayMesh:
	var arrays := src.surface_get_arrays(0)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var idx: PackedInt32Array = PackedInt32Array()
	if arrays[Mesh.ARRAY_INDEX] != null:
		idx = arrays[Mesh.ARRAY_INDEX]
	var src_n: PackedVector3Array = PackedVector3Array()
	if arrays[Mesh.ARRAY_NORMAL] != null:
		src_n = arrays[Mesh.ARRAY_NORMAL]
	var count := idx.size() if idx.size() > 0 else verts.size()
	var out_v := PackedVector3Array()
	var out_n := PackedVector3Array()
	for i in range(0, count - 2, 3):
		var ia := idx[i] if idx.size() > 0 else i
		var ib := idx[i + 1] if idx.size() > 0 else i + 1
		var ic := idx[i + 2] if idx.size() > 0 else i + 2
		var a := verts[ia]
		var b := verts[ib]
		var c := verts[ic]
		var n := (c - a).cross(b - a)
		if n.length_squared() < 1e-12:
			continue
		n = n.normalized()
		if src_n.size() > ic and n.dot(src_n[ia] + src_n[ib] + src_n[ic]) < 0.0:
			n = -n   # keep the original outward orientation
		out_v.append_array(PackedVector3Array([a, b, c]))
		out_n.append_array(PackedVector3Array([n, n, n]))
	var out_arrays := []
	out_arrays.resize(Mesh.ARRAY_MAX)
	out_arrays[Mesh.ARRAY_VERTEX] = out_v
	out_arrays[Mesh.ARRAY_NORMAL] = out_n
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, out_arrays)
	return m

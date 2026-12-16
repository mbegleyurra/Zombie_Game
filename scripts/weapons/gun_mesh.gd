class_name GunMesh
extends RefCounted
## Gun models: the four rigged guns of the Kuptchi Retro Weapon Pack (assets/kuptchi_weapons, free for any use; MODELS)
## and six static guns of Quaternius' Ultimate Gun Pack (assets/quaternius_guns, CC0; QMODELS). WeaponData.model is a
## key of either table; style(model) names the Kuptchi arms animation set a gun is held with.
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

## Static (unrigged) guns from Quaternius' Ultimate Gun Pack (CC0, assets/quaternius_guns/LICENSE.txt). They ride the
## same first-person arms as the pack gun of their "style" (its arms clips; no gun clips: nothing on them moves).
## Every number below is in the FBX's own units ("Q units", muzzle +X, up +Y, centre line z = 0), read off side renders:
##   file   : FBX name;  length: real overall length in metres (sets the scale);
##   web    : top of the back of the grip, where the web of the hand sits;  bore_y: height of the bore axis;
##   front / rear: the sight line (front sight tip, rear sight point the eye looks over / through);
##   rear_kind: "notch" (blade / leaf tops), "aperture" (ring centre), "bead" (shotgun rib), "scope" (optic axis:
##              rear = eyepiece centre, front = objective centre; the viewmodel shows a scope picture at full ADS);
##   rear_post: true = the model has no rear sight there, so a small one is added at the rear point (a notch block
##              whose blade tops are the point, or an aperture ring around it);
##   nudge  : extra offset in pack metres after the anchor fit (forward, up), tuned on first-person renders.
##   cylinder: (revolver) that surface's triangles behind min_x become their own node pair Model/Crane/Cylinder
##             (Crane pivots about the bore-parallel crane axis to swing the cylinder out to the left, Cylinder turns
##             about its own axis) holding Rounds/Chamber<i>: cartridges with Live / Spent looks, see set_chamber().
## Placement: the model is scaled to `length`, its web lands on the style gun's web (STYLE_ANCHOR) along the bore and
## its bore on the style gun's bore height, so the arms clips grip it where they grip the pack gun.
const QDIR := "res://assets/quaternius_guns/"
const QMODELS := {
	"glock": {"file": "Pistol_5", "style": "pistol", "length": 0.186, "web": Vector2(-0.22, 0.31), "bore_y": 0.546,
		"front": Vector2(1.25, 0.72), "rear": Vector2(-0.13, 0.706), "rear_kind": "notch", "nudge": Vector2(0.0, 0.0)},
	"revolver": {"file": "Revolver_2", "style": "pistol", "length": 0.243, "web": Vector2(0.12, 0.35), "bore_y": 0.48,
		"front": Vector2(1.70, 0.668), "rear": Vector2(0.46, 0.64), "rear_kind": "notch", "nudge": Vector2(0.0, 0.0),
		# the cylinder (LightMetal part behind x 0.39): split out to turn per shot and swing out on its crane; six chamber
		# holes on a 0.088 pitch circle at 30 + 60k degrees (0 = straight up), turned -30 so one lines up with the bore
		"cylinder": {"surface": 1, "min_x": 0.39, "rear_x": 0.403, "front_x": 0.744, "axis": Vector2(0.399, 0.0),
			"radius": 0.153, "pitch": 0.088, "chambers": 6, "hole": 0.024, "crane": Vector2(0.262, -0.075),
			"caliber": "357"}},
	"apc9": {"file": "SubmachineGun_2", "style": "rifle", "length": 0.645, "web": Vector2(-0.095, 0.266), "bore_y": 0.565,
		"front": Vector2(1.76, 0.945), "rear": Vector2(-0.12, 0.945), "rear_kind": "aperture", "rear_post": true,
		"nudge": Vector2(0.0, 0.0)},
	"akm": {"file": "AssaultRifle_2", "style": "rifle", "length": 0.88, "web": Vector2(-0.079, 0.283), "bore_y": 0.578,
		"front": Vector2(3.70, 0.85), "rear": Vector2(1.80, 0.875), "rear_kind": "notch", "rear_post": true,
		"nudge": Vector2(0.05, 0.0)},
	"rem700": {"file": "SniperRifle_6", "style": "rifle", "length": 1.1, "web": Vector2(-0.18, 0.10), "bore_y": 0.30,
		"front": Vector2(1.955, 0.569), "rear": Vector2(0.05, 0.569), "rear_kind": "scope", "nudge": Vector2(0.0, 0.0)},
	"sawedoff": {"file": "Shotgun_SawedOff", "style": "smg", "length": 0.52, "web": Vector2(0.05, 0.25), "bore_y": 0.40,
		"front": Vector2(3.24, 0.405), "rear": Vector2(0.95, 0.53), "rear_kind": "bead", "nudge": Vector2(0.0, 0.0)},
}
## Pack-space anchors of the four Kuptchi guns (metres, Main-bone space: +X muzzle): web of the grip and bore height.
const STYLE_ANCHOR := {
	"pistol": {"web": Vector2(-0.005, 0.094), "bore_y": 0.114},
	"smg": {"web": Vector2(-0.03, 0.139), "bore_y": 0.162},
	"rifle": {"web": Vector2(0.024, 0.125), "bore_y": 0.152},
	"shotgun": {"web": Vector2(-0.035, 0.05), "bore_y": 0.093},
}

static var _mat_cache: Dictionary = {}
static var _info_cache: Dictionary = {}


static func models() -> Array:
	return MODELS.keys() + QMODELS.keys()


static func has_model(model: String) -> bool:
	return MODELS.has(model) or QMODELS.has(model)


## True for the static Quaternius guns (QMODELS).
static func is_static(model: String) -> bool:
	return QMODELS.has(model)


## The Kuptchi arms animation set a model is held with: "pistol", "smg", "rifle" or "shotgun".
static func style(model: String) -> String:
	if QMODELS.has(model):
		return str(QMODELS[model]["style"])
	return model if MODELS.has(model) else "pistol"


## Sight kind of a model: "aperture", "notch", "bead" or "scope".
static func sight_kind(model: String) -> String:
	if QMODELS.has(model):
		return str(QMODELS[model]["rear_kind"])
	return str(MODELS.get(model, {}).get("rear", "notch"))


## Folder of a pack gun ("res://assets/kuptchi_weapons/Guns/Pistol_01/").
static func gun_dir(model: String) -> String:
	return DIR + "Guns/%s/" % str(MODELS[model]["gun"])


static func fbx_path(model: String) -> String:
	var g := str(MODELS[model]["gun"])
	return gun_dir(model) + g + ".fbx"


static func build(model: String) -> Node3D:
	if QMODELS.has(model):
		return _build_static(model)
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
	if not g.has_meta("extent"):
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


# ------------------------------------------------------------------ static Quaternius guns (QMODELS)

const Q_LIFT := 1.7   ## brightness lift of the Quaternius flat colours
const Q_SELF_LIT := 0.45   ## emission share of the colour (the arms use 0.55)
static var _qinfo_cache: Dictionary = {}
static var _qmat_cache: Dictionary = {}


## Same contract as the pack guns: root "Gun_<model>" in the game convention, child "Model" in the style gun's pack
## space (the viewmodel mounts it on hand_item_r exactly like a pack gun), "Model/Muzzle", and the sight / extent metas.
static func _build_static(model: String) -> Node3D:
	var spec: Dictionary = QMODELS[model]
	var st := style(model)
	var root := Node3D.new()
	root.name = "Gun_" + model
	var mdl := Node3D.new()
	mdl.name = "Model"
	root.add_child(mdl)
	var path := QDIR + str(spec["file"]) + ".fbx"
	var ps := load(path) as PackedScene
	if ps == null:
		push_error("GunMesh: cannot load " + path)
		var m := Marker3D.new()
		m.name = "Muzzle"
		mdl.add_child(m)
		return root
	var inst := ps.instantiate() as Node3D
	inst.name = "Mesh"
	mdl.add_child(inst)
	var info := _qinfo(model, inst)
	var s: float = info["scale"]
	inst.transform = info["q2pack"]
	_q_materials(inst, str(spec["rear_kind"]) == "scope")
	if spec.has("cylinder"):
		_split_cylinder(mdl, inst, spec["cylinder"], info)
	if bool(spec.get("rear_post", false)):
		mdl.add_child(_rear_post(info["sight_rear"], str(spec["rear_kind"]) == "aperture"))
	_no_shadow(mdl)
	var muzzle := Marker3D.new()
	muzzle.name = "Muzzle"
	muzzle.position = info["muzzle"]
	muzzle.basis = Basis(Vector3.UP, -MODEL_YAW)
	mdl.add_child(muzzle)
	var grip: Vector2 = MODELS[st]["grip"]
	var basis := Basis(Vector3.UP, MODEL_YAW)
	mdl.transform = Transform3D(basis, Vector3(0.0, GRIP_Y, GRIP_Z) - basis * Vector3(grip.x, grip.y, 0.0))
	root.set_meta("quaternius", str(spec["file"]))
	root.set_meta("style", st)
	root.set_meta("sight_front", info["sight_front"])
	root.set_meta("sight_rear", info["sight_rear"])
	root.set_meta("sight_dir", info["sight_dir"])
	root.set_meta("sight_kind", str(spec["rear_kind"]))
	root.set_meta("sight_bones", ["", ""])
	root.set_meta("sight", {"front": mdl.transform * (info["sight_front"] as Vector3),
		"rear": mdl.transform * (info["sight_rear"] as Vector3), "kind": str(spec["rear_kind"])})
	var lo: Vector3 = info["lo"]
	var hi: Vector3 = info["hi"]
	var a := AABB(mdl.transform * lo, Vector3.ZERO).expand(mdl.transform * hi)
	root.set_meta("extent", {"lo": a.position, "hi": a.end})
	return root


## Geometry of a static gun in pack space (cached): q2pack (Q units -> pack metres), scale, muzzle (front-face centre),
## sight points, bounds.
static func _qinfo(model: String, inst: Node3D) -> Dictionary:
	if _qinfo_cache.has(model):
		return _qinfo_cache[model]
	var spec: Dictionary = QMODELS[model]
	var anchor: Dictionary = STYLE_ANCHOR[style(model)]
	var vs := PackedVector3Array()
	for mi in inst.find_children("*", "MeshInstance3D", true, false):
		var m := (mi as MeshInstance3D).mesh
		if m == null:
			continue
		var xf := _rel_xf(inst, mi as Node3D)
		for si in m.get_surface_count():
			for v in (m.surface_get_arrays(si)[Mesh.ARRAY_VERTEX] as PackedVector3Array):
				vs.append(xf * v)
	var qlo := Vector3(INF, INF, INF)
	var qhi := -qlo
	for v in vs:
		qlo = qlo.min(v)
		qhi = qhi.max(v)
	var s: float = float(spec["length"]) / maxf(qhi.x - qlo.x, 0.001)
	var web: Vector2 = spec["web"]
	var aw: Vector2 = anchor["web"]
	var nudge: Vector2 = spec.get("nudge", Vector2.ZERO)
	var off := Vector3(aw.x - web.x * s + nudge.x, float(anchor["bore_y"]) - float(spec["bore_y"]) * s + nudge.y, 0.0)
	var q2pack := Transform3D(Basis.from_scale(Vector3.ONE * s), off)
	# muzzle: centre of the front face (vertices within 2 cm of the front)
	var tol := 0.02 / s
	var flo := Vector2(INF, INF)
	var fhi := -flo
	for v in vs:
		if v.x > qhi.x - tol:
			flo = flo.min(Vector2(v.y, v.z))
			fhi = fhi.max(Vector2(v.y, v.z))
	var muzzle := q2pack * Vector3(qhi.x, (flo.x + fhi.x) * 0.5, (flo.y + fhi.y) * 0.5)
	var f2: Vector2 = spec["front"]
	var r2: Vector2 = spec["rear"]
	var front := q2pack * Vector3(f2.x, f2.y, 0.0)
	var rear := q2pack * Vector3(r2.x, r2.y, 0.0)
	var info := {"scale": s, "q2pack": q2pack, "muzzle": muzzle, "sight_front": front, "sight_rear": rear,
		"sight_dir": (front - rear).normalized(), "lo": q2pack * qlo, "hi": q2pack * qhi}
	_qinfo_cache[model] = info
	return info


## The pack's flat colours (lifted) on a rough, matte material (close to the Kuptchi guns' PSX look). A scoped gun
## loses its lens glass (the ADS scope picture replaces looking through it) and its tube draws both faces.
static func _q_materials(inst: Node3D, scoped: bool) -> void:
	for mi in inst.find_children("*", "MeshInstance3D", true, false):
		var m := mi as MeshInstance3D
		if m.mesh == null:
			continue
		for si in m.mesh.get_surface_count():
			var src := m.mesh.surface_get_material(si)
			var nm := src.resource_name if src != null else ""
			var col := (src as BaseMaterial3D).albedo_color if src is BaseMaterial3D else Color(0.25, 0.25, 0.25)
			var key := "%s|%s|%s" % [nm, col.to_html(), scoped]
			if not _qmat_cache.has(key):
				var mat := StandardMaterial3D.new()
				mat.resource_name = nm
				# the pack's colours are dark next to the Kuptchi albedo textures: lift them to the same mid-tone range
				mat.albedo_color = Color(minf(col.r * Q_LIFT, 1.0), minf(col.g * Q_LIFT, 1.0), minf(col.b * Q_LIFT, 1.0))
				mat.roughness = 0.95 if nm.contains("Wood") else 0.8
				mat.metallic = 0.0
				mat.metallic_specular = 0.2
				# a faint self-lit share of the colour (like the arms, viewmodel.gd ARMS_SELF_LIT): in shade the flat
				# colours otherwise all sink to the same blue-grey and wood stops reading as wood
				mat.emission_enabled = true
				mat.emission = mat.albedo_color
				mat.emission_energy_multiplier = Q_SELF_LIT
				if nm == "Glass":
					mat.albedo_color = Color(0.05, 0.09, 0.16)
					mat.roughness = 0.1
					mat.metallic_specular = 0.8
				if scoped and nm == "Black":
					mat.cull_mode = BaseMaterial3D.CULL_DISABLED
				_qmat_cache[key] = mat
			m.set_surface_override_material(si, _qmat_cache[key])


## A small rear sight for models without one, at `pt` (pack space): a notch block (two blades with a notch, blade tops
## at the point) or an aperture (a square ring, hole centred on the point), on a base down into the receiver.
static func _rear_post(pt: Vector3, aperture: bool) -> Node3D:
	var n := Node3D.new()
	n.name = "RearSight"
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.12, 0.12, 0.13)
	mat.roughness = 0.7
	var boxes: Array = []   # [size, centre]
	if aperture:
		const HOLE := 0.0025  # half the hole
		const BAR := 0.0025   # ring bar width
		var o := HOLE + BAR * 0.5
		boxes.append([Vector3(0.004, BAR, 2.0 * (HOLE + BAR)), pt + Vector3(0, o, 0)])
		boxes.append([Vector3(0.004, BAR, 2.0 * (HOLE + BAR)), pt + Vector3(0, -o, 0)])
		boxes.append([Vector3(0.004, 2.0 * HOLE, BAR), pt + Vector3(0, 0, o)])
		boxes.append([Vector3(0.004, 2.0 * HOLE, BAR), pt + Vector3(0, 0, -o)])
		boxes.append([Vector3(0.01, 0.012, 0.012), pt + Vector3(0, -HOLE - BAR - 0.006, 0)])
	else:
		const H := 0.012     # blade height
		const W := 0.005     # blade width (across)
		const GAP := 0.0035  # half the notch width
		for side in [-1.0, 1.0]:
			boxes.append([Vector3(0.006, H, W), pt + Vector3(0.0, -H * 0.5, side * (GAP + W * 0.5))])
		boxes.append([Vector3(0.012, 0.006, 2.0 * (GAP + W)), pt + Vector3(0.0, -H - 0.003, 0.0)])
	for b in boxes:
		var bm := BoxMesh.new()
		bm.size = b[0]
		var mi := MeshInstance3D.new()
		mi.mesh = bm
		mi.material_override = mat
		mi.position = b[1]
		n.add_child(mi)
	return n


# ------------------------------------------------------------------ revolver cylinder

const CYL_PHASE := -PI / 6.0   ## Cylinder turn that brings chamber 0 (hole at +30 degrees) under the bore
const BRASS := Color(0.86, 0.64, 0.3)
const BRASS_SPENT := Color(0.55, 0.4, 0.2)
const PRIMER := Color(0.8, 0.8, 0.76)
const BULLET := Color(0.7, 0.42, 0.22)   ## jacketed bullet nose in the chamber mouth

static var _cart_mats: Dictionary = {}


static func _cart_mat(c: Color) -> StandardMaterial3D:
	var k := c.to_html()
	if not _cart_mats.has(k):
		var m := StandardMaterial3D.new()
		m.albedo_color = c
		m.roughness = 0.45
		m.metallic = 0.0
		m.emission_enabled = true
		m.emission = c
		m.emission_energy_multiplier = Q_SELF_LIT
		_cart_mats[k] = m
	return _cart_mats[k]


## Moves the cylinder's triangles out of the FBX mesh into Model/Crane/Cylinder/CylMesh and adds the cartridges.
## Cylinder space = Q units (the node carries the pack scale) with the origin on the cylinder axis at its rear face,
## +X towards the muzzle.
static func _split_cylinder(mdl: Node3D, inst: Node3D, cyl: Dictionary, info: Dictionary) -> void:
	var mi: MeshInstance3D = null
	for c in inst.find_children("*", "MeshInstance3D", true, false):
		mi = c as MeshInstance3D
		break
	if mi == null:
		return
	var s: float = info["scale"]
	var xf := _rel_xf(inst, mi)      # mesh -> Q
	var nb := xf.basis.inverse().transposed()
	var ax: Vector2 = cyl["axis"]
	var origin := Vector3(float(cyl["rear_x"]), ax.x, ax.y)
	var surf := int(cyl["surface"])
	var min_x := float(cyl["min_x"])
	var old := mi.mesh
	var out := ArrayMesh.new()
	var cyl_mesh := ArrayMesh.new()
	for si in old.get_surface_count():
		var arr := old.surface_get_arrays(si)
		var mat := mi.get_surface_override_material(si)
		if si != surf:
			out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
			out.surface_set_material(out.get_surface_count() - 1, mat)
			continue
		var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var nrm: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
		var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
		var keep := PackedInt32Array()
		var cv := PackedVector3Array()
		var cn := PackedVector3Array()
		for t in range(0, idx.size(), 3):
			var inside := true
			for k in 3:
				inside = inside and (xf * v[idx[t + k]]).x >= min_x
			if not inside:
				keep.append_array([idx[t], idx[t + 1], idx[t + 2]])
				continue
			for k in 3:
				cv.append(xf * v[idx[t + k]] - origin)
				cn.append((nb * nrm[idx[t + k]]).normalized() if nrm.size() > 0 else Vector3.UP)
		arr[Mesh.ARRAY_INDEX] = keep
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
		out.surface_set_material(out.get_surface_count() - 1, mat)
		var carr := []
		carr.resize(Mesh.ARRAY_MAX)
		carr[Mesh.ARRAY_VERTEX] = cv
		carr[Mesh.ARRAY_NORMAL] = cn
		cyl_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, carr)
		cyl_mesh.surface_set_material(0, mat)
	mi.mesh = out
	var q2pack: Transform3D = info["q2pack"]
	var cr: Vector2 = cyl["crane"]
	var crane := Node3D.new()
	crane.name = "Crane"
	crane.position = q2pack * Vector3(origin.x, cr.x, cr.y)
	mdl.add_child(crane)
	var cn3 := Node3D.new()
	cn3.name = "Cylinder"
	cn3.position = Vector3(0.0, (ax.x - cr.x) * s, (ax.y - cr.y) * s)
	cn3.scale = Vector3.ONE * s
	cn3.rotation.x = CYL_PHASE
	crane.add_child(cn3)
	var cm := MeshInstance3D.new()
	cm.name = "CylMesh"
	cm.mesh = cyl_mesh
	cm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	cn3.add_child(cm)
	var rounds := Node3D.new()
	rounds.name = "Rounds"
	cn3.add_child(rounds)
	var n := int(cyl["chambers"])
	var pitch := float(cyl["pitch"])
	var length := float(cyl["front_x"]) - float(cyl["rear_x"])
	for i in n:
		var a := deg_to_rad(30.0 + 60.0 * i)
		var ch := _cartridge(float(cyl["hole"]), length)
		ch.name = "Chamber%d" % i
		ch.position = Vector3(0.0, pitch * cos(a), pitch * sin(a))
		rounds.add_child(ch)
		set_chamber(ch, 1)
	mdl.set_meta("cylinder", {"chambers": n, "pitch": pitch, "length": length, "caliber": str(cyl["caliber"]),
		"scale": s})


## One cartridge in a chamber (Q units, +X to the muzzle, origin on the chamber axis at the cylinder's rear face):
## case body, rim + primer at the rear (behind the face, where the eye sees them past the frame), and the bullet nose
## (live) or the open case mouth (spent) at the front face.
static func _cartridge(hole: float, length: float) -> Node3D:
	var n := Node3D.new()
	var along := Basis(Vector3(0, 0, 1), -PI * 0.5)   # CylinderMesh's +Y onto +X
	var parts := [
		# name, radius, height, centre x
		["Case", hole * 0.92, length * 0.96, length * 0.48],
		["Rim", hole * 1.25, 0.012, -0.004],
		["Primer", hole * 0.42, 0.006, -0.012],
		["Dent", hole * 0.16, 0.004, -0.0155],
		["Nose", hole * 0.8, 0.01, length - 0.006],
		["Mouth", hole * 0.62, 0.012, length - 0.004],
	]
	for p in parts:
		var cm := CylinderMesh.new()
		cm.top_radius = float(p[1])
		cm.bottom_radius = float(p[1])
		cm.height = float(p[2])
		cm.radial_segments = 10
		cm.rings = 1
		var mi := MeshInstance3D.new()
		mi.name = str(p[0])
		mi.mesh = cm
		mi.basis = along
		mi.position = Vector3(float(p[3]), 0.0, 0.0)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		n.add_child(mi)
	return n


## Chamber look: 0 = empty (nothing), 1 = live round (bright brass, clean primer, bullet nose in the mouth),
## 2 = fired case (dull brass, struck primer, open mouth).
static func set_chamber(ch: Node3D, state: int) -> void:
	ch.visible = state != 0
	if state == 0:
		return
	var live := state == 1
	(ch.get_node("Case") as MeshInstance3D).material_override = _cart_mat(BRASS if live else BRASS_SPENT)
	(ch.get_node("Rim") as MeshInstance3D).material_override = _cart_mat(BRASS if live else BRASS_SPENT)
	(ch.get_node("Primer") as MeshInstance3D).material_override = _cart_mat(PRIMER if live else Color(0.55, 0.55, 0.52))
	(ch.get_node("Dent") as MeshInstance3D).material_override = _cart_mat(Color(0.12, 0.12, 0.12))
	(ch.get_node("Dent") as Node3D).visible = not live
	(ch.get_node("Nose") as MeshInstance3D).material_override = _cart_mat(BULLET)
	(ch.get_node("Nose") as Node3D).visible = live
	(ch.get_node("Mouth") as MeshInstance3D).material_override = _cart_mat(Color(0.05, 0.05, 0.05))
	(ch.get_node("Mouth") as Node3D).visible = not live


## The revolver's Cylinder node (null for every other gun).
static func cylinder_of(gun: Node3D) -> Node3D:
	return gun.get_node_or_null("Model/Crane/Cylinder") as Node3D if gun != null else null

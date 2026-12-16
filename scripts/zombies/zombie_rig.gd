extends RefCounted
## Rig wrapper for a humanoid skinned model: the Polyy.AI "3D Zombies Pack" zombies (CC0, assets/polyy_zombies,
## Mixamo skeleton, bones "mixamorig_X") that every Zombie uses, or the Kenney "Animated Characters Survivors" model
## (the original default). One skinned mesh on a skeleton with upper arm / forearm / hand, thigh / shin / foot, spine,
## neck and head bones; bones are looked up by their plain humanoid name (b("LeftArm")), Mixamo prefix stripped and
## Kenney-only names aliased (Chest = Spine1, LeftToes = LeftToeBase, ...). Used by Zombie for:
##   * procedural posing in a "character frame" (x = character's left, y = up, z = forward), independent
##     of the FBX's Z-up bone axes: aim(bone, dir) points a limb, turn(bone, q) adds a rotation;
##   * real dismemberment: sever(root) removes every triangle skinned to that bone's chain from the body
##     mesh and returns them; gib_mesh() rebuilds those triangles as a standalone ArrayMesh for the
##     flying limb, so the gib is the actual limb (sleeve, hand, shoe) and not a generic box.
## Loaded with preload() (no class_name: new scripts are not in the global class cache headless).

const MODEL := "res://assets/kenney/animated-survivors/Model/characterMedium.fbx"
const SKIN_DIR := "res://assets/kenney/animated-survivors/Skins/"
## Humanoid names the zombie code uses -> bone names that stand in for them on other rigs (first that exists).
const ALIASES := {
	"Chest": ["Spine1"], "UpperChest": ["Spine2", "Spine1"], "Head_end": ["HeadTop_End"],
	"LeftToes": ["LeftToeBase", "LeftFoot"], "RightToes": ["RightToeBase", "RightFoot"],
	"LeftHandIndex3_end": ["LeftHandIndex4", "LeftHandMiddle3", "LeftHandIndex3", "LeftHand"],
	"RightHandIndex3_end": ["RightHandIndex4", "RightHandMiddle3", "RightHandIndex3", "RightHand"],
}

var model: Node3D
var path := MODEL              ## model file this rig was built from (caches are per file)
var anim: AnimationPlayer      ## the model's own AnimationPlayer when built with keep_anim (Polyy clips)
var skel: Skeleton3D
var mi: MeshInstance3D
var mat: StandardMaterial3D
var C := Basis.IDENTITY        ## character frame -> skeleton space
var Ci := Basis.IDENTITY       ## skeleton space -> character frame
var unit := 1.0                ## metres per skeleton unit (before the per-kind width scale)
var height := 1.75
var dims := Vector3.ONE        ## per-kind (width, height, depth) multipliers

var _bone := {}                ## name -> index
var _rest_g: Array[Transform3D] = []
var _rest_lq: Array[Quaternion] = []
var _rest_gq: Array[Quaternion] = []
var _rest_dir := {}            ## bone -> rest direction (character frame) towards its child
var _acc := {}                 ## bone -> accumulated character-frame rotation this frame
var _child := {}               ## bone -> the child bone its direction points at
var _rest_vec := {}            ## bone -> skeleton-space rest vector along the bone (joint -> child / neck -> head)
var _tz := Transform3D.IDENTITY   ## skeleton space -> zombie body space (rest)
# mesh
var _arrays: Array = []
var _mesh_xf := Transform3D.IDENTITY   ## mesh space -> skeleton space
var _idx := PackedInt32Array()
var _vdom := PackedInt32Array()        ## dominant skeleton bone per vertex
var _tri_gone := PackedByteArray()
var _fmt_flags := 0
var head_center := Vector3.ZERO        ## skeleton space (rest)
var colors := PackedColorArray()       ## per-vertex wound staining (empty = never wounded)
var dirty := false                     ## blast() removed triangles; flush() rebuilds the body mesh
var _wd: Array = []                    ## wound data (shared per model, see _analyse_wounds)
var head_radius := 0.12                ## metres
var head_aabb_m := Vector3.ZERO        ## head size (character frame, metres)


func b(name: String) -> int:
	return int(_bone.get(name, -1))


## Instances the model, works out the character frame and fits it to `h` metres, feet at y = 0,
## facing -Z (zombie forward), widened by `d`. Returns false when the asset is missing or odd.
## `model_path` picks another humanoid model; keep_anim keeps (and exposes in `anim`) its AnimationPlayer.
## `skin` = "" keeps the model's own material (a private copy, so a hit flash stays on this zombie).
func build(h: float, d: Vector3, skin: String, tint: Color, model_path: String = MODEL, keep_anim: bool = false) -> bool:
	path = model_path
	if not ResourceLoader.exists(path):
		return false
	var ps := load(path) as PackedScene
	if ps == null:
		return false
	model = ps.instantiate() as Node3D
	if model == null:
		return false
	var sk := model.find_children("*", "Skeleton3D", true, false)
	var ms := model.find_children("*", "MeshInstance3D", true, false)
	if sk.is_empty() or ms.is_empty():
		model.free()
		model = null
		return false
	skel = sk[0]
	mi = ms[0]
	for ap in model.find_children("*", "AnimationPlayer", true, false):
		if keep_anim and anim == null:
			anim = ap as AnimationPlayer
			continue
		ap.get_parent().remove_child(ap)
		ap.free()
	for i in range(skel.get_bone_count()):
		var bn := skel.get_bone_name(i)
		_bone[bn] = i
		if bn.begins_with("mixamorig_"):
			_bone[bn.trim_prefix("mixamorig_")] = i
		elif bn.begins_with("mixamorig:"):
			_bone[bn.trim_prefix("mixamorig:")] = i
		_rest_g.append(skel.get_bone_global_rest(i))
		_rest_gq.append(skel.get_bone_global_rest(i).basis.orthonormalized().get_rotation_quaternion())
		_rest_lq.append(skel.get_bone_rest(i).basis.orthonormalized().get_rotation_quaternion())
	for alias in ALIASES:
		if not _bone.has(alias):
			for target in ALIASES[alias]:
				if _bone.has(target):
					_bone[alias] = _bone[target]
					break
	for n in ["Hips", "Head", "LeftArm", "RightArm", "LeftForeArm", "LeftHand", "LeftUpLeg", "LeftLeg", "LeftFoot", "LeftToes"]:
		if b(n) < 0:
			model.free()
			model = null
			return false
	# character frame from the rest skeleton: up = hips -> head, left = right shoulder -> left
	# shoulder, forward = left x up (checked against heel -> toes, the feet splay a little)
	var up := (_p("Head") - _p("Hips")).normalized()
	var left := _p("LeftArm") - _p("RightArm")
	left = (left - up * left.dot(up)).normalized()
	var fwd := left.cross(up).normalized()
	if fwd.dot(_p("LeftToes") - _p("LeftFoot")) < 0.0:
		fwd = -fwd
		left = -left
	C = Basis(left, up, fwd)
	Ci = C.inverse()
	# mesh in skeleton space
	var xf := Transform3D.IDENTITY
	var node: Node = mi
	while node != null and node != skel:
		xf = (node as Node3D).transform * xf
		node = node.get_parent()
	_mesh_xf = xf
	_fmt_flags = mi.mesh.surface_get_format(0) & Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS
	if not _arrays_cache.has(path):
		var arr := mi.mesh.surface_get_arrays(0)
		var lo0 := INF
		var hi0 := -INF
		for v in (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array):
			var u := (_mesh_xf * v).dot(up)
			lo0 = minf(lo0, u)
			hi0 = maxf(hi0, u)
		_arrays_cache[path] = [arr, lo0, hi0]
	_arrays = _arrays_cache[path][0]
	var lo: float = _arrays_cache[path][1]
	var hi: float = _arrays_cache[path][2]
	height = h
	dims = d
	unit = h / maxf(hi - lo, 0.0001)
	# skeleton -> model root path (the FBX root carries a scale/rotation of its own)
	var t_ms := Transform3D.IDENTITY
	node = skel
	while node != null and node != model:
		t_ms = (node as Node3D).transform * t_ms
		node = node.get_parent()
	var basis_z := Basis.from_scale(d) * Basis(Vector3.UP, PI) * Ci.scaled(Vector3(unit, unit, unit))
	var hips := _p("Hips")
	var feet := hips - up * hips.dot(up) + up * lo
	var tz := Transform3D(basis_z, -(basis_z * feet))
	_tz = tz
	model.transform = tz * t_ms.affine_inverse()
	# rest directions (character frame) of every driven bone
	var pairs := {
		"Hips": "Spine", "Spine": "Chest", "Chest": "UpperChest", "UpperChest": "Neck", "Neck": "Head", "Head": "Head_end",
		"LeftShoulder": "LeftArm", "LeftArm": "LeftForeArm", "LeftForeArm": "LeftHand", "LeftHand": "LeftHandIndex1",
		"RightShoulder": "RightArm", "RightArm": "RightForeArm", "RightForeArm": "RightHand", "RightHand": "RightHandIndex1",
		"LeftUpLeg": "LeftLeg", "LeftLeg": "LeftFoot", "LeftFoot": "LeftToes",
		"RightUpLeg": "RightLeg", "RightLeg": "RightFoot", "RightFoot": "RightToes",
	}
	for k in pairs:
		if b(k) >= 0 and b(pairs[k]) >= 0:
			_rest_dir[b(k)] = (Ci * (_p(pairs[k]) - _p(k))).normalized()
			_child[b(k)] = b(pairs[k])
			_rest_vec[b(k)] = _p(pairs[k]) - _p(k)
	if not _rest_vec.has(b("Head")) and b("Neck") >= 0:
		# no head-end bone (Mixamo exports): the head points along neck -> head
		_rest_vec[b("Head")] = _p("Head") - _p("Neck")
		_rest_dir[b("Head")] = (Ci * (_p("Head") - _p("Neck"))).normalized()
	_prepare_mesh()
	# private copy of the body material (the hit flash must not light up every zombie sharing the import); Kenney
	# survivors get the requested zombie skin texture, other models keep their own texture
	var src := mi.get_active_material(0) as StandardMaterial3D
	mat = src.duplicate() as StandardMaterial3D if src != null else StandardMaterial3D.new()
	if skin != "":
		var tex_path := SKIN_DIR + skin + ".png"
		if ResourceLoader.exists(tex_path):
			mat.albedo_texture = load(tex_path) as Texture2D
		mat.albedo_color = tint
	else:
		mat.albedo_color = mat.albedo_color * tint
	mat.roughness = 0.9
	mi.material_override = mat
	return true


func _p(name: String) -> Vector3:
	return _rest_g[b(name)].origin


static var _arrays_cache := {}   ## model path -> [surface arrays, lowest, highest point along up]
static var _wound_cache := {}    ## model path -> _analyse_wounds() result
static var _mesh_cache := {}     ## model path -> [vdom, idx, head lo, head hi] (same for every zombie)


## Dominant bone per vertex, the triangle list and the head sphere (for head hits). The analysis
## is the same for every instance of the model, so it runs once and is cached.
func _prepare_mesh() -> void:
	if not _mesh_cache.has(path):
		_mesh_cache[path] = _analyse_mesh()
	var c: Array = _mesh_cache[path]
	_vdom = c[0]
	_idx = c[1]
	_tri_gone.resize(_idx.size() / 3)
	_tri_gone.fill(0)
	var lo: Vector3 = c[2]
	var hi: Vector3 = c[3]
	if lo.x <= hi.x:
		head_center = (lo + hi) * 0.5
		var ext := Ci * (hi - lo)
		head_aabb_m = Vector3(absf(ext.x), absf(ext.y), absf(ext.z)) * unit
		head_radius = (head_aabb_m.x * dims.x + head_aabb_m.y + head_aabb_m.z * dims.z) / 6.0


func _analyse_mesh() -> Array:
	var verts: PackedVector3Array = _arrays[Mesh.ARRAY_VERTEX]
	var bones = _arrays[Mesh.ARRAY_BONES]
	var weights = _arrays[Mesh.ARRAY_WEIGHTS]
	var per := 8 if _fmt_flags != 0 else 4
	var bind_bone := PackedInt32Array()
	var skin := mi.skin
	if skin != null:
		for i in range(skin.get_bind_count()):
			var bb := skin.get_bind_bone(i)
			if bb < 0:
				bb = skel.find_bone(skin.get_bind_name(i))
			bind_bone.append(bb)
	var vdom := PackedInt32Array()
	vdom.resize(verts.size())
	for v in range(verts.size()):
		var best := -1
		var bw := -1.0
		if bones != null and weights != null:
			for k in range(per):
				var w: float = weights[v * per + k]
				if w > bw:
					bw = w
					best = int(bones[v * per + k])
		var sb := best
		if best >= 0 and best < bind_bone.size():
			sb = bind_bone[best]
		vdom[v] = sb
	var idx = _arrays[Mesh.ARRAY_INDEX]
	var tri := PackedInt32Array()
	if idx == null or (idx as PackedInt32Array).is_empty():
		for i in range(verts.size()):
			tri.append(i)
	else:
		tri = idx
	# head box: the head's own vertices (the box-ish cartoon head; its corners stick out further,
	# a max radius would swallow the shoulders)
	var hb := b("Head")
	var lo := Vector3(INF, INF, INF)
	var hi := -lo
	for v in range(verts.size()):
		if vdom[v] >= 0 and is_in_chain(vdom[v], hb):
			var p := _mesh_xf * verts[v]
			lo = lo.min(p)
			hi = hi.max(p)
	return [vdom, tri, lo, hi]


## True when `bone` is `root` or one of its descendants.
func is_in_chain(bone: int, root: int) -> bool:
	var x := bone
	while x >= 0:
		if x == root:
			return true
		x = skel.get_bone_parent(x)
	return false


## Removes from the body every remaining triangle skinned to `root`'s chain (two of its three
## vertices). Returns those triangles' index triples (into the source arrays); empty if none left.
func sever(root: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	if root < 0:
		return out
	var memo := {}
	for t in range(_tri_gone.size()):
		if _tri_gone[t] != 0:
			continue
		var c := 0
		for k in range(3):
			var vb := _vdom[_idx[t * 3 + k]]
			if not memo.has(vb):
				memo[vb] = vb >= 0 and is_in_chain(vb, root)
			if memo[vb]:
				c += 1
		if c >= 2:
			_tri_gone[t] = 1
			out.append(_idx[t * 3])
			out.append(_idx[t * 3 + 1])
			out.append(_idx[t * 3 + 2])
	if not out.is_empty():
		_rebuild_body()
	return out


func triangles_left() -> int:
	var n := 0
	for t in range(_tri_gone.size()):
		if _tri_gone[t] == 0:
			n += 1
	return n


func _rebuild_body() -> void:
	var keep := PackedInt32Array()
	for t in range(_tri_gone.size()):
		if _tri_gone[t] == 0:
			keep.append(_idx[t * 3])
			keep.append(_idx[t * 3 + 1])
			keep.append(_idx[t * 3 + 2])
	if keep.is_empty():
		mi.visible = false
		return
	var arr := _arrays.duplicate()
	arr[Mesh.ARRAY_INDEX] = keep
	if not colors.is_empty():
		arr[Mesh.ARRAY_COLOR] = colors
	dirty = false
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr, [], {}, _fmt_flags)
	mi.mesh = am


## Skeleton-space (rest) -> world transform that carries `bone` from its rest to its current pose.
func rest_to_world(bone: int) -> Transform3D:
	return skel.global_transform * skel.get_bone_global_pose(bone) * _rest_g[bone].affine_inverse()


## World position of a bone's joint right now.
func joint(bone: int) -> Vector3:
	return skel.global_transform * skel.get_bone_global_pose(bone).origin


## World direction a bone points (joint towards its child) right now.
func bone_dir_world(bone: int) -> Vector3:
	if not _rest_vec.has(bone):
		return Vector3.ZERO
	return (rest_to_world(bone).basis * (_rest_vec[bone] as Vector3)).normalized()


## Rest-pose height (metres above the feet) of a bone's joint.
func joint_rest_height(bone: int) -> float:
	return (_tz * _rest_g[bone].origin).y


func head_world() -> Vector3:
	return rest_to_world(b("Head")) * head_center


## Builds the severed triangles as a standalone mesh in world orientation, centred on their
## centroid. Returns [mesh, centre_world]; the centre is where the gib body goes.
func gib_mesh(tris: PackedInt32Array, bone: int) -> Array:
	var verts: PackedVector3Array = _arrays[Mesh.ARRAY_VERTEX]
	var norms = _arrays[Mesh.ARRAY_NORMAL]
	var uvs = _arrays[Mesh.ARRAY_TEX_UV]
	var xf := rest_to_world(bone) * _mesh_xf
	var nb := xf.basis.inverse().transposed()
	var pts := PackedVector3Array()
	pts.resize(tris.size())
	var centre := Vector3.ZERO
	for i in range(tris.size()):
		pts[i] = xf * verts[tris[i]]
		centre += pts[i]
	centre /= maxf(1.0, float(tris.size()))
	var st := PackedVector3Array()
	var sn := PackedVector3Array()
	var su := PackedVector2Array()
	var sc := PackedColorArray()
	for i in range(tris.size()):
		st.append(pts[i] - centre)
		sn.append((nb * (norms[tris[i]] as Vector3)).normalized() if norms != null else Vector3.UP)
		su.append(uvs[tris[i]] if uvs != null else Vector2.ZERO)
		if not colors.is_empty():
			sc.append(colors[tris[i]])
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = st
	arr[Mesh.ARRAY_NORMAL] = sn
	arr[Mesh.ARRAY_TEX_UV] = su
	if not sc.is_empty():
		arr[Mesh.ARRAY_COLOR] = sc
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	return [am, centre]


# ------------------------------------------------------------------ wounds (chunks torn out by hits)

const GROUP_TORSO := 0
const GROUP_HEAD := 1
const GROUP_ARM_L := 2
const GROUP_ARM_R := 3
const GROUP_LEG_L := 4
const GROUP_LEG_R := 5
const BLAST_BONES: Array[String] = ["Hips", "Spine", "Chest", "UpperChest", "Neck", "Head", "LeftArm", "LeftForeArm", "LeftHand",
	"RightArm", "RightForeArm", "RightHand", "LeftUpLeg", "LeftLeg", "LeftFoot", "RightUpLeg", "RightLeg", "RightFoot"]
const STAIN_JITTER := 0.2   ## blotchiness of the soaked-in blood


## Body region of a bone: a wound only tears triangles of the region it hit (an arm hanging in front of the
## chest is not cut by a chest wound, and the other way round).
func bone_group(bone: int) -> int:
	if bone < 0:
		return GROUP_TORSO
	for pair in [["LeftArm", GROUP_ARM_L], ["RightArm", GROUP_ARM_R], ["LeftUpLeg", GROUP_LEG_L], ["RightUpLeg", GROUP_LEG_R]]:
		if b(pair[0]) >= 0 and is_in_chain(bone, b(pair[0])):
			return pair[1]
	var neck := b("Neck") if b("Neck") >= 0 else b("Head")
	if is_in_chain(bone, neck):
		return GROUP_HEAD
	return GROUP_TORSO


## [vertex positions (skeleton rest space), vertex group, triangle centroids, triangle group,
##  triangles per group (Array of PackedInt32Array), vertices per group]. Shared by every zombie of the model and
## built the first time one of them is wounded.
func wound_data() -> Array:
	if _wd.is_empty():
		if not _wound_cache.has(path):
			_wound_cache[path] = _analyse_wounds()
		_wd = _wound_cache[path]
	return _wd


func _analyse_wounds() -> Array:
	var verts: PackedVector3Array = _arrays[Mesh.ARRAY_VERTEX]
	var gmemo := {}
	var vpos := PackedVector3Array()
	vpos.resize(verts.size())
	var vg := PackedByteArray()
	vg.resize(verts.size())
	for v in range(verts.size()):
		vpos[v] = _mesh_xf * verts[v]
		var bb := _vdom[v]
		if not gmemo.has(bb):
			gmemo[bb] = bone_group(bb)
		vg[v] = int(gmemo[bb])
	var nt := _idx.size() / 3
	var tc := PackedVector3Array()
	tc.resize(nt)
	var tg := PackedByteArray()
	tg.resize(nt)
	var lists := [[], [], [], [], [], []]
	for t in range(nt):
		var a := _idx[t * 3]
		var b2 := _idx[t * 3 + 1]
		var c := _idx[t * 3 + 2]
		tc[t] = (vpos[a] + vpos[b2] + vpos[c]) / 3.0
		var g := vg[a]
		if vg[b2] == vg[c]:
			g = vg[b2]
		tg[t] = g
		(lists[g] as Array).append(t)
	var gl: Array = []
	for g in range(6):
		gl.append(PackedInt32Array(lists[g]))
	var vl := [[], [], [], [], [], []]
	for v in range(verts.size()):
		(vl[vg[v]] as Array).append(v)
	var gv: Array = []
	for g in range(6):
		gv.append(PackedInt32Array(vl[g]))
	return [vpos, vg, tc, tg, gl, gv]


static func _seg_dist(p: Vector3, a: Vector3, c: Vector3) -> float:
	var ab := c - a
	var l2 := ab.length_squared()
	if l2 < 1e-10:
		return p.distance_to(a)
	var t := clampf((p - a).dot(ab) / l2, 0.0, 1.0)
	return p.distance_to(a + ab * t)


## The rig's major bones ordered by distance from a world point (to each bone's segment, posed).
func bones_near(p: Vector3) -> Array:
	var arr := []
	var seen := {}
	for n in BLAST_BONES:
		var bi := b(n)
		if bi < 0 or seen.has(bi):
			continue
		seen[bi] = true
		var d := 0.0
		if n == "Head":
			d = maxf(0.0, p.distance_to(head_world()) - head_radius * 0.6)
		else:
			var a := joint(bi)
			var c := joint(int(_child[bi])) if _child.has(bi) else a
			d = _seg_dist(p, a, c)
		arr.append([d, bi])
	arr.sort_custom(func(x, y): return float(x[0]) < float(y[0]))
	var out := []
	for e in arr:
		out.append(e[1])
	return out


static func _hash01(t: int, seed: int) -> float:
	return float(((t * 73856093) ^ (seed * 19349663)) & 0xffff) / 65535.0


## Tears out the triangles of `tris` whose centre is within a ragged ball of radius r (rest units) of `centre`.
func _remove_ball(tris: PackedInt32Array, tc: PackedVector3Array, centre: Vector3, r: float, seed: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	var lim2 := r * r * 1.6
	for t in tris:
		if _tri_gone[t] != 0:
			continue
		var dd := tc[t].distance_squared_to(centre)
		if dd > lim2:
			continue
		var jit := 0.7 + 0.55 * _hash01(t, seed)
		if dd < r * r * jit * jit:
			_tri_gone[t] = 1
			out.append(_idx[t * 3])
			out.append(_idx[t * 3 + 1])
			out.append(_idx[t * 3 + 2])
	return out


## The vertices of some triangles (deduplicated).
func _band_verts(tris: PackedInt32Array) -> PackedInt32Array:
	var seen := {}
	var out := PackedInt32Array()
	for t in tris:
		for k in range(3):
			var v := _idx[t * 3 + k]
			if not seen.has(v):
				seen[v] = true
				out.append(v)
	return out


## Blood soaks into the skin and clothes around a wound (vertex alpha, drawn by Gore.stain_material()).
func stain(group: int, centre: Vector3, r: float, strength: float = 1.0, only: PackedInt32Array = PackedInt32Array()) -> void:
	var wd := wound_data()
	var vpos: PackedVector3Array = wd[0]
	ensure_colors()
	var big := r * 1.6
	for v in (only if not only.is_empty() else wd[5][group] as PackedInt32Array):
		var dd := vpos[v].distance_to(centre)
		if dd < big:
			var f := pow(1.0 - dd / big, 0.7) * 1.25 * strength * (1.0 - STAIN_JITTER + STAIN_JITTER * 2.0 * _hash01(v, 977))
			var c := colors[v]
			c.a = clampf(maxf(c.a, f), 0.0, 0.95)
			colors[v] = c
	dirty = true


## Vertex colours for the blood overlay: white, coverage in alpha (0 = clean).
func ensure_colors() -> void:
	if colors.is_empty():
		colors.resize((_arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size())
		colors.fill(Color(1, 1, 1, 0))


## A bullet / pellet tearing a chunk out of the body, Deep Rock style. `hit` and `dir` are world space (where the
## shot met the body and where it was going), `r_m` the entry hole radius in metres, `exit_r_m` > 0 also blows an
## exit wound out where the shot leaves the body (rifles). `only_group` limits it to one region (headshots).
## Removes the triangles (the caller flushes the mesh) and returns {} when nothing was there, else
## {bone, group, entry (world), has_exit, exit (world), pieces: [PackedInt32Array of index triples per hole]}.
func blast(hit: Vector3, dir: Vector3, r_m: float, exit_r_m: float, seed: int, only_group: int = -1) -> Dictionary:
	var wd := wound_data()
	var tc: PackedVector3Array = wd[2]
	var gl: Array = wd[4]
	var near := bones_near(hit)
	for k in range(mini(3, near.size())):
		var bone: int = near[k]
		var g := bone_group(bone)
		if only_group >= 0 and g != only_group:
			continue
		var tris: PackedInt32Array = gl[g]
		var to_world := rest_to_world(bone)
		var inv := to_world.affine_inverse()
		var s := inv.basis.get_scale()
		var sc := (absf(s.x) + absf(s.y) + absf(s.z)) / 3.0
		var r := r_m * sc
		var p := inv * hit
		var d := inv.basis * dir
		if d.length_squared() < 1e-10:
			d = inv.basis * Vector3.FORWARD
		d = d.normalized()
		var lim2 := r * r * 0.5
		var band_r := maxf(r, exit_r_m * sc) * 2.7
		var band2 := band_r * band_r
		var band := PackedInt32Array()   # triangles near the shot line: everything below only looks at these
		var best := -1
		var best_t := INF
		var far := -1
		var far_t := -INF
		var near_t := -1
		var near_d := INF
		for t in tris:
			if _tri_gone[t] != 0:
				continue
			var v := tc[t] - p
			var along := v.dot(d)
			var dd := v.length_squared()
			var perp2 := dd - along * along
			if perp2 < band2:
				band.append(t)
			if perp2 < lim2:
				if along < best_t:
					best_t = along
					best = t
				if along > far_t:
					far_t = along
					far = t
			if dd < near_d:
				near_d = dd
				near_t = t
		if best < 0:
			if near_t >= 0 and near_d < r * r * 6.0:
				best = near_t
				far = -1
				band = tris   # off the line: fall back to the whole region
			else:
				continue
		var out := {"bone": bone, "group": g, "entry": to_world * tc[best], "has_exit": false, "exit": Vector3.ZERO, "pieces": []}
		var entry_c := tc[best]
		var hole := _remove_ball(band, tc, entry_c, r, seed)
		if not hole.is_empty():
			out["pieces"].append(hole)
		var band_v := _band_verts(band)
		stain(g, entry_c, r, 1.0, band_v)
		if exit_r_m > 0.0 and far >= 0 and far != best and far_t - best_t > r * 1.2:
			var rx := exit_r_m * sc
			var exit_c := tc[far]
			var hole2 := _remove_ball(band, tc, exit_c, rx, seed + 7)
			if not hole2.is_empty():
				out["pieces"].append(hole2)
			stain(g, exit_c, rx, 1.0, band_v)
			out["has_exit"] = true
			out["exit"] = to_world * exit_c
		dirty = true
		return out
	return {}


## Rebuilds the body mesh once after any number of blasts / stains (a shotgun's 8 pellets = one rebuild).
func flush() -> void:
	if dirty:
		_rebuild_body()


## Triangles of a group still on the body / originally there.
func group_left(group: int) -> Vector2i:
	var tris: PackedInt32Array = wound_data()[4][group]
	var n := 0
	for t in tris:
		if _tri_gone[t] == 0:
			n += 1
	return Vector2i(n, tris.size())


# ------------------------------------------------------------------ posing (character frame)

func begin_pose() -> void:
	_acc.clear()


func _acc_of(bone: int) -> Quaternion:
	var x := bone
	while x >= 0:
		if _acc.has(x):
			return _acc[x]
		x = skel.get_bone_parent(x)
	return Quaternion.IDENTITY


## Sets `bone`'s rotation to its rest rotation plus `q` (a character-frame rotation applied on top
## of the parent's accumulated rotation).
func turn(bone: int, q: Quaternion) -> void:
	if bone < 0:
		return
	var qs := Quaternion(C * Basis(q) * Ci)
	var g := _rest_gq[bone]
	skel.set_bone_pose_rotation(bone, (_rest_lq[bone] * (g.inverse() * qs * g)).normalized())
	_acc[bone] = (_acc_of(skel.get_bone_parent(bone)) * q).normalized()


## Points `bone` (towards its child) along `dir` in the character frame, whatever its parents do.
## `twist` rolls it about its own axis.
func aim(bone: int, dir: Vector3, twist: float = 0.0) -> void:
	if bone < 0 or not _rest_dir.has(bone) or dir.length_squared() < 1e-6:
		return
	var rd: Vector3 = _rest_dir[bone]
	var d := dir.normalized()
	var want: Quaternion
	if rd.dot(d) < -0.9999:
		want = Quaternion(Vector3.FORWARD, PI)
	else:
		want = Quaternion(rd, d)
	if twist != 0.0:
		want = Quaternion(d, twist) * want
	var parent := _acc_of(skel.get_bone_parent(bone))
	turn(bone, parent.inverse() * want)


## Current direction of `bone` (towards its child) in the character frame.
func dir_of(bone: int) -> Vector3:
	if not _rest_dir.has(bone):
		return Vector3.ZERO
	return _acc_of(bone) * (_rest_dir[bone] as Vector3)


## Moves the hips by `off` metres in the character frame (bob, crouch).
func hips_offset(off: Vector3) -> void:
	var h := b("Hips")
	var par := skel.get_bone_parent(h)
	var rest := skel.get_bone_rest(h)
	var pb := _rest_g[par].basis if par >= 0 else Basis.IDENTITY
	skel.set_bone_pose_position(h, rest.origin + pb.inverse() * (C * (off / unit)))

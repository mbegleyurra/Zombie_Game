class_name PlayerModel
extends Node3D
## Visible player body: a Kenney Mini Character dressed as a zombie-apocalypse survivor (worn palette, dirt and blood
## stains from survivor_body.gdshader, gear on the bones). Purely cosmetic and local to each
## peer: it reads state that Player already replicates (look_pitch, crouching, is_dead,
## is_sprinting) plus a speed the caller measures, so it needs no RPCs and works on a remote
## peer. For the local (authority) player every mesh is shadows-only: the body casts a shadow
## but is never drawn, so the first-person view is unchanged.
##
## Public API:
##   build(peer_id, local) -> bool   (false = asset missing; caller keeps its fallback body)
##   animate(delta, speed, pitch_deg, crouching, sprinting, dead, armed, lean = 0.0)
##   hold(gun)                       (parents the gun to the body; animate() keeps it in the hands, aimed by pitch)
##   static clip_for(speed, crouching, sprinting, dead, armed) -> String
##   current_clip() -> String

const ItemDB := preload("res://scripts/world/item_db.gd")
const ModelUtil := preload("res://scripts/world/model_util.gd")

const MODEL_DIR := "res://assets/kenney/mini/"
const BODY_SHADER := preload("res://scripts/player/survivor_body.gdshader")
const BACK_BONE := "torso"
## Bone space (x 2.32 = metres; Kenney faces +Z, so -Z is the back). Every pack's front face rests on the back of the
## torso and its bottom sits just above the belt, so a taller worn_size rides higher: the large pack rises past the
## shoulders and stands out behind the (big) head, where the third-person camera sees it.
const BACK_SURFACE_Z := -0.125
const PACK_BOTTOM_Y := 0.02
## Axe worn on the left hip (torso-bone space, bone units; the body's left is +X) while the player carries the Axe item
## in the melee slot (set_hip_tool). The survival-kit axe has its handle along Y and the blade along X; the quarter turn
## points the blade backwards, flat against the hip.
const HIP_TOOL_MODEL := "res://assets/kenney/survival/tool-axe.glb"
const HIP_TOOL_SIZE := Vector3(0.089, 0.20, 0.024)
const HIP_TOOL_POS := Vector3(0.14, -0.06, -0.02)
## The most survivor-like Mini bodies (soldier, raider, worker, cop, bearded / eyepatch men, jacketed women); the
## knight, robot, alien and suits are left out, and so is male-f, whose face uses the palette cell tinted as leather.
## One per peer.
const MODELS := [
	"character-soldier", "character-female-e", "character-raider", "character-female-a",
	"character-worker", "character-female-f", "character-male-g", "character-female-d",
	"character-male-b", "character-female-b", "character-male-c", "character-male-e",
]
## Linear multiplier per palette cell (column, row) of the Mini colormap; rows come in light / shade pairs (2-3, 4-5,
## 6-7) that share a tint. Unlisted cells (skin, hair, black) keep their colour.
const PALETTE_TINT := {
	Vector2i(0, 2): Color(0.519, 0.403, 0.217),   # blue -> faded denim
	Vector2i(1, 2): Color(0.467, 0.382, 0.287),   # light blue -> washed-out chambray
	Vector2i(2, 2): Color(0.361, 0.394, 0.045),   # purple -> brown leather
	Vector2i(3, 2): Color(0.188, 0.183, 0.032),   # pink -> maroon
	Vector2i(4, 2): Color(0.310, 0.387, 0.167),   # light pink -> dusty tan
	Vector2i(0, 4): Color(0.310, 0.290, 0.240),   # orange (belts, helmet band, ginger hair) -> dark leather
	Vector2i(4, 4): Color(1.000, 0.234, 0.165),   # green -> olive drab
	Vector2i(5, 4): Color(0.305, 0.418, 0.930),   # yellow -> khaki
	Vector2i(6, 4): Color(0.202, 0.279, 0.552),   # orange -> rust leather
	Vector2i(7, 4): Color(0.181, 0.186, 0.305),   # red -> dried-blood red
	Vector2i(0, 6): Color(0.307, 0.345, 0.476),   # tan -> dirty khaki
	Vector2i(1, 6): Color(0.297, 0.315, 0.138),   # violet grey -> charcoal
	Vector2i(2, 6): Color(0.404, 0.399, 0.202),   # lilac -> ash grey
	Vector2i(3, 6): Color(0.425, 0.389, 0.275),   # dark grey -> near black
	Vector2i(4, 6): Color(0.454, 0.452, 0.291),   # blue grey -> gunmetal
	Vector2i(5, 6): Color(0.451, 0.448, 0.279),   # slate -> dark grey
	Vector2i(6, 6): Color(0.393, 0.378, 0.231),   # pale blue -> grey
	Vector2i(7, 6): Color(0.462, 0.415, 0.290),   # white -> grimy off-white
}
const TARGET_HEIGHT := 1.8     ## metres, same as Player.STAND_HEIGHT
const MAX_AIM_DEG := 60.0      ## how far the head follows look_pitch
const ARM_AIM_DEG := 70.0      ## how far the arms (and the held gun) follow look_pitch
const SPRINT_CARRY_DEG := -35.0   ## low-ready pitch of the gun while sprinting
const LEAN_BODY_DEG := 15.0    ## torso roll at full lean (lean = +-1)
## Bone units (x 2.32 = metres). The rig has no hand bones: the fist is at the far end of each arm bone, along -X for
## arm-right and +X for arm-left (measured from the skinned vertices and rendered markers: tests/r_tp_hands.gd).
const FIST_REACH := 0.26   ## the arm mesh ends at 0.28 (skinned vertices); 0.40 put the grip ~0.3 m past the visible fist
const GRIP_SIDE := 0.04        ## grip sits this far to the body's right of the shoulder midpoint
const GRIP_DROP := 0.03        ## and this far below the shoulder line
const GUN_SCALE := 1.5         ## the gun is scaled up to read against the chunky body
const WALK_MIN := 0.3          ## m/s above which the walk clip plays
const SPRINT_MIN := 4.6        ## m/s above which the sprint clip plays
## Worn armour (set_armor): slots in look-string order, and the canonical head / torso the models are built around
## (bone space, bone units: skull of character-male-e above the ears; torso block of the soldier body).
const ARMOR_SLOTS := ["helmet", "armor"]
const ARMOR_HEAD := AABB(Vector3(-0.215, 0.0, -0.172), Vector3(0.43, 0.333, 0.344))
const ARMOR_TORSO := AABB(Vector3(-0.151, 0.0, -0.134), Vector3(0.302, 0.187, 0.282))
const ARMOR_FIT_MAX := 1.2
## Free space inside every helmet liner (head-bone space) that hair and hats are squeezed into (tuck_point).
const HAIR_TUCK_Y := 0.2
const HAIR_TUCK_TOP := 0.35
const HAIR_TUCK_X := 0.22
const HAIR_TUCK_Z := 0.178
const LOOPED := ["idle", "walk", "sprint", "crouch", "holding-both"]

static var _tint_tex: ImageTexture
static var _stained: Dictionary = {}
static var _tucked: Dictionary = {}   ## head Mesh -> copy with hair / hats tucked under a helmet   ## source Mesh -> stained copy, shared by every player using that model

var local_view: bool = false
var _ap: AnimationPlayer
var _skel: Skeleton3D
var _head_bone: int = -1
var _torso_bone: int = -1
var _arm_r: int = -1
var _arm_l: int = -1
var _gun: Node3D
var _clip: String = ""
var _meshes: Array[MeshInstance3D] = []
var _pack_id: String = ""
var _pack_att: BoneAttachment3D
var _pack_meshes: Array[MeshInstance3D] = []
var _armor_look: String = "|"
var _armor_ids: Dictionary = {}    ## slot -> worn item id
var _armor_att: Dictionary = {}    ## slot -> BoneAttachment3D
var _hip_tool: Node3D = null


## Loads this peer's survivor body, dresses it (palette, stains, gear) and sets it up for local (shadows-only) or
## remote viewing. Returns false when the asset or a required bone / clip is missing.
func build(peer_id: int, local: bool) -> bool:
	local_view = local
	var path := MODEL_DIR + String(MODELS[absi(peer_id) % MODELS.size()]) + ".glb"
	if not ResourceLoader.exists(path):
		return false
	var ps := load(path) as PackedScene
	if ps == null:
		return false
	var model := ps.instantiate() as Node3D
	if model == null:
		return false
	_skel = model.find_child("Skeleton3D", true, false) as Skeleton3D
	_ap = model.find_child("AnimationPlayer", true, false) as AnimationPlayer
	if _skel == null or _ap == null:
		model.free()
		return false
	_head_bone = _skel.find_bone("head")
	_torso_bone = _skel.find_bone("torso")
	_arm_r = _skel.find_bone("arm-right")
	_arm_l = _skel.find_bone("arm-left")
	if _head_bone < 0 or not _ap.has_animation("idle") or not _ap.has_animation("walk"):
		model.free()
		return false
	_ap.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	for n in LOOPED:
		if _ap.has_animation(n):
			_ap.get_animation(n).loop_mode = Animation.LOOP_LINEAR
	for n in model.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		_dress(mi)
		_meshes.append(mi)
		if local:
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
	model.rotation.y = PI   # Kenney faces +Z; players face -Z
	model.scale = Vector3.ONE * (TARGET_HEIGHT / maxf(_rest_height(model), 0.01))
	_wear_hip_tool(local)   # after scaling: the unposed attachment would otherwise skew the measured height
	add_child(model)
	_play("idle", 0.0)
	return true


## Height of the model's meshes at unit scale, measured from the vertex data.
func _rest_height(model: Node3D) -> float:
	var lo := INF
	var hi := -INF
	for n in model.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		var xf := Transform3D.IDENTITY
		var node: Node = mi
		while node != null and node != model:
			xf = (node as Node3D).transform * xf
			node = node.get_parent()
		var box := xf * mi.mesh.get_aabb()
		lo = minf(lo, box.position.y)
		hi = maxf(hi, box.end.y)
	return hi - lo if hi > lo else 0.7


## Hangs the hatchet on the left hip (torso bone) so it moves with the body and follows the first / third person
## drawing mode. The survival kit has its own earthy palette, so it is not run through _dress. Skipped if missing.
func _wear_hip_tool(local: bool) -> void:
	var tool: Node3D = ModelUtil.fit_box(HIP_TOOL_MODEL, HIP_TOOL_SIZE)
	if tool == null or _torso_bone < 0:
		return
	tool.rotation_degrees.y = 90.0
	tool.position = HIP_TOOL_POS
	var att := BoneAttachment3D.new()
	att.name = "HipTool"
	att.bone_name = BACK_BONE
	_skel.add_child(att)
	att.add_child(tool)
	_hip_tool = tool
	tool.visible = false   # shown by set_hip_tool while the axe is carried in the melee slot
	for n in tool.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		_meshes.append(mi)
		if local:
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY


## Shows / hides the axe on the hip (Player: axe in the melee slot and not in hand).
func set_hip_tool(on: bool) -> void:
	if _hip_tool != null and _hip_tool.visible != on:
		_hip_tool.visible = on


func hip_tool_visible() -> bool:
	return _hip_tool != null and _hip_tool.visible


## Swaps a body (or worn gear) mesh for its stained copy and the survivor shader, keeping the model's own palette
## texture. Meshes without a textured BaseMaterial3D are left as they are.
func _dress(mi: MeshInstance3D) -> void:
	var src := mi.mesh
	if src == null or src.get_surface_count() == 0:
		return
	var base := src.surface_get_material(0) as BaseMaterial3D
	if base == null or base.albedo_texture == null:
		return
	if not _stained.has(src):
		_stained[src] = _stain(src)
	mi.mesh = _stained[src]
	var mat := ShaderMaterial.new()
	mat.shader = BODY_SHADER
	mat.set_shader_parameter("albedo_tex", base.albedo_texture)
	mat.set_shader_parameter("tint_tex", _palette_tint())
	mi.material_override = mat


## 8x8 texture with one PALETTE_TINT multiplier per colormap cell (built once).
static func _palette_tint() -> ImageTexture:
	if _tint_tex == null:
		var img := Image.create(8, 8, false, Image.FORMAT_RGBA8)
		img.fill(Color.WHITE)
		for cell: Vector2i in PALETTE_TINT:
			img.set_pixelv(cell, PALETTE_TINT[cell])
			img.set_pixelv(cell + Vector2i(0, 1), PALETTE_TINT[cell])
		_tint_tex = ImageTexture.create_from_image(img)
	return _tint_tex


## Copy of `src` with dirt (r) and blood (g) baked into vertex colours from smooth noise over the rest-pose
## vertices: more dirt towards the boots, a few blood patches. Baked once per model, so stains do not swim.
static func _stain(src: Mesh) -> ArrayMesh:
	var dirt := FastNoiseLite.new()
	dirt.seed = hash(src.resource_path) & 0xffff
	dirt.frequency = 9.0
	var blood := FastNoiseLite.new()
	blood.seed = dirt.seed + 101
	blood.frequency = 6.0
	var top := maxf(src.get_aabb().end.y, 0.01)
	var out := ArrayMesh.new()
	for s in src.get_surface_count():
		var arrays := src.surface_get_arrays(s)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var cols := PackedColorArray()
		cols.resize(verts.size())
		for i in verts.size():
			var v := verts[i]
			var d := clampf(0.3 + dirt.get_noise_3dv(v) * 0.9 + (1.0 - v.y / top) * 0.35, 0.0, 1.0)
			var b := smoothstep(0.3, 0.55, blood.get_noise_3dv(v)) * 0.85
			cols[i] = Color(d, b, 0.0)
		arrays[Mesh.ARRAY_COLOR] = cols
		out.add_surface_from_arrays(src.surface_get_primitive_type(s), arrays, [], {},
			src.surface_get_format(s) & Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS)
		out.surface_set_material(s, src.surface_get_material(s))
	return out


static func clip_for(speed: float, crouching: bool, sprinting: bool, dead: bool, armed: bool) -> String:
	if dead:
		return "die"
	if crouching:
		return "crouch"
	if sprinting and speed > SPRINT_MIN * 0.6 or speed > SPRINT_MIN:
		return "sprint"
	if speed > WALK_MIN:
		return "walk"
	return "holding-both" if armed else "idle"


func current_clip() -> String:
	return _clip


## First person (first_person=true): meshes are shadows-only, the body is never drawn.
## Third person: the full body is drawn.
func set_local_view(first_person: bool) -> void:
	local_view = first_person
	var mode := GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY if first_person \
		else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	for mi in _meshes:
		mi.cast_shadow = mode


## Wears (or removes, id "") a backpack on the torso bone. Model and size come from the ItemDB item's worn_* keys. It is
## attached to the animated skeleton so it moves with the body, follows the first / third person drawing mode, and is
## dressed with the same worn palette and stains as the body.
func set_backpack(id: String) -> void:
	if id == _pack_id or _skel == null:
		return
	_pack_id = id
	for mi in _pack_meshes:
		_meshes.erase(mi)
	_pack_meshes.clear()
	if _pack_att != null:
		_pack_att.get_parent().remove_child(_pack_att)
		_pack_att.queue_free()
		_pack_att = null
	if id == "" or _skel.find_bone(BACK_BONE) < 0:
		return
	var d: Dictionary = ItemDB.get_item(id)
	var size: Vector3 = d.get("worn_size", Vector3(0.14, 0.17, 0.07)) as Vector3
	var yaw: float = float(d.get("worn_yaw", 0.0))
	var turned := absf(fposmod(yaw, 180.0) - 90.0) < 1.0   # a quarter turn swaps the model's x / z extents
	var m: Node3D = ModelUtil.fit_box(str(d.get("worn_model", "")), Vector3(size.z, size.y, size.x) if turned else size)
	if m == null:
		return
	m.rotation_degrees.y = yaw
	m.position = Vector3(0.0, PACK_BOTTOM_Y + size.y * 0.5, BACK_SURFACE_Z - size.z * 0.5)
	_pack_att = BoneAttachment3D.new()
	_pack_att.name = "Backpack"
	_pack_att.bone_name = BACK_BONE
	_skel.add_child(_pack_att)
	_pack_att.add_child(m)
	var mode := GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY if local_view \
		else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	for n in m.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		_dress(mi)
		mi.cast_shadow = mode
		_meshes.append(mi)
		_pack_meshes.append(mi)


## Worn armour (ArmorSystem look string "helmet_id|armor_id", replicated as Player.armor_look). Each piece is its
## ItemDB worn_model (assets/armor/models/<id>.scn, built in bone units for the canonical Mini head / torso below)
## on a BoneAttachment3D, stretched per axis (1.0 .. ARMOR_FIT_MAX) to this body's own head / torso so hair and
## wider chests stay inside. Follows the first / third person drawing mode like the backpack.
func set_armor(look: String) -> void:
	if look == _armor_look or _skel == null:
		return
	_armor_look = look
	var parts := look.split("|")
	var ids := [parts[0] if parts.size() > 0 else "", parts[1] if parts.size() > 1 else ""]
	for k in 2:
		var slot: String = ARMOR_SLOTS[k]
		var id: String = ids[k]
		if str(_armor_ids.get(slot, "")) == id:
			continue
		_armor_ids[slot] = id
		if slot == "helmet":
			_tuck_hair(id != "")
		var old: BoneAttachment3D = _armor_att.get(slot, null)
		if old != null:
			for mi in old.find_children("*", "MeshInstance3D", true, false):
				_meshes.erase(mi)
			old.get_parent().remove_child(old)
			old.queue_free()
			_armor_att.erase(slot)
		if id == "":
			continue
		var path := str(ItemDB.get_item(id).get("worn_model", ""))
		if path == "" or not ResourceLoader.exists(path):
			continue
		var inst := (load(path) as PackedScene).instantiate() as Node3D
		var bone := "head" if slot == "helmet" else BACK_BONE
		inst.scale = Vector3.ONE if slot == "helmet" else _armor_fit(slot)
		var att := BoneAttachment3D.new()
		att.name = "Armor_" + slot
		att.bone_name = bone
		_skel.add_child(att)
		att.add_child(inst)
		_armor_att[slot] = att
		var mode := GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY if local_view \
			else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		for n in inst.find_children("*", "MeshInstance3D", true, false):
			var mi := n as MeshInstance3D
			mi.cast_shadow = mode
			_meshes.append(mi)


## Under a helmet, hair / hats / caps would poke through the shell: swap the head mesh for a copy whose vertices above
## the brow are pulled inside the canonical skull (HAIR_TUCK, head-bone space). The face below the brow is untouched.
func _tuck_hair(on: bool) -> void:
	var mi := _skel.find_child("head-mesh", true, false) as MeshInstance3D
	if mi == null or _head_bone < 0:
		return
	if not mi.has_meta("untucked"):
		mi.set_meta("untucked", mi.mesh)
	var src: Mesh = mi.get_meta("untucked")
	if not on:
		mi.mesh = src
		return
	if not _tucked.has(src):
		var o := _skel.get_bone_global_rest(_head_bone).origin
		var out := ArrayMesh.new()
		for si in src.get_surface_count():
			var arrays := src.surface_get_arrays(si)
			var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			for i in verts.size():
				verts[i] = tuck_point(verts[i] - o) + o
			arrays[Mesh.ARRAY_VERTEX] = verts
			out.add_surface_from_arrays(src.surface_get_primitive_type(si), arrays, [], {},
				src.surface_get_format(si) & Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS)
			out.surface_set_material(si, src.surface_get_material(si))
		_tucked[src] = out
	mi.mesh = _tucked[src]


## Head-bone-space point moved inside the space every helmet shell leaves free: long hair at the back is pressed
## against the nape (z >= -HAIR_TUCK_Z), and above the brow (y > HAIR_TUCK_Y) everything is pulled inside a
## superellipsoid dome a little smaller than the smallest helmet liner. Face, ears and jaw are not moved.
static func tuck_point(q: Vector3) -> Vector3:
	if q.y > -0.1:
		q.z = maxf(q.z, -HAIR_TUCK_Z)
	if q.y <= HAIR_TUCK_Y:
		return q
	var t := clampf((q.y - HAIR_TUCK_Y) / (HAIR_TUCK_TOP - HAIR_TUCK_Y), 0.0, 1.0)
	q.y = minf(q.y, HAIR_TUCK_TOP)
	var f := maxf(pow(1.0 - pow(t, 2.0), 0.5), 0.05)
	var ax := HAIR_TUCK_X * f
	var az := HAIR_TUCK_Z * f
	var e := pow(absf(q.x) / ax, 2.4) + pow(absf(q.z) / az, 2.4)
	if e > 1.0:
		var k := pow(e, -1.0 / 2.4)
		q.x *= k
		q.z *= k
	return q


## Worn armour ids by slot ({} = none). Used by tests.
func armor_ids() -> Dictionary:
	return _armor_ids.duplicate()


## Per-axis stretch for this body: the armour models fit the canonical skull / torso (ARMOR_HEAD / ARMOR_TORSO, bone
## units); a bigger head (hair, hats) or torso stretches the piece up to ARMOR_FIT_MAX.
func _armor_fit(slot: String) -> Vector3:
	var mesh_name := "head-mesh" if slot == "helmet" else "body-mesh"
	var bone := _head_bone if slot == "helmet" else _torso_bone
	var mi := _skel.find_child(mesh_name, true, false) as MeshInstance3D
	if mi == null or bone < 0:
		return Vector3.ONE
	var origin := _skel.get_bone_global_rest(bone).origin
	var verts: PackedVector3Array = mi.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	var lo := Vector3(INF, INF, INF)
	var hi := -lo
	for v in verts:
		var q := v - origin
		if slot == "helmet":
			if q.y < 0.2:   # above the ears: what the shell must clear
				continue
		elif q.y < 0.0 or q.y > 0.19 or absf(q.x) > 0.2:   # the torso block, not arms / legs
			continue
		lo = Vector3(minf(lo.x, q.x), minf(lo.y, q.y), minf(lo.z, q.z))
		hi = Vector3(maxf(hi.x, q.x), maxf(hi.y, q.y), maxf(hi.z, q.z))
	if lo.x > hi.x:
		return Vector3.ONE
	var ref: AABB = ARMOR_HEAD if slot == "helmet" else ARMOR_TORSO
	var fx := maxf(hi.x, -lo.x) / (ref.size.x * 0.5)
	var fz := maxf(hi.z - ref.get_center().z, ref.get_center().z - lo.z) / (ref.size.z * 0.5)
	var fy := hi.y / ref.end.y
	return Vector3(clampf(fx, 1.0, ARMOR_FIT_MAX), clampf(fy, 1.0, ARMOR_FIT_MAX), clampf(fz, 1.0, ARMOR_FIT_MAX))


func _play(clip: String, blend: float = 0.15) -> void:
	if clip == _clip or _ap == null or not _ap.has_animation(clip):
		return
	_clip = clip
	_ap.play(clip, blend)


## Call once per frame. speed = horizontal m/s (velocity locally, measured on a remote peer).
## lean = -1 (full left) .. +1 (full right): rolls the upper body; the arms and gun follow it.
func animate(delta: float, speed: float, pitch_deg: float, crouching: bool, sprinting: bool, dead: bool, armed: bool,
		lean: float = 0.0) -> void:
	if _ap == null:
		return
	_play(clip_for(speed, crouching, sprinting, dead, armed))
	_ap.advance(delta)
	if dead:
		_place_gun_on_arm()
		return
	# lean: roll the torso about the body's forward axis (Kenney faces +Z, its right is -X, so +angle tips right)
	if _torso_bone >= 0 and absf(lean) > 0.001:
		var roll := Quaternion(Vector3.BACK, deg_to_rad(LEAN_BODY_DEG) * clampf(lean, -1.0, 1.0))
		_skel.set_bone_pose_rotation(_torso_bone, roll * _skel.get_bone_pose_rotation(_torso_bone))
	# aim: tip the head with the (replicated) look pitch, on top of the clip's own pose
	var a := deg_to_rad(clampf(pitch_deg, -MAX_AIM_DEG, MAX_AIM_DEG))
	_skel.set_bone_pose_rotation(_head_bone, _skel.get_bone_pose_rotation(_head_bone) * Quaternion(Vector3.RIGHT, -a))
	if armed and _arm_r >= 0 and _arm_l >= 0:
		var p := SPRINT_CARRY_DEG if sprinting and not crouching else clampf(pitch_deg, -ARM_AIM_DEG, ARM_AIM_DEG)
		_aim_arms(deg_to_rad(p), deg_to_rad(LEAN_BODY_DEG) * clampf(lean, -1.0, 1.0))


## Parents the avatar gun to this body (null = none). animate() places it every frame.
func hold(gun: Node3D) -> void:
	_gun = gun
	if gun == null:
		return
	if gun.get_parent() != null:
		gun.get_parent().remove_child(gun)
	add_child(gun)
	gun.scale = Vector3.ONE * GUN_SCALE


## Upper-body aim, in skeleton space (forward +Z, right -X). Builds a hold frame at the shoulder midpoint turned by
## pitch and lean, puts the grip within the right fist's reach and the left fist on the barrel line, rotates both
## arm bones to point at those targets and places the gun with its barrel along the frame's forward axis.
func _aim_arms(pitch: float, roll: float) -> void:
	var rs := _skel.get_bone_global_pose(_arm_r).origin
	var ls := _skel.get_bone_global_pose(_arm_l).origin
	var pivot := (rs + ls) * 0.5
	var frame := Basis(Vector3.BACK, roll) * Basis(Vector3.RIGHT, -pitch)
	var inv := frame.inverse()
	var rl := inv * (rs - pivot)
	var gx := -GRIP_SIDE
	var gy := -GRIP_DROP
	var gz := rl.z + sqrt(maxf(FIST_REACH * FIST_REACH - (gx - rl.x) * (gx - rl.x) - (gy - rl.y) * (gy - rl.y), 0.0004))
	var grip := pivot + frame * Vector3(gx, gy, gz)
	var fwd := frame * Vector3.BACK
	# left fist: the point on the barrel line (ahead of the grip) at FIST_REACH from the left shoulder
	var d := grip - ls
	var b := d.dot(fwd)
	var disc := b * b - (d.length_squared() - FIST_REACH * FIST_REACH)
	var t := (-b + sqrt(disc)) if disc >= 0.0 else -b
	var fore := grip + fwd * clampf(t, 0.06, 0.3)
	_point_arm(_arm_r, Vector3.LEFT, grip)
	_point_arm(_arm_l, Vector3.RIGHT, fore)
	_place_gun(grip, fwd, frame * Vector3.UP)


## Rotates arm bone `bone` (minimal rotation) so its local `axis` points from the shoulder at `target`.
func _point_arm(bone: int, axis: Vector3, target: Vector3) -> void:
	var g := _skel.get_bone_global_pose(bone)
	var want := target - g.origin
	if want.length_squared() < 1e-6:
		return
	var cur := (g.basis.orthonormalized() * axis).normalized()
	var new_basis := Basis(Quaternion(cur, want.normalized())) * g.basis.orthonormalized()
	var parent := _skel.get_bone_parent(bone)
	var pb := _skel.get_bone_global_pose(parent).basis.orthonormalized() if parent >= 0 else Basis.IDENTITY
	_skel.set_bone_pose_rotation(bone, (pb.inverse() * new_basis).get_rotation_quaternion())


## Places the gun (gun-local -Z = barrel) with its grip at `grip_skel`, pointing along `fwd_skel` (skeleton space).
func _place_gun(grip_skel: Vector3, fwd_skel: Vector3, up_skel: Vector3) -> void:
	if _gun == null or not is_instance_valid(_gun):
		return
	var sx := _skel.global_transform
	var g := to_local(sx * grip_skel)
	var fwd := (to_local(sx * (grip_skel + fwd_skel)) - g).normalized()
	var up := (to_local(sx * (grip_skel + up_skel)) - g).normalized()
	var basis := Basis.looking_at(fwd, up)
	# GunMesh grip is at gun-local z = -0.03, a little below the receiver top: shift so the fist closes on it
	var origin := g - basis * (Vector3(0.0, -0.03, -0.03) * GUN_SCALE)
	_gun.transform = Transform3D(basis.scaled(Vector3.ONE * GUN_SCALE), origin)


## Dead (or unarmed fallback): the gun simply stays at the right fist, along the arm.
func _place_gun_on_arm() -> void:
	if _gun == null or _arm_r < 0:
		return
	var g := _skel.get_bone_global_pose(_arm_r)
	var b := g.basis.orthonormalized()
	var fist := g.origin + b * (Vector3.LEFT * FIST_REACH)
	_place_gun(fist, b * Vector3.BACK, b * Vector3.UP)


## World-space barrel direction of the held gun (zero when none). Used by tests.
func gun_forward() -> Vector3:
	if _gun == null or not is_instance_valid(_gun):
		return Vector3.ZERO
	return (-_gun.global_basis.z).normalized()

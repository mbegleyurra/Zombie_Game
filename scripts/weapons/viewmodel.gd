extends Node3D
## First-person arms and gun animation from the Kuptchi Retro Weapon Pack (assets/kuptchi_weapons).
##
## Local player only: WeaponController attaches it when it has authority (remote peers see the PlayerModel body
## holding the gun instead). Node tree under the controller's ViewModel node:
##   Hands (this) > FovScale > AdsCorrection > FireTame > Holder (turns the pack's +X forward onto -Z) > FP_Arms (skinned)
##     > Arms_Armature/Skeleton3D > GunMount (BoneAttachment3D on hand_item_r) > Gun_<model> > Model (gun FBX)
## The gun's Main bone rides hand_item_r with an identity offset, which is how the pack rigs gun to hands.
## The Hands origin is the eye: the pack's arm clips are authored around a camera bone at the rig origin.
##
## Animation (per gun library baked by tools/kuptchi/bake_anims.gd into assets/kuptchi_weapons/anims):
##   arms: draw on equip, hide on holster, idle (Breathing) / walk / run / crouch cycles, aim_start / aim_end and the
##         aiming cycles while ADS, fire / fire_aim per shot, reload (magazine guns) or reload_start + reload_step per
##         shell + reload_end (shotgun).
##   gun : fire (slide / bolt / pump), reload, reload_step / reload_end, "empty" (M1911 slide locked back), base.
## Both players run in manual mode and are stepped together by advance(), so arm and gun clips stay in sync, and the
## clip speed is set so each clip lasts exactly the WeaponData time the controller's timers use (reload, draw, ADS).
##
## FovScale squeezes the rig along the view axis so it reads as if drawn with VM_FOV while the world camera uses
## its own (wider) FOV; a point on the view axis stays on it, so ADS alignment is unaffected.
## AdsCorrection makes ADS tell the truth: while aiming it moves/turns the rig so the gun's SIGHT LINE (rear sight
## point GunMesh meta "sight_rear" -> front sight tip "sight_front": M4 / Uzi aperture centre, M1911 notch blade tops,
## 870 bead line) lies on the view axis: rear sight, front sight and screen centre are collinear, so the eye looks
## through the aperture / over the notch at the post tip, and WeaponController sends every round to the point under
## the screen centre. Both points follow the gun bones that carry them ("sight_bones"), so a gun clip that moves the
## sights (870 Fire leaves the Main bone a few mm off, M1911 slide) cannot shift the sight picture. The correction is
## recomputed from the live pose every frame except during a fire_aim clip, so recoil still shows.
## FireTame keeps a fire clip from throwing the gun off target: the pack's Remington 870 Fire clip swings the whole
## gun ~43 degrees up while it pumps (muzzle at the top of the screen). While a fire / fire_aim clip plays, the rig is
## turned back about the gripping hand so the gun never turns more than FIRE_MAX_SWING from its pre-shot pose (the
## rest stays as kick) and the hand's own lift is cut to FIRE_LIFT_KEEP; the left hand still racks the pump along the
## gun and the gun's own pump clip plays. Guns whose clips already stay within the limit are untouched.
##
## LeftHandPin: the pack's rifle arms hold the handguard with differently bent left arms in idle_aim and fire_aim (each
## arm bone ~40 degrees apart, hand in nearly the same spot), so a plain cross-fade between them swings the left hand
## ~7 cm up through the gun when a burst ends (and down through it when one starts). While a cross-fade between two
## clips that both hold the gun (GRIP_CLIPS) runs, a two-bone IK keeps the left hand on the straight gun-space path from
## where it was to where the new clip puts it (measured per clip at setup), and blends its orientation the same way.
## In ADS the rifle arms also wrap the left fingers over the top of the handguard (they poke up beside the sights and
## through the rail as soon as the gun settles after a burst): LH_ADS_DROP lowers the left hand that far in gun space,
## faded in with the ADS amount, so it holds the handguard from below.
##
## Revolver (a gun with GunMesh.cylinder_of): the cylinder holds a cartridge per chamber (live / fired case / empty,
## kept in step with the rounds left by sync_rounds), turns one chamber per shot, and the reload is procedural (the
## pistol arms have no revolver clip): over the reload time the gun cants left, the cylinder swings out on its crane,
## the muzzle comes up and the empties drop out (ShotFx casings), the left hand fetches a speedloader and pushes six
## rounds in with the muzzle down, then closes the cylinder and the gun comes back. The gun moves by the ReloadPose
## node (between FireTame and Holder, turned about the gun hand), the left hand by the same two-bone IK as LeftHandPin.
##
## API: static attach(parent, gun, wd) -> Node3D; set_motion(aim, ads_amount, move, sprint, crouch);
##      play_fire(empty_after, interval), play_reload(wd, empty, missing) -> float, play_rack(wd) -> float,
##      play_hide(time) -> float, cancel(), is_playing(), duration(), progress(), style(), advance(delta),
##      set_hands_visible(v), current_arms_anim(), current_gun_anim(), sight_screen_offset(cam) (tests).
## Signal reload_finished (natural end only).
##
## Static guns (GunMesh.QMODELS, Quaternius models) ride the arms of their style's pack gun (GunMesh.style) and have no
## gun clips. A gun whose sight kind (meta "sight_kind") is "scope" shows ScopeView (a full-screen scope picture:
## reticle, black surround) once ADS is nearly complete, and hides the arms while it is up.

signal reload_finished

const SCRIPT_PATH := "res://scripts/weapons/viewmodel.gd"
const ScopeView := preload("res://scripts/weapons/scope_view.gd")
const ShotFx := preload("res://scripts/weapons/shot_fx.gd")
const ARMS_SCENE := "res://assets/kuptchi_weapons/FP_Arms/FP_Arms.fbx"
const ARMS_TEX := "res://assets/kuptchi_weapons/FP_Arms/FPS_Arms_Albedo.png"
const ANIM_DIR := "res://assets/kuptchi_weapons/anims/"
const MOUNT_BONE := "hand_item_r"
const CAMERA_BONE := "camera"  ## the pack's eye; draw / hide / reload clips move it, so the rig is re-seated on it every frame
const VM_FOV := 60.0          ## vertical FOV the arms are drawn with (the pack's rigs suit a ~60 degree view)
const BLEND := 0.15           ## cross-fade between locomotion cycles
const MIN_DURATION := 0.05
const MOVE_ON := 0.12         ## speed ratio above which the walk cycle plays
const FIRE_MAX_SWING := deg_to_rad(6.0)   ## most a fire clip may turn the gun away from its pre-shot pose
const FIRE_LIFT_KEEP := 0.35  ## (unused alias kept for tests) share of the hand lift kept
const FIRE_LIFT_KEEP_EYE := 0.6   ## share of the hand's shove (after turning back about the eye) that is kept

var _gun: Node3D
var _model: Node3D
var _wd: WeaponData
var _fov: Node3D
var _corr: Node3D
var _tame: Node3D
var _holder: Node3D
var _arms: Node3D
var _skel: Skeleton3D
var _mount: BoneAttachment3D
var _ap: AnimationPlayer
var _gap: AnimationPlayer
var _bone_mount: int = -1
var _bone_cam: int = -1
var _skel_xf: Transform3D = Transform3D.IDENTITY   ## skeleton space -> FP_Arms root space
var _cam_ref: Transform3D = Transform3D.IDENTITY   ## camera bone at rest, FP_Arms root space
var _sight_front: Vector3 = Vector3.ZERO
var _sight_rear: Vector3 = Vector3.ZERO
var _sight_dir: Vector3 = Vector3.RIGHT   ## sight line direction in Model space (pack +X = bore)
var _gskel: Skeleton3D                    ## the gun's own skeleton (moving parts)
var _gskel_xf: Transform3D = Transform3D.IDENTITY   ## gun skeleton space -> Model space
var _sight_bone: PackedInt32Array = PackedInt32Array([-1, -1])   ## gun bones carrying [front, rear]

var _one: String = ""            ## arms one-shot clip playing ("" = locomotion)
var _one_t: float = 0.0
var _one_len: float = 0.0
var _seq: Array = []             ## queued one-shots: [arms clip, gun clip, seconds]
var _reloading: bool = false
var _hiding: bool = false
var _dur: float = 0.0            ## total length of the running reload / rack
var _t: float = 0.0              ## time into it
var _gun_empty: bool = false     ## M1911: slide locked back after the last round
var _aim_target: bool = false
var _aim_on: bool = false
var _ads: float = 0.0
var _move: float = 0.0
var _sprint: bool = false
var _crouch: bool = false
var _corr_xf: Transform3D = Transform3D.IDENTITY
var _cam_fov: float = 75.0
var _rest_q: Quaternion = Quaternion.IDENTITY   ## gun orientation (FireTame space) just before the current shot
var _rest_pos: Vector3 = Vector3.ZERO   ## gripping hand position then
var _rest_set: bool = false
var fire_swing_max: float = 0.0         ## tests: largest gun rotation (rad) from the pre-shot pose seen during fire clips
var _scope: Control                     ## ScopeView for "scope" sights (null for iron sights)
const SCOPE_ON := 0.92                  ## ADS amount above which the scope picture replaces the gun
## Clips in which the left hand holds the gun (a cross-fade between two of them keeps the hand on the gun).
const GRIP_CLIPS := ["idle", "idle_aim", "walk", "walk_aim", "fire", "fire_aim", "aim_start", "aim_end", "idle_crouch",
	"walk_crouch"]
var _lh := [-1, -1, -1]                 ## upperArm_l, lowerArm_l, hand_l
var _rh := [-1, -1, -1]                 ## upperArm_r, lowerArm_r, hand_r
var _lh_ref := {}                       ## clip -> hand_l pose in hand_item_r space at the clip's start
var _lh_from: Transform3D = Transform3D.IDENTITY   ## hand_l (hand_item_r space) when the running cross-fade began
var _lh_to: String = ""                 ## clip the running cross-fade goes to ("" = none)
var _lh_t: float = 0.0
var _lh_len: float = 0.0
var lh_pin_frames: int = 0              ## tests: frames the pin corrected
var _lh_drop_now: float = 0.0           ## ADS drop applied to the left hand on the last frame (m)
var ik_reach: float = 0.0               ## tests / tuning: last IK target distance / arm length
## Metres the left hand drops (gun space) at full ADS, by GunMesh model: the rifle arms' aim grip is too high on these.
const LH_ADS_DROP := {"rifle": 0.03, "akm": 0.032, "rem700": 0.03}   # "rifle" = the M4
var _rpose: Node3D                      ## ReloadPose (procedural reloads move the gun + arms here)
var _cyl: Node3D                        ## revolver Cylinder (GunMesh.cylinder_of) or null
var _crane: Node3D
var _ch: PackedInt32Array = PackedInt32Array()   ## chamber states: 0 empty, 1 live, 2 fired case
var _cyl_step: int = 0                  ## chambers turned since setup: chamber (_cyl_step % n) is under the hammer
var _cyl_turn: float = 0.0              ## shown turn (rad), eases towards the target
var _proc: bool = false                 ## a procedural (revolver) reload is running
var _proc_missing: int = 0
var _proc_events: Dictionary = {}       ## one-off events of the running procedural reload that fired
var _loader: Node3D                     ## speedloader shown while loading
var _lh_on_gun: Transform3D = Transform3D.IDENTITY   ## pistol grip: left hand in hand_item_r space (idle start)
const CRANE_OPEN := 1.35                ## rad the crane swings the cylinder out to the left
const REV_CANT := 0.5                   ## rad the gun cants left (top to the left) for the reload
const REV_UP := 0.9                     ## rad muzzle up for the ejection
const REV_DOWN := 0.35                  ## rad muzzle down for loading
const REV_SHIFT := Vector3(-0.04, 0.07, 0.06)   ## gun brought in front of the chest (eye space) for the reload
const REV_LOAD_LIFT := Vector3(-0.02, 0.02, 0.0)  ## and up a bit more while loading (muzzle down)


# ------------------------------------------------------------------ public API

## Builds the arms under `parent`, mounts `gun` (from GunMesh.build) on the right hand and plays the draw clip.
static func attach(parent: Node3D, gun: Node3D, wd: WeaponData) -> Node3D:
	var vm: Node3D = (load(SCRIPT_PATH) as GDScript).new()
	parent.add_child(vm)
	vm.call("_setup", gun, wd)
	return vm


## Called every frame by WeaponController before advance().
func set_motion(aim: bool, ads_amount: float, move: float, sprint: bool, crouch: bool) -> void:
	_aim_target = aim
	_ads = clampf(ads_amount, 0.0, 1.0)
	_move = move
	_sprint = sprint
	_crouch = crouch


## A shot: arms fire / fire_aim from the start, the gun's own fire clip fitted into the shot interval.
## empty_after = the last round went (M1911 slide stays back).
func play_fire(empty_after: bool = false, interval: float = 0.2) -> void:
	if _hiding:
		return
	if _reloading:
		cancel()
	var clip := "fire_aim" if _aim_on and _has("fire_aim") else "fire"
	_start_one(clip, "", _clip_len(clip))
	if _cyl != null and _ch.size() > 0:
		_ch[_cyl_step % _ch.size()] = 2   # the chamber under the hammer fired; the next one turns up
		_cyl_step += 1
		_show_chambers()
	if _ghas("fire"):
		var glen := _gclip_len("fire")
		_gplay("fire", maxf(1.0, glen / maxf(interval, 0.02)))
	_gun_empty = empty_after and _ghas("empty")
	if _gun_empty:
		_gap.queue("empty")


## Starts the reload animation; returns its duration (WeaponData.reload_time).
## empty = nothing chambered, missing = shells a tube gun will load.
func play_reload(wd: WeaponData, empty: bool, missing: int) -> float:
	_clear_one()
	_seq.clear()
	if _cyl != null and not wd.per_round_reload:
		_dur = maxf(wd.reload_time(empty), MIN_DURATION)
		_proc = true
		_proc_missing = maxi(missing, 0)
		_proc_events.clear()
		_reloading = true
		_t = 0.0
		return _dur
	if wd.per_round_reload:
		var n := maxi(missing, 0)
		if wd.reload_start_time > 0.0:
			_seq.append(["reload_start", "", wd.reload_start_time])
		for _i in range(n):
			_seq.append(["reload_step", "reload_step", wd.round_time])
		_seq.append(["reload_end", "reload_end", wd.chamber_time if empty else wd.reload_end_time])
		_dur = wd.reload_time(empty, n)
	else:
		_dur = maxf(wd.reload_time(empty), MIN_DURATION)
		var gclip := "reload" if empty or not _ghas("reload_tac") else "reload_tac"
		_seq.append(["reload", gclip, _dur])
	_reloading = true
	_t = 0.0
	_next_one()
	return _dur


## Only the pump / charge motion (a tube gun chambering after an interrupted reload).
func play_rack(wd: WeaponData) -> float:
	_clear_one()
	_seq.clear()
	_dur = maxf(wd.chamber_time, MIN_DURATION)
	_seq.append(["reload_end", "reload_end", _dur])
	_reloading = true
	_t = 0.0
	_next_one()
	return _dur


## Holster: the hide clip over `time` seconds; the arms stay down afterwards. Returns the time.
func play_hide(time: float) -> float:
	_clear_one()
	_seq.clear()
	_reloading = false
	_hiding = true
	_start_one("hide", "", maxf(time, MIN_DURATION))
	return time


## Stops a reload / rack at once and blends back to the gun's idle. Safe when idle.
func cancel() -> void:
	var was := _reloading
	_seq.clear()
	_reloading = false
	if _proc:
		_end_proc()
	if _one != "" and _one != "draw" and _one != "hide":
		_clear_one()
	if was:
		_gplay("empty" if _gun_empty else "base", 1.0)


func is_playing() -> bool:
	return _reloading


func duration() -> float:
	return _dur


func progress() -> float:
	return clampf(_t / _dur, 0.0, 1.0) if _reloading and _dur > 0.0 else 0.0


## "pistol", "smg", "rifle" or "shotgun": the pack gun these arms are animated for.
func style() -> String:
	return GunMesh.style(_wd.model) if _wd != null else ""


func set_hands_visible(v: bool) -> void:
	visible = v


func current_arms_anim() -> String:
	return str(_ap.current_animation) if _ap != null else ""


func current_gun_anim() -> String:
	return str(_gap.current_animation) if _gap != null else ""


func arms_root() -> Node3D:
	return _arms


func gun() -> Node3D:
	return _gun


## Screen-pixel offset of the front-sight tip (px) and rear sight point (rear_px) from the viewport centre, and the
## angle (degrees) between the sight line and the camera's view axis. Used by tests to prove ADS alignment.
func sight_screen_offset(cam: Camera3D) -> Dictionary:
	var pts := sight_points_global()
	var f: Vector3 = pts["front"]
	var r: Vector3 = pts["rear"]
	var d := (f - r).normalized()
	var vs := cam.get_viewport().get_visible_rect().size
	return {"px": cam.unproject_position(f) - vs * 0.5, "rear_px": cam.unproject_position(r) - vs * 0.5,
		"angle": rad_to_deg(d.angle_to(-cam.global_transform.basis.z)), "behind": cam.is_position_behind(f)}


## World positions of the front sight tip and the rear sight point as the gun is posed right now.
func sight_points_global() -> Dictionary:
	var lp := _sight_points_model()
	return {"front": _model.global_transform * lp[0], "rear": _model.global_transform * lp[1]}


## [front, rear] sight points in Model space, moved with the gun bones that carry them (their pose vs. rest).
func _sight_points_model() -> Array:
	var out := [_sight_front, _sight_rear]
	if _gskel == null:
		return out
	for i in 2:
		var b := _sight_bone[i]
		if b >= 0:
			var delta := _gskel_xf * _gskel.get_bone_global_pose(b) * _gskel.get_bone_global_rest(b).affine_inverse() * _gskel_xf.affine_inverse()
			out[i] = delta * (out[i] as Vector3)
	return out


## Steps both animation players and the clip state machine. _process calls this; tests call it directly.
func advance(delta: float) -> void:
	if _ap == null:
		return
	if _reloading:
		_t += delta
		if _proc and _t >= _dur:
			_end_proc()
			_reloading = false
			reload_finished.emit()
	if _one != "":
		_one_t += delta
		if _one_t >= _one_len and not (_one == "hide" and _hiding):
			if not _seq.is_empty():
				_next_one()
			else:
				var was_reload := _reloading
				_clear_one()
				if was_reload:
					_reloading = false
					_gun_empty = false   # the reload (or rack) ends with a round chambered: slide forward
					_gplay("base", 1.0)
					reload_finished.emit()
	if _one == "" and not _hiding:
		if _aim_on != _aim_target:
			_aim_on = _aim_target
			var tr := "aim_start" if _aim_on else "aim_end"
			if _has(tr):
				var t := _wd.ads_time if _wd != null else 0.2
				_start_one(tr, "", maxf(t, MIN_DURATION))
		if _one == "":
			var base := _base_clip()
			if str(_ap.current_animation) != base:
				_xfade(base, BLEND)
	_ap.advance(delta)
	_gap.advance(delta)
	_pin_left_hand(delta)
	_seat_on_camera()
	_update_cylinder(delta)
	_update_tame()
	_update_correction()
	_update_fov()
	_update_scope()


func _process(delta: float) -> void:
	advance(delta)


# ------------------------------------------------------------------ setup

func _setup(gun: Node3D, wd: WeaponData) -> void:
	name = "Hands"
	_wd = wd
	_gun = gun
	_model = gun.get_node_or_null("Model") as Node3D
	_sight_front = gun.get_meta("sight_front", Vector3.ZERO)
	_sight_dir = gun.get_meta("sight_dir", Vector3.RIGHT)
	_sight_rear = gun.get_meta("sight_rear", _sight_front - _sight_dir * 0.2)
	if _model != null:
		_gskel = _model.find_child("Skeleton3D", true, false) as Skeleton3D
	if _gskel != null:
		_gskel_xf = Transform3D.IDENTITY
		var gc: Node = _gskel
		while gc != null and gc != _model:
			if gc is Node3D:
				_gskel_xf = (gc as Node3D).transform * _gskel_xf
			gc = gc.get_parent()
		var names: Array = gun.get_meta("sight_bones", ["", ""])
		for i in 2:
			_sight_bone[i] = _gskel.find_bone(str(names[i])) if i < names.size() and str(names[i]) != "" else -1
	_fov = Node3D.new()
	_fov.name = "FovScale"
	add_child(_fov)
	_corr = Node3D.new()
	_corr.name = "AdsCorrection"
	_fov.add_child(_corr)
	_tame = Node3D.new()
	_tame.name = "FireTame"
	_corr.add_child(_tame)
	_rpose = Node3D.new()
	_rpose.name = "ReloadPose"
	_tame.add_child(_rpose)
	_holder = Node3D.new()
	_holder.name = "Holder"
	_holder.rotation.y = PI * 0.5
	_rpose.add_child(_holder)
	_arms = (load(ARMS_SCENE) as PackedScene).instantiate() as Node3D
	_holder.add_child(_arms)
	_apply_arms_material(_arms, arms_material())
	_skel = _arms.find_child("Skeleton3D", true, false) as Skeleton3D
	_bone_mount = _skel.find_bone(MOUNT_BONE)
	_bone_cam = _skel.find_bone(CAMERA_BONE)
	_skel_xf = Transform3D.IDENTITY
	var cur: Node = _skel
	while cur != null and cur != _arms:
		if cur is Node3D:
			_skel_xf = (cur as Node3D).transform * _skel_xf
		cur = cur.get_parent()
	_cam_ref = _skel_xf * _skel.get_bone_global_rest(_bone_cam) if _bone_cam >= 0 else Transform3D.IDENTITY
	_mount = BoneAttachment3D.new()
	_mount.name = "GunMount"
	_mount.bone_name = MOUNT_BONE
	_skel.add_child(_mount)
	if gun.get_parent() != null:
		gun.get_parent().remove_child(gun)
	_mount.add_child(gun)
	if _model != null:
		gun.transform = _model.transform.affine_inverse()
	_no_shadow(_arms)
	_ap = AnimationPlayer.new()
	_ap.name = "ArmsAnim"
	_arms.add_child(_ap)
	_ap.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	_ap.add_animation_library("", load(ANIM_DIR + "arms_%s.res" % GunMesh.style(wd.model)) as AnimationLibrary)
	_gap = AnimationPlayer.new()
	_gap.name = "GunAnim"
	(_model if _model != null else gun).add_child(_gap)
	_gap.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	_gap.add_animation_library("", _gun_library(wd.model))
	_gplay("base", 1.0)
	_measure_grips()
	_cyl = GunMesh.cylinder_of(gun)
	if _cyl != null:
		_crane = _cyl.get_parent() as Node3D
		var n := int((_model.get_meta("cylinder") as Dictionary)["chambers"])
		_ch.resize(n)
		_ch.fill(1)
		_show_chambers()
		_lh_on_gun = _lh_ref.get("idle", Transform3D.IDENTITY)
	_ap.play(_base_clip())
	_start_one("draw", "", maxf(wd.draw_time, MIN_DURATION))
	if str(gun.get_meta("sight_kind", "")) == "scope":
		_scope = ScopeView.make()
		var layer := CanvasLayer.new()
		layer.name = "ScopeLayer"
		layer.layer = -1   # under the HUD, over the world
		add_child(layer)
		layer.add_child(_scope)
	advance(0.0)
	set_process(true)


## The gun's clip library, plus "reload_tac" for the M1911: the reload without the slide release (a round is
## still chambered, so the slide never locked back).
static func _gun_library(model: String) -> AnimationLibrary:
	if GunMesh.is_static(model):
		return AnimationLibrary.new()   # nothing on a static gun moves
	var lib := load(ANIM_DIR + "gun_%s.res" % model) as AnimationLibrary
	if lib.has_animation("empty") and lib.has_animation("reload") and not lib.has_animation("reload_tac"):
		var a := lib.get_animation("reload").duplicate(true) as Animation
		var base := lib.get_animation("base")
		for ti in range(a.get_track_count() - 1, -1, -1):
			var p := str(a.track_get_path(ti))
			if p.ends_with(":Slide") and a.track_get_type(ti) == Animation.TYPE_POSITION_3D:
				var bt := base.find_track(a.track_get_path(ti), Animation.TYPE_POSITION_3D)
				var v: Vector3 = base.track_get_key_value(bt, 0) if bt >= 0 else a.track_get_key_value(ti, a.track_get_key_count(ti) - 1)
				a.remove_track(ti)
				var nt := a.add_track(Animation.TYPE_POSITION_3D)
				a.track_set_path(nt, NodePath(p))
				a.position_track_insert_key(nt, 0.0, v)
		lib.add_animation("reload_tac", a)
	return lib


## The pack-look skin material plus a faint self-lit copy of the albedo: in shade (back of the hands to the sun, under
## a roof, at dusk) the arms otherwise drop to a dark blue-grey from the sky ambient. Stays skin-toned, never glows.
const ARMS_SELF_LIT := 0.55
static func arms_material() -> StandardMaterial3D:
	var m := GunMesh.material(ARMS_TEX).duplicate() as StandardMaterial3D
	m.metallic = 0.0
	m.emission_enabled = true
	m.emission = Color(1, 1, 1)
	m.emission_texture = m.albedo_texture
	m.emission_energy_multiplier = ARMS_SELF_LIT
	m.emission_operator = BaseMaterial3D.EMISSION_OP_MULTIPLY
	return m


func _apply_arms_material(n: Node, m: Material) -> void:
	if n is MeshInstance3D:
		(n as MeshInstance3D).material_override = m
	for c in n.get_children():
		_apply_arms_material(c, m)


func _no_shadow(n: Node) -> void:
	if n is GeometryInstance3D:
		(n as GeometryInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for c in n.get_children():
		_no_shadow(c)


# ------------------------------------------------------------------ clips

func _has(clip: String) -> bool:
	return _ap != null and _ap.has_animation(clip)


func _ghas(clip: String) -> bool:
	return _gap != null and _gap.has_animation(clip)


func _clip_len(clip: String) -> float:
	return _ap.get_animation(clip).length if _has(clip) else 0.0


func _gclip_len(clip: String) -> float:
	return _gap.get_animation(clip).length if _ghas(clip) else 0.0


## Locomotion cycle for the current motion state.
func _base_clip() -> String:
	var moving := _move > MOVE_ON
	var c := "idle"
	if _aim_on:
		c = "walk_aim" if moving else "idle_aim"
	elif _sprint and moving:
		c = "run"
	elif _crouch:
		c = "walk_crouch" if moving else "idle_crouch"
	elif moving:
		c = "walk"
	return c if _has(c) else "idle"


## Plays arms clip `clip` (and gun clip `gclip`) so that it lasts `seconds`.
func _start_one(clip: String, gclip: String, seconds: float) -> void:
	if not _has(clip):
		_one = ""
		return
	var speed := _clip_len(clip) / maxf(seconds, MIN_DURATION)
	_one = clip
	_one_t = 0.0
	_one_len = seconds
	if str(_ap.current_animation) == clip:
		_ap.seek(0.0, true)
		_ap.speed_scale = speed
	else:
		_xfade(clip, 0.06)
		_ap.speed_scale = speed
	if gclip != "" and _ghas(gclip):
		_gplay(gclip, speed)


func _next_one() -> void:
	var s: Array = _seq.pop_front()
	_start_one(str(s[0]), str(s[1]), float(s[2]))
	if _one == "" and not _seq.is_empty():
		_next_one()


func _clear_one() -> void:
	_one = ""
	_one_t = 0.0
	_ap.speed_scale = 1.0


func _gplay(clip: String, speed: float) -> void:
	if not _ghas(clip):
		return
	_gap.clear_queue()
	_gap.speed_scale = speed
	if str(_gap.current_animation) == clip:
		_gap.seek(0.0, true)
	else:
		_gap.play(clip, 0.0)


# ------------------------------------------------------------------ ADS truth + FOV

## The clips that move the pack's camera bone (draw, hide, reloads) are authored as "the view follows the camera
## bone": keep that bone on the eye by moving the arms by the inverse of its motion.
func _seat_on_camera() -> void:
	if _bone_cam < 0:
		return
	var k := _skel_xf * _skel.get_bone_global_pose(_bone_cam)
	_arms.transform = _cam_ref * k.affine_inverse()


## Pose of the gun Model in AdsCorrection space (the hand bone pose read straight from the skeleton).
func _model_in_corr() -> Transform3D:
	return _tame.transform * _model_in_tame()


## Pose of the gun Model in FireTame space (before the fire-clip taming).
func _model_in_tame() -> Transform3D:
	return _rpose.transform * _holder.transform * _arms.transform * _skel_xf * _skel.get_bone_global_pose(_bone_mount)


## Bore direction (FireTame space) of the gun as the clips pose it right now.
func bore_dir_untamed() -> Vector3:
	return (_model_in_tame().basis * _sight_dir).normalized()


## Fire clips: turn the rig back about the gripping hand so the gun never turns more than FIRE_MAX_SWING away from its
## pre-shot orientation (any axis: pitch, yaw or roll), and pull the hand most of the way back for clips that swing past
## the limit. Outside fire clips it records the pre-shot pose.
func _update_tame() -> void:
	var m := _model_in_tame()
	var q := m.basis.get_rotation_quaternion()
	var firing := _one == "fire" or _one == "fire_aim"
	if not firing or not _rest_set:
		_rest_q = q
		_rest_pos = m.origin
		_rest_set = true
		_tame.transform = Transform3D.IDENTITY
		return
	var ang := _rest_q.angle_to(q)
	var b := Basis.IDENTITY
	if ang > FIRE_MAX_SWING:
		b = Basis(_rest_q.slerp(q, FIRE_MAX_SWING / ang) * q.inverse())
	# turned about the eye (this space's origin), so the shoulders stay put at the screen edges; then the gripping hand
	# is pulled part of the way back towards where it was before the shot
	var piv := b * m.origin
	var over := clampf((ang - FIRE_MAX_SWING) / FIRE_MAX_SWING, 0.0, 1.0)
	var keep := _rest_pos + (piv - _rest_pos) * lerpf(1.0, FIRE_LIFT_KEEP_EYE, over)
	_tame.transform = Transform3D(b, keep - piv)
	fire_swing_max = maxf(fire_swing_max, _rest_q.angle_to((b * m.basis).get_rotation_quaternion()))


func _update_correction() -> void:
	var w := _ads * _ads * (3.0 - 2.0 * _ads)
	if w <= 0.0001:
		_corr.transform = Transform3D.IDENTITY
		return
	if _one != "fire_aim" or _corr_xf == Transform3D.IDENTITY:
		var m := _model_in_corr()
		var pts := _sight_points_model()
		var f := m * (pts[0] as Vector3)
		var d := (m.basis * ((pts[0] as Vector3) - (pts[1] as Vector3))).normalized()
		# shortest arc d -> FORWARD (Quaternion(d, FORWARD) snaps sub-0.03 degree turns to identity, which left the
		# Uzi's aperture 0.6 px off the centre)
		var ax := d.cross(Vector3.FORWARD)
		var b := Basis.IDENTITY
		if ax.length() > 1e-9 and d.dot(Vector3.FORWARD) > -0.99:
			b = Basis(ax.normalized(), atan2(ax.length(), d.dot(Vector3.FORWARD)))
		var f2 := b * f
		_corr_xf = Transform3D(b, Vector3(-f2.x, -f2.y, 0.0))
	_corr.transform = Transform3D.IDENTITY.interpolate_with(_corr_xf, w)


func _update_fov() -> void:
	var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
	if cam != null:
		_cam_fov = cam.fov
	var s := tan(deg_to_rad(VM_FOV) * 0.5) / tan(deg_to_rad(clampf(_cam_fov, 10.0, 150.0)) * 0.5)
	_fov.scale = Vector3(1.0, 1.0, s)


## Scoped guns: the scope picture is up once the rifle is (nearly) at the eye; the arms and gun hide behind it.
func _update_scope() -> void:
	if _scope == null:
		return
	var on := _ads >= SCOPE_ON and _one != "draw" and _one != "hide" and not _reloading
	_scope.visible = on
	_fov.visible = not on


## True while the scope picture is shown (tests).
func scope_up() -> bool:
	return _scope != null and _scope.visible


# ------------------------------------------------------------------ left hand pin (cross-fades)

## Records, for every grip clip, where the left hand sits on the gun (hand_l in hand_item_r space) at the clip's start.
func _measure_grips() -> void:
	_lh = [_skel.find_bone("upperArm_l"), _skel.find_bone("lowerArm_l"), _skel.find_bone("hand_l")]
	_rh = [_skel.find_bone("upperArm_r"), _skel.find_bone("lowerArm_r"), _skel.find_bone("hand_r")]
	if _lh.has(-1) or _bone_mount < 0:
		return
	for c in GRIP_CLIPS:
		if _has(c):
			_ap.play(c, 0.0)
			_ap.seek(0.0, true)
			_lh_ref[c] = _lh_in_mount()
	_ap.stop()


func _lh_in_mount() -> Transform3D:
	return _skel.get_bone_global_pose(_bone_mount).affine_inverse() * _skel.get_bone_global_pose(_lh[2])


## Starts a cross-fade of the arms to `clip` over `blend` s and arms the left-hand pin when both ends hold the gun.
func _xfade(clip: String, blend: float) -> void:
	var from := str(_ap.current_animation)
	_lh_to = ""
	if blend > 0.0 and from in GRIP_CLIPS and clip in GRIP_CLIPS and _lh_ref.has(clip) and not _lh.has(-1):
		_lh_from = _lh_in_mount()
		_lh_from.origin.y += _lh_drop_now   # the clip's own pose (the ADS drop is added again after the blend)
		_lh_to = clip
		_lh_t = 0.0
		_lh_len = blend
	_ap.play(clip, blend)


## During a grip-to-grip cross-fade: two-bone IK of the left arm onto the blended gun-space hand pose; in ADS the hand
## then drops by LH_ADS_DROP.
func _pin_left_hand(delta: float) -> void:
	_pin_blend(delta)
	_lh_drop_now = 0.0
	var drop := float(LH_ADS_DROP.get(_wd.model if _wd != null else "", 0.0))
	var w := _ads * _ads * (3.0 - 2.0 * _ads)
	if drop <= 0.0 or w <= 0.001 or _lh.has(-1) or _reloading or not (str(_ap.current_animation) in GRIP_CLIPS):
		return
	var mount := _skel.get_bone_global_pose(_bone_mount)
	var cur := _lh_in_mount()
	_lh_drop_now = drop * w
	_two_bone_ik(mount * Transform3D(cur.basis, cur.origin + Vector3(0.0, -_lh_drop_now, 0.0)))


func _pin_blend(delta: float) -> void:
	if _lh_to == "":
		return
	if str(_ap.current_animation) != _lh_to:
		_lh_to = ""
		return
	_lh_t += delta
	var w := clampf(_lh_t / maxf(_lh_len, 0.001), 0.0, 1.0)
	if w >= 1.0:
		_lh_to = ""
		return
	var mount := _skel.get_bone_global_pose(_bone_mount)
	var want: Transform3D = mount * _lh_from.interpolate_with(_lh_ref[_lh_to], w)
	_two_bone_ik(want)
	lh_pin_frames += 1


## Bends upperArm_l / lowerArm_l (keeping their bend plane) so hand_l reaches `want` (skeleton space), then sets the
## hand's orientation to want's.
func _two_bone_ik(want: Transform3D, pole_hint: Vector3 = Vector3.ZERO, chain: Array = []) -> void:
	if chain.is_empty():
		chain = _lh
	var u: int = chain[0]
	var l: int = chain[1]
	var h: int = chain[2]
	var ug := _skel.get_bone_global_pose(u)
	var lg := _skel.get_bone_global_pose(l)
	var hg := _skel.get_bone_global_pose(h)
	var sp := ug.origin
	var a := lg.origin.distance_to(sp)
	var b := hg.origin.distance_to(lg.origin)
	var to_t := want.origin - sp
	ik_reach = to_t.length() / (a + b)
	var d := clampf(to_t.length(), absf(a - b) + 0.001, a + b - 0.001)
	var dir := to_t.normalized()
	var pole := (lg.origin - sp) - dir * (lg.origin - sp).dot(dir)
	if pole_hint != Vector3.ZERO:
		pole = pole_hint - dir * pole_hint.dot(dir)
	if pole.length() < 1e-5:
		pole = (hg.basis * Vector3.UP).normalized()
	pole = pole.normalized()
	var cos_a := clampf((a * a + d * d - b * b) / (2.0 * a * d), -1.0, 1.0)
	var elbow := sp + dir * (cos_a * a) + pole * (sqrt(1.0 - cos_a * cos_a) * a)
	var tgt := sp + dir * d
	# upper arm: turn its bone so the elbow lands at `elbow`
	var q1 := _arc((lg.origin - sp).normalized(), (elbow - sp).normalized())
	var ug2 := Transform3D(Basis(q1) * ug.basis.orthonormalized(), sp)
	var upar := _skel.get_bone_parent(u)
	var upg := _skel.get_bone_global_pose(upar) if upar >= 0 else Transform3D.IDENTITY
	_skel.set_bone_pose_rotation(u, (upg.basis.orthonormalized().inverse() * ug2.basis).get_rotation_quaternion())
	# lower arm: its old child vector, carried by q1, turned onto the target
	var lg_after := Transform3D(Basis(q1) * lg.basis.orthonormalized(), elbow)
	var v := (Basis(q1) * (hg.origin - lg.origin)).normalized()
	var q2 := _arc(v, (tgt - elbow).normalized())
	var lg2 := Basis(q2) * lg_after.basis
	_skel.set_bone_pose_rotation(l, (ug2.basis.inverse() * lg2).get_rotation_quaternion())
	# hand orientation
	_skel.set_bone_pose_rotation(h, (lg2.inverse() * want.basis.orthonormalized()).get_rotation_quaternion())


static func _arc(f: Vector3, t: Vector3) -> Quaternion:
	var ax := f.cross(t)
	if ax.length() < 1e-7:
		return Quaternion.IDENTITY
	return Quaternion(ax.normalized(), atan2(ax.length(), f.dot(t)))


# ------------------------------------------------------------------ revolver: cylinder + procedural reload

## Rounds left in the gun (WeaponController, every frame): outside a reload the chambers are rebuilt when they disagree
## (equip, ammo added elsewhere): `live` live rounds from the chamber under the hammer on, fired cases after them.
func sync_rounds(live: int) -> void:
	if _cyl == null or _proc or _ch.is_empty():
		return
	var have := 0
	for c in _ch:
		have += 1 if c == 1 else 0
	if have == live:
		return
	var n := _ch.size()
	for j in n:
		_ch[(_cyl_step + j) % n] = 1 if j < live else 2
	_show_chambers()


## Chamber states (tests): 0 empty, 1 live, 2 fired, indexed by chamber.
func chambers() -> PackedInt32Array:
	return _ch


func _show_chambers() -> void:
	var rounds := _cyl.get_node("Rounds")
	for i in _ch.size():
		GunMesh.set_chamber(rounds.get_child(i) as Node3D, _ch[i])


func _end_proc() -> void:
	_proc = false
	_rpose.transform = Transform3D.IDENTITY
	if _crane != null:
		_crane.rotation.x = 0.0
	if _loader != null:
		_loader.visible = false


static func _k(u: float, a: float, b: float) -> float:
	var x := clampf((u - a) / (b - a), 0.0, 1.0)
	return x * x * (3.0 - 2.0 * x)


## Cylinder turn (eased, a click per shot) and, during a revolver reload, the whole procedural sequence.
func _update_cylinder(delta: float) -> void:
	if _cyl == null:
		return
	var target := -float(_cyl_step) * TAU / float(maxi(_ch.size(), 1))
	_cyl_turn = move_toward(_cyl_turn, target, delta * 14.0)
	_cyl.rotation.x = GunMesh.CYL_PHASE + _cyl_turn
	if not _proc:
		return
	var u := clampf(_t / maxf(_dur, 0.001), 0.0, 1.0)
	# --- the gun: cant left, cylinder out, muzzle up (eject), muzzle down (load), close, back
	var hold := _k(u, 0.0, 0.12) - _k(u, 0.86, 1.0)
	var open := _k(u, 0.08, 0.2) - _k(u, 0.78, 0.88)
	var pitch := REV_UP * (_k(u, 0.2, 0.3) - _k(u, 0.36, 0.46)) - REV_DOWN * (_k(u, 0.42, 0.52) - _k(u, 0.74, 0.84))
	_crane.rotation.x = -CRANE_OPEN * open
	var eye := _holder.transform * _arms.transform * _skel_xf   # skeleton space -> eye (FireTame) space
	var m0 := _skel.get_bone_global_pose(_bone_mount)
	var piv := (eye * m0).origin
	var load_k := _k(u, 0.42, 0.52) - _k(u, 0.74, 0.84)
	# less cant while loading: canted and muzzle down together swing the gun arm across the screen
	var rot := Basis(Vector3(0, 0, 1), REV_CANT * (hold - 0.7 * load_k)) * Basis(Vector3(1, 0, 0), pitch)
	var shift := REV_SHIFT * hold + REV_LOAD_LIFT * load_k
	# the gun hand carries the gun there (right-arm IK), so the shoulders stay where they are and the left hand can
	# reach the cylinder
	var move := eye.affine_inverse() * Transform3D(rot, piv + shift - rot * piv) * eye
	if not _rh.has(-1):
		var hr := _skel.get_bone_global_pose(_rh[2])
		var rpole := eye.basis.inverse() * Vector3(0.6, -1.0, 0.2)
		_two_bone_ik(move * hr, rpole.normalized(), _rh)
	# --- empties out (muzzle up), rounds in (speedloader)
	if u >= 0.3 and not _proc_events.has("eject"):
		_proc_events["eject"] = true
		_eject_empties()
	if u >= 0.55 and u < 0.7:
		_show_loader(_k(u, 0.55, 0.64))
	elif _loader != null:
		_loader.visible = false
	if u >= 0.645 and not _proc_events.has("load"):
		_proc_events["load"] = true
		var left := _proc_missing
		for i in _ch.size():
			if _ch[i] != 1 and left > 0:
				_ch[i] = 1
				left -= 1
		_show_chambers()
	# --- left hand: grip -> cylinder (open) -> down to the belt -> speedloader at the cylinder -> close -> grip
	if _lh.has(-1):
		return
	var mount := _skel.get_bone_global_pose(_bone_mount)
	var g2m := _gun.transform * _model.transform   # Model space -> hand_item_r space
	# (crane space: the crane swings, the cylinder also spins, so the hand follows the crane)
	var at_cyl := Transform3D(_lh_on_gun.basis, g2m * (_crane.transform * Vector3(0.015, -0.005, -0.035)))
	var loader_pt := g2m * (_crane.transform * (_cyl.position + Vector3(-0.045, -0.012, 0.0)))
	var at_loader := Transform3D(_lh_on_gun.basis, loader_pt)
	var eye_down := (_holder.transform * _arms.transform * _skel_xf).basis.inverse() * Vector3(-0.08, -0.32, 0.12)
	var below := Transform3D(_lh_on_gun.basis, _lh_on_gun.origin + mount.basis.inverse() * eye_down)
	var w: Transform3D
	if u < 0.1:
		w = _lh_on_gun.interpolate_with(at_cyl, _k(u, 0.0, 0.1))
	elif u < 0.3:
		w = at_cyl
	elif u < 0.53:
		w = at_cyl.interpolate_with(below, _k(u, 0.3, 0.44))
	elif u < 0.66:
		w = below.interpolate_with(at_loader, _k(u, 0.53, 0.6))
	elif u < 0.88:
		w = at_loader.interpolate_with(at_cyl, _k(u, 0.66, 0.73))
	else:
		w = at_cyl.interpolate_with(_lh_on_gun, _k(u, 0.88, 1.0))
	# elbow down and out (eye space), so the arm comes up from below instead of across the view
	var pole := (_holder.transform * _arms.transform * _skel_xf).basis.inverse() * Vector3(-0.6, -1.0, 0.2)
	_two_bone_ik(mount * w, pole.normalized())


## Fired cases fall out of the swung-out cylinder (ShotFx casings, world space); their chambers are empty.
func _eject_empties() -> void:
	var m = ShotFx.manager(self)
	var rounds := _cyl.get_node("Rounds")
	var b := _cyl.global_basis.orthonormalized()
	for i in _ch.size():
		if _ch[i] != 2:
			continue
		_ch[i] = 0
		if m != null:
			var ch := rounds.get_child(i) as Node3D
			var vel := -b.x * randf_range(0.6, 1.2) + Vector3(randf_range(-0.2, 0.2), -0.3, randf_range(-0.2, 0.2))
			m._spawn_casing(ch.global_position, b, vel, str((_model.get_meta("cylinder") as Dictionary)["caliber"]))
	_show_chambers()


## The speedloader: six rounds around a knob behind the open cylinder, pushed in by `k` (0 = a hand's width back).
func _show_loader(k: float) -> void:
	if _loader == null:
		_loader = Node3D.new()
		_loader.name = "Speedloader"
		_cyl.add_child(_loader)
		var info: Dictionary = _model.get_meta("cylinder")
		var n := int(info["chambers"])
		for i in n:
			var a := deg_to_rad(30.0 + 60.0 * i)
			var r := GunMesh._cartridge(0.024, float(info["length"]))
			GunMesh.set_chamber(r, 1)
			r.position = Vector3(0.0, float(info["pitch"]) * cos(a), float(info["pitch"]) * sin(a))
			_loader.add_child(r)
		var knob := MeshInstance3D.new()
		var cm := CylinderMesh.new()
		cm.top_radius = 0.12
		cm.bottom_radius = 0.12
		cm.height = 0.07
		knob.mesh = cm
		knob.basis = Basis(Vector3(0, 0, 1), -PI * 0.5)
		knob.position = Vector3(-0.06, 0.0, 0.0)
		knob.material_override = GunMesh._cart_mat(Color(0.08, 0.08, 0.09))
		_loader.add_child(knob)
	_loader.visible = true
	_loader.position = Vector3(lerpf(-0.35, -0.02, k), 0.0, 0.0)

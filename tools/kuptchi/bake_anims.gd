extends SceneTree
## Bakes the Kuptchi Retro Weapon Pack FBX animations into small AnimationLibrary resources for Dead Acres.
##
## The pack's animation FBX files are 5-65 MB each (671 MB for the arms), so the game does not ship them.
## Run this in a scratch Godot project that holds the raw pack under res://raw (see layout below), after
## `godot --headless --path <scratch> --import`:
##   godot --headless --path <scratch> --script res://bake_anims.gd -- <out_dir_abs>
## Layout expected in the scratch project:
##   res://raw/arms_anim/<Gun>_Animations/{Poses,Cycles,OneTimeAnimations,TransitionAnimations}/FP_Arms_<Gun>_*.fbx
##   res://raw/Guns/<Gun>/{FbxFiles|Fbx_Files}/Animations/<Gun>_*.fbx
## Writes <out_dir>/arms_<gun>.res and <out_dir>/gun_<gun>.res (AnimationLibrary, gun = pistol/smg/rifle/shotgun).
##
## Every animation FBX carries its own skeleton whose REST pose is the animation's start pose (shoulder and hand
## offsets differ per file and per gun). Tracks only exist for bones that move, so applying a clip to the
## FP_Arms.fbx skeleton (T-pose rest) leaves every untracked bone in the T-pose. The bake therefore adds a
## one-key position/rotation/scale track holding the file's own rest for every bone the clip does not animate.

const GUNS := {"Pistol_01": "pistol", "SMG_01": "smg", "Rifle_01": "rifle", "Shotgun_01": "shotgun"}
## arms clip file suffix -> library name
const ARMS := {
	"BasePose": "base", "AimPose": "aim_pose",
	"Breathing": "idle", "Breathing_Aiming": "idle_aim", "Breathing_Crouching": "idle_crouch",
	"Walk": "walk", "Walk_Aiming": "walk_aim", "Walk_Crouching": "walk_crouch", "Run": "run",
	"Fire": "fire", "Fire_Aiming": "fire_aim", "Reload": "reload", "Interact": "interact", "Interaction": "interact",
	"ReloadStart": "reload_start", "ReloadStep": "reload_step", "ReloadEnd": "reload_end",
	"Draw": "draw", "Hide": "hide", "AimStart": "aim_start", "AimEnd": "aim_end",
}
const LOOPED := ["idle", "idle_aim", "idle_crouch", "walk", "walk_aim", "walk_crouch", "run"]
const GUN_CLIPS := {"BasePose": "base", "Fire": "fire", "Reload": "reload", "EmptyMagazine": "empty",
	"ReloadStep": "reload_step", "ReloadEnd": "reload_end"}


func _initialize() -> void:
	var out: String = OS.get_cmdline_user_args()[0]
	DirAccess.make_dir_recursive_absolute(out)
	for g in GUNS:
		var key: String = GUNS[g]
		var lib := AnimationLibrary.new()
		var base := "res://raw/arms_anim/%s_Animations/" % g
		for sub in ["Poses", "Cycles", "OneTimeAnimations", "TransitionAnimations"]:
			var d := DirAccess.open(base + sub)
			if d == null:
				continue
			for f in d.get_files():
				if not f.ends_with(".fbx"):
					continue
				var suffix := f.trim_suffix(".fbx").trim_prefix("FP_Arms_%s_" % g)
				if not ARMS.has(suffix):
					print("skip ", f)
					continue
				var a := _bake(base + sub + "/" + f)
				var nm: String = ARMS[suffix]
				a.loop_mode = Animation.LOOP_LINEAR if nm in LOOPED else Animation.LOOP_NONE
				lib.add_animation(nm, a)
		_save(lib, out + "/arms_%s.res" % key)
		var glib := AnimationLibrary.new()
		var gdir := "res://raw/Guns/%s/FbxFiles/Animations/" % g
		if not DirAccess.dir_exists_absolute(gdir):
			gdir = "res://raw/Guns/%s/Fbx_Files/Animations/" % g
		var gd := DirAccess.open(gdir)
		for f in gd.get_files():
			if not f.ends_with(".fbx"):
				continue
			var suffix := f.trim_suffix(".fbx").trim_prefix(g + "_")
			if not GUN_CLIPS.has(suffix):
				print("skip ", f)
				continue
			var a := _bake(gdir + f)
			a.loop_mode = Animation.LOOP_NONE
			glib.add_animation(GUN_CLIPS[suffix], a)
		_save(glib, out + "/gun_%s.res" % key)
	quit()


func _save(lib: AnimationLibrary, path: String) -> void:
	var err := ResourceSaver.save(lib, path, ResourceSaver.FLAG_COMPRESS)
	var names := []
	for n in lib.get_animation_list():
		names.append("%s(%.3fs,%dtr)" % [n, lib.get_animation(n).length, lib.get_animation(n).get_track_count()])
	print("%s err=%d %s" % [path, err, ", ".join(names)])


## The clip with constant rest tracks added for every untracked bone of the file's own skeleton.
func _bake(path: String) -> Animation:
	var inst := (load(path) as PackedScene).instantiate()
	var ap := inst.find_child("AnimationPlayer", true, false) as AnimationPlayer
	var sk := inst.find_child("Skeleton3D", true, false) as Skeleton3D
	var a: Animation = ap.get_animation(ap.get_animation_list()[0]).duplicate(true)
	var skel_path := str(inst.get_path_to(sk))
	var have := {}
	for ti in a.get_track_count():
		have["%s|%d" % [str(a.track_get_path(ti)), a.track_get_type(ti)]] = true
	for bi in sk.get_bone_count():
		var tp := NodePath("%s:%s" % [skel_path, sk.get_bone_name(bi)])
		var rest := sk.get_bone_rest(bi)
		for spec in [[Animation.TYPE_POSITION_3D, rest.origin], [Animation.TYPE_ROTATION_3D, rest.basis.get_rotation_quaternion()],
				[Animation.TYPE_SCALE_3D, rest.basis.get_scale()]]:
			if have.has("%s|%d" % [str(tp), spec[0]]):
				continue
			var ti := a.add_track(spec[0])
			a.track_set_path(ti, tp)
			match spec[0]:
				Animation.TYPE_POSITION_3D:
					a.position_track_insert_key(ti, 0.0, spec[1])
				Animation.TYPE_ROTATION_3D:
					a.rotation_track_insert_key(ti, 0.0, spec[1])
				_:
					a.scale_track_insert_key(ti, 0.0, spec[1])
	inst.free()
	return a

extends Node3D
## Cosmetic gunfire effects that live in world space after the shot: brass ejected from the gun's
## ejection port (falls with gravity, bounces off the ground, lies a few seconds), muzzle smoke puffs that
## drift up and fade, and a one-off world-space muzzle flash for guns that are not the local first-person
## viewmodel (remote players, third person). Purely visual: no gameplay state, nothing networked.
##
## One manager node per scene, created lazily (no autoload / class_name needed):
##   const ShotFx := preload("res://scripts/weapons/shot_fx.gd")
##   ShotFx.eject_casing(ctx, gun, caliber, extra_velocity)
##   ShotFx.muzzle_smoke(ctx, pos, dir, amount)
##   ShotFx.world_flash(ctx, pos, dir, scale)
## Everything is pooled and capped (MAX_CASINGS / MAX_SMOKE) so long automatic bursts stay cheap on the
## gl_compatibility renderer; the oldest item is recycled when the cap is reached.

const MAX_CASINGS := 28
const PACK_FLASH := "res://assets/kuptchi_weapons/FX/MuzzleFlash.png"
const MAX_SMOKE := 18
const CASING_LIFE := 4.0
const SMOKE_LIFE := 0.9
const GRAVITY := 9.81
const WORLD_MASK := 1
const BRASS := Color(0.85, 0.62, 0.26)
const HULL := Color(0.62, 0.08, 0.06)

## caliber -> [radius, length] in metres (slightly oversized so a casing reads at first-person distance)
const CASE_DIMS := {
	"9mm": [0.0055, 0.021], "762": [0.0063, 0.042], "556": [0.0052, 0.047], "545": [0.0052, 0.041],
	"68": [0.0058, 0.045], "300": [0.0065, 0.05], "12ga": [0.0105, 0.064], "357": [0.006, 0.033],
	"308": [0.0065, 0.051],
}

static var _mgr_by_tree: Dictionary = {}
static var _smoke_tex: Texture2D
static var _flash_tex: Texture2D
static var _flame_tex: Texture2D

var _casings: Array = []   ## {node, vel, spin_axis, spin, age, rest}
var _smoke: Array = []     ## {node, mat, vel, age, life, size}
var _flashes: Array = []   ## {node, age, life}
var _case_meshes: Dictionary = {}
var _brass_mat: StandardMaterial3D
var _hull_mat: StandardMaterial3D


# ------------------------------------------------------------------ static API

## The per-scene manager (created on first use under the current scene, or the tree root in tests).
static func manager(ctx: Node) -> Node3D:
	if ctx == null or not ctx.is_inside_tree():
		return null
	var tree := ctx.get_tree()
	var parent: Node = tree.current_scene if tree.current_scene != null else tree.root
	var m: Node3D = parent.get_node_or_null("ShotFx") as Node3D
	if m == null:
		m = (load("res://scripts/weapons/shot_fx.gd") as GDScript).new()
		m.name = "ShotFx"
		parent.add_child(m)
	return m


## World position of the gun's ejection port: right side of the receiver, at bore height, just ahead of
## the grip (gun-local, see GunMesh conventions: barrel down -Z, right hand grip near z = -0.03).
static func ejection_port(gun: Node3D) -> Vector3:
	var x := 0.018
	var y := 0.035
	var z := -0.09
	if gun.has_meta("vm_profile"):
		var vp: Dictionary = gun.get_meta("vm_profile")
		if vp.has("extent"):
			var hi: Vector3 = (vp["extent"] as Dictionary)["hi"]
			x = clampf(hi.x * 0.7, 0.008, 0.03)
	if gun.name.ends_with("pistol"):
		z = -0.06
		y = 0.045
	return gun.global_transform * Vector3(x, y, z)


## Throws one spent case out of `gun`'s ejection port to the gun's right (and a little up and back).
## `extra_velocity` is the shooter's own velocity so brass does not get left behind a running player.
static func eject_casing(ctx: Node, gun: Node3D, caliber: String, extra_velocity: Vector3 = Vector3.ZERO) -> void:
	if gun == null or not is_instance_valid(gun) or not gun.is_inside_tree():
		return
	var m = manager(ctx)
	if m == null:
		return
	var b := gun.global_basis.orthonormalized()
	var vel := b.x * randf_range(2.2, 3.2) + b.y * randf_range(1.4, 2.2) + b.z * randf_range(0.2, 0.7) + extra_velocity
	m._spawn_casing(ejection_port(gun), b, vel, caliber)


## A few grey puffs at the muzzle that drift forward and up and fade out.
static func muzzle_smoke(ctx: Node, pos: Vector3, dir: Vector3, amount: int = 2) -> void:
	var m = manager(ctx)
	if m == null:
		return
	for i in range(amount):
		var v := dir * randf_range(0.4, 1.2) + Vector3.UP * randf_range(0.15, 0.4) \
			+ Vector3(randf_range(-0.15, 0.15), 0.0, randf_range(-0.15, 0.15))
		m._spawn_smoke(pos + dir * (0.03 + 0.05 * i), v, randf_range(0.06, 0.1))


## One-off flash (star billboard + omni light) for guns that are not the local viewmodel.
static func world_flash(ctx: Node, pos: Vector3, dir: Vector3, size: float = 1.0) -> void:
	var m = manager(ctx)
	if m == null:
		return
	m._spawn_flash(pos, dir, size)


## Builds a muzzle-flash rig (front star billboard + two crossed side flames + light) under `parent`,
## pointing down the parent's -Z. Hidden; show_flash() makes it fire. Used by the first-person viewmodel.
static func build_flash_rig(parent: Node3D, size: float = 1.0, light_energy: float = 1.6) -> Node3D:
	var rig := Node3D.new()
	rig.name = "MuzzleFlash"
	rig.set_meta("light_energy", light_energy)
	parent.add_child(rig)
	var star := MeshInstance3D.new()
	star.name = "Star"
	var q := QuadMesh.new()
	q.size = Vector2(0.11, 0.11) * size
	star.mesh = q
	star.material_override = _fx_mat(flash_texture(), true)
	star.position = Vector3(0, 0, -0.03 * size)
	rig.add_child(star)
	for i in range(2):
		var side := MeshInstance3D.new()
		side.name = "Flame%d" % i
		var sq := QuadMesh.new()
		sq.size = Vector2(0.07, 0.17) * size
		side.mesh = sq
		side.material_override = _fx_mat(flame_texture(), false)
		# the quad's +Y is the flame's length: tip it forward along -Z, then roll the pair 90 degrees apart
		side.basis = Basis(Vector3(0, 0, 1), PI * 0.5 * i) * Basis(Vector3(1, 0, 0), -PI * 0.5)
		side.position = Vector3(0, 0, -0.085 * size)
		rig.add_child(side)
	for c in rig.get_children():
		(c as GeometryInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var light := OmniLight3D.new()
	light.name = "Light"
	light.light_color = Color(1.0, 0.72, 0.38)
	light.omni_range = 5.0
	light.light_energy = 0.0
	light.position = Vector3(0, 0, -0.05)
	rig.add_child(light)
	rig.visible = false
	return rig


## Fires a rig from build_flash_rig: random roll and length so no two flashes look alike.
static func show_flash(rig: Node3D, on: bool) -> void:
	if rig == null or not is_instance_valid(rig):
		return
	rig.visible = on
	var light := rig.get_node_or_null("Light") as OmniLight3D
	if light != null:
		light.light_energy = float(rig.get_meta("light_energy", 1.6)) if on else 0.0
	if on:
		rig.rotation = Vector3(0.0, 0.0, randf() * TAU)
		rig.scale = Vector3(randf_range(0.8, 1.15), randf_range(0.8, 1.15), randf_range(0.75, 1.3))


# ------------------------------------------------------------------ textures / materials

static func _fx_mat(tex: Texture2D, billboard: bool) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.albedo_texture = tex
	m.albedo_color = Color(1.0, 0.85, 0.55)
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.no_depth_test = false
	if billboard:
		m.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	return m


## Radial star: hot core with 4-6 spikes, alpha falling off to the edge.
static func flash_texture() -> Texture2D:
	if _flash_tex != null:
		return _flash_tex
	# the Kuptchi pack's own muzzle-flash star (white on black, drawn additively and tinted) when it is there
	if ResourceLoader.exists(PACK_FLASH):
		_flash_tex = load(PACK_FLASH) as Texture2D
		if _flash_tex != null:
			return _flash_tex
	var n := 64
	var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
	for y in range(n):
		for x in range(n):
			var p := (Vector2(x, y) + Vector2(0.5, 0.5)) / float(n) * 2.0 - Vector2.ONE
			var r := p.length()
			var a := atan2(p.y, p.x)
			var spikes := pow(absf(cos(a * 3.0)), 8.0) * 0.55 + pow(absf(cos(a * 2.0 + 0.4)), 12.0) * 0.35
			var reach := 0.45 + spikes
			var v := clampf(1.0 - r / maxf(reach, 0.01), 0.0, 1.0)
			v = v * v
			var core := clampf(1.0 - r / 0.35, 0.0, 1.0)
			img.set_pixel(x, y, Color(1.0, lerpf(0.75, 1.0, core), lerpf(0.35, 0.9, core), clampf(v + core, 0.0, 1.0)))
	_flash_tex = ImageTexture.create_from_image(img)
	return _flash_tex


## Side-view flame: a tapered teardrop, bright at the bottom (muzzle end, quad -Y) and thin at the tip.
static func flame_texture() -> Texture2D:
	if _flame_tex != null:
		return _flame_tex
	var w := 32
	var h := 64
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	for y in range(h):
		var t := 1.0 - (float(y) + 0.5) / float(h)   # 0 at the muzzle end (bottom row), 1 at the tip
		var half := lerpf(0.55, 0.05, pow(t, 0.7)) * (0.6 + 0.4 * sin(minf(t * 9.0, PI)))
		for x in range(w):
			var u := absf((float(x) + 0.5) / float(w) * 2.0 - 1.0)
			var v := clampf(1.0 - u / maxf(half, 0.01), 0.0, 1.0) * (1.0 - t * 0.8)
			img.set_pixel(x, y, Color(1.0, lerpf(0.95, 0.55, t), lerpf(0.7, 0.2, t), v * v))
	_flame_tex = ImageTexture.create_from_image(img)
	return _flame_tex


## Soft round puff.
static func smoke_texture() -> Texture2D:
	if _smoke_tex != null:
		return _smoke_tex
	var n := 32
	var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
	for y in range(n):
		for x in range(n):
			var p := (Vector2(x, y) + Vector2(0.5, 0.5)) / float(n) * 2.0 - Vector2.ONE
			var v := clampf(1.0 - p.length(), 0.0, 1.0)
			img.set_pixel(x, y, Color(1, 1, 1, v * v))
	_smoke_tex = ImageTexture.create_from_image(img)
	return _smoke_tex


# ------------------------------------------------------------------ spawning (instance side)

func _case_mesh(caliber: String) -> Array:
	if _case_meshes.has(caliber):
		return _case_meshes[caliber]
	var dims: Array = CASE_DIMS.get(caliber, [0.0055, 0.035])
	var cm := CylinderMesh.new()
	cm.top_radius = float(dims[0]) * (0.8 if caliber != "12ga" else 1.0)   # bottleneck hint
	cm.bottom_radius = float(dims[0])
	cm.height = float(dims[1])
	cm.radial_segments = 6
	cm.rings = 1
	var mat: StandardMaterial3D
	if caliber == "12ga":
		if _hull_mat == null:
			_hull_mat = StandardMaterial3D.new()
			_hull_mat.albedo_color = HULL
			_hull_mat.roughness = 0.6
		mat = _hull_mat
	else:
		if _brass_mat == null:
			_brass_mat = StandardMaterial3D.new()
			_brass_mat.albedo_color = BRASS
			_brass_mat.metallic = 0.7
			_brass_mat.roughness = 0.35
			_brass_mat.emission_enabled = true   # a faint glint so brass reads in shade
			_brass_mat.emission = BRASS * 0.25
		mat = _brass_mat
	var out := [cm, mat]
	_case_meshes[caliber] = out
	return out


func _spawn_casing(pos: Vector3, gun_basis: Basis, vel: Vector3, caliber: String) -> void:
	var item: Dictionary
	if _casings.size() >= MAX_CASINGS:
		item = _casings.pop_front()
	else:
		var mi := MeshInstance3D.new()
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mi)
		item = {"node": mi}
	var mi: MeshInstance3D = item["node"]
	var mm := _case_mesh(caliber)
	mi.mesh = mm[0]
	mi.material_override = mm[1]
	# the case lies across the gun (cylinder axis = gun's right), it leaves the port sideways
	mi.global_transform = Transform3D(Basis(gun_basis.z, gun_basis.x, gun_basis.y).orthonormalized(), pos)
	mi.visible = true
	item["vel"] = vel
	item["spin_axis"] = (gun_basis.z + gun_basis.y * randf_range(-0.4, 0.4)).normalized()
	item["spin"] = randf_range(18.0, 30.0)
	item["age"] = 0.0
	item["rest"] = false
	item["bounces"] = 0
	_casings.append(item)


func _spawn_smoke(pos: Vector3, vel: Vector3, size: float) -> void:
	var item: Dictionary
	if _smoke.size() >= MAX_SMOKE:
		item = _smoke.pop_front()
	else:
		var mi := MeshInstance3D.new()
		var q := QuadMesh.new()
		q.size = Vector2.ONE
		mi.mesh = q
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
		mat.albedo_texture = smoke_texture()
		mat.albedo_color = Color(0.75, 0.75, 0.72, 0.0)
		mi.material_override = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mi)
		item = {"node": mi, "mat": mat}
	var mi: MeshInstance3D = item["node"]
	mi.global_position = pos
	mi.scale = Vector3.ONE * size
	mi.visible = true
	item["vel"] = vel
	item["age"] = 0.0
	item["life"] = SMOKE_LIFE * randf_range(0.8, 1.2)
	item["size"] = size
	_smoke.append(item)


func _spawn_flash(pos: Vector3, dir: Vector3, size: float) -> void:
	var holder := Node3D.new()
	add_child(holder)
	var up := Vector3.UP if absf(dir.dot(Vector3.UP)) < 0.99 else Vector3.BACK
	holder.global_transform = Transform3D(Basis.looking_at(dir, up), pos)
	var rig := build_flash_rig(holder, size)
	show_flash(rig, true)
	_flashes.append({"node": holder, "age": 0.0, "life": 0.05})


# ------------------------------------------------------------------ simulation

func _process(delta: float) -> void:
	_step_casings(delta)
	_step_smoke(delta)
	for i in range(_flashes.size() - 1, -1, -1):
		var f: Dictionary = _flashes[i]
		f["age"] = float(f["age"]) + delta
		if float(f["age"]) >= float(f["life"]):
			(f["node"] as Node).queue_free()
			_flashes.remove_at(i)


func _step_casings(delta: float) -> void:
	if _casings.is_empty():
		return
	var space := get_world_3d().direct_space_state
	for i in range(_casings.size() - 1, -1, -1):
		var c: Dictionary = _casings[i]
		var mi: MeshInstance3D = c["node"]
		c["age"] = float(c["age"]) + delta
		if float(c["age"]) >= CASING_LIFE:
			mi.visible = false
			_casings.remove_at(i)
			mi.queue_free()
			continue
		if bool(c["rest"]):
			continue
		var vel: Vector3 = c["vel"]
		vel.y -= GRAVITY * delta
		var p0 := mi.global_position
		var p1 := p0 + vel * delta
		var q := PhysicsRayQueryParameters3D.create(p0, p1, WORLD_MASK)
		var hit := space.intersect_ray(q)
		if not hit.is_empty():
			var n: Vector3 = hit["normal"]
			vel = vel.bounce(n) * 0.35
			vel -= n * vel.dot(n) * 0.3   # extra damping into the surface
			p1 = (hit["position"] as Vector3) + n * 0.004
			c["bounces"] = int(c["bounces"]) + 1
			c["spin"] = float(c["spin"]) * 0.5
			if vel.length() < 0.4 or int(c["bounces"]) >= 4:
				c["rest"] = true
				# lie flat on the surface, axis along the ground
				var axis := mi.global_basis.y
				axis = (axis - n * axis.dot(n))
				if axis.length_squared() < 0.0001:
					axis = n.cross(Vector3.RIGHT if absf(n.x) < 0.9 else Vector3.FORWARD)
				axis = axis.normalized()
				var x := axis.cross(n).normalized()
				var r := float(mi.mesh.get("bottom_radius")) if mi.mesh is CylinderMesh else 0.005
				mi.global_transform = Transform3D(Basis(x, axis, n).orthonormalized(), (hit["position"] as Vector3) + n * r)
				continue
		c["vel"] = vel
		var b := mi.global_basis.rotated(c["spin_axis"], float(c["spin"]) * delta)
		mi.global_transform = Transform3D(b.orthonormalized(), p1)


func _step_smoke(delta: float) -> void:
	for i in range(_smoke.size() - 1, -1, -1):
		var s: Dictionary = _smoke[i]
		var mi: MeshInstance3D = s["node"]
		s["age"] = float(s["age"]) + delta
		var k := float(s["age"]) / float(s["life"])
		if k >= 1.0:
			_smoke.remove_at(i)
			mi.queue_free()
			continue
		var vel: Vector3 = s["vel"]
		vel = vel * (1.0 - minf(delta * 2.5, 0.9)) + Vector3.UP * 0.25 * delta
		s["vel"] = vel
		mi.global_position += vel * delta
		mi.scale = Vector3.ONE * float(s["size"]) * (1.0 + k * 3.0)
		var mat: StandardMaterial3D = s["mat"]
		var a := (1.0 - k) * minf(k * 8.0 + 0.3, 1.0) * 0.6
		mat.albedo_color = Color(0.62, 0.62, 0.6, a)

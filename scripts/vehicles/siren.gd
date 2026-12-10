extends Node3D
## Emergency lights + siren for police cars, ambulances and fire trucks (owner: "Add sirens for the police").
## Child of the vehicle (scripts/vehicles/vehicle.gd builds it for kinds in TONES). Purely cosmetic and local to each
## peer: the vehicle replicates its `siren_on` state and calls set_on() on every peer; zombies hearing it is the
## vehicle's job (server only).
##   - lights: the Kenney models already carry their emergency lights (police: red | blue roof bar; ambulance / fire
##     truck: blue beacons). Their triangles are found by atlas colour near the roof and copied into two glowing lens
##     overlays (car left / right) built from the model's own geometry (mesh meta "source_asset" = the .glb, so no
##     primitive meshes), shown only while that side flashes (alternating double flash), plus one OmniLight per side
##     (no shadows: cheap on gl_compatibility). Off = the model's normal painted lenses.
##   - siren sound: a looping AudioStreamWAV synthesised once per tone at runtime (no audio assets in the project) and
##     played by a 3D AudioStreamPlayer3D (inverse-distance attenuation, Doppler on).
##     police / tractor-police: "wail" - slow 650..1450 Hz sweep up and down (4 s cycle)
##     ambulance: "hi-lo" two-tone 960 / 770 Hz, 0.55 s each
##     firetruck: mechanical "growl" - lower, slower 420..1100 Hz rise and fall (5 s cycle)

const TONES := {"police": "wail", "tractor-police": "wail", "ambulance": "hilo", "firetruck": "growl"}
## Which painted lens colours count as emergency lights per kind (ambulance / fire truck bodies are red, so only their
## blue beacons flash).
const LENS_CLASSES := {
	"police": ["red", "blue"], "tractor-police": ["red", "blue"], "ambulance": ["blue"], "firetruck": ["blue"],
}
const RED := Color(1.0, 0.06, 0.03)
const BLUE := Color(0.05, 0.2, 1.0)
const ROOF_BAND := 0.15        ## lenses are searched in the top this-fraction of the model height
const LENS_LIFT := 0.006       ## overlay pushed this far off the painted lens along its normal
const MIX_RATE := 22050
const FLASH_HZ := 1.6          ## full left+right cycles per second (each side double-flashes per cycle)
const LIGHT_ENERGY := 4.0
const LIGHT_RANGE := 14.0

static var _streams: Dictionary = {}   ## tone -> AudioStreamWAV (built once, shared)
static var _images: Dictionary = {}    ## texture RID -> decompressed Image (atlas lookups)

var kind: String = "police"
var on: bool = false
var player: AudioStreamPlayer3D
var lenses: Array[MeshInstance3D] = []
var lights: Array[OmniLight3D] = []
var _mats: Array[StandardMaterial3D] = []
var _t: float = 0.0


static func has_siren(p_kind: String) -> bool:
	return TONES.has(p_kind)


## Builds the lens overlays and lights from the car's model `model` (both already in the tree). Car-local space.
func build(p_kind: String, car: Node3D, model: Node3D, src: String = "") -> void:
	kind = p_kind
	name = "Siren"
	var found := _find_lenses(car, model, LENS_CLASSES.get(kind, ["red", "blue"]))
	found["src"] = src
	var roof: AABB = found["roof"]
	for side in 2:
		var tris: PackedVector3Array = found["tris"][side]
		var c: Color = found["colors"][side]
		var centre := roof.get_center() + Vector3((-0.3 if side == 0 else 0.3) * roof.size.x, roof.size.y * 0.5, 0.0)
		var lens := MeshInstance3D.new()
		lens.name = "Lens%s" % ["Left", "Right"][side]
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.albedo_color = c.lerp(Color.WHITE, 0.25)
		lens.material_override = mat
		lens.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		lens.visible = false
		if tris.size() >= 3:
			var st := SurfaceTool.new()
			st.begin(Mesh.PRIMITIVE_TRIANGLES)
			var sum := Vector3.ZERO
			for i in range(0, tris.size(), 3):
				var n := (tris[i + 1] - tris[i]).cross(tris[i + 2] - tris[i]).normalized()
				for k in 3:
					st.set_normal(n)
					st.add_vertex(tris[i + k] + n * LENS_LIFT)
					sum += tris[i + k]
			var mesh := st.commit()
			mesh.set_meta("source_asset", str(found["src"]))   # geometry copied from the car model (t_no_primitives)
			lens.mesh = mesh
			centre = sum / float(tris.size())
		add_child(lens)
		lenses.append(lens)
		_mats.append(mat)
		var l := OmniLight3D.new()
		l.name = "Light%s" % ["Left", "Right"][side]
		l.light_color = c
		l.omni_range = LIGHT_RANGE
		l.light_energy = 0.0
		l.shadow_enabled = false
		l.visible = false
		l.position = centre + Vector3(0.0, 0.25, 0.0)
		add_child(l)
		lights.append(l)
	player = AudioStreamPlayer3D.new()
	player.name = "SirenSound"
	player.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
	player.unit_size = 14.0
	player.max_db = 4.0
	player.volume_db = -2.0
	player.max_distance = 320.0
	player.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_PHYSICS_STEP
	player.position = roof.get_center() + Vector3(0.0, roof.size.y, 0.0)
	add_child(player)
	set_process(false)


## Painted emergency-light triangles near the roof, split by side (car-local: -X = driver's left).
## Returns {tris: [left, right] PackedVector3Array, colors: [Color, Color], roof: AABB of the top band}.
static func _find_lenses(car: Node3D, model: Node3D, classes: Array) -> Dictionary:
	var inv := car.global_transform.affine_inverse()
	var meshes: Array = []
	var top := -1e9
	var bottom := 1e9
	var stack: Array = [model]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		stack.append_array(n.get_children())
		if not (n is MeshInstance3D) or (n as MeshInstance3D).mesh == null or str(n.name).begins_with("wheel"):
			continue
		var mi := n as MeshInstance3D
		var xf := inv * mi.global_transform
		meshes.append([mi, xf])
		var ab := xf * mi.mesh.get_aabb()
		top = maxf(top, ab.end.y)
		bottom = minf(bottom, ab.position.y)
	var band := top - (top - bottom) * ROOF_BAND
	var tris: Array = [PackedVector3Array(), PackedVector3Array()]
	var votes: Array = [{"red": 0, "blue": 0}, {"red": 0, "blue": 0}]
	var lo := Vector3(1e9, 1e9, 1e9)
	var hi := -lo
	for pair in meshes:
		var mi: MeshInstance3D = pair[0]
		var xf: Transform3D = pair[1]
		for s in mi.mesh.get_surface_count():
			var mat := mi.get_active_material(s) as BaseMaterial3D
			var img := _atlas(mat)
			var arr := mi.mesh.surface_get_arrays(s)
			var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var uv = arr[Mesh.ARRAY_TEX_UV]
			var idx = arr[Mesh.ARRAY_INDEX]
			var count: int = (idx as PackedInt32Array).size() if idx != null else v.size()
			for t in range(0, count, 3):
				var ids := [t, t + 1, t + 2]
				if idx != null:
					ids = [idx[t], idx[t + 1], idx[t + 2]]
				var p0 := xf * v[ids[0]]
				var p1 := xf * v[ids[1]]
				var p2 := xf * v[ids[2]]
				var c := (p0 + p1 + p2) / 3.0
				if c.y < band:
					continue
				lo = lo.min(c)
				hi = hi.max(c)
				if img == null or uv == null:
					continue
				var u: Vector2 = (uv[ids[0]] + uv[ids[1]] + uv[ids[2]]) / 3.0
				var px := img.get_pixel(clampi(int(u.x * img.get_width()), 0, img.get_width() - 1),
					clampi(int(u.y * img.get_height()), 0, img.get_height() - 1))
				var cls := ""
				if px.r > 0.75 and px.g < 0.5 and px.b < 0.45:
					cls = "red"
				elif px.b > 0.7 and px.r < 0.45:
					cls = "blue"
				if cls == "" or not classes.has(cls):
					continue
				var side := 0 if c.x < 0.0 else 1
				var acc: PackedVector3Array = tris[side]   # packed arrays are values: append, then store back
				acc.append_array(PackedVector3Array([p0, p1, p2]))
				tris[side] = acc
				votes[side][cls] += 1
	var colors: Array = []
	for side in 2:
		var vt: Dictionary = votes[side]
		if int(vt["red"]) + int(vt["blue"]) == 0:
			colors.append(RED if classes.has("red") and side == 0 else BLUE)
		else:
			colors.append(RED if int(vt["red"]) > int(vt["blue"]) else BLUE)
	if lo.x > hi.x:
		lo = Vector3(-0.5, top, -0.3)
		hi = Vector3(0.5, top, 0.3)
	return {"tris": tris, "colors": colors, "roof": AABB(lo, hi - lo)}


## Decompressed albedo atlas of a material (cached per texture), or null.
static func _atlas(mat: BaseMaterial3D) -> Image:
	if mat == null or mat.albedo_texture == null:
		return null
	var rid := mat.albedo_texture.get_rid()
	if not _images.has(rid):
		var img := mat.albedo_texture.get_image()
		if img != null and img.is_compressed():
			img.decompress()
		_images[rid] = img
	return _images[rid]


func set_on(v: bool) -> void:
	if player == null:
		return
	on = v
	set_process(v)
	_t = 0.0
	for l in lights:
		l.visible = v
	if v:
		player.stream = stream_for(str(TONES.get(kind, "wail")))
		if player.is_inside_tree():
			player.play()
	else:
		player.stop()
		for i in lenses.size():
			lenses[i].visible = false
			lights[i].light_energy = 0.0


## 0..1 brightness of side `side` (0 left, 1 right) at time t: each side double-flashes in its half of the cycle.
static func flash_level(side: int, t: float) -> float:
	var ph := fposmod(t * FLASH_HZ + (0.5 if side == 1 else 0.0), 1.0)
	if ph < 0.12 or (ph > 0.2 and ph < 0.32):
		return 1.0
	return 0.0


func _process(delta: float) -> void:
	_t += delta
	for i in lenses.size():
		var k := flash_level(i, _t)
		lenses[i].visible = k > 0.5
		lights[i].light_energy = LIGHT_ENERGY * k
	if on and player != null and not player.playing and player.is_inside_tree():
		player.play()


## Looping siren sound for a tone (built on first use, cached for every car).
static func stream_for(tone: String) -> AudioStreamWAV:
	if _streams.has(tone):
		return _streams[tone]
	var dur := 4.0
	match tone:
		"hilo":
			dur = 1.1
		"growl":
			dur = 5.0
	var n := int(dur * MIX_RATE)
	# frequency per sample, then scaled so the loop holds a whole number of cycles (no click at the loop point)
	var f := PackedFloat32Array()
	f.resize(n)
	var cycles := 0.0
	for i in n:
		var u := float(i) / float(n)   # 0..1 through the loop
		var hz := 0.0
		match tone:
			"wail":
				hz = 650.0 + 800.0 * (0.5 - 0.5 * cos(u * TAU))
			"hilo":
				hz = 960.0 if u < 0.5 else 770.0
			"growl":
				# fast rise, long fall like a motor siren spinning up and down
				var e := pow(sin(u * PI), 0.6)
				hz = 420.0 + 680.0 * e
		f[i] = hz
		cycles += hz / MIX_RATE
	var scale := roundf(cycles) / maxf(cycles, 0.001)
	var data := PackedByteArray()
	data.resize(n * 2)
	var ph := 0.0
	for i in n:
		ph += f[i] * scale / MIX_RATE
		var x := sin(ph * TAU)
		# a little odd harmonic content (soft-clipped sine) so it sounds like a horn speaker, not a test tone
		var s := 0.62 * tanh(2.2 * x) + 0.12 * sin(ph * TAU * 3.0)
		if tone == "hilo":
			# short fade at each tone change to avoid clicks
			var u := float(i) / float(n)
			var edge := minf(absf(u - 0.5), minf(u, 1.0 - u)) * dur
			s *= clampf(edge / 0.01, 0.0, 1.0) * 0.6 + 0.4
		data.encode_s16(i * 2, int(clampf(s, -1.0, 1.0) * 26000.0))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = MIX_RATE
	w.stereo = false
	w.data = data
	w.loop_mode = AudioStreamWAV.LOOP_FORWARD
	w.loop_begin = 0
	w.loop_end = n
	_streams[tone] = w
	return w

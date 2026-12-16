extends RefCounted
## Dead Acres 2 world kit (bake-only): shared materials and a mesh accumulator.
##   W2Kit.mat(key) -> StandardMaterial3D saved as scenes/world2/baked/res/mats/<key>.tres (external, shared)
##   W2Kit.Acc      -> collects boxes / quads per material, build() -> ArrayMesh (one surface per material)
## Every surface material is world-triplanar (texture scale in metres), so boxes of any size tile consistently.

const TEX := "res://assets/world2/tex/"
## Output folder for saved materials (bake_world3.gd points it at scenes/world3/baked/res/).
static var RES := "res://scenes/world2/baked/res/"

## key -> [texture or "", tint, metres per texture tile (0 = UV mapped), extra flags]
const MATS := {
	"brick_red": ["brick", Color(1, 1, 1), 2.0],
	"brick_brown": ["brick", Color(0.72, 0.6, 0.52), 2.0],
	"brick_dark": ["brick", Color(0.55, 0.45, 0.42), 2.0],
	"plaster_cream": ["plaster", Color(0.97, 0.91, 0.78), 2.0],
	"plaster_white": ["plaster", Color(0.98, 0.98, 0.97), 2.0],
	"plaster_grey": ["plaster", Color(0.74, 0.75, 0.77), 2.0],
	"plaster_peach": ["plaster", Color(0.95, 0.8, 0.68), 2.0],
	"plaster_sand": ["plaster", Color(0.86, 0.79, 0.64), 2.0],
	"concrete": ["concrete", Color(1, 1, 1), 4.0],
	"concrete_dark": ["concrete", Color(0.7, 0.7, 0.72), 4.0],
	"culvert_concrete": ["concrete", Color(0.56, 0.55, 0.51), 3.0],   # weathered, earth-stained headwalls
	"culvert_stain": ["concrete", Color(0.34, 0.34, 0.31), 3.0],      # wet / silted barrel, coping, apron
	"siding_white": ["siding", Color(0.97, 0.97, 0.95), 2.0],
	"siding_blue": ["siding", Color(0.66, 0.76, 0.86), 2.0],
	"siding_yellow": ["siding", Color(0.95, 0.87, 0.62), 2.0],
	"siding_green": ["siding", Color(0.68, 0.8, 0.66), 2.0],
	"siding_grey": ["siding", Color(0.7, 0.71, 0.72), 2.0],
	"siding_red": ["siding", Color(0.72, 0.42, 0.36), 2.0],
	"boards_red": ["boards", Color(0.62, 0.17, 0.13), 2.0],
	"boards_grey": ["boards", Color(0.66, 0.63, 0.58), 2.0],
	"boards_white": ["boards", Color(0.95, 0.94, 0.9), 2.0],
	"stone": ["stone", Color(1, 1, 1), 3.0],
	"corrugated": ["corrugated", Color(0.72, 0.75, 0.78), 1.0],
	"corrugated_blue": ["corrugated", Color(0.45, 0.55, 0.68), 1.0],
	"shingles_dark": ["shingles", Color(0.36, 0.36, 0.4), 2.0],
	"shingles_brown": ["shingles", Color(0.47, 0.35, 0.28), 2.0],
	"shingles_red": ["shingles", Color(0.55, 0.26, 0.2), 2.0],
	"metal_roof_red": ["metal_roof", Color(0.55, 0.16, 0.13), 2.0],
	"metal_roof_grey": ["metal_roof", Color(0.6, 0.62, 0.65), 2.0],
	"metal_roof_green": ["metal_roof", Color(0.3, 0.42, 0.32), 2.0],
	"roof_flat": ["roof_flat", Color(1, 1, 1), 2.0],
	"paint_white": ["paint", Color(0.97, 0.96, 0.94), 2.0],
	"paint_beige": ["paint", Color(0.94, 0.88, 0.77), 2.0],
	"paint_mint": ["paint", Color(0.8, 0.91, 0.87), 2.0],
	"paint_blue": ["paint", Color(0.78, 0.85, 0.94), 2.0],
	"paint_yellow": ["paint", Color(0.97, 0.91, 0.73), 2.0],
	"paint_grey": ["paint", Color(0.78, 0.79, 0.8), 2.0],
	"paint_green": ["paint", Color(0.74, 0.82, 0.7), 2.0],
	"wood_floor": ["wood_floor", Color(1, 1, 1), 2.0],
	"wood_floor_dark": ["wood_floor", Color(0.62, 0.52, 0.48), 2.0],
	"tiles_white": ["tiles", Color(1, 1, 1), 1.2],
	"tiles_blue": ["tiles", Color(0.8, 0.88, 0.96), 1.2],
	"tiles_terracotta": ["tiles", Color(0.82, 0.55, 0.42), 1.2],
	"checker": ["checker", Color(1, 1, 1), 1.2],
	"carpet_red": ["carpet", Color(0.56, 0.16, 0.16), 1.0],
	"carpet_blue": ["carpet", Color(0.3, 0.38, 0.6), 1.0],
	"carpet_grey": ["carpet", Color(0.52, 0.52, 0.54), 1.0],
	"carpet_beige": ["carpet", Color(0.8, 0.72, 0.6), 1.0],
	"lino_mint": ["linoleum", Color(0.78, 0.9, 0.85), 2.0],
	"lino_grey": ["linoleum", Color(0.72, 0.72, 0.73), 2.0],
	"lino_beige": ["linoleum", Color(0.9, 0.85, 0.74), 2.0],
	"concrete_floor": ["concrete", Color(0.86, 0.86, 0.86), 4.0],
	"asphalt": ["asphalt", Color(1, 1, 1), 4.0],
	"sidewalk": ["sidewalk", Color(0.84, 0.84, 0.83), 3.0],
	"gravel": ["gravel", Color(1, 1, 1), 2.0],
	"dirt": ["dirt", Color(1, 1, 1), 4.0],
	"grass": ["grass", Color(1, 1, 1), 4.0],
	"wheat": ["wheat", Color(0.86, 0.8, 0.68), 2.0],
	"corn": ["corn", Color(1, 1, 1), 2.0],
	"wheat_edge": ["wheat", Color(0.9, 0.86, 0.78), 2.0],
	"wheat_fin": ["wheat_stalks", Color(1, 1, 1), 0.0, "crop_fin"],   # alpha-cut stalk cards (crop_fin.gdshader)
	"corn_edge": ["corn", Color(0.85, 0.9, 0.82), 2.0],
	"corn_row": ["corn", Color(0.8, 0.86, 0.78), 2.0, "twosided"],
	"plowed": ["plowed", Color(1, 1, 1), 2.0],
	"hedge": ["corn", Color(0.55, 0.75, 0.5), 2.0],
	"road_city": ["road_city", Color(1, 1, 1), 0.0],
	"road_suburb": ["road_suburb", Color(1, 1, 1), 0.0],
	"road_country": ["road_country", Color(1, 1, 1), 0.0],
	"terrain": ["grass", Color(1, 1, 1), 4.0, "terrain_shader"],
	"trim_white": ["", Color(0.93, 0.92, 0.89), 0.0],
	"trim_dark": ["", Color(0.24, 0.19, 0.16), 0.0],
	"trim_grey": ["", Color(0.45, 0.46, 0.48), 0.0],
	"metal_dark": ["", Color(0.22, 0.23, 0.25), 0.0, "metal"],
	"metal_light": ["", Color(0.72, 0.74, 0.76), 0.0, "metal"],
	"paint_line": ["", Color(0.93, 0.93, 0.9), 0.0],
	"paint_yellow_line": ["", Color(0.88, 0.72, 0.18), 0.0],
	"sign_red": ["", Color(0.72, 0.1, 0.1), 0.0],
	"sign_blue": ["", Color(0.12, 0.25, 0.55), 0.0],
	"sign_green": ["", Color(0.1, 0.4, 0.22), 0.0],
	"sign_white": ["", Color(0.95, 0.95, 0.95), 0.0],
	"water": ["", Color(0.25, 0.4, 0.48), 0.0, "water"],
	"creek_water": ["", Color(0.16, 0.22, 0.2), 0.0, "creek"],
	"glass": ["", Color(0.52, 0.66, 0.74, 0.38), 0.0, "glass"],
	"silo": ["corrugated", Color(0.82, 0.84, 0.86), 1.0],
	"hay": ["wheat", Color(1.0, 0.95, 0.75), 1.0],
	"sign_orange": ["", Color(0.95, 0.45, 0.08), 0.0],
	"pavers": ["sidewalk", Color(0.62, 0.6, 0.57), 2.0],
	"pavers_warm": ["sidewalk", Color(0.66, 0.58, 0.5), 2.0],
	"concrete_plaza": ["concrete", Color(0.66, 0.66, 0.66), 4.0],
	"sign_yellow": ["", Color(0.95, 0.8, 0.15), 0.0],
	"rubber": ["", Color(0.08, 0.08, 0.08), 0.0],
	"field_green": ["grass", Color(0.7, 0.95, 0.6), 4.0],
	"field_infield": ["dirt", Color(0.95, 0.75, 0.6), 4.0],
	# light fixtures (emissive; scripts/world2/lights2.gd raises the emission at night): warm residential ceiling
	# lamps, cool office / shop fluorescent panels, street lamp lenses
	"lamp_warm": ["", Color(1.0, 0.93, 0.8), 0.0, "emit"],
	"lamp_cool": ["", Color(0.95, 0.97, 1.0), 0.0, "emit"],
	"lamp_lens": ["", Color(1.0, 0.86, 0.6), 0.0, "emit"],
	"lamp_pool": ["", Color(1.0, 0.8, 0.5, 1.0), 0.0, "pool"],
}

static var _cache: Dictionary = {}


static func mat(key: String) -> Material:
	if _cache.has(key):
		return _cache[key]
	var path := RES + "mats/" + key + ".tres"
	var def: Array = MATS.get(key, ["", Color.MAGENTA, 0.0])
	var flag0: String = def[3] if def.size() > 3 else ""
	if flag0 == "terrain_shader" or flag0 == "creek" or flag0 == "crop_fin":
		var sm := _shader_mat(key, flag0)
		DirAccess.make_dir_recursive_absolute(RES + "mats")
		ResourceSaver.save(sm, path)
		var ld: Material = load(path)
		_cache[key] = ld
		return ld
	var m := StandardMaterial3D.new()
	m.resource_name = key
	m.albedo_color = def[1]
	m.roughness = 0.9
	var tex: String = def[0]
	if tex != "":
		m.albedo_texture = load(TEX + tex + ".png")
		m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
		var span: float = float(def[2])
		if span > 0.0:
			m.uv1_triplanar = true
			m.uv1_world_triplanar = true
			m.uv1_scale = Vector3.ONE / span
	var flag: String = def[3] if def.size() > 3 else ""
	match flag:
		"vcol":
			m.vertex_color_use_as_albedo = true
		"metal":
			# low metallic + rough: indoor railings / fixtures must not mirror the outdoor sky (gl_compatibility)
			m.metallic = 0.2
			m.roughness = 0.6
		"glass":
			m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			m.metallic = 0.3
			m.roughness = 0.08
			m.cull_mode = BaseMaterial3D.CULL_DISABLED
		"twosided":
			m.cull_mode = BaseMaterial3D.CULL_DISABLED
		"water":
			m.metallic = 0.2
			m.roughness = 0.1
		"creek":
			# shallow murky trickle: dark, a soft sheen, no mirror (the sky must not turn it bright blue)
			m.metallic = 0.0
			m.roughness = 0.8
			m.metallic_specular = 0.2
		"emit":
			m.emission_enabled = true
			m.emission = def[1]
			m.emission_energy_multiplier = 1.0
		"pool":
			# fake light pool under a street lamp (additive radial gradient on the ground), shown only at night
			var g := Gradient.new()
			g.set_color(0, Color(1, 1, 1, 1))
			g.set_color(1, Color(1, 1, 1, 0))
			g.add_point(0.45, Color(1, 1, 1, 0.45))
			var gt := GradientTexture2D.new()
			gt.gradient = g
			gt.fill = GradientTexture2D.FILL_RADIAL
			gt.fill_from = Vector2(0.5, 0.5)
			gt.fill_to = Vector2(1.0, 0.5)
			gt.width = 128
			gt.height = 128
			m.albedo_texture = gt
			m.albedo_color = Color(def[1].r, def[1].g, def[1].b, 0.32)
			m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
			m.no_depth_test = false
			m.disable_receive_shadows = true
	DirAccess.make_dir_recursive_absolute(RES + "mats")
	ResourceSaver.save(m, path)
	var loaded: Material = load(path)
	_cache[key] = loaded
	return loaded


## Ground and creek shaders (assets/world2/*.gdshader, gl_compatibility safe).
static func _shader_mat(key: String, flag: String) -> ShaderMaterial:
	var sm := ShaderMaterial.new()
	sm.resource_name = key
	if flag == "crop_fin":
		sm.shader = load("res://assets/world2/crop_fin.gdshader")
		sm.set_shader_parameter("stalks", load(TEX + str(MATS[key][0]) + ".png"))
	elif flag == "terrain_shader":
		sm.shader = load("res://assets/world2/terrain2.gdshader")
		sm.set_shader_parameter("grass_tex", load(TEX + "grass.png"))
		sm.set_shader_parameter("dirt_tex", load(TEX + "soil.png"))        # tools/worldgen2/make_ground_tex.py
		sm.set_shader_parameter("rock_tex", load(TEX + "rock_face.png"))
	else:
		sm.shader = load("res://assets/world2/creek_water.gdshader")
		var nz := FastNoiseLite.new()
		nz.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
		nz.frequency = 0.03
		nz.fractal_octaves = 3
		var nt := NoiseTexture2D.new()
		nt.width = 256
		nt.height = 256
		nt.seamless = true
		nt.as_normal_map = true
		nt.bump_strength = 6.0
		nt.noise = nz
		nt.generate_mipmaps = true
		sm.set_shader_parameter("ripples", nt)
	return sm


static func reset() -> void:
	_cache.clear()


## Mesh accumulator: geometry per material key, built into one ArrayMesh (a surface per key, sorted by key).
class Acc:
	var _st: Dictionary = {}
	var tris: int = 0

	func _s(key: String) -> SurfaceTool:
		if not _st.has(key):
			var s := SurfaceTool.new()
			s.begin(Mesh.PRIMITIVE_TRIANGLES)
			_st[key] = s
		return _st[key]

	func is_empty() -> bool:
		return _st.is_empty()

	## Quad from 4 corners listed counter-clockwise as seen from the side it faces; uv optional (4 Vector2).
	func quad(key: String, p: Array, uv: Array = [], col := Color.WHITE) -> void:
		var s := _s(key)
		var n: Vector3 = (p[1] - p[0]).cross(p[2] - p[0]).normalized()
		var uvs: Array = uv if uv.size() == 4 else [Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)]
		for i in [0, 2, 1, 0, 3, 2]:
			s.set_normal(n)
			s.set_color(col)
			s.set_uv(uvs[i])
			s.add_vertex(p[i])
		tris += 2

	## Triangle, counter-clockwise as seen from its front.
	func tri(key: String, a: Vector3, b: Vector3, c: Vector3, col := Color.WHITE) -> void:
		var s := _s(key)
		var n: Vector3 = (b - a).cross(c - a).normalized()
		for v in [a, c, b]:
			s.set_normal(n)
			s.set_color(col)
			s.set_uv(Vector2(v.x, v.z))
			s.add_vertex(v)
		tris += 1

	## Triangle with per-vertex normals (smooth shading that matches neighbouring terrain), counter-clockwise from the front.
	func tri_n(key: String, a: Vector3, b: Vector3, c: Vector3, na: Vector3, nb: Vector3, nc: Vector3, col := Color.WHITE) -> void:
		var s := _s(key)
		for k in [[a, na], [c, nc], [b, nb]]:
			s.set_normal(k[1])
			s.set_color(col)
			s.set_uv(Vector2((k[0] as Vector3).x, (k[0] as Vector3).z))
			s.add_vertex(k[0])
		tris += 1

	## Triangle with explicit UVs, counter-clockwise as seen from its front.
	func tri_uv(key: String, a: Vector3, b: Vector3, c: Vector3, ua: Vector2, ub: Vector2, uc: Vector2, col := Color.WHITE) -> void:
		var s := _s(key)
		var n: Vector3 = (b - a).cross(c - a).normalized()
		for k in [[a, ua], [c, uc], [b, ub]]:
			s.set_normal(n)
			s.set_color(col)
			s.set_uv(k[1])
			s.add_vertex(k[0])
		tris += 1

	## Box centred at c, size sz, oriented by basis b. skip: faces to leave out ("-y" bottom etc.).
	func box(key: String, c: Vector3, sz: Vector3, b := Basis.IDENTITY, skip: Array = []) -> void:
		if sz.x <= 0.001 or sz.y <= 0.001 or sz.z <= 0.001:
			return
		var h := sz * 0.5
		var P := func(x: float, y: float, z: float) -> Vector3: return c + b * Vector3(x * h.x, y * h.y, z * h.z)
		if not skip.has("+y"):
			quad(key, [P.call(-1, 1, 1), P.call(1, 1, 1), P.call(1, 1, -1), P.call(-1, 1, -1)])
		if not skip.has("-y"):
			quad(key, [P.call(-1, -1, -1), P.call(1, -1, -1), P.call(1, -1, 1), P.call(-1, -1, 1)])
		if not skip.has("+z"):
			quad(key, [P.call(-1, -1, 1), P.call(1, -1, 1), P.call(1, 1, 1), P.call(-1, 1, 1)])
		if not skip.has("-z"):
			quad(key, [P.call(1, -1, -1), P.call(-1, -1, -1), P.call(-1, 1, -1), P.call(1, 1, -1)])
		if not skip.has("+x"):
			quad(key, [P.call(1, -1, 1), P.call(1, -1, -1), P.call(1, 1, -1), P.call(1, 1, 1)])
		if not skip.has("-x"):
			quad(key, [P.call(-1, -1, -1), P.call(-1, -1, 1), P.call(-1, 1, 1), P.call(-1, 1, -1)])

	## Axis-aligned box from min corner to max corner.
	func aabb(key: String, lo: Vector3, hi: Vector3, skip: Array = []) -> void:
		box(key, (lo + hi) * 0.5, hi - lo, Basis.IDENTITY, skip)

	## Vertical cylinder (n sides) from y0 to y1, radius r, centre (x, z); caps optional.
	func cylinder(key: String, cx: float, cz: float, y0: float, y1: float, r: float, n: int = 16, caps: bool = true) -> void:
		for i in n:
			var a0 := TAU * float(i) / n
			var a1 := TAU * float(i + 1) / n
			var p0 := Vector3(cx + cos(a0) * r, y0, cz + sin(a0) * r)
			var p1 := Vector3(cx + cos(a1) * r, y0, cz + sin(a1) * r)
			quad(key, [p1, p0, p0 + Vector3(0, y1 - y0, 0), p1 + Vector3(0, y1 - y0, 0)])
			if caps:
				tri(key, Vector3(cx, y1, cz), Vector3(p1.x, y1, p1.z), Vector3(p0.x, y1, p0.z))

	## Cone/dome cap: ring at y0 radius r up to apex at y1.
	func cone(key: String, cx: float, cz: float, y0: float, y1: float, r: float, n: int = 16) -> void:
		for i in n:
			var a0 := TAU * float(i) / n
			var a1 := TAU * float(i + 1) / n
			tri(key, Vector3(cx, y1, cz), Vector3(cx + cos(a1) * r, y0, cz + sin(a1) * r), Vector3(cx + cos(a0) * r, y0, cz + sin(a0) * r))

	func build() -> ArrayMesh:
		var mesh := ArrayMesh.new()
		var keys: Array = _st.keys()
		keys.sort()
		for k in keys:
			var s: SurfaceTool = _st[k]
			s.commit(mesh)
			mesh.surface_set_material(mesh.get_surface_count() - 1, W2KitMat.get_mat(k))
		return mesh


## Indirection so the inner class can reach the static material cache.
class W2KitMat:
	static func get_mat(k: String) -> Material:
		return load("res://tools/worldgen2/w2_kit.gd").mat(k)

extends Node
## Dead Acres 2 light manager. The bake gives every room a ceiling fixture (emissive panel in the building's Interior
## mesh + a hidden OmniLight3D in group "w2_light") and every street lamp an emissive lens + a hidden SpotLight3D in
## group "w2_street_light" + a fake light pool on the ground (one merged mesh, StreetLights/LampPools).
## gl_compatibility lights at most 8 omni + 8 spot lights per mesh and 32 lights per frame, so only the few lights
## nearest the camera are switched on: up to `max_interior` room lights (the camera's own building and storey when
## it is indoors; omni lights have no shadows, so other storeys would leak through the slabs) and, at night, up to
## `max_street` street lamps. Far lamps still read as lit through their emissive lens / pool. Fixtures stay on day
## and night (rooms must stay readable); a few rooms have a flickering tube.

@export var enabled: bool = true
@export var max_interior: int = 8
@export var max_street: int = 6
@export var interior_radius: float = 26.0
@export var street_radius: float = 70.0
@export var interval: float = 0.2
## street lamps switch on below this daylight (DayNight.get_darkness(): 0 day .. 1 night)
@export var night_threshold: float = 0.4

## Baked material folder (fixture emission). scenes/world3/world3.tscn sets its own.
@export var mat_dir := "res://scenes/world2/baked/res/mats/"

var _int: Array = []      # [{node: OmniLight3D, pos: Vector3, b: int, fy: float, e: float, flick: bool}]
var _st: Array = []       # [{node: SpotLight3D, pos: Vector3, e: float}]
var _blds: Array = []     # [{inv: Transform3D, half: Vector2, y0: float, y1: float, c: Vector3, r: float}]
var _on_int: Array = []   # indices into _int currently visible
var _on_st: Array = []
var _pools: Array = []    # MeshInstance3D (night only)
var _mats: Dictionary = {}
var _daynight: Node = null
var _t := 0.0
var _phase := 0.0
var _night := -1          # -1 unknown, 0 day, 1 night
var stats := {"interior": 0, "street": 0, "active_interior": 0, "active_street": 0}


func _ready() -> void:
	if not enabled:
		set_process(false)
		return
	_collect.call_deferred()


func _collect() -> void:
	var bmap := {}
	for n in get_tree().get_nodes_in_group("w2_light"):
		if not (n is OmniLight3D):
			continue
		var bld: Node3D = (n as Node).get_parent().get_parent() as Node3D
		var bi: int = int(bmap.get(bld, -1))
		if bi < 0:
			bi = _blds.size()
			bmap[bld] = bi
			var fp: Vector2 = bld.get_meta("footprint", Vector2(10, 10))
			var gx: Transform3D = bld.global_transform
			_blds.append({"inv": gx.affine_inverse(), "half": fp * 0.5 + Vector2(0.2, 0.2), "y0": gx.origin.y - 0.5,
				"y1": gx.origin.y + float(bld.get_meta("floors", 1)) * 4.0 + 1.0, "c": gx.origin, "r": fp.length() * 0.5 + 2.0})
		var o := n as OmniLight3D
		o.visible = false
		var k: String = str(o.get_meta("kind", ""))
		# corridors / stairs / halls are lit first (the long windowless spaces the player walks through), rooms after
		var w: float = 0.3 if k in ["corridor", "hotel_corridor", "stairwell"] else 1.0
		_int.append({"node": o, "pos": o.global_position, "b": bi, "fy": bld.global_position.y + float(o.get_meta("fy", 0.0)),
			"e": float(o.get_meta("base_energy", o.light_energy)), "flick": bool(o.get_meta("flicker", false)), "w": w})
	for n in get_tree().get_nodes_in_group("w2_street_light"):
		if n is Light3D:
			(n as Light3D).visible = false
			_st.append({"node": n, "pos": (n as Node3D).global_position, "e": (n as Light3D).light_energy})
	for n in get_tree().get_nodes_in_group("w2_lamp_pool"):
		if n is GeometryInstance3D:
			_pools.append(n)
	for k in ["lamp_warm", "lamp_cool", "lamp_lens"]:
		var p: String = mat_dir + k + ".tres"
		if ResourceLoader.exists(p):
			_mats[k] = load(p)
	_daynight = get_tree().get_first_node_in_group("daynight")
	stats["interior"] = _int.size()
	stats["street"] = _st.size()
	print("[World2] lights: %d room lights in %d buildings, %d street lamps (max %d + %d on)" % [_int.size(), _blds.size(), _st.size(), max_interior, max_street])


func darkness() -> float:
	if _daynight != null and _daynight.has_method("get_darkness"):
		return float(_daynight.get_darkness())
	return 0.0


func _process(delta: float) -> void:
	if _int.is_empty() and _st.is_empty():
		return
	_phase += delta
	# flickering tubes among the active lights
	for i in _on_int:
		var L: Dictionary = _int[i]
		if L["flick"]:
			var o: OmniLight3D = L["node"]
			var s := sin(_phase * 23.0 + float(i)) + sin(_phase * 7.3 + float(i) * 1.7)
			o.light_energy = float(L["e"]) * (0.15 if s > 1.35 else (0.7 if s > 1.0 else 1.0)) * _int_scale
	_t -= delta
	if _t > 0.0:
		return
	_t = interval
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	update_for(cam.global_position)


var _int_scale := 1.0


## Picks the lights for a camera position (also called by tests).
func update_for(c: Vector3) -> void:
	var dark := darkness()
	var night := 1 if dark >= night_threshold else 0
	_int_scale = lerpf(0.8, 1.0, dark)
	if night != _night:
		_night = night
		for p in _pools:
			if is_instance_valid(p):
				(p as GeometryInstance3D).visible = night == 1
	for k in _mats:
		var m := _mats[k] as BaseMaterial3D
		if m != null:
			match k:
				"lamp_lens":
					m.emission_energy_multiplier = 3.0 if night == 1 else 0.0
				"lamp_cool":
					m.emission_energy_multiplier = lerpf(0.35, 0.9, dark)
				_:
					m.emission_energy_multiplier = lerpf(0.6, 1.5, dark)
	# building + storey the camera is in
	var inside := -1
	var cam_fy := -INF
	for bi in _blds.size():
		var b: Dictionary = _blds[bi]
		if (b["c"] as Vector3).distance_squared_to(c) > float(b["r"]) * float(b["r"]):
			continue
		var lc: Vector3 = (b["inv"] as Transform3D) * c
		var hh: Vector2 = b["half"]
		if absf(lc.x) <= hh.x and absf(lc.z) <= hh.y and c.y >= float(b["y0"]) and c.y <= float(b["y1"]):
			inside = bi
			break
	var cand: Array = []
	var r2 := interior_radius * interior_radius
	for i in _int.size():
		var L: Dictionary = _int[i]
		var d2: float = (L["pos"] as Vector3).distance_squared_to(c)
		if d2 > r2:
			continue
		if inside >= 0:
			if int(L["b"]) != inside:
				continue
			# own storey only: the light's floor is the highest floor at or below the camera's feet
			var fy: float = L["fy"]
			if c.y < fy - 0.3 or c.y > fy + 3.6:
				continue
		cand.append([d2 * float(L["w"]), i])
	cand.sort_custom(func(a, b): return a[0] < b[0])
	var want: Array = []
	for k in mini(max_interior, cand.size()):
		want.append(int(cand[k][1]))
	for i in _on_int:
		if not want.has(i):
			(_int[i]["node"] as Light3D).visible = false
	for i in want:
		var o: OmniLight3D = _int[i]["node"]
		o.visible = true
		o.light_energy = float(_int[i]["e"]) * _int_scale
	_on_int = want
	# street lamps at night
	var swant: Array = []
	if night == 1:
		var sc: Array = []
		var sr2 := street_radius * street_radius
		for i in _st.size():
			var d2s: float = (_st[i]["pos"] as Vector3).distance_squared_to(c)
			if d2s <= sr2:
				sc.append([d2s, i])
		sc.sort_custom(func(a, b): return a[0] < b[0])
		for k in mini(max_street, sc.size()):
			swant.append(int(sc[k][1]))
	for i in _on_st:
		if not swant.has(i):
			(_st[i]["node"] as Light3D).visible = false
	for i in swant:
		(_st[i]["node"] as Light3D).visible = true
	_on_st = swant
	stats["active_interior"] = _on_int.size()
	stats["active_street"] = _on_st.size()
	stats["inside"] = inside

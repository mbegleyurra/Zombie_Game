extends RefCounted
## Clean low-poly furniture built from merged box geometry, for real-world furniture types that no asset pack in the
## project has (church pew, diner booth, pallet rack, steel lockers, cell bars, privacy curtain, IV stand, gun rack,
## stall partition, tool pegboard, tool chest, steel shelving, partition wall, lectern, donation box).
##
## Every builder returns a Node3D in the same convention as the normalised .glb models used by Interiors2:
## bottom at y = 0, centred on x/z, FRONT (the side a person uses) facing +Z, meta "size" = bounding size.
## Geometry is merged into one MeshInstance3D per material so node counts stay low.

const MATS := {
	"wood": [Color(0.56, 0.37, 0.21), 0.0, 0.8],
	"wood_dark": [Color(0.36, 0.23, 0.13), 0.0, 0.75],
	"wood_light": [Color(0.78, 0.62, 0.42), 0.0, 0.8],
	"steel": [Color(0.62, 0.65, 0.68), 0.6, 0.45],
	"steel_dark": [Color(0.25, 0.27, 0.29), 0.6, 0.5],
	"steel_grey": [Color(0.45, 0.5, 0.55), 0.4, 0.55],
	"locker": [Color(0.36, 0.45, 0.55), 0.4, 0.5],
	"locker_red": [Color(0.62, 0.16, 0.13), 0.35, 0.5],
	"rack_blue": [Color(0.13, 0.3, 0.62), 0.3, 0.55],
	"rack_orange": [Color(0.92, 0.45, 0.08), 0.3, 0.55],
	"vinyl_red": [Color(0.66, 0.1, 0.1), 0.0, 0.35],
	"chrome": [Color(0.85, 0.87, 0.9), 0.9, 0.2],
	"formica": [Color(0.93, 0.91, 0.86), 0.0, 0.4],
	"curtain": [Color(0.62, 0.78, 0.8), 0.0, 0.9],
	"iron": [Color(0.18, 0.18, 0.2), 0.7, 0.45],
	"white": [Color(0.93, 0.94, 0.95), 0.0, 0.5],
	"black": [Color(0.08, 0.08, 0.09), 0.2, 0.5],
	"plaster": [Color(0.86, 0.84, 0.8), 0.0, 0.9],
	"cork": [Color(0.55, 0.42, 0.28), 0.0, 0.9],
	"pegboard": [Color(0.72, 0.58, 0.4), 0.0, 0.85],
	"bag": [Color(0.85, 0.92, 0.95, 0.75), 0.0, 0.2],
	"red": [Color(0.75, 0.12, 0.1), 0.2, 0.5],
	"brass": [Color(0.78, 0.62, 0.25), 0.8, 0.35],
	"olive": [Color(0.3, 0.34, 0.2), 0.1, 0.7],
	"olive_dark": [Color(0.22, 0.25, 0.15), 0.1, 0.7],
	"rope": [Color(0.7, 0.6, 0.42), 0.0, 0.9],
	"stainless": [Color(0.78, 0.8, 0.82), 0.75, 0.3],
	"laminate": [Color(0.55, 0.6, 0.66), 0.0, 0.6],
	"whiteboard": [Color(0.97, 0.97, 0.98), 0.0, 0.2],
	"canvas": [Color(0.86, 0.84, 0.76), 0.0, 0.95],
	"linen": [Color(0.94, 0.93, 0.9), 0.0, 0.95],
	"linen_blue": [Color(0.66, 0.76, 0.86), 0.0, 0.95],
	"plastic_blue": [Color(0.2, 0.45, 0.78), 0.0, 0.5],
	"plastic_white": [Color(0.9, 0.9, 0.88), 0.0, 0.5],
	"paint_red": [Color(0.72, 0.14, 0.12), 0.1, 0.5],
	"paint_blue": [Color(0.16, 0.32, 0.66), 0.1, 0.5],
	"paint_green": [Color(0.22, 0.5, 0.25), 0.1, 0.5],
	"paint_yellow": [Color(0.9, 0.75, 0.15), 0.1, 0.5],
	"paint_white": [Color(0.92, 0.92, 0.9), 0.1, 0.5],
	"flag_blue": [Color(0.12, 0.2, 0.5), 0.0, 0.8],
	"flag_red": [Color(0.7, 0.1, 0.12), 0.0, 0.8],
	"flag_green": [Color(0.18, 0.42, 0.22), 0.0, 0.8],
	"aluminium": [Color(0.8, 0.8, 0.78), 0.7, 0.4],
	"pipe_grey": [Color(0.5, 0.52, 0.5), 0.5, 0.5],
	"binder_a": [Color(0.15, 0.25, 0.55), 0.0, 0.6],
	"binder_b": [Color(0.55, 0.12, 0.12), 0.0, 0.6],
	"binder_c": [Color(0.15, 0.4, 0.2), 0.0, 0.6],
	"cardboard": [Color(0.66, 0.5, 0.32), 0.0, 0.9],
	"purple": [Color(0.4, 0.16, 0.42), 0.0, 0.85],
	# run-4 kinds: bank, liquor store, bookstore / gifts, machine shed
	"glass": [Color(0.78, 0.88, 0.92, 0.28), 0.0, 0.1],
	"bottle_green": [Color(0.12, 0.36, 0.16), 0.0, 0.3],
	"bottle_brown": [Color(0.4, 0.2, 0.07), 0.0, 0.3],
	"bottle_clear": [Color(0.8, 0.84, 0.82), 0.0, 0.3],
	"label_white": [Color(0.9, 0.88, 0.8), 0.0, 0.8],
	"gift_red": [Color(0.75, 0.15, 0.18), 0.0, 0.6],
	"gift_blue": [Color(0.2, 0.35, 0.7), 0.0, 0.6],
	"gift_gold": [Color(0.85, 0.7, 0.25), 0.0, 0.6],
	"book_a": [Color(0.55, 0.15, 0.12), 0.0, 0.8],
	"book_b": [Color(0.15, 0.3, 0.5), 0.0, 0.8],
	"book_c": [Color(0.85, 0.8, 0.65), 0.0, 0.8],
	"book_d": [Color(0.2, 0.42, 0.25), 0.0, 0.8],
	"vault": [Color(0.5, 0.53, 0.55), 0.0, 0.6],
	"belt_red": [Color(0.6, 0.08, 0.1), 0.0, 0.6],
	"implement_red": [Color(0.66, 0.14, 0.1), 0.0, 0.6],
	"rubber": [Color(0.07, 0.07, 0.07), 0.0, 0.85],
}

## Metal / chrome interior props must not mirror the outdoor sky (gl_compatibility reflects the sky environment on
## metallic surfaces even indoors: bright blue fridges, a sky-filled screen at point blank). Brushed-metal look from a
## low metallic value and a rough surface instead.
const MAX_METALLIC := 0.2
const MIN_METAL_ROUGHNESS := 0.55

static var _mat_cache: Dictionary = {}


static func mat(key: String) -> StandardMaterial3D:
	if _mat_cache.has(key):
		return _mat_cache[key]
	var d: Array = MATS[key]
	var m := StandardMaterial3D.new()
	m.resource_name = "prim_" + key
	m.albedo_color = d[0]
	m.metallic = minf(float(d[1]), MAX_METALLIC)
	m.roughness = maxf(float(d[2]), MIN_METAL_ROUGHNESS) if float(d[1]) > 0.0 else float(d[2])
	if (d[0] as Color).a < 1.0:
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_mat_cache[key] = m
	return m


## Collects boxes per material and emits one MeshInstance3D per material.
class MB:
	var tools: Dictionary = {}

	func box(mkey: String, size: Vector3, center: Vector3, rot: Vector3 = Vector3.ZERO) -> void:
		var st: SurfaceTool = tools.get(mkey)
		if st == null:
			st = SurfaceTool.new()
			st.begin(Mesh.PRIMITIVE_TRIANGLES)
			tools[mkey] = st
		var b := Basis.from_euler(rot)
		var h := size * 0.5
		# 6 faces: normal, then two tangent axes
		var faces := [[Vector3.RIGHT, Vector3.BACK, Vector3.UP], [Vector3.LEFT, Vector3.FORWARD, Vector3.UP],
			[Vector3.UP, Vector3.RIGHT, Vector3.BACK], [Vector3.DOWN, Vector3.RIGHT, Vector3.FORWARD],
			[Vector3.BACK, Vector3.LEFT, Vector3.UP], [Vector3.FORWARD, Vector3.RIGHT, Vector3.UP]]
		for f in faces:
			var n: Vector3 = f[0]
			var u: Vector3 = f[1]
			var v: Vector3 = f[2]
			var c := n * h
			var uu := u * h
			var vv := v * h
			var p0 := c - uu - vv
			var p1 := c + uu - vv
			var p2 := c + uu + vv
			var p3 := c - uu + vv
			var wn := b * n
			# ensure counter-clockwise winding seen from outside (Godot front faces are clockwise in its convention)
			var tri := [p0, p2, p1, p0, p3, p2]
			if (p1 - p0).cross(p2 - p0).dot(n) < 0.0:
				tri = [p0, p1, p2, p0, p2, p3]
			for p in tri:
				st.set_normal(wn)
				st.add_vertex(center + b * (p as Vector3))



static func _emit(mb: MB, root: Node3D) -> void:
	for k in mb.tools:
		var st: SurfaceTool = mb.tools[k]
		var mesh: ArrayMesh = st.commit()
		mesh.surface_set_material(0, mat(k))
		var mi := MeshInstance3D.new()
		mi.name = "Mesh_" + str(k)
		mi.mesh = mesh
		root.add_child(mi)


static func _finish(mb: MB, size: Vector3, name: String) -> Node3D:
	var root := Node3D.new()
	root.name = name
	_emit(mb, root)
	root.set_meta("size", size)
	return root


## Church pew: seat, slightly reclined backrest at -Z, solid end panels, hymnal shelf on the back. Front (seat) +Z.
static func pew(length: float) -> Node3D:
	var mb := MB.new()
	var d := 0.62
	var hx := length * 0.5
	mb.box("wood", Vector3(length - 0.1, 0.05, 0.44), Vector3(0, 0.44, 0.07))                       # seat
	mb.box("wood", Vector3(length - 0.1, 0.5, 0.04), Vector3(0, 0.72, -0.19), Vector3(-0.12, 0, 0))   # backrest
	mb.box("wood_dark", Vector3(length - 0.1, 0.06, 0.05), Vector3(0, 0.98, -0.22))                  # top rail
	mb.box("wood", Vector3(length - 0.1, 0.12, 0.03), Vector3(0, 0.2, 0.26))                          # front apron
	mb.box("wood_dark", Vector3(length - 0.1, 0.03, 0.12), Vector3(0, 0.62, -0.29))                   # hymnal shelf
	for sx in [-1.0, 1.0]:
		mb.box("wood_dark", Vector3(0.05, 1.0, d), Vector3(sx * (hx - 0.025), 0.5, -0.0))            # end panels
	return _finish(mb, Vector3(length, 1.01, d), "Pew")


## Diner booth bench: upholstered seat + tall back at -Z on a panelled base. Front +Z.
static func booth_bench(length: float) -> Node3D:
	var mb := MB.new()
	mb.box("wood_dark", Vector3(length, 0.36, 0.5), Vector3(0, 0.18, 0.02))
	mb.box("vinyl_red", Vector3(length - 0.04, 0.1, 0.48), Vector3(0, 0.41, 0.04))
	mb.box("wood_dark", Vector3(length, 1.15, 0.1), Vector3(0, 0.575, -0.23))
	mb.box("vinyl_red", Vector3(length - 0.04, 0.6, 0.1), Vector3(0, 0.78, -0.15), Vector3(-0.08, 0, 0))
	mb.box("chrome", Vector3(length, 0.03, 0.12), Vector3(0, 1.16, -0.23))
	return _finish(mb, Vector3(length, 1.18, 0.56), "BoothBench")


## Diner table: formica top with chrome edge on a single pedestal.
static func diner_table(w: float, d: float) -> Node3D:
	var mb := MB.new()
	mb.box("formica", Vector3(w, 0.035, d), Vector3(0, 0.74, 0))
	mb.box("chrome", Vector3(w + 0.02, 0.025, d + 0.02), Vector3(0, 0.715, 0))
	mb.box("chrome", Vector3(0.08, 0.68, 0.08), Vector3(0, 0.37, 0))
	mb.box("steel_dark", Vector3(0.5, 0.03, 0.5), Vector3(0, 0.015, 0))
	return _finish(mb, Vector3(w + 0.02, 0.76, maxf(d + 0.02, 0.5)), "DinerTable")


## Selective pallet rack: blue upright frames, orange step beams. bays x 2.7 m, depth 1.1 m. Front +Z (both faces open).
## Returns the rack; meta "levels" = Array of beam-top heights (first entry 0.0 = floor level).
static func pallet_rack(bays: int, levels: int, level_h: float) -> Node3D:
	var mb := MB.new()
	var bw := 2.7
	var d := 1.1
	var L := bays * bw
	var H := levels * level_h + 0.15
	var tops: Array = [0.0]
	for i in bays + 1:
		var x := -L * 0.5 + i * bw
		x = clampf(x, -L * 0.5 + 0.045, L * 0.5 - 0.045)
		for zz in [-d * 0.5 + 0.045, d * 0.5 - 0.045]:
			mb.box("rack_blue", Vector3(0.09, H, 0.09), Vector3(x, H * 0.5, zz))
			mb.box("rack_blue", Vector3(0.2, 0.01, 0.15), Vector3(x, 0.005, zz))   # base plate
		var nb := int(H / 0.9)
		for k in nb:
			mb.box("rack_blue", Vector3(0.04, 0.04, d - 0.1), Vector3(x, 0.3 + k * 0.9, 0))
			if k < nb - 1:
				var ang := atan2(0.9, d - 0.1)
				mb.box("rack_blue", Vector3(0.03, sqrt(0.81 + pow(d - 0.1, 2)), 0.03), Vector3(x, 0.75 + k * 0.9, 0), Vector3(ang - PI * 0.5, 0, 0))
	for lv in range(1, levels + 1):
		var y := lv * level_h
		tops.append(y + 0.06)
		for zz in [-d * 0.5 + 0.06, d * 0.5 - 0.06]:
			mb.box("rack_orange", Vector3(L - 0.02, 0.12, 0.05), Vector3(0, y, zz))
	var r := _finish(mb, Vector3(L, H, d), "PalletRack")
	r.set_meta("levels", tops)
	r.set_meta("bay_w", bw)
	return r


## Bank of steel lockers (0.38 m wide each), louvred doors with handles. Front +Z.
static func locker_bank(n: int, colour: String = "locker") -> Node3D:
	var mb := MB.new()
	var w := 0.38
	var h := 1.83
	var d := 0.46
	var L := n * w
	mb.box(colour, Vector3(L, 0.08, d - 0.04), Vector3(0, 0.04, -0.02))                # plinth
	mb.box(colour, Vector3(L, h - 0.08, d - 0.03), Vector3(0, 0.04 + (h - 0.08) * 0.5, -0.015))
	for i in n:
		var x := -L * 0.5 + (i + 0.5) * w
		mb.box("steel_grey", Vector3(w - 0.03, h - 0.14, 0.02), Vector3(x, 0.1 + (h - 0.14) * 0.5, d * 0.5 - 0.02))
		for k in 4:
			mb.box("steel_dark", Vector3(w - 0.14, 0.012, 0.012), Vector3(x, h - 0.2 - k * 0.04, d * 0.5 - 0.005))
			mb.box("steel_dark", Vector3(w - 0.14, 0.012, 0.012), Vector3(x, 0.25 + k * 0.04, d * 0.5 - 0.005))
		mb.box("chrome", Vector3(0.025, 0.12, 0.03), Vector3(x + w * 0.5 - 0.06, 1.0, d * 0.5 + 0.005))
	return _finish(mb, Vector3(L, h, d + 0.02), "Lockers")


## Two-door steel cabinet (armory gun cabinet / evidence / medical / storage). Front +Z.
static func steel_cabinet(w: float, h: float, d: float, colour: String = "steel_grey") -> Node3D:
	var mb := MB.new()
	mb.box(colour, Vector3(w, h - 0.06, d - 0.02), Vector3(0, 0.06 + (h - 0.06) * 0.5, -0.01))
	mb.box("steel_dark", Vector3(w - 0.04, 0.06, d - 0.06), Vector3(0, 0.03, -0.01))
	for sx in [-1.0, 1.0]:
		mb.box(colour, Vector3(w * 0.5 - 0.03, h - 0.14, 0.02), Vector3(sx * w * 0.25, 0.1 + (h - 0.14) * 0.5, d * 0.5))
		mb.box("chrome", Vector3(0.02, 0.18, 0.03), Vector3(sx * 0.04, h * 0.55, d * 0.5 + 0.015))
	return _finish(mb, Vector3(w, h, d + 0.03), "SteelCabinet")


## Red cross panel for a medical cabinet door (added on top of steel_cabinet "white").
static func med_cabinet(w: float, h: float, d: float) -> Node3D:
	var root := steel_cabinet(w, h, d, "white")
	var mb := MB.new()
	mb.box("red", Vector3(0.22, 0.06, 0.01), Vector3(-w * 0.25, h * 0.75, d * 0.5 + 0.017))
	mb.box("red", Vector3(0.06, 0.22, 0.01), Vector3(-w * 0.25, h * 0.75, d * 0.5 + 0.017))
	_emit(mb, root)
	return root


## Free-standing rifle rack: base with notches + top retaining bar, long guns standing upright. Front +Z.
## `guns` = Array of Node3D gun models already oriented barrel-up (Interiors2 supplies them); spacing 0.22 m.
static func gun_rack(slots: int) -> Node3D:
	var mb := MB.new()
	var L := slots * 0.22 + 0.2
	mb.box("wood_dark", Vector3(L, 0.12, 0.34), Vector3(0, 0.06, 0))
	mb.box("wood_dark", Vector3(L, 0.05, 0.12), Vector3(0, 1.05, -0.1))
	for sx in [-1.0, 1.0]:
		mb.box("wood_dark", Vector3(0.06, 1.3, 0.34), Vector3(sx * (L * 0.5 - 0.03), 0.65, 0))
	mb.box("wood_dark", Vector3(L, 1.3, 0.03), Vector3(0, 0.65, -0.155))
	for i in slots:
		var x := -L * 0.5 + 0.1 + (i + 0.5) * 0.22
		mb.box("black", Vector3(0.05, 0.02, 0.12), Vector3(x, 0.125, 0.02))
	var r := _finish(mb, Vector3(L, 1.3, 0.34), "GunRack")
	r.set_meta("slot_x0", -L * 0.5 + 0.1 + 0.11)
	return r


## Wall of cell bars (square steel bars at 0.13 m, flat bands top/middle/bottom) with a hinged door section of width
## `door_w` centred at `door_x` (local). Thin: depth 0.08. Front +Z.
static func cell_bars(length: float, h: float, door_x: float, door_w: float) -> Node3D:
	var mb := MB.new()
	var n := int(length / 0.13)
	for i in n + 1:
		var x := -length * 0.5 + 0.03 + i * ((length - 0.06) / n)
		mb.box("iron", Vector3(0.025, h, 0.025), Vector3(x, h * 0.5, 0))
	for y in [0.04, 1.05, h - 0.04]:
		mb.box("iron", Vector3(length, 0.06, 0.06), Vector3(0, y, 0))
	# door post at the doorway edge (door_x = local x of the edge, door_w unused when 0) + lock box
	mb.box("iron", Vector3(0.07, h, 0.08), Vector3(clampf(door_x, -length * 0.5 + 0.035, length * 0.5 - 0.035), h * 0.5, 0))
	if door_w > 0.0:
		mb.box("steel_dark", Vector3(0.16, 0.22, 0.1), Vector3(door_x + door_w * 0.5 - 0.12, 1.05, 0.02))
	return _finish(mb, Vector3(length, h, 0.1), "CellBars")


## Hospital privacy curtain on a ceiling-hung rail, running along local X (length), folds hanging to 0.3 m.
static func curtain(length: float, rail_h: float) -> Node3D:
	var mb := MB.new()
	mb.box("chrome", Vector3(length, 0.03, 0.04), Vector3(0, rail_h, 0))
	var n := maxi(3, int(length / 0.16))
	var seg := length / n
	for i in n:
		var x := -length * 0.5 + (i + 0.5) * seg
		var zz := 0.012 if i % 2 == 0 else -0.012
		# shallow zig-zag folds, each panel slightly wider than its pitch so neighbours overlap (no see-through gaps)
		mb.box("curtain", Vector3(seg * 1.12, rail_h - 0.33, 0.012), Vector3(x, 0.3 + (rail_h - 0.33) * 0.5, zz), Vector3(0, 0.15 if i % 2 == 0 else -0.15, 0))
	for sx in [-1.0, 1.0]:
		mb.box("chrome", Vector3(0.025, 0.025, 0.025), Vector3(sx * length * 0.5, rail_h, 0))
	return _finish(mb, Vector3(length, rail_h + 0.02, 0.12), "Curtain")


## IV drip stand: five-leg castor base, pole, hooks and a fluid bag.
static func iv_stand() -> Node3D:
	var mb := MB.new()
	for k in 5:
		var a := k * TAU / 5.0
		mb.box("chrome", Vector3(0.025, 0.02, 0.26), Vector3(sin(a) * 0.12, 0.05, cos(a) * 0.12), Vector3(0, a, 0))
		mb.box("black", Vector3(0.04, 0.04, 0.04), Vector3(sin(a) * 0.24, 0.02, cos(a) * 0.24))
	mb.box("chrome", Vector3(0.022, 1.85, 0.022), Vector3(0, 0.98, 0))
	mb.box("chrome", Vector3(0.3, 0.015, 0.015), Vector3(0, 1.88, 0))
	mb.box("bag", Vector3(0.12, 0.2, 0.04), Vector3(0.12, 1.74, 0))
	mb.box("bag", Vector3(0.008, 0.6, 0.008), Vector3(0.12, 1.35, 0))
	return _finish(mb, Vector3(0.52, 1.9, 0.52), "IVStand")


## Livestock stall side partition: two posts and horizontal boards (1.4 m), running along local Z (depth `length`).
static func stall_partition(length: float) -> Node3D:
	var mb := MB.new()
	for zz in [-length * 0.5 + 0.06, length * 0.5 - 0.06]:
		mb.box("wood_dark", Vector3(0.12, 1.5, 0.12), Vector3(0, 0.75, zz))
	for k in 5:
		mb.box("wood", Vector3(0.04, 0.18, length - 0.12), Vector3(0, 0.25 + k * 0.26, 0))
	return _finish(mb, Vector3(0.12, 1.5, length), "StallPartition")


## Pegboard tool rack mounted on a wall (bottom edge at `y0`), tools hung by Interiors2. Front +Z, depth 0.05.
static func pegboard(w: float, h: float) -> Node3D:
	var mb := MB.new()
	mb.box("pegboard", Vector3(w, h, 0.02), Vector3(0, h * 0.5, -0.015))
	mb.box("wood_dark", Vector3(w + 0.04, 0.04, 0.04), Vector3(0, 0.0, -0.005))
	mb.box("wood_dark", Vector3(w + 0.04, 0.04, 0.04), Vector3(0, h, -0.005))
	return _finish(mb, Vector3(w + 0.04, h + 0.04, 0.05), "Pegboard")


## Rolling mechanic's tool chest: red steel cabinet with 6 drawers, chrome pulls, castors. Front +Z.
static func tool_chest() -> Node3D:
	var mb := MB.new()
	var w := 0.68
	var d := 0.46
	mb.box("locker_red", Vector3(w, 0.9, d), Vector3(0, 0.55, 0))
	mb.box("black", Vector3(w, 0.03, d), Vector3(0, 1.015, 0))
	for k in 6:
		var y := 0.17 + k * 0.14
		mb.box("steel_dark", Vector3(w - 0.04, 0.008, 0.01), Vector3(0, y, d * 0.5 + 0.002))
		mb.box("chrome", Vector3(w - 0.2, 0.02, 0.025), Vector3(0, y + 0.07, d * 0.5 + 0.012))
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			mb.box("black", Vector3(0.06, 0.1, 0.06), Vector3(sx * (w * 0.5 - 0.05), 0.05, sz * (d * 0.5 - 0.05)))
	return _finish(mb, Vector3(w, 1.03, d + 0.03), "ToolChest")


## Steel shelving unit (4 shelves). Front +Z. meta "shelves" = shelf top heights.
static func steel_shelf(w: float, h: float, d: float) -> Node3D:
	var mb := MB.new()
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			mb.box("steel_grey", Vector3(0.035, h, 0.035), Vector3(sx * (w * 0.5 - 0.02), h * 0.5, sz * (d * 0.5 - 0.02)))
	var tops: Array = []
	for k in 4:
		var y := 0.12 + k * (h - 0.2) / 3.0
		mb.box("steel", Vector3(w, 0.025, d), Vector3(0, y, 0))
		tops.append(y + 0.0125)
	var r := _finish(mb, Vector3(w, h, d), "SteelShelf")
	r.set_meta("shelves", tops)
	return r


## Plastered stud partition wall segment along local X, 0.1 m thick.
static func partition(length: float, h: float) -> Node3D:
	var mb := MB.new()
	mb.box("plaster", Vector3(length, h, 0.1), Vector3(0, h * 0.5, 0))
	mb.box("wood_dark", Vector3(length + 0.002, 0.08, 0.104), Vector3(0, 0.04, 0))
	return _finish(mb, Vector3(length, h, 0.1), "Partition")


## Church lectern: slanted reading top on a solid post. Front (reader side) +Z.
static func lectern() -> Node3D:
	var mb := MB.new()
	mb.box("wood_dark", Vector3(0.5, 0.06, 0.45), Vector3(0, 0.03, 0))
	mb.box("wood", Vector3(0.3, 1.0, 0.3), Vector3(0, 0.55, -0.02))
	mb.box("wood_dark", Vector3(0.6, 0.04, 0.45), Vector3(0, 1.12, 0.0), Vector3(-0.3, 0, 0))
	mb.box("wood_dark", Vector3(0.6, 0.04, 0.04), Vector3(0, 1.12, 0.22))
	return _finish(mb, Vector3(0.6, 1.22, 0.47), "Lectern")


## Church donation box: locked wooden box with a coin slot on a turned post.
static func donation_box() -> Node3D:
	var mb := MB.new()
	mb.box("wood_dark", Vector3(0.35, 0.05, 0.35), Vector3(0, 0.025, 0))
	mb.box("wood", Vector3(0.1, 0.75, 0.1), Vector3(0, 0.425, 0))
	mb.box("wood_dark", Vector3(0.32, 0.3, 0.26), Vector3(0, 0.95, 0))
	mb.box("black", Vector3(0.12, 0.01, 0.02), Vector3(0, 1.105, 0))
	mb.box("brass", Vector3(0.05, 0.06, 0.01), Vector3(0, 0.95, 0.135))
	return _finish(mb, Vector3(0.35, 1.11, 0.35), "DonationBox")


## Wall-mounted notice/cork board (police, office, fire station). Front +Z, depth 0.04.
static func notice_board(w: float, h: float) -> Node3D:
	var mb := MB.new()
	mb.box("cork", Vector3(w, h, 0.02), Vector3(0, h * 0.5, -0.01))
	mb.box("wood_dark", Vector3(w + 0.05, 0.04, 0.04), Vector3(0, 0, 0))
	mb.box("wood_dark", Vector3(w + 0.05, 0.04, 0.04), Vector3(0, h, 0))
	for sx in [-1.0, 1.0]:
		mb.box("wood_dark", Vector3(0.04, h, 0.04), Vector3(sx * w * 0.5, h * 0.5, 0))
	for k in 5:
		mb.box("white", Vector3(0.2, 0.28, 0.005), Vector3(-w * 0.35 + k * w * 0.17, h * 0.55 + (0.08 if k % 2 == 0 else -0.1), 0.003))
	return _finish(mb, Vector3(w + 0.05, h + 0.04, 0.04), "NoticeBoard")


## Hose reel / fire hose rack on a wall: steel bracket with a coiled red hose (boxes approximating the coil).
static func hose_rack() -> Node3D:
	var mb := MB.new()
	mb.box("steel_dark", Vector3(0.7, 0.7, 0.04), Vector3(0, 0.35, -0.13))
	for k in 12:
		var a := k * TAU / 12.0
		mb.box("red", Vector3(0.2, 0.08, 0.22), Vector3(cos(a) * 0.24, 0.35 + sin(a) * 0.24, 0.0), Vector3(0, 0, a + PI * 0.5))
	return _finish(mb, Vector3(0.7, 0.7, 0.3), "HoseRack")


## Wall-mounted wooden cross (sanctuary). Hangs from its own origin at the bottom of the upright. Front +Z, depth 0.08.
static func wall_cross(h: float) -> Node3D:
	var mb := MB.new()
	mb.box("wood_dark", Vector3(0.12, h, 0.08), Vector3(0, h * 0.5, 0))
	mb.box("wood_dark", Vector3(h * 0.55, 0.12, 0.08), Vector3(0, h * 0.7, 0))
	return _finish(mb, Vector3(h * 0.55, h, 0.08), "WallCross")


## Tall brass altar candlestick with a white candle.
static func candle_stand() -> Node3D:
	var mb := MB.new()
	mb.box("brass", Vector3(0.3, 0.04, 0.3), Vector3(0, 0.02, 0))
	mb.box("brass", Vector3(0.05, 1.15, 0.05), Vector3(0, 0.6, 0))
	mb.box("brass", Vector3(0.14, 0.03, 0.14), Vector3(0, 1.18, 0))
	mb.box("white", Vector3(0.05, 0.28, 0.05), Vector3(0, 1.335, 0))
	return _finish(mb, Vector3(0.3, 1.48, 0.3), "CandleStand")


## Olive military ammunition crate with lid band and rope handles. Front +Z.
static func ammo_crate(w: float = 1.0, h: float = 0.42, d: float = 0.5) -> Node3D:
	var mb := MB.new()
	var olive := "olive"
	mb.box(olive, Vector3(w, h - 0.04, d), Vector3(0, (h - 0.04) * 0.5, 0))
	mb.box("olive_dark", Vector3(w + 0.01, 0.06, d + 0.01), Vector3(0, h - 0.07, 0))
	mb.box("olive_dark", Vector3(w - 0.04, 0.04, d - 0.04), Vector3(0, h - 0.02, 0))
	for sx in [-1.0, 1.0]:
		mb.box("olive_dark", Vector3(0.05, h - 0.06, d + 0.012), Vector3(sx * (w * 0.5 - 0.12), (h - 0.06) * 0.5, 0))
		mb.box("rope", Vector3(0.025, 0.05, 0.16), Vector3(sx * (w * 0.5 + 0.012), h * 0.55, 0))
	mb.box("white", Vector3(w * 0.35, 0.07, 0.004), Vector3(0, h * 0.45, d * 0.5 + 0.002))
	return _finish(mb, Vector3(w + 0.03, h, d + 0.012), "AmmoCrate")



# ======================================================================================================== added for
# the room kinds of round 4 (public WC, vestry, hardware store, briefing, bunks, town hall, commercial kitchen, laundry)

## Toilet cubicle panel: laminate board raised 0.15 m off the floor on chrome feet, along local X, 0.05 thick.
static func wc_panel(length: float, h: float) -> Node3D:
	var mb := MB.new()
	mb.box("laminate", Vector3(length, h - 0.15, 0.03), Vector3(0, 0.15 + (h - 0.15) * 0.5, 0))
	mb.box("chrome", Vector3(length, 0.025, 0.04), Vector3(0, h - 0.0125, 0))
	for sx in [-1.0, 1.0]:
		mb.box("chrome", Vector3(0.04, 0.15, 0.04), Vector3(sx * (length * 0.5 - 0.06), 0.075, 0))
	return _finish(mb, Vector3(length, h, 0.05), "WCPanel")


## Wall-mounted electric hand dryer (bottom at the mount height). Front +Z.
static func hand_dryer() -> Node3D:
	var mb := MB.new()
	mb.box("plastic_white", Vector3(0.28, 0.3, 0.16), Vector3(0, 0.15, -0.02))
	mb.box("chrome", Vector3(0.08, 0.04, 0.06), Vector3(0, 0.02, 0.05))
	mb.box("black", Vector3(0.12, 0.02, 0.01), Vector3(0, 0.22, 0.062))
	return _finish(mb, Vector3(0.28, 0.3, 0.2), "HandDryer")


## Wall-mounted paper towel dispenser. Front +Z.
static func towel_dispenser() -> Node3D:
	var mb := MB.new()
	mb.box("plastic_white", Vector3(0.3, 0.38, 0.12), Vector3(0, 0.19, 0))
	mb.box("black", Vector3(0.2, 0.015, 0.02), Vector3(0, 0.03, 0.055))
	mb.box("linen", Vector3(0.18, 0.06, 0.004), Vector3(0, 0.0, 0.05))
	return _finish(mb, Vector3(0.3, 0.38, 0.12), "TowelDispenser")


## Wall whiteboard: aluminium frame, white face, marker tray and a few scribbles. Front +Z, depth 0.07.
static func whiteboard(w: float, h: float) -> Node3D:
	var mb := MB.new()
	mb.box("whiteboard", Vector3(w, h, 0.02), Vector3(0, h * 0.5, -0.01))
	for y in [0.0, h]:
		mb.box("aluminium", Vector3(w + 0.04, 0.03, 0.035), Vector3(0, y, 0))
	for sx in [-1.0, 1.0]:
		mb.box("aluminium", Vector3(0.03, h, 0.035), Vector3(sx * (w * 0.5 + 0.005), h * 0.5, 0))
	mb.box("aluminium", Vector3(w * 0.6, 0.02, 0.07), Vector3(0, 0.0, 0.03))
	mb.box("plastic_blue", Vector3(0.12, 0.018, 0.018), Vector3(-w * 0.15, 0.02, 0.04))
	mb.box("red", Vector3(0.12, 0.018, 0.018), Vector3(w * 0.05, 0.02, 0.04))
	for k in 6:
		var y := h * 0.78 - k * h * 0.11
		mb.box("black" if k % 3 != 2 else "plastic_blue", Vector3(w * (0.35 + 0.08 * (k % 3)), 0.012, 0.004), Vector3(-w * 0.18 + 0.02 * k, y, 0.002))
	mb.box("red", Vector3(0.25, 0.25, 0.004), Vector3(w * 0.3, h * 0.6, 0.002))
	return _finish(mb, Vector3(w + 0.04, h + 0.03, 0.07), "Whiteboard")


## Ceiling-free video projector box (sits on a table), lens at +Z.
static func projector() -> Node3D:
	var mb := MB.new()
	mb.box("steel_dark", Vector3(0.32, 0.11, 0.26), Vector3(0, 0.065, 0))
	mb.box("black", Vector3(0.08, 0.08, 0.03), Vector3(0.08, 0.065, 0.14))
	for sx in [-1.0, 1.0]:
		mb.box("black", Vector3(0.03, 0.01, 0.03), Vector3(sx * 0.12, 0.005, 0.0))
	return _finish(mb, Vector3(0.32, 0.12, 0.3), "Projector")


## Speaker's podium: closed wooden front, slanted top, speaker side (+Z) open with a shelf.
static func podium() -> Node3D:
	var mb := MB.new()
	mb.box("wood_dark", Vector3(0.65, 0.06, 0.5), Vector3(0, 0.03, 0))
	mb.box("wood", Vector3(0.6, 1.05, 0.04), Vector3(0, 0.56, -0.21))
	for sx in [-1.0, 1.0]:
		mb.box("wood", Vector3(0.04, 1.05, 0.44), Vector3(sx * 0.28, 0.56, 0.0))
	mb.box("wood_dark", Vector3(0.66, 0.04, 0.5), Vector3(0, 1.12, 0.0), Vector3(-0.2, 0, 0))
	mb.box("wood", Vector3(0.52, 0.03, 0.4), Vector3(0, 0.75, 0.02))
	mb.box("brass", Vector3(0.2, 0.12, 0.01), Vector3(0, 0.85, -0.235))
	return _finish(mb, Vector3(0.66, 1.2, 0.52), "Podium")


## Free-standing tool display wall (pegboard on a plinth between two posts); tools are hung by Interiors2.
## Front +Z. meta "board_y0"/"board_h" = pegboard band.
static func slatwall(w: float, h: float) -> Node3D:
	var mb := MB.new()
	var d := 0.4
	mb.box("steel_dark", Vector3(w, 0.12, d), Vector3(0, 0.06, 0))
	mb.box("pegboard", Vector3(w - 0.08, h - 0.15, 0.03), Vector3(0, 0.12 + (h - 0.15) * 0.5, -d * 0.5 + 0.05))
	for sx in [-1.0, 1.0]:
		mb.box("steel_dark", Vector3(0.05, h, 0.08), Vector3(sx * (w * 0.5 - 0.025), h * 0.5, -d * 0.5 + 0.04))
	mb.box("steel_dark", Vector3(w, 0.06, 0.1), Vector3(0, h - 0.03, -d * 0.5 + 0.05))
	mb.box("rack_orange", Vector3(w * 0.6, 0.16, 0.012), Vector3(0, h - 0.18, -d * 0.5 + 0.072))
	var r := _finish(mb, Vector3(w, h, d), "ToolWall")
	r.set_meta("board_z", -d * 0.5 + 0.07)
	return r


## Paint tin (two crossed boxes read as round), colour band label, steel lid.
static func paint_can(colour: String) -> Node3D:
	var mb := MB.new()
	for a in [0.0, PI * 0.25]:
		mb.box("steel", Vector3(0.15, 0.17, 0.15), Vector3(0, 0.085, 0), Vector3(0, a, 0))
		mb.box(colour, Vector3(0.155, 0.1, 0.155), Vector3(0, 0.085, 0), Vector3(0, a, 0))
	mb.box("steel_grey", Vector3(0.12, 0.012, 0.12), Vector3(0, 0.176, 0), Vector3(0, PI * 0.125, 0))
	return _finish(mb, Vector3(0.17, 0.18, 0.17), "PaintCan")


## Small hand tool box: red body, black lid and handle.
static func toolbox_small() -> Node3D:
	var mb := MB.new()
	mb.box("locker_red", Vector3(0.45, 0.15, 0.2), Vector3(0, 0.075, 0))
	mb.box("black", Vector3(0.46, 0.03, 0.21), Vector3(0, 0.165, 0))
	mb.box("black", Vector3(0.2, 0.04, 0.03), Vector3(0, 0.2, 0))
	mb.box("chrome", Vector3(0.04, 0.03, 0.01), Vector3(0, 0.12, 0.105))
	return _finish(mb, Vector3(0.46, 0.22, 0.21), "Toolbox")


## Coil of rope lying flat.
static func rope_coil() -> Node3D:
	var mb := MB.new()
	for layer in 2:
		for k in 10:
			var a := k * TAU / 10.0 + layer * 0.3
			mb.box("rope", Vector3(0.09, 0.045, 0.05), Vector3(cos(a) * 0.12, 0.025 + layer * 0.045, sin(a) * 0.12), Vector3(0, -a + PI * 0.5, 0))
	return _finish(mb, Vector3(0.3, 0.095, 0.3), "Rope")


## Cantilever lumber / pipe rack: steel columns at the back, arms reaching forward (+Z) on four levels with
## planks and pipes lying along X.
static func lumber_rack(length: float) -> Node3D:
	var mb := MB.new()
	var h := 2.2
	var d := 0.75
	var n := maxi(2, int(length / 1.2) + 1)
	for i in n:
		var x := -length * 0.5 + 0.05 + i * (length - 0.1) / (n - 1)
		mb.box("rack_blue", Vector3(0.1, h, 0.12), Vector3(x, h * 0.5, -d * 0.5 + 0.06))
		mb.box("rack_blue", Vector3(0.12, 0.08, d), Vector3(x, 0.04, 0))
		for lv in 4:
			mb.box("rack_orange", Vector3(0.06, 0.06, d - 0.12), Vector3(x, 0.45 + lv * 0.5, 0.06))
	for lv in 4:
		var y := 0.48 + lv * 0.5
		if lv % 2 == 0:
			for k in 5:
				mb.box("wood_light", Vector3(length - 0.04, 0.05, 0.1), Vector3(0, y + 0.03 + (k % 2) * 0.05, -0.2 + k * 0.11))
		else:
			for k in 7:
				mb.box("pipe_grey" if k % 3 != 0 else "white", Vector3(length - 0.1, 0.06, 0.06), Vector3(0, y + 0.03, -0.22 + k * 0.075), Vector3(PI * 0.25, 0, 0))
	return _finish(mb, Vector3(length, h + 0.05, d), "LumberRack")


## Ladder display: three aluminium step ladders standing in a low steel frame. Front +Z.
static func ladder_display() -> Node3D:
	var mb := MB.new()
	var w := 1.5
	mb.box("steel_dark", Vector3(w, 0.08, 0.7), Vector3(0, 0.04, 0))
	mb.box("steel_dark", Vector3(w, 0.05, 0.05), Vector3(0, 1.6, -0.3))
	for sx in [-1.0, 1.0]:
		mb.box("steel_dark", Vector3(0.05, 1.6, 0.05), Vector3(sx * (w * 0.5 - 0.03), 0.8, -0.3))
	for i in 3:
		var x := -0.45 + i * 0.45
		var hh := 1.25 + i * 0.15
		var tilt := 0.16
		for sx in [-1.0, 1.0]:
			# front stiles (with steps) and rear stiles, leaning towards each other
			mb.box("aluminium", Vector3(0.04, hh, 0.05), Vector3(x + sx * 0.17, 0.08 + hh * 0.5, 0.08), Vector3(tilt, 0, 0))
			mb.box("aluminium", Vector3(0.035, hh, 0.035), Vector3(x + sx * 0.17, 0.08 + hh * 0.5, -0.12), Vector3(-tilt, 0, 0))
		for s in 4:
			var t := 0.2 + s * 0.25
			mb.box("aluminium", Vector3(0.34, 0.025, 0.09), Vector3(x, 0.08 + hh * t, 0.08 + (0.5 - t) * hh * tilt))
		mb.box("rack_orange", Vector3(0.38, 0.06, 0.24), Vector3(x, 0.1 + hh, -0.02))
	return _finish(mb, Vector3(w, 1.65, 0.7), "LadderDisplay")


## Indoor flag on a pole with a weighted base; flag hangs beside the pole. Front +Z.
static func flag_stand(colour: String) -> Node3D:
	var mb := MB.new()
	var px := -0.26
	mb.box("brass", Vector3(0.38, 0.06, 0.38), Vector3(px + 0.0, 0.03, 0))
	mb.box("wood_dark", Vector3(0.04, 2.2, 0.04), Vector3(px, 1.13, 0))
	mb.box("brass", Vector3(0.08, 0.12, 0.08), Vector3(px, 2.28, 0), Vector3(0, PI * 0.25, 0))
	mb.box(colour, Vector3(0.62, 0.95, 0.02), Vector3(px + 0.33, 1.65, 0.0))
	mb.box(colour, Vector3(0.3, 0.9, 0.02), Vector3(px + 0.46, 1.62, 0.04), Vector3(0, 0.3, 0.0))
	mb.box("white", Vector3(0.2, 0.2, 0.024), Vector3(px + 0.3, 1.8, 0.0))
	mb.box("brass", Vector3(0.66, 0.02, 0.02), Vector3(px + 0.33, 2.13, 0))
	return _finish(mb, Vector3(0.9, 2.34, 0.38), "Flag")


## Council table: long dark wood top on a closed modesty panel at -Z (the public side); councillors sit at +Z.
static func council_table(length: float) -> Node3D:
	var mb := MB.new()
	var d := 0.8
	mb.box("wood_dark", Vector3(length, 0.05, d), Vector3(0, 0.735, 0))
	mb.box("wood", Vector3(length - 0.06, 0.68, 0.04), Vector3(0, 0.36, -d * 0.5 + 0.05))
	for sx in [-1.0, 1.0]:
		mb.box("wood", Vector3(0.05, 0.71, d - 0.06), Vector3(sx * (length * 0.5 - 0.04), 0.355, 0))
	var n := maxi(1, int(length / 1.0))
	for k in n:
		var x := -length * 0.5 + (k + 0.5) * length / n
		mb.box("black", Vector3(0.03, 0.18, 0.03), Vector3(x, 0.85, 0.12))
		mb.box("white", Vector3(0.22, 0.008, 0.3), Vector3(x + 0.15, 0.764, 0.12))
		mb.box("brass", Vector3(0.24, 0.07, 0.01), Vector3(x, 0.62, -d * 0.5 + 0.02))
	return _finish(mb, Vector3(length, 0.94, d), "CouncilTable")


## Row of upright ring binders (shelf filler), length w along X.
static func binders(w: float) -> Node3D:
	var mb := MB.new()
	var n := maxi(1, int(w / 0.07))
	var cols := ["binder_a", "binder_b", "binder_c", "binder_a", "white"]
	for i in n:
		mb.box(cols[i % cols.size()], Vector3(0.06, 0.3, 0.27), Vector3(-w * 0.5 + 0.035 + i * 0.07, 0.15, 0))
	return _finish(mb, Vector3(w, 0.3, 0.27), "Binders")


## Cardboard archive box with a lid and label.
static func file_box() -> Node3D:
	var mb := MB.new()
	mb.box("cardboard", Vector3(0.38, 0.25, 0.3), Vector3(0, 0.125, 0))
	mb.box("cardboard", Vector3(0.39, 0.05, 0.31), Vector3(0, 0.25, 0))
	mb.box("white", Vector3(0.14, 0.08, 0.004), Vector3(0, 0.15, 0.152))
	return _finish(mb, Vector3(0.39, 0.275, 0.31), "FileBox")


## Stainless prep table with an under-shelf. Front +Z.
static func prep_table(w: float, d: float) -> Node3D:
	var mb := MB.new()
	mb.box("stainless", Vector3(w, 0.04, d), Vector3(0, 0.88, 0))
	mb.box("stainless", Vector3(w, 0.06, 0.02), Vector3(0, 0.87, d * 0.5 - 0.01))
	mb.box("steel", Vector3(w - 0.06, 0.025, d - 0.06), Vector3(0, 0.2, 0))
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			mb.box("stainless", Vector3(0.04, 0.88, 0.04), Vector3(sx * (w * 0.5 - 0.04), 0.44, sz * (d * 0.5 - 0.04)))
	return _finish(mb, Vector3(w, 0.9, d), "PrepTable")


## Commercial range: stainless body, oven doors, six black burner grates, back riser. Front +Z.
static func commercial_range(w: float) -> Node3D:
	var mb := MB.new()
	var d := 0.82
	mb.box("stainless", Vector3(w, 0.86, d), Vector3(0, 0.45, 0))
	mb.box("black", Vector3(w, 0.06, d), Vector3(0, 0.03, 0))
	mb.box("steel_dark", Vector3(w - 0.04, 0.04, d - 0.1), Vector3(0, 0.9, 0.02))
	var nb := maxi(2, int(w / 0.3))
	for i in nb:
		for j in 2:
			var x := -w * 0.5 + (i + 0.5) * w / nb
			mb.box("black", Vector3(0.24, 0.03, 0.24), Vector3(x, 0.935, -0.15 + j * 0.32))
	mb.box("stainless", Vector3(w, 0.2, 0.06), Vector3(0, 1.0, -d * 0.5 + 0.03))
	for k in 2:
		var x := -w * 0.25 + k * w * 0.5
		mb.box("steel_dark", Vector3(w * 0.45, 0.42, 0.01), Vector3(x, 0.4, d * 0.5 + 0.005))
		mb.box("chrome", Vector3(w * 0.36, 0.025, 0.04), Vector3(x, 0.66, d * 0.5 + 0.03))
	for i in nb:
		mb.box("black", Vector3(0.04, 0.04, 0.03), Vector3(-w * 0.5 + (i + 0.5) * w / nb, 0.78, d * 0.5 + 0.015))
	return _finish(mb, Vector3(w, 1.1, d + 0.05), "Range")


## Stainless canopy hood (wall-mounted, bottom edge at the mount height). Front +Z.
static func canopy_hood(w: float, d: float) -> Node3D:
	var mb := MB.new()
	mb.box("stainless", Vector3(w, 0.45, d * 0.55), Vector3(0, 0.38, -d * 0.225))
	mb.box("stainless", Vector3(w, 0.3, d), Vector3(0, 0.15, 0), Vector3(0.0, 0, 0))
	mb.box("steel_dark", Vector3(w - 0.08, 0.02, d - 0.08), Vector3(0, 0.005, 0))
	return _finish(mb, Vector3(w, 0.6, d), "CanopyHood")


## Two-door stainless reach-in fridge / freezer. Front +Z.
static func reach_in(w: float, freezer: bool) -> Node3D:
	var mb := MB.new()
	var d := 0.8
	var h := 2.0
	mb.box("stainless", Vector3(w, h - 0.12, d - 0.03), Vector3(0, 0.12 + (h - 0.12) * 0.5, -0.015))
	mb.box("black", Vector3(w - 0.04, 0.12, d - 0.06), Vector3(0, 0.06, -0.015))
	for k in 2:
		var x := -w * 0.25 + k * w * 0.5
		mb.box("steel", Vector3(w * 0.5 - 0.03, h - 0.4, 0.02), Vector3(x, 0.15 + (h - 0.4) * 0.5, d * 0.5 - 0.02))
		mb.box("chrome", Vector3(0.025, 0.4, 0.04), Vector3(x + (0.18 if k == 0 else -0.18) * w / 1.3, 1.2, d * 0.5 + 0.01))
	mb.box("plastic_blue" if freezer else "black", Vector3(w * 0.3, 0.08, 0.01), Vector3(0, h - 0.12, d * 0.5 - 0.005))
	return _finish(mb, Vector3(w, h, d + 0.03), "ReachIn")


## Double-bowl stainless sink on legs with a faucet and backsplash. Front +Z.
static func steel_sink(w: float) -> Node3D:
	var mb := MB.new()
	var d := 0.65
	mb.box("stainless", Vector3(w, 0.04, d), Vector3(0, 0.88, 0))
	mb.box("stainless", Vector3(w, 0.25, 0.03), Vector3(0, 1.02, -d * 0.5 + 0.015))
	for k in 2:
		var x := -w * 0.22 + k * w * 0.44
		mb.box("steel_dark", Vector3(w * 0.36, 0.02, d - 0.18), Vector3(x, 0.895, 0.03))
		mb.box("stainless", Vector3(w * 0.36, 0.26, d - 0.18), Vector3(x, 0.74, 0.03))
		mb.box("chrome", Vector3(0.03, 0.3, 0.03), Vector3(x, 1.05, -d * 0.5 + 0.08))
		mb.box("chrome", Vector3(0.03, 0.03, 0.18), Vector3(x, 1.19, -d * 0.5 + 0.16))
	mb.box("steel", Vector3(w - 0.06, 0.025, d - 0.06), Vector3(0, 0.2, 0))
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			mb.box("stainless", Vector3(0.04, 0.6, 0.04), Vector3(sx * (w * 0.5 - 0.04), 0.3, sz * (d * 0.5 - 0.04)))
	return _finish(mb, Vector3(w, 1.2, d), "SteelSink")


## Laundry folding table: white laminate top at counter height on steel legs, shelf below.
static func folding_table(w: float, d: float) -> Node3D:
	var mb := MB.new()
	mb.box("plastic_white", Vector3(w, 0.04, d), Vector3(0, 0.88, 0))
	mb.box("steel_grey", Vector3(w - 0.06, 0.025, d - 0.06), Vector3(0, 0.25, 0))
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			mb.box("steel_grey", Vector3(0.04, 0.88, 0.04), Vector3(sx * (w * 0.5 - 0.04), 0.44, sz * (d * 0.5 - 0.04)))
	for k in 3:
		mb.box("linen" if k != 1 else "linen_blue", Vector3(0.36, 0.06, 0.3), Vector3(-w * 0.3, 0.27 + 0.0125 + 0.03 + k * 0.06, 0))
	return _finish(mb, Vector3(w, 0.9, d), "FoldingTable")


## Laundry cart: steel frame on castors carrying a canvas bin with linen. Front +Z.
static func laundry_cart() -> Node3D:
	var mb := MB.new()
	var w := 0.85
	var d := 0.58
	mb.box("canvas", Vector3(w - 0.04, 0.55, d - 0.04), Vector3(0, 0.45, 0))
	mb.box("linen", Vector3(w - 0.12, 0.08, d - 0.12), Vector3(0, 0.74, 0))
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			mb.box("steel_grey", Vector3(0.03, 0.75, 0.03), Vector3(sx * (w * 0.5 - 0.02), 0.45, sz * (d * 0.5 - 0.02)))
			mb.box("black", Vector3(0.06, 0.08, 0.06), Vector3(sx * (w * 0.5 - 0.05), 0.04, sz * (d * 0.5 - 0.05)))
	for sz in [-1.0, 1.0]:
		mb.box("steel_grey", Vector3(w, 0.03, 0.03), Vector3(0, 0.81, sz * (d * 0.5 - 0.02)))
	return _finish(mb, Vector3(w, 0.83, d), "LaundryCart")


## Plastic laundry basket with folded linen.
static func laundry_basket() -> Node3D:
	var mb := MB.new()
	mb.box("plastic_blue", Vector3(0.52, 0.03, 0.38), Vector3(0, 0.015, 0))
	for sx in [-1.0, 1.0]:
		mb.box("plastic_blue", Vector3(0.03, 0.27, 0.38), Vector3(sx * 0.245, 0.135, 0))
		mb.box("plastic_blue", Vector3(0.52, 0.27, 0.03), Vector3(0, 0.135, sx * 0.175))
	mb.box("linen", Vector3(0.44, 0.18, 0.3), Vector3(0, 0.12, 0))
	return _finish(mb, Vector3(0.52, 0.27, 0.38), "LaundryBasket")


## Stack of folded linen (shelf filler).
static func linen_stack() -> Node3D:
	var mb := MB.new()
	for k in 4:
		mb.box("linen" if k % 2 == 0 else "linen_blue", Vector3(0.4, 0.055, 0.3), Vector3(0.01 * (k % 2), 0.03 + k * 0.057, 0))
	return _finish(mb, Vector3(0.42, 0.23, 0.3), "Linen")


## Footlocker trunk for a bunk room: olive steel-edged box with a brass hasp. Front +Z.
static func footlocker() -> Node3D:
	var mb := MB.new()
	var w := 0.8
	var h := 0.42
	var d := 0.42
	mb.box("olive", Vector3(w, h - 0.03, d), Vector3(0, (h - 0.03) * 0.5, 0))
	mb.box("olive_dark", Vector3(w + 0.01, 0.06, d + 0.01), Vector3(0, h - 0.03, 0))
	for sx in [-1.0, 1.0]:
		mb.box("steel_dark", Vector3(0.04, h, d + 0.012), Vector3(sx * (w * 0.5 - 0.02), h * 0.5, 0))
	mb.box("brass", Vector3(0.06, 0.08, 0.012), Vector3(0, h - 0.08, d * 0.5 + 0.006))
	return _finish(mb, Vector3(w + 0.012, h, d + 0.012), "Footlocker")


## Electric kettle.
static func kettle() -> Node3D:
	var mb := MB.new()
	mb.box("black", Vector3(0.18, 0.02, 0.18), Vector3(0, 0.01, 0))
	mb.box("steel", Vector3(0.15, 0.2, 0.15), Vector3(0, 0.12, 0), Vector3(0, PI * 0.25, 0))
	mb.box("black", Vector3(0.03, 0.16, 0.05), Vector3(0, 0.13, -0.1))
	mb.box("steel", Vector3(0.03, 0.03, 0.06), Vector3(0, 0.17, 0.1))
	return _finish(mb, Vector3(0.18, 0.23, 0.24), "Kettle")


## Vestment rack: chrome rail on two T-feet with robes and stoles hanging from it. Front +Z.
static func vestment_rack(w: float) -> Node3D:
	var mb := MB.new()
	var d := 0.55
	for sx in [-1.0, 1.0]:
		mb.box("chrome", Vector3(0.03, 1.7, 0.03), Vector3(sx * (w * 0.5 - 0.03), 0.85, 0))
		mb.box("chrome", Vector3(0.04, 0.03, d), Vector3(sx * (w * 0.5 - 0.03), 0.02, 0))
	mb.box("chrome", Vector3(w, 0.03, 0.03), Vector3(0, 1.68, 0))
	var n := maxi(2, int((w - 0.2) / 0.16))
	for i in n:
		var x := -w * 0.5 + 0.15 + i * (w - 0.3) / maxf(n - 1, 1)
		var c := "white" if i % 3 != 1 else "purple"
		var ln := 1.25 if c == "white" else 1.05
		mb.box(c, Vector3(0.05, ln, 0.46), Vector3(x, 1.64 - ln * 0.5, 0))
		mb.box("brass" if c == "white" else "white", Vector3(0.052, 0.5, 0.06), Vector3(x, 1.38, 0.0))
	return _finish(mb, Vector3(w, 1.72, d), "VestmentRack")


# ------------------------------------------------------------------ run-4 kinds

## Bank teller counter: solid counter (1.05 m) with a laminate top and a glass security screen to 2.2 m, cut by
## teller windows (a gap above a pass-through slot every `window` m). Customer side +Z.
static func teller_counter(length: float, window: float = 1.6) -> Node3D:
	var mb := MB.new()
	var d := 0.7
	mb.box("wood_dark", Vector3(length, 1.0, d - 0.05), Vector3(0, 0.5, 0.0))
	mb.box("laminate", Vector3(length + 0.04, 0.05, d), Vector3(0, 1.025, 0.0))
	mb.box("wood", Vector3(length, 0.9, 0.02), Vector3(0, 0.5, d * 0.5 - 0.02))
	var n := maxi(1, int(length / window))
	var seg := length / n
	for k in n + 1:
		mb.box("aluminium", Vector3(0.05, 1.15, 0.05), Vector3(-length * 0.5 + k * seg, 1.625, 0.0))
	for k in n:
		var cx := -length * 0.5 + (k + 0.5) * seg
		# glass above a 0.25 m speaking / pass-through gap at the counter top
		mb.box("glass", Vector3(seg - 0.05, 0.85, 0.012), Vector3(cx, 1.775, 0.0))
		mb.box("aluminium", Vector3(seg - 0.05, 0.03, 0.06), Vector3(cx, 1.335, 0.0))
		mb.box("steel_dark", Vector3(0.45, 0.02, 0.3), Vector3(cx, 1.06, 0.05))   # cash tray
	mb.box("aluminium", Vector3(length, 0.05, 0.06), Vector3(0, 2.2, 0.0))
	return _finish(mb, Vector3(length + 0.04, 2.23, d), "TellerCounter")


## Queue barrier: chrome stanchions with a red retractable belt at 0.95 m between them. Along local X.
static func queue_line(length: float) -> Node3D:
	var mb := MB.new()
	var n := maxi(1, int(round(length / 1.4)))
	for k in n + 1:
		var x := -length * 0.5 + 0.15 + k * (length - 0.3) / n
		mb.box("steel_dark", Vector3(0.3, 0.03, 0.3), Vector3(x, 0.015, 0))
		mb.box("chrome", Vector3(0.05, 0.95, 0.05), Vector3(x, 0.5, 0))
		mb.box("chrome", Vector3(0.08, 0.06, 0.08), Vector3(x, 0.98, 0))
	mb.box("belt_red", Vector3(length - 0.3, 0.05, 0.01), Vector3(0, 0.93, 0))
	return _finish(mb, Vector3(length, 1.01, 0.3), "QueueLine")


## Bank vault door standing open against a wall: 0.35 m thick round-cornered steel slab with a spoked wheel handle
## and locking bolts on the face. Face +Z.
static func vault_door() -> Node3D:
	var mb := MB.new()
	var w := 1.8
	var h := 2.0
	var t := 0.35
	# octagonal slab from three boxes
	mb.box("vault", Vector3(w, h - 0.5, t), Vector3(0, h * 0.5, 0))
	mb.box("vault", Vector3(w - 0.5, h, t), Vector3(0, h * 0.5, 0))
	mb.box("steel_dark", Vector3(w - 0.3, h - 0.3, 0.02), Vector3(0, h * 0.5, t * 0.5 + 0.005))
	# wheel handle: hub + 4 spokes + rim
	mb.box("chrome", Vector3(0.16, 0.16, 0.1), Vector3(0, h * 0.5, t * 0.5 + 0.06))
	for a in 4:
		mb.box("chrome", Vector3(0.7, 0.04, 0.04), Vector3(0, h * 0.5, t * 0.5 + 0.1), Vector3(0, 0, a * PI * 0.25))
	for a in 8:
		var ang := a * PI * 0.25
		mb.box("chrome", Vector3(0.28, 0.04, 0.04), Vector3(cos(ang) * 0.34, h * 0.5 + sin(ang) * 0.34, t * 0.5 + 0.1), Vector3(0, 0, ang + PI * 0.5))
	# locking bolts sticking out of the edge
	for k in 4:
		mb.box("chrome", Vector3(0.12, 0.08, 0.08), Vector3(w * 0.5 + 0.05, 0.45 + k * 0.38, 0))
	return _finish(mb, Vector3(w + 0.12, h, t + 0.12), "VaultDoor")


## Wall of safe-deposit boxes: steel cabinet with a grid of small numbered doors and brass keyholes. Front +Z.
static func deposit_boxes(w: float) -> Node3D:
	var mb := MB.new()
	var h := 2.0
	var d := 0.5
	mb.box("steel_grey", Vector3(w, h, d - 0.02), Vector3(0, h * 0.5, -0.01))
	var cols := maxi(1, int(w / 0.3))
	var rows := 8
	var cw := (w - 0.06) / cols
	var rh := (h - 0.16) / rows
	for c in cols:
		for r in rows:
			var x := -w * 0.5 + 0.03 + (c + 0.5) * cw
			var y := 0.1 + (r + 0.5) * rh
			mb.box("steel", Vector3(cw - 0.02, rh - 0.02, 0.01), Vector3(x, y, d * 0.5 - 0.01))
			mb.box("brass", Vector3(0.025, 0.025, 0.012), Vector3(x + cw * 0.3, y, d * 0.5))
	return _finish(mb, Vector3(w, h, d), "DepositBoxes")


static func _bottles(mb: MB, x0: float, x1: float, y: float, z: float, rows_z: int, rng_i: int) -> void:
	var mats := ["bottle_green", "bottle_brown", "bottle_clear", "bottle_green", "bottle_brown"]
	var n := int((x1 - x0) / 0.1)
	for k in n:
		for rz in rows_z:
			var m: String = mats[(k * 3 + rz * 7 + rng_i) % mats.size()]
			var x := x0 + (k + 0.5) * (x1 - x0) / n
			var zz := z + rz * 0.11
			mb.box(m, Vector3(0.075, 0.24, 0.075), Vector3(x, y + 0.12, zz))
			mb.box(m, Vector3(0.03, 0.08, 0.03), Vector3(x, y + 0.28, zz))
			mb.box("label_white", Vector3(0.077, 0.07, 0.077), Vector3(x, y + 0.1, zz))


## Liquor wall shelf: dark wood back and 5 shelves full of bottles (green / brown / clear). Front +Z.
static func bottle_shelf(w: float) -> Node3D:
	var mb := MB.new()
	var h := 2.0
	var d := 0.4
	mb.box("wood_dark", Vector3(w, h, 0.03), Vector3(0, h * 0.5, -d * 0.5 + 0.015))
	for sx in [-1.0, 1.0]:
		mb.box("wood_dark", Vector3(0.03, h, d), Vector3(sx * (w * 0.5 - 0.015), h * 0.5, 0))
	for k in 5:
		var y := 0.1 + k * 0.38
		mb.box("wood", Vector3(w - 0.06, 0.025, d - 0.03), Vector3(0, y, 0.0))
		_bottles(mb, -w * 0.5 + 0.05, w * 0.5 - 0.05, y + 0.0125, -d * 0.5 + 0.1, 2, k)
	mb.box("wood_dark", Vector3(w, 0.04, d), Vector3(0, h - 0.02, 0))
	return _finish(mb, Vector3(w, h, d), "BottleShelf")


## Free-standing double-sided bottle gondola (wine / spirits aisle), 1.4 m high. Both long faces open (+Z / -Z).
static func bottle_gondola(w: float) -> Node3D:
	var mb := MB.new()
	var h := 1.4
	var d := 0.8
	mb.box("wood_dark", Vector3(w, h, 0.04), Vector3(0, h * 0.5, 0))
	mb.box("wood_dark", Vector3(w, 0.12, d), Vector3(0, 0.06, 0))
	for sx in [-1.0, 1.0]:
		mb.box("wood_dark", Vector3(0.04, h, d), Vector3(sx * (w * 0.5 - 0.02), h * 0.5, 0))
	for k in 3:
		var y := 0.12 + k * 0.42
		mb.box("wood", Vector3(w - 0.08, 0.025, d - 0.06), Vector3(0, y, 0))
		_bottles(mb, -w * 0.5 + 0.06, w * 0.5 - 0.06, y + 0.0125, 0.08, 2, k)
		_bottles(mb, -w * 0.5 + 0.06, w * 0.5 - 0.06, y + 0.0125, -0.3, 2, k + 2)
	return _finish(mb, Vector3(w, h, d), "BottleGondola")


## Gift display table: a two-tier wooden display with wrapped gift boxes, candles and ornaments.
static func gift_table(w: float, d: float) -> Node3D:
	var mb := MB.new()
	mb.box("wood_light", Vector3(w, 0.04, d), Vector3(0, 0.76, 0))
	mb.box("wood_light", Vector3(w * 0.6, 0.3, d * 0.5), Vector3(0, 0.93, 0))
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			mb.box("wood", Vector3(0.05, 0.74, 0.05), Vector3(sx * (w * 0.5 - 0.05), 0.37, sz * (d * 0.5 - 0.05)))
	var mats := ["gift_red", "gift_blue", "gift_gold", "gift_red", "gift_blue"]
	var n := maxi(2, int(w / 0.25))
	for k in n:
		var x := -w * 0.5 + (k + 0.5) * w / n
		var s := 0.12 + float((k * 5) % 3) * 0.04
		for row in [-1.0, 1.0]:
			mb.box(mats[(k + (1 if row > 0 else 0)) % mats.size()], Vector3(s, s, s), Vector3(x, 0.78 + s * 0.5, row * d * 0.33))
			mb.box("gift_gold", Vector3(s + 0.004, s + 0.004, 0.02), Vector3(x, 0.78 + s * 0.5, row * d * 0.33))
	for k in 3:
		mb.box(mats[k], Vector3(0.14, 0.18, 0.14), Vector3(-w * 0.2 + k * w * 0.2, 1.17, 0))
	return _finish(mb, Vector3(w, 1.26, d), "GiftTable")


## Bookshop display table: low table with stacks of books lying flat (new releases). Long side +Z.
static func book_table(w: float, d: float) -> Node3D:
	var mb := MB.new()
	mb.box("wood", Vector3(w, 0.05, d), Vector3(0, 0.7, 0))
	mb.box("wood_dark", Vector3(w - 0.1, 0.6, d - 0.1), Vector3(0, 0.36, 0))
	var mats := ["book_a", "book_b", "book_c", "book_d"]
	var nx := maxi(2, int(w / 0.3))
	var nz := maxi(1, int(d / 0.3))
	for i in nx:
		for j in nz:
			var x := -w * 0.5 + (i + 0.5) * w / nx
			var z := -d * 0.5 + (j + 0.5) * d / nz
			var stack := 2 + (i * 3 + j) % 4
			for k in stack:
				mb.box(mats[(i + j + k) % mats.size()], Vector3(0.21, 0.035, 0.15), Vector3(x, 0.745 + k * 0.036, z), Vector3(0, 0.05 * float((k % 3) - 1), 0))
	return _finish(mb, Vector3(w, 0.95, d), "BookTable")


## Tractor-drawn moldboard plough on its stand: red frame beam, 3 curved shares, depth wheel, hitch. Hitch toward +Z.
static func plough() -> Node3D:
	var mb := MB.new()
	mb.box("implement_red", Vector3(0.14, 0.14, 2.2), Vector3(0.0, 0.75, 0.0), Vector3(0, 0.45, 0))
	mb.box("implement_red", Vector3(0.9, 0.12, 0.12), Vector3(0, 0.75, 1.0))
	for k in 3:
		var z := -0.7 + k * 0.6
		var x := -0.35 + k * 0.3
		mb.box("implement_red", Vector3(0.08, 0.5, 0.08), Vector3(x, 0.45, z))
		mb.box("steel_dark", Vector3(0.45, 0.3, 0.05), Vector3(x - 0.1, 0.18, z + 0.1), Vector3(0.3, 0.6, 0.2))
	mb.box("rubber", Vector3(0.12, 0.55, 0.55), Vector3(0.6, 0.28, -0.9))
	mb.box("steel_grey", Vector3(0.2, 0.15, 0.15), Vector3(0.6, 0.28, -0.9))
	for sx in [-1.0, 1.0]:
		mb.box("steel_dark", Vector3(0.1, 0.4, 0.1), Vector3(sx * 0.4, 0.2, 1.0))
	return _finish(mb, Vector3(1.6, 0.9, 2.4), "Plough")


## Disc harrow: steel frame with two gangs of discs, hitch toward +Z.
static func harrow(w: float = 2.4) -> Node3D:
	var mb := MB.new()
	mb.box("implement_red", Vector3(w, 0.12, 0.12), Vector3(0, 0.62, -0.45))
	mb.box("implement_red", Vector3(w, 0.12, 0.12), Vector3(0, 0.62, 0.45))
	mb.box("implement_red", Vector3(0.12, 0.12, 1.6), Vector3(0, 0.62, 0.3))
	for row in [-0.45, 0.45]:
		var n := int(w / 0.22)
		for k in n:
			var x := -w * 0.5 + (k + 0.5) * w / n
			mb.box("steel_dark", Vector3(0.03, 0.5, 0.5), Vector3(x, 0.26, row))
		mb.box("steel_grey", Vector3(w, 0.05, 0.05), Vector3(0, 0.26, row))
	mb.box("steel_dark", Vector3(0.1, 0.1, 0.3), Vector3(0, 0.6, 1.1))
	return _finish(mb, Vector3(w, 0.7, 1.6), "Harrow")


## Wall tool rack for a farm shed: plank backboard with long-handled tools (forks, shovels, rakes) hanging on pegs.
static func farm_tool_rack(w: float) -> Node3D:
	var mb := MB.new()
	mb.box("wood", Vector3(w, 0.12, 0.04), Vector3(0, 1.7, -0.08))
	mb.box("wood", Vector3(w, 0.12, 0.04), Vector3(0, 0.5, -0.08))
	for sx in [-1.0, 1.0]:
		mb.box("wood_dark", Vector3(0.08, 1.9, 0.06), Vector3(sx * (w * 0.5 - 0.04), 0.95, -0.07))
	var n := maxi(2, int(w / 0.22))
	for k in n:
		var x := -w * 0.5 + 0.15 + k * (w - 0.3) / maxf(n - 1, 1)
		mb.box("wood_light", Vector3(0.035, 1.45, 0.035), Vector3(x, 1.0, 0.0))
		match k % 3:
			0:
				mb.box("steel_dark", Vector3(0.22, 0.28, 0.02), Vector3(x, 0.2, 0.0))                 # shovel blade
			1:
				for t in 4:
					mb.box("steel_dark", Vector3(0.015, 0.3, 0.015), Vector3(x - 0.08 + t * 0.055, 0.17, 0.0))   # fork tines
			_:
				mb.box("steel_dark", Vector3(0.35, 0.04, 0.06), Vector3(x, 0.3, 0.02))                # rake head
	return _finish(mb, Vector3(w, 1.9, 0.2), "FarmToolRack")

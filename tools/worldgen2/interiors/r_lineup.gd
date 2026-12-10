extends SceneTree
## Dev tool: renders a lineup of furnishing models (raw glb, uniform scale) with a red arrow on +Z of each, to check
## forward axes and relative scale. xvfb-run godot --path . --script res://tools/worldgen2/interiors/r_lineup.gd -- /abs/out [group]

const FK := "res://assets/kenney/furniture-kit/"
const GROUPS := {
	"seat": [[FK + "chair.glb", 2.0], [FK + "chairDesk.glb", 2.0], [FK + "bench.glb", 2.0], [FK + "benchCushion.glb", 2.0],
		[FK + "loungeSofa.glb", 2.0], [FK + "loungeDesignSofa.glb", 2.0], [FK + "loungeChair.glb", 2.0], [FK + "stoolBar.glb", 2.0],
		["res://assets/kenney/graveyard/bench.glb", 1.75], [FK + "toilet.glb", 2.0], [FK + "bedSingle.glb", 2.0], [FK + "bedDouble.glb", 2.0],
		[FK + "bedBunk.glb", 2.0]],
	"kitchen": [[FK + "kitchenCabinet.glb", 2.0], [FK + "kitchenCabinetDrawer.glb", 2.0], [FK + "kitchenSink.glb", 2.0],
		[FK + "kitchenStove.glb", 2.0], [FK + "kitchenStoveElectric.glb", 2.0], [FK + "kitchenFridge.glb", 2.0], [FK + "kitchenFridgeLarge.glb", 2.0],
		[FK + "kitchenCabinetUpper.glb", 2.0], [FK + "kitchenBar.glb", 2.0], [FK + "kitchenBarEnd.glb", 2.0], [FK + "washer.glb", 2.0],
		[FK + "bathroomSinkSquare.glb", 2.0], [FK + "bathtub.glb", 2.0], [FK + "shower.glb", 2.0], [FK + "bathroomMirror.glb", 2.0]],
	"case": [[FK + "desk.glb", 2.0], [FK + "deskCorner.glb", 2.0], [FK + "bookcaseClosed.glb", 2.0], [FK + "bookcaseClosedDoors.glb", 2.0],
		[FK + "bookcaseClosedWide.glb", 2.0], [FK + "bookcaseOpen.glb", 2.0], [FK + "cabinetTelevision.glb", 2.0], [FK + "televisionModern.glb", 2.0],
		[FK + "computerScreen.glb", 2.0], [FK + "sideTable.glb", 2.0], [FK + "cabinetBedDrawerTable.glb", 2.0], [FK + "table.glb", 2.0],
		[FK + "tableCoffee.glb", 2.0], [FK + "tableRound.glb", 2.0], [FK + "coatRackStanding.glb", 2.0], [FK + "pottedPlant.glb", 2.0]],
	"shop": [["res://assets/kenney/mini-shop/shelf-boxes.glb", 2.0], ["res://assets/kenney/mini-shop/shelf-bags.glb", 2.0],
		["res://assets/kenney/mini-shop/shelf-end.glb", 2.0], ["res://assets/kenney/mini-shop/display-cans.glb", 2.0],
		["res://assets/kenney/mini-shop/freezers-standing.glb", 2.0], ["res://assets/kenney/mini-shop/freezer.glb", 2.0],
		["res://assets/kenney/mini-shop/cash-register.glb", 1.6], ["res://assets/kenney/mini-shop/display-fruit.glb", 2.0],
		["res://assets/kenney/mini-shop/display-bread.glb", 2.0], ["res://assets/kenney/mini-shop/shopping-cart.glb", 2.5],
		["res://assets/kenney/mini-shop/hand-truck.glb", 2.2], ["res://assets/kenney/mini-shop/bottle-return.glb", 1.8],
		["res://assets/kenney/graveyard/altar-wood.glb", 1.8], ["res://assets/kenney/graveyard/hay-bale.glb", 1.4],
		["res://assets/kenney/survival/workbench.glb", 3.0], ["res://assets/kenney/survival/bedroll-frame.glb", 3.2]],
	"res": [["res://assets/kaykit/resources/KayKit_ResourceBits_1.0_FREE/Assets/gltf/Pallet_Wood.gltf", 0.7], ["res://assets/kaykit/resources/KayKit_ResourceBits_1.0_FREE/Assets/gltf/Stone_Bricks_Stack_Large.gltf", 0.7], ["res://assets/kaykit/resources/KayKit_ResourceBits_1.0_FREE/Assets/gltf/Wood_Planks_Stack_Large.gltf", 0.7], ["res://assets/kaykit/resources/KayKit_ResourceBits_1.0_FREE/Assets/gltf/Textiles_Stack_Large.gltf", 0.7], ["res://assets/kaykit/resources/KayKit_ResourceBits_1.0_FREE/Assets/gltf/Textiles_Stack_Large_Colored.gltf", 0.7], ["res://assets/kaykit/resources/KayKit_ResourceBits_1.0_FREE/Assets/gltf/Iron_Bars_Stack_Large.gltf", 0.7], ["res://assets/kaykit/resources/KayKit_ResourceBits_1.0_FREE/Assets/gltf/Parts_Pile_Large.gltf", 0.7], ["res://assets/kaykit/resources/KayKit_ResourceBits_1.0_FREE/Assets/gltf/Fuel_A_Barrels.gltf", 0.7], ["res://assets/kaykit/resources/KayKit_ResourceBits_1.0_FREE/Assets/gltf/Pallet_Wood_Covered_A.gltf", 0.7]],
	"misc": [["res://assets/kenney/mini/wheelchair.glb", 1.0], ["res://assets/kenney/mini/aid-defibrillator-red.glb", 1.0],
		["res://assets/kaykit/resources/KayKit_ResourceBits_1.0_FREE/Assets/gltf/Pallet_Wood.gltf", 1.0], ["res://assets/kaykit/resources/KayKit_ResourceBits_1.0_FREE/Assets/gltf/Pallet_Wood_Covered_A.gltf", 1.0],
		["res://assets/kaykit/resources/KayKit_ResourceBits_1.0_FREE/Assets/gltf/Fuel_A_Barrel.gltf", 1.0], ["res://assets/kenney/cars/sedan.glb", 1.115],
		["res://assets/kenney/cars/firetruck.glb", 1.82], ["res://assets/kenney/cars/tractor.glb", 1.4],
		["res://assets/ithappy_weapons/Meshes/Assets/rifle_001.glb", 1.0], ["res://assets/ithappy_weapons/Meshes/Assets/shotgun_001.glb", 1.0],
		["res://assets/kenney/cars/debris-tire.glb", 1.0], ["res://assets/kenney/graveyard/candle-multiple.glb", 1.0],
		["res://assets/kenney/graveyard/cross-wood.glb", 1.5], [FK + "cardboardBoxClosed.glb", 2.0], [FK + "trashcan.glb", 2.0]],
}

var out_dir := "/tmp/lineup"


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out_dir = args[0]
	DirAccess.make_dir_recursive_absolute(out_dir)
	_run.call_deferred(args[1] if args.size() > 1 else "")


func _bounds(n: Node, xf: Transform3D, acc: Array) -> void:
	var t := xf
	if n is Node3D:
		t = xf * (n as Node3D).transform
	if n is MeshInstance3D and (n as MeshInstance3D).mesh != null:
		var b: AABB = t * (n as MeshInstance3D).mesh.get_aabb()
		acc[0] = b if acc[0] == null else (acc[0] as AABB).merge(b)
	for c in n.get_children():
		_bounds(c, t, acc)


func _run(only: String) -> void:
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color(0.25, 0.3, 0.35)
	env.environment.ambient_light_color = Color(1, 1, 1)
	env.environment.ambient_light_energy = 0.6
	root.add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, 30, 0)
	root.add_child(sun)
	var floor_mi := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(80, 30)
	floor_mi.mesh = pm
	root.add_child(floor_mi)
	var red := StandardMaterial3D.new()
	red.albedo_color = Color(1, 0, 0)
	red.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	for g in GROUPS:
		if only != "" and g != only:
			continue
		var holder := Node3D.new()
		root.add_child(holder)
		var x := 0.0
		var xs: Array = []
		for e in GROUPS[g]:
			var ps := load(e[0]) as PackedScene
			var inst := ps.instantiate() as Node3D
			var s: float = e[1]
			inst.scale = Vector3.ONE * s
			var acc := [null]
			_bounds(inst, Transform3D.IDENTITY, acc)
			var bb: AABB = acc[0]
			var w := bb.size.x
			inst.position = Vector3(x + w * 0.5 - bb.get_center().x, -bb.position.y, -bb.get_center().z)
			holder.add_child(inst)
			var arrow := MeshInstance3D.new()
			var bm := BoxMesh.new()
			bm.size = Vector3(0.06, 0.02, 0.5)
			arrow.mesh = bm
			arrow.material_override = red
			arrow.position = Vector3(x + w * 0.5, 0.01, bb.size.z * 0.5 + 0.3)
			holder.add_child(arrow)
			var lbl := Label3D.new()
			lbl.text = "%s\n%.2fx%.2fx%.2f" % [(e[0] as String).get_file().get_basename(), bb.size.x, bb.size.y, bb.size.z]
			lbl.font_size = 22
			lbl.pixel_size = 0.004
			lbl.position = Vector3(x + w * 0.5, 0.02, bb.size.z * 0.5 + 0.9)
			lbl.rotation_degrees = Vector3(-90, 0, 0)
			holder.add_child(lbl)
			xs.append([x, x + w, bb.size.y])
			x += w + 0.6
		var cam := Camera3D.new()
		root.add_child(cam)
		cam.current = true
		cam.fov = 50
		var mid := Vector3(x * 0.5, 0.5, 0)
		cam.position = mid + Vector3(0, x * 0.35 + 1.5, x * 0.55 + 2.0)
		cam.look_at(mid + Vector3(0, 0, 0.5), Vector3.UP)
		for _i in 8:
			await process_frame
		root.get_viewport().get_texture().get_image().save_png("%s/lineup_%s.png" % [out_dir, g])
		cam.position = mid + Vector3(0, 1.2, -6.0)
		cam.look_at(mid, Vector3.UP)
		for _i in 6:
			await process_frame
		root.get_viewport().get_texture().get_image().save_png("%s/lineup_%s_back.png" % [out_dir, g])
		var ci := 0
		while ci < xs.size():
			var a: float = xs[ci][0]
			var b: float = xs[mini(ci + 3, xs.size() - 1)][1]
			var hmax := 0.0
			for k in range(ci, mini(ci + 4, xs.size())):
				hmax = maxf(hmax, xs[k][2])
			var m2 := Vector3((a + b) * 0.5, hmax * 0.45, 0)
			var span := maxf(b - a, hmax * 1.5)
			cam.position = m2 + Vector3(0, span * 0.45, span * 0.95 + 0.8)
			cam.look_at(m2, Vector3.UP)
			for _i in 6:
				await process_frame
			root.get_viewport().get_texture().get_image().save_png("%s/lineup_%s_c%d.png" % [out_dir, g, ci / 4])
			ci += 4
		holder.queue_free()
		cam.queue_free()
		await process_frame
	quit()

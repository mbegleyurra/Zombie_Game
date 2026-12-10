extends SceneTree
## Dev probe: lists catalog .glb materials that are metallic > 0.2 or rough < 0.4 (they mirror the sky indoors).
## godot --headless --path . --script res://tools/worldgen2/interiors/probe_shiny.gd
const I = preload("res://tools/worldgen2/interiors.gd")
func _initialize() -> void:
	var seen := {}
	for k in I.CAT:
		var spec: Dictionary = I.CAT[k]
		if not spec.has("m") or seen.has(spec["m"]):
			continue
		seen[spec["m"]] = true
		var ps := load(spec["m"]) as PackedScene
		if ps == null:
			continue
		var n := ps.instantiate()
		for mi in n.find_children("*", "MeshInstance3D", true, false):
			var mesh: Mesh = (mi as MeshInstance3D).mesh
			for i in mesh.get_surface_count():
				var m := mesh.surface_get_material(i)
				if m is BaseMaterial3D and ((m as BaseMaterial3D).metallic > 0.2 or ((m as BaseMaterial3D).roughness < 0.4)):
					print("SHINY ", k, " ", m.resource_name, " metal=", (m as BaseMaterial3D).metallic, " rough=", (m as BaseMaterial3D).roughness, " spec=", (m as BaseMaterial3D).metallic_specular)
		n.free()
	quit()

extends SceneTree
## Culvert probe (bake-only helper): road height, bed and natural ground along each culvert axis.
##   godot --headless --path . --script res://tools/worldgen2/probe_culverts2.gd

const Gen = preload("res://tools/worldgen2/gen_world2.gd")
const Terrain = preload("res://tools/worldgen2/w2_terrain.gd")


func _initialize() -> void:
	var gen = Gen.new()
	var t = Terrain.new()
	t.setup(gen)
	for cv in t.culverts:
		var L: Dictionary = t.line_by[cv["line"]]
		var c: Vector2 = cv["c"]
		var d: Vector2 = cv["d"]
		print("CULVERT %s c=%s d=%s road_dir=%s angle=%.1f road_h=%.2f bed=%.2f core=%.1f" % [cv["line"], c, d, L["dir"],
			rad_to_deg(acos(absf(d.dot(L["dir"])))), t.line_h(L, c), cv["bed"], cv["core"]])
		for k in range(-30, 31, 3):
			var q: Vector2 = c + d * k
			print("   t %4d nat %.2f base %.2f" % [k, t.natural(q.x, q.y), t._natural_base(q.x, q.y)])
		for k in range(-40, 41, 5):
			var q2: Vector2 = c + (L["dir"] as Vector2) * k
			print("   along-road %4d road %.2f nat %.2f" % [k, t.line_h(L, q2), t._natural_base(q2.x, q2.y)])
	quit(0)

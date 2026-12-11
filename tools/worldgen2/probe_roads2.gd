extends SceneTree
## Road profile probe (bake-only helper): per road line max grade, cut / fill, and a profile table for chosen lines.
##   godot --headless --path . --script res://tools/worldgen2/probe_roads2.gd -- [line names...]

const Gen = preload("res://tools/worldgen2/gen_world2.gd")
const Terrain = preload("res://tools/worldgen2/w2_terrain.gd")


func _initialize() -> void:
	var gen = Gen.new()
	var t = Terrain.new()
	t.setup(gen)
	var want := OS.get_cmdline_user_args()
	for L in t.lines:
		var prof: PackedFloat32Array = L["prof"]
		var ds: float = L["ds"]
		var gi := 0
		var gm := 0.0
		for i in prof.size() - 1:
			var g: float = absf(prof[i + 1] - prof[i]) / ds
			if g > gm:
				gm = g
				gi = i
		var cut := 0.0
		var fill := 0.0
		for i in prof.size():
			var p: Vector2 = (L["a"] as Vector2) + (L["dir"] as Vector2) * (ds * i)
			var dn: float = t.natural(p.x, p.y) - prof[i]
			cut = maxf(cut, dn)
			fill = maxf(fill, -dn)
		var at: Vector2 = (L["a"] as Vector2) + (L["dir"] as Vector2) * (ds * gi)
		print("LINE %-16s len %5.1f  h %.2f..%.2f  max grade %.1f %% at (%.0f, %.0f)  cut %.2f fill %.2f" % [L["name"], L["len"],
			Array(prof).min(), Array(prof).max(), gm * 100.0, at.x, at.y, cut, fill])
		if want.has(str(L["name"])):
			for i in range(0, prof.size(), 5):
				var p2: Vector2 = (L["a"] as Vector2) + (L["dir"] as Vector2) * (ds * i)
				print("   s %5.1f (%6.1f, %6.1f) road %6.2f natural %6.2f" % [ds * i, p2.x, p2.y, prof[i], t.natural(p2.x, p2.y)])
	quit(0)

extends SceneTree
## Sidewalk probe (bake-only helper): lays the world out (planning pass, no meshes), dumps every sidewalk strip and
## reports overlaps, strips on a carriageway, kerbs off a road edge, strips stacked on the same street side and gaps
## along every city / suburban street side (rules: tools/worldgen2/w2_sidewalks.gd).
##   godot --headless --path . --script res://tools/worldgen2/probe_sidewalks2.gd [-- dump]

const Gen = preload("res://tools/worldgen2/gen_world2.gd")
const Terrain = preload("res://tools/worldgen2/w2_terrain.gd")
const SW = preload("res://tools/worldgen2/w2_sidewalks.gd")


func _initialize() -> void:
	var gen = Gen.new()
	gen.terrain = Terrain.new()
	gen.terrain.setup(gen)
	gen.planning = true
	gen.terrain.recording = true
	gen._layout()
	if OS.get_cmdline_user_args().has("dump"):
		for e in gen.sidewalk_log:
			var r: Rect2 = e["rect"]
			print("STRIP %-16s x %7.2f .. %7.2f  z %7.2f .. %7.2f  road %s" % [e["name"], r.position.x, r.end.x, r.position.y, r.end.y, str(e["road"])])
	var res: Dictionary = SW.analyze(gen.sidewalk_log, gen.road_segs, gen.RING, gen.walk_log)
	print(SW.report(res))
	print("SIDEWALKS_CLEAN ", SW.clean(res))
	for n in ["Terrain", "Roads", "Buildings", "Vegetation", "Props", "Vehicles", "Markers"]:
		(gen.ctx.roots[n] as Node).free()
	quit(0)

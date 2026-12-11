extends SceneTree
## Terrain probe (bake-only helper): heightfield stats and a hillshade PNG of scenes/world2/baked/res/heightmap.res.
##   godot --headless --path . --script res://tools/worldgen2/probe_terrain2.gd -- /abs/out.png

func _initialize() -> void:
	var out: String = "/tmp/w2_hillshade.png"
	var a := OS.get_cmdline_user_args()
	if a.size() > 0:
		out = a[0]
	var img: Image = load("res://scenes/world2/baked/res/heightmap.res")
	var n: int = img.get_width()
	var h := img.get_data().to_float32_array()
	var cell := 2.0
	var hmin := INF
	var hmax := -INF
	var s := 0.0
	var s2 := 0.0
	var cnt := 0
	var slope_hist := [0, 0, 0, 0]
	var out_img := Image.create(n, n, false, Image.FORMAT_RGB8)
	var ground: Image = load("res://scenes/world2/baked/res/groundmap.res")
	for j in n:
		for i in n:
			var v: float = h[j * n + i]
			var x: float = -320.0 + i * cell
			var z: float = -320.0 + j * cell
			var m: float = maxf(absf(x), absf(z))
			if m <= 300.0:
				hmin = minf(hmin, v)
				hmax = maxf(hmax, v)
			if m > 130.0 and m <= 300.0:
				s += v
				s2 += v * v
				cnt += 1
			var hx: float = h[j * n + mini(i + 1, n - 1)] - h[j * n + maxi(i - 1, 0)]
			var hz: float = h[mini(j + 1, n - 1) * n + i] - h[maxi(j - 1, 0) * n + i]
			var nrm := Vector3(-hx, 2.0 * cell, -hz).normalized()
			var sl: float = rad_to_deg(acos(nrm.y))
			if m <= 300.0:
				slope_hist[0 if sl < 5.0 else 1 if sl < 10.0 else 2 if sl < 15.0 else 3] += 1
			var shade: float = clampf(nrm.dot(Vector3(-0.5, 0.75, -0.45).normalized()), 0.0, 1.0)
			var base: Color = ground.get_pixel(i, j) if ground != null else Color(0.4, 0.5, 0.3)
			var tint := Color(base.r, base.g, base.b).lerp(Color(0.2, 0.2, 0.25) if v < 0.0 else Color(0.95, 0.9, 0.8), clampf(absf(v) / 8.0, 0.0, 0.5))
			var band: bool = fmod(absf(v) + 100.0, 1.0) < 0.06
			var c := tint * (0.45 + 0.75 * shade)
			if band:
				c = c.darkened(0.25)
			out_img.set_pixel(i, j, Color(c.r, c.g, c.b))
	var mean: float = s / cnt
	print("TERRAIN range inside wall %.2f .. %.2f m (%.2f)" % [hmin, hmax, hmax - hmin])
	print("TERRAIN outside downtown: mean %.2f, std dev %.2f m" % [mean, sqrt(s2 / cnt - mean * mean)])
	var tot: int = slope_hist[0] + slope_hist[1] + slope_hist[2] + slope_hist[3]
	print("TERRAIN slopes <5: %.1f %%  5-10: %.1f %%  10-15: %.1f %%  >15 deg: %.2f %%" % [100.0 * slope_hist[0] / tot, 100.0 * slope_hist[1] / tot, 100.0 * slope_hist[2] / tot, 100.0 * slope_hist[3] / tot])
	out_img.resize(n * 3, n * 3, Image.INTERPOLATE_BILINEAR)
	out_img.save_png(out)
	print("TERRAIN hillshade -> ", out)
	quit(0)

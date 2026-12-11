extends SceneTree
## Terrain slope probe (bake helper): steepest grid cells of the baked heightmap outside downtown.
##   godot --headless --path . --script res://tools/worldgen2/probe_slopes2.gd [-- N]
func _initialize() -> void:
	var img: Image = load("res://scenes/world2/baked/res/heightmap.res")
	var n: int = img.get_width()
	var t = load("res://tools/worldgen2/w2_terrain.gd").new()
	var res: Array = []
	var hist := {}
	for j in range(1, n - 1):
		for i in range(1, n - 1):
			var x: float = -320.0 + i * 2.0
			var z: float = -320.0 + j * 2.0
			if maxf(absf(x), absf(z)) < 130.0 or maxf(absf(x), absf(z)) > 300.0:
				continue
			var gx: float = (img.get_pixel(i + 1, j).r - img.get_pixel(i - 1, j).r) / 4.0
			var gz: float = (img.get_pixel(i, j + 1).r - img.get_pixel(i, j - 1).r) / 4.0
			var sl: float = Vector2(gx, gz).length()
			var deg: float = rad_to_deg(atan(sl))
			var b: int = int(deg / 5.0) * 5
			hist[b] = int(hist.get(b, 0)) + 1
			res.append([sl, x, z, img.get_pixel(i, j).r])
	res.sort_custom(func(a, b): return a[0] > b[0])
	# t_world2's metric (4 m samples, forward 2 m differences, > 15 deg) split by zone
	var zc := {}
	var zt := {}
	var zz := -300.0
	while zz <= 300.0:
		var xx := -300.0
		while xx <= 300.0:
			var i0: int = int((xx + 320.0) / 2.0)
			var j0: int = int((zz + 320.0) / 2.0)
			var h0: float = img.get_pixel(i0, j0).r
			var sl2: float = maxf(absf(img.get_pixel(mini(i0 + 1, n - 1), j0).r - h0), absf(img.get_pixel(i0, mini(j0 + 1, n - 1)).r - h0)) / 2.0
			var m: float = maxf(absf(xx), absf(zz))
			var zone: String = "downtown" if m <= 130.0 else ("suburb" if m < 192.0 else "farm")
			if t.creek_closest(xx, zz).x < 8.0:
				zone = "creek"
			zt[zone] = int(zt.get(zone, 0)) + 1
			if sl2 > 0.27:
				zc[zone] = int(zc.get(zone, 0)) + 1
			if zone != "creek" and sl2 > 0.5:
				print("METRIC-STEEP %.0f %% at (%.0f, %.0f) zone %s h %.2f" % [sl2 * 100.0, xx, zz, zone, h0])
			xx += 4.0
		zz += 4.0
	var tot2 := 0
	for k2 in zt:
		tot2 += int(zt[k2])
	for k2 in zt:
		print("ZONE %s samples %d steep %d (%.2f %% of all)" % [k2, zt[k2], int(zc.get(k2, 0)), 100.0 * float(zc.get(k2, 0)) / float(tot2)])
	var keys := hist.keys()
	keys.sort()
	var tot := 0
	for k in keys:
		tot += int(hist[k])
	var line := ""
	for k in keys:
		line += "%d-%d deg %.1f%%  " % [k, k + 5, 100.0 * float(hist[k]) / float(tot)]
	print("SLOPES ", line)
	var N: int = int(OS.get_cmdline_user_args()[0]) if OS.get_cmdline_user_args().size() > 0 else 15
	for k in mini(N, res.size()):
		var r: Array = res[k]
		print("STEEP %.0f %% (%.0f deg) at (%.0f, %.0f) h %.2f creek %.1f" % [r[0] * 100.0, rad_to_deg(atan(r[0])), r[1], r[2], r[3], t.creek_closest(r[1], r[2]).x])
	quit(0)

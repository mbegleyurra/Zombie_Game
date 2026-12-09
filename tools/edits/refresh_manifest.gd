extends SceneTree
## After a hand / scripted edit of the baked scenes, rewrites the per-scene "nodes" and "semantic" counts in
## scenes/world/baked/res/bake_manifest.json so tools/verify_bake.gd keeps checking the CURRENT content.
## Only the numbers that changed are rewritten in place (text edit, the JSON layout is untouched).
## Builder totals (loot, vehicles, forest, dressing) are NOT touched: verify_bake still guards those.
## godot --headless --path . --script res://tools/edits/refresh_manifest.gd

const Bake = preload("res://tools/bake_world.gd")
const MAN := "res://scenes/world/baked/res/bake_manifest.json"


func _init() -> void:
	call_deferred("_run")


func _count(n: Node) -> int:
	var c := 0
	for ch in n.get_children():
		c += 1 + _count(ch)
	return c


func _run() -> void:
	var text := FileAccess.get_file_as_string(MAN)
	var man: Dictionary = JSON.parse_string(text)
	var w: Node = (load("res://scenes/world/world_baked.tscn") as PackedScene).instantiate()
	var changed := 0
	for s in Bake.SCENES:
		var sub: Node = w.get_node(String(s).capitalize().replace(" ", ""))
		var want: Dictionary = man["scenes"][s]
		var got := {"nodes": _count(sub)}
		got.merge(Bake.semantic_counts(sub))
		# locate this scene's object in the text: from `"<s>": {` to the closing of its "semantic" block
		var start := text.find("\"%s\": {" % s, text.find("\"scenes\""))
		var stop := text.find("}", text.find("\"semantic\"", start)) + 1
		var block := text.substr(start, stop - start)
		var nb := block
		for k in got:
			var old_v: int = int(want["nodes"]) if k == "nodes" else int((want["semantic"] as Dictionary).get(k, -1))
			if old_v != int(got[k]):
				var re := RegEx.create_from_string("(\"%s\": )-?\\d+" % k)
				nb = re.sub(nb, "${1}%d" % int(got[k]))
				print("%-10s %-16s %d -> %d" % [s, k, old_v, int(got[k])])
				changed += 1
		text = text.substr(0, start) + nb + text.substr(stop)
	w.free()
	if changed > 0:
		var f := FileAccess.open(MAN, FileAccess.WRITE)
		f.store_string(text)
	print("MANIFEST ", changed, " value(s) updated")
	quit(0)

extends Node
## Dead Acres 2 draw-distance limits (VirtualBox / gl_compatibility budget). Runs once after the world is built and
## gives small things a visibility range where the bake left none: furniture and loot models (built by the
## instanced .glb scenes / loot scripts, so not settable in the baked .tscn) and small street props.
## Tune the distances here; set `enabled = false` to see everything.

@export var enabled: bool = true
@export var furniture_range: float = 45.0
@export var loot_range: float = 35.0
@export var prop_range: float = 160.0
@export var vegetation_range: float = 280.0


func _ready() -> void:
	if enabled:
		_apply.call_deferred()


func _apply() -> void:
	var world: Node = get_parent()
	if world == null:
		return
	var n := 0
	for c in world.get_children():
		var nm := String(c.name)
		if nm == "Markers":
			n += _limit(c, loot_range)
		elif nm == "Props" or nm == "Sidewalks" or nm == "StreetLights" or nm == "TrafficLights" or nm == "Signs" or nm == "Yards":
			n += _limit(c, prop_range)
		elif nm == "KayKitForest" or nm == "Vegetation":
			n += _limit(c, vegetation_range)
	for f in world.find_children("Furniture", "Node3D", true, false):
		n += _limit(f, furniture_range)
	print("[World2] visibility ranges set on %d meshes" % n)


static func _limit(root: Node, dist: float) -> int:
	var n := 0
	for g in root.find_children("*", "GeometryInstance3D", true, false):
		var gi := g as GeometryInstance3D
		if gi.visibility_range_end <= 0.0:
			gi.visibility_range_end = dist
			gi.visibility_range_end_margin = dist * 0.1
			n += 1
	return n

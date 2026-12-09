extends Control
## Dynamic crosshair at the exact screen centre. The gap between the four ticks (a ring for multi-pellet
## guns) is the weapon's live spread cone converted to pixels with the viewing camera's FOV, so every
## shot lands inside it: WeaponController picks each pellet's direction inside that same cone around the
## camera's centre ray (see WeaponController._fire_shot). Hip fire, moving, crouching, jumping and the ADS
## FOV change all show up because both read WeaponController.current_spread_deg() and the live camera.
## While aiming down sights only a faint centre dot (and a shotgun's pellet ring) remains.

const COLOR := Color(1.0, 1.0, 1.0, 0.9)
const OUTLINE := Color(0.0, 0.0, 0.0, 0.6)
const TICK_LEN := 9.0
const THICK := 2.0
const MIN_GAP := 3.0   ## ticks never close up completely so a zero-spread crosshair stays readable

var weapons: WeaponController
var aiming: bool = false


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)


func _process(_delta: float) -> void:
	if visible:
		queue_redraw()


## Spread cone half angle (degrees) -> pixels from the screen centre on this control, using the camera that
## renders the view (vertical FOV unless the camera keeps width).
static func cone_to_pixels(cone_deg: float, cam: Camera3D, screen: Vector2) -> float:
	if cam == null or cone_deg <= 0.0:
		return 0.0
	var half_fov := deg_to_rad(cam.fov) * 0.5
	var half := screen.y * 0.5 if cam.keep_aspect == Camera3D.KEEP_HEIGHT else screen.x * 0.5
	return tan(deg_to_rad(cone_deg)) / tan(half_fov) * half


## Radius of the drawn spread cone in pixels right now.
func spread_radius_px() -> float:
	if weapons == null:
		return 0.0
	return cone_to_pixels(weapons.current_spread_deg(), get_viewport().get_camera_3d(), size)


func _draw() -> void:
	var c := size * 0.5
	var wd: WeaponData = weapons.weapon_data() if weapons != null else null
	var r := spread_radius_px()
	var pellets := wd != null and wd.pellets > 1
	if wd == null:
		draw_circle(c, 2.0, OUTLINE)
		draw_circle(c, 1.2, COLOR)
		return
	if aiming:
		draw_circle(c, 1.5, Color(1, 1, 1, 0.5))
		if pellets and r > 4.0:
			draw_arc(c, r, 0.0, TAU, 48, Color(1, 1, 1, 0.35), 1.0, true)
		return
	draw_circle(c, 2.0, OUTLINE)
	draw_circle(c, 1.2, COLOR)
	if pellets:
		draw_arc(c, maxf(r, MIN_GAP), 0.0, TAU, 64, OUTLINE, THICK + 2.0, true)
		draw_arc(c, maxf(r, MIN_GAP), 0.0, TAU, 64, COLOR, THICK, true)
		return
	var gap := maxf(r, MIN_GAP)
	for dir in [Vector2.UP, Vector2.DOWN, Vector2.LEFT, Vector2.RIGHT]:
		var a: Vector2 = c + dir * gap
		var b: Vector2 = c + dir * (gap + TICK_LEN)
		draw_line(a - dir, b + dir, OUTLINE, THICK + 2.0)
		draw_line(a, b, COLOR, THICK)

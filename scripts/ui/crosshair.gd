extends Control
## Dynamic RED CROSS crosshair at the exact screen centre: a red '+' with a small gap in the middle and a thin dark
## outline so it reads on sky, grass and walls. The gap between the four arms (plus a thin ring for multi-pellet guns)
## is the weapon's live spread cone converted to pixels with the viewing camera's FOV, so every shot lands inside it:
## WeaponController picks each pellet's direction inside that same cone around the camera's centre ray (see
## WeaponController._fire_shot). Hip fire, moving, crouching, jumping and the ADS FOV change all show up because both
## read WeaponController.current_spread_deg() and the live camera. With no spread the round goes to the centre of the
## gap. While aiming down sights a small, thin red cross stays on the screen centre: it sits on the front sight tip
## (or the scope reticle), which WeaponController.ads_pose puts on the same centre ray.

const COLOR := Color(1.0, 0.12, 0.08, 0.95)
const OUTLINE := Color(0.0, 0.0, 0.0, 0.7)
const ARM_LEN := 9.0
const THICK := 2.0
const MIN_GAP := 3.0   ## arms never close up completely: the centre gap stays visible at zero spread
const ADS_ARM := 5.0
const ADS_GAP := 2.0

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


## Red '+' centred on c: four arms from `gap` to `gap + arm` px, each with a 1 px dark outline all round.
func _cross(c: Vector2, gap: float, arm: float, thick: float, col: Color) -> void:
	for dir in [Vector2.UP, Vector2.DOWN, Vector2.LEFT, Vector2.RIGHT]:
		var a: Vector2 = c + dir * gap
		var b: Vector2 = c + dir * (gap + arm)
		draw_line(a - dir, b + dir, OUTLINE, thick + 2.0)
	for dir in [Vector2.UP, Vector2.DOWN, Vector2.LEFT, Vector2.RIGHT]:
		draw_line(c + dir * gap, c + dir * (gap + arm), col, thick)


func _draw() -> void:
	var c := size * 0.5   # exactly the centre ray of the camera (between the two middle pixels at even sizes)
	var wd: WeaponData = weapons.weapon_data() if weapons != null else null
	if wd == null:
		_cross(c, 2.0, 4.0, 1.0, Color(COLOR, 0.6))
		return
	var r := spread_radius_px()
	var pellets := wd.pellets > 1
	if aiming:
		_cross(c, ADS_GAP, ADS_ARM, 1.0, COLOR)
		if pellets and r > 4.0:
			draw_arc(c, r, 0.0, TAU, 48, Color(COLOR, 0.4), 1.0, true)
		return
	var gap := maxf(r, MIN_GAP)
	_cross(c, gap, ARM_LEN, THICK, COLOR)
	if pellets:
		draw_arc(c, gap, 0.0, TAU, 64, OUTLINE, 3.0, true)
		draw_arc(c, gap, 0.0, TAU, 64, Color(COLOR, 0.8), 1.0, true)

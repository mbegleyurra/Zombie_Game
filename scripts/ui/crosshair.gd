extends Control
## Dynamic RED CROSS crosshair at the exact screen centre: a red '+' with a small gap in the middle and a thin dark
## outline so it reads on sky, grass and walls. The gap between the four arms (plus a thin ring for multi-pellet guns)
## is the weapon's live spread cone converted to pixels with the viewing camera's FOV, so every shot lands inside it:
## WeaponController picks each pellet's direction inside that same cone around the camera's centre ray (see
## WeaponController._fire_shot). Hip fire, moving, crouching, jumping and the ADS FOV change all show up because both
## read WeaponController.current_spread_deg() and the live camera. With no spread the round goes to the centre of the
## gap. While aiming down sights the cross fades out with the ADS amount and is gone at full ADS: the iron sights
## themselves are the aiming reference then (rear aperture / notch, front post and the impact all sit on the screen
## centre, see viewmodel.gd AdsCorrection), and it comes back as the gun leaves the shoulder.

const COLOR := Color(1.0, 0.12, 0.08, 0.95)
const OUTLINE := Color(0.0, 0.0, 0.0, 0.7)
const ARM_LEN := 9.0
const THICK := 2.0
const MIN_GAP := 3.0   ## arms never close up completely: the centre gap stays visible at zero spread
const ADS_FADE := 0.6   ## ADS amount at which the cross has faded out completely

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


## Barrel offset from the screen centre in pixels (WeaponController.aim_offset_deg: x right, y up).
func aim_offset_px() -> Vector2:
	if weapons == null or not weapons.has_method("aim_offset_deg"):
		return Vector2.ZERO
	var o: Vector2 = weapons.aim_offset_deg()
	var cam := get_viewport().get_camera_3d()
	var px := Vector2(cone_to_pixels(absf(o.x), cam, size) * signf(o.x), -cone_to_pixels(absf(o.y), cam, size) * signf(o.y))
	return px


## Red '+' centred on c: four arms from `gap` to `gap + arm` px, each with a 1 px dark outline all round.
func _cross(c: Vector2, gap: float, arm: float, thick: float, col: Color, k: float = 1.0) -> void:
	for dir in [Vector2.UP, Vector2.DOWN, Vector2.LEFT, Vector2.RIGHT]:
		var a: Vector2 = c + dir * gap
		var b: Vector2 = c + dir * (gap + arm)
		draw_line(a - dir, b + dir, Color(OUTLINE, OUTLINE.a * k), thick + 2.0)
	for dir in [Vector2.UP, Vector2.DOWN, Vector2.LEFT, Vector2.RIGHT]:
		draw_line(c + dir * gap, c + dir * (gap + arm), col, thick)


## Opacity of the gun crosshair: 1 at the hip, fading to 0 as the gun comes up to the eye (ADS amount from the
## controller, so it follows the aim-in / aim-out time). 0 = nothing is drawn.
func ads_alpha() -> float:
	if weapons == null or weapons.weapon_data() == null:
		return 1.0
	var a: float = weapons.ads_amount() if weapons.has_method("ads_amount") else (1.0 if aiming else 0.0)
	return clampf(1.0 - a / ADS_FADE, 0.0, 1.0)


func _draw() -> void:
	var c := size * 0.5   # exactly the centre ray of the camera (between the two middle pixels at even sizes)
	var wd: WeaponData = weapons.weapon_data() if weapons != null else null
	if wd != null:
		c += aim_offset_px()   # free aim: the cross sits where the barrel points (lag behind fast turns, breathing)
	if wd == null:
		_cross(c, 2.0, 4.0, 1.0, Color(COLOR, 0.6))
		return
	var k := ads_alpha()
	if weapons.has_method("is_obstructed") and weapons.is_obstructed():
		return   # gun in low ready against a wall: nothing to aim with
	if k <= 0.0:
		return   # aiming down sights: the sights are the crosshair
	var col := Color(COLOR, COLOR.a * k)
	var r := spread_radius_px()
	var pellets := wd.pellets > 1
	var gap := maxf(r, MIN_GAP)
	_cross(c, gap, ARM_LEN, THICK, col, k)
	if pellets:
		draw_arc(c, gap, 0.0, TAU, 64, Color(OUTLINE, OUTLINE.a * k), 3.0, true)
		draw_arc(c, gap, 0.0, TAU, 64, Color(COLOR, 0.8 * k), 1.0, true)

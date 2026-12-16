extends ColorRect
## Full-screen rifle-scope picture for scoped guns (the Remington 700's 3-9x40): a round field of view with a thin
## duplex reticle (heavy outer posts, fine centre cross) and black beyond the tube, with a soft dark edge ring. The
## world zoom itself is WeaponData.ads_fov; this only draws the glass. Shown by the viewmodel at full ADS
## (viewmodel.gd _update_scope), drawn under the HUD. The reticle centre is the screen centre, where every round goes.

const SHADER := """
shader_type canvas_item;
uniform float radius = 0.46;     // field of view radius, share of the screen height
uniform float edge = 0.035;      // dark ring blending the field into the black surround
uniform float fine = 0.0011;     // half width of the fine cross (share of screen height)
uniform float post = 0.0045;     // half width of the heavy outer posts
uniform float post_gap = 0.16;   // posts start this far from the centre (share of height)
void fragment() {
	vec2 px = SCREEN_PIXEL_SIZE;
	vec2 res = 1.0 / px;
	vec2 p = (FRAGCOORD.xy - res * 0.5) / res.y;   // centred, in screen heights
	float r = length(p);
	float outside = smoothstep(radius - edge, radius, r);
	float ring = smoothstep(radius - edge * 2.5, radius - edge, r) * 0.55;
	float ax = abs(p.x);
	float ay = abs(p.y);
	float cross = (ax < fine || ay < fine) ? 1.0 : 0.0;
	float posts = ((ax < post && ay > post_gap) || (ay < post && ax > post_gap)) ? 1.0 : 0.0;
	float a = max(max(outside, ring), max(cross * 0.9, posts));
	COLOR = vec4(0.0, 0.0, 0.0, clamp(a, 0.0, 1.0));
}
"""


static func make() -> Control:
	var c := ColorRect.new()
	c.set_script(load("res://scripts/weapons/scope_view.gd"))
	c.name = "ScopeView"
	c.set_anchors_preset(Control.PRESET_FULL_RECT)
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	c.color = Color(0, 0, 0, 1)
	var sh := Shader.new()
	sh.code = SHADER
	var m := ShaderMaterial.new()
	m.shader = sh
	c.material = m
	c.visible = false
	return c

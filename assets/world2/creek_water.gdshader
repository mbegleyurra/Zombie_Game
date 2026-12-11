shader_type spatial;
// Dead Acres 2 creek water (gl_compatibility safe): murky green-brown creek water. The sky shows in it at a glance
// (Schlick fresnel on a smooth, rippled surface reflects the scene's sky; a little extra sky tint toward grazing
// angles so it reads as water even where the reflection probe is dim), it gets see-through over the shallow edges
// (the muddy bed shows), and two scrolling ripple normal maps move downstream (UV.y = metres along the creek,
// UV.x = -1 .. 1 across). Lit albedo, no emission: it darkens with the scene at dusk / night.
render_mode blend_mix, depth_draw_opaque, cull_back, specular_schlick_ggx;

uniform vec4 deep_col : source_color = vec4(0.13, 0.145, 0.08, 1.0);
uniform vec4 shallow_col : source_color = vec4(0.27, 0.25, 0.16, 1.0);
uniform vec4 sky_tint : source_color = vec4(0.46, 0.5, 0.48, 1.0);
uniform sampler2D ripples : hint_normal, filter_linear_mipmap, repeat_enable;
uniform float flow = 0.35;        // m/s downstream
uniform float alpha_mid = 0.9;
uniform float alpha_edge = 0.42;

void fragment() {
	vec2 uv = UV;
	vec2 a = vec2(uv.x * 0.45, uv.y * 0.18 - TIME * flow * 0.18);
	vec2 b = vec2(uv.x * 0.3 + 0.31, uv.y * 0.11 - TIME * flow * 0.07 + 0.53);
	vec3 n1 = texture(ripples, a).rgb;
	vec3 n2 = texture(ripples, b).rgb;
	NORMAL_MAP = normalize(mix(n1, n2, 0.5));
	NORMAL_MAP_DEPTH = 0.35;
	float edge = smoothstep(0.3, 1.0, abs(uv.x));
	// view-angle term on the geometric normal (stable, no sparkle): 0 looking straight down, 1 at grazing
	float fres = pow(1.0 - clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0), 3.0);
	vec3 body = mix(deep_col.rgb, shallow_col.rgb, edge * 0.85);
	ALBEDO = mix(body, sky_tint.rgb, clamp(fres * 0.32, 0.0, 0.28));
	ALPHA = mix(alpha_mid, alpha_edge, edge) + fres * 0.08;
	ROUGHNESS = 0.2;
	METALLIC = 0.0;
	SPECULAR = 0.25;
}

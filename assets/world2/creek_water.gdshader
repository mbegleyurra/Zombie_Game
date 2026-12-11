shader_type spatial;
// Dead Acres 2 creek water (gl_compatibility safe): murky green-brown, mostly opaque, a soft sky sheen and two
// scrolling ripple normal maps moving downstream (UV.y = metres along the creek, UV.x = across).
render_mode blend_mix, depth_draw_opaque, cull_back, specular_schlick_ggx;

uniform vec4 deep_col : source_color = vec4(0.07, 0.09, 0.05, 1.0);
uniform vec4 shallow_col : source_color = vec4(0.2, 0.19, 0.12, 1.0);
uniform sampler2D ripples : hint_normal, filter_linear_mipmap, repeat_enable;
uniform float flow = 0.35;        // m/s downstream
uniform float alpha_mid = 0.86;

void fragment() {
	vec2 uv = UV;
	vec2 a = vec2(uv.x * 0.45, uv.y * 0.18 - TIME * flow * 0.18);
	vec2 b = vec2(uv.x * 0.3 + 0.31, uv.y * 0.11 - TIME * flow * 0.07 + 0.53);
	vec3 n1 = texture(ripples, a).rgb;
	vec3 n2 = texture(ripples, b).rgb;
	NORMAL_MAP = normalize(mix(n1, n2, 0.5));
	NORMAL_MAP_DEPTH = 0.4;
	// shallower (lighter, more see-through) toward the banks: UV.x runs -1 .. 1 across the channel
	float edge = smoothstep(0.35, 1.0, abs(uv.x));
	ALBEDO = mix(deep_col.rgb, shallow_col.rgb, edge * 0.8);
	ALPHA = mix(alpha_mid, 0.55, edge);
	ROUGHNESS = 0.3;
	METALLIC = 0.0;
	SPECULAR = 0.15;
}

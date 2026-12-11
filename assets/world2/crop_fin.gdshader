shader_type spatial;
// Dead Acres 2 standing wheat (gl_compatibility safe): vertical stalk cards in a crossed grid of rows across the field
// (w2_rural._wheat_fins), alpha-scissored from assets/world2/tex/wheat_stalks.png (UV.x = metres along the row,
// UV.y = 0 at the ear tips .. 1 at the ground). The ears sway in a slow gusting wind; the cards are lit like the
// crop canopy (normal bent up), not like walls, and get darker toward the ground inside the crop.
render_mode cull_disabled, depth_draw_opaque, diffuse_lambert, specular_disabled;

uniform sampler2D stalks : source_color, filter_linear_mipmap, repeat_enable;
uniform vec3 tint : source_color = vec3(0.8, 0.74, 0.62);
uniform float sway = 0.08;       // metres at the ear tips
uniform float wind_speed = 1.2;

varying float up_frac;

void vertex() {
	vec3 w = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float top = 1.0 - UV.y;
	float ph = TIME * wind_speed + w.x * 0.19 + w.z * 0.13;
	float gust = sin(ph) * 0.7 + sin(ph * 2.3 + w.z * 0.4) * 0.3 + 0.35 * sin(TIME * 0.31 + w.x * 0.02);
	VERTEX.xz += vec2(0.8, 0.6) * sway * gust * top * top;
	up_frac = top;
}

void fragment() {
	vec4 t = texture(stalks, UV);
	ALBEDO = t.rgb * tint * mix(0.5, 1.0, smoothstep(0.05, 0.75, up_frac));
	ALPHA = t.a;
	ALPHA_SCISSOR_THRESHOLD = 0.5;
	vec3 up = normalize((VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz);
	vec3 nf = FRONT_FACING ? NORMAL : -NORMAL;
	NORMAL = normalize(mix(nf, up, 0.5));
	ROUGHNESS = 0.9;
}

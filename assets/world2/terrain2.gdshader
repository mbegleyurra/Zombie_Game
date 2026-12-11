shader_type spatial;
// Dead Acres 2 ground (gl_compatibility safe). Grass tinted per vertex (lush valley bottoms, drier crests and
// farmland). Bare soil where the bake marks earthworks / banks / creek margins (vertex alpha: cut faces strongly, fills
// lightly) or the ground gets steep (per pixel), with gravel and broken stone on cut faces (UV2.x = how deep the cut
// is) and on the steepest slopes. Value noise at two scales breaks every edge into patches, so grass, soil and stone
// blend like a real graded bank. World-space UVs.

uniform sampler2D grass_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D dirt_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D rock_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float grass_span = 4.0;
uniform float dirt_span = 4.0;
uniform float rock_span = 3.0;
uniform vec3 dirt_tint : source_color = vec3(0.96, 0.93, 0.9);
uniform vec3 rock_tint : source_color = vec3(0.95, 0.93, 0.9);

varying vec3 wpos;
varying vec3 wnrm;
varying float cut;

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), u.x), mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), u.x), u.y);
}

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wnrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	cut = UV2.x;
}

void fragment() {
	vec3 g = texture(grass_tex, wpos.xz / grass_span).rgb;
	vec3 g2 = texture(grass_tex, wpos.xz / (grass_span * 7.3) + vec2(0.37, 0.71)).rgb;
	g *= mix(vec3(0.86), vec3(1.12), smoothstep(0.25, 0.75, dot(g2, vec3(0.33))));
	g *= COLOR.rgb;
	vec3 an = abs(wnrm);
	// stone: top-down on gentle ground, projected on the face it shows on steep banks
	vec2 ruv = (an.x > an.z ? wpos.zy : wpos.xy) / rock_span;
	vec3 r = mix(texture(rock_tex, wpos.xz / rock_span).rgb, texture(rock_tex, ruv).rgb, smoothstep(0.15, 0.5, 1.0 - an.y)) * rock_tint;
	// soil: brown earth with grit in it (more on cut faces: gravelly subsoil)
	vec3 d = texture(dirt_tex, wpos.xz / dirt_span).rgb * dirt_tint;
	d = mix(d, texture(rock_tex, wpos.xz / 1.3).rgb * 0.9, 0.12 + 0.3 * cut);
	float slope = 1.0 - clamp(wnrm.y, 0.0, 1.0);   // 0.03 ~ 14 deg, 0.06 ~ 20 deg, 0.106 ~ 26.6 deg (1:2)
	float n = vnoise(wpos.xz / 5.5) * 0.65 + vnoise(wpos.xz / 1.6 + 17.3) * 0.35 - 0.5;   // -0.5 .. 0.5
	float n2 = vnoise(wpos.xz / 0.9 + 41.7) - 0.5;
	float bare = COLOR.a * 1.1 + smoothstep(0.05, 0.15, slope) * 0.45 + cut * 0.35 * smoothstep(0.03, 0.08, slope) + n * 0.9 - 0.25;
	bare = smoothstep(0.25, 0.6, bare);
	// stones in patches on cut faces and the steepest ground
	float rockw = smoothstep(0.45, 0.75, cut * 0.55 + slope * 2.0 + n2 * 0.8 + n * 0.3) * bare;
	vec3 c = mix(g, d, bare);
	c = mix(c, r, clamp(rockw, 0.0, 1.0));
	ALBEDO = c;
	ROUGHNESS = 0.95;
	SPECULAR = 0.25;
}

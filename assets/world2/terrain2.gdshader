shader_type spatial;
// Dead Acres 2 ground (gl_compatibility safe): grass tinted per vertex (lush valley bottoms, drier ridge tops and
// farmland), bare earth where the bake marks banks / cuts / creek margins (vertex alpha) or the ground gets steep,
// and rock on the steepest cuts. World-space UVs; a coarse second grass sample breaks up the tiling.

uniform sampler2D grass_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D dirt_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D rock_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float grass_span = 4.0;
uniform float dirt_span = 4.0;
uniform float rock_span = 3.0;
uniform vec3 dirt_tint : source_color = vec3(0.6, 0.5, 0.4);
uniform vec3 rock_tint : source_color = vec3(0.62, 0.6, 0.56);

varying vec3 wpos;
varying vec3 wnrm;

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wnrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	vec3 g = texture(grass_tex, wpos.xz / grass_span).rgb;
	vec3 g2 = texture(grass_tex, wpos.xz / (grass_span * 7.3) + vec2(0.37, 0.71)).rgb;
	g *= mix(vec3(0.86), vec3(1.12), smoothstep(0.25, 0.75, dot(g2, vec3(0.33))));
	g *= COLOR.rgb;
	vec3 d = texture(dirt_tex, wpos.xz / dirt_span).rgb * dirt_tint;
	vec3 an = abs(wnrm);
	vec2 ruv = (an.x > an.z ? wpos.zy : wpos.xy) / rock_span;
	vec3 r = texture(rock_tex, ruv).rgb * rock_tint;
	float slope = 1.0 - clamp(wnrm.y, 0.0, 1.0);
	// patchy edges: the dirt texture's own brightness shifts the threshold
	float n = dot(texture(dirt_tex, wpos.xz / 9.0).rgb, vec3(0.33)) - 0.45;
	float bare = clamp(COLOR.a * 1.25 + smoothstep(0.09, 0.2, slope) * 0.7 + n * 0.9 - 0.08, 0.0, 1.0);
	bare = smoothstep(0.15, 0.85, bare);
	float rockw = smoothstep(0.17, 0.3, slope + n * 0.15) * bare;
	vec3 c = mix(g, d, bare);
	c = mix(c, r, rockw);
	ALBEDO = c;
	ROUGHNESS = 0.95;
	SPECULAR = 0.25;
}

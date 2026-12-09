// Survivor look for the Kenney Mini player bodies (PlayerModel). The Mini pack shares one 8x8-cell palette texture;
// tint_tex holds one linear multiplier per palette cell that turns the toy colours into worn ones (olive, khaki, faded
// denim, leather, grey; skin cells stay 1.0). Vertex COLOR is baked by PlayerModel from the rest pose: r = dirt,
// g = blood, so the stains stay put on the clothes while the body animates.
shader_type spatial;

uniform sampler2D albedo_tex : source_color, filter_nearest;
uniform sampler2D tint_tex : filter_nearest, repeat_disable;
uniform vec3 dirt_color : source_color = vec3(0.23, 0.19, 0.14);
uniform vec3 blood_color : source_color = vec3(0.30, 0.04, 0.03);

void fragment() {
	vec3 c = texture(albedo_tex, UV).rgb * texture(tint_tex, UV).rgb;
	c = mix(c, c * dirt_color * 2.2, COLOR.r * 0.7);
	c = mix(c, blood_color, COLOR.g);
	ALBEDO = c;
	ROUGHNESS = 0.95;
	SPECULAR = 0.2;
}

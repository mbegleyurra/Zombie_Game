// Survivor look for the Kenney Mini player bodies (PlayerModel). The Mini pack shares one 8x8-cell palette texture;
// tint_tex holds one linear multiplier per palette cell that turns the toy colours into worn ones (olive, khaki, faded
// denim, leather, grey; skin cells stay 1.0). Vertex COLOR is baked by PlayerModel from the rest pose: r = dirt,
// g = blood, so the stains stay put on the clothes while the body animates.
shader_type spatial;

uniform sampler2D albedo_tex : source_color, filter_nearest;
uniform sampler2D tint_tex : filter_nearest, repeat_disable;
uniform vec3 dirt_color : source_color = vec3(0.23, 0.19, 0.14);
uniform vec3 blood_color : source_color = vec3(0.30, 0.04, 0.03);
uniform vec3 dark_floor = vec3(0.12, 0.1, 0.085);   // linear (about sRGB 0.38 / 0.35 / 0.32)

void fragment() {
	vec3 c = texture(albedo_tex, UV).rgb * texture(tint_tex, UV).rgb;
	c = mix(c, c * dirt_color * 2.2, COLOR.r * 0.7);
	c = mix(c, blood_color, COLOR.g);
	// never near-black: black hair / dark cloth cells read as a featureless black block from behind (third person),
	// so the darkest colours are lifted to a dark brown-grey floor that still shades with the light
	c = max(c, dark_floor);
	ALBEDO = c;
	ROUGHNESS = 0.95;
	RIM = 0.35;          // a soft edge light so a back turned away from the sun still shows its shape
	RIM_TINT = 0.6;
	SPECULAR = 0.2;
}

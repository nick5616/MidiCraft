// Flat-shaded low-poly foliage (vertex colors) with wind sway that grows
// with height.
shader_type spatial;
render_mode cull_back, diffuse_lambert, specular_disabled;

global uniform vec3 wind;
uniform float sway = 1.0;

void vertex() {
	vec3 root = MODEL_MATRIX[3].xyz;
	float h = max(VERTEX.y, 0.0);
	float t = sin(TIME * 0.9 + root.x * 0.05 + root.z * 0.03);
	vec3 lean = vec3(wind.x, 0.0, wind.z) * (0.6 + 0.4 * t) * sway * h * h * 0.0035;
	VERTEX += inverse(mat3(MODEL_MATRIX)) * lean;
}

void fragment() {
	ALBEDO = COLOR.rgb;
	ROUGHNESS = 0.95;
	BACKLIGHT = COLOR.rgb * 0.25;
}

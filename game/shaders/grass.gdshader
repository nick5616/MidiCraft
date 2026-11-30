// Wind-blown grass blades. Wind is a shared global so grass, banners and
// trees all lean the same way.
shader_type spatial;
render_mode cull_disabled, diffuse_lambert, specular_disabled;

global uniform vec3 wind;

uniform vec4 base_color : source_color = vec4(0.1, 0.2, 0.05, 1.0);
uniform vec4 tip_color : source_color = vec4(0.42, 0.56, 0.2, 1.0);

varying float h;

void vertex() {
	h = clamp(VERTEX.y / 0.4, 0.0, 1.0);
	vec3 root = MODEL_MATRIX[3].xyz;
	float strength = length(wind);
	float gust = sin(TIME * 1.3 + root.x * 0.12 + root.z * 0.07) * 0.5 + 0.5;
	float flutter = sin(TIME * 4.0 + root.x * 1.7 + root.z * 2.3) * 0.15;
	vec3 lean = vec3(wind.x, 0.0, wind.z) * (0.18 + 0.35 * gust) + vec3(flutter, 0.0, flutter * 0.5) * strength;
	vec3 local_lean = inverse(mat3(MODEL_MATRIX)) * lean;
	VERTEX += local_lean * h * h;
	VERTEX.y -= length(local_lean) * h * h * 0.3;
}

void fragment() {
	vec3 col = mix(base_color.rgb, tip_color.rgb, h) * COLOR.rgb;
	ALBEDO = col;
	BACKLIGHT = col * 0.6;
	ROUGHNESS = 0.9;
	AO = mix(0.4, 1.0, h);
	AO_LIGHT_AFFECT = 0.6;
}

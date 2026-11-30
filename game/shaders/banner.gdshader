// Lane banners: cloth that ripples with the shared wind.
shader_type spatial;
render_mode cull_disabled, diffuse_lambert;

global uniform vec3 wind;
uniform vec4 color : source_color = vec4(0.8, 0.3, 0.3, 1.0);
uniform float glow = 0.0;

void vertex() {
	float free_end = UV.x; // 0 at the pole
	float w = length(wind);
	VERTEX.z += sin(TIME * 3.0 + UV.x * 6.0) * 0.08 * free_end * (0.5 + w);
	VERTEX.x += wind.x * 0.05 * free_end;
}

void fragment() {
	float stripe = step(0.82, UV.y) + step(UV.y, 0.1);
	ALBEDO = mix(color.rgb, color.rgb * 0.55, stripe);
	EMISSION = color.rgb * glow * 1.5;
	BACKLIGHT = color.rgb * 0.5;
}

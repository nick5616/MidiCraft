// The translucent preview block under the crosshair, and selections.
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_back, shadows_disabled;

uniform vec4 color : source_color = vec4(1.0, 0.95, 0.8, 1.0);
uniform float strength = 0.35;

void fragment() {
	vec2 e = min(UV, 1.0 - UV);
	float edge = 1.0 - smoothstep(0.0, 0.08, min(e.x, e.y));
	float pulse = 0.75 + 0.25 * sin(TIME * 6.0);
	ALBEDO = color.rgb * (0.25 + edge * 1.4) * strength * pulse;
}

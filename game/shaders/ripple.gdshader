// A ripple of displaced air pushed out by each note-on.
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled;

instance uniform vec4 ripple_color : source_color = vec4(1.0);
instance uniform float life = 0.0;

void vertex() {
	float s = length(MODEL_MATRIX[0].xyz);
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0] * s, INV_VIEW_MATRIX[1] * s, INV_VIEW_MATRIX[2] * s, MODEL_MATRIX[3]);
}

void fragment() {
	float d = length(UV - 0.5) * 2.0;
	float r = 0.55 + life * 0.4;
	float w = 0.12 * (1.0 - life) + 0.02;
	float ring = smoothstep(r - w, r, d) * (1.0 - smoothstep(r, r + w * 0.6, d));
	float core = (1.0 - smoothstep(0.0, 0.5, d)) * (1.0 - life) * 0.35;
	float a = (ring + core) * pow(1.0 - life, 1.5);
	ALBEDO = ripple_color.rgb * a * 1.6;
}

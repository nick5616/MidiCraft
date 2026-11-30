// Loom view backdrop: rows, in-scale stripes, the home row and bar lines.
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled;

uniform vec2 cells = vec2(64.0, 49.0); // steps, rows
uniform float home_row = 24.0;
uniform float drum = 0.0;
uniform sampler2D row_mask : filter_nearest; // r = in scale, per row
uniform float opacity = 1.0;

varying vec2 lp;

void vertex() {
	lp = (VERTEX.xy + 0.5) * cells; // cells across the quad
}

void fragment() {
	vec2 c = lp;
	float row = floor(c.y);
	float in_scale = texture(row_mask, vec2((row + 0.5) / cells.y, 0.5)).r;
	float t = clamp((row - home_row) / max(cells.y - home_row, 1.0), 0.0, 1.0);
	float b = clamp((home_row - row) / max(home_row, 1.0), 0.0, 1.0);
	vec3 base = row >= home_row ? mix(vec3(0.36, 0.5, 0.68), vec3(0.22, 0.32, 0.5), t) : mix(vec3(0.33, 0.26, 0.19), vec3(0.2, 0.15, 0.13), b);
	if (drum > 0.5) {
		base = mod(row, 2.0) < 1.0 ? vec3(0.22, 0.2, 0.25) : vec3(0.27, 0.25, 0.3);
	} else {
		base *= mix(0.55, 1.0, in_scale);
	}
	vec2 f = fract(c);
	float hline = 1.0 - smoothstep(0.0, 0.04, f.y);
	float beat = mod(floor(c.x), 4.0) == 0.0 ? 1.0 : 0.0;
	float bar = mod(floor(c.x), 16.0) == 0.0 ? 1.0 : 0.0;
	float vline = 1.0 - smoothstep(0.0, 0.03 + bar * 0.05, f.x);
	vec3 col = base;
	col = mix(col, col * 0.6, hline * 0.6);
	col = mix(col, vec3(1.0), vline * (0.05 + beat * 0.12 + bar * 0.35));
	if (drum < 0.5 && row == home_row) {
		col = mix(col, vec3(0.35, 0.62, 0.22), 0.55);
	}
	ALBEDO = col;
	ALPHA = opacity;
}

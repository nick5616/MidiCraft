// The Tide: a band of light that sweeps sunwise round the Ring; it is the
// playhead. The box spans every lane; its inner and outer sheets draw.
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled;

uniform vec4 color : source_color = vec4(1.0, 0.82, 0.5, 1.0);
uniform float intensity = 1.0;
uniform vec3 size = vec3(2.0, 20.0, 4.0);

varying vec3 lp;
varying vec3 ln;

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

void vertex() {
	lp = VERTEX / size + 0.5; // 0..1 in each axis
	ln = NORMAL;
}

void fragment() {
	// Only the long side sheets draw: a soft band trailing the leading edge.
	if (abs(ln.z) < 0.5) {
		discard;
	}
	float lead = pow(clamp(lp.x, 0.0, 1.0), 3.0) * 0.55 + smoothstep(0.93, 1.0, lp.x) * 0.9;
	float vfade = smoothstep(0.0, 0.08, lp.y) * (1.0 - smoothstep(0.85, 1.0, lp.y));
	float shimmer = 0.75 + 0.25 * sin(lp.y * 40.0 - TIME * 3.0 + sin(lp.x * 9.0 + TIME));
	float grain = 0.85 + 0.15 * hash(floor(vec2(lp.y, lp.x) * 64.0) + floor(TIME * 12.0));
	float a = lead * vfade * shimmer * grain * (ln.z > 0.0 ? 1.0 : 0.55);
	ALBEDO = color.rgb * a * intensity * 0.6;
}

// Echoes: the notes inside an ore, projected into the Loom where they sound.
// INSTANCE_CUSTOM.r = time of the last note-on, g = its strength.
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_back, shadows_disabled;

global uniform float now;

varying float glow;
varying vec3 lp;

void vertex() {
	float hit = INSTANCE_CUSTOM.r;
	glow = hit > 0.0 ? clamp(1.0 - (now - hit) * 3.2, 0.0, 1.0) * INSTANCE_CUSTOM.g : 0.0;
	lp = VERTEX;
	VERTEX *= 1.0 + glow * 0.25;
}

void fragment() {
	vec3 a = abs(lp) * 2.0; // 0 center .. 1 faces
	float edge = smoothstep(0.75, 1.0, max(max(a.x, a.y), a.z));
	float base = 0.045 + edge * 0.07;
	ALBEDO = COLOR.rgb * (base + glow * (0.8 + edge));
}

// A note as a star. One point per note; everything about it is looked up by
// its index (VERTEX.x) in small float textures, so changing the view, the
// colors or the playhead never touches the mesh.
//   pos_a, pos_b  where the star sits in the view it's leaving / arriving at
//   note_tex      r = start step, g = length (steps), b = velocity 0..1, a = 1 for drums
//   col_tex       its color in the current color scheme
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled;

uniform sampler2D pos_a : filter_nearest;
uniform sampler2D pos_b : filter_nearest;
uniform sampler2D note_tex : filter_nearest;
uniform sampler2D col_tex : filter_nearest;
uniform float morph = 1.0;      // 0 = view a, 1 = view b (stars move in time order)
uniform float size_a = 0.4;     // star size in meters, per view
uniform float size_b = 0.4;
uniform float px_scale = 800.0; // pixels per meter at 1 m
uniform float playhead = -1.0;  // steps into the loop; -1 when stopped
uniform float loop_len = 64.0;
uniform float reveal = 0.0;     // 1: stars appear only once they've played this time round
uniform float drums = 1.0;      // 0 hides the kit
uniform float brightness = 1.0;
uniform float hover = -1.0;     // the star under the crosshair

varying vec3 v_col;
varying float v_light;

ivec2 cell(int i) {
	return ivec2(i % 256, i / 256);
}

void vertex() {
	int i = int(VERTEX.x + 0.5);
	vec4 nd = texelFetch(note_tex, cell(i), 0);
	float t = nd.r / loop_len;
	float m = smoothstep(0.0, 1.0, clamp(morph * 1.6 - t * 0.6, 0.0, 1.0));
	vec3 p = mix(texelFetch(pos_a, cell(i), 0).xyz, texelFetch(pos_b, cell(i), 0).xyz, m);
	float shown = nd.a > 0.5 ? drums : 1.0;
	float flare = 0.0;
	float sounding = 0.0;
	float memory = 0.0;
	float ahead = 1.0;
	if (playhead >= 0.0) {
		float since = mod(playhead - nd.r + loop_len, loop_len);
		flare = exp(-since * 0.55);
		sounding = since < nd.g ? 1.0 : 0.0;
		// What just sounded keeps an afterglow for a few bars, like a memory;
		// what hasn't sounded yet this time round waits a little dimmer.
		memory = since < loop_len * 0.5 ? exp(-since / 40.0) : 0.0;
		ahead = nd.r > playhead ? 0.75 : 1.0;
		if (reveal > 0.5 && nd.r > playhead) {
			shown = 0.0;
		}
	}
	float phase = fract(sin(float(i) * 12.9898) * 43758.5453);
	float tw = 1.0 + 0.18 * sin(TIME * (1.1 + 1.7 * phase) + phase * 6.2832);
	float picked = abs(float(i) - hover) < 0.5 ? 1.0 : 0.0;
	v_light = brightness * (0.3 + 0.55 * nd.b) * tw * ahead * (1.0 + 3.0 * flare + 0.9 * sounding + 0.8 * memory + 2.0 * picked) * (nd.a > 0.5 ? 0.55 : 1.0);
	v_col = texelFetch(col_tex, cell(i), 0).rgb;
	VERTEX = p;
	vec4 mv = MODELVIEW_MATRIX * vec4(p, 1.0);
	float size = mix(size_a, size_b, m) * (nd.a > 0.5 ? 0.7 : 1.0) * (0.75 + 0.5 * nd.b);
	POINT_SIZE = shown * size * (1.0 + 1.3 * flare + 1.2 * picked) * px_scale / max(-mv.z, 0.2);
}

void fragment() {
	vec2 q = POINT_COORD - 0.5;
	float d = length(q);
	if (d > 0.5) {
		discard;
	}
	// A small hot core and a colored halo: fine and luminous, never a disc.
	// The halo carries the color so bright stars don't wash out to white.
	float core = exp(-d * d * 140.0);
	float halo = exp(-d * d * 22.0) * 0.32 + smoothstep(0.5, 0.0, d) * 0.06;
	ALBEDO = (v_col * (core * 0.7 + halo) + vec3(core * 0.12)) * v_light;
}

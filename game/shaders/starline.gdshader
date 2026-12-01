// A relation between two notes, drawn as a thin line of light between their
// stars. VERTEX = (star a, star b, fraction along). Positions, colors and note
// times come from the same textures the stars use, so lines follow every view
// change. As the music moves from the earlier note to the later one, light
// travels along the line with it.
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled;

uniform sampler2D pos_a : filter_nearest;
uniform sampler2D pos_b : filter_nearest;
uniform sampler2D note_tex : filter_nearest;
uniform sampler2D col_tex : filter_nearest;
uniform float morph = 1.0;
uniform float sky_a = 0.0; // 1 when a view is the inside of a sphere: lines bow along it
uniform float sky_b = 0.0;
uniform float curve = 0.0; // 0 straight .. 1 a high arc
uniform float playhead = -1.0;
uniform float loop_len = 64.0;
uniform float reveal = 0.0;
uniform float opacity = 1.0;
uniform float drums = 1.0;
uniform vec4 tint : source_color = vec4(1.0, 1.0, 1.0, 0.0); // a > 0: a fixed color instead of the stars'

varying vec3 v_col;
varying float v_light;

ivec2 cell(int i) {
	return ivec2(i % 256, i / 256);
}

vec3 star_pos(int i, float t) {
	float m = smoothstep(0.0, 1.0, clamp(morph * 1.6 - t * 0.6, 0.0, 1.0));
	return mix(texelFetch(pos_a, cell(i), 0).xyz, texelFetch(pos_b, cell(i), 0).xyz, m);
}

void vertex() {
	int ia = int(VERTEX.x + 0.5);
	int ib = int(VERTEX.y + 0.5);
	// "along" carries +2 when the two notes rub (a second, tritone or seventh).
	float rub = VERTEX.z > 1.5 ? 1.0 : 0.0;
	float f = VERTEX.z - 2.0 * rub;
	vec4 na = texelFetch(note_tex, cell(ia), 0);
	vec4 nb = texelFetch(note_tex, cell(ib), 0);
	vec3 pa = star_pos(ia, na.r / loop_len);
	vec3 pb = star_pos(ib, nb.r / loop_len);
	vec3 mid = mix(pa, pb, f);
	float sky = mix(sky_a, sky_b, smoothstep(0.0, 1.0, morph));
	vec3 up = normalize(mix(vec3(0.0, 1.0, 0.0), -normalize(mid + vec3(0.0, 0.001, 0.0)), sky));
	vec3 p = mid + up * curve * length(pb - pa) * f * (1.0 - f) * 1.2;
	float at = mix(na.r, nb.r, f); // when the music is at this point of the line
	float glow = 0.0;
	float shown = (na.a > 0.5 || nb.a > 0.5) ? drums : 1.0;
	if (playhead >= 0.0) {
		float since = playhead - at;
		glow = since >= 0.0 ? exp(-since * 0.35) : exp(-since * since * 1.5);
		if (reveal > 0.5 && at > playhead) {
			shown = 0.0;
		}
	}
	v_col = tint.a > 0.0 ? tint.rgb : mix(texelFetch(col_tex, cell(ia), 0).rgb, texelFetch(col_tex, cell(ib), 0).rgb, f);
	// Agreeing notes are joined by a warm, steady line; rubbing notes by a
	// cooler one that shimmers, as close tones beat against each other.
	v_col = mix(v_col, v_col * vec3(0.7, 0.85, 1.25), rub * 0.6);
	float beat = rub > 0.5 ? 0.55 + 0.45 * sin(TIME * 21.0 + f * 30.0 + float(ia) * 1.7) : 1.0;
	v_light = shown * opacity * beat * (0.035 + 1.1 * glow);
	VERTEX = p;
}

void fragment() {
	ALBEDO = v_col * v_light;
}

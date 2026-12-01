// Note blocks and ore. One MultiMesh draws every block in a Ring.
// INSTANCE_CUSTOM: r = texture layer, g = time of the last note-on (the shader
// fades the pulse, so a hit is one buffer write), b = degree
// role (0 root, 1 stable, 2 tension, 3 chromatic) / 4, a = velocity 0..1.
// INSTANCE_COLOR: ore color (white for plain blocks).
shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

uniform sampler2DArray blocks : source_color, filter_nearest_mipmap, repeat_enable;
uniform float block_size = 0.5;

const vec3 MAT_GLOW[8] = vec3[8](
	vec3(1.0, 0.78, 0.5), vec3(0.95, 0.9, 0.8), vec3(1.0, 0.68, 0.45), vec3(1.0, 0.8, 0.38),
	vec3(0.6, 0.95, 1.0), vec3(1.0, 0.6, 0.8), vec3(1.0, 1.0, 1.0), vec3(1.0, 0.75, 0.3));
const float MAT_ROUGH[8] = float[8](0.8, 0.95, 0.85, 0.32, 0.12, 1.0, 0.7, 0.9);
const float MAT_METAL[8] = float[8](0.0, 0.0, 0.0, 0.75, 0.1, 0.0, 0.2, 0.0);
const vec3 ORE_TIER[5] = vec3[5](vec3(0.85, 0.5, 0.3), vec3(0.62, 0.64, 0.68), vec3(0.88, 0.9, 0.94), vec3(0.95, 0.78, 0.3), vec3(0.7, 0.55, 1.0));
const vec3 ROLE_GLOW[4] = vec3[4](vec3(1.0, 0.78, 0.3), vec3(1.0, 0.62, 0.4), vec3(0.45, 0.7, 1.0), vec3(0.75, 0.55, 1.0));

global uniform float night;
global uniform float now;

varying vec3 lpos;
varying vec3 lsize;
varying vec3 lnrm;
varying flat int layer;
varying float glow;
varying float role;
varying float vel;

void vertex() {
	layer = int(INSTANCE_CUSTOM.r + 0.5);
	float hit = INSTANCE_CUSTOM.g;
	float amp = layer == 6 ? 0.3 : mix(0.5, 1.0, INSTANCE_CUSTOM.a);
	glow = hit > 0.0 ? clamp(1.0 - (now - hit) * 2.6, 0.0, 1.0) * amp : 0.0;
	role = INSTANCE_CUSTOM.b * 4.0;
	vel = INSTANCE_CUSTOM.a;
	lsize = vec3(length(MODEL_MATRIX[0].xyz), length(MODEL_MATRIX[1].xyz), length(MODEL_MATRIX[2].xyz));
	lpos = VERTEX * lsize;
	lnrm = NORMAL;
	// Nothing that makes sound is ever visually still: a hit swells the block.
	VERTEX *= 1.0 + glow * 0.07;
}

void fragment() {
	vec3 an = abs(lnrm);
	vec2 uv;
	vec2 half_size;
	if (an.x > an.y && an.x > an.z) {
		uv = lpos.zy;
		half_size = lsize.zy * 0.5;
	} else if (an.y > an.z) {
		uv = lpos.xz;
		half_size = lsize.xz * 0.5;
	} else {
		uv = lpos.xy;
		half_size = lsize.xy * 0.5;
	}
	// Segments are curved-ring pieces of varying width: a whole number of
	// tiles across each, block_size tall.
	vec2 tiles = max(vec2(1.0), round(half_size * 2.0 / block_size));
	uv = (uv + half_size) / (half_size * 2.0) * tiles;
	uv.y = -uv.y;
	vec4 t = texture(blocks, vec3(uv, float(layer)));
	vec3 albedo = t.rgb;
	vec3 emit = vec3(0.0);
	if (layer == 6) {
		// Matrix color shows nesting depth (copper, iron, silver, gold, starmetal);
		// the veins carry the ore's own color.
		vec3 tier = ORE_TIER[int(clamp(role + 0.5, 0.0, 4.0))];
		albedo = mix(albedo * tier * 1.6, albedo * COLOR.rgb * 1.3, t.a);
		emit += COLOR.rgb * t.a * (0.55 + 0.25 * sin(TIME * 1.7 + lpos.x * 3.0));
	} else if (layer == 7) {
		emit += vec3(1.0, 0.7, 0.3) * t.a * (1.6 + 0.4 * sin(TIME * 3.1));
	} else if (layer == 4) {
		emit += vec3(0.35, 0.7, 0.8) * 0.18;
	}
	albedo *= mix(0.6, 1.0, vel);
	vec3 hit = mix(MAT_GLOW[layer], ROLE_GLOW[int(clamp(role + 0.5, 0.0, 3.0))], 0.45);
	if (layer == 6) {
		hit = mix(hit, COLOR.rgb, 0.5);
	}
	emit += hit * glow * 3.0;
	// After dark, music glows faintly from within so builds stay readable.
	emit += albedo * night * 0.22;
	ALBEDO = albedo;
	ROUGHNESS = MAT_ROUGH[layer];
	METALLIC = MAT_METAL[layer];
	EMISSION = emit;
}

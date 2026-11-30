// Flat-shaded terrain colored per face (vertex colors), with a little pixel
// noise so slopes read as hand-made rather than gradient.
shader_type spatial;
render_mode cull_back, diffuse_burley, specular_disabled;

varying vec3 wp;

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453);
}

void vertex() {
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float n = hash(floor(wp.xz * 2.0)) * 0.08 - 0.04;
	ALBEDO = COLOR.rgb * (1.0 + n);
	ROUGHNESS = 1.0;
}

// Still pond water: deep color, sky fresnel and soft ripples.
shader_type spatial;
render_mode cull_back, diffuse_burley, specular_schlick_ggx;

uniform vec4 deep : source_color = vec4(0.05, 0.16, 0.18, 1.0);
uniform vec4 shallow : source_color = vec4(0.18, 0.36, 0.33, 1.0);

void fragment() {
	vec2 p = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xz;
	float r = sin(p.x * 1.3 + TIME * 0.8) * 0.5 + sin(p.y * 1.7 - TIME * 0.6) * 0.5;
	NORMAL = normalize(NORMAL + (VIEW_MATRIX * vec4(r * 0.04, 0.0, r * 0.03, 0.0)).xyz);
	float fres = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 3.0);
	ALBEDO = mix(deep.rgb, shallow.rgb, fres);
	ROUGHNESS = 0.06;
	SPECULAR = 0.8;
}

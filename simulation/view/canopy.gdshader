shader_type spatial;
render_mode cull_disabled, world_vertex_coords;

uniform sampler2D leaves : source_color, filter_linear_mipmap, repeat_enable;
uniform vec2 wind = vec2(0.5, 0.0);

varying vec3 leaf_position;
uniform float wetness = 0.0;

void vertex() {
	leaf_position = VERTEX;
	float crown = smoothstep(0.6, 4.0, VERTEX.y - MODEL_MATRIX[3].y);
	float gust = sin(dot(VERTEX.xz, vec2(0.48, 0.27)) + TIME * 1.7);
	float flutter = sin(VERTEX.y * 4.6 + TIME * 3.5 + VERTEX.x);
	VERTEX.xz += wind * crown * (0.085 * gust + 0.021 * flutter);
}

float canopy_noise(vec2 p) {
	vec2 cell = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	vec4 n = fract(sin(dot(cell, vec2(127.1, 311.7)) + vec4(0.0, 127.1, 311.7, 438.8)) * 4375.5453);
	return mix(mix(n.x, n.y, f.x), mix(n.z, n.w, f.x), f.y);
}

void fragment() {
	vec4 leaf = texture(leaves, UV);
	float shade = sin(dot(leaf_position.xz, vec2(1.31, 0.77)) + sin(leaf_position.y * 1.75));
	ALBEDO = leaf.rgb * COLOR.rgb * mix(vec3(0.78,0.89,0.73), vec3(1.05,1.02,0.87), shade * 0.5 + 0.5);
	ALBEDO *= 1.0 - 0.13 * wetness;
	vec2 plane = leaf_position.xz + leaf_position.y * vec2(0.39, 0.81);
	float close_detail = 1.0 - smoothstep(0.025, 0.11, length(fwidth(plane)));
	float cluster = canopy_noise(plane * 2.1);
	float spray = canopy_noise(plane * vec2(11.0, 18.0));
	float density = 0.60 * cluster + 0.40 * spray;
	ALBEDO *= mix(0.88, 1.12, cluster) * mix(1.0, mix(0.72, 1.18, spray), close_detail);
	ALPHA = leaf.a * mix(1.0, smoothstep(0.21, 0.34, density), close_detail);
	ALPHA_SCISSOR_THRESHOLD = 0.2;
	ROUGHNESS = mix(0.81, 0.30, wetness);
	SPECULAR = mix(0.26, 0.59, wetness);
	BACKLIGHT = leaf.rgb * 0.24;
}

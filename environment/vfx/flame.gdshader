shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled;
#include "particle_card.gdshaderinc"
#include "plume_noise.gdshaderinc"

void vertex() {
	age = clamp(INSTANCE_CUSTOM.y, 0.0, 1.0);
	seed = fract(float(INSTANCE_ID) * 0.618034);
	face_camera(VERTEX, MODEL_MATRIX, VIEW_MATRIX, MODELVIEW_MATRIX);
	VERTEX.xy *= mix(1.05, 0.62, age);
}

void fragment() {
	float h = 1.0 - UV.y;
	vec2 p = vec2(UV.x * 3.7 + seed * 19.0, h * 3.2 - TIME * 2.6);
	float eddy = turbulence(p) * 0.68 + turbulence(p * 2.3) * 0.32;
	float axis = (UV.x - 0.5) * 2.0 + (eddy - 0.5) * h * 0.85;
	float body = 1.0 - abs(axis) / max(0.08, 0.93 - 0.75 * h) - h * 0.94 + (eddy - 0.5) * 0.95;
	float fold = turbulence(p * vec2(2.7, 1.1) + vec2(eddy * 2.4, 0.0));
	float flame_sheet = smoothstep(0.16, 0.65, fold + (1.0 - h) * 0.30);
	float heat = clamp(body * 1.15 + fold * 0.45 - age * 0.22, 0.0, 1.0);
	ALBEDO = mix(mix(vec3(0.66,0.028,0.002), vec3(1.0,0.23,0.012), heat),
		vec3(1.0,0.64,0.11), smoothstep(0.68,1.0,heat));
	if (!OUTPUT_IS_SRGB) {
		ALBEDO *= mix(1.05, 2.28, heat * heat);
	}
	ALPHA = flame_sheet * smoothstep(0.0,0.32,body) * smoothstep(0.01,0.25,h + 0.16 * (fold - 0.5)) * smoothstep(0.0,0.05,h)
		* smoothstep(0.0,0.09,age) * (1.0 - smoothstep(0.62,1.0,age));
}

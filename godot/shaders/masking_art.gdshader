// Silk-screened wave bands and a backlit lane medallion. Applied to the lane's
// real masking panel so the access gap stays completely open.
shader_type spatial;
render_mode world_vertex_coords;

#include "res://shaders/lane_centers.gdshaderinc"
uniform float lane_pitch = 2.0;
uniform vec2 panel_center = vec2(0.12, 1.48);
varying vec3 pos;
varying float front;

void vertex() {
	pos = VERTEX;
	front = NORMAL.z;
}

void fragment() {
	vec2 p = pos.xy - panel_center;
	p.x = lane_offset(p.x);
	float radius = length(p);
	float edge = max(fwidth(radius), 0.001);
	float wave = p.y + 0.49 * cos(3.14159 * p.x / lane_pitch) - 0.24;
	float band = abs(wave);
	vec3 ink = vec3(0.009, 0.043, 0.074);
	vec3 light = vec3(0.0);
	if (front > 0.9) {
		ink += vec3(0.013, 0.05, 0.082) * (p.y + 0.9);
		ink = mix(ink, vec3(0.02, 0.32, 0.36), 1.0 - smoothstep(0.42, 0.42 + edge, band));
		ink = mix(ink, vec3(0.012, 0.074, 0.099), 1.0 - smoothstep(0.28, 0.28 + edge, band));
		ink = mix(ink, vec3(0.93, 0.27, 0.058), 1.0 - smoothstep(0.21, 0.21 + edge, band));
		ink = mix(ink, vec3(1.0, 0.61, 0.19), 1.0 - smoothstep(0.09, 0.09 + edge, band));
		ink = mix(ink, vec3(0.006, 0.02, 0.046), 1.0 - smoothstep(0.53, 0.53 + edge, radius));
		light = ink * 0.68;
		light += vec3(2.6, 1.38, 0.43) * (1.0 - smoothstep(0.016, 0.016 + edge, abs(radius - 0.462)));
		light += vec3(0.06, 0.51, 0.54) * exp(-abs(p.y + 0.92) * 12.0);
	}
	ALBEDO = ink;
	EMISSION = light;
	ROUGHNESS = 0.51;
}

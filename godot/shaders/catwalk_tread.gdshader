shader_type spatial;

// Powder-coated chequer plate. World coordinates keep the tread aligned across joints.
uniform vec4 bounds;
uniform float width_m;
uniform float exit_z;
#include "res://shaders/lane_centers.gdshaderinc"
uniform float arrow_offset;
uniform bool is_passage = false;
varying vec2 local_xz;
varying vec3 world_position;
varying vec3 world_normal;

void vertex() {
	local_xz = VERTEX.xz;
	world_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = MODEL_NORMAL_MATRIX * NORMAL;
}

void fragment() {
	vec3 paint = vec3(0.55, 0.060, 0.050);
	float gloss = 0.5;
	if (world_normal.y > 0.9) {
		vec2 grid = world_position.xz * 37.0;
		float aa = max(fwidth(grid.x), fwidth(grid.y));
		vec2 d = fract(grid) - 0.5;
		float flip = mod(floor(grid.x) + floor(grid.y), 2.0) * 2.0 - 1.0;
		vec2 p = vec2(d.x + flip * d.y, d.x - flip * d.y) * 0.7071;
		float dist = length(p * vec2(2.1, 8.8));
		float high = 1.0 - smoothstep(0.85-aa, 1.0+aa, dist);
		high *= 1.0 - smoothstep(0.22, 0.9, aa);
		paint *= 0.92 + high * (0.3 - p.y * 4.4);
		gloss = 0.52 - high * 0.17;
		// Rolled rims follow the whole perimeter, including the short ends.
		vec2 edge = min(world_position.xz - bounds.xy, bounds.zw - world_position.xz);
		float rim = min(edge.x, edge.y);
		float lip = min(rim, width_m - rim);
		float soft = clamp(aa / 37.0, 0.0005, 0.02);
		float fold = 1.0 - smoothstep(0.003, 0.003 + soft, abs(lip - 0.018));
		paint *= 1.0 - fold * 0.57;
		paint += vec3(0.21, 0.12, 0.1) * (1.0 - smoothstep(0.002, 0.002 + soft, lip));
		// Center all three exit chevrons between the two rolled edges.
		if (!is_passage) {
			vec2 delta = world_position.zx - vec2(exit_z, bounds.x);
			float pitch = width_m * 0.27;
			float arrow = abs(mod(delta.x + pitch * 0.5, pitch) - pitch * 0.5);
			float line = abs(delta.y - 0.052 - 0.82 * arrow);
			if (abs(delta.x) < pitch * 1.45 && arrow < pitch * 0.40) {
				paint = mix(paint, vec3(0.88, 0.78, 0.62), 1.0 - smoothstep(0.009, 0.009 + soft, line));
			}
		}
		// One painted drop marker per lane. Exclude the partial repeat that
		// would otherwise appear on the overhang beyond the last machine.
		float x = is_passage ? local_xz.x : lane_offset(world_position.x - arrow_offset);
		float center_x = world_position.x - x;
		bool marked = is_passage ? edge.y < 0.29 : (center_x > bounds.x && center_x < bounds.z);
		if (marked) {
			float depth = is_passage ? edge.y : bounds.w - world_position.z;
			float size = is_passage ? 1.0 : width_m / 0.42;
			float tip = depth - 0.095 * size - abs(x) * 0.73;
			float stroke = min(abs(tip), abs(tip - 0.078 * size));
			if (abs(x) < 0.11 * size) {
				paint = mix(paint, vec3(0.96, 0.85, 0.62), 1.0 - smoothstep(0.013, 0.013 + soft, stroke));
			}
			if (depth > 0.028 && depth < 0.064 && abs(x) < 0.33 * size) {
				float stripe = smoothstep(0.025 - soft, 0.025 + soft, abs(mod(x + depth, 0.10) - 0.05));
				paint = mix(vec3(0.045, 0.036, 0.024), vec3(0.99, 0.58, 0.075), stripe);
			}
		}
	}
	ALBEDO = paint;
	ROUGHNESS = gloss;
	METALLIC = 0.4;
}

// Clear-coated hardwood. Metres in the common lane frame keep the decking continuous
// across meshes. The markings and the foul line are separate surfaces on the model.
shader_type spatial;
render_mode world_vertex_coords;

uniform float lights_y = 4.304;
uniform float mask_z = -16.28;
#include "res://shaders/lane_centers.gdshaderinc"
varying vec3 pos;

void vertex() {
	pos = VERTEX;
}

float hash(vec2 p) {
	vec3 v = fract(p.xyx * vec3(0.1031, 0.1030, 0.0973));
	v += dot(v, v.yzx + 33.33);
	return fract((v.x + v.y) * v.z);
}

float grain(vec2 p) {
	vec2 a = floor(p);
	vec2 t = smoothstep(vec2(0.0), vec2(1.0), fract(p));
	return mix(mix(hash(a), hash(a + vec2(1.0, 0.0)), t.x),
			   mix(hash(a + vec2(0.0, 1.0)), hash(a + vec2(1.0)), t.x), t.y);
}

void fragment() {
	// 39 boards between gutters. Stagger the end joints to avoid a regular grid.
	float board_width = 1.0541 / 39.0;
	float local_x = lane_offset(pos.x);
	// Keep the headpin on the middle board while varying grain across lanes.
	float first_board = round((pos.x - local_x) / board_width);
	float x = first_board + local_x / board_width + 0.5;
	float row = floor(x);
	float z = pos.z * 0.52 + hash(vec2(row, 7.0));
	float board = hash(vec2(row, floor(z)));
	vec2 uv = vec2(x, z);
	vec2 aa = max(fwidth(uv), vec2(0.001));
	vec2 seam = abs(fract(uv - 0.5) - 0.5);
	vec2 gaps = 1.0 - smoothstep(vec2(0.0), aa * 0.7 + vec2(0.022, 0.0006), seam);
	float joint = max(gaps.x / (1.0 + aa.x * 5.0), gaps.y / (1.0 + aa.y * 150.0));
	float wobble = grain(vec2(x * 0.75, pos.z * 1.8));
	float fiber = grain(vec2(x * 9.0 + wobble * 3.7, pos.z * 4.0));
	float near_detail = 1.0 - smoothstep(0.09, 0.7, aa.x);
	float shade = 0.5 + (board - 0.5) * (0.35 + near_detail * 0.33);
	shade += (wobble - 0.5) * 0.28 + (fiber - 0.5) * 0.4 * near_detail;
	vec3 wood = mix(vec3(0.45, 0.216, 0.074), vec3(0.83, 0.54, 0.24), shade);
	ALBEDO = wood * (1.0 - joint * 0.33);
	ROUGHNESS = (pos.z > 0.01 ? 0.27 : 0.15) + 0.05 * wobble;
	SPECULAR = 0.48;
	CLEARCOAT = 0.45;
	CLEARCOAT_ROUGHNESS = 0.14;

	// Soft specular images of the overhead strips. Intersect the reflected eye
	// ray with the ceiling and masking wall, including lights outside the view.
	vec3 ray = normalize(pos - CAMERA_POSITION_WORLD);
	vec3 bounce = reflect(ray, vec3(0.0, 1.0, 0.0));
	float ceiling_t = (lights_y - pos.y) / max(bounce.y, 0.001);
	vec2 hit = pos.xz + bounce.xz * ceiling_t;
	float across = abs(lane_offset(hit.x));
	float along = abs(mod(hit.y - 2.7 + 2.15, 4.3) - 2.15);
	float spread = 0.08 + ceiling_t * 0.018;
	float sheen = exp(-across * across / (spread * spread)) / (1.0 + 5.0 * spread);
	sheen *= 1.0 - smoothstep(1.35, 2.10, along);
	sheen *= smoothstep(-16.3, -15.8, hit.y) * (1.0 - smoothstep(4.2, 4.6, hit.y));
	sheen *= smoothstep(-0.65, -0.25, hit.x) * (1.0 - smoothstep(6.25, 6.65, hit.x));
	float wall_t = (pos.z - mask_z) / max(-bounce.z, 0.001);
	vec2 wall = pos.xy + bounce.xy * wall_t;
	float wash = exp(-abs(wall.y - 0.59) * 6.0) * smoothstep(-0.75, -0.4, wall.x);
	wash *= (1.0 - smoothstep(6.75, 7.0, wall.x)) * smoothstep(0.0, 0.2, wall_t);
	float fresnel = pow(1.0 - clamp(bounce.y, 0.0, 1.0), 3.0);
	EMISSION = (vec3(1.0, 0.85, 0.58) * sheen + vec3(0.11, 0.40, 0.50) * wash)
		* (0.28 + 1.35 * fresnel) * (0.75 + 0.4 * wobble) * step(-0.015, pos.y);
}

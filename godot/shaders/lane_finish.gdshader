// Clear-coated hardwood. Metres in the common lane frame keep the decking continuous
// across meshes. The markings and the foul line are separate surfaces on the model.
shader_type spatial;
render_mode world_vertex_coords;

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

// Fraction of a pixel covered by a narrow joint, even at grazing angles.
float seam(float distance_to_edge, float half_width, float footprint) {
	return clamp(0.5 + (half_width - abs(distance_to_edge)) / footprint,
		0.0, min(1.0, 2.0 * half_width / footprint));
}

// Shade and end-joint coverage along one board. Use the footprint before
// staggering the ends so crossing a board never changes the filter width.
vec2 plank(float row, float z, float footprint) {
	z += hash(vec2(row, 7.0));
	float end = floor(z + 0.5);
	float d = z - end;
	float blend = smoothstep(-0.5 * footprint, 0.5 * footprint, d);
	float tone = mix(hash(vec2(row, end - 1.0)), hash(vec2(row, end)), blend);
	return vec2(tone, seam(d, 0.0006, footprint));
}

void fragment() {
	// 39 boards between gutters. Stagger the end joints to avoid a regular grid.
	float board_width = 1.0541 / 39.0;
	float local_x = lane_offset(pos.x);
	// Keep the headpin on the middle board while varying grain across lanes.
	float first_board = round((pos.x - local_x) / board_width);
	float x = first_board + local_x / board_width + 0.5;
	float z = pos.z * 0.52;
	vec2 metres = fwidth(pos.xz);
	vec2 aa = max(metres * vec2(1.0 / board_width, 0.52), vec2(0.0001));
	float edge = floor(x + 0.5);
	float blend = smoothstep(-0.5 * aa.x, 0.5 * aa.x, x - edge);
	vec2 board = mix(plank(edge - 1.0, z, aa.y), plank(edge, z, aa.y), blend);
	float detail = 1.0 - smoothstep(0.42, 1.0, max(aa.x, aa.y));
	float joint = mix(0.044, max(seam(x - edge, 0.022, aa.x), board.y), detail);

	// Retain broad variations in the wood after the fine fibres disappear.
	float wobble = mix(0.5, grain(vec2(x * 0.25, pos.z * 1.1)),
		1.0 - smoothstep(0.5, 1.25, max(aa.x * 0.25, metres.y * 1.1)));
	float fiber = mix(0.5, grain(vec2(x * 4.5 + wobble * 3.7, pos.z * 4.0)),
		1.0 - smoothstep(0.5, 1.25, max(aa.x * 4.5, metres.y * 4.0)));
	float near_detail = 1.0 - smoothstep(0.09, 0.7, aa.x);
	float shade = 0.5 + (board.x - 0.5) * (0.35 + near_detail * 0.33) * detail;
	shade += (wobble - 0.5) * 0.28 + (fiber - 0.5) * 0.4 * near_detail;
	vec3 wood = mix(vec3(0.45, 0.216, 0.074), vec3(0.83, 0.54, 0.24), shade);
	float shade_deck = deck_shadow(pos);
	// Balls polish the lane and scuff the approach. A fine drag along the boards breaks up the shine.
	float drag = near_detail * (grain(vec2(x * 9.0, pos.z * 0.7)) - 0.5);
	// What the lacquer mirrors never reaches the wood, so the wood fades at a flat angle and the
	// lights, the pins and the lane fronts take its place, as on a freshly oiled lane.
	float mirrored = 0.92 * pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 4.0);
	ALBEDO = wood * 0.86 * (1.0 - joint * 0.33) * (1.0 - mirrored) * mix(vec3(1.0), vec3(0.17, 0.17, 0.18), shade_deck);
	ROUGHNESS = (pos.z > 0.01 ? 0.20 : 0.075) + 0.03 * wobble + 0.03 * drag + 0.12 * joint;
	SPECULAR = mix(0.5, 0.12, shade_deck);
}

// Signed distance to the nearest actual centre in a repeating lane pair.
uniform float pair_pitch = 4.0;
uniform float partner_spacing = 2.0;
uniform vec4 pin_lights = vec4(1.0);

// The three boundaries are halfway between the four lane centres.
float pin_light_at(float x) {
	float edge = partner_spacing * 0.5;
	int lane = int(step(edge, x) + step(edge + pair_pitch * 0.5, x) + step(edge + pair_pitch, x));
	return pin_lights[lane];
}

float lane_offset(float x) {
	float odd = mod(x + 0.5 * pair_pitch, pair_pitch) - 0.5 * pair_pitch;
	float even = mod(x - partner_spacing + 0.5 * pair_pitch, pair_pitch) - 0.5 * pair_pitch;
	return abs(odd) < abs(even) ? odd : even;
}

// Only the recessed deck loses the lamp's fill. Fade back into the open
// lane, the pit and the mechanism above the rack in world metres.
float deck_shadow(vec3 pos) {
	float dark = 1.0 - pin_light_at(pos.x);
	dark *= 1.0 - smoothstep(0.54, 0.78, abs(lane_offset(pos.x)));
	dark *= smoothstep(-19.65, -19.17, pos.z) * (1.0 - smoothstep(-18.15, -16.35, pos.z));
	return dark * (1.0 - smoothstep(0.4, 0.65, pos.y));
}

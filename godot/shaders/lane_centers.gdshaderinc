// Signed distance to the nearest actual centre in a repeating lane pair.
uniform float pair_pitch = 4.0;
uniform float partner_spacing = 2.0;

float lane_offset(float x) {
	float odd = mod(x + 0.5 * pair_pitch, pair_pitch) - 0.5 * pair_pitch;
	float even = mod(x - partner_spacing + 0.5 * pair_pitch, pair_pitch) - 0.5 * pair_pitch;
	return abs(odd) < abs(even) ? odd : even;
}

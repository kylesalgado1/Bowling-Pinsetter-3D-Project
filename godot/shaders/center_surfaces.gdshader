// Galvanised walkway grating behind the machines, drawn on the imported slab in metres.
shader_type spatial;
render_mode world_vertex_coords;

varying vec3 pos;

void vertex() {
	pos = VERTEX;
}

float bar(float x, float period, float width) {
	// Filter the unwrapped coordinate to avoid aliasing at the period boundary.
	float aa = max(fwidth(x), 0.00001);
	float d = abs(mod(x + period * 0.5, period) - period * 0.5);
	float shape = 1.0 - smoothstep(width - 0.5 * aa, width + 0.5 * aa, d);
	return mix(shape, 2.0 * width / period, smoothstep(0.12, 0.64, aa / period));
}

void fragment() {
	float bearing = bar(pos.x, 0.035, 0.004);
	float cross_bar = bar(pos.z, 0.11, 0.006);
	float steel = max(bearing, cross_bar);
	ALBEDO = mix(vec3(0.012, 0.011, 0.010), mix(vec3(0.36, 0.37, 0.36), vec3(0.30, 0.31, 0.30), cross_bar), steel);
	ROUGHNESS = mix(0.95, 0.44, steel);
	METALLIC = 0.8 * steel;
}

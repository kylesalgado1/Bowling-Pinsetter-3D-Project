// Architectural surfaces in metres. World mapping keeps courses, paint and slab
// joints continuous where imported and procedural meshes meet.
shader_type spatial;
render_mode world_vertex_coords;

uniform int finish : hint_enum("Wall", "Floor", "Carpet", "Guard", "Header", "Grate") = 0;
uniform float curtain_z = -16.30;
varying vec3 pos;
varying vec3 face;

void vertex() {
	pos = VERTEX;
	face = NORMAL;
}

float fleck(vec2 p) {
	vec3 v = fract(p.xyx * vec3(0.1031, 0.1030, 0.0973));
	v += dot(v, v.yzx + 33.33);
	return fract((v.x + v.y) * v.z);
}

float line(float d, float width) {
	float aa = max(fwidth(d), 0.00001);
	return (1.0 - smoothstep(width, width + aa, abs(d))) * min(1.0, 2.0 * width / aa);
}

float joint(float x, float period, float width) {
	// Filter the unwrapped coordinate to avoid aliasing at the period boundary.
	float aa = max(fwidth(x), 0.00001);
	float d = abs(mod(x + period * 0.5, period) - period * 0.5);
	float stripe = 1.0 - smoothstep(width - 0.5 * aa, width + 0.5 * aa, d);
	return mix(stripe, 2.0 * width / period, smoothstep(0.12, 0.64, aa / period));
}

void fragment() {
	float u = abs(face.x) > 0.5 ? pos.z : pos.x;
	float y = pos.y + 0.4318;
	vec2 uv = abs(face.y) > 0.5 ? pos.xz : vec2(u, y);
	float grain = fleck(floor(uv * 370.0)) - 0.5;
	float near_detail = 1.0 - smoothstep(0.003, 0.019, length(fwidth(uv)));
	vec3 color = vec3(0.04, 0.058, 0.079);
	ROUGHNESS = 0.75;
	if (finish == 0 && pos.z < curtain_z) {
		// Machine room. Staggered painted masonry with a dark kick plate.
		float course = floor(y * 5.0);
		float brick = u + mod(course, 2.0) * 0.2;
		float mortar = max(joint(y, 0.2, 0.004), joint(brick, 0.4, 0.004));
		color = y < 1.45 ? vec3(0.044, 0.118, 0.148) : vec3(0.50, 0.53, 0.54);
		if (y < 0.14) { color = vec3(0.032, 0.04, 0.055); }
		color = mix(color, vec3(0.85, 0.42, 0.04), line(y - 1.52, 0.034));
		color *= 0.95 + 0.1 * fleck(vec2(floor(brick * 2.5), course)) - mortar * 0.36;
	} else if (finish == 0 || finish == 4) {
		// Stained vertical slats with a recessed teal band in the lounge.
		float slat = floor(u / 0.085);
		float tone = mix(fleck(vec2(slat, 1.0)), 0.5, smoothstep(0.02, 0.09, fwidth(u)));
		float pores = fleck(floor(uv * vec2(390.0, 5.0)));
		color = mix(vec3(0.11, 0.039, 0.017), vec3(0.32, 0.14, 0.052), tone * 0.78 + pores * 0.22);
		if (finish == 4) {
			color = mix(vec3(0.008, 0.021, 0.036), vec3(0.026, 0.07, 0.085), tone);
		} else if (pos.y < 1.30 || pos.y > 3.34) {
			color = vec3(0.009, 0.042, 0.059);
		}
		color *= 1.0 - 0.83 * joint(u, 0.085, 0.008);
		ROUGHNESS = 0.69;
		SPECULAR = 0.15;
	} else if (finish == 1) {
		// Sealed concrete. Yellow lines mark the workbench space and access aisle.
		float seam = max(joint(pos.x, 2.0, 0.004), joint(pos.z, 2.0, 0.004));
		color = vec3(0.175, 0.196, 0.214) * (1.0 - 0.65 * seam);
		float stripe = pos.z < -20.4 ? max(line(pos.z + 22.95, 0.034), line(pos.z + 25.25, 0.034)) : line(pos.x + 1.12, 0.024);
		color = mix(color, vec3(0.92, 0.51, 0.07), stripe * 0.86);
		ROUGHNESS = 0.57;
	} else if (finish == 2) {
		float diamond = abs(fract(uv.x * 2.0) - 0.5) + abs(fract(uv.y * 2.0) - 0.5);
		color = mix(vec3(0.016, 0.035, 0.064), vec3(0.018, 0.083, 0.10), step(0.5, diamond));
		color += vec3(0.14, 0.079, 0.032) * line(diamond - 0.49, 0.014);
		ROUGHNESS = 0.96;
	} else if (finish == 3) {
		color = vec3(0.011, 0.046, 0.059);
		color *= 1.0 - 0.64 * joint(u, 1.45, 0.008);
		if (pos.y > 0.91 || pos.y < 0.11) { color = vec3(0.038, 0.048, 0.062); }
		color += vec3(0.19, 0.095, 0.04) * line(pos.y - 0.86, 0.008);
		ROUGHNESS = 0.32;
		METALLIC = 0.32;
	} else {
		float rib = max(joint(pos.x, 0.035, 0.004), joint(pos.z, 0.11, 0.006));
		color = mix(vec3(0.02, 0.03, 0.04), vec3(0.32, 0.37, 0.42), rib);
		ROUGHNESS = 0.38;
		METALLIC = 0.5;
	}
	ALBEDO = color * (1.0 + grain * 0.29 * near_detail);
}

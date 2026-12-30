// A poured cover: two pigments that ran into each other in the mould, under a
// polished or a sanded surface. The pattern is solid, so the drilled holes cut
// through it. The oil comes from the C++ ball, exactly where it met the lane.
shader_type spatial;

uniform vec4 base : source_color = vec4(0.3, 0.05, 0.4, 1.0);
uniform vec4 vein : source_color = vec4(0.8, 0.5, 0.3, 1.0);
uniform vec4 pin_color : source_color = vec4(0.9, 0.85, 0.7, 1.0);
uniform float radius = 0.1085215;
uniform float polish : hint_range(0.0, 1.0) = 0.9; // 1 polished, 0 sanded
uniform float pearl : hint_range(0.0, 1.0) = 0.3;
uniform float veins : hint_range(0.0, 1.0) = 0.6;
uniform vec3 pour = vec3(0.0); // where in the batch this ball was poured
uniform sampler2D oil : filter_linear, repeat_enable, hint_default_black;
varying vec3 at;
varying vec3 mesh_normal;

void vertex() {
	at = VERTEX;
	mesh_normal = NORMAL;
}

float cell(vec3 p) {
	p = fract(p * vec3(0.1031, 0.1030, 0.0973));
	p += dot(p, p.yxz + 33.33);
	return fract((p.x + p.y) * p.z);
}

float noise(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(cell(i), cell(i + vec3(1, 0, 0)), f.x), mix(cell(i + vec3(0, 1, 0)), cell(i + vec3(1, 1, 0)), f.x), f.y),
		mix(mix(cell(i + vec3(0, 0, 1)), cell(i + vec3(1, 0, 1)), f.x), mix(cell(i + vec3(0, 1, 1)), cell(i + vec3(1, 1, 1)), f.x), f.y), f.z);
}

float cloud(vec3 p) {
	return noise(p) * 0.55 + noise(p * 2.07 + 7.1) * 0.30 + noise(p * 4.3 + 3.7) * 0.15;
}

void fragment() {
	vec3 p = at / radius;
	float r = length(p);
	vec3 n = p / max(r, 0.001);
	// The bevels and the walls of the holes stand across the sphere. The distance from
	// the centre cannot tell them apart, because the coarse meshes for far views dip.
	bool outside = dot(normalize(mesh_normal), n) > 0.93;
	if (outside) {
		// The true sphere, whatever the facets of the mesh.
		NORMAL = normalize((VIEW_MATRIX * MODEL_MATRIX * vec4(n, 0.0)).xyz);
	}
	vec3 q = p * 1.35 + pour;
	vec3 run = vec3(cloud(q + 1.7), cloud(q * 1.1 + 9.2), cloud(q * 0.9 + 4.4)) - 0.5;
	float flow = cloud(q * 1.2 + run * 3.4);
	float streak = smoothstep(0.44, 0.50, flow) * (1.0 - smoothstep(0.52, 0.62, flow));
	float deep = smoothstep(0.30, 0.62, cloud(q * 0.8 - run * 2.2 + 21.0));
	vec3 color = base.rgb * mix(0.45, 1.15, deep);
	color = mix(color, vein.rgb, streak * veins);
	float facing = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	color = mix(color, vein.rgb, pearl * 0.35 * pow(1.0 - facing, 2.0) * (0.4 + 0.6 * flow));

	// The pin of the weight block shows as a dot between the holes.
	float dot_edge = fwidth(n.x) + fwidth(n.z);
	float pin = n.y > 0.0 ? 1.0 - smoothstep(0.0585 - dot_edge, 0.0585 + dot_edge, length(n.xz)) : 0.0;
	color = mix(color, pin_color.rgb, pin);

	float rough = mix(0.36, 0.10, polish);
	if (outside) {
		vec2 uv = vec2(atan(n.z, n.y) / TAU + 0.5, asin(clamp(n.x, -1.0, 1.0)) / PI + 0.5);
		float film = textureLod(oil, uv, 0.0).r;
		film = smoothstep(0.12, 0.50, film);
		// A film dulls a polished cover and wets a sanded one.
		rough = mix(rough, 0.22, film);
		color = mix(color, color * 0.30 + vec3(0.040, 0.037, 0.030), film);
	} else {
		rough = 0.4;
	}
	ALBEDO = color;
	ROUGHNESS = rough;
	SPECULAR = 0.5;
	CLEARCOAT = outside ? 0.6 * polish : 0.0;
	CLEARCOAT_ROUGHNESS = 0.05;
}

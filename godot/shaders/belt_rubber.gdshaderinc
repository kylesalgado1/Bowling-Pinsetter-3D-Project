// Shared surface grain in metre-based coordinates. Mipmaps and derivative
// filtering keep the fine texture from crawling in the long lane views.
uniform sampler2D grain_map : filter_linear_mipmap_anisotropic, repeat_enable;
uniform float advance_m;

float grain(vec2 p) {
	return texture(grain_map, p).r - 0.5;
}

float rib(float cycles) {
	float coverage = 1.0 - smoothstep(0.17, 0.51, fwidth(cycles));
	return coverage * sin(TAU * cycles);
}

vec3 relief(vec3 position, vec3 normal, float height) {
	vec3 dx = dFdx(position);
	vec3 dy = dFdy(position);
	vec3 x = cross(dy, normal);
	vec3 y = cross(normal, dx);
	float determinant = dot(dx, x);
	vec3 gradient = dFdx(height) * x + dFdy(height) * y;
	return normalize(normal - sign(determinant) * gradient / max(abs(determinant), 1e-12));
}

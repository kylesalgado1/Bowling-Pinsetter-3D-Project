// The ruby glass of a ball light. Dark it is almost black. Lit it is a clear red with the bulb showing
// in the middle, so a lamp that is off and one that is on can be told apart from the far end of the hall.
shader_type spatial;

instance uniform float lit : hint_range(0.0, 1.0) = 0.0;
uniform vec3 glass : source_color = vec3(0.24, 0.02, 0.015);
// The hall's tone curve bleaches a bright red to pink, so only the bulb itself burns brighter than white.
uniform vec3 light = vec3(1.0, 0.0, 0.01);
uniform float bulb = 2.6;
uniform float rim = 0.5;
uniform float radius = 0.17;
varying float from_middle;

void vertex() {
	from_middle = length(VERTEX.xy) / radius;
}

void fragment() {
	ALBEDO = glass * (1.0 - 0.7 * lit);
	ROUGHNESS = 0.10;
	SPECULAR = 0.55;
	EMISSION = light * lit * mix(bulb, rim, smoothstep(0.0, 0.62, from_middle));
}

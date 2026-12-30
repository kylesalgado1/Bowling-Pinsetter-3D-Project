shader_type spatial;
#include "res://shaders/belt_rubber.gdshaderinc"

// A continuous extruded polyurethane cord. UV.x is one revolution of
// the cross section, UV.y is distance along the neutral axis in metres.
uniform float cross_m;

void fragment() {
	if (UV2.x < 0.0) {
		// Cross roller. Direction around its Z axle is positive X at
		// the crown. A stalled roller holds the same tooling marks.
		float a = atan(UV.x, UV.y + 0.00001) + cross_m / UV2.x;
		float face = length(UV);
		float grit = grain(vec2(a / TAU, UV2.y * 3.0));
		float grooves = rib(12.0 * a / TAU) * face;
		float edge = smoothstep(0.021, 0.032, abs(UV2.y));
		float value = (1.0 + 0.12 * grooves + 0.27 * grit - 0.32 * edge) * (0.50 + 0.50 * face);
		ALBEDO = vec3(0.052, 0.068, 0.069) * value;
		ROUGHNESS = 0.53 + 0.19 * grit;
		SPECULAR = 0.34;
		NORMAL = relief(VERTEX, NORMAL, 0.00006 * grooves + 0.00008 * grit);
	} else {
		float phase = (UV.y - advance_m) / UV2.x + UV2.y;
		float angle = UV.x - 0.5;
		float crown = smoothstep(0.72, 0.98, cos(angle * TAU));
		vec2 uv = vec2(angle, phase);
		// Fine longitudinal tooling lines, a lightly polished contact strip
		// and one flush butt weld, without regular witness stripes.
		float skin = grain(uv * vec2(1.0, round(UV2.x * 5.0)));
		float streak = grain(vec2(0.16 * cos(TAU * angle), phase) + UV2.y);
		float tooling = rib(38.0 * angle) * 0.4 + rib(53.0 * angle) * 0.6;
		float polish = grain(vec2(angle, phase * 2.0) + 0.314);
		float gap = abs(fract(phase + 0.5) - 0.5) * UV2.x;
		float aa = max(0.00016, fwidth(UV.y) * 0.5);
		float weld = 1.0 - smoothstep(0.00055 - aa, 0.0011 + aa, gap);
		float welt = 1.0 - smoothstep(0.001, 0.0033 + aa, gap);
		float variation = 0.18 * skin + 0.17 * streak + 0.035 * tooling + 0.10 * polish;
		float light = 0.9 + 0.10 * crown + variation - 0.26 * weld + 0.11 * welt;
		ALBEDO = mix(vec3(0.012, 0.246, 0.063), vec3(0.029, 0.324, 0.097), crown) * light;
		ROUGHNESS = clamp(0.425 - 0.105 * crown + 0.15 * skin - 0.08 * welt, 0.24, 0.55);
		SPECULAR = 0.43;
		NORMAL = relief(VERTEX, NORMAL, 0.000043 * skin + 0.000006 * tooling + 0.000063 * weld);
	}
}

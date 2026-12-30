shader_type spatial;
#include "res://shaders/belt_rubber.gdshaderinc"

// The grey top cover, fabric plies, cut edges and return share a single
// surface. The bias joint, grain and emboss share one shaft displacement.
uniform float rear_z;
uniform float length_m;
uniform float straight_half_m;
uniform vec2 skew;
varying vec3 local;
varying vec3 section_normal;

// Each live pin or ball occludes a portion of the sky seen by this
// point on the web. No screen-space history or moving shadow cards.
uniform vec4 loads[48];
uniform int load_count;

float coverage(vec3 p) {
	float ambient = 1.0;
	for (int i = 0; i < load_count; ++i) {
		vec4 item = loads[i * 2];
		vec3 v = item.xyz - p;
		float radius = item.w;
		if (radius < 0.001) {
			vec3 axis = loads[i * 2 + 1].xyz;
			float h = clamp(-dot(v, axis), 0.012, 0.343);
			v += axis * h;
			// Belly, neck and rounded head from Pin.PROFILE, metres.
			radius = 0.030 + 0.03053 * smoothstep(0.0, 0.1143, h)
					- 0.03771 * smoothstep(0.1143, 0.254, h)
					+ 0.00953 * smoothstep(0.254, 0.343, h);
		}
		float r2 = radius * radius;
		float d2 = max(dot(v, v), r2);
		float solid = (r2 / d2) * clamp(v.y * inversesqrt(d2), 0.0, 1.0);
		ambient *= 1.0 - 0.86 * solid * (1.0 - smoothstep(0.031, 0.100, d2));
	}
	return ambient;
}

void vertex() {
	local = VERTEX;
	section_normal = NORMAL;
}

void fragment() {
	float width = abs(UV.x);
	float phase = (UV.y - advance_m) / UV2.x;
	vec2 web = vec2(UV.x, phase);
	// The weave is partly buried in the cover. The two yarn directions
	// have different pitches. All patterns close on the roller seam.
	float grain_a = grain(web * vec2(4.7, 9.0));
	float grain_b = grain(web * vec2(1.35, 3.0) + 0.17);
	float haze = grain(web * vec2(0.14, 1.0));
	float buff = grain(web * vec2(5.1, 1.0));
	float pull = grain(vec2(UV.x * 1.36, 0.37));
	float wear = grain(vec2(UV.x * 0.057, 0.234));
	// Pressure burnishes some fibres into longer, smoother tracks. A
	// second set of broken highlights crosses the fibres at a bias.
	float direction = grain(vec2(UV.x * 4.2, 0.275 + 0.035 * haze));
	float wipe = grain(vec2(UV.x * 0.2 + 0.086 * sin(TAU * phase), phase * 4.0));
	float contact = smoothstep(-0.12, 0.24, wear + 0.26 * haze);
	float scuff = smoothstep(0.16, 0.43, wipe + 0.27 * buff + 0.19 * haze);
	float tracks = smoothstep(0.11, 0.39, direction + 0.55 * pull);
	float twill = rib(UV.x * 364.0 + phase * 93.0);
	float warp = rib(UV.x * 721.0 + phase * 178.0);
	float weft = rib(phase * round(UV2.x * 610.0) - UV.x * 161.0);
	float cloth = 0.48 * warp + 0.25 * weft + 0.27 * warp * weft;

	// The bias joint is heat pressed into the band. A dark line and a
	// slightly buffed shoulder pass through once per circuit.
	float line = abs(fract(phase + UV.x * 0.122 + 0.342) - 0.5) * UV2.x;
	float aa = max(0.0002, fwidth(UV.y) * 0.5);
	float splice = 1.0 - smoothstep(0.00062 - aa, 0.0016 + aa, line);
	float shoulder = 1.0 - smoothstep(0.0035, 0.007 + aa, line);

	// Grain follows the forward sheet even when the spreader rollers
	// are carrying a pin sideways across it.
	vec2 p = vec2(abs(local.x) - straight_half_m, local.z - rear_z);
	float grooves = p.x * skew.x / 0.0036 - phase * round(UV2.x * skew.y / 0.0036);
	float infeed = smoothstep(0.0, 0.012, min(p.x, min(p.y, length_m - p.y)));
	infeed *= smoothstep(0.78, 0.99, section_normal.y);
	float traction = rib(grooves + 0.08 * grain_b) * infeed;
	float edge = smoothstep(0.693, 0.699, width);
	float lip = smoothstep(0.7135, 0.7160, width);
	float rolled = 1.0 - smoothstep(0.0005, 0.0018 + aa, abs(width - 0.7045));
	float cut = smoothstep(0.25, 0.85, abs(section_normal.x));
	float grain_height = 0.000075 * grain_a + 0.000042 * cloth + 0.000012 * twill + 0.000047 * traction;
	float relief_m = grain_height - 0.00032 * splice + 0.00012 * shoulder + 0.00011 * rolled;
	// Reconstruct the normal where the moving upper grid has deflected.
	vec3 geometric = normalize(cross(dFdx(VERTEX), dFdy(VERTEX)));
	geometric *= sign(dot(geometric, NORMAL));
	float face = smoothstep(0.997, 1.0, section_normal.y);
	vec3 n = normalize(mix(NORMAL, geometric, face));
	NORMAL = relief(VERTEX, n, relief_m);
	float variation = 0.29 * grain_a + 0.13 * grain_b + 0.10 * haze
			+ 0.14 * buff + 0.18 * pull + 0.13 * wear + 0.075 * cloth + 0.034 * twill;
	float value = 0.91 + 0.14 * contact + 0.15 * scuff + 0.17 * tracks + variation;
	value *= 1.0 - 0.16 * edge - 0.18 * lip + 0.125 * rolled;
	value *= 1.0 - 0.42 * splice + 0.135 * shoulder + 0.053 * traction;
	// Light falls away inside the folded side frame and under the pit
	// curtain. These distances are stationary relative to the rollers.
	float rear = smoothstep(0.007, 0.235, local.z - rear_z);
	float rim = 1.0 - smoothstep(0.618, 0.726, width);
	float occlusion = (0.54 + 0.46 * rear) * (0.63 + 0.37 * rim);
	vec3 cover = mix(vec3(0.126, 0.133, 0.140), vec3(0.139, 0.144, 0.148), contact) * value;
	vec3 canvas = mix(vec3(0.047, 0.049, 0.051), vec3(0.225, 0.210, 0.176),
			0.5 + 0.5 * rib(UV2.y * 870.0));
	ALBEDO = mix(cover, canvas, cut);
	float shade = coverage(local);
	ALBEDO *= 0.47 + 0.53 * shade;
	AO = occlusion * shade;
	AO_LIGHT_AFFECT = 0.80;
	ROUGHNESS = clamp(0.60 + 0.11 * grain_a + 0.062 * cloth - 0.113 * contact
			- 0.11 * shoulder - 0.05 * scuff + 0.075 * edge, 0.38, 0.82);
	SPECULAR = 0.39;
}

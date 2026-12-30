// Worn paint, steel, rubber and masonry for meshes that have no UVs. Each fragment is projected
// along its two main axes. The machines' nodes carry no scale, so object space is in metres and the
// marks stay on a part while it moves. The building uses world space, so that neighbouring slabs
// match. Low quality keeps only the main axis (industrial_low.gdshader).
// The wear is art direction. It never shows the state of the machine.

uniform sampler2D albedo_map : source_color, filter_linear_mipmap_anisotropic, repeat_enable; // alpha: share of the tint
uniform sampler2D normal_map : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D orm_map : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D wear_map : hint_default_white, filter_linear_mipmap, repeat_enable; // chips, grease, dust, scratches

uniform vec3 tint : source_color = vec3(1.0);
uniform vec3 bare : source_color = vec3(0.47, 0.46, 0.44); // steel under a chip in the paint
uniform float tile_m = 0.5;
uniform float wear_tile_m = 1.6;
uniform float bump = 1.0;
uniform float gloss : hint_range(0.0, 2.0) = 1.0; // multiplies the map's roughness
uniform float sheen : hint_range(0.0, 1.0) = 0.5;
uniform float chips : hint_range(0.0, 1.0) = 0.0;
uniform float grease : hint_range(0.0, 1.0) = 0.0;
uniform float dust : hint_range(0.0, 1.0) = 0.0;
uniform float scratches : hint_range(0.0, 1.0) = 0.0;
uniform bool in_world = false;

#ifdef ROOM
// The building. One material covers a wall through both rooms, so the paint changes where the masking
// units part them: the hall in front, the machine room behind.
uniform int zone : hint_enum("Plain", "Wall", "Floor", "Carpet") = 0;
uniform float curtain_z = -16.30;
uniform float back_floor_y = -0.4318;
uniform vec3 tint_back : source_color = vec3(1.0);
uniform vec3 dado : source_color = vec3(1.0);
uniform vec3 dado_back : source_color = vec3(1.0);
uniform vec3 ink : source_color = vec3(1.0);
uniform vec3 hazard : source_color = vec3(1.0);
#endif

const vec3 GREASE = vec3(0.020, 0.014, 0.009);
const vec3 DUST = vec3(0.300, 0.275, 0.235);

varying vec3 v_at;
varying vec3 v_face;

void vertex() {
	if (in_world) {
		v_at = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
		v_face = MODEL_NORMAL_MATRIX * NORMAL;
	} else {
		// Four machines share these meshes. Shift each lane's pattern by its place in the hall.
		float lane = floor(MODEL_MATRIX[3].x * 0.5 + 0.5);
		v_at = VERTEX + vec3(0.37, 0.11, 0.23) * lane;
		v_face = NORMAL;
	}
}

vec2 plane(vec3 p, int axis) {
	return axis == 0 ? p.zy : (axis == 1 ? p.xz : p.xy);
}

// A tangent-space slope on that plane, turned back into the space of v_at.
vec3 slope(vec2 n, int axis) {
	return axis == 0 ? vec3(0.0, -n.y, n.x) : (axis == 1 ? vec3(n.x, 0.0, -n.y) : vec3(n.x, -n.y, 0.0));
}

void main_axes(vec3 n, out int first, out int second, out float share) {
	vec3 a = abs(n);
	first = a.x > a.y && a.x > a.z ? 0 : (a.y > a.z ? 1 : 2);
	int least = a.x <= a.y && a.x <= a.z ? 0 : (a.y <= a.z ? 1 : 2);
	second = first == least ? (first + 1) % 3 : 3 - first - least;
	// A tight blend: flat plates and round bars never mix the two.
	share = smoothstep(0.62, 0.98, a[second] / max(a[first], 0.0001)) * 0.5;
}

#ifdef ROOM
// Share of a pixel covered by a stripe, correct when the stripe is thinner than the pixel.
float stripe(float d, float half_width, float footprint) {
	footprint = max(footprint, 0.00001);
	return clamp(0.5 + (half_width - abs(d)) / footprint, 0.0, min(1.0, 2.0 * half_width / footprint));
}

float edge_at(float d, float footprint) {
	return smoothstep(-0.5, 0.5, d / max(footprint, 0.00001));
}

float rounded(float x, float period) {
	return abs(mod(x + 0.5 * period, period) - 0.5 * period);
}

// The wall is a rule. Its teeth stand on the dado, one to the foot, counted from the foul line (z = 0).
float rule(vec3 at, float step_m, float half_width, float rise, float base, vec3 grain) {
	float tooth = stripe(rounded(at.z, step_m), half_width, grain.z);
	return tooth * edge_at(at.y - base, grain.y) * edge_at(base + rise - at.y, grain.y);
}

vec3 wall_paint(vec3 at, vec3 face, vec3 grain, out float dirt) {
	bool back = at.z < curtain_z;
	float h = back ? at.y - back_floor_y : at.y;
	float top = back ? 1.50 : 1.06;
	vec3 paint = mix(back ? dado_back : dado, back ? tint_back : tint, edge_at(h - top, grain.y));
	if (back) {
		paint = mix(paint, ink, stripe(h - top - 0.045, 0.016, grain.y));
	} else if (abs(face.x) > 0.5 && at.z < 0.06) {
		float teeth = rule(at, 0.3048, 0.008, 0.075, top, grain);
		teeth = max(teeth, rule(at, 1.524, 0.012, 0.16, top, grain));
		teeth = max(teeth, rule(at, 3.048, 0.020, 0.27, top, grain));
		paint = mix(paint, dado, teeth);
	}
	paint = mix(ink, paint, edge_at(h - 0.13, grain.y));
	dirt = (1.0 - smoothstep(0.1, 0.75, h)) * (back ? 0.8 : 0.35);
	return paint;
}

// Yellow stays reserved for hazards: the edge of the walking aisle and the line before the benches.
float floor_line(vec3 at, vec3 grain) {
	if (at.z > -20.4) {
		return stripe(at.x + 1.12, 0.03, grain.x);
	}
	return max(stripe(at.z + 22.95, 0.035, grain.z), stripe(at.z + 25.25, 0.035, grain.z));
}

// A rack of ten to every cell, pointing the other way in every second cell. Woven, so it has steps.
float woven_rack(vec2 at, out float lead) {
	const float CELL = 0.42;
	vec2 cell = floor(at / CELL);
	vec2 p = (fract(at / CELL) - 0.5) * CELL;
	float turn = mod(cell.x + cell.y, 2.0) * 2.0 - 1.0;
	p.y = p.y * turn + 0.069;
	float row = clamp(floor(p.y / 0.046 + 0.5), 0.0, 3.0);
	float first = -0.5 * row;
	float place = clamp(floor(p.x / 0.053 - first + 0.5), 0.0, row);
	vec2 pin = vec2((first + place) * 0.053, row * 0.046);
	vec2 d = floor((p - pin) / 0.004 + 0.5) * 0.004;
	lead = row < 0.5 ? 1.0 : 0.0;
	return step(length(d), 0.0135);
}
#endif

void fragment() {
	vec3 face = normalize(v_face);
	vec3 dx = dFdx(v_at);
	vec3 dy = dFdy(v_at);
	int first;
	int second;
	float share;
	main_axes(face, first, second, share);
	float scale = 1.0 / tile_m;
	float wear_scale = 1.0 / wear_tile_m;

	vec2 at = plane(v_at, first);
	vec2 at_dx = plane(dx, first);
	vec2 at_dy = plane(dy, first);
	vec4 paint = textureGrad(albedo_map, at * scale, at_dx * scale, at_dy * scale);
	vec3 orm = textureGrad(orm_map, at * scale, at_dx * scale, at_dy * scale).rgb;
	vec2 n = textureGrad(normal_map, at * scale, at_dx * scale, at_dy * scale).xy * 2.0 - 1.0;
	vec4 worn = textureGrad(wear_map, at * wear_scale, at_dx * wear_scale, at_dy * wear_scale);
	vec3 relief = slope(n, first);
#ifndef ONE_AXIS
	if (share > 0.0) {
		at = plane(v_at, second);
		at_dx = plane(dx, second);
		at_dy = plane(dy, second);
		paint = mix(paint, textureGrad(albedo_map, at * scale, at_dx * scale, at_dy * scale), share);
		orm = mix(orm, textureGrad(orm_map, at * scale, at_dx * scale, at_dy * scale).rgb, share);
		n = textureGrad(normal_map, at * scale, at_dx * scale, at_dy * scale).xy * 2.0 - 1.0;
		worn = mix(worn, textureGrad(wear_map, at * wear_scale, at_dx * wear_scale, at_dy * wear_scale), share);
		relief = mix(relief, slope(n, second), share);
	}
#endif

	vec3 coat = tint;
	float rough = orm.g * gloss;
	float metal = orm.b;
#ifdef ROOM
	vec3 grain = fwidth(v_at);
	float dirt = 0.0;
	if (zone == 1) {
		coat = wall_paint(v_at, face, grain, dirt);
	} else if (v_at.z < curtain_z) {
		coat = tint_back;
	}
#endif
	vec3 color = paint.rgb * mix(vec3(1.0), coat, paint.a);
#ifdef ROOM
	color *= 1.0 - dirt * smoothstep(0.25, 0.95, worn.b);
	if (zone == 2 && face.y > 0.5) {
		// Traffic has worn the line through to the concrete in places.
		float line = floor_line(v_at, grain) * smoothstep(0.98, 0.80, worn.r) * (1.0 - 0.5 * worn.a);
		color = mix(color, hazard * (0.7 + 0.5 * paint.g), 0.92 * line);
		rough = mix(rough, 0.55, line);
	} else if (zone == 3 && face.y > 0.5) {
		float lead;
		float pile = woven_rack(v_at.xz, lead) * smoothstep(0.03, 0.012, max(grain.x, grain.z));
		color = mix(color, (lead > 0.5 ? dado : ink) * paint.rgb, pile * 0.85);
		// Past the size of a pixel the rack settles into its average shade.
		color = mix(color, mix(coat, ink, 0.05) * paint.rgb, smoothstep(0.006, 0.03, max(grain.x, grain.z)) * 0.6);
	}
#endif

	// Each field holds its own rank, 0 to 1, so a setting of 0.1 covers a tenth of the surface.
	float chip = smoothstep(1.0 - chips - 0.02, 1.0 - chips + 0.015, worn.r) * step(0.001, chips);
	color = mix(color, bare * (0.75 + 0.5 * paint.g), chip);
	rough = mix(rough, 0.42, chip);
	metal = mix(metal, 0.85, chip);

	float scratch = worn.a * scratches;
	color = mix(color, color * 1.35 + 0.02, scratch * 0.6);
	rough = mix(rough, rough + 0.18, scratch);

	vec3 up = in_world ? face : normalize(MODEL_NORMAL_MATRIX * v_face);
	float film = smoothstep(1.0 - grease, 1.12 - 0.5 * grease, worn.g) * step(0.001, grease);
	color = mix(color, GREASE, 0.82 * film);
	rough = mix(rough, 0.30, 0.75 * film);
	metal *= 1.0 - 0.8 * film;

	float lies = smoothstep(0.35, 0.95, up.y);
	float settled = dust * (0.18 + 0.82 * lies) * smoothstep(0.15, 0.85, worn.b + 0.25 * lies);
	color = mix(color, DUST, clamp(settled, 0.0, 0.85));
	rough = mix(rough, 0.95, clamp(1.2 * settled, 0.0, 1.0));
	metal *= 1.0 - clamp(1.2 * settled, 0.0, 1.0);

	vec3 shaped = normalize(face + relief * bump * (1.0 - 0.7 * film));
	if (!in_world) {
		shaped = MODEL_NORMAL_MATRIX * shaped;
	}
	NORMAL = normalize((VIEW_MATRIX * vec4(shaped, 0.0)).xyz);
	ALBEDO = color;
	ROUGHNESS = clamp(rough, 0.05, 1.0);
	METALLIC = clamp(metal, 0.0, 1.0);
	SPECULAR = sheen;
	AO = orm.r;
	AO_LIGHT_AFFECT = 0.35;
}

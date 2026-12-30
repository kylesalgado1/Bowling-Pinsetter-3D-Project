shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx, cull_back;

// Rolled chequer plate, walked bright along the middle. The rims keep their oxblood paint, and the
// openings where a mechanic drops down carry the hazard stripe. World coordinates keep the plate
// aligned across joints.
uniform sampler2D albedo_map : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_map : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D orm_map : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D wear_map : hint_default_white, filter_linear_mipmap, repeat_enable; // chips, grease, dust, scratches
uniform float tile_m = 0.12;
uniform vec3 steel : source_color = vec3(0.62, 0.62, 0.60);
uniform vec3 rim : source_color = vec3(0.48, 0.16, 0.12);
uniform vec3 mark : source_color = vec3(0.86, 0.83, 0.75);
uniform vec3 hazard : source_color = vec3(0.84, 0.60, 0.07);
uniform vec3 ink : source_color = vec3(0.10, 0.10, 0.10);
uniform vec4 bounds;
uniform float width_m;
uniform float exit_z;
#include "res://shaders/lane_centers.gdshaderinc"
uniform float arrow_offset;
uniform bool is_passage = false;
varying vec2 local_xz;
varying vec3 world_position;
varying vec3 world_normal;

void vertex() {
	local_xz = VERTEX.xz;
	world_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = MODEL_NORMAL_MATRIX * NORMAL;
}

void fragment() {
	bool top = world_normal.y > 0.9;
	vec2 at = top ? world_position.xz : (abs(world_normal.x) > 0.5 ? world_position.zy : world_position.xy);
	vec4 plate = texture(albedo_map, at / tile_m);
	vec3 orm = texture(orm_map, at / tile_m).rgb;
	vec4 worn = texture(wear_map, at / 1.6);
	vec4 fine = texture(wear_map, at / 0.55 + 0.37);
	// Between the lugs the plate holds dirt. Boots keep the lugs and the middle of the walk bright.
	vec3 paint = steel * plate.rgb * mix(0.34, 1.05, smoothstep(0.35, 0.95, orm.r));
	float gloss = mix(0.62, 0.36, orm.r);
	float metal = 0.75;
	float coat = 0.0;
	if (top) {
		vec2 aa2 = fwidth(world_position.xz);
		float soft = clamp(max(aa2.x, aa2.y), 0.0005, 0.02);
		vec2 edge = min(world_position.xz - bounds.xy, bounds.zw - world_position.xz);
		float nearest = min(edge.x, edge.y);
		float lip = min(nearest, width_m - nearest);
		float walked = smoothstep(0.03, width_m * 0.34, lip);
		paint *= mix(0.78, 1.12, walked * (0.6 + 0.4 * worn.a));
		gloss = mix(gloss + 0.12, gloss, walked);
		// Paint survives along the rolled rims and flakes off towards the middle.
		float band = 1.0 - smoothstep(0.030, 0.030 + soft, lip);
		float flake = smoothstep(0.86, 0.72, fine.r + 0.35 * smoothstep(0.004, 0.034, lip));
		coat = band * flake;
		paint = mix(paint, rim * (0.75 + 0.5 * plate.g), coat);
		paint *= 1.0 - 0.55 * (1.0 - smoothstep(0.003, 0.003 + soft, abs(lip - 0.030)));
		float drawn = smoothstep(0.93, 0.80, fine.r) * mix(0.55, 1.0, smoothstep(0.25, 0.6, orm.r));
		// All three exit chevrons stand between the two rims.
		if (!is_passage) {
			vec2 delta = world_position.zx - vec2(exit_z, bounds.x);
			float pitch = width_m * 0.27;
			float arrow = abs(mod(delta.x + pitch * 0.5, pitch) - pitch * 0.5);
			float line = abs(delta.y - 0.052 - 0.82 * arrow);
			if (abs(delta.x) < pitch * 1.45 && arrow < pitch * 0.40) {
				float cover = (1.0 - smoothstep(0.010, 0.010 + soft, line)) * drawn;
				paint = mix(paint, mark, cover);
				coat = max(coat, cover);
			}
		}
		// One painted drop marker per lane. Leave out the partial repeat that
		// would otherwise appear on the overhang beyond the last machine.
		float x = is_passage ? local_xz.x : lane_offset(world_position.x - arrow_offset);
		float center_x = world_position.x - x;
		bool marked = is_passage ? edge.y < 0.29 : (center_x > bounds.x && center_x < bounds.z);
		if (marked) {
			float depth = is_passage ? edge.y : bounds.w - world_position.z;
			float size = is_passage ? 1.0 : width_m / 0.42;
			float tip = depth - 0.095 * size - abs(x) * 0.73;
			float stroke = min(abs(tip), abs(tip - 0.078 * size));
			if (abs(x) < 0.11 * size) {
				float cover = (1.0 - smoothstep(0.013, 0.013 + soft, stroke)) * drawn;
				paint = mix(paint, mark, cover);
				coat = max(coat, cover);
			}
			if (depth > 0.028 && depth < 0.064 && abs(x) < 0.33 * size) {
				float stripe = smoothstep(0.025 - soft, 0.025 + soft, abs(mod(x + depth, 0.10) - 0.05));
				float cover = smoothstep(0.96, 0.84, fine.r);
				paint = mix(paint, mix(ink, hazard, stripe), cover);
				coat = max(coat, cover);
			}
		}
	} else {
		coat = smoothstep(0.93, 0.82, worn.r);
		paint = mix(steel * 0.6, rim * (0.8 + 0.4 * plate.g), coat);
	}
	gloss = mix(gloss, 0.50, coat);
	metal *= 1.0 - coat;
	float film = smoothstep(0.80, 1.02, worn.g);
	paint = mix(paint, vec3(0.020, 0.014, 0.009), 0.75 * film);
	gloss = mix(gloss, 0.28, 0.7 * film);
	metal *= 1.0 - 0.8 * film;
	if (top) {
		vec2 n = (texture(normal_map, at / tile_m).xy * 2.0 - 1.0) * (1.0 - 0.6 * film);
		NORMAL = normalize((VIEW_MATRIX * vec4(normalize(vec3(n.x, 1.0, -n.y)), 0.0)).xyz);
	}
	ALBEDO = paint;
	ROUGHNESS = gloss;
	METALLIC = metal;
	AO = orm.r;
	AO_LIGHT_AFFECT = 0.4;
}

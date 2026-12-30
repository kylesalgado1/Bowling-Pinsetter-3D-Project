// Enamelled masking units, one panel for every lane, with the joints between them. The two ball lights
// hang on the front (ball_lights.gd). Applied to the lane's real masking panel, so the pit stays open below.
shader_type spatial;
render_mode world_vertex_coords;

#include "res://shaders/lane_centers.gdshaderinc"
uniform sampler2D albedo_map : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D orm_map : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec3 field : source_color = vec3(1.0);
uniform vec3 primer : source_color = vec3(0.36, 0.37, 0.34); // the unpainted side, seen by the mechanics
uniform vec2 panel_center = vec2(0.12, 1.48);
varying vec3 pos;
varying float front;

void vertex() {
	pos = VERTEX;
	front = NORMAL.z;
}

void fragment() {
	vec3 color = primer;
	if (front > 0.9) {
		float edge = max(length(fwidth(pos.xy)), 0.0005) * 0.7;
		float joint = abs(abs(lane_offset(pos.x - panel_center.x)) - 0.905);
		color = field * (1.0 - 0.7 * (1.0 - smoothstep(0.002, 0.002 + edge, joint)));
	}
	vec4 coat = texture(albedo_map, pos.xy * 1.3);
	vec3 orm = texture(orm_map, pos.xy * 1.3).rgb;
	ALBEDO = color * coat.rgb;
	ROUGHNESS = orm.g * 1.25;
	SPECULAR = 0.4;
}

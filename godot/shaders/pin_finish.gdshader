// Keep the original lacquer and stripes. Out of the lamp's pool the rack
// still receives room and flashlight illumination, with much less glare.
shader_type spatial;
render_mode world_vertex_coords, cull_disabled;

#include "res://shaders/lane_centers.gdshaderinc"
uniform vec4 tint : source_color;
uniform float gloss_roughness = 0.15;
varying vec3 pos;

void vertex() {
	pos = VERTEX;
}

void fragment() {
	float shade = deck_shadow(pos);
	ALBEDO = tint.rgb * mix(vec3(1.0), vec3(0.24, 0.26, 0.30), shade);
	SPECULAR = mix(0.5, 0.1, shade);
	ROUGHNESS = gloss_roughness;
}

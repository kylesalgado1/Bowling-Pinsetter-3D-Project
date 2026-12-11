// Highlight outline (SPEC section 15: subtle outlines, not heavy glow).
// Used as a MeshInstance3D material_overlay by HighlightService: the mesh is drawn again grown
// along its normals with front faces culled, so only a thin rim shows around the part. The growth
// follows the view depth so the rim stays about the same few pixels wide near and far (a fixed
// few millimetres vanished at arm's length in the rendered captures). A faint tint pass
// (highlight_tint.gdshader) is chained as next_pass.
shader_type spatial;
render_mode unshaded, cull_front, depth_draw_never, shadows_disabled, blend_mix;

uniform vec4 outline_color : source_color = vec4(1.0, 1.0, 1.0, 0.85);
// Minimum growth in metres, in the mesh's own space (the GLBs are modelled at real scale).
uniform float outline_width = 0.004;
// Growth per metre of view depth: 0.006 is about 3 px at 720p with the player's field of view.
uniform float outline_per_depth = 0.006;

void vertex() {
	float depth = max(-(MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).z, 0.0);
	VERTEX += normalize(NORMAL) * max(outline_width, depth * outline_per_depth);
}

void fragment() {
	ALBEDO = outline_color.rgb;
	ALPHA = outline_color.a;
}

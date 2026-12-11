// Faint tint for a highlighted part (SPEC section 15: subtle overlays). Mostly transparent in the
// middle of a face, a little stronger toward the silhouette, so the part's own material stays
// readable. Chained after highlight_outline.gdshader.
shader_type spatial;
render_mode unshaded, depth_draw_never, shadows_disabled, blend_mix;

uniform vec4 tint_color : source_color = vec4(1.0, 1.0, 1.0, 1.0);
uniform float base_strength = 0.10;
uniform float rim_strength = 0.30;

void fragment() {
	float facing = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	float rim = pow(1.0 - facing, 2.0);
	ALBEDO = tint_color.rgb;
	ALPHA = tint_color.a * (base_strength + rim_strength * rim);
}

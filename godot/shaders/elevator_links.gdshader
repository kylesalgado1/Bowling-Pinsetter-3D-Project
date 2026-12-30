shader_type spatial;

// One link mesh serves the entire strand. The outer plates straddle
// adjacent inner plates at the roller. The axles and rollers stay put.
void vertex() {
	if (INSTANCE_ID % 2 == 1) {
		VERTEX.x += UV.x * 0.00125;
		COLOR.rgb *= 1.0 + abs(UV.x) * 0.48;
	}
}

void fragment() {
	ALBEDO = COLOR.rgb;
	METALLIC = 0.65;
	ROUGHNESS = 0.37;
}

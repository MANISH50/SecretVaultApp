// Opaque pad (heliport disc or remote concrete square) with sharp painted markings.
shader_type spatial;
#include "res://shaders/pad_common.gdshaderinc"

void vertex() {
	pad_p = VERTEX.xz / half_size;
}

void fragment() {
	vec3 col;
	float a;
	pad_paint(pad_p, col, a);
	ALBEDO = col;
	ROUGHNESS = 0.8;
}

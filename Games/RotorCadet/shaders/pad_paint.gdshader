// Paint only (a practice square on the grass): frame and H, see-through elsewhere.
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_back;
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
	ALPHA = a * 0.92;
}

// Concrete apron: grey slabs with expansion joints every few metres, faint stains and the
// art pack's concrete photo (when mounted) for fine grain. Joints are drawn with distance
// functions, so they stay crisp near and fade cleanly far away.
shader_type spatial;

uniform sampler2D concrete_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D concrete_nrm : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform bool use_tex = false;
uniform vec3 base_col : source_color = vec3(0.5, 0.5, 0.49);
uniform float slab = 5.0;
uniform float tex_scale = 0.25;

varying vec3 wp;

void vertex() {
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 p = wp.xz;
	vec3 c = base_col;
	if (use_tex) {
		vec3 t = texture(concrete_tex, p * tex_scale).rgb;
		float l = dot(t, vec3(0.2126, 0.7152, 0.0722));
		c *= mix(1.0, l / 0.5, 0.4);
		NORMAL_MAP = texture(concrete_nrm, p * tex_scale).rgb;
		NORMAL_MAP_DEPTH = 0.5;
	}
	float n1 = texture(noise_tex, p * 0.011).r;
	float n2 = texture(noise_tex, p * 0.067 + 0.37).r;
	c *= mix(0.86, 1.07, n1) * mix(0.95, 1.03, n2);
	// Slightly different shade per slab, like real poured concrete.
	vec2 cell = floor(p / slab);
	float h = fract(sin(dot(cell, vec2(12.9898, 78.233))) * 43758.5453);
	c *= mix(0.96, 1.04, h);
	// Joints: thin dark lines on the slab grid.
	vec2 g = abs(fract(p / slab + 0.5) - 0.5) * slab;
	float d = min(g.x, g.y) - 0.012;
	float w = max(fwidth(d), 1e-4);
	float joint = 1.0 - smoothstep(-w, w, d);
	joint *= 1.0 - smoothstep(60.0, 160.0, length(VERTEX));
	c *= 1.0 - 0.4 * joint;
	ALBEDO = c;
	ROUGHNESS = mix(0.86, 0.78, n2);
}

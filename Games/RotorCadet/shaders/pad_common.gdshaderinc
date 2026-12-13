// Pad markings drawn with distance functions, so the edges stay sharp at any distance.
// kind: 0 heliport (concrete disc, yellow ring, white H), 1 practice (white frame and H
// painted on the grass), 2 remote (concrete square, white frame and H).
uniform int kind = 0;
uniform float half_size = 10.0;
uniform vec3 base_col : source_color = vec3(0.34, 0.35, 0.36);
uniform vec3 ring_col : source_color = vec3(0.96, 0.78, 0.12);
uniform vec3 paint_col : source_color = vec3(0.96, 0.96, 0.94);
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;

varying vec2 pad_p;

float pad_cov(float d) {
	float w = max(fwidth(d), 1e-4);
	return 1.0 - smoothstep(-w, w, d);
}

void pad_paint(vec2 p, out vec3 col, out float alpha) {
	float r = length(p);
	float e = max(abs(p.x), abs(p.y));
	float h = min(min(max(abs(p.x + 0.3) - 0.07, abs(p.y) - 0.45), max(abs(p.x - 0.3) - 0.07, abs(p.y) - 0.45)),
		max(abs(p.x) - 0.3, abs(p.y) - 0.06));
	float n = texture(noise_tex, p * 1.7 + 0.31).r;
	if (kind == 0) {
		col = base_col * mix(0.86, 1.06, n);
		col = mix(col, ring_col, pad_cov(abs(r - 0.82) - 0.055));
		alpha = 1.0;
	} else if (kind == 1) {
		col = paint_col;
		alpha = max(pad_cov(abs(e - 0.9) - 0.04), 0.0);
	} else {
		col = vec3(0.47, 0.47, 0.45) * mix(0.86, 1.06, n);
		col = mix(col, paint_col, pad_cov(abs(e - 0.9) - 0.04));
		alpha = 1.0;
	}
	float hc = pad_cov(h);
	col = mix(col, paint_col * mix(0.9, 1.0, n), hc);
	alpha = max(alpha, hc);
}

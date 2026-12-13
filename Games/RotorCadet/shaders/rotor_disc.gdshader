// Motion-blur disc for a spinning rotor: faint blade "ghosts" that turn with the real
// rotor phase, a darker hub ring and tip-path edge. Seen in the chase view and in mirrors.
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, unshaded, shadows_disabled;

uniform float opacity = 0.5;
uniform float spin = 0.0;
uniform float blades = 2.0;
uniform float cone = 0.0;
uniform vec3 tint : source_color = vec3(0.08, 0.08, 0.09);

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float r = length(p);
	if (r > 1.0 || r < 0.06) {
		discard;
	}
	float a = atan(p.y, p.x) + spin;
	// Blade ghosts: brightest along the current blade positions, smeared behind them.
	float ph = fract(a * blades / 6.28318);
	float ghost = pow(1.0 - ph, 6.0) * 0.9 + 0.1;
	float edge = smoothstep(0.9, 1.0, r) * 0.6;
	float hub = 1.0 - smoothstep(0.06, 0.18, r);
	float alpha = opacity * (0.22 * ghost + edge * 0.5 + hub * 0.6) * smoothstep(1.0, 0.97, r);
	// Seen nearly edge-on the disc covers few pixels: show the blur as a denser thin line.
	float graze = 1.0 - abs(dot(NORMAL, VIEW));
	alpha *= 1.0 + 3.0 * pow(graze, 6.0);
	ALBEDO = tint;
	ALPHA = clamp(alpha, 0.0, 1.0);
}

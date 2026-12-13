// Sea and ponds: Gerstner waves (the same ones scripts/render/water.gd uses for floating
// things), colour by depth read from the height map (no depth-buffer read, which suits
// phones), shoreline and rotor-wash foam, sky reflection from the environment.
shader_type spatial;
render_mode world_vertex_coords, cull_back, depth_draw_always, specular_schlick_ggx;

#include "res://shaders/terrain_common.gdshaderinc"

uniform sampler2D wave_normal : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform float level = 0.0;
uniform float wave_scale = 1.0;          // 1 sea, ~0.15 pond
uniform vec4 wave_a = vec4(1.0, 0.25, 0.10, 46.0);   // dir.xy, steepness, wavelength
uniform vec4 wave_b = vec4(0.7, 0.75, 0.10, 27.0);
uniform vec4 wave_c = vec4(-0.3, 1.0, 0.08, 15.0);
uniform vec4 wave_d = vec4(0.9, -0.4, 0.07, 8.0);
uniform vec3 shallow_col : source_color = vec3(0.10, 0.38, 0.38);
uniform vec3 deep_col : source_color = vec3(0.01, 0.07, 0.12);
uniform vec3 foam_col : source_color = vec3(0.92, 0.95, 0.95);
uniform float detail = 2.0;
uniform vec2 center = vec2(0.0);

global uniform vec4 rotor_wash;
global uniform vec4 wind_vec;

varying vec3 wpos;
varying float crest;

vec3 gerstner(vec4 w, vec2 p, float t, inout vec3 tangent, inout vec3 binormal) {
	float k = 6.28318 / w.w;
	float c = sqrt(9.8 / k);
	vec2 d = normalize(w.xy);
	float f = k * (dot(d, p) - c * t);
	float a = w.z / k * wave_scale;
	tangent += vec3(-d.x * d.x * (w.z * wave_scale * sin(f)), d.x * (w.z * wave_scale * cos(f)), -d.x * d.y * (w.z * wave_scale * sin(f)));
	binormal += vec3(-d.x * d.y * (w.z * wave_scale * sin(f)), d.y * (w.z * wave_scale * cos(f)), -d.y * d.y * (w.z * wave_scale * sin(f)));
	return vec3(d.x * (a * cos(f)), a * sin(f), d.y * (a * cos(f)));
}

void vertex() {
	vec3 p = VERTEX;
	float fade = 1.0 - smoothstep(600.0, 2500.0, length(p.xz - center));
	vec3 tg = vec3(1.0, 0.0, 0.0);
	vec3 bn = vec3(0.0, 0.0, 1.0);
	vec3 off = vec3(0.0);
	float t = TIME;
	off += gerstner(wave_a, p.xz, t, tg, bn);
	off += gerstner(wave_b, p.xz, t, tg, bn);
	off += gerstner(wave_c, p.xz, t, tg, bn);
	off += gerstner(wave_d, p.xz, t, tg, bn);
	// Waves calm down where the water is shallow.
	float depth = level - terrain_height(p.xz);
	float calm = smoothstep(0.0, 6.0, depth);
	off *= fade * calm;
	// Rotor wash: rings running out from under the helicopter.
	float rd = distance(p.xz, rotor_wash.xz);
	float wash = rotor_wash.w * smoothstep(1.0, 0.0, abs(rotor_wash.y - level) / 30.0);
	off.y += wash * 0.12 * sin(rd * 1.3 - TIME * 9.0) * exp(-rd / 14.0) * smoothstep(0.0, 4.0, rd);
	p += off;
	crest = clamp(off.y / max(wave_scale * 0.9, 0.05), 0.0, 1.0);
	VERTEX = p;
	vec3 n = normalize(cross(bn, tg));
	NORMAL = normalize(mix(vec3(0.0, 1.0, 0.0), n, fade * calm));
	wpos = p;
}

void fragment() {
	float dist = length(wpos - CAMERA_POSITION_WORLD);
	float ground = terrain_height(wpos.xz);
	float depth = max(level - ground, 0.0);
	// Small ripples: two scrolling normal maps.
	vec2 wv = wind_vec.xy * 0.02;
	vec2 uv1 = wpos.xz * 0.05 + TIME * (wv + vec2(0.011, 0.007));
	vec2 uv2 = wpos.xz * 0.13 - TIME * (wv * 1.4 + vec2(0.006, 0.013));
	vec3 n1 = texture(wave_normal, uv1).xyz * 2.0 - 1.0;
	vec3 n2 = texture(wave_normal, uv2).xyz * 2.0 - 1.0;
	vec2 rip = (n1.xy + n2.xy) * mix(0.35, 0.12, smoothstep(50.0, 600.0, dist)) * mix(0.5, 1.0, wave_scale);
	// Rotor wash roughens the water right under the helicopter.
	float rd = distance(wpos.xz, rotor_wash.xz);
	float wash = rotor_wash.w * smoothstep(1.0, 0.0, abs(rotor_wash.y - level) / 30.0);
	float wash_k = wash * exp(-rd / 10.0);
	rip *= 1.0 + 2.5 * wash_k;
	vec3 nw = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	nw = normalize(vec3(nw.x + rip.x, nw.y, nw.z - rip.y));
	NORMAL = normalize((VIEW_MATRIX * vec4(nw, 0.0)).xyz);

	vec3 col = mix(shallow_col, deep_col, 1.0 - exp(-depth * 0.22));
	// Sunlit sediment over sandy shallows.
	col = mix(col, vec3(0.45, 0.47, 0.36), exp(-depth * 1.2) * 0.5);
	// Foam: shoreline bands, wave crests and the rotor wash.
	float nz = texture(noise_tex, wpos.xz * 0.09 + TIME * 0.02).r;
	float shore = (1.0 - smoothstep(0.0, 1.2, depth)) * smoothstep(0.35, 0.65, nz + 0.25 * sin(depth * 8.0 - TIME * 1.6));
	float crest_f = smoothstep(0.55, 0.95, crest) * smoothstep(0.4, 0.7, nz) * wave_scale;
	float wash_f = smoothstep(0.25, 0.9, wash_k * (0.6 + nz)) * smoothstep(0.0, 3.0, rd);
	float foam = clamp(max(max(shore, crest_f * 0.7), wash_f), 0.0, 1.0);
	if (detail < 1.0) { foam *= 0.5; }
	ALBEDO = mix(col, foam_col, foam);
	ROUGHNESS = mix(mix(0.04, 0.10, smoothstep(100.0, 1500.0, dist)), 0.7, foam);
	METALLIC = 0.0;
	SPECULAR = 0.5;
	// See the bottom through shallow water.
	ALPHA = mix(clamp(0.55 + depth * 0.35, 0.0, 1.0), 1.0, foam);
}

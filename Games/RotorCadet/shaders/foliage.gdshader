// Trees placed on the GPU: every instance is a point on a grid that follows the camera.
// The shader turns the point's world cell into a stable tree (jitter, kind, size, colour)
// using the region's forest cover, sets it on the ground, sways it in the wind and bends it
// away from the rotor wash. Points with no tree collapse to nothing.
shader_type spatial;
render_mode world_vertex_coords, cull_back;

#include "res://shaders/terrain_common.gdshaderinc"

uniform sampler2D cover_map : filter_linear_mipmap, repeat_disable;
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform sampler2D bark_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform bool use_bark = false;
uniform float spacing = 8.0;
uniform float r_in = 0.0;
uniform float r_out = 220.0;
uniform float kind = 0.0;              // 0 conifer, 1 broadleaf
uniform float density = 1.0;
uniform float tree_h = 18.0;
uniform float cluster = 1.0;           // far tiles: one blob stands for a few trees
uniform float sea_level = 0.0;
uniform vec3 cam_pos = vec3(0.0);
uniform vec3 leaf_a : source_color = vec3(0.07, 0.15, 0.06);
uniform vec3 leaf_b : source_color = vec3(0.17, 0.24, 0.09);
uniform vec3 leaf_c : source_color = vec3(0.24, 0.27, 0.11);   // the odd yellower tree
uniform vec3 bark_col : source_color = vec3(0.24, 0.18, 0.13);

global uniform vec4 rotor_wash;
global uniform vec4 wind_vec;

varying vec3 v_col;
varying float v_leaf;
varying float v_ao;
varying vec3 v_wpos;

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

void vertex() {
	vec3 base = MODEL_MATRIX[3].xyz;
	vec3 local = VERTEX - base;
	vec2 cell = floor(base.xz / spacing + 0.5);
	float h1 = hash12(cell);
	float h2 = hash12(cell + 17.31);
	float h3 = hash12(cell + 41.73);
	float h4 = hash12(cell + 73.19);
	vec2 pos = (cell + (vec2(h1, h2) - 0.5) * 0.9) * spacing;
	float forest = textureLod(cover_map, region_uv(pos), 0.0).r;
	float ground = terrain_height(pos);
	float conifer_p = mix(0.3, 0.92, smoothstep(140.0, 360.0, ground));
	bool is_conifer = h3 < conifer_p;
	bool keep = h4 < smoothstep(0.25, 0.7, forest) * density && ((kind < 0.5) == is_conifer) && ground > sea_level + 1.5;
	float d = distance(vec3(pos.x, ground, pos.y), cam_pos);
	float fade = smoothstep(r_in - 25.0, r_in + 5.0, d) * (1.0 - smoothstep(r_out - 40.0, r_out, d));
	if (r_in <= 0.0) { fade = 1.0 - smoothstep(r_out - 40.0, r_out, d); }
	if (!keep || fade < 0.02) {
		VERTEX = vec3(0.0, -10000.0, 0.0);
	} else {
		float s = tree_h * mix(0.7, 1.25, fract(h1 * 7.13 + h2 * 3.7)) * mix(1.0, 1.25, cluster - 1.0);
		float a = h2 * 6.2831;
		mat2 rot = mat2(vec2(cos(a), sin(a)), vec2(-sin(a), cos(a)));
		vec3 lp = local;
		lp.xz = rot * lp.xz;
		lp.xz *= mix(0.85, 1.2, h3) * cluster;
		lp *= s * fade;
		float hk = clamp(local.y, 0.0, 1.0);
		hk *= hk;
		// Wind sway (gusty, per tree).
		vec2 wd = wind_vec.xy;
		float gust = sin(TIME * 1.3 + h1 * 30.0 + pos.x * 0.02) * 0.5 + 0.5;
		vec2 sway = wd * (0.02 + 0.03 * gust) * wind_vec.z * hk * s * 0.05;
		// Rotor wash pushes the crown outwards and makes it shake.
		vec2 to = pos - rotor_wash.xz;
		float wdist = length(to);
		float hub_up = clamp((rotor_wash.y - ground) / 40.0, 0.0, 1.0);
		float push = rotor_wash.w * (1.0 - smoothstep(6.0, 34.0, wdist)) * (1.0 - hub_up);
		vec2 pdir = to / max(wdist, 0.1);
		sway += pdir * push * hk * s * (0.06 + 0.02 * sin(TIME * 13.0 + h2 * 20.0));
		VERTEX = vec3(pos.x, ground - 0.3, pos.y) + lp + vec3(sway.x, 0.0, sway.y);
		vec3 n = NORMAL;
		n.xz = rot * n.xz;
		NORMAL = normalize(n);
	}
	v_leaf = COLOR.r;
	v_ao = COLOR.g;
	v_col = mix(leaf_a, leaf_b, fract(h3 * 5.7 + h4 * 2.3)) * mix(0.82, 1.12, h1);
	if (fract(h4 * 13.1) > 0.88) { v_col = mix(v_col, leaf_c, 0.6); }
	// Conifers: darker and bluer than broadleaf trees.
	if (kind < 0.5) { v_col *= vec3(0.72, 0.86, 0.9); }
	v_wpos = VERTEX;
}

void fragment() {
	vec3 wn = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	vec3 bw = pow(abs(wn), vec3(3.0));
	bw /= bw.x + bw.y + bw.z;
	vec3 p = v_wpos * 0.9;
	float nz = texture(noise_tex, p.zy * 0.5).r * bw.x + texture(noise_tex, p.xz * 0.5).r * bw.y + texture(noise_tex, p.xy * 0.5).r * bw.z;
	vec3 leaf = v_col * mix(0.55, 1.25, nz) * mix(0.45, 1.0, v_ao);
	vec3 bark = use_bark ? texture(bark_tex, vec2(atan(v_wpos.x, v_wpos.z) * 0.5, v_wpos.y * 0.4)).rgb : bark_col * mix(0.7, 1.1, nz);
	ALBEDO = mix(bark, leaf, v_leaf);
	ROUGHNESS = mix(0.9, 0.85, v_leaf);
	SPECULAR = 0.3;
	AO = mix(1.0, v_ao, 0.7);
	// Light shining through the leaves from behind.
	BACKLIGHT = leaf * 0.3 * v_leaf;
	// Leaf clumps: bumpy surface.
	float e = 0.05;
	NORMAL = normalize(NORMAL + (nz - 0.5) * 0.6 * v_leaf * VIEW);
}

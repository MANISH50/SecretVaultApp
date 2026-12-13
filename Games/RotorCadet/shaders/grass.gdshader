// Grass clumps on a camera-following grid (like foliage.gdshader). Density comes from the
// ground cover; blades flatten and stream outwards under the rotor wash.
shader_type spatial;
render_mode world_vertex_coords, cull_disabled;

#include "res://shaders/terrain_common.gdshaderinc"

uniform sampler2D cover_map : filter_linear_mipmap, repeat_disable;
uniform sampler2D normal_map : filter_linear_mipmap, repeat_disable;
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform sampler2DArray layer_albedo : source_color, filter_linear_mipmap, repeat_enable;
uniform bool use_art = false;
uniform float spacing = 1.4;
uniform float r_out = 70.0;
uniform float sea_level = 0.0;
uniform vec3 cam_pos = vec3(0.0);
uniform vec3 grass_a : source_color = vec3(0.24, 0.36, 0.12);
uniform vec3 grass_b : source_color = vec3(0.42, 0.45, 0.2);
// No grass on concrete or inside buildings: (x, z, radius, 0) circles and
// (x, z, half width, -half depth) rectangles, from RegionData.clear_zones().
uniform vec4 clear_zones[16];
uniform int clear_count = 0;

global uniform vec4 rotor_wash;
global uniform vec4 wind_vec;

varying vec3 v_col;
varying float v_tip;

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
	float h2 = hash12(cell + 9.17);
	float h3 = hash12(cell + 27.3);
	vec2 pos = (cell + (vec2(h1, h2) - 0.5)) * spacing;
	vec2 uvr = region_uv(pos);
	vec4 cov = textureLod(cover_map, uvr, 0.0);
	vec3 n = textureLod(normal_map, uvr, 0.0).xyz * 2.0 - 1.0;
	float ground = terrain_height(pos);
	float dens = clamp(1.0 - cov.b * 1.4 - cov.a * 1.4 - cov.r * 0.6, 0.0, 1.0) * smoothstep(0.75, 0.88, n.y);
	float tall = cov.g;
	float d = distance(vec3(pos.x, ground, pos.y), cam_pos);
	float fade = 1.0 - smoothstep(r_out * 0.6, r_out, d);
	// Thin out with distance so far clumps cost less.
	dens *= mix(1.0, 0.45, smoothstep(r_out * 0.3, r_out, d));
	for (int i = 0; i < clear_count; i++) {
		vec4 cz = clear_zones[i];
		vec2 dd = pos - cz.xy;
		bool inside = cz.w < 0.0 ? (abs(dd.x) < cz.z && abs(dd.y) < -cz.w) : (dot(dd, dd) < cz.z * cz.z);
		if (inside) {
			dens = 0.0;
		}
	}
	if (h3 > dens || fade < 0.02 || ground < sea_level + 1.0) {
		VERTEX = vec3(0.0, -10000.0, 0.0);
	} else {
		float a = h1 * 6.2831;
		mat2 rot = mat2(vec2(cos(a), sin(a)), vec2(-sin(a), cos(a)));
		vec3 lp = local;
		lp.xz = rot * lp.xz;
		float hgt = mix(0.35, 0.8, h2) * mix(1.0, 1.9, tall) * fade;
		lp *= vec3(mix(0.8, 1.3, h3), hgt, mix(0.8, 1.3, h3));
		float tip = clamp(local.y, 0.0, 1.0);
		// Wind.
		vec2 wd = wind_vec.xy;
		float w = sin(TIME * 2.1 + pos.x * 0.35 + pos.y * 0.21) * 0.5 + 0.5;
		vec2 bend = wd * wind_vec.z * 0.012 * (0.4 + w) * tip;
		// Rotor wash: flattened in a ring, streaming outwards, flickering fast.
		vec2 to = pos - rotor_wash.xz;
		float wdist = length(to);
		float hub_up = clamp((rotor_wash.y - ground) / 30.0, 0.0, 1.0);
		float push = rotor_wash.w * (1.0 - smoothstep(3.0, 22.0, wdist)) * (1.0 - hub_up);
		vec2 pdir = to / max(wdist, 0.1);
		float flick = 0.75 + 0.25 * sin(TIME * 23.0 + h1 * 40.0);
		bend += pdir * push * tip * 0.55 * flick;
		lp.y *= 1.0 - 0.6 * push * tip;
		VERTEX = vec3(pos.x, ground, pos.y) + lp + vec3(bend.x, 0.0, bend.y) * hgt;
		v_tip = tip;
		vec3 c = mix(grass_a, grass_b, fract(h2 * 3.3 + tall * 0.5));
		if (use_art) {
			vec3 g = textureLod(layer_albedo, vec3(pos * 0.25, tall > 0.4 ? 1.0 : 0.0), 4.0).rgb;
			c = mix(c, g * 1.15, 0.7);
		}
		c *= mix(0.85, 1.1, textureLod(noise_tex, pos * 0.0023, 0.0).r);
		v_col = c;
	}
	NORMAL = vec3(0.0, 1.0, 0.0);
}

void fragment() {
	ALBEDO = v_col * mix(0.55, 1.1, v_tip);
	ROUGHNESS = 0.85;
	SPECULAR = 0.25;
	BACKLIGHT = v_col * 0.4;
	AO = mix(0.6, 1.0, v_tip);
	AO_LIGHT_AFFECT = 0.6;
}

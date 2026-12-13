// Terrain: CDLOD grid tiles placed by MultiMesh, heights from the region's float16 map.
// Ground layers (when the art pack is mounted): 0 grass, 1 meadow, 2 forest floor, 3 dirt,
// 4 rock, 5 cliff, 6 gravel, 7 sand. Each pixel blends its three strongest layers with
// height-aware blending; cliffs use triplanar mapping. Without the art pack a painted
// look with procedural noise stands in.
shader_type spatial;
render_mode world_vertex_coords, cull_back;

#include "res://shaders/terrain_common.gdshaderinc"

uniform sampler2D normal_map : filter_linear_mipmap, repeat_disable;
uniform sampler2D cover_map : filter_linear_mipmap, repeat_disable;
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform sampler2DArray layer_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2DArray layer_nrah : filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool use_art = false;
uniform int detail = 2;            // 0 Lite .. 3 Ultra
uniform vec3 lod_center = vec3(0.0);
uniform float grid_n = 32.0;
uniform float sea_level = 0.0;
uniform vec4 layer_scale = vec4(0.25, 0.22, 0.2, 0.25);   // 1/metres per tile: grass, meadow, forest, dirt
uniform vec4 layer_scale2 = vec4(0.06, 0.05, 0.18, 0.12); // rock, cliff, gravel, sand
uniform float wet = 0.0;

global uniform vec4 rotor_wash;

varying vec3 wpos;
varying float vdist;

void vertex() {
	float node_size = MODEL_MATRIX[0].x;
	vec2 origin = MODEL_MATRIX[3].xz;
	vec2 g = (VERTEX.xz - origin) / node_size * grid_n;
	vec2 wp = origin + g * node_size / grid_n;
	float d = distance(vec3(wp.x, terrain_height(wp), wp.y), lod_center);
	float k = clamp((d - INSTANCE_CUSTOM.y) / max(INSTANCE_CUSTOM.z - INSTANCE_CUSTOM.y, 1.0), 0.0, 1.0);
	vec2 fr = fract(g * 0.5) * 2.0;
	g -= fr * k;
	wp = origin + g * node_size / grid_n;
	VERTEX = vec3(wp.x, terrain_height(wp), wp.y);
	wpos = VERTEX;
	vdist = d;
}

const vec3 BASIC[8] = vec3[8](
	vec3(0.30, 0.42, 0.17), vec3(0.42, 0.45, 0.22), vec3(0.20, 0.22, 0.12), vec3(0.42, 0.34, 0.24),
	vec3(0.46, 0.44, 0.41), vec3(0.38, 0.36, 0.34), vec3(0.50, 0.48, 0.44), vec3(0.76, 0.69, 0.53));
const float BASIC_ROUGH[8] = float[8](0.92, 0.95, 0.95, 0.9, 0.82, 0.78, 0.88, 0.9);

float layer_scale_of(int i) {
	return i < 4 ? layer_scale[i] : layer_scale2[i - 4];
}

// Samples one layer: albedo.rgb + height (a), and nrah = normal.xy, rough, ao.
void sample_layer(int i, vec3 p, vec3 n, out vec4 alb, out vec4 nrah) {
	float s = layer_scale_of(i);
	if (i == 5) {
		// Triplanar for cliffs.
		vec3 bw = pow(abs(n), vec3(4.0));
		bw /= (bw.x + bw.y + bw.z);
		vec4 a1 = texture(layer_albedo, vec3(p.zy * s, float(i)));
		vec4 a2 = texture(layer_albedo, vec3(p.xz * s, float(i)));
		vec4 a3 = texture(layer_albedo, vec3(p.xy * s, float(i)));
		alb = a1 * bw.x + a2 * bw.y + a3 * bw.z;
		vec4 n1 = texture(layer_nrah, vec3(p.zy * s, float(i)));
		vec4 n2 = texture(layer_nrah, vec3(p.xz * s, float(i)));
		vec4 n3 = texture(layer_nrah, vec3(p.xy * s, float(i)));
		nrah = n1 * bw.x + n2 * bw.y + n3 * bw.z;
		nrah.xy = mix(vec2(0.5), nrah.xy, 0.6);
	} else {
		vec2 uv = p.xz * s;
		alb = texture(layer_albedo, vec3(uv, float(i)));
		nrah = texture(layer_nrah, vec3(uv, float(i)));
		if (detail >= 2) {
			// Far away, mix in a 4x larger copy so the tiling does not show.
			float far_k = smoothstep(40.0, 160.0, vdist);
			if (far_k > 0.0) {
				vec4 alb2 = texture(layer_albedo, vec3(uv * 0.23 + 0.37, float(i)));
				alb.rgb = mix(alb.rgb, alb2.rgb, far_k * 0.5);
			}
		}
	}
}

void fragment() {
	vec2 uvr = region_uv(wpos.xz);
	vec3 n = normalize(texture(normal_map, uvr).xyz * 2.0 - 1.0);
	vec4 cover = texture(cover_map, uvr);
	float macro = texture(noise_tex, wpos.xz * 0.0023).r;
	float micro = texture(noise_tex, wpos.xz * 0.031).r;
	float slope = 1.0 - n.y;
	float h = wpos.y - sea_level;

	float w[8];
	float sg = cover.a;
	float w_sand = sg * (1.0 - smoothstep(5.0, 9.0, h));
	float w_gravel = sg - w_sand;
	float rock = smoothstep(0.10, 0.22, slope + (macro - 0.5) * 0.08) + smoothstep(330.0, 470.0, h + macro * 60.0) * 0.6;
	float cliff = smoothstep(0.26, 0.36, slope + (micro - 0.5) * 0.05);
	rock = clamp(rock, 0.0, 1.0) * (1.0 - cliff);
	float soft = 1.0 - clamp(rock + cliff, 0.0, 1.0);
	w[2] = cover.r * soft;
	w[1] = cover.g * soft * (0.7 + 0.6 * macro);
	w[3] = cover.b * soft;
	w[6] = w_gravel * soft;
	w[7] = w_sand * soft;
	w[0] = max(0.0, 1.0 - (cover.r + cover.g + cover.b + sg)) * soft + 0.02;
	w[4] = rock;
	w[5] = cliff;
	// Beach sand under water stays sand; the sea floor goes muddy.
	if (h < 0.0) {
		for (int i = 0; i < 8; i++) { w[i] *= 0.2; }
		w[7] += 1.0;
	}

	// Strongest three layers.
	int i0 = 0; int i1 = 1; int i2 = 2;
	float b0 = -1.0; float b1 = -1.0; float b2 = -1.0;
	for (int i = 0; i < 8; i++) {
		float v = w[i];
		if (v > b0) { b2 = b1; i2 = i1; b1 = b0; i1 = i0; b0 = v; i0 = i; }
		else if (v > b1) { b2 = b1; i2 = i1; b1 = v; i1 = i; }
		else if (v > b2) { b2 = v; i2 = i; }
	}

	vec3 albedo;
	float rough;
	float ao = 1.0;
	vec3 nn = n;
	if (use_art) {
		vec4 a0; vec4 q0; vec4 a1; vec4 q1; vec4 a2; vec4 q2;
		sample_layer(i0, wpos, n, a0, q0);
		sample_layer(i1, wpos, n, a1, q1);
		float wb2 = 0.0;
		if (detail >= 1 && b2 > 0.05) {
			sample_layer(i2, wpos, n, a2, q2);
			wb2 = b2;
		} else {
			a2 = a1; q2 = q1;
		}
		// Height blending: the taller material shows through where weights are close.
		float depth = 0.25;
		float h0 = b0 + a0.a * depth;
		float h1 = b1 + a1.a * depth;
		float h2 = wb2 + a2.a * depth;
		float hm = max(max(h0, h1), h2) - depth;
		float k0 = max(h0 - hm, 0.0);
		float k1 = max(h1 - hm, 0.0);
		float k2 = wb2 > 0.0 ? max(h2 - hm, 0.0) : 0.0;
		float ks = max(k0 + k1 + k2, 1e-4);
		k0 /= ks; k1 /= ks; k2 /= ks;
		albedo = a0.rgb * k0 + a1.rgb * k1 + a2.rgb * k2;
		vec4 q = q0 * k0 + q1 * k1 + q2 * k2;
		vec2 dn = (q.xy * 2.0 - 1.0) * (detail >= 2 ? 1.0 : 0.7);
		nn = normalize(vec3(n.x + dn.x, n.y, n.z - dn.y));
		rough = q.z;
		ao = q.w;
		// Gentle colour variation over hundreds of metres.
		albedo *= mix(0.86, 1.12, macro);
		albedo = mix(albedo, albedo * vec3(1.06, 1.0, 0.86), smoothstep(0.55, 0.8, macro) * w[0]);
	} else {
		float wsum = b0 + b1 + max(b2, 0.0);
		albedo = (BASIC[i0] * b0 + BASIC[i1] * b1 + BASIC[i2] * max(b2, 0.0)) / max(wsum, 1e-4);
		rough = (BASIC_ROUGH[i0] * b0 + BASIC_ROUGH[i1] * b1 + BASIC_ROUGH[i2] * max(b2, 0.0)) / max(wsum, 1e-4);
		float v = mix(0.8, 1.15, macro) * mix(0.9, 1.08, micro);
		albedo *= v;
		ao = mix(0.8, 1.0, micro);
	}
	// Rotor wash darkens and flattens the grass just under the helicopter.
	float wash_d = distance(wpos.xz, rotor_wash.xz);
	float wash = rotor_wash.w * (1.0 - smoothstep(2.0, 14.0, wash_d)) * smoothstep(0.0, 4.0, wash_d);
	albedo *= 1.0 - 0.18 * wash * (w[0] + w[1]);
	// Wet ground after rain.
	albedo *= 1.0 - 0.25 * wet * (1.0 - cliff);
	rough = mix(rough, 0.35, wet * 0.6);
	ALBEDO = albedo;
	ROUGHNESS = rough;
	AO = ao;
	AO_LIGHT_AFFECT = 0.5;
	NORMAL = normalize((VIEW_MATRIX * vec4(nn, 0.0)).xyz);
}

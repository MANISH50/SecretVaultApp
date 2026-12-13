// Shared by the terrain, water, grass and tree shaders: the region's height map.
uniform sampler2D height_map : filter_linear, repeat_disable;
uniform vec2 region_size = vec2(6144.0, 3072.0);   // x = size, y = half size

vec2 region_uv(vec2 xz) {
	return (xz + region_size.y) / region_size.x;
}

float terrain_height(vec2 xz) {
	return textureLod(height_map, region_uv(xz), 0.0).r;
}

class_name TerrainRenderer
extends Node3D
## Draws a region's ground with CDLOD (continuous distance-dependent level of detail):
## a quadtree picks big tiles far away and small tiles nearby; every tile is the same
## 32x32 grid mesh, scaled and drawn in ONE MultiMesh draw call. The vertex shader reads
## the height map and smoothly morphs each tile's vertices toward the next coarser grid
## as the distance grows, so there are no cracks or popping between detail levels.

const GRID := 32
const MAX_INSTANCES := 900

var data: RegionData
var leaf := 48.0                  # smallest tile (metres); 48/32 = 1.5 m between vertices
var levels := 8
var ranges: PackedFloat32Array = []
var detail_scale := 1.0           # quality: <1 = coarser tiles sooner
var material: ShaderMaterial
var mm: MultiMesh
var mmi: MultiMeshInstance3D
var _buf := PackedFloat32Array()
var _count := 0
var _cam_pos := Vector3.ZERO
var _planes: Array[Plane] = []
var nodes_drawn := 0
var noise_tex: NoiseTexture2D


func setup(region: RegionData, quality: int) -> void:
	data = region
	levels = int(round(log(data.size / leaf) / log(2.0))) + 1
	detail_scale = [0.6, 0.8, 1.0, 1.35][clampi(quality, 0, 3)]
	ranges.resize(levels)
	var r := leaf * 2.2 * detail_scale
	for l in levels:
		ranges[l] = r
		r *= 2.0
	material = ShaderMaterial.new()
	material.shader = preload("res://shaders/terrain.gdshader")
	material.set_shader_parameter("height_map", data.height_tex)
	material.set_shader_parameter("normal_map", data.normal_tex)
	material.set_shader_parameter("cover_map", data.cover_tex)
	material.set_shader_parameter("region_size", Vector2(data.size, data.half))
	material.set_shader_parameter("sea_level", data.sea_level)
	material.set_shader_parameter("grid_n", float(GRID))
	material.set_shader_parameter("detail", quality)
	noise_tex = make_noise_texture()
	material.set_shader_parameter("noise_tex", noise_tex)
	mm = MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = _grid_mesh()
	mm.instance_count = MAX_INSTANCES
	mm.visible_instance_count = 0
	mmi = MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.material_override = material
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	mmi.custom_aabb = AABB(Vector3(-data.half, data.min_h, -data.half), Vector3(data.size, data.max_h - data.min_h, data.size))
	add_child(mmi)
	_buf.resize(MAX_INSTANCES * 16)


## Uses the art pack's layer textures when it is mounted.
func set_art(albedo: Texture2DArray, nrah: Texture2DArray) -> void:
	var on := albedo != null and nrah != null
	material.set_shader_parameter("use_art", on)
	if on:
		material.set_shader_parameter("layer_albedo", albedo)
		material.set_shader_parameter("layer_nrah", nrah)


static func make_noise_texture() -> NoiseTexture2D:
	var nz := FastNoiseLite.new()
	nz.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	nz.frequency = 0.012
	nz.fractal_octaves = 4
	nz.seed = 11
	var t := NoiseTexture2D.new()
	t.width = 256
	t.height = 256
	t.seamless = true
	t.generate_mipmaps = true
	t.normalize = true
	t.noise = nz
	return t


func _grid_mesh() -> ArrayMesh:
	var verts := PackedVector3Array()
	var idx := PackedInt32Array()
	var s := GRID + 1
	for j in s:
		for i in s:
			verts.append(Vector3(float(i) / GRID, 0.0, float(j) / GRID))
	for j in GRID:
		for i in GRID:
			var a := j * s + i
			var b := a + 1
			var c := a + s
			var d := c + 1
			# Alternate the diagonal so slopes shade evenly.
			if (i + j) % 2 == 0:
				idx.append_array([a, b, d, a, d, c])
			else:
				idx.append_array([a, b, c, b, d, c])
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_INDEX] = idx
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	m.custom_aabb = AABB(Vector3(0, -1000, 0), Vector3(1, 3000, 1))
	return m


## Re-picks the tiles for this camera. Call once per frame.
func update_view(cam: Camera3D) -> void:
	if mm == null:
		return
	_cam_pos = cam.global_position
	_planes = cam.get_frustum()
	material.set_shader_parameter("lod_center", _cam_pos)
	_count = 0
	var root := leaf * pow(2.0, levels - 1)
	_select(-data.half, -data.half, root, levels - 1)
	mm.buffer = _buf
	mm.visible_instance_count = _count
	nodes_drawn = _count


func _select(x0: float, z0: float, s: float, level: int) -> void:
	var aabb := AABB(Vector3(x0, data.min_h, z0), Vector3(s, data.max_h - data.min_h, s))
	if not _in_frustum(aabb):
		return
	if level == 0 or not _sphere_hits(aabb, ranges[level - 1]):
		_add(x0, z0, s, level)
		return
	var h := s * 0.5
	_select(x0, z0, h, level - 1)
	_select(x0 + h, z0, h, level - 1)
	_select(x0, z0 + h, h, level - 1)
	_select(x0 + h, z0 + h, h, level - 1)


func _sphere_hits(b: AABB, r: float) -> bool:
	var p := _cam_pos
	var q := Vector3(clampf(p.x, b.position.x, b.end.x), clampf(p.y, b.position.y, b.end.y), clampf(p.z, b.position.z, b.end.z))
	return p.distance_squared_to(q) < r * r


func _in_frustum(b: AABB) -> bool:
	for pl in _planes:
		# Positive vertex: the corner furthest along the plane normal (planes face outwards).
		var v := Vector3(b.position.x if pl.normal.x > 0.0 else b.end.x,
			b.position.y if pl.normal.y > 0.0 else b.end.y,
			b.position.z if pl.normal.z > 0.0 else b.end.z)
		if pl.distance_to(v) > 0.0:
			return false
	return true


func _add(x0: float, z0: float, s: float, level: int) -> void:
	if _count >= MAX_INSTANCES:
		return
	var o := _count * 16
	# Transform rows (Godot's MultiMesh buffer: 3 rows of basis+origin, then custom).
	_buf[o + 0] = s; _buf[o + 1] = 0.0; _buf[o + 2] = 0.0; _buf[o + 3] = x0
	_buf[o + 4] = 0.0; _buf[o + 5] = 1.0; _buf[o + 6] = 0.0; _buf[o + 7] = 0.0
	_buf[o + 8] = 0.0; _buf[o + 9] = 0.0; _buf[o + 10] = s; _buf[o + 11] = z0
	var r_end := ranges[level]
	var r_start := r_end * 0.62
	_buf[o + 12] = s
	_buf[o + 13] = r_start
	_buf[o + 14] = r_end
	_buf[o + 15] = float(level)
	_count += 1

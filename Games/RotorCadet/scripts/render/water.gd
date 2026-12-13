class_name WaterRenderer
extends Node3D
## The sea (a ring mesh that follows the camera, dense close by and stretching to the
## horizon) and the region's ponds, all with shaders/water.gdshader.

var data: RegionData
var sea: MeshInstance3D
var sea_mat: ShaderMaterial
var pond_mats: Array[ShaderMaterial] = []
var quality := 2


func setup(region: RegionData, q: int, noise: Texture2D) -> void:
	data = region
	quality = q
	var wn := NoiseTexture2D.new()
	var nz := FastNoiseLite.new()
	nz.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	nz.frequency = 0.03
	nz.fractal_octaves = 3
	wn.noise = nz
	wn.width = 256
	wn.height = 256
	wn.seamless = true
	wn.as_normal_map = true
	wn.bump_strength = 6.0
	wn.generate_mipmaps = true
	sea_mat = _material(data.sea_level, 0.55, wn, noise)
	sea = MeshInstance3D.new()
	sea.mesh = _ring_mesh([24, 40, 56, 72][clampi(q, 0, 3)], 64)
	sea.material_override = sea_mat
	sea.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	sea.extra_cull_margin = 16384.0
	add_child(sea)
	for p in data.ponds:
		var m := _material(p.level, 0.06, wn, noise)
		m.set_shader_parameter("shallow_col", Color(0.16, 0.30, 0.22))
		m.set_shader_parameter("deep_col", Color(0.03, 0.08, 0.07))
		var mi := MeshInstance3D.new()
		var disc := _disc_mesh(p.r * 1.5, 48, 10)
		mi.mesh = disc
		mi.material_override = m
		mi.position = Vector3(p.x, p.level, p.z)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mi)
		pond_mats.append(m)


func _material(level: float, waves: float, wn: Texture2D, noise: Texture2D) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = preload("res://shaders/water.gdshader")
	m.set_shader_parameter("height_map", data.height_tex)
	m.set_shader_parameter("region_size", Vector2(data.size, data.half))
	m.set_shader_parameter("level", level)
	m.set_shader_parameter("wave_scale", waves)
	m.set_shader_parameter("wave_normal", wn)
	m.set_shader_parameter("noise_tex", noise)
	m.set_shader_parameter("detail", float(quality))
	return m


## Rings around the centre: spacing grows with distance; the last ring reaches 30 km.
func _ring_mesh(rings: int, segs: int) -> ArrayMesh:
	var verts := PackedVector3Array()
	var idx := PackedInt32Array()
	verts.append(Vector3.ZERO)
	var radii := []
	var r := 1.5
	for k in rings:
		radii.append(r)
		r *= 1.13
	radii.append(30000.0)
	for rad in radii:
		for s in segs:
			var a := TAU * float(s) / segs
			verts.append(Vector3(cos(a) * rad, 0.0, sin(a) * rad))
	for s in segs:
		idx.append_array([0, 1 + s, 1 + (s + 1) % segs])
	for k in radii.size() - 1:
		var b0 := 1 + k * segs
		var b1 := b0 + segs
		for s in segs:
			var s1 := (s + 1) % segs
			idx.append_array([b0 + s, b1 + s, b0 + s1, b0 + s1, b1 + s, b1 + s1])
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_INDEX] = idx
	var normals := PackedVector3Array()
	normals.resize(verts.size())
	normals.fill(Vector3.UP)
	arr[Mesh.ARRAY_NORMAL] = normals
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	return m


func _disc_mesh(radius: float, segs: int, rings: int) -> ArrayMesh:
	var verts := PackedVector3Array([Vector3.ZERO])
	var idx := PackedInt32Array()
	for k in rings:
		var rad := radius * float(k + 1) / rings
		for s in segs:
			var a := TAU * float(s) / segs
			verts.append(Vector3(cos(a) * rad, 0.0, sin(a) * rad))
	for s in segs:
		idx.append_array([0, 1 + s, 1 + (s + 1) % segs])
	for k in rings - 1:
		var b0 := 1 + k * segs
		var b1 := b0 + segs
		for s in segs:
			var s1 := (s + 1) % segs
			idx.append_array([b0 + s, b1 + s, b0 + s1, b0 + s1, b1 + s, b1 + s1])
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_INDEX] = idx
	var normals := PackedVector3Array()
	normals.resize(verts.size())
	normals.fill(Vector3.UP)
	arr[Mesh.ARRAY_NORMAL] = normals
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	return m


func update_view(cam: Camera3D) -> void:
	if sea == null:
		return
	var p := cam.global_position
	# Snap so the vertices do not crawl over the waves.
	var snap := 6.0
	sea.global_position = Vector3(snappedf(p.x, snap), data.sea_level, snappedf(p.z, snap))
	sea_mat.set_shader_parameter("center", Vector2(p.x, p.z))

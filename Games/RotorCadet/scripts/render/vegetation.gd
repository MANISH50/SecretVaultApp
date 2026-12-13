class_name Vegetation
extends Node3D
## Trees and grass. Each layer is a MultiMesh grid of points around the camera; the
## shaders (foliage.gdshader, grass.gdshader) decide per world cell whether a plant grows
## there, so the same trees always stand in the same places and nothing is stored per tree.
## Near trees are full meshes, farther ones simple blobs; grass only close by.

var data: RegionData
var layers: Array[Dictionary] = []   # {node, mat, spacing}
var quality := 2


func setup(region: RegionData, q: int, noise: Texture2D, bark: Texture2D = null) -> void:
	data = region
	quality = q
	var near_r: float = [110.0, 160.0, 220.0, 300.0][q]
	var far_r: float = [450.0, 650.0, 900.0, 1300.0][q]
	var dens: float = [0.5, 0.75, 1.0, 1.15][q]
	for kind in [0, 1]:
		var near_mesh := _conifer_mesh() if kind == 0 else _broadleaf_mesh()
		var far_mesh := _blob_mesh(kind)
		_add_layer(near_mesh, 9.0, near_r, 0.0, kind, dens, noise, bark, 1.0)
		_add_layer(far_mesh, 18.0, far_r, near_r - 20.0, kind, dens * 0.9, noise, bark, 1.35)
	if q >= 1:
		var grass_r: float = [0.0, 45.0, 70.0, 95.0][q]
		var gm := ShaderMaterial.new()
		gm.shader = preload("res://shaders/grass.gdshader")
		_common(gm, noise)
		gm.set_shader_parameter("normal_map", data.normal_tex)
		gm.set_shader_parameter("r_out", grass_r)
		var sp: float = [1.8, 1.6, 1.35, 1.2][q]
		gm.set_shader_parameter("spacing", sp)
		var zones := data.clear_zones()
		zones.resize(mini(zones.size(), 16))
		gm.set_shader_parameter("clear_count", zones.size())
		if zones.size() > 0:
			zones.resize(16)
			gm.set_shader_parameter("clear_zones", zones)
		var node := _grid(_grass_mesh(), sp, grass_r, gm)
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		layers.append({"node": node, "mat": gm, "spacing": sp})


func set_art(albedo: Texture2DArray, bark: Texture2D) -> void:
	for l in layers:
		var m: ShaderMaterial = l.mat
		if m.shader.resource_path.ends_with("grass.gdshader"):
			m.set_shader_parameter("use_art", albedo != null)
			if albedo != null:
				m.set_shader_parameter("layer_albedo", albedo)
		else:
			m.set_shader_parameter("use_bark", bark != null)
			if bark != null:
				m.set_shader_parameter("bark_tex", bark)


func _common(m: ShaderMaterial, noise: Texture2D) -> void:
	m.set_shader_parameter("height_map", data.height_tex)
	m.set_shader_parameter("cover_map", data.cover_tex)
	m.set_shader_parameter("noise_tex", noise)
	m.set_shader_parameter("region_size", Vector2(data.size, data.half))
	m.set_shader_parameter("sea_level", data.sea_level)


func _add_layer(mesh: Mesh, sp: float, r_out: float, r_in: float, kind: int, dens: float, noise: Texture2D, bark: Texture2D, clus: float) -> void:
	var m := ShaderMaterial.new()
	m.shader = preload("res://shaders/foliage.gdshader")
	_common(m, noise)
	m.set_shader_parameter("spacing", sp)
	m.set_shader_parameter("r_out", r_out)
	m.set_shader_parameter("r_in", r_in)
	m.set_shader_parameter("kind", float(kind))
	m.set_shader_parameter("density", dens)
	m.set_shader_parameter("cluster", clus)
	m.set_shader_parameter("tree_h", 17.0 if kind == 0 else 14.0)
	if bark != null:
		m.set_shader_parameter("bark_tex", bark)
		m.set_shader_parameter("use_bark", true)
	var node := _grid(mesh, sp, r_out, m)
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if r_in <= 0.0 and quality >= 2 else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	layers.append({"node": node, "mat": m, "spacing": sp})


func _grid(mesh: Mesh, sp: float, radius: float, mat: Material) -> MultiMeshInstance3D:
	var pts := PackedVector3Array()
	var n := int(ceil(radius / sp))
	for j in range(-n, n + 1):
		for i in range(-n, n + 1):
			var p := Vector3(i * sp, 0.0, j * sp)
			if p.length() <= radius + sp:
				pts.append(p)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = pts.size()
	for k in pts.size():
		mm.set_instance_transform(k, Transform3D(Basis.IDENTITY, pts[k]))
	var mi := MultiMeshInstance3D.new()
	mi.multimesh = mm
	mi.material_override = mat
	mi.custom_aabb = AABB(Vector3(-radius - 50.0, -200.0, -radius - 50.0), Vector3(radius * 2.0 + 100.0, 1400.0, radius * 2.0 + 100.0))
	add_child(mi)
	return mi


func update_view(cam: Camera3D, focus: Vector3) -> void:
	# Grids centre on the camera, but bias toward the helicopter in chase view.
	var c := cam.global_position.lerp(focus, 0.35)
	for l in layers:
		var sp: float = l.spacing
		var node: MultiMeshInstance3D = l.node
		node.global_position = Vector3(snappedf(c.x, sp), 0.0, snappedf(c.z, sp))
		(l.mat as ShaderMaterial).set_shader_parameter("cam_pos", cam.global_position)


# ------------------------------------------------------------------ meshes
# Unit-height plants: y from 0 to 1. Vertex colour: r = leaves (1) or bark (0), g = light.

func _conifer_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_cylinder(st, 0.022, 0.0, 0.32, 6)
	var tiers := 5
	for k in tiers:
		var y0 := 0.14 + k * 0.165
		var y1 := y0 + 0.36
		var r := 0.27 * (1.0 - k * 0.17)
		_cone(st, r, y0, y1, 9, 0.45 + 0.11 * k, 1.0, k)
	st.generate_normals()
	return st.commit()


func _broadleaf_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_cylinder(st, 0.035, 0.0, 0.5, 6)
	# Three overlapping lumpy blobs make a rounded crown.
	_blob(st, Vector3(0.0, 0.62, 0.0), Vector3(0.34, 0.3, 0.34), 7)
	_blob(st, Vector3(0.14, 0.52, 0.08), Vector3(0.22, 0.2, 0.22), 11)
	_blob(st, Vector3(-0.12, 0.56, -0.1), Vector3(0.24, 0.22, 0.24), 13)
	st.generate_normals()
	return st.commit()


func _blob_mesh(kind: int) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	if kind == 0:
		_cone(st, 0.3, 0.12, 1.0, 6, 0.5, 1.0, 0)
	else:
		_blob(st, Vector3(0.0, 0.58, 0.0), Vector3(0.38, 0.36, 0.38), 3, 0)
	st.generate_normals()
	return st.commit()


func _grass_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var blades := 7
	for b in blades:
		var a := TAU * float(b) / blades + 0.4 * sin(b * 2.3)
		var off := Vector3(cos(a), 0.0, sin(a)) * (0.06 + 0.12 * fmod(b * 0.37, 1.0))
		var side := Vector3(-sin(a), 0.0, cos(a)) * 0.035
		var lean := Vector3(cos(a), 0.0, sin(a)) * (0.12 + 0.1 * fmod(b * 0.61, 1.0))
		var h := 0.8 + 0.2 * fmod(b * 0.53, 1.0)
		st.set_color(Color(1, 0, 0))
		st.add_vertex(off - side)
		st.add_vertex(off + side)
		st.set_color(Color(1, 1, 0))
		st.add_vertex(off + lean + Vector3(0, h, 0))
	st.generate_normals()
	return st.commit()


func _cylinder(st: SurfaceTool, r: float, y0: float, y1: float, sides: int) -> void:
	for s in sides:
		var a0 := TAU * s / sides
		var a1 := TAU * (s + 1) / sides
		var p0 := Vector3(cos(a0) * r, y0, sin(a0) * r)
		var p1 := Vector3(cos(a1) * r, y0, sin(a1) * r)
		var q0 := Vector3(cos(a0) * r * 0.7, y1, sin(a0) * r * 0.7)
		var q1 := Vector3(cos(a1) * r * 0.7, y1, sin(a1) * r * 0.7)
		st.set_color(Color(0, 0.5, 0))
		st.add_vertex(p0); st.add_vertex(p1); st.add_vertex(q0)
		st.add_vertex(p1); st.add_vertex(q1); st.add_vertex(q0)


func _cone(st: SurfaceTool, r: float, y0: float, y1: float, sides: int, ao0: float, ao1: float, seed: int) -> void:
	var rim := []
	for s in sides:
		var a := TAU * s / sides + seed * 0.37
		var rr := r * (0.82 + 0.18 * fposmod(sin(s * 12.9898 + seed * 78.233) * 43758.5453, 1.0))
		var droop := -0.05 * r * fposmod(cos(s * 4.1 + seed) * 9.7, 1.0)
		rim.append(Vector3(cos(a) * rr, y0 + droop, sin(a) * rr))
	var tip := Vector3(0.0, y1, 0.0)
	var under := Vector3(0.0, y0 + (y1 - y0) * 0.18, 0.0)
	for s in sides:
		var a: Vector3 = rim[s]
		var b: Vector3 = rim[(s + 1) % sides]
		st.set_color(Color(1, ao0, 0)); st.add_vertex(a)
		st.add_vertex(b)
		st.set_color(Color(1, ao1, 0)); st.add_vertex(tip)
		# Underside, darker.
		st.set_color(Color(1, ao0 * 0.6, 0)); st.add_vertex(a)
		st.set_color(Color(1, ao0 * 0.4, 0)); st.add_vertex(under)
		st.set_color(Color(1, ao0 * 0.6, 0)); st.add_vertex(b)


func _blob(st: SurfaceTool, c: Vector3, rad: Vector3, seed: int, subdiv := 1) -> void:
	# Icosphere with a few lumps.
	var t := (1.0 + sqrt(5.0)) / 2.0
	var v := [Vector3(-1, t, 0), Vector3(1, t, 0), Vector3(-1, -t, 0), Vector3(1, -t, 0),
		Vector3(0, -1, t), Vector3(0, 1, t), Vector3(0, -1, -t), Vector3(0, 1, -t),
		Vector3(t, 0, -1), Vector3(t, 0, 1), Vector3(-t, 0, -1), Vector3(-t, 0, 1)]
	var f := [[0, 11, 5], [0, 5, 1], [0, 1, 7], [0, 7, 10], [0, 10, 11], [1, 5, 9], [5, 11, 4],
		[11, 10, 2], [10, 7, 6], [7, 1, 8], [3, 9, 4], [3, 4, 2], [3, 2, 6], [3, 6, 8], [3, 8, 9],
		[4, 9, 5], [2, 4, 11], [6, 2, 10], [8, 6, 7], [9, 8, 1]]
	for i in v.size():
		v[i] = (v[i] as Vector3).normalized()
	for _s in subdiv:
		var nf := []
		var cache := {}
		for tri in f:
			var m := []
			for e in 3:
				var a: int = tri[e]
				var b: int = tri[(e + 1) % 3]
				var key := Vector2i(mini(a, b), maxi(a, b))
				if not cache.has(key):
					v.append(((v[a] as Vector3) + (v[b] as Vector3)).normalized())
					cache[key] = v.size() - 1
				m.append(cache[key])
			nf.append([tri[0], m[0], m[2]])
			nf.append([tri[1], m[1], m[0]])
			nf.append([tri[2], m[2], m[1]])
			nf.append([m[0], m[1], m[2]])
		f = nf
	for tri in f:
		for k in [0, 2, 1]:
			var d: Vector3 = v[tri[k]]
			var lump := 1.0 + 0.16 * sin(d.x * 5.0 + seed) * sin(d.y * 4.0 + seed * 0.7) * sin(d.z * 6.0 + seed * 1.3)
			var p := c + d * rad * lump
			var ao := clampf(0.45 + 0.55 * (d.y * 0.5 + 0.5), 0.0, 1.0)
			st.set_color(Color(1, ao, 0))
			st.add_vertex(p)

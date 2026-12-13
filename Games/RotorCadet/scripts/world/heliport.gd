class_name Heliport
extends Node3D
## Pads, apron and buildings from a region layout. Uses the art pack's concrete and
## asphalt when mounted, otherwise plain materials. Buildings report their footprints so
## the rotor can hit them (obstacle_top).

var data: RegionData
var boxes: Array[AABB] = []          # building volumes for rotor strikes
var windsock: Node3D
var sock_mesh: MeshInstance3D
var concrete_mat: StandardMaterial3D
var night_lights: Array[Node3D] = []
var _noise: Texture2D


func setup(region: RegionData, art: Dictionary) -> void:
	data = region
	var lay := data.layout
	var hp: Dictionary = lay.get("heliport", {})
	var hx := float(hp.get("x", 0.0))
	var hz := float(hp.get("z", 0.0))
	var base := data.place_height("heliport", hx, hz)
	concrete_mat = StandardMaterial3D.new()
	concrete_mat.albedo_color = Color(0.62, 0.62, 0.6)
	concrete_mat.roughness = 0.85
	concrete_mat.uv1_triplanar = true
	concrete_mat.uv1_world_triplanar = true
	concrete_mat.uv1_scale = Vector3(0.25, 0.25, 0.25)
	if art.get("concrete_albedo") != null:
		concrete_mat.albedo_color = Color(1, 1, 1)
		concrete_mat.albedo_texture = art.concrete_albedo
		if art.get("concrete_normal") != null:
			concrete_mat.normal_enabled = true
			concrete_mat.normal_texture = art.concrete_normal
	else:
		concrete_mat.albedo_texture = _noise_tex(Color(0.58, 0.58, 0.56), Color(0.68, 0.67, 0.64))
	_noise = _noise_tex(Color(0.0, 0.0, 0.0), Color(1.0, 1.0, 1.0))
	# Aprons: concrete slabs around the pads and in front of the hangar (layout "aprons").
	var apron_mat := ShaderMaterial.new()
	apron_mat.shader = preload("res://shaders/apron.gdshader")
	apron_mat.set_shader_parameter("noise_tex", _noise)
	if art.get("concrete_albedo") != null:
		apron_mat.set_shader_parameter("use_tex", true)
		apron_mat.set_shader_parameter("concrete_tex", art.concrete_albedo)
		apron_mat.set_shader_parameter("concrete_nrm", art.get("concrete_normal"))
	for ap in lay.get("aprons", []):
		var apron := MeshInstance3D.new()
		var pm := PlaneMesh.new()
		pm.size = Vector2(float(ap.w), float(ap.d))
		pm.subdivide_width = 4
		pm.subdivide_depth = 4
		apron.mesh = pm
		apron.material_override = apron_mat
		apron.position = Vector3(float(ap.x), base + 0.006, float(ap.z))
		apron.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(apron)
	for p in lay.get("pads", []):
		_pad(p)
	for b in lay.get("buildings", []):
		_building(b)
	var ws: Dictionary = lay.get("windsock", {})
	if not ws.is_empty():
		_windsock(Vector3(float(ws.x), data.height_at(float(ws.x), float(ws.z)), float(ws.z)))


func _noise_tex(a: Color, b: Color) -> Texture2D:
	var nt := NoiseTexture2D.new()
	var nz := FastNoiseLite.new()
	nz.frequency = 0.05
	nz.fractal_octaves = 4
	nt.noise = nz
	nt.seamless = true
	nt.width = 256
	nt.height = 256
	var g := Gradient.new()
	g.set_color(0, a)
	g.set_color(1, b)
	nt.color_ramp = g
	nt.generate_mipmaps = true
	return nt


func _pad(p: Dictionary) -> void:
	var x := float(p.x)
	var z := float(p.z)
	var h := data.place_height(str(p.id), x, z)
	if str(p.kind) != "heliport":
		h = data.height_at(x, z)
	var size := float(p.get("size", 20.0))
	var kind := str(p.kind)
	var k := 0 if kind == "heliport" else (2 if kind == "remote" else 1)
	var mi := MeshInstance3D.new()
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://shaders/pad_paint.gdshader") if k == 1 else preload("res://shaders/pad.gdshader")
	mat.set_shader_parameter("kind", k)
	mat.set_shader_parameter("half_size", size * 0.5)
	mat.set_shader_parameter("noise_tex", _noise)
	if k == 0:
		var cyl := CylinderMesh.new()
		cyl.top_radius = size * 0.5
		cyl.bottom_radius = size * 0.5 + 0.1
		cyl.height = 0.3
		cyl.radial_segments = 48
		cyl.rings = 1
		mi.mesh = cyl
		mi.position = Vector3(x, h - 0.15 + 0.012, z)   # top 12 mm above the ground the skids rest on
	elif k == 2:
		var bx := BoxMesh.new()
		bx.size = Vector3(size, 0.5, size)
		mi.mesh = bx
		mi.position = Vector3(x, h - 0.25 + 0.012, z)
	else:
		var pl := PlaneMesh.new()
		pl.size = Vector2(size, size)
		mi.mesh = pl
		mi.position = Vector3(x, h + 0.015, z)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.material_override = mat
	mi.rotation.y = -deg_to_rad(float(p.get("heading", 0.0)))
	add_child(mi)
	# Edge lights for night.
	for li in 8:
		var a := TAU * li / 8.0
		var lp := Vector3(x + cos(a) * size * 0.55, h + 0.15, z + sin(a) * size * 0.55)
		var bulb := MeshInstance3D.new()
		var sp := SphereMesh.new()
		sp.radius = 0.08
		sp.height = 0.16
		bulb.mesh = sp
		var em := StandardMaterial3D.new()
		em.emission_enabled = true
		em.emission = Color(0.2, 1.0, 0.3)
		em.emission_energy_multiplier = 2.0
		bulb.material_override = em
		bulb.position = lp
		add_child(bulb)
		night_lights.append(bulb)


func _building(b: Dictionary) -> void:
	var x := float(b.x)
	var z := float(b.z)
	var w := float(b.w)
	var d := float(b.d)
	var h := float(b.h)
	var gy := data.place_height("heliport", x, z) if Vector2(x, z).length() < 150.0 else data.height_at(x, z)
	var root := Node3D.new()
	root.position = Vector3(x, gy, z)
	root.rotation.y = -deg_to_rad(float(b.get("heading", 0.0)))
	add_child(root)
	var kind := str(b.kind)
	var wall := StandardMaterial3D.new()
	wall.roughness = 0.8
	match kind:
		"hangar":
			wall.albedo_color = Color(0.72, 0.74, 0.76)
			wall.metallic = 0.4
			wall.roughness = 0.5
			_box(root, Vector3(w, h * 0.65, d), Vector3(0, h * 0.325, 0), wall)
			# Barrel roof: a cylinder along the hangar, flattened to an elliptic arch; its
			# lower half sits inside the walls and its end caps close the gables.
			var roof := StandardMaterial3D.new()
			roof.albedo_color = Color(0.55, 0.58, 0.6)
			roof.metallic = 0.6
			roof.roughness = 0.4
			var rc := CylinderMesh.new()
			rc.top_radius = w * 0.5 + 0.3
			rc.bottom_radius = w * 0.5 + 0.3
			rc.height = d + 0.6
			rc.radial_segments = 40
			rc.rings = 1
			var rm := MeshInstance3D.new()
			rm.mesh = rc
			rm.material_override = roof
			rm.rotation.x = PI / 2.0
			rm.scale = Vector3(1.0, 1.0, (h * 0.35) / (w * 0.5 + 0.3))
			rm.position = Vector3(0, h * 0.65, 0)
			root.add_child(rm)
			var door := StandardMaterial3D.new()
			door.albedo_color = Color(0.25, 0.27, 0.3)
			_box(root, Vector3(w * 0.8, h * 0.6, 0.2), Vector3(0, h * 0.3, -d * 0.5 - 0.05), door)
		"tower":
			wall.albedo_color = Color(0.85, 0.84, 0.8)
			_box(root, Vector3(w * 0.7, h * 0.75, d * 0.7), Vector3(0, h * 0.375, 0), wall)
			var glass := StandardMaterial3D.new()
			glass.albedo_color = Color(0.15, 0.25, 0.3)
			glass.metallic = 0.6
			glass.roughness = 0.08
			_box(root, Vector3(w, h * 0.2, d), Vector3(0, h * 0.85, 0), glass)
			_box(root, Vector3(w * 1.1, 0.3, d * 1.1), Vector3(0, h, 0), wall)
		"fuel":
			wall.albedo_color = Color(0.85, 0.2, 0.15)
			var cyl := MeshInstance3D.new()
			var cm := CylinderMesh.new()
			cm.top_radius = d * 0.5
			cm.bottom_radius = d * 0.5
			cm.height = w
			cyl.mesh = cm
			cyl.material_override = wall
			cyl.rotation.z = PI / 2.0
			cyl.position = Vector3(0, d * 0.5 + 0.4, 0)
			root.add_child(cyl)
		_:
			wall.albedo_color = Color(0.9, 0.88, 0.82)
			_box(root, Vector3(w, h, d), Vector3(0, h * 0.5, 0), wall)
			var win := StandardMaterial3D.new()
			win.albedo_color = Color(0.12, 0.18, 0.22)
			win.metallic = 0.5
			win.roughness = 0.1
			_box(root, Vector3(w * 0.9, h * 0.3, d + 0.1), Vector3(0, h * 0.55, 0), win)
	boxes.append(AABB(Vector3(x - maxf(w, d) * 0.6, gy, z - maxf(w, d) * 0.6), Vector3(maxf(w, d) * 1.2, h + 0.5, maxf(w, d) * 1.2)))


func _box(parent: Node3D, size: Vector3, pos: Vector3, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = mat
	mi.position = pos
	parent.add_child(mi)
	return mi


func _windsock(p: Vector3) -> void:
	windsock = Node3D.new()
	windsock.position = p
	add_child(windsock)
	var pole := MeshInstance3D.new()
	var pm := CylinderMesh.new()
	pm.top_radius = 0.05
	pm.bottom_radius = 0.07
	pm.height = 6.0
	pole.mesh = pm
	pole.position = Vector3(0, 3.0, 0)
	pole.material_override = StandardMaterial3D.new()
	windsock.add_child(pole)
	var sock_root := Node3D.new()
	sock_root.name = "Sock"
	sock_root.position = Vector3(0, 5.9, 0)
	windsock.add_child(sock_root)
	sock_mesh = MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 0.35
	cm.bottom_radius = 0.15
	cm.height = 2.2
	sock_mesh.mesh = cm
	var sm := StandardMaterial3D.new()
	sm.albedo_color = Color(1.0, 0.45, 0.1)
	sm.cull_mode = BaseMaterial3D.CULL_DISABLED
	sock_mesh.material_override = sm
	sock_mesh.rotation.x = PI / 2.0
	sock_mesh.position = Vector3(0, 0, 1.1)
	sock_root.add_child(sock_mesh)


## Points the sock downwind; it droops in light wind.
func update_wind(wind: Vector3, t: float) -> void:
	if windsock == null:
		return
	var s := windsock.get_node("Sock") as Node3D
	var spd := Vector2(wind.x, wind.z).length()
	if spd > 0.2:
		s.rotation.y = atan2(wind.x, wind.z)
	s.rotation.x = lerpf(1.25, 0.05, clampf(spd / 8.0, 0.0, 1.0)) + 0.05 * sin(t * 3.0)


func obstacle_top(x: float, z: float) -> float:
	var top := -INF
	for b in boxes:
		if x > b.position.x and x < b.end.x and z > b.position.z and z < b.end.z:
			top = maxf(top, b.end.y)
	return top


func set_night(on: bool) -> void:
	for l in night_lights:
		l.visible = on

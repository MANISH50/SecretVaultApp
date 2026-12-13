class_name Cockpit
extends Node3D
## The inside of the cabin as the pilot sees it: the instrument console with live gauges,
## the canopy frame, seats, floor and the cyclic stick. A pack model can bring its own
## interior and a mesh called "Screen"; the live gauges are always drawn by the game.

const PANEL_SIZE := Vector2i(760, 400)

var viewport: SubViewport
var panel: InstrumentPanel
var screen_mat: StandardMaterial3D
var live := false


func setup(build_geometry: bool, screen_node: MeshInstance3D = null) -> void:
	viewport = SubViewport.new()
	viewport.size = PANEL_SIZE
	viewport.disable_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	add_child(viewport)
	panel = InstrumentPanel.new()
	panel.size = Vector2(PANEL_SIZE)
	viewport.add_child(panel)
	screen_mat = StandardMaterial3D.new()
	screen_mat.albedo_texture = viewport.get_texture()
	screen_mat.emission_enabled = true
	screen_mat.emission_texture = viewport.get_texture()
	screen_mat.emission_energy_multiplier = 0.15
	screen_mat.roughness = 0.3
	screen_mat.metallic_specular = 0.6
	if build_geometry:
		_build()
	if screen_node != null:
		screen_node.material_override = screen_mat


## Gauges are redrawn every frame only while the pilot's view is in use.
func update_from(m: HeliModel, night: bool, in_view: bool) -> void:
	panel.m = m
	panel.night = 1.0 if night else 0.0
	screen_mat.emission_energy_multiplier = 0.9 if night else 0.15
	if in_view != live:
		live = in_view
		viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS if live else SubViewport.UPDATE_ONCE
	if live:
		panel.queue_redraw()


func _mat(c: Color, rough := 0.7, metal := 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	m.metallic = metal
	return m


func _box(size: Vector3, pos: Vector3, mat: Material, rot := Vector3.ZERO) -> MeshInstance3D:
	var b := BoxMesh.new()
	b.size = size
	var mi := MeshInstance3D.new()
	mi.mesh = b
	mi.material_override = mat
	mi.position = pos
	mi.rotation = rot
	add_child(mi)
	return mi


func _build() -> void:
	var dark := _mat(Color(0.07, 0.075, 0.08), 0.6, 0.2)
	var trim := _mat(Color(0.18, 0.19, 0.2), 0.5, 0.3)
	var seat := _mat(Color(0.12, 0.12, 0.13), 0.85)
	# Console: a pod on a pedestal between the seats, tilted towards the pilot.
	var tilt := Vector3(deg_to_rad(-28.0), 0, 0)
	var pod := Node3D.new()
	pod.position = Vector3(0.0, 0.1, -1.36)
	pod.rotation = tilt
	add_child(pod)
	var pod_box := _box(Vector3(0.56, 0.32, 0.16), Vector3(0, 0, -0.06), dark)
	pod_box.reparent(pod, false)
	var hood := _box(Vector3(0.58, 0.03, 0.14), Vector3(0, 0.17, 0.02), trim)
	hood.reparent(pod, false)
	var q := QuadMesh.new()
	q.size = Vector2(0.5, 0.5 * PANEL_SIZE.y / PANEL_SIZE.x)
	var scr := MeshInstance3D.new()
	scr.name = "Screen"
	scr.mesh = q
	scr.position = Vector3(0, 0, 0.022)
	pod.add_child(scr)
	scr.material_override = screen_mat
	_box(Vector3(0.2, 0.62, 0.18), Vector3(0, -0.28, -1.42), dark)
	# Floor, seats and the cyclic stick.
	_box(Vector3(1.2, 0.04, 1.5), Vector3(0, -0.56, -0.9), dark)
	for sx in [-0.32, 0.32]:
		_box(Vector3(0.46, 0.1, 0.46), Vector3(sx, -0.33, -0.55), seat)
		_box(Vector3(0.46, 0.62, 0.1), Vector3(sx, -0.02, -0.3), seat, Vector3(0.14, 0, 0))
	_box(Vector3(0.03, 0.5, 0.03), Vector3(0.3, -0.32, -0.88), trim, Vector3(-0.12, 0, 0))
	# Canopy frame: the door posts and roof frame around the bubble, plus a centre strip.
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var hoop: Array = []
	for i in 23:
		var th := deg_to_rad(lerpf(-112.0, 112.0, i / 22.0))
		hoop.append(Vector3(0.69 * sin(th), 0.25 + 0.74 * cos(th), -1.02))
	_tube(st, hoop, 0.022)
	var center: Array = []
	for i in 13:
		var z := lerpf(-1.02, -1.8, i / 12.0)
		var f := sqrt(maxf(0.0, 1.0 - pow((z + 0.95) / 0.9, 2.0)))
		center.append(Vector3(0.0, 0.25 + 0.74 * f, z))
	_tube(st, center, 0.016)
	var back_hoop: Array = []
	for i in 19:
		var th := deg_to_rad(lerpf(-100.0, 100.0, i / 18.0))
		back_hoop.append(Vector3(0.72 * sin(th), 0.25 + 0.72 * cos(th), -0.12))
	_tube(st, back_hoop, 0.03)
	st.generate_normals()
	var frame := MeshInstance3D.new()
	frame.mesh = st.commit()
	frame.material_override = _mat(Color(0.16, 0.16, 0.17), 0.45, 0.4)
	add_child(frame)


## Adds a round tube along a line of points to the SurfaceTool.
static func _tube(st: SurfaceTool, pts: Array, r: float, sides := 8) -> void:
	var rings: Array = []
	for i in pts.size():
		var p: Vector3 = pts[i]
		var a: Vector3 = pts[maxi(i - 1, 0)]
		var b: Vector3 = pts[mini(i + 1, pts.size() - 1)]
		var t := (b - a).normalized()
		var n := t.cross(Vector3.UP)
		if n.length() < 0.1:
			n = t.cross(Vector3.RIGHT)
		n = n.normalized()
		var bn := t.cross(n).normalized()
		var ring: Array = []
		for k in sides:
			var ang := TAU * k / sides
			ring.append(p + (n * cos(ang) + bn * sin(ang)) * r)
		rings.append(ring)
	for i in rings.size() - 1:
		for k in sides:
			var k2 := (k + 1) % sides
			var a0: Vector3 = rings[i][k]
			var a1: Vector3 = rings[i][k2]
			var b0: Vector3 = rings[i + 1][k]
			var b1: Vector3 = rings[i + 1][k2]
			st.add_vertex(a0)
			st.add_vertex(b0)
			st.add_vertex(a1)
			st.add_vertex(a1)
			st.add_vertex(b0)
			st.add_vertex(b1)

class_name HeliVisual
extends Node3D
## What the helicopter looks like: the detailed model from the art pack when it is on the
## phone (dlc/core/heli/<id>.gltf, materials assigned here because packs carry no code), or a
## simple built-in model. Spins and flaps the rotors from the flight model, blurs them at
## speed, and runs the navigation, anti-collision and landing lights.
##
## Model parts (by node name in the GLB): Body*, Glass*, Interior*, RotorHead, Blade*,
## TailRotor, TailBlade*, Skid*. Material names pick the look: paint, glass, metal, dark,
## interior, rubber, panel.

var spec: Dictionary = {}
var body: Node3D
var rotor_head: Node3D          # tilts with the tip-path plane
var rotor_spin: Node3D          # turns with the rotor
var blades: Array[Node3D] = []
var tail_spin: Node3D
var disc: MeshInstance3D
var disc_mat: ShaderMaterial
var tail_disc: MeshInstance3D
var interior: Node3D
var paint := Color(0.93, 0.68, 0.16)
var nav_lights: Array[OmniLight3D] = []
var beacon: OmniLight3D
var beacon_mesh: MeshInstance3D
var landing_light: SpotLight3D
var from_pack := false
var _azimuth := 0.0
var _tail_az := 0.0
var _t := 0.0
var quality := 2
var hub := Vector3(0, 1.85, -0.08)
var R := 3.85
var tail_pos := Vector3(0, 0.55, 5.35)
var tail_r := 0.54
var cockpit_view := false
var cockpit: Cockpit
var _glass: Array[StandardMaterial3D] = []


func setup(p_spec: Dictionary, q: int) -> void:
	spec = p_spec
	quality = q
	var rot: Dictionary = spec.get("rotor", {})
	R = float(rot.get("radius", 3.85))
	hub = HeliModel._v3(rot.get("hub"), hub)
	var tr: Dictionary = spec.get("tail_rotor", {})
	tail_pos = HeliModel._v3(tr.get("pos"), tail_pos)
	tail_r = float(tr.get("radius", 0.54))
	var pc = spec.get("visual", {}).get("paint")
	if pc is Array:
		paint = Color(pc[0], pc[1], pc[2])
	var path := str(spec.get("visual", {}).get("model", ""))
	if path != "" and ResourceLoader.exists(path):
		var ps = load(path)
		if ps is PackedScene:
			var inst: Node3D = ps.instantiate()
			if _no_scripts(inst):
				_use_model(inst)
				from_pack = true
			else:
				inst.free()
	if not from_pack:
		_build_simple()
	_build_rotor_fx()
	_build_lights()


## Packs may only carry data: refuse a model that has any script attached.
static func _no_scripts(n: Node) -> bool:
	if n.get_script() != null:
		return false
	for c in n.get_children():
		if not _no_scripts(c):
			return false
	return true


# ------------------------------------------------------------------ materials

func mat_paint() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = paint
	m.metallic = 0.15
	m.roughness = 0.32
	m.clearcoat_enabled = quality >= 2
	m.clearcoat = 0.6
	m.clearcoat_roughness = 0.12
	return m


func mat_glass() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.12, 0.16, 0.18, 0.32)
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.metallic = 0.0
	m.roughness = 0.04
	m.metallic_specular = 0.8
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	_glass.append(m)
	return m


func mat_plain(c: Color, rough := 0.5, metal := 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	m.metallic = metal
	return m


func _material_for(name: String, old: Material) -> Material:
	var n := name.to_lower()
	var tex: Texture2D = null
	var nrm: Texture2D = null
	var orm: Texture2D = null
	if old is BaseMaterial3D:
		tex = (old as BaseMaterial3D).albedo_texture
		nrm = (old as BaseMaterial3D).normal_texture
		orm = (old as BaseMaterial3D).orm_texture if old is ORMMaterial3D else null
	var m: StandardMaterial3D
	if n.begins_with("paint"):
		m = mat_paint()
	elif n.begins_with("glass"):
		return mat_glass()
	elif n.begins_with("dark"):
		m = mat_plain(Color(0.09, 0.09, 0.1), 0.55, 0.3)
	elif n.begins_with("metal"):
		m = mat_plain(Color(0.62, 0.63, 0.65), 0.35, 0.85)
	elif n.begins_with("rubber"):
		m = mat_plain(Color(0.05, 0.05, 0.05), 0.85)
	elif n.begins_with("interior"):
		m = mat_plain(Color(0.2, 0.2, 0.22), 0.8)
	elif n.begins_with("panel"):
		m = mat_plain(Color(0.08, 0.08, 0.09), 0.6)
	elif n.begins_with("rotor"):
		m = mat_plain(Color(0.12, 0.12, 0.13), 0.45, 0.3)
	else:
		m = mat_plain(Color(0.14, 0.14, 0.15), 0.6, 0.2)
	if tex != null:
		m.albedo_texture = tex
		if n.begins_with("paint"):
			# The baked texture holds dirt and ambient occlusion in grey: tint it.
			m.albedo_color = paint
	if nrm != null:
		m.normal_enabled = true
		m.normal_texture = nrm
	return m


func _use_model(inst: Node3D) -> void:
	body = Node3D.new()
	body.name = "Body"
	add_child(body)
	body.add_child(inst)
	for mi in inst.find_children("*", "MeshInstance3D", true, false):
		var m3 := mi as MeshInstance3D
		for s in m3.mesh.get_surface_count():
			var old := m3.mesh.surface_get_material(s)
			var nm: String = old.resource_name if old != null else String(m3.name)
			m3.set_surface_override_material(s, _material_for(nm, old))
	# Rotors are separate parts so they can turn.
	var head := inst.find_child("RotorHead", true, false) as Node3D
	rotor_head = Node3D.new()
	rotor_head.position = hub
	add_child(rotor_head)
	rotor_spin = Node3D.new()
	rotor_head.add_child(rotor_spin)
	if head != null:
		var xf := head.global_transform
		head.get_parent().remove_child(head)
		rotor_spin.add_child(head)
		head.transform = Transform3D(xf.basis, xf.origin - hub)
		for b in head.find_children("Blade*", "Node3D", true, false):
			blades.append(b)
	var tr := inst.find_child("TailRotor", true, false) as Node3D
	tail_spin = Node3D.new()
	tail_spin.position = tail_pos
	add_child(tail_spin)
	if tr != null:
		var xf2 := tr.global_transform
		tr.get_parent().remove_child(tr)
		tail_spin.add_child(tr)
		tr.transform = Transform3D(xf2.basis, xf2.origin - tail_pos)
	interior = inst.find_child("Interior", true, false) as Node3D
	cockpit = Cockpit.new()
	body.add_child(cockpit)
	cockpit.setup(interior == null, inst.find_child("Screen", true, false) as MeshInstance3D)


# ------------------------------------------------------------------ built-in model

func _mesh(m: Mesh, mat: Material, pos: Vector3, rot := Vector3.ZERO, scl := Vector3.ONE, parent: Node3D = null) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = m
	mi.material_override = mat
	mi.position = pos
	mi.rotation = rot
	mi.scale = scl
	(parent if parent != null else body).add_child(mi)
	return mi


func _build_simple() -> void:
	body = Node3D.new()
	body.name = "Body"
	add_child(body)
	var pm := mat_paint()
	var metal := mat_plain(Color(0.6, 0.61, 0.63), 0.35, 0.8)
	# Cabin: a rounded bubble with a painted lower half.
	var cab := SphereMesh.new()
	cab.radius = 0.85
	cab.height = 1.7
	cab.radial_segments = 24
	cab.rings = 12
	_mesh(cab, mat_glass(), Vector3(0, 0.25, -0.95), Vector3.ZERO, Vector3(0.82, 0.88, 1.05))
	var low := SphereMesh.new()
	low.radius = 0.86
	low.height = 1.0
	low.is_hemisphere = true
	low.radial_segments = 24
	low.rings = 8
	_mesh(low, pm, Vector3(0, 0.05, -0.85), Vector3(PI, 0, 0), Vector3(0.84, 0.9, 1.15))
	# Engine deck and mast fairing.
	var deck := BoxMesh.new()
	deck.size = Vector3(0.9, 0.75, 1.5)
	_mesh(deck, pm, Vector3(0, 0.35, 0.45))
	var mastf := CylinderMesh.new()
	mastf.top_radius = 0.12
	mastf.bottom_radius = 0.28
	mastf.height = 0.9
	_mesh(mastf, metal, Vector3(0, 1.2, -0.05))
	var mast := CylinderMesh.new()
	mast.top_radius = 0.05
	mast.bottom_radius = 0.06
	mast.height = 0.5
	_mesh(mast, metal, Vector3(0, 1.65, -0.08))
	# Tail boom, fin and stabiliser.
	var boom := CylinderMesh.new()
	boom.top_radius = 0.08
	boom.bottom_radius = 0.17
	boom.height = 4.6
	_mesh(boom, pm, Vector3(0, 0.45, 2.9), Vector3(-PI / 2 - 0.02, 0, 0))
	var fin := BoxMesh.new()
	fin.size = Vector3(0.05, 1.1, 0.55)
	_mesh(fin, pm, Vector3(0, 0.75, 5.15), Vector3(-0.35, 0, 0))
	var stab := BoxMesh.new()
	stab.size = Vector3(0.9, 0.04, 0.4)
	_mesh(stab, pm, Vector3(0, 0.15, 4.6))
	var guard := CylinderMesh.new()
	guard.top_radius = 0.02
	guard.bottom_radius = 0.02
	guard.height = 0.7
	_mesh(guard, metal, Vector3(0, -0.05, 5.4), Vector3(0.5, 0, 0))
	# Skids and struts.
	var tw := float(spec.get("skids", {}).get("track", 1.9)) * 0.5
	var yb := float(spec.get("skids", {}).get("bottom", -1.08))
	for sx in [-1.0, 1.0]:
		var skid := CylinderMesh.new()
		skid.top_radius = 0.035
		skid.bottom_radius = 0.035
		skid.height = 2.5
		_mesh(skid, metal, Vector3(sx * tw, yb + 0.035, -0.15), Vector3(PI / 2, 0, 0))
		for zz in [-0.75, 0.55]:
			var strut := CylinderMesh.new()
			strut.top_radius = 0.03
			strut.bottom_radius = 0.035
			strut.height = 1.15
			_mesh(strut, metal, Vector3(sx * tw * 0.72, yb + 0.55, zz), Vector3(0, 0, sx * 0.42))
	# The cabin inside: console with live gauges, seats, canopy frame.
	cockpit = Cockpit.new()
	body.add_child(cockpit)
	cockpit.setup(true)
	interior = cockpit
	# Rotor head and blades.
	rotor_head = Node3D.new()
	rotor_head.position = hub
	add_child(rotor_head)
	rotor_spin = Node3D.new()
	rotor_head.add_child(rotor_spin)
	var hubm := CylinderMesh.new()
	hubm.top_radius = 0.12
	hubm.bottom_radius = 0.12
	hubm.height = 0.12
	_mesh(hubm, metal, Vector3.ZERO, Vector3.ZERO, Vector3.ONE, rotor_spin)
	var bl := BoxMesh.new()
	bl.size = Vector3(R - 0.15, 0.03, 0.18)
	var blade_m := mat_plain(Color(0.1, 0.1, 0.11), 0.4, 0.35)
	for k in 2:
		var b := Node3D.new()
		b.rotation.y = PI * k
		rotor_spin.add_child(b)
		var mi := _mesh(bl, blade_m, Vector3((R - 0.15) * 0.5 + 0.15, 0, 0), Vector3.ZERO, Vector3.ONE, b)
		mi.name = "BladeMesh"
		blades.append(b)
	tail_spin = Node3D.new()
	tail_spin.position = tail_pos + Vector3(0.12, 0, 0)
	add_child(tail_spin)
	var tbl := BoxMesh.new()
	tbl.size = Vector3(0.02, tail_r * 2.0, 0.09)
	_mesh(tbl, blade_m, Vector3.ZERO, Vector3.ZERO, Vector3.ONE, tail_spin)


func _build_rotor_fx() -> void:
	disc_mat = ShaderMaterial.new()
	disc_mat.shader = preload("res://shaders/rotor_disc.gdshader")
	disc = MeshInstance3D.new()
	var q := QuadMesh.new()
	q.size = Vector2(R * 2.04, R * 2.04)
	q.orientation = PlaneMesh.FACE_Y
	disc.mesh = q
	disc.material_override = disc_mat
	disc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	disc.position = Vector3(0, 0.02, 0)
	rotor_head.add_child(disc)
	tail_disc = MeshInstance3D.new()
	var tq := QuadMesh.new()
	tq.size = Vector2(tail_r * 2.05, tail_r * 2.05)
	tq.orientation = PlaneMesh.FACE_X
	tail_disc.mesh = tq
	var tm := ShaderMaterial.new()
	tm.shader = disc_mat.shader
	tm.set_shader_parameter("blades", 2.0)
	tm.set_shader_parameter("tint", Color(0.15, 0.15, 0.15))
	tail_disc.material_override = tm
	tail_disc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	tail_spin.add_child(tail_disc)


func _build_lights() -> void:
	var span := 0.9
	for side in [-1.0, 1.0]:
		var l := OmniLight3D.new()
		l.light_color = Color(1.0, 0.1, 0.1) if side < 0.0 else Color(0.1, 1.0, 0.2)
		l.light_energy = 0.0
		l.omni_range = 2.5
		l.position = Vector3(side * span, 0.6, 0.3)
		l.shadow_enabled = false
		add_child(l)
		nav_lights.append(l)
	beacon = OmniLight3D.new()
	beacon.light_color = Color(1.0, 0.1, 0.05)
	beacon.omni_range = 6.0
	beacon.light_energy = 0.0
	beacon.position = Vector3(0, 0.95, 0.9)
	add_child(beacon)
	var bm := SphereMesh.new()
	bm.radius = 0.06
	bm.height = 0.12
	var emat := StandardMaterial3D.new()
	emat.emission_enabled = true
	emat.emission = Color(1.0, 0.1, 0.05)
	emat.albedo_color = Color(0.4, 0.05, 0.05)
	beacon_mesh = MeshInstance3D.new()
	beacon_mesh.mesh = bm
	beacon_mesh.material_override = emat
	beacon_mesh.position = beacon.position
	add_child(beacon_mesh)
	landing_light = SpotLight3D.new()
	landing_light.position = Vector3(0, -0.45, -1.4)
	landing_light.rotation = Vector3(deg_to_rad(-38.0), 0, 0)
	landing_light.spot_range = 120.0
	landing_light.spot_angle = 22.0
	landing_light.light_energy = 0.0
	landing_light.shadow_enabled = false
	add_child(landing_light)


## Called every frame with the flight model.
func update_from(m: HeliModel, dt: float, night: bool) -> void:
	_t += dt
	global_transform = Transform3D(m.basis, m.pos)
	var omega := m.omega0 * m.nr
	_azimuth = fmod(_azimuth + omega * dt * m.rotor_dir, TAU)
	_tail_az = fmod(_tail_az + omega * m.tr_gear * dt, TAU)
	# Tip-path plane tilt and coning.
	rotor_head.rotation = Vector3(-m.a1, 0.0, -m.b1)
	var cone := clampf(m.thrust / maxf(m.mass * 9.81, 1.0), 0.0, 2.0) * 0.045 * clampf(m.nr, 0.0, 1.2)
	# At speed the eye sees a blur, not blades: fade blades into the disc.
	var blur := smoothstep(0.25, 0.75, m.nr)
	rotor_spin.rotation.y = _azimuth
	for b in blades:
		b.rotation.z = cone
		b.visible = blur < 0.98 or cockpit_view
	if disc_mat:
		disc_mat.set_shader_parameter("spin", _azimuth)
		disc_mat.set_shader_parameter("opacity", blur * (0.35 if cockpit_view else 0.55))
		disc_mat.set_shader_parameter("cone", cone)
	tail_spin.rotation.x = _tail_az
	if tail_disc:
		(tail_disc.material_override as ShaderMaterial).set_shader_parameter("opacity", blur * 0.6)
	# Lights.
	var on := m.nr > 0.2 or m.engine_on
	for l in nav_lights:
		l.light_energy = (1.2 if night else 0.3) if on else 0.0
	var flash := fmod(_t, 1.2) < 0.08
	beacon.light_energy = (3.0 if night else 1.0) if on and flash else 0.0
	beacon_mesh.visible = on and flash
	landing_light.light_energy = 8.0 if night and on else 0.0
	if cockpit:
		cockpit.update_from(m, night, cockpit_view)
	for g in _glass:
		g.albedo_color.a = 0.1 if cockpit_view else 0.32

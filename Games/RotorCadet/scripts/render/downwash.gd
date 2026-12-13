class_name Downwash
extends Node3D
## Rotor wash where it meets the ground or water: dust, grass bits or spray thrown out in a
## ring, and the global "rotor_wash" value that bends grass and trees and ripples water.

var dust: GPUParticles3D
var dust_mat: ParticleProcessMaterial
var draw_mat: StandardMaterial3D
var quality := 2
var strength := 0.0


func setup(q: int) -> void:
	quality = q
	dust = GPUParticles3D.new()
	dust.amount = [60, 120, 220, 340][clampi(q, 0, 3)]
	dust.lifetime = 2.2
	dust.local_coords = false
	dust.fixed_fps = 30
	dust.visibility_aabb = AABB(Vector3(-40, -5, -40), Vector3(80, 30, 80))
	dust_mat = ParticleProcessMaterial.new()
	dust_mat.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_RING
	dust_mat.emission_ring_axis = Vector3.UP
	dust_mat.emission_ring_radius = 4.0
	dust_mat.emission_ring_inner_radius = 1.5
	dust_mat.emission_ring_height = 0.2
	dust_mat.direction = Vector3(0, 0.25, 0)
	dust_mat.spread = 180.0
	dust_mat.flatness = 0.8
	dust_mat.initial_velocity_min = 3.0
	dust_mat.initial_velocity_max = 9.0
	dust_mat.radial_velocity_min = 4.0
	dust_mat.radial_velocity_max = 10.0
	dust_mat.gravity = Vector3(0, -1.2, 0)
	dust_mat.damping_min = 1.5
	dust_mat.damping_max = 3.0
	dust_mat.scale_min = 0.8
	dust_mat.scale_max = 2.2
	var curve := Curve.new()
	curve.add_point(Vector2(0, 0.4))
	curve.add_point(Vector2(0.3, 1.0))
	curve.add_point(Vector2(1, 1.6))
	var ct := CurveTexture.new()
	ct.curve = curve
	dust_mat.scale_curve = ct
	var grad := Gradient.new()
	grad.set_color(0, Color(1, 1, 1, 0.0))
	grad.add_point(0.15, Color(1, 1, 1, 0.55))
	grad.set_color(grad.get_point_count() - 1, Color(1, 1, 1, 0.0))
	var gt := GradientTexture1D.new()
	gt.gradient = grad
	dust_mat.color_ramp = gt
	dust.process_material = dust_mat
	var q2 := QuadMesh.new()
	q2.size = Vector2(1.6, 1.6)
	draw_mat = StandardMaterial3D.new()
	draw_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	draw_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	draw_mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	draw_mat.vertex_color_use_as_albedo = true
	draw_mat.albedo_texture = _puff_texture()
	draw_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	q2.material = draw_mat
	dust.draw_pass_1 = q2
	dust.emitting = false
	add_child(dust)


static func _puff_texture() -> Texture2D:
	var n := 64
	var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
	var nz := FastNoiseLite.new()
	nz.frequency = 0.09
	for j in n:
		for i in n:
			var p := Vector2(i + 0.5, j + 0.5) / n * 2.0 - Vector2.ONE
			var r := p.length()
			var a := clampf(1.0 - r, 0.0, 1.0)
			a = a * a * (0.6 + 0.4 * (nz.get_noise_2d(i, j) * 0.5 + 0.5))
			img.set_pixel(i, j, Color(1, 1, 1, a))
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


## hub: rotor hub world position; surface: the ground/water height below it;
## kind: "grass", "dirt", "sand", "gravel", "water"; thrust_frac: thrust / weight.
func update_wash(hub: Vector3, surface: float, kind: String, thrust_frac: float, rotor_r: float, nr: float) -> void:
	var hgt := hub.y - surface
	# The wake reaches the ground with real force below about two rotor diameters.
	var k := clampf(1.0 - (hgt - rotor_r * 0.6) / (rotor_r * 4.0), 0.0, 1.0) * clampf(thrust_frac, 0.0, 1.5) * clampf(nr, 0.0, 1.0)
	strength = lerpf(strength, k, 0.15)
	RenderingServer.global_shader_parameter_set("rotor_wash", Vector4(hub.x, surface, hub.z, strength))
	var col := Color(0.62, 0.55, 0.42)
	match kind:
		"water":
			col = Color(0.92, 0.95, 0.97)
		"grass":
			col = Color(0.55, 0.58, 0.42)
		"sand":
			col = Color(0.85, 0.77, 0.6)
		"gravel":
			col = Color(0.62, 0.6, 0.55)
	draw_mat.albedo_color = col
	dust.global_position = Vector3(hub.x, surface + 0.3, hub.z)
	dust_mat.emission_ring_radius = rotor_r * 1.05
	dust_mat.emission_ring_inner_radius = rotor_r * 0.4
	var amount := strength * float({"grass": 0.35, "concrete": 0.18}.get(kind, 1.0))
	dust.emitting = amount > 0.08
	dust.amount_ratio = clampf(amount, 0.0, 1.0)
	dust.speed_scale = 0.7 + 0.5 * strength

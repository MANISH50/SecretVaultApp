class_name SkyRig
extends Node3D
## Sun, sky, fog and exposure for a time of day and weather, set up for the chosen
## graphics level (shadow cascades, glow, radiance size).

var env: Environment
var world_env: WorldEnvironment
var sun: DirectionalLight3D
var sky_mat: ShaderMaterial
var hour := 10.5
var weather := "clear"           # clear, cloudy, overcast, rain
var lat := 46.0
var sun_azimuth_noon := 180.0
var quality := 2
var wind_dir := Vector2(1, 0)


func setup(q: int, layout_sky: Dictionary) -> void:
	quality = q
	lat = float(layout_sky.get("lat", 46.0))
	sun_azimuth_noon = float(layout_sky.get("sun_azimuth", 180.0))
	sky_mat = ShaderMaterial.new()
	sky_mat.shader = preload("res://shaders/sky.gdshader")
	var cn := NoiseTexture2D.new()
	var nz := FastNoiseLite.new()
	nz.noise_type = FastNoiseLite.TYPE_PERLIN
	nz.frequency = 0.008
	nz.fractal_type = FastNoiseLite.FRACTAL_FBM
	nz.fractal_octaves = 5
	nz.seed = 3
	cn.noise = nz
	cn.width = 512
	cn.height = 512
	cn.seamless = true
	cn.normalize = true
	cn.generate_mipmaps = true
	sky_mat.set_shader_parameter("cloud_noise", cn)
	var sky := Sky.new()
	sky.sky_material = sky_mat
	sky.process_mode = Sky.PROCESS_MODE_INCREMENTAL
	sky.radiance_size = Sky.RADIANCE_SIZE_128 if q <= 1 else Sky.RADIANCE_SIZE_256
	env = Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.ambient_light_sky_contribution = 1.0
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.tonemap_exposure = 1.0
	env.tonemap_white = 6.0
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	env.fog_density = 0.00012
	env.fog_aerial_perspective = 0.85
	env.fog_sky_affect = 0.0
	env.fog_sun_scatter = 0.15
	env.glow_enabled = q >= 1
	env.glow_intensity = 0.35
	env.glow_strength = 0.9
	env.glow_bloom = 0.04
	env.glow_hdr_threshold = 1.2
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SOFTLIGHT
	env.adjustment_enabled = true
	env.adjustment_saturation = 1.06
	env.adjustment_contrast = 1.04
	world_env = WorldEnvironment.new()
	world_env.environment = env
	add_child(world_env)
	sun = DirectionalLight3D.new()
	sun.shadow_enabled = q >= 1
	sun.directional_shadow_mode = [DirectionalLight3D.SHADOW_ORTHOGONAL, DirectionalLight3D.SHADOW_ORTHOGONAL,
		DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS, DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS][clampi(q, 0, 3)]
	sun.directional_shadow_max_distance = [60.0, 160.0, 400.0, 900.0][clampi(q, 0, 3)]
	sun.directional_shadow_split_1 = 0.08
	sun.directional_shadow_split_2 = 0.25
	sun.directional_shadow_split_3 = 0.55
	sun.directional_shadow_blend_splits = q >= 3
	sun.shadow_bias = 0.1
	sun.shadow_normal_bias = 1.8
	sun.light_angular_distance = 0.5
	sun.sky_mode = DirectionalLight3D.SKY_MODE_LIGHT_AND_SKY
	add_child(sun)
	set_time(hour, weather)


## Sun direction from the time of day (a simple solar path at the region's latitude).
func sun_direction(h: float) -> Vector3:
	var dec := deg_to_rad(15.0)                          # early summer
	var ha := deg_to_rad((h - 12.0) * 15.0)
	var la := deg_to_rad(lat)
	var el := asin(sin(la) * sin(dec) + cos(la) * cos(dec) * cos(ha))
	var az := atan2(sin(ha), cos(ha) * sin(la) - tan(dec) * cos(la))   # 0 = south, + = west
	var a := deg_to_rad(sun_azimuth_noon) + az
	# Compass: 0 = north (-z), 90 = east (+x).
	var horiz := Vector3(sin(a), 0.0, -cos(a))
	return (horiz * cos(el) + Vector3.UP * sin(el)).normalized()


func set_time(h: float, w: String) -> void:
	hour = h
	weather = w
	var d := sun_direction(h)
	var night := d.y < -0.05
	var light_dir := d
	if night:
		# Moonlight: a dim, cool light from high in the opposite sky.
		light_dir = Vector3(-d.x, absf(d.y) * 0.6 + 0.35, -d.z).normalized()
	sun.look_at_from_position(Vector3.ZERO, -light_dir, Vector3.UP if absf(light_dir.y) < 0.99 else Vector3.FORWARD)
	var cover := {"clear": 0.32, "cloudy": 0.55, "overcast": 0.82, "rain": 0.9}.get(w, 0.35) as float
	sky_mat.set_shader_parameter("coverage", cover)
	sky_mat.set_shader_parameter("cirrus", 0.6 if w == "clear" else 0.2)
	sky_mat.set_shader_parameter("haze", 1.0 + cover * 1.5)
	# Sunlight through the air: reddens and dims near the horizon.
	var am := 1.0 / maxf(d.y + 0.50572 * pow(maxf(96.07995 - rad_to_deg(acos(clampf(d.y, -1.0, 1.0))), 0.1), -1.6364), 0.01)
	var tr := Vector3(exp(-5.8e-6 * 8000.0 * am - 21e-6 * 1200.0 * 1.1 * am),
		exp(-13.5e-6 * 8000.0 * am - 21e-6 * 1200.0 * 1.1 * am),
		exp(-33.1e-6 * 8000.0 * am - 21e-6 * 1200.0 * 1.1 * am))
	var shade := 1.0 - cover * 0.75
	if night:
		sun.light_color = Color(0.55, 0.65, 0.9)
		sun.light_energy = 0.12
		sky_mat.set_shader_parameter("stars", clampf(-d.y * 6.0, 0.0, 1.0) * (1.0 - cover))
		env.tonemap_exposure = 1.9
	else:
		var tm := maxf(tr.x, maxf(tr.y, tr.z))
		sun.light_color = Color(tr.x / tm, tr.y / tm, tr.z / tm)
		sun.light_energy = 2.4 * clampf(tm * 1.4, 0.0, 1.0) * smoothstep(-0.05, 0.12, d.y) * shade
		sky_mat.set_shader_parameter("stars", 0.0)
		env.tonemap_exposure = lerpf(1.6, 1.0, smoothstep(0.0, 0.4, d.y))
	sun.shadow_opacity = clampf(1.0 - cover * 0.8, 0.15, 1.0)
	env.fog_density = 0.00010 + cover * 0.00022 + (0.0006 if w == "rain" else 0.0)
	env.ambient_light_energy = 1.0 + cover * 0.4


func set_wind(dir: Vector2, speed: float) -> void:
	wind_dir = dir
	sky_mat.set_shader_parameter("cloud_wind", dir * maxf(speed, 1.0))

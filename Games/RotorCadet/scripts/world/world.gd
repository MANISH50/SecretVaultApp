class_name World
extends Node3D
## A region ready to fly in: ground data, terrain, water, trees and grass, sky, heliport.
## Also the "ground" object the flight model asks about heights, water and obstacles.

var data: RegionData
var terrain: TerrainRenderer
var water: WaterRenderer
var veg: Vegetation
var sky: SkyRig
var port: Heliport
var quality := 2
var art := {}                 # textures from the Core art pack (empty = built-in look)
var wind := Vector3.ZERO      # steady wind, world m/s (the way the air moves)


func build(region_id: String, q: int, hour: float, weather: String) -> void:
	quality = clampi(q, 0, 3)
	data = RegionData.load_region(region_id)
	art = ArtPack.textures()
	sky = SkyRig.new()
	add_child(sky)
	sky.setup(quality, data.layout.get("sky", {}))
	sky.set_time(hour, weather)
	terrain = TerrainRenderer.new()
	add_child(terrain)
	terrain.setup(data, quality)
	terrain.set_art(art.get("terrain_albedo"), art.get("terrain_nrah"))
	water = WaterRenderer.new()
	add_child(water)
	water.setup(data, quality, terrain.noise_tex)
	veg = Vegetation.new()
	add_child(veg)
	veg.setup(data, quality, terrain.noise_tex, art.get("bark_albedo"))
	veg.set_art(art.get("terrain_albedo"), art.get("bark_albedo"))
	port = Heliport.new()
	add_child(port)
	port.setup(data, art)
	port.set_night(sky.sun.light_energy < 0.3)


func set_wind(w: Vector3) -> void:
	wind = w
	var spd := Vector2(w.x, w.z).length()
	var dir := Vector2(w.x, w.z).normalized() if spd > 0.01 else Vector2(1, 0)
	RenderingServer.global_shader_parameter_set("wind_vec", Vector4(dir.x, dir.y, spd, 0.0))
	sky.set_wind(dir, spd)


func update_view(cam: Camera3D, focus: Vector3, t: float) -> void:
	terrain.update_view(cam)
	water.update_view(cam)
	veg.update_view(cam, focus)
	port.update_wind(wind, t)


# ---------------------------------------------------------------- ground interface

func height_at(x: float, z: float) -> float:
	return data.height_at(x, z)


func normal_at(x: float, z: float) -> Vector3:
	return data.normal_at(x, z)


func water_at(x: float, z: float) -> float:
	return data.water_at(x, z)


func obstacle_at(x: float, z: float) -> float:
	return maxf(data.obstacle_at(x, z), port.obstacle_top(x, z) if port else -INF)


func surface_kind(x: float, z: float) -> String:
	return data.surface_kind(x, z)


## Where a start spot is: position (skids on the ground or in the air) and heading.
func spot(spot_id: String) -> Dictionary:
	var s: Dictionary = data.layout.get("spots", {}).get(spot_id, {})
	if s.is_empty():
		var p := data.pad(spot_id)
		if p.is_empty():
			return {"x": 0.0, "z": 0.0, "heading": 0.0, "air": false}
		return {"x": float(p.x), "z": float(p.z), "heading": float(p.get("heading", 0.0)), "air": false}
	return s

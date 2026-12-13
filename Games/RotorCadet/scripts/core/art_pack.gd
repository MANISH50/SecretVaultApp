class_name ArtPack
extends RefCounted
## Finds the art that comes in the Core art pack (downloaded, not in the APK). The Standard
## and HD versions of the pack use the same file names, so this works with either.
## Everything here is optional: the game has a built-in look for when it is missing.

const TERRAIN_ALBEDO := "res://dlc/core/terrain/layers_albedo.png"
const TERRAIN_NRAH := "res://dlc/core/terrain/layers_nrah.png"
const BARK := "res://dlc/core/props/bark_albedo.png"
const CONCRETE := "res://dlc/core/props/concrete_albedo.png"
const CONCRETE_N := "res://dlc/core/props/concrete_normal.png"
const ASPHALT := "res://dlc/core/props/asphalt_albedo.png"


static func available() -> bool:
	return ResourceLoader.exists(TERRAIN_ALBEDO)


static func _res(path: String) -> Resource:
	if ResourceLoader.exists(path):
		return load(path)
	return null


static func textures() -> Dictionary:
	var d := {}
	if not available():
		return d
	d["terrain_albedo"] = _res(TERRAIN_ALBEDO) as Texture2DArray
	d["terrain_nrah"] = _res(TERRAIN_NRAH) as Texture2DArray
	d["bark_albedo"] = _res(BARK) as Texture2D
	d["concrete_albedo"] = _res(CONCRETE) as Texture2D
	d["concrete_normal"] = _res(CONCRETE_N) as Texture2D
	d["asphalt_albedo"] = _res(ASPHALT) as Texture2D
	return d

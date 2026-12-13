class_name RegionData
extends RefCounted
## The ground of a region: heights, normals and ground cover baked by tools/bake_region.py,
## plus the layout (pads, ponds, buildings). Answers the flight model's questions
## (height_at, normal_at, water_at, obstacle_at) and gives the shaders their textures.
##
## Heights are float16 samples at cell centres: sample (i, j) sits at
## x = (i + 0.5) * cell - half, z = (j + 0.5) * cell - half. Lookups are bilinear, exactly
## like the GPU's filtered lookup of the same data, so what you see is what you land on.

var id := ""
var layout := {}
var meta := {}
var n := 1024
var size := 6144.0
var cell := 6.0
var half := 3072.0
var sea_level := 0.0
var heights := PackedByteArray()   # float16 little-endian, n * n
var cover_img: Image
var height_tex: ImageTexture
var normal_tex: ImageTexture
var cover_tex: ImageTexture
var ponds: Array = []              # {id, x, z, r, level}
var ok := false
var min_h := 0.0
var max_h := 500.0
const FOREST_HEIGHT := 16.0


static func load_region(region_id: String) -> RegionData:
	var r := RegionData.new()
	r._load(region_id)
	return r


func _load(region_id: String) -> void:
	id = region_id
	var lay = _read_json("res://data/regions/%s.json" % region_id)
	if lay == null:
		lay = _read_json("res://dlc/%s/region.json" % region_id)
	if not (lay is Dictionary) or lay.is_empty():
		push_warning("region %s: no layout" % region_id)
		return
	layout = lay
	n = int(layout.get("samples", 1024))
	size = float(layout.get("size_m", 6144.0))
	cell = size / n
	half = size * 0.5
	sea_level = float(layout.get("sea_level", 0.0))
	var files: Dictionary = layout.get("files", {})
	var hp := str(files.get("height", ""))
	heights = FileAccess.get_file_as_bytes(hp)
	if heights.size() != n * n * 2:
		push_warning("region %s: height file missing or wrong size (%d bytes). Run tools/bake_region.py." % [region_id, heights.size()])
		heights = PackedByteArray()
		heights.resize(n * n * 2)
		heights.fill(0)
		_fill_flat(30.0)
	else:
		ok = true
	var mp := hp.replace(".height.bin", ".meta.bin")
	var m = _read_json(mp)
	meta = m if m is Dictionary else {}
	for p in layout.get("ponds", []):
		var lv = p.get("level")
		if lv == null:
			lv = meta.get("ponds", {}).get(p.id, sea_level - 100.0)
		ponds.append({"id": p.id, "x": float(p.x), "z": float(p.z), "r": float(p.r), "level": float(lv)})
	var himg := Image.create_from_data(n, n, false, Image.FORMAT_RH, heights)
	height_tex = ImageTexture.create_from_image(himg)
	var nimg := _png(str(files.get("normal", "")))
	if nimg == null:
		nimg = Image.create(4, 4, false, Image.FORMAT_RGB8)
		nimg.fill(Color(0.5, 1.0, 0.5))
	nimg.generate_mipmaps()
	normal_tex = ImageTexture.create_from_image(nimg)
	cover_img = _png(str(files.get("cover", "")))
	if cover_img == null:
		cover_img = Image.create(4, 4, false, Image.FORMAT_RGBA8)
		cover_img.fill(Color(0, 0, 0, 0))
	var cimg := cover_img.duplicate() as Image
	cimg.generate_mipmaps()
	cover_tex = ImageTexture.create_from_image(cimg)
	if ok:
		_minmax()


static func _read_json(path: String):
	if path == "" or not FileAccess.file_exists(path):
		return null
	return JSON.parse_string(FileAccess.get_file_as_string(path))


static func _png(path: String) -> Image:
	if path == "" or not FileAccess.file_exists(path):
		return null
	var img := Image.new()
	if img.load_png_from_buffer(FileAccess.get_file_as_bytes(path)) != OK:
		return null
	return img


func _fill_flat(h: float) -> void:
	var tmp := PackedByteArray()
	tmp.resize(2)
	tmp.encode_half(0, h)
	for i in n * n:
		heights[i * 2] = tmp[0]
		heights[i * 2 + 1] = tmp[1]


func _minmax() -> void:
	# A coarse scan is enough for culling bounds.
	min_h = 1e9
	max_h = -1e9
	for j in range(0, n, 8):
		for i in range(0, n, 8):
			var v := heights.decode_half((j * n + i) * 2)
			min_h = minf(min_h, v)
			max_h = maxf(max_h, v)
	min_h -= 5.0
	max_h += 5.0


func _sample(i: int, j: int) -> float:
	i = clampi(i, 0, n - 1)
	j = clampi(j, 0, n - 1)
	return heights.decode_half((j * n + i) * 2)


func height_at(x: float, z: float) -> float:
	var fx := (x + half) / cell - 0.5
	var fz := (z + half) / cell - 0.5
	var i := floori(fx)
	var j := floori(fz)
	var tx := fx - i
	var tz := fz - j
	var a := _sample(i, j)
	var b := _sample(i + 1, j)
	var c := _sample(i, j + 1)
	var d := _sample(i + 1, j + 1)
	return lerpf(lerpf(a, b, tx), lerpf(c, d, tx), tz)


func normal_at(x: float, z: float) -> Vector3:
	var e := cell * 0.5
	var hx := height_at(x + e, z) - height_at(x - e, z)
	var hz := height_at(x, z + e) - height_at(x, z - e)
	return Vector3(-hx, 2.0 * e, -hz).normalized()


## Water surface under a point: a pond, the sea, or -INF when there is none.
func water_at(x: float, z: float) -> float:
	for p in ponds:
		var dx: float = x - p.x
		var dz: float = z - p.z
		if dx * dx + dz * dz < p.r * p.r * 1.6:
			if height_at(x, z) < p.level:
				return p.level
	return sea_level if height_at(x, z) < sea_level + 0.5 else -INF


## Ground cover (r forest, g meadow, b track, a sand/gravel), nearest sample.
func cover_at(x: float, z: float) -> Color:
	var i := clampi(int((x + half) / cell), 0, n - 1)
	var j := clampi(int((z + half) / cell), 0, n - 1)
	return cover_img.get_pixel(i * cover_img.get_width() / n, j * cover_img.get_height() / n)


## Top of anything the rotor could hit: trees in a forest (buildings come from the world).
func obstacle_at(x: float, z: float) -> float:
	var c := cover_at(x, z)
	var h := height_at(x, z)
	if c.r > 0.55:
		return h + FOREST_HEIGHT * smoothstep(0.55, 0.8, c.r)
	return h


## Height of a flat or pad from the bake (falls back to sampling the ground).
func place_height(place_id: String, x: float, z: float) -> float:
	var f = meta.get("flats", {}).get(place_id)
	if f != null:
		return float(f)
	return height_at(x, z)


func pad(pad_id: String) -> Dictionary:
	for p in layout.get("pads", []):
		if p.id == pad_id:
			return p
	return {}


## Places with no grass or trees, for the vegetation shaders: Color(x, z, radius, 0) for a
## round place (concrete pads, buildings) or Color(x, z, half width, -half depth) for an
## apron rectangle.
func clear_zones() -> PackedColorArray:
	var out := PackedColorArray()
	for p in layout.get("pads", []):
		if str(p.get("kind", "")) in ["heliport", "remote"]:
			out.append(Color(float(p.x), float(p.z), float(p.get("size", 16.0)) * 0.5 + 1.5, 0.0))
	for ap in layout.get("aprons", []):
		out.append(Color(float(ap.x), float(ap.z), float(ap.w) * 0.5 + 0.5, -(float(ap.d) * 0.5 + 0.5)))
	for b in layout.get("buildings", []):
		var r := 0.5 * Vector2(float(b.get("w", 10.0)), float(b.get("d", 10.0))).length() + 1.0
		out.append(Color(float(b.x), float(b.z), r, 0.0))
	return out


## True on concrete: the heliport and remote pads and the aprons.
func is_paved(x: float, z: float) -> bool:
	for p in layout.get("pads", []):
		if str(p.get("kind", "")) in ["heliport", "remote"]:
			var r := float(p.get("size", 16.0)) * 0.5 + 1.0
			if Vector2(x - float(p.x), z - float(p.z)).length_squared() < r * r:
				return true
	for ap in layout.get("aprons", []):
		if absf(x - float(ap.x)) < float(ap.w) * 0.5 and absf(z - float(ap.z)) < float(ap.d) * 0.5:
			return true
	return false


func surface_kind(x: float, z: float) -> String:
	if water_at(x, z) > -INF:
		return "water"
	if is_paved(x, z):
		return "concrete"
	var c := cover_at(x, z)
	if c.a > 0.4:
		return "sand" if height_at(x, z) < sea_level + 8.0 else "gravel"
	if c.b > 0.5:
		return "dirt"
	return "grass"

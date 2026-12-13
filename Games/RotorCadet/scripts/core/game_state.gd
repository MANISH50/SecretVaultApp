extends Node
## Autoload "GameState": settings and progress, saved to user://rotorcadet.json, plus the
## helicopter and region data (data/*.json) and scene switching.

const SAVE_PATH := "user://rotorcadet.json"

## Tests set this to false so nothing is written to the device.
var persist := true

var settings := {
	"graphics_level": -1,     # -1 = not picked yet (the first-launch benchmark picks it)
	"fps60": false,           # 60 fps instead of 30
	"left_handed": false,     # collective on the right, cyclic on the left
	"assist": 0,              # 0 = Beginner (easy hover), 1 = Normal, 2 = Pro
	"sound": true,
	"voice": true,
	"art_variant": "",        # "" = follow the graphics level, "sd" or "hd"
	"first_launch_done": false,
	"time_of_day": 10.5,      # free flight: hours
	"weather": "clear",
	"camera": "CHASE",
}

var progress := {
	"flights": 0,
	"flight_seconds": 0.0,
	"landings": 0,
	"best_landing_fpm": 0.0,
}

var helis := {}        # id -> spec (data/helicopters.json)
var regions := {}      # id -> layout (data/regions/<id>.json)

## What the flight scene should start (set before changing scene).
var start := {"mode": "free", "region": "training_field", "heli": "sparrow", "spot": "pad_main"}


func _ready() -> void:
	_load_helis()
	load_settings()


func _load_helis() -> void:
	var data = _read_json("res://data/helicopters.json")
	if data is Dictionary:
		for h in data.get("helicopters", []):
			helis[h.id] = h


func heli_spec(id := "") -> Dictionary:
	if id == "":
		id = str(start.get("heli", "sparrow"))
	return helis.get(id, helis.get("sparrow", {}))


func region_layout(id: String) -> Dictionary:
	if not regions.has(id):
		var d = _read_json("res://data/regions/%s.json" % id)
		if d == null:
			# Regions that come in a pack keep their layout inside the pack.
			d = _read_json("res://dlc/%s/region.json" % id)
		regions[id] = d if d is Dictionary else {}
	return regions[id]


static func _read_json(path: String):
	if not FileAccess.file_exists(path):
		return null
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return null
	return JSON.parse_string(f.get_as_text())


func load_settings() -> void:
	var d = _read_json(SAVE_PATH)
	if d is Dictionary:
		for k in d.get("settings", {}):
			if settings.has(k):
				settings[k] = d.settings[k]
		for k in d.get("progress", {}):
			if progress.has(k):
				progress[k] = d.progress[k]


func save() -> void:
	if not persist:
		return
	var f := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify({"settings": settings, "progress": progress}, " "))


func set_setting(key: String, value) -> void:
	settings[key] = value
	save()


func record_flight(seconds: float, landings: int, best_fpm: float) -> void:
	progress.flights += 1
	progress.flight_seconds += seconds
	progress.landings += landings
	if landings > 0 and (progress.best_landing_fpm <= 0.0 or best_fpm < progress.best_landing_fpm):
		progress.best_landing_fpm = best_fpm
	save()


func start_free_flight(region := "training_field", heli := "sparrow", spot := "pad_main") -> void:
	start = {"mode": "free", "region": region, "heli": heli, "spot": spot}
	get_tree().change_scene_to_file("res://scenes/flight.tscn")


func go_to_menu() -> void:
	get_tree().change_scene_to_file("res://scenes/main_menu.tscn")

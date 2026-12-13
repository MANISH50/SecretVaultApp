extends SceneTree
## Rendered screenshots for the look check (needs a real renderer, e.g. xvfb + lavapipe):
##   SHOTS=pad,hover,cruise,cockpit,menu OUT=/tmp/shots godot --path . -s res://tests/screenshots.gd
## orbit:<yaw>:<pitch>:<dist> looks at the parked helicopter from any side.
## Options: LEVEL=0..3 (graphics), HOUR=10.5, WEATHER=clear|cloudy, NOHUD=1, FRAMES=90 (frames
## to wait before each picture). Run with --fixed-fps 60 so the flight model is not
## rushed when frames are slow.

var shots: PackedStringArray
var out := "user://shots"
var frames := 90


func _initialize() -> void:
	shots = OS.get_environment("SHOTS").split(",", false) if OS.get_environment("SHOTS") != "" else PackedStringArray(["pad", "hover", "cruise", "cockpit", "menu"])
	if OS.get_environment("OUT") != "":
		out = OS.get_environment("OUT")
	if OS.get_environment("FRAMES") != "":
		frames = int(OS.get_environment("FRAMES"))
	DirAccess.make_dir_recursive_absolute(out)
	_run.call_deferred()


func _run() -> void:
	var gs = root.get_node("GameState")
	var gfx = root.get_node("Graphics")
	gs.persist = false
	gs.settings.first_launch_done = true
	gs.settings.sound = false
	if OS.get_environment("LEVEL") != "":
		gfx.set_level(int(OS.get_environment("LEVEL")), false)
	if OS.get_environment("HOUR") != "":
		gs.settings.time_of_day = float(OS.get_environment("HOUR"))
	if OS.get_environment("WEATHER") != "":
		gs.settings.weather = OS.get_environment("WEATHER")
	for shot in shots:
		var parts := shot.split(":")
		var name := parts[0]
		if name == "menu":
			change_scene_to_file("res://scenes/main_menu.tscn")
		else:
			var spot: String = {"pad": "pad_main", "hover": "hover", "cruise": "cruise", "cockpit": "hover", "orbit": "pad_main"}.get(name, name)
			gs.settings.camera = {"cockpit": "COCKPIT", "orbit": "ORBIT"}.get(name, "CHASE")
			gs.start = {"mode": "free", "region": "training_field", "heli": "sparrow", "spot": spot}
			change_scene_to_file("res://scenes/flight.tscn")
		for i in frames:
			await process_frame
			# orbit:<yaw deg>:<pitch deg>:<distance m> turns the orbit view around the helicopter.
			if i == 3 and name == "orbit" and parts.size() > 1 and current_scene != null:
				for n in current_scene.find_children("*", "Node3D", true, false):
					if n is CameraRig:
						n.yaw_off = deg_to_rad(float(parts[1]))
						n.pitch_off = deg_to_rad(float(parts[2])) if parts.size() > 2 else 0.0
						if parts.size() > 3:
							n.dist = float(parts[3])
			if i == frames - 3 and OS.get_environment("NOHUD") == "1" and current_scene != null:
				for cl in current_scene.find_children("*", "CanvasLayer", true, false):
					(cl as CanvasLayer).visible = false
		var img := root.get_texture().get_image()
		var path := "%s/%s_L%d.png" % [out, shot.replace(":", "_"), gfx.level]
		img.save_png(path)
		print("SHOT ", path, " ", img.get_size(), " fps=", Engine.get_frames_per_second())
	quit(0)

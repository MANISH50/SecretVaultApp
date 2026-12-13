extends Control
## The main menu: free flight, Downloads, Settings and Credits, plus the first-launch flow
## (graphics check, then the offer to download the Core art pack).

const TIMES := [[8.0, "MORNING"], [12.5, "MIDDAY"], [18.6, "EVENING"], [22.0, "NIGHT"]]
const WEATHERS := [["clear", "CLEAR"], ["cloudy", "CLOUDY"]]
const HELP := ["EASY HOVER", "NORMAL", "PRO"]

var _main: Control
var _overlay: Control
var _overlay_box: VBoxContainer
var _status_art: Label
var _status_gfx: Label


func _ready() -> void:
	theme = UiTheme.make()
	add_child(MenuBackground.new())
	_build_main()
	_build_overlay()
	Packs.manifest_changed.connect(_refresh_status)
	Packs.pack_done.connect(func(_id, _ok, _m): _refresh_status())
	_refresh_status()
	var st: Dictionary = GameState.start
	if st.get("mode", "") == "menu" and st.has("bench_result"):
		GameState.start = {"mode": "free", "region": "training_field", "heli": "sparrow", "spot": "pad_main"}
		_show_after_check(int(st.bench_result))
	elif not bool(GameState.settings.get("first_launch_done", false)):
		_show_welcome()
	Packs.refresh_manifest()


func _build_main() -> void:
	_main = Control.new()
	_main.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_main)
	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	for k in ["left", "right"]:
		margin.add_theme_constant_override("margin_" + k, 80)
	for k in ["top", "bottom"]:
		margin.add_theme_constant_override("margin_" + k, 50)
	_main.add_child(margin)
	var cols := UiTheme.hbox(60)
	margin.add_child(cols)
	# Left: title and status.
	var left := UiTheme.vbox(14)
	left.custom_minimum_size = Vector2(620, 0)
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.size_flags_stretch_ratio = 0.85
	left.alignment = BoxContainer.ALIGNMENT_CENTER
	var t := UiTheme.label("ROTORCADET", 104, UiTheme.INK, false)
	t.add_theme_constant_override("outline_size", 10)
	left.add_child(t)
	left.add_child(UiTheme.label("HELI ACADEMY", 40, UiTheme.ACCENT, false))
	left.add_child(UiTheme.label("Learn to fly a helicopter: from your first hover to rescue missions.", 28, UiTheme.SOFT))
	var gap := Control.new()
	gap.custom_minimum_size = Vector2(0, 24)
	left.add_child(gap)
	_status_gfx = UiTheme.label("", 24, UiTheme.SOFT)
	left.add_child(_status_gfx)
	_status_art = UiTheme.label("", 24, UiTheme.SOFT)
	left.add_child(_status_art)
	cols.add_child(left)
	# Right: cards in a touch-scrolling list.
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	cols.add_child(scroll)
	TouchScroll.attach(scroll)
	var list := UiTheme.vbox(22)
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(list)

	var fly := _card(list, "FREE FLIGHT", "Training Field: a heliport, a hover square, a pond, forests and a hilltop pad. Fly anywhere.")
	var row := UiTheme.hbox(14)
	row.add_child(UiTheme.button("ON THE PAD", _fly.bind("pad_main"), 0, 26))
	row.add_child(UiTheme.button("IN A HOVER", _fly.bind("hover"), 0, 26))
	row.add_child(UiTheme.button("CRUISING", _fly.bind("cruise"), 0, 26))
	for b in row.get_children():
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	fly.add_child(row)
	var opts := UiTheme.hbox(14)
	opts.add_child(_cycle("TIME", TIMES.map(func(x): return x[1]), _time_index(), func(i): GameState.set_setting("time_of_day", TIMES[i][0])))
	opts.add_child(_cycle("WEATHER", WEATHERS.map(func(x): return x[1]), _weather_index(), func(i): GameState.set_setting("weather", WEATHERS[i][0])))
	opts.add_child(_cycle("HELP", HELP, int(GameState.settings.get("assist", 0)), func(i): GameState.set_setting("assist", i)))
	for b in opts.get_children():
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	fly.add_child(opts)

	var dl := _card(list, "ART PACKS", "Photo-scanned ground, trees and the detailed helicopter download from the cloud, so the app stays small.")
	dl.add_child(UiTheme.button("DOWNLOADS", _show_downloads, 0, 26))
	var more := _card(list, "SETTINGS", "Graphics, frame rate, flying help, left-handed controls and sound.")
	var r2 := UiTheme.hbox(14)
	r2.add_child(UiTheme.button("SETTINGS", _show_settings, 0, 26))
	r2.add_child(UiTheme.button("CREDITS", _show_credits, 0, 26))
	for b in r2.get_children():
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	more.add_child(r2)
	_card(list, "COMING NEXT", "Flying school lessons, city medevac, mountain rescue with the hoist, firefighting with the bucket, sling loads, and offshore and ship-deck landings.")


func _card(list: VBoxContainer, title: String, about: String) -> VBoxContainer:
	var c := UiTheme.card()
	var v := UiTheme.vbox(16)
	c.add_child(v)
	v.add_child(UiTheme.label(title, 34))
	if about != "":
		v.add_child(UiTheme.label(about, 24, UiTheme.SOFT))
	list.add_child(c)
	return v


## A button that steps through choices: "TIME: MORNING".
func _cycle(title: String, names: Array, idx: int, cb: Callable) -> Button:
	var b := UiTheme.button("", Callable(), 0, 22)
	var state := {"i": clampi(idx, 0, names.size() - 1)}
	b.text = "%s: %s" % [title, names[state.i]]
	b.pressed.connect(func():
		state.i = (state.i + 1) % names.size()
		b.text = "%s: %s" % [title, names[state.i]]
		cb.call(state.i))
	return b


func _time_index() -> int:
	var h := float(GameState.settings.get("time_of_day", 10.5))
	var best := 0
	for i in TIMES.size():
		if absf(TIMES[i][0] - h) < absf(TIMES[best][0] - h):
			best = i
	return best


func _weather_index() -> int:
	var w := str(GameState.settings.get("weather", "clear"))
	for i in WEATHERS.size():
		if WEATHERS[i][0] == w:
			return i
	return 0


func _refresh_status() -> void:
	if _status_gfx == null:
		return
	_status_gfx.text = "Graphics: %s, %d fps" % [Graphics.NAMES[Graphics.level], Graphics.target_fps()]
	if Packs.is_installed("core"):
		_status_art.text = "Art: Core pack on this phone."
		_status_art.add_theme_color_override("font_color", UiTheme.GOOD)
	else:
		_status_art.text = "Art: simple look. Get the Core art pack in Downloads."
		_status_art.add_theme_color_override("font_color", UiTheme.WARN)


func _fly(spot: String) -> void:
	GameState.start_free_flight("training_field", "sparrow", spot)


# ------------------------------------------------------------------ overlay panels

func _build_overlay() -> void:
	_overlay = Control.new()
	_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	_overlay.visible = false
	_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_overlay)
	var dim := ColorRect.new()
	dim.color = Color(0.0, 0.02, 0.05, 0.72)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	_overlay.add_child(dim)
	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	for k in ["left", "right"]:
		margin.add_theme_constant_override("margin_" + k, 220)
	for k in ["top", "bottom"]:
		margin.add_theme_constant_override("margin_" + k, 50)
	_overlay.add_child(margin)
	var card := UiTheme.card()
	margin.add_child(card)
	var outer := UiTheme.vbox(16)
	card.add_child(outer)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	outer.add_child(scroll)
	TouchScroll.attach(scroll)
	_overlay_box = UiTheme.vbox(18)
	_overlay_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_overlay_box)
	var close := UiTheme.button("CLOSE", _close_overlay, 0, 26)
	close.name = "Close"
	outer.add_child(close)


func _open_overlay(show_close := true) -> VBoxContainer:
	for c in _overlay_box.get_children():
		c.queue_free()
	_overlay.visible = true
	_overlay.find_child("Close", true, false).visible = show_close
	return _overlay_box


func _close_overlay() -> void:
	_overlay.visible = false
	for c in _overlay_box.get_children():
		c.queue_free()
	_refresh_status()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_GO_BACK_REQUEST:
		if _overlay.visible and _overlay.find_child("Close", true, false).visible:
			_close_overlay()
		elif not _overlay.visible:
			get_tree().quit()


func _show_downloads() -> void:
	var box := _open_overlay()
	box.add_child(DownloadsPanel.new())


func _show_settings() -> void:
	var box := _open_overlay()
	box.add_child(UiTheme.label("SETTINGS", 44))
	var gfx := _cycle("GRAPHICS", Graphics.NAMES, Graphics.level, func(i):
		Graphics.set_level(i)
		_refresh_status())
	box.add_child(gfx)
	box.add_child(UiTheme.label("Lite suits older phones; High is made for phones from about 2020 on; Ultra for the fastest phones.", 22, UiTheme.SOFT))
	box.add_child(UiTheme.button("CHECK MY PHONE AGAIN (20 s)", _run_check, 0, 24))
	box.add_child(_cycle("FRAME RATE", ["30 FPS", "60 FPS"], 1 if Graphics.fps60 else 0, func(i):
		Graphics.set_fps60(i == 1)
		_refresh_status()))
	box.add_child(_cycle("FLYING HELP", HELP, int(GameState.settings.get("assist", 0)), func(i): GameState.set_setting("assist", i)))
	box.add_child(UiTheme.label("Easy hover: let go and the helicopter holds its spot and height. Normal: it holds its attitude. Pro: you fly every control.", 22, UiTheme.SOFT))
	box.add_child(_cycle("CONTROLS", ["RIGHT-HANDED", "LEFT-HANDED"], 1 if GameState.settings.get("left_handed", false) else 0, func(i): GameState.set_setting("left_handed", i == 1)))
	box.add_child(_cycle("SOUND", ["ON", "OFF"], 0 if GameState.settings.get("sound", true) else 1, func(i): GameState.set_setting("sound", i == 0)))


func _show_credits() -> void:
	var box := _open_overlay()
	box.add_child(UiTheme.label("CREDITS", 44))
	box.add_child(UiTheme.label("RotorCadet Heli Academy. Helicopters, buildings and sounds are made for this game.", 24, UiTheme.SOFT))
	var cr = GameState._read_json("res://data/credits.json")
	if cr is Dictionary and cr.get("textures") is Array:
		box.add_child(UiTheme.label("Photo-scanned textures (CC0, free for any use; thank you!):", 26))
		for e in cr.textures:
			box.add_child(UiTheme.label("• %s: \"%s\" by %s, %s (%s)" % [e.get("use", ""), e.get("name", ""), e.get("author", "?"), e.get("source", ""), e.get("licence", "CC0")], 22, UiTheme.SOFT))
	box.add_child(UiTheme.label("Made with the Godot Engine (godotengine.org), MIT licence:", 26))
	box.add_child(UiTheme.label(Engine.get_license_text(), 16, UiTheme.SOFT))


func _show_welcome() -> void:
	var box := _open_overlay(false)
	box.add_child(UiTheme.label("WELCOME, CADET!", 48))
	box.add_child(UiTheme.label("First, a 20-second check of how your phone draws 3D. It picks the best graphics your phone can run smoothly. You can change it later in Settings.", 28, UiTheme.SOFT))
	box.add_child(UiTheme.button("START THE CHECK", _run_check, 0, 30))
	box.add_child(UiTheme.button("SKIP", func():
		Graphics.set_level(Graphics.guess_level())
		_show_after_check(Graphics.level), 0, 26))


func _run_check() -> void:
	GameState.start = {"mode": "benchmark", "region": "training_field", "heli": "sparrow", "spot": "cruise"}
	get_tree().change_scene_to_file("res://scenes/flight.tscn")


func _show_after_check(level: int) -> void:
	GameState.set_setting("first_launch_done", true)
	_refresh_status()
	var box := _open_overlay()
	box.add_child(UiTheme.label("GRAPHICS: %s" % Graphics.NAMES[level].to_upper(), 46))
	box.add_child(UiTheme.label(Graphics.ABOUT[level], 26, UiTheme.SOFT))
	if Packs.is_installed("core"):
		box.add_child(UiTheme.label("The Core art pack is already on this phone. Enjoy the flight!", 26, UiTheme.GOOD))
		return
	var v := Packs.variant_for_level(level)
	var d := Packs.info("core")
	var sz := int(d.get("sizes", {}).get(v, 0))
	box.add_child(UiTheme.label("The Core art pack (%s%s) adds photo-scanned ground, real-looking trees and the detailed helicopter with its cockpit. You can fly straight away with the simple look and download it later in Downloads." % ["HD" if v == "hd" else "Standard", (", " + Packs.size_text(sz)) if sz > 0 else ""], 26, UiTheme.SOFT))
	box.add_child(UiTheme.button("DOWNLOAD THE ART NOW", func():
		_show_downloads()
		var msg := Packs.download("core")
		if msg != "":
			_overlay_box.add_child(UiTheme.label(msg, 24, UiTheme.WARN)), 0, 28))
	box.add_child(UiTheme.button("LATER", _close_overlay, 0, 26))

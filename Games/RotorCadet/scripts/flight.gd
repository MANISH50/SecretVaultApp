extends Node3D
## The flying screen: builds the region, the helicopter and its controls, then runs the
## flight model at 60 Hz. Modes (GameState.start.mode):
##   "free"      - free flight from a start spot;
##   "benchmark" - the first-launch graphics check: a short automatic flight that measures
##                 how fast this phone draws the scene and picks the graphics level.

const KT := 0.514444
const ASSIST_NAMES := ["EASY HOVER", "NORMAL", "PRO"]
const ASSIST_ABOUT := [
	"Easy hover: the stick sets where you go, the lever sets climb or descent. Let go and the helicopter holds its spot and height.",
	"Normal: the stick tilts the helicopter and it holds that attitude. The lever stays where you leave it.",
	"Pro: only light damping. Every control is yours.",
]
const BENCH_WARMUP := 3.0
const BENCH_TIME := 20.0

var start: Dictionary
var mode := "free"
var world: World
var spec: Dictionary
var m: HeliModel
var assist: HeliAssist
var visual: HeliVisual
var wash: Downwash
var rig: CameraRig
var audio: RotorAudio
var ui: CanvasLayer
var hud: HeliHud
var lever: CollectiveLever
var pad: CyclicPad
var pedals: PedalBar
var btn_pause: TouchButton
var btn_cam: TouchButton
var btn_assist: TouchButton
var pause_panel: Control
var crash_panel: Control
var bench_label: Label

var hour := 10.5
var weather := "clear"
var night := false
var t := 0.0
var air_time := 0.0
var landings := 0
var best_fpm := 0.0
var _touchdowns_seen := 0
var _prev_pos := Vector3.ZERO
var _prev_q := Quaternion.IDENTITY
var _key_stick := Vector2.ZERO
var _key_lever := 0.0
var _key_pedal := 0.0
var _gust := Vector3.ZERO
var _gust_t := Vector3.ZERO
var _tip_state := 0
var _tip_timer := 0.0
var _hover_time := 0.0
var _crash_shown := false
var _last_tap := -10.0
var _bench_t := 0.0
var _bench_started := false
var _bench_done := false
var _recorded := false


func _ready() -> void:
	start = GameState.start
	mode = str(start.get("mode", "free"))
	hour = float(GameState.settings.get("time_of_day", 10.5))
	weather = str(GameState.settings.get("weather", "clear"))
	if mode == "benchmark":
		hour = 15.0
		weather = "cloudy"
		Graphics.set_level(2, false)      # measure at High
	world = World.new()
	add_child(world)
	world.build(str(start.get("region", "training_field")), Graphics.level, hour, weather)
	night = world.sky.sun.light_energy < 0.3
	var wdir := deg_to_rad(240.0)      # wind FROM the south-west, light
	var wspd := 3.0 if weather == "clear" else 5.0
	world.set_wind(-Vector3(sin(wdir), 0.0, -cos(wdir)) * wspd)

	spec = GameState.heli_spec(str(start.get("heli", "sparrow")))
	m = HeliModel.new(spec)
	m.ground = world
	m.wind = world.wind
	_place(str(start.get("spot", "pad_main")))
	assist = HeliAssist.new()
	assist.setup(spec)
	assist.level = int(GameState.settings.get("assist", 0)) if mode != "benchmark" else 0
	assist.reset(m)

	visual = HeliVisual.new()
	add_child(visual)
	visual.setup(spec, Graphics.level)
	wash = Downwash.new()
	add_child(wash)
	wash.setup(Graphics.level)
	rig = CameraRig.new()
	add_child(rig)
	rig.setup(world, spec)
	rig.set_mode(str(GameState.settings.get("camera", "CHASE")) if mode != "benchmark" else "CHASE")
	audio = RotorAudio.new()
	add_child(audio)
	audio.setup(spec)
	audio.enabled = bool(GameState.settings.get("sound", true)) and mode != "benchmark"

	_build_ui()
	_prev_pos = m.pos
	_prev_q = m.basis.get_rotation_quaternion()
	if mode == "benchmark":
		Engine.max_fps = 0
	get_viewport().size_changed.connect(_layout)
	_layout()


func _place(spot_id: String) -> void:
	var s := world.spot(spot_id)
	var x := float(s.get("x", 0.0))
	var z := float(s.get("z", 0.0))
	var hd := float(s.get("heading", 0.0))
	if bool(s.get("air", false)):
		var gy := m.surface_h(x, z)
		m.place_in_air(Vector3(x, gy + float(s.get("agl", 30.0)) + 1.0, z), hd, float(s.get("speed_kt", 0.0)) * KT)
		# Trim the collective for level flight so the first second is calm.
		m.collective = 0.5
	else:
		m.place_on_ground(x, z, hd, true)
	_touchdowns_seen = m.touchdowns


# ------------------------------------------------------------------------- UI

func _build_ui() -> void:
	ui = CanvasLayer.new()
	add_child(ui)
	hud = HeliHud.new()
	hud.m = m
	hud.a = assist
	ui.add_child(hud)
	lever = CollectiveLever.new()
	lever.label = "LEVER"
	ui.add_child(lever)
	pad = CyclicPad.new()
	ui.add_child(pad)
	pedals = PedalBar.new()
	ui.add_child(pedals)
	lever.set_raw(assist.level >= 1, m.collective)
	btn_pause = _hud_button("II", 30)
	btn_pause.pressed.connect(_toggle_pause)
	btn_cam = _hud_button("VIEW", 22)
	btn_cam.sub_text = rig.mode
	btn_cam.pressed.connect(_next_view)
	btn_assist = _hud_button("HELP", 22)
	btn_assist.sub_text = ASSIST_NAMES[assist.level]
	btn_assist.pressed.connect(_next_assist)
	_build_pause()
	_build_crash()
	if mode == "benchmark":
		for c in [lever, pad, pedals, btn_pause, btn_cam, btn_assist]:
			c.visible = false
		hud.visible = false
		bench_label = Label.new()
		bench_label.add_theme_font_size_override("font_size", 34)
		bench_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.8))
		bench_label.add_theme_constant_override("outline_size", 8)
		bench_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		bench_label.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
		ui.add_child(bench_label)
	elif assist.level == 0 and m.on_ground:
		hud.tip("Slide the LEVER (left) up to lift off. Let go and the helicopter holds its height.", 12.0)
	elif assist.level == 0:
		_tip_state = 1
		hud.tip("Push the STICK (right) to fly. Let go and the helicopter stops and holds the spot. The LEVER climbs or descends.", 10.0)


func _hud_button(txt: String, fs: int) -> TouchButton:
	var b := TouchButton.new(txt, "hud")
	b.font_size = fs
	ui.add_child(b)
	return b


func _layout() -> void:
	var vs := get_viewport().get_visible_rect().size
	var W := vs.x
	var H := vs.y
	var left := bool(GameState.settings.get("left_handed", false))
	var lever_r := Rect2(36.0, H - 700.0, 170.0, 660.0)
	var pad_r := Rect2(W - 36.0 - 430.0, H - 40.0 - 430.0, 430.0, 430.0)
	if left:
		lever_r.position.x = W - 36.0 - lever_r.size.x
		pad_r.position.x = 36.0
	var ped_r := Rect2(W * 0.5 - 330.0, H - 104.0, 660.0, 80.0)
	lever.position = lever_r.position
	lever.size = lever_r.size
	pad.position = pad_r.position
	pad.size = pad_r.size
	pedals.position = ped_r.position
	pedals.size = ped_r.size
	hud.lever_rect = lever_r
	hud.pad_rect = pad_r
	hud.pedal_rect = ped_r
	btn_pause.position = Vector2(36.0, 22.0)
	btn_pause.size = Vector2(96.0, 72.0)
	btn_cam.position = Vector2(W - 36.0 - 150.0, 22.0)
	btn_cam.size = Vector2(150.0, 72.0)
	btn_assist.position = Vector2(W - 36.0 - 150.0 - 14.0 - 190.0, 22.0)
	btn_assist.size = Vector2(190.0, 72.0)
	if bench_label:
		bench_label.position = Vector2(0, H - 160.0)
		bench_label.size = Vector2(W, 60.0)
	for p in [pause_panel, crash_panel]:
		p.position = Vector2.ZERO
		p.size = vs


func _panel_base() -> Control:
	var p := Control.new()
	p.process_mode = Node.PROCESS_MODE_ALWAYS
	p.mouse_filter = Control.MOUSE_FILTER_STOP
	p.visible = false
	var dim := ColorRect.new()
	dim.color = Color(0.0, 0.02, 0.04, 0.6)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_child(dim)
	ui.add_child(p)
	return p


func _panel_column(p: Control, title: String, sub: String) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.set_anchors_preset(Control.PRESET_CENTER)
	box.grow_horizontal = Control.GROW_DIRECTION_BOTH
	box.grow_vertical = Control.GROW_DIRECTION_BOTH
	box.add_theme_constant_override("separation", 14)
	box.custom_minimum_size = Vector2(560, 0)
	p.add_child(box)
	var lt := Label.new()
	lt.text = title
	lt.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lt.add_theme_font_size_override("font_size", 46)
	box.add_child(lt)
	var ls := Label.new()
	ls.name = "Sub"
	ls.text = sub
	ls.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	ls.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	ls.add_theme_font_size_override("font_size", 24)
	ls.add_theme_color_override("font_color", Color(0.85, 0.9, 0.95))
	box.add_child(ls)
	return box


func _panel_button(box: VBoxContainer, txt: String, cb: Callable, sub := "") -> TouchButton:
	var b := TouchButton.new(txt, "hud")
	b.font_size = 28
	b.sub_text = sub
	b.custom_minimum_size = Vector2(560, 84 if sub == "" else 96)
	b.process_mode = Node.PROCESS_MODE_ALWAYS
	if cb.is_valid():
		b.pressed.connect(cb)
	box.add_child(b)
	return b


func _build_pause() -> void:
	pause_panel = _panel_base()
	var box := _panel_column(pause_panel, "PAUSED", "")
	_panel_button(box, "RESUME", _toggle_pause)
	_panel_button(box, "START AGAIN", _restart)
	var g := _panel_button(box, "GRAPHICS", Callable(), Graphics.NAMES[Graphics.level])
	g.pressed.connect(func():
		Graphics.set_level((Graphics.level + 1) % 4)
		g.sub_text = Graphics.NAMES[Graphics.level]
		g.queue_redraw()
		hud.toast("Trees, grass and shadows change at the next start.", HeliHud.INK, 4.0))
	var snd := _panel_button(box, "SOUND", Callable(), "ON" if audio.enabled else "OFF")
	snd.pressed.connect(func():
		audio.enabled = not audio.enabled
		GameState.set_setting("sound", audio.enabled)
		snd.sub_text = "ON" if audio.enabled else "OFF"
		snd.queue_redraw())
	_panel_button(box, "MAIN MENU", _to_menu)


func _build_crash() -> void:
	crash_panel = _panel_base()
	var box := _panel_column(crash_panel, "CRASH", "")
	_panel_button(box, "TRY AGAIN", _restart)
	_panel_button(box, "MAIN MENU", _to_menu)


func _toggle_pause() -> void:
	if _crash_shown or mode == "benchmark":
		return
	var on := not get_tree().paused
	get_tree().paused = on
	pause_panel.visible = on
	if on:
		audio.silence()


func _next_view() -> void:
	var md := rig.next_mode()
	btn_cam.sub_text = md
	btn_cam.queue_redraw()
	GameState.set_setting("camera", md)


func _next_assist() -> void:
	assist.level = (assist.level + 1) % 3
	assist.reset(m)
	lever.set_raw(assist.level >= 1, m.collective)
	_key_lever = m.collective if assist.level >= 1 else 0.0
	btn_assist.sub_text = ASSIST_NAMES[assist.level]
	btn_assist.queue_redraw()
	GameState.set_setting("assist", assist.level)
	hud.toast(ASSIST_ABOUT[assist.level], HeliHud.CYAN, 6.0)


func _restart() -> void:
	_record()
	get_tree().paused = false
	get_tree().reload_current_scene()


func _to_menu() -> void:
	_record()
	get_tree().paused = false
	GameState.go_to_menu()


func _record() -> void:
	if _recorded or mode == "benchmark":
		return
	_recorded = true
	if air_time > 5.0:
		GameState.record_flight(air_time, landings, best_fpm)


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_GO_BACK_REQUEST:
		if mode == "benchmark":
			return
		if _crash_shown:
			_to_menu()
		else:
			_toggle_pause()


func _unhandled_input(event: InputEvent) -> void:
	# Drag on empty screen = look around; double tap = look ahead again.
	if event is InputEventScreenDrag:
		rig.drag(event.relative)
	elif event is InputEventScreenTouch and event.pressed:
		var now := Time.get_ticks_msec() / 1000.0
		if now - _last_tap < 0.32:
			rig.recenter()
		_last_tap = now
	elif event is InputEventKey and event.pressed and not event.echo:
		match event.physical_keycode:
			KEY_ESCAPE, KEY_P:
				_toggle_pause()
			KEY_C, KEY_V:
				_next_view()
			KEY_H:
				_next_assist()
			KEY_R:
				_restart()


# --------------------------------------------------------------------- flying

func _read_controls(dt: float) -> void:
	var kx := float(Input.is_physical_key_pressed(KEY_RIGHT)) - float(Input.is_physical_key_pressed(KEY_LEFT))
	var ky := float(Input.is_physical_key_pressed(KEY_UP)) - float(Input.is_physical_key_pressed(KEY_DOWN))
	var kl := float(Input.is_physical_key_pressed(KEY_W)) - float(Input.is_physical_key_pressed(KEY_S))
	var kp := float(Input.is_physical_key_pressed(KEY_D) or Input.is_physical_key_pressed(KEY_E)) \
		- float(Input.is_physical_key_pressed(KEY_A) or Input.is_physical_key_pressed(KEY_Q))
	_key_stick = _key_stick.move_toward(Vector2(kx, ky), dt * 2.5)
	_key_pedal = move_toward(_key_pedal, kp, dt * 3.0)
	assist.stick = pad.stick if pad.held() or _key_stick.length() < 0.01 else _key_stick
	assist.pedal_in = pedals.value if pedals.held() or absf(_key_pedal) < 0.01 else _key_pedal
	if assist.level == 0:
		_key_lever = move_toward(_key_lever, kl, dt * 3.0)
		assist.lever = lever.value if lever.held() or absf(_key_lever) < 0.01 else _key_lever
	else:
		if kl != 0.0:
			lever.value = clampf(lever.value + kl * dt * 0.35, 0.0, 1.0)
			lever.queue_redraw()
		assist.lever = lever.value


func _bench_controls() -> void:
	# A gentle climbing turn over the field: the same view a pilot sees.
	assist.stick = Vector2(0.18, 0.75)
	assist.lever = 0.15 if m.agl_ft() < 400.0 else 0.0
	assist.pedal_in = 0.0


func _update_gust(dt: float) -> void:
	# Light turbulence: a slowly wandering random breeze on top of the steady wind.
	var sigma := 0.5 if weather == "clear" else 1.2
	if randf() < dt * 0.7:
		_gust_t = Vector3(randfn(0.0, sigma), randfn(0.0, sigma * 0.3), randfn(0.0, sigma))
	_gust = _gust.lerp(_gust_t, 1.0 - exp(-dt * 0.8))
	# Less gust near the ground.
	_gust *= 1.0 if m.skid_agl > 10.0 else clampf(m.skid_agl / 10.0, 0.3, 1.0)


func _physics_process(dt: float) -> void:
	if m.crashed:
		return
	if mode == "benchmark":
		_bench_controls()
	else:
		_read_controls(dt)
	_update_gust(dt)
	m.wind = world.wind
	m.gust = _gust
	assist.update(m, dt)
	_prev_pos = m.pos
	_prev_q = m.basis.get_rotation_quaternion()
	m.step(dt)
	t += dt
	if not m.on_ground:
		air_time += dt
	if m.touchdowns > _touchdowns_seen:
		_touchdowns_seen = m.touchdowns
		_on_touchdown()
	if m.crashed:
		_on_crash()
	elif mode != "benchmark":
		_tips(dt)


func _on_touchdown() -> void:
	var fpm := absf(m.touchdown_fpm)
	if air_time < 2.0:
		return
	landings += 1
	if best_fpm <= 0.0 or fpm < best_fpm:
		best_fpm = fpm
	var words := "Hard landing"
	var col := HeliHud.AMBER
	if fpm < 60.0:
		words = "Feather-soft touchdown"
		col = HeliHud.GREEN
	elif fpm < 180.0:
		words = "Smooth touchdown"
		col = HeliHud.GREEN
	elif fpm < 400.0:
		words = "Firm touchdown"
		col = HeliHud.INK
	hud.toast("%s: %d fpm" % [words, int(round(fpm))], col, 5.0)


const CRASH_WORDS := {
	"tail_strike": "The tail rotor hit the ground. Keep the nose level near the ground.",
	"rollover": "The helicopter rolled over. Lift off straight up and keep the skids level.",
	"hard_landing": "Hit the ground too fast. Slow the descent near the ground (lever down gently).",
	"water": "Landed in the water.",
	"rotor_strike": "The rotor hit an obstacle. Keep clear of trees and buildings.",
}


func _on_crash() -> void:
	if _crash_shown:
		return
	_crash_shown = true
	if mode == "benchmark":
		_finish_benchmark()
		return
	var why: String = CRASH_WORDS.get(m.crash_reason, "The helicopter crashed.")
	(crash_panel.find_child("Sub", true, false) as Label).text = why
	crash_panel.visible = true
	rig.shake = 2.0
	audio.silence()
	_record()


func _tips(dt: float) -> void:
	_tip_timer += dt
	if assist.level != 0:
		return
	var low := m.skid_agl < 5.0 and not m.on_ground
	_hover_time = _hover_time + dt if low and m.gs_kt() < 5.0 else 0.0
	match _tip_state:
		0:
			if _hover_time > 4.0:
				_tip_state = 1
				hud.tip("Good hover! Push the STICK (right) to fly. Let go and it stops and holds the spot.", 10.0)
		1:
			if m.ias_kt() > 30.0:
				_tip_state = 2
				hud.tip("Flying! Push the stick sideways to bank and turn. Slide the PEDALS to point the nose.", 10.0)
		2:
			if air_time > 60.0:
				_tip_state = 3
				hud.tip("To land: let go of the stick to stop over a clear spot, then hold the LEVER down. The touchdown is cushioned for you.", 12.0)


func _process(dt: float) -> void:
	# Draw the helicopter between the last two physics steps so it moves smoothly at any
	# frame rate (Godot 4.3 has no built-in 3D physics interpolation).
	var f := Engine.get_physics_interpolation_fraction() if not m.crashed else 1.0
	var keep_p := m.pos
	var keep_b := m.basis
	m.pos = _prev_pos.lerp(keep_p, f)
	m.basis = Basis(_prev_q.slerp(keep_b.get_rotation_quaternion(), f))
	visual.cockpit_view = rig.mode == "COCKPIT"
	visual.update_from(m, dt, night)
	rig.update_cam(m, dt)
	var hub := m.pos + m.basis * m.hub
	m.pos = keep_p
	m.basis = keep_b
	world.update_view(rig.cam, hub, t)
	var surf := m.surface_h(hub.x, hub.z)
	wash.update_wash(hub, surf, _surface_kind(hub.x, hub.z), m.thrust / (m.mass * 9.80665), m.R, m.nr)
	if not get_tree().paused and not m.crashed:
		audio.update_from(m, rig.mode == "COCKPIT")
	if mode == "benchmark":
		_bench_frame(dt)
	elif Graphics.note != "":
		hud.toast(Graphics.note, HeliHud.AMBER, 5.0)
		Graphics.note = ""


func _surface_kind(x: float, z: float) -> String:
	for p in world.data.layout.get("pads", []):
		var dx := x - float(p.x)
		var dz := z - float(p.z)
		var r := float(p.get("size", 16.0)) * 0.8
		if dx * dx + dz * dz < r * r:
			return "concrete"
	var hp: Dictionary = world.data.layout.get("heliport", {})
	if not hp.is_empty():
		var dx2 := x - float(hp.get("x", 0.0))
		var dz2 := z - float(hp.get("z", 0.0))
		if dx2 * dx2 + dz2 * dz2 < 60.0 * 60.0:
			return "concrete"
	return world.surface_kind(x, z)


# ------------------------------------------------------------------ benchmark

func _bench_frame(dt: float) -> void:
	_bench_t += dt
	if not _bench_started and _bench_t > BENCH_WARMUP:
		_bench_started = true
		Graphics.start_benchmark()
	if _bench_started:
		Graphics.sample_frame(dt)
	var left := maxf(0.0, BENCH_WARMUP + BENCH_TIME - _bench_t)
	bench_label.text = "Checking how your phone draws the 3D world: %d s" % int(ceil(left))
	if _bench_t > BENCH_WARMUP + BENCH_TIME:
		_finish_benchmark()


func _finish_benchmark() -> void:
	if _bench_done:
		return
	_bench_done = true
	if not _bench_started:
		Graphics.start_benchmark()
	var lvl := Graphics.finish_benchmark()
	GameState.start = {"mode": "menu", "bench_result": lvl}
	GameState.go_to_menu()

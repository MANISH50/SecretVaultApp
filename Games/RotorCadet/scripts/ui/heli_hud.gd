class_name HeliHud
extends Control
## The flying display over the 3D view: heading tape, speed, height above the ground, climb
## rate, engine power and rotor speed, the hover circle (which way you are drifting),
## protection flags, warnings, short messages (toasts) and one tip line. It only draws:
## the touch controls are separate and flight.gd tells it where they are.

const INK := Color(0.95, 0.97, 0.98)
const DIM := Color(0.95, 0.97, 0.98, 0.5)
const BG := Color(0.02, 0.04, 0.06, 0.45)
const GREEN := Color(0.42, 0.95, 0.52)
const AMBER := Color(1.0, 0.74, 0.22)
const RED := Color(1.0, 0.35, 0.3)
const CYAN := Color(0.32, 0.86, 1.0)

const CARDINAL := {0: "N", 90: "E", 180: "S", 270: "W"}

var m: HeliModel
var a: HeliAssist
var assist_name := "EASY HOVER"
var lever_rect := Rect2()
var pad_rect := Rect2()
var pedal_rect := Rect2()
var show_controls_help := true
var _toasts: Array = []      # [text, seconds left, colour]
var _tip := ""
var _tip_t := 0.0
var _blink := 0.0


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_FULL_RECT)


func toast(s: String, col := INK, secs := 3.5) -> void:
	for t in _toasts:
		if t[0] == s:
			t[1] = secs
			return
	_toasts.push_back([s, secs, col])
	if _toasts.size() > 3:
		_toasts.pop_front()


func tip(s: String, secs := 8.0) -> void:
	_tip = s
	_tip_t = secs


func _process(dt: float) -> void:
	_blink += dt
	for t in _toasts:
		t[1] -= dt
	_toasts = _toasts.filter(func(t): return t[1] > 0.0)
	_tip_t -= dt
	queue_redraw()


func _draw() -> void:
	if m == null:
		return
	var W := size.x
	_heading_tape(Vector2(W * 0.5, 16))
	_power_block()
	_readouts()
	if m.gs_kt() < 30.0 and not m.crashed:
		_hover_circle(Vector2(W * 0.5, pedal_rect.position.y - 128.0))
	_flags(Vector2(W * 0.5, 96))
	_draw_toasts(Vector2(W * 0.5, 178))
	if _tip_t > 0.0 and _tip != "":
		# Between the power block and the readouts, above the hover circle.
		var al := clampf(_tip_t, 0.0, 1.0)
		var l := lever_rect.end.x + 140.0 if lever_rect.position.x < W * 0.5 else pad_rect.end.x + 230.0
		var rr := pad_rect.position.x - 230.0 if pad_rect.position.x > W * 0.5 else lever_rect.position.x - 140.0
		var w := minf(rr - l, 760.0)
		var r := Rect2(W * 0.5 - w * 0.5, 250.0, w, 0.0)
		_wrapped_box(r, _tip, 25, Color(INK.r, INK.g, INK.b, al), Color(0.02, 0.05, 0.08, 0.62 * al))


# ----------------------------------------------------------------------- pieces

func _box(r: Rect2, bg := BG) -> void:
	TouchControl.round_rect(self, r, bg, 14)


func _heading_tape(top: Vector2) -> void:
	var w := 520.0
	var h := 50.0
	var r := Rect2(top.x - w * 0.5, top.y, w, h)
	_box(r)
	var hd := m.heading_deg()
	var px := 6.0
	var font := ThemeDB.fallback_font
	var start := int(floor((hd - 42.0) / 5.0)) * 5
	for d in range(start, int(hd + 44.0), 5):
		var x := top.x + (float(d) - hd) * px
		if x < r.position.x + 12.0 or x > r.end.x - 12.0:
			continue
		var dd := posmod(d, 360)
		var major := dd % 30 == 0
		draw_line(Vector2(x, r.end.y - (16.0 if major else 8.0)), Vector2(x, r.end.y - 2.0), INK if major else DIM, 2.0)
		if major:
			var s: String = CARDINAL.get(dd, str(int(dd / 10.0)))
			draw_string(font, Vector2(x - 30.0, r.position.y + 25.0), s, HORIZONTAL_ALIGNMENT_CENTER, 60.0, 20, INK if CARDINAL.has(dd) else DIM)
	# Centre pointer with the heading in numbers.
	var c := Rect2(top.x - 40.0, top.y + h - 6.0, 80.0, 34.0)
	_box(c, Color(0.02, 0.04, 0.06, 0.75))
	TouchControl.text(self, Vector2(c.position.x, c.position.y + 25.0), "%03d°" % int(round(posmod(hd, 360.0))), c.size.x, 22, INK)
	draw_colored_polygon(PackedVector2Array([Vector2(top.x - 7, top.y + h - 6), Vector2(top.x + 7, top.y + h - 6), Vector2(top.x, top.y + h - 15)]), INK)


func _power_block() -> void:
	# Engine power (how hard the engine works) and rotor speed, next to the lever.
	var right_side := lever_rect.position.x > size.x * 0.5
	var x := lever_rect.position.x - 118.0 if right_side else lever_rect.end.x + 22.0
	var r := Rect2(x, lever_rect.position.y + 40.0, 96.0, 360.0)
	_box(r)
	var bar := Rect2(r.position.x + 30.0, r.position.y + 46.0, 36.0, 230.0)
	draw_rect(bar, Color(1, 1, 1, 0.08))
	var p := m.power_pct()
	var to_y := func(v: float) -> float: return bar.end.y - clampf(v / 110.0, 0.0, 1.0) * bar.size.y
	# Bands: green to 85 %, amber to 100 %, red above (take-off power is time-limited).
	draw_rect(Rect2(bar.end.x + 3.0, to_y.call(85.0), 5.0, bar.end.y - to_y.call(85.0)), Color(GREEN.r, GREEN.g, GREEN.b, 0.7))
	draw_rect(Rect2(bar.end.x + 3.0, to_y.call(100.0), 5.0, to_y.call(85.0) - to_y.call(100.0)), Color(AMBER.r, AMBER.g, AMBER.b, 0.8))
	draw_rect(Rect2(bar.end.x + 3.0, bar.position.y, 5.0, to_y.call(100.0) - bar.position.y), Color(RED.r, RED.g, RED.b, 0.8))
	var col := GREEN if p < 85.0 else (AMBER if p <= 100.0 else RED)
	var y: float = to_y.call(p)
	draw_rect(Rect2(bar.position.x, y, bar.size.x, bar.end.y - y), Color(col.r, col.g, col.b, 0.85))
	TouchControl.text(self, Vector2(r.position.x, r.position.y + 30.0), "POWER", r.size.x, 18, DIM)
	TouchControl.text(self, Vector2(r.position.x, bar.end.y + 30.0), "%d%%" % int(round(p)), r.size.x, 24, col)
	var nr := m.nr_pct()
	var ncol := GREEN if absf(nr - 100.0) < 3.5 else (AMBER if nr > 92.0 and nr < 108.0 else RED)
	TouchControl.text(self, Vector2(r.position.x, bar.end.y + 62.0), "ROTOR %d" % int(round(nr)), r.size.x, 17, ncol)


func _readouts() -> void:
	var left_side := pad_rect.position.x < size.x * 0.5
	var w := 188.0
	var x := pad_rect.end.x + 22.0 if left_side else pad_rect.position.x - w - 22.0
	var y := pad_rect.position.y - 20.0
	var spd := m.ias_kt()
	var agl := m.agl_ft()
	var vs := m.vs_fpm()
	_readout(Rect2(x, y, w, 84.0), "SPEED", "%d" % int(round(spd)), "kt", INK)
	_readout(Rect2(x, y + 96.0, w, 84.0), "HEIGHT", "%d" % int(round(agl)) if agl < 9990.0 else "--", "ft", INK)
	var vcol := INK
	if vs < -900.0 or (vs < -500.0 and agl < 60.0):
		vcol = AMBER
	var vtxt := "%+d" % int(round(vs / 10.0) * 10.0) if absf(vs) >= 15.0 else "0"
	_readout(Rect2(x, y + 192.0, w, 84.0), "CLIMB", vtxt, "fpm", vcol)
	# Arrow showing up or down.
	var c := Vector2(x + w - 26.0, y + 192.0 + 50.0)
	if vs > 60.0:
		draw_colored_polygon(PackedVector2Array([c + Vector2(-9, 6), c + Vector2(9, 6), c + Vector2(0, -10)]), vcol)
	elif vs < -60.0:
		draw_colored_polygon(PackedVector2Array([c + Vector2(-9, -6), c + Vector2(9, -6), c + Vector2(0, 10)]), vcol)


func _readout(r: Rect2, label: String, value: String, unit: String, col: Color) -> void:
	_box(r)
	TouchControl.text(self, Vector2(r.position.x + 16.0, r.position.y + 26.0), label, r.size.x - 32.0, 17, DIM, HORIZONTAL_ALIGNMENT_LEFT)
	TouchControl.text(self, Vector2(r.position.x + 16.0, r.position.y + 68.0), value, r.size.x - 80.0, 38, col, HORIZONTAL_ALIGNMENT_LEFT)
	TouchControl.text(self, Vector2(r.end.x - 70.0, r.position.y + 68.0), unit, 54.0, 18, DIM, HORIZONTAL_ALIGNMENT_RIGHT)


## Hover circle: the dot shows which way and how fast the helicopter moves over the ground
## (seen from above, nose up the screen). In the middle = standing still in the air.
func _hover_circle(c: Vector2) -> void:
	var rad := 92.0
	var full := 6.0        # m/s at the edge
	draw_circle(c, rad + 10.0, BG)
	draw_arc(c, rad, 0, TAU, 48, Color(1, 1, 1, 0.25), 2.0, true)
	draw_arc(c, rad * 0.5, 0, TAU, 40, Color(1, 1, 1, 0.14), 1.5, true)
	draw_line(c + Vector2(-rad, 0), c + Vector2(rad, 0), Color(1, 1, 1, 0.1), 1.0)
	draw_line(c + Vector2(0, -rad), c + Vector2(0, rad), Color(1, 1, 1, 0.1), 1.0)
	# Little helicopter outline in the middle.
	draw_line(c + Vector2(0, -12), c + Vector2(0, 16), DIM, 3.0)
	draw_line(c + Vector2(-12, -2), c + Vector2(12, -2), DIM, 2.0)
	var v := m.ground_vel_heading()        # x right, y forward
	if a != null and a.level == 0 and a.vel_cmd.length() > 0.05:
		var cp := c + Vector2(a.vel_cmd.x, -a.vel_cmd.y) / full * rad
		cp = c + (cp - c).limit_length(rad)
		draw_arc(cp, 13.0, 0, TAU, 24, CYAN, 2.5, true)
	var p := c + Vector2(v.x, -v.y) / full * rad
	var off := (p - c).length() > rad
	p = c + (p - c).limit_length(rad)
	var held := a != null and a.hold_active
	var dcol := GREEN if v.length() < 0.6 else (AMBER if off else INK)
	draw_line(c, p, Color(dcol.r, dcol.g, dcol.b, 0.6), 3.0)
	draw_circle(p, 10.0, dcol)
	var label := "HOLDING SPOT" if held else ("HOVER" if v.length() < 0.6 else "%.0f kt drift" % (v.length() / 0.514444))
	TouchControl.text(self, Vector2(c.x - 130.0, c.y + rad + 36.0), label, 260.0, 18, GREEN if held else DIM)


func _flags(top: Vector2) -> void:
	var items: Array = []
	if a != null:
		match a.protect:
			"bank":
				items.append(["BANK LIMIT", AMBER])
			"vrs":
				items.append(["SLOW DESCENT: AVOIDING VORTEX RING", AMBER])
			"power":
				items.append(["POWER LIMIT", AMBER])
	if m.vrs > 0.35:
		items.append(["VORTEX RING: PUSH FORWARD", RED])
	if m.nr_pct() < 95.0 and m.engine_on:
		items.append(["LOW ROTOR RPM: LOWER THE LEVER", RED])
	if m.power_pct() > 103.0:
		items.append(["OVER POWER", RED])
	if m.ias_kt() > float(m.spec.get("limits", {}).get("vne_kt", 999.0)):
		items.append(["TOO FAST: SLOW DOWN", RED])
	var y := top.y
	for it in items:
		var s: String = it[0]
		var col: Color = it[1]
		var on := col != RED or fmod(_blink, 0.8) < 0.55
		var w := 30.0 + s.length() * 13.0
		var r := Rect2(top.x - w * 0.5, y, w, 40.0)
		_box(r, Color(col.r * 0.25, col.g * 0.2, col.b * 0.1, 0.75))
		TouchControl.round_rect(self, r, col, 14, false, 2.0)
		if on:
			TouchControl.text(self, Vector2(r.position.x, y + 28.0), s, r.size.x, 21, col)
		y += 48.0


func _draw_toasts(top: Vector2) -> void:
	var y := top.y + 60.0
	for t in _toasts:
		var al := clampf(float(t[1]) * 2.0, 0.0, 1.0)
		var col: Color = t[2]
		var w := minf(900.0, 80.0 + String(t[0]).length() * 14.0)
		var r := Rect2(top.x - w * 0.5, y, w, 0.0)
		var h := _wrapped_box(r, t[0], 26, Color(col.r, col.g, col.b, al), Color(0.02, 0.04, 0.06, 0.68 * al))
		y += h + 10.0


## A rounded box with wrapped text; r.size.y is ignored and the used height is returned.
func _wrapped_box(r: Rect2, s: String, fs: int, col: Color, bg: Color) -> float:
	var font := ThemeDB.fallback_font
	var inner := r.size.x - 40.0
	var lines := _wrap(font, s, inner, fs)
	var h := 26.0 + lines.size() * (fs + 8.0)
	_box(Rect2(r.position.x, r.position.y, r.size.x, h), bg)
	var y := r.position.y + 14.0 + fs
	for ln in lines:
		draw_string(font, Vector2(r.position.x + 20.0, y + 2.0), ln, HORIZONTAL_ALIGNMENT_CENTER, inner, fs, Color(0, 0, 0, 0.5 * col.a))
		draw_string(font, Vector2(r.position.x + 20.0, y), ln, HORIZONTAL_ALIGNMENT_CENTER, inner, fs, col)
		y += fs + 8.0
	return h


static func _wrap(font: Font, s: String, width: float, fs: int) -> PackedStringArray:
	var out := PackedStringArray()
	for para in s.split("\n"):
		var line := ""
		for word in para.split(" "):
			var t := word if line == "" else line + " " + word
			if font.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x > width and line != "":
				out.append(line)
				line = word
			else:
				line = t
		out.append(line)
	return out

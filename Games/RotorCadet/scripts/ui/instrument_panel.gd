class_name InstrumentPanel
extends Control
## The live instrument panel inside the cockpit, drawn into a texture (SubViewport) that
## sits on the console: airspeed, attitude, altimeter, climb rate, heading, engine and
## rotor speed (the "dual tach"), power, and warning lights.

const NEEDLE := Color(0.97, 0.97, 0.95)
const FACE := Color(0.035, 0.038, 0.042)
const TICK := Color(0.85, 0.86, 0.84)
const ARC_G := Color(0.2, 0.8, 0.3)
const ARC_Y := Color(0.95, 0.8, 0.2)
const ARC_R := Color(0.9, 0.2, 0.15)

var m: HeliModel
var night := 0.0


func _draw() -> void:
	PanelSkin.night = night
	PanelSkin.draw_plate(self, Rect2(Vector2.ZERO, size), true)
	if m == null:
		return
	var r := 88.0
	var y1 := 104.0
	var y2 := 300.0
	var xs := [110.0, 320.0, 530.0]
	_asi(Vector2(xs[0], y1), r)
	_attitude(Vector2(xs[1], y1), r)
	_altimeter(Vector2(xs[2], y1), r)
	_tach(Vector2(xs[0], y2), r)
	_heading(Vector2(xs[1], y2), r)
	_vsi(Vector2(xs[2], y2), r)
	_lights(Vector2(640.0, 30.0))


func _bezel(c: Vector2, r: float) -> void:
	draw_circle(c, r + 7.0, PanelSkin.paint().darkened(0.45))
	draw_circle(c, r + 3.0, Color(0, 0, 0))
	draw_circle(c, r, FACE)


func _ticks(c: Vector2, r: float, a0: float, a1: float, n: int, major_every: int) -> void:
	for i in n + 1:
		var a := lerpf(a0, a1, float(i) / n)
		var major := i % major_every == 0
		var d := Vector2(sin(a), -cos(a))
		draw_line(c + d * r * (0.8 if major else 0.88), c + d * r * 0.97, TICK, 3.0 if major else 1.5)


func _needle(c: Vector2, r: float, a: float, w := 5.0, col := NEEDLE) -> void:
	var d := Vector2(sin(a), -cos(a))
	draw_line(c - d * r * 0.15, c + d * r * 0.86, col, w)
	draw_circle(c, 7.0, Color(0.2, 0.2, 0.22))


func _label(c: Vector2, s: String, fs := 16, col := TICK) -> void:
	draw_string(ThemeDB.fallback_font, c - Vector2(60, -fs * 0.35), s, HORIZONTAL_ALIGNMENT_CENTER, 120, fs, col)


func _arc(c: Vector2, r: float, a0: float, a1: float, col: Color, w := 7.0) -> void:
	draw_arc(c, r, a0 - PI / 2.0, a1 - PI / 2.0, 24, col, w)


func _asi(c: Vector2, r: float) -> void:
	_bezel(c, r)
	var vne := float(m.spec.get("limits", {}).get("vne_kt", 102.0))
	var to_a := func(kt: float) -> float: return deg_to_rad(-150.0 + clampf(kt, 0.0, 130.0) / 130.0 * 300.0)
	_arc(c, r * 0.9, to_a.call(50.0), to_a.call(vne * 0.92), ARC_G)
	_arc(c, r * 0.9, to_a.call(vne * 0.92), to_a.call(vne), ARC_Y)
	_ticks(c, r, deg_to_rad(-150.0), deg_to_rad(150.0), 26, 2)
	for kt in [0, 20, 40, 60, 80, 100, 120]:
		var a: float = to_a.call(float(kt))
		_label(c + Vector2(sin(a), -cos(a)) * r * 0.62, str(kt), 15)
	_label(c + Vector2(0, r * 0.32), "KNOTS", 12)
	_needle(c, r, to_a.call(m.ias_kt()))


func _attitude(c: Vector2, r: float) -> void:
	_bezel(c, r)
	var roll := deg_to_rad(m.roll_deg())
	var pitch := m.pitch_deg()
	var px := r / 30.0          # pixels per degree
	# Sky and ground split by a horizon line that rolls and moves with pitch.
	var dirv := Vector2(cos(-roll), sin(-roll))
	var nrm := Vector2(-dirv.y, dirv.x)
	var off := nrm * pitch * px
	draw_circle(c, r - 2.0, Color(0.42, 0.27, 0.13))
	# Draw the sky half as a big polygon clipped roughly by the circle.
	var sky := PackedVector2Array()
	for i in 41:
		var a := TAU * float(i) / 40.0
		var p := c + Vector2(cos(a), sin(a)) * (r - 2.0)
		var dpt := (p - c - off).dot(nrm)
		if dpt < 0.0:
			sky.append(p)
		else:
			sky.append(p - nrm * dpt)
	draw_colored_polygon(sky, Color(0.18, 0.45, 0.78))
	draw_line(c + off - dirv * r, c + off + dirv * r, NEEDLE, 2.5)
	for k in [-20, -10, 10, 20]:
		var cc: Vector2 = c + off - nrm * float(k) * px
		var w := 18.0 if absi(k) == 10 else 28.0
		draw_line(cc - dirv * w, cc + dirv * w, NEEDLE, 1.5)
	# Fixed little aircraft.
	draw_line(c + Vector2(-46, 0), c + Vector2(-16, 0), Color(1.0, 0.75, 0.15), 5.0)
	draw_line(c + Vector2(16, 0), c + Vector2(46, 0), Color(1.0, 0.75, 0.15), 5.0)
	draw_circle(c, 5.0, Color(1.0, 0.75, 0.15))


func _altimeter(c: Vector2, r: float) -> void:
	_bezel(c, r)
	_ticks(c, r, 0.0, TAU - TAU / 50.0, 49, 5)
	for i in 10:
		var a := TAU * i / 10.0
		_label(c + Vector2(sin(a), -cos(a)) * r * 0.64, str(i), 17)
	var ft := m.altitude_ft()
	_needle(c, r * 0.62, TAU * fmod(ft / 10000.0, 1.0), 7.0)
	_needle(c, r, TAU * fmod(ft / 1000.0, 1.0), 4.0)
	_label(c + Vector2(0, r * 0.35), "%d FT" % int(round(ft / 10.0) * 10.0), 13)


func _vsi(c: Vector2, r: float) -> void:
	_bezel(c, r)
	_ticks(c, r, deg_to_rad(-170.0), deg_to_rad(-10.0), 16, 4)
	_ticks(c, r, deg_to_rad(10.0), deg_to_rad(170.0), 16, 4)
	_label(c + Vector2(-r * 0.55, 0), "0", 16)
	_label(c + Vector2(0, -r * 0.55), "1", 14)
	_label(c + Vector2(0, r * 0.55), "1", 14)
	_label(c + Vector2(r * 0.25, -r * 0.18), "UP", 11)
	_label(c + Vector2(r * 0.25, r * 0.25), "DOWN", 11)
	var fpm := clampf(m.vs_fpm(), -2000.0, 2000.0)
	_needle(c, r, deg_to_rad(-90.0 + fpm / 2000.0 * 170.0))


func _heading(c: Vector2, r: float) -> void:
	_bezel(c, r)
	var hd := deg_to_rad(m.heading_deg())
	for i in 36:
		var a := deg_to_rad(i * 10.0) - hd
		var d := Vector2(sin(a), -cos(a))
		var major := i % 3 == 0
		draw_line(c + d * r * (0.8 if major else 0.88), c + d * r * 0.97, TICK, 2.5 if major else 1.2)
		if major:
			var s: String = {0: "N", 9: "E", 18: "S", 27: "W"}.get(i, str(i))
			_label(c + d * r * 0.64, s, 16, Color(1.0, 0.8, 0.3) if s.length() == 1 and not s.is_valid_int() else TICK)
	draw_colored_polygon(PackedVector2Array([c + Vector2(0, -r * 0.5), c + Vector2(-12, r * 0.15), c + Vector2(0, 0), c + Vector2(12, r * 0.15)]), Color(1.0, 0.75, 0.15))
	draw_colored_polygon(PackedVector2Array([c + Vector2(-8, -r + 2), c + Vector2(8, -r + 2), c + Vector2(0, -r + 16)]), NEEDLE)


## Dual tachometer: engine (E) and rotor (R) speed in percent; the needles sit together
## when the engine drives the rotor and split in an autorotation.
func _tach(c: Vector2, r: float) -> void:
	_bezel(c, r)
	var to_a := func(p: float) -> float: return deg_to_rad(-130.0 + clampf(p, 0.0, 115.0) / 115.0 * 260.0)
	_arc(c, r * 0.9, to_a.call(97.0), to_a.call(104.0), ARC_G)
	_arc(c, r * 0.9, to_a.call(90.0), to_a.call(97.0), ARC_Y)
	_arc(c, r * 0.9, to_a.call(104.0), to_a.call(110.0), ARC_R)
	_ticks(c, r, deg_to_rad(-130.0), deg_to_rad(130.0), 23, 2)
	for p in [0, 40, 80, 100]:
		var a: float = to_a.call(float(p))
		_label(c + Vector2(sin(a), -cos(a)) * r * 0.62, str(p), 14)
	var eng := m.nr_pct() if m.engine_on else 0.0
	_needle(c, r, to_a.call(eng), 4.0, Color(0.95, 0.95, 0.9))
	_needle(c, r * 0.8, to_a.call(m.nr_pct()), 6.0, Color(1.0, 0.75, 0.2))
	_label(c + Vector2(0, r * 0.4), "RPM  E  R", 12)
	# Power strip beneath.
	var p := clampf(m.power_pct() / 110.0, 0.0, 1.0)
	var bar := Rect2(c.x - r * 0.55, c.y + r * 0.56, r * 1.1, 9.0)
	draw_rect(bar, Color(0.1, 0.1, 0.1))
	draw_rect(Rect2(bar.position, Vector2(bar.size.x * p, bar.size.y)), ARC_G if p < 0.78 else (ARC_Y if p < 0.91 else ARC_R))


func _lights(top: Vector2) -> void:
	var items := [
		["LOW RPM", m.engine_on and m.nr_pct() < 95.0, ARC_R],
		["GOV", m.governor_on, ARC_G],
		["ENGINE", not m.engine_on, ARC_R],
		["FUEL", m.fuel_kg < 8.0, ARC_Y],
	]
	var y := top.y
	for it in items:
		var rr := Rect2(top.x, y, 96.0, 44.0)
		draw_rect(rr, Color(0.02, 0.02, 0.025))
		var on: bool = it[1]
		var col: Color = it[2]
		if on:
			draw_rect(rr.grow(-3.0), col.darkened(0.3))
		draw_string(ThemeDB.fallback_font, Vector2(rr.position.x, rr.position.y + 28.0), it[0], HORIZONTAL_ALIGNMENT_CENTER, rr.size.x, 15, Color(1, 1, 1) if on else Color(0.35, 0.35, 0.35))
		y += 54.0

class_name MenuBackground
extends Control
## The menu backdrop, drawn in code: an evening sky, a low sun, layers of mountains and a
## helicopter crossing slowly in the distance.

var _t := 0.0
var _ridges: Array = []


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_FULL_RECT)
	var rng := RandomNumberGenerator.new()
	rng.seed = 4711
	for layer in 4:
		var pts: Array = []
		var h := 0.0
		var v := 0.0
		for i in 97:
			v = v * 0.86 + rng.randf_range(-1.0, 1.0) * 0.4
			h = clampf(h + v * 0.05, -0.6, 0.6)
			pts.append(h + 0.25 * sin(i * 0.11 + layer * 1.7))
		_ridges.append(pts)


func _process(dt: float) -> void:
	_t += dt
	queue_redraw()


func _draw() -> void:
	var W := size.x
	var H := size.y
	# Sky gradient.
	var top := Color(0.06, 0.12, 0.22)
	var mid := Color(0.32, 0.42, 0.55)
	var low := Color(0.96, 0.66, 0.4)
	draw_polygon(PackedVector2Array([Vector2(0, 0), Vector2(W, 0), Vector2(W, H * 0.45), Vector2(0, H * 0.45)]),
		PackedColorArray([top, top, mid, mid]))
	draw_polygon(PackedVector2Array([Vector2(0, H * 0.45), Vector2(W, H * 0.45), Vector2(W, H * 0.72), Vector2(0, H * 0.72)]),
		PackedColorArray([mid, mid, low, low]))
	draw_rect(Rect2(0, H * 0.72, W, H * 0.28), low)
	# Sun glow.
	var sun := Vector2(W * 0.7, H * 0.64)
	for i in 8:
		var r := 40.0 + i * 46.0
		draw_circle(sun, r, Color(1.0, 0.85, 0.6, 0.06))
	draw_circle(sun, 34.0, Color(1.0, 0.95, 0.85, 0.95))
	# Mountain layers, far (hazy) to near (dark).
	var cols := [Color(0.5, 0.5, 0.58), Color(0.33, 0.35, 0.44), Color(0.18, 0.21, 0.28), Color(0.07, 0.09, 0.12)]
	var base := [0.66, 0.72, 0.8, 0.9]
	var amp := [0.1, 0.12, 0.13, 0.1]
	for layer in 4:
		var pts: Array = _ridges[layer]
		var poly := PackedVector2Array()
		var n := pts.size()
		for i in n:
			var x := W * float(i) / (n - 1)
			poly.append(Vector2(x, H * (base[layer] - amp[layer] * pts[i])))
		poly.append(Vector2(W, H))
		poly.append(Vector2(0, H))
		draw_colored_polygon(poly, cols[layer])
	# A helicopter crossing far away (silhouette with a rotor blur).
	var x := fmod(_t * 26.0, W + 400.0) - 200.0
	var p := Vector2(W - x, H * 0.38 + sin(_t * 0.6) * 6.0)
	var c := Color(0.06, 0.08, 0.12, 0.9)
	draw_circle(p, 13.0, c)
	draw_line(p + Vector2(8, -2), p + Vector2(56, -6), c, 4.0)
	draw_line(p + Vector2(54, -6), p + Vector2(58, -18), c, 3.0)
	draw_line(p + Vector2(-46, -19), p + Vector2(46, -19), Color(c.r, c.g, c.b, 0.55), 2.0)
	draw_line(p + Vector2(0, -12), p + Vector2(0, -19), c, 2.0)
	draw_line(p + Vector2(-14, 15), p + Vector2(14, 15), c, 2.0)
	# Soft vignette for readable text on the left.
	draw_polygon(PackedVector2Array([Vector2(0, 0), Vector2(W * 0.55, 0), Vector2(W * 0.55, H), Vector2(0, H)]),
		PackedColorArray([Color(0, 0, 0, 0.45), Color(0, 0, 0, 0), Color(0, 0, 0, 0), Color(0, 0, 0, 0.45)]))

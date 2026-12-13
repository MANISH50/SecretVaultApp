class_name CyclicPad
extends TouchControl
## The cyclic stick (right thumb): a round pad, drag the knob; it springs back to the
## centre when you let go. Beginner: push = fly forward, pull = back, sides = sideways or
## turn. A dead zone in the middle makes "hands off" easy.

var stick := Vector2.ZERO     # x right, y forward (up the screen = +)
var dead := 0.07
var expo := 0.35


func _radius() -> float:
	return minf(size.x, size.y) * 0.5 - 18.0


func _touch(p: Vector2, _first: bool) -> void:
	var c := size * 0.5
	var d := (p - c) / _radius()
	if d.length() > 1.0:
		d = d.normalized()
	var v := Vector2(d.x, -d.y)
	var l := v.length()
	if l < dead:
		v = Vector2.ZERO
	else:
		var k := (l - dead) / (1.0 - dead)
		k = lerpf(k, k * k * k, expo)
		v = v / l * k
	stick = v
	changed.emit()
	queue_redraw()


func _release() -> void:
	stick = Vector2.ZERO
	changed.emit()
	queue_redraw()


func _draw() -> void:
	var c := size * 0.5
	var r := _radius()
	draw_circle(c, r + 14, BG)
	draw_arc(c, r, 0, TAU, 64, Color(1, 1, 1, 0.18), 2.0, true)
	draw_arc(c, r * dead * 1.6, 0, TAU, 32, DIM, 1.5, true)
	draw_line(c + Vector2(-r, 0), c + Vector2(r, 0), Color(1, 1, 1, 0.08), 1.0)
	draw_line(c + Vector2(0, -r), c + Vector2(0, r), Color(1, 1, 1, 0.08), 1.0)
	text(self, Vector2(0, c.y - r + 26), "FWD", size.x, 18, DIM)
	text(self, Vector2(0, c.y + r - 8), "BACK", size.x, 18, DIM)
	var k := c + Vector2(stick.x, -stick.y) * r
	var col := ACCENT if held() else INK
	draw_circle(k, 46, Color(col.r, col.g, col.b, 0.28))
	draw_circle(k, 34, Color(col.r, col.g, col.b, 0.85))
	draw_circle(k, 12, Color(0.05, 0.08, 0.1, 0.5))

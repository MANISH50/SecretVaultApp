class_name PedalBar
extends TouchControl
## The anti-torque pedals as a slider: slide left or right to turn the nose. Springs back
## to the middle. In Beginner and Normal the helicopter balances the torque by itself.

var value := 0.0


func _touch(p: Vector2, _first: bool) -> void:
	var v := clampf((p.x / size.x) * 2.0 - 1.0, -1.0, 1.0)
	value = 0.0 if absf(v) < 0.1 else (v - signf(v) * 0.1) / 0.9
	changed.emit()
	queue_redraw()


func _release() -> void:
	value = 0.0
	changed.emit()
	queue_redraw()


func _draw() -> void:
	round_rect(self, Rect2(Vector2.ZERO, size), BG, size.y * 0.5)
	var cx := size.x * 0.5
	draw_line(Vector2(cx, 10), Vector2(cx, size.y - 10), DIM, 2.0)
	text(self, Vector2(18, size.y * 0.5 + 8), "◀ NOSE LEFT", size.x * 0.45, 18, DIM, HORIZONTAL_ALIGNMENT_LEFT)
	text(self, Vector2(size.x * 0.55 - 18, size.y * 0.5 + 8), "NOSE RIGHT ▶", size.x * 0.45, 18, DIM, HORIZONTAL_ALIGNMENT_RIGHT)
	var x := cx + value * (size.x * 0.5 - 40)
	var col := ACCENT if held() else INK
	round_rect(self, Rect2(x - 34, 6, 68, size.y - 12), Color(col.r, col.g, col.b, 0.85), (size.y - 12) * 0.5)

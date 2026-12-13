class_name CollectiveLever
extends TouchControl
## The collective lever (left thumb). Beginner: springs back to the middle; up = climb,
## down = descend, middle = hold the height. Normal/Pro: stays where you leave it
## (0 = fully down .. 1 = fully up), like the real lever with its friction lock.

var value := 0.0              # Beginner -1..1, raw 0..1
var raw := false
var _grab_offset := 0.0


func set_raw(on: bool, start := 0.0) -> void:
	raw = on
	spring = not on
	value = start if on else 0.0
	queue_redraw()


func _track() -> Rect2:
	return Rect2(size.x * 0.5 - 34, 70, 68, size.y - 140)


func _touch(p: Vector2, first: bool) -> void:
	var tr := _track()
	var t := clampf((tr.end.y - p.y) / tr.size.y, 0.0, 1.0)   # 0 bottom .. 1 top
	if raw:
		if first:
			_grab_offset = t - value
		value = clampf(t - _grab_offset, 0.0, 1.0)
	else:
		value = clampf(t * 2.0 - 1.0, -1.0, 1.0)
		if absf(value) < 0.08:
			value = 0.0
	changed.emit()
	queue_redraw()


func _release() -> void:
	if spring:
		value = 0.0
		changed.emit()
	queue_redraw()


func _draw() -> void:
	var tr := _track()
	round_rect(self, Rect2(Vector2.ZERO, size), BG, 26)
	round_rect(self, tr, Color(1, 1, 1, 0.08), 30)
	var t := value if raw else value * 0.5 + 0.5
	var y := tr.end.y - t * tr.size.y
	if not raw:
		# Centre detent line and arrows.
		draw_line(Vector2(tr.position.x - 8, tr.get_center().y), Vector2(tr.end.x + 8, tr.get_center().y), DIM, 2.0)
		text(self, Vector2(0, tr.position.y - 18), "UP", size.x, 22, DIM)
		text(self, Vector2(0, tr.end.y + 40), "DOWN", size.x, 22, DIM)
	else:
		text(self, Vector2(0, tr.position.y - 18), "%d%%" % int(round(value * 100.0)), size.x, 22, DIM)
		text(self, Vector2(0, tr.end.y + 40), "LEVER", size.x, 20, DIM)
	var grip := Rect2(tr.position.x - 18, y - 26, tr.size.x + 36, 52)
	var col := ACCENT if held() else INK
	round_rect(self, grip, Color(col.r, col.g, col.b, 0.85), 16)
	draw_line(Vector2(grip.position.x + 14, y), Vector2(grip.end.x - 14, y), Color(0.05, 0.08, 0.1, 0.6), 3.0)
	if label != "":
		text(self, Vector2(0, size.y - 6), label, size.x, 18, DIM)

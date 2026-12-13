class_name TouchControl
extends Control
## Base for multi-touch flight controls: each control follows its own finger, so the lever,
## the stick and the pedals can be held at the same time. Mouse input arrives as touch
## (project setting), so it works on a desktop too.

signal changed

const INK := Color(0.95, 0.97, 0.98)
const DIM := Color(0.95, 0.97, 0.98, 0.45)
const BG := Color(0.03, 0.05, 0.07, 0.38)
const ACCENT := Color(0.32, 0.86, 1.0)
const WARN := Color(1.0, 0.72, 0.2)

var touch_index := -1
var spring := true          # return to centre when released
var label := ""
var hint := ""


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP


func _gui_input(event: InputEvent) -> void:
	if event is InputEventScreenTouch:
		if event.pressed and touch_index == -1:
			touch_index = event.index
			_touch(event.position, true)
		elif not event.pressed and event.index == touch_index:
			touch_index = -1
			_release()
		accept_event()
	elif event is InputEventScreenDrag and event.index == touch_index:
		_touch(event.position, false)
		accept_event()
	elif event is InputEventMouseButton:
		accept_event()


func _touch(_p: Vector2, _first: bool) -> void:
	pass


func _release() -> void:
	pass


func held() -> bool:
	return touch_index != -1


static func round_rect(ci: CanvasItem, r: Rect2, col: Color, rad := 18.0, filled := true, width := 2.0) -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = col if filled else Color(0, 0, 0, 0)
	sb.set_corner_radius_all(int(rad))
	if not filled:
		sb.border_color = col
		sb.set_border_width_all(int(width))
	sb.anti_aliasing = true
	ci.draw_style_box(sb, r)


static func text(ci: CanvasItem, pos: Vector2, s: String, width: float, fs: int, col := INK, align := HORIZONTAL_ALIGNMENT_CENTER) -> void:
	var font := ThemeDB.fallback_font
	ci.draw_string(font, pos + Vector2(1, 2), s, align, width, fs, Color(0, 0, 0, 0.55))
	ci.draw_string(font, pos, s, align, width, fs, col)

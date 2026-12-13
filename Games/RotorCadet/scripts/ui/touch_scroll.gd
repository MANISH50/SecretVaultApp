# Forked from SkyCadet v4.13 scripts/main_menu.gd (touch scrolling, v4.11), moved into its
# own node so every RotorCadet list can use it.
class_name TouchScroll
extends Node
## Drags anywhere on a ScrollContainer scroll it, even when they start on a card or a
## button; a short tap still presses the button; a flick glides on. Godot's own scrolling
## only drags when the finger lands on something that lets the touch through.
## Touch arrives as emulated mouse events (emulate_mouse_from_touch).

const DRAG_START_PX := 14.0

var scroll: ScrollContainer
var _press := false
var _dragging := false
var _press_y := 0.0
var _press_scroll := 0.0
var _scroll_f := 0.0
var _fling := 0.0
var _last_y := 0.0
var _last_t := 0


static func attach(sc: ScrollContainer) -> TouchScroll:
	var ts := TouchScroll.new()
	ts.scroll = sc
	sc.scroll_deadzone = 100000      # its own drag is replaced by _input below
	sc.add_child(ts)
	var bar := sc.get_v_scroll_bar()
	bar.custom_minimum_size.x = 18
	var grab := StyleBoxFlat.new()
	grab.bg_color = Color(1, 1, 1, 0.35)
	grab.set_corner_radius_all(9)
	bar.add_theme_stylebox_override("grabber", grab)
	bar.add_theme_stylebox_override("grabber_highlight", grab)
	bar.add_theme_stylebox_override("grabber_pressed", grab)
	var track := StyleBoxFlat.new()
	track.bg_color = Color(1, 1, 1, 0.06)
	track.set_corner_radius_all(9)
	bar.add_theme_stylebox_override("scroll", track)
	return ts


func _scroll_rect() -> Rect2:
	var r := scroll.get_global_rect()
	var bar := scroll.get_v_scroll_bar()
	if bar.visible:
		r.size.x -= bar.size.x + 4.0
	return r


func _input(event: InputEvent) -> void:
	if scroll == null or not scroll.is_visible_in_tree():
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			_press = _scroll_rect().has_point(event.position)
			_dragging = false
			if _press:
				_fling = 0.0
				_press_y = event.position.y
				_press_scroll = scroll.scroll_vertical
				_scroll_f = _press_scroll
				_last_y = event.position.y
				_last_t = Time.get_ticks_usec()
		else:
			if _dragging:
				# A drag is not a tap: move the release away so the button under the
				# finger does not fire, but still resets its look.
				event.position = Vector2(-10000, -10000)
				event.global_position = event.position
				if Time.get_ticks_usec() - _last_t > 80000:
					_fling = 0.0
			_press = false
			_dragging = false
	elif event is InputEventMouseMotion and _press:
		var y: float = event.position.y
		if not _dragging and absf(y - _press_y) > DRAG_START_PX:
			_dragging = true
			_press_y = y
			_press_scroll = scroll.scroll_vertical
			event.position = Vector2(-10000, -10000)
			event.global_position = event.position
			_last_y = y
			_last_t = Time.get_ticks_usec()
			return
		if _dragging:
			var now := Time.get_ticks_usec()
			var dt := maxf((now - _last_t) / 1000000.0, 0.001)
			var v := -(y - _last_y) / dt
			_fling = lerpf(_fling, v, 0.5) if dt < 0.1 else v
			_last_y = y
			_last_t = now
			_scroll_f = _press_scroll - (y - _press_y)
			scroll.scroll_vertical = int(round(_scroll_f))
			get_viewport().set_input_as_handled()
	elif event is InputEventScreenDrag and _dragging:
		get_viewport().set_input_as_handled()


func _process(dt: float) -> void:
	if scroll == null or _press or absf(_fling) < 20.0:
		if not _press:
			_fling = 0.0
		return
	_scroll_f += _fling * minf(dt, 0.1)
	var top := scroll.get_v_scroll_bar().max_value - scroll.size.y
	if _scroll_f <= 0.0 or _scroll_f >= top:
		_scroll_f = clampf(_scroll_f, 0.0, maxf(top, 0.0))
		_fling = 0.0
	scroll.scroll_vertical = int(round(_scroll_f))
	_fling *= exp(-3.5 * minf(dt, 0.1))

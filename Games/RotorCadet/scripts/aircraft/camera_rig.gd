class_name CameraRig
extends Node3D
## Views: CHASE (behind and above, smooth), COCKPIT (pilot's eyes) and ORBIT (drag to look
## around the helicopter). Dragging on empty screen turns the view in every mode; a double
## tap re-centres it. The camera never goes into the ground.

const MODES := ["CHASE", "COCKPIT", "ORBIT"]

var cam: Camera3D
var mode := "CHASE"
var ground: Object
var eye := Vector3(0.32, 0.98, -0.92)
var yaw_off := 0.0
var pitch_off := 0.0
var dist := 11.5
var _yaw := 0.0
var _pos := Vector3.ZERO
var _first := true
var shake := 0.0
var _t := 0.0


func setup(p_ground: Object, spec: Dictionary) -> void:
	ground = p_ground
	eye = HeliModel._v3(spec.get("eye"), eye)
	cam = Camera3D.new()
	cam.fov = 62.0
	cam.near = 0.05
	cam.far = 30000.0
	add_child(cam)
	cam.current = true


func set_mode(m: String) -> void:
	mode = m
	yaw_off = 0.0
	pitch_off = 0.0
	_first = true
	cam.fov = 70.0 if m == "COCKPIT" else 62.0
	cam.near = 0.03 if m == "COCKPIT" else 0.1


func next_mode() -> String:
	set_mode(MODES[(MODES.find(mode) + 1) % MODES.size()])
	return mode


func drag(rel: Vector2) -> void:
	yaw_off -= rel.x * 0.006
	pitch_off = clampf(pitch_off - rel.y * 0.004, -1.2, 0.9)


func recenter() -> void:
	yaw_off = 0.0
	pitch_off = 0.0


func update_cam(m: HeliModel, dt: float) -> void:
	_t += dt
	var heading := atan2(-m.forward().x, -m.forward().z)
	if _first:
		_yaw = heading
	if mode == "COCKPIT":
		var head := m.basis * eye
		var b := m.basis * Basis(Vector3.UP, yaw_off) * Basis(Vector3.RIGHT, pitch_off - 0.12)
		var sh := Vector3(sin(_t * 47.0), sin(_t * 53.0 + 1.0), 0.0) * 0.002 * (1.0 + shake)
		cam.global_transform = Transform3D(b, m.pos + head + m.basis * sh)
		_first = false
		return
	# Chase and orbit follow the heading smoothly (not the roll or pitch).
	var follow := 1.0 - exp(-dt * (2.5 if mode == "CHASE" else 0.0))
	_yaw = lerp_angle(_yaw, heading, follow)
	if mode == "ORBIT" and _first:
		_yaw = heading
	var yaw := _yaw + yaw_off
	var pitch := clampf(-0.16 + pitch_off, -1.4, 0.7)
	var back := Vector3(sin(yaw), 0.0, cos(yaw)) * cos(pitch) * dist + Vector3(0.0, -sin(pitch) * dist, 0.0)
	var target := m.pos + Vector3(0, 1.2, 0)
	var want := target + back
	if ground != null:
		var gh: float = ground.height_at(want.x, want.z)
		var wh: float = ground.water_at(want.x, want.z) if ground.has_method("water_at") else -INF
		want.y = maxf(want.y, maxf(gh, wh) + 1.6)
	if _first:
		_pos = want
	else:
		_pos = _pos.lerp(want, 1.0 - exp(-dt * 6.0))
	_first = false
	var sh2 := Vector3(sin(_t * 31.0), sin(_t * 37.0), 0.0) * 0.02 * shake
	cam.global_position = _pos + sh2
	cam.look_at(target + m.forward() * 2.0 * (1.0 if mode == "CHASE" else 0.0), Vector3.UP)

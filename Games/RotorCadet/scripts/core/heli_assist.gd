class_name HeliAssist
extends RefCounted
## Turns the pilot's touch inputs into rotor controls for HeliModel.
##
## Beginner ("easy hover", level 0):
## - Cyclic stick sets the ground speed you want (in the direction the nose points):
##   centre it and the helicopter stops and holds the spot, even in wind.
##   Push = forward (up to about 100 kt), pull = back (slowly), left/right = sideways in a
##   hover; at speed left/right banks into a gentle turn.
## - Lever sets the climb rate (spring-centred): centre holds the height.
## - Pedals turn the nose (yaw rate); let go and it holds the heading. Torque is automatic.
## - Protections: no overpitch (rotor RPM and power), slow steep descents are limited
##   (vortex ring), bank up to 30 degrees, soft cushion before touchdown.
## Normal (1): the stick sets the attitude (returns level when centred), heading hold,
##   raw collective lever.
## Pro (2): raw cyclic with light rate damping, raw collective and pedals.

const G := 9.80665
const KT := 0.514444

var level := 0

# Pilot inputs (set each tick by the touch controls / keyboard / harness).
var stick := Vector2.ZERO    # x right, y forward (push), each -1..1
var lever := 0.0             # Beginner: -1 (down) .. +1 (up), spring-centred. Normal/Pro: 0..1 raw
var pedal_in := 0.0          # -1 left .. +1 right

# Tunables (exposed so tests can tighten or loosen them).
var max_fwd := 46.0          # m/s (about 90 kt; set from the helicopter's cruise speed)
var max_back := 5.0
var max_side := 5.0
var max_bank := deg_to_rad(30.0)
var max_climb := 5.1         # m/s (1000 fpm)
var max_descent := 4.1       # m/s (800 fpm)
var slow_descent := 2.5      # m/s (500 fpm) below 20 kt: keeps out of vortex ring state
var yaw_rate_max := deg_to_rad(30.0)
var accel_max := 1.9         # m/s^2 in a hover
var accel_fast := 1.6        # m/s^2 speeding up in forward flight
var decel_fast := 1.3        # m/s^2 slowing down from forward flight

# State
var hold_pos := Vector3.ZERO
var hold_active := false
var _hold_timer := 0.0
var hold_heading := 0.0      # rad (yaw angle, Godot convention)
var heading_hold := false
var hold_alt := 0.0
var alt_hold := false
var alt_is_agl := true
var _i_vel := Vector2.ZERO   # velocity integrator (heading frame: x right, y fwd)
var _i_att := Vector2.ZERO   # attitude integrator (x roll, y pitch)
var _i_vs := 0.0
var _i_yaw := 0.0
var _coll_lim := 1.0         # protection limiter on collective
var _settle := 0.0
var _pedal_ff_prev := 0.0
var _spd_lim := 99.0         # forward speed the power allows (m/s)
var on_ground_mode := true

# Diagnostics for the HUD and the coach.
var vel_cmd := Vector2.ZERO  # heading frame (x right, y forward), m/s
var vs_cmd := 0.0
var pitch_cmd := 0.0         # rad, + nose up
var roll_cmd := 0.0          # rad, + right
var protect := ""            # "" or what is being protected right now
var drift := Vector2.ZERO    # heading frame ground velocity, m/s


## Takes the speed limits from the helicopter's data.
func setup(spec: Dictionary) -> void:
	var lim: Dictionary = spec.get("limits", {})
	max_fwd = float(lim.get("cruise_kt", 85.0) + 5.0) * KT


func reset(m: HeliModel) -> void:
	_spd_lim = 99.0
	hold_pos = m.pos
	hold_active = false
	hold_heading = _yaw(m)
	heading_hold = true
	hold_alt = m.pos.y
	alt_hold = false
	_i_vel = Vector2.ZERO
	_i_att = Vector2.ZERO
	_i_vs = 0.0
	_i_yaw = 0.0
	_coll_lim = 1.0
	_settle = 0.0
	on_ground_mode = m.on_ground
	if level >= 1:
		lever = m.collective


static func _yaw(m: HeliModel) -> float:
	var f := m.forward()
	return atan2(-f.x, -f.z)


static func _wrap(a: float) -> float:
	return wrapf(a, -PI, PI)


static func _pitch(m: HeliModel) -> float:
	return asin(clampf(m.forward().y, -1.0, 1.0))


static func _roll(m: HeliModel) -> float:
	# + = right wing down
	return atan2(-m.basis.x.y, m.basis.y.y)


func update(m: HeliModel, dt: float) -> void:
	protect = ""
	match level:
		0:
			_beginner(m, dt)
		1:
			_normal(m, dt)
		_:
			_pro(m, dt)


# ------------------------------------------------------------------ Beginner

func _beginner(m: HeliModel, dt: float) -> void:
	var f3 := m.forward()
	var fh := Vector2(f3.x, f3.z)
	if fh.length() < 0.1:
		fh = Vector2(0, -1)
	fh = fh.normalized()
	var rh := Vector2(-fh.y, fh.x)                  # right (x,z)
	var vg := Vector2(m.vel.x, m.vel.z)
	var v_loc := Vector2(vg.dot(rh), vg.dot(fh))   # x right, y forward
	drift = v_loc
	var air := m.air_vel()
	var a_loc := Vector2(Vector2(air.x, air.z).dot(rh), Vector2(air.x, air.z).dot(fh))
	var speed := v_loc.y
	var agl := maxf(m.skid_agl, 0.0)

	# ---- on the ground: lever down keeps it planted, lever up lifts off
	var grounded := m.on_ground and m.skid_load > 0.45
	if grounded and lever <= 0.05:
		on_ground_mode = true
	if on_ground_mode:
		_settle = minf(1.0, _settle + dt * 0.6)
		m.collective = maxf(0.0, m.collective - dt * 0.35)
		if lever > 0.05:
			on_ground_mode = false
			hold_alt = m.pos.y
		m.cyc_lon = _cyc_trim_lon(m)
		m.cyc_lat = 0.0
		m.pedal = clampf(_pedal_ff(m) + pedal_in * 0.6, -1.0, 1.0)
		hold_pos = m.pos
		hold_active = false
		hold_heading = _yaw(m)
		heading_hold = true
		_i_vel = Vector2.ZERO
		_i_att = Vector2.ZERO
		_i_vs = 0.0
		_i_yaw = 0.0
		vel_cmd = Vector2.ZERO
		vs_cmd = 0.0
		if on_ground_mode:
			return

	# ---- velocity command from the stick
	var sx := stick.x
	var sy := stick.y
	var fwd_cmd := 0.0
	if sy >= 0.0:
		fwd_cmd = max_fwd * (0.15 * sy + 0.85 * sy * sy * sy)
	else:
		fwd_cmd = max_back * sy
	var blend := smoothstep(8.0, 15.0, absf(speed))   # 0 hover .. 1 forward flight
	var side_cmd := max_side * sx * (1.0 - blend)
	var stick_free := absf(sx) < 0.04 and absf(sy) < 0.04
	# Position hold: when the stick is centred and the helicopter has slowed down.
	if stick_free and vg.length() < 1.5 and not grounded:
		_hold_timer += dt
		if not hold_active and _hold_timer > 0.4:
			hold_active = true
			hold_pos = m.pos
	else:
		_hold_timer = 0.0
		hold_active = false
	if hold_active:
		var e := Vector2(hold_pos.x - m.pos.x, hold_pos.z - m.pos.z)
		var ev := Vector2(e.dot(rh), e.dot(fh)) * 0.45
		if ev.length() > 3.0:
			ev = ev.normalized() * 3.0
		fwd_cmd = ev.y
		side_cmd = ev.x
	fwd_cmd = minf(fwd_cmd, _spd_lim)
	vel_cmd = Vector2(side_cmd, fwd_cmd)

	# ---- velocity loop -> wanted acceleration (heading frame)
	var dv := vel_cmd - v_loc
	var a_want := dv * 0.75
	# Firm in a hover; gentle speeding up and slowing down in forward flight.
	var amax_f := lerpf(accel_max, accel_fast if dv.y > 0.0 else decel_fast, blend)
	a_want.y = clampf(a_want.y, -amax_f, amax_f)
	a_want.x = clampf(a_want.x, -accel_max, accel_max)
	if not grounded:
		_i_vel += dv * dt * 0.12
		_i_vel = _i_vel.limit_length(2.5)
	a_want += _i_vel
	# Feed-forward the drag of the air so cruise needs no integrator.
	var r := m.rho()
	var drag_f := 0.5 * r * m.f_front * a_loc.y * absf(a_loc.y) / m.mass
	var drag_s := 0.5 * r * m.f_side * a_loc.x * absf(a_loc.x) / m.mass
	a_want += Vector2(drag_s, drag_f)
	# The tail rotor pushes sideways: lean the thrust against it (left skid low).
	var a_tr := -m.tr_thrust / m.mass

	# ---- acceleration -> attitude (nose down to go forward, bank to go sideways)
	pitch_cmd = _a1_trim(m) - atan(a_want.y / G)
	var roll_trim := atan(a_tr / G) - _b1_trim(m)
	var roll_hover := atan((a_want.x + a_tr) / G) - _b1_trim(m)
	# In forward flight the stick banks; centred, small banks hold the heading.
	var yaw_now := _yaw(m)
	var bank := sx * max_bank
	if absf(sx) < 0.04 and absf(pedal_in) <= 0.05 and blend > 0.0:
		if not heading_hold:
			heading_hold = true
			hold_heading = yaw_now
		bank = clampf(-_wrap(hold_heading - yaw_now) * 1.5, deg_to_rad(-10.0), deg_to_rad(10.0))
	roll_cmd = lerpf(roll_hover, roll_trim + bank, blend)
	pitch_cmd = clampf(pitch_cmd, deg_to_rad(-15.0), deg_to_rad(12.0))
	roll_cmd = clampf(roll_cmd, -max_bank - deg_to_rad(3.0), max_bank + deg_to_rad(3.0))
	if absf(sx) > 0.95 and blend > 0.5:
		protect = "bank"
	_attitude_loop(m, dt, pitch_cmd, roll_cmd, grounded)

	# ---- collective: climb-rate command, height hold, protections
	var lv := lever
	var gs_kt := vg.length() / KT
	if absf(lv) > 0.05:
		vs_cmd = lv * (max_climb if lv > 0.0 else max_descent)
		alt_hold = false
	else:
		if not alt_hold:
			alt_hold = true
			alt_is_agl = agl < 15.0 and gs_kt < 30.0
			hold_alt = agl if alt_is_agl else m.pos.y
		var h_err := (hold_alt - agl) if alt_is_agl else (hold_alt - m.pos.y)
		vs_cmd = clampf(h_err * 0.5, -1.5, 1.5)
		# Lever let go on (or just above) the ground: settle onto the skids instead of
		# hovering a few centimetres up, light on the skids.
		if alt_is_agl and hold_alt < 0.4:
			vs_cmd = -0.35
	if vs_cmd < -slow_descent and gs_kt < 20.0:
		vs_cmd = -slow_descent
		protect = "vrs"
	# Cushion: slow the descent near the ground.
	if vs_cmd < 0.0 and agl < 4.0:
		vs_cmd = maxf(vs_cmd, -(0.3 + 0.25 * agl))
	# Settle once the skids carry weight and the lever is down (or centred after a descent).
	if m.on_ground and m.contacts >= 4 and (lv < -0.05 or (absf(lv) <= 0.05 and vs_cmd <= 0.05)):
		_settle = minf(1.0, _settle + dt * 0.7)
	else:
		_settle = maxf(0.0, _settle - dt * 2.0)
	var vs_err := vs_cmd - m.vel.y
	_i_vs = clampf(_i_vs + vs_err * dt * 0.06, -0.25, 0.25)
	var coll := _coll_trim(m) + vs_err * 0.10 + _i_vs
	# Protections: hold rotor RPM and stay inside the power limit.
	var p_avail := m.power_max * clampf(r / 1.225, 0.3, 1.1)
	var over := m.power_rotor > p_avail * m.trans_eff * 0.97 or m.nr < 0.965
	if over:
		_coll_lim = maxf(0.0, minf(_coll_lim, m.collective) - dt * 0.15)
		protect = "power"
	else:
		_coll_lim = minf(1.0, _coll_lim + dt * 0.25)
	coll = minf(coll, _coll_lim)
	coll = lerpf(coll, 0.0, _settle)
	if _settle >= 0.999 and m.skid_load > 0.8:
		on_ground_mode = true
	m.collective = clampf(move_toward(m.collective, coll, dt * 0.9), 0.0, 1.0)

	# Not enough power to hold the height at this speed: ask for less speed instead
	# of sinking.
	if protect == "power" and blend > 0.5 and vs_cmd >= -0.5:
		_spd_lim = maxf(8.0, minf(_spd_lim, absf(speed)) - dt * 0.8)
	elif _spd_lim < 99.0:
		_spd_lim += dt * 0.4
		if _spd_lim > max_fwd + 2.0:
			_spd_lim = 99.0

	# ---- yaw: heading hold in a hover, pedal = yaw rate, coordinated turns at speed
	var r_cmd := 0.0                                 # rad/s, + = nose right
	if absf(pedal_in) > 0.05:
		r_cmd = pedal_in * yaw_rate_max
		heading_hold = false
	elif blend < 0.5 and absf(sx) < 0.04:
		if not heading_hold:
			heading_hold = true
			hold_heading = yaw_now
		r_cmd = clampf(-_wrap(hold_heading - yaw_now) * 1.2, -yaw_rate_max, yaw_rate_max)
	elif absf(sx) >= 0.04:
		heading_hold = false
	if blend > 0.0:
		# Coordinated: turn rate from the bank, and keep the nose into the airflow.
		var vair := maxf(a_loc.y, 5.0)
		var r_turn := G * tan(_roll(m) - roll_trim) / vair
		var beta := atan2(a_loc.x, maxf(a_loc.y, 1.0))
		r_cmd = lerpf(r_cmd, r_turn + beta * 1.5 + pedal_in * yaw_rate_max * 0.3, blend)
	_yaw_loop(m, dt, r_cmd, false)


func _attitude_loop(m: HeliModel, dt: float, p_cmd: float, r_cmd: float, grounded: bool) -> void:
	var p := _pitch(m)
	var rl := _roll(m)
	var ep := p_cmd - p
	var er := r_cmd - rl
	if not grounded:
		_i_att += Vector2(er, ep) * dt * 0.6
		_i_att = _i_att.limit_length(0.25)
	# Gains are in disc tilt per radian, so they suit any cyclic range.
	var s_lon := 0.1396 / m.cyc_lon_max
	var s_lat := 0.1222 / m.cyc_lat_max
	# pitch: push forward (+) to lower the nose; damp nose-up rate (omega.x > 0) with push
	m.cyc_lon = clampf(_cyc_trim_lon(m) - (ep * 2.7 + _i_att.y) * s_lon + m.omega.x * 1.3 * s_lon, -1.0, 1.0)
	# roll: stick right (+) to bank right; damp right roll rate (-omega.z)
	m.cyc_lat = clampf(_b1_trim(m) / m.cyc_lat_max + ((er * 1.9 + _i_att.x) + m.omega.z * 0.5) * s_lat, -1.0, 1.0)


func _yaw_loop(m: HeliModel, dt: float, r_cmd: float, raw: bool) -> void:
	var r_now := -m.omega.y                          # + = nose right
	var e := r_cmd - r_now
	if not m.on_ground:
		_i_yaw = clampf(_i_yaw + e * dt * 0.8, -0.5, 0.5)
	var ff := _pedal_ff(m)
	m.pedal = clampf(ff + e * 0.55 + _i_yaw, -1.0, 1.0)


## Cyclic needed to hold the nose level against the centre of gravity offset.
func _cyc_trim_lon(m: HeliModel) -> float:
	return clampf(_a1_trim(m) / m.cyc_lon_max, -0.5, 0.5)


## Steady forward disc tilt (rad) that balances the centre-of-gravity offset; in a hover
## the body then sits this much nose-up.
func _a1_trim(m: HeliModel) -> float:
	var k := m.hub_k * m.nr * m.nr + m.hub.y * maxf(m.thrust, 1.0)
	return (-m.hub.z * m.thrust) / maxf(k, 1.0)


## Steady sideways disc tilt (rad) that balances the tail rotor's rolling moment.
func _b1_trim(m: HeliModel) -> float:
	var k := m.hub_k * m.nr * m.nr + m.hub.y * maxf(m.thrust, 1.0)
	return (-m.tr_pos.y * m.tr_thrust + m.hub.x * m.thrust) / maxf(k, 1.0)


## Collective that would hold the current weight (rough hover trim), with less needed
## in forward flight (translational lift) — the integrator does the rest.
func _coll_trim(m: HeliModel) -> float:
	var r := m.rho()
	var tip := m.omega0 * maxf(m.nr, 0.5) * m.R
	var w := m.mass * G * 1.02
	var ct := w / (r * m.area * tip * tip)
	var lam_h := sqrt(ct * 0.5) * clampf(m.ige, 0.55, 1.0)
	var lam := lam_h * lerpf(1.0, 0.45, m.etl)
	var s2 := m.sigma * m.a_lift * 0.5
	var th75 := 3.0 * (ct / s2 + lam * 0.5)
	return clampf((th75 - m.coll_lo) / (m.coll_hi - m.coll_lo), 0.0, 1.0)


## Pedal that balances the main rotor torque (anti-torque feed-forward).
func _pedal_ff(m: HeliModel) -> float:
	var r := m.rho()
	var tip := m.omega0 * maxf(m.nr, 0.3) * m.tr_gear * m.tr_R
	var t_need := m.q_rotor / maxf(m.tr_pos.z, 1.0)
	var ct := t_need / maxf(r * m.tr_area * tip * tip, 1.0)
	var lam := sqrt(absf(ct) * 0.5) * signf(ct)
	var s2 := m.tr_sigma * m.a_lift * 0.5
	var th := 3.0 * (ct / s2 + lam * 0.5)
	var ped := (m.tr_pitch_c - th) / m.tr_pitch_range
	# Smooth it: torque jumps with the collective.
	_pedal_ff_prev = lerpf(_pedal_ff_prev, ped, 0.3)
	return clampf(_pedal_ff_prev, -1.0, 1.0)


# ------------------------------------------------------------------ Normal

func _normal(m: HeliModel, dt: float) -> void:
	var grounded := m.on_ground and m.skid_load > 0.45
	m.collective = clampf(lever, 0.0, 1.0)
	var p_cmd := -stick.y * deg_to_rad(20.0) + deg_to_rad(2.0)
	var r_cmd := stick.x * deg_to_rad(30.0)
	if grounded and lever < 0.35:
		_i_att = Vector2.ZERO
		m.cyc_lon = _cyc_trim_lon(m) + stick.y * 0.5
		m.cyc_lat = stick.x * 0.5
	else:
		_attitude_loop(m, dt, p_cmd, r_cmd, grounded)
	var yaw_now := _yaw(m)
	var rate := 0.0
	if absf(pedal_in) > 0.05:
		rate = pedal_in * yaw_rate_max * 1.5
		heading_hold = false
	else:
		if not heading_hold:
			heading_hold = true
			hold_heading = yaw_now
		rate = clampf(-_wrap(hold_heading - yaw_now) * 1.2, -yaw_rate_max, yaw_rate_max)
		var spd := m.ias()
		if spd > 12.0:
			var vair := maxf(spd, 5.0)
			rate = G * tan(_roll(m)) / vair
			hold_heading = yaw_now
	if grounded and lever < 0.35:
		_i_yaw = 0.0
		m.pedal = clampf(_pedal_ff(m) + pedal_in, -1.0, 1.0)
	else:
		_yaw_loop(m, dt, rate, false)


# ------------------------------------------------------------------ Pro

func _pro(m: HeliModel, _dt: float) -> void:
	m.collective = clampf(lever, 0.0, 1.0)
	m.cyc_lon = clampf(stick.y + m.omega.x * 0.25, -1.0, 1.0)
	m.cyc_lat = clampf(stick.x + m.omega.z * 0.12, -1.0, 1.0)
	m.pedal = clampf(pedal_in + m.omega.y * 0.08, -1.0, 1.0)

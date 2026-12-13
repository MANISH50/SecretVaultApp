class_name HeliModel
extends RefCounted
## Helicopter flight model (SI units, fixed 60 Hz ticks split into 4 sub-steps).
##
## - Main rotor: blade-element thrust with momentum inflow (Glauert), solved every step. This
##   gives hover power, the drop in power at 15-25 kt (effective translational lift, ETL),
##   and climb/descent effects. Ground effect lowers the induced inflow below about one
##   rotor diameter. Vortex ring state (VRS) uses an empirical inflow curve.
## - Power: rotor torque from induced + climb + profile power; an engine with a governor holds
##   rotor RPM; pulling more than the engine can give droops the RPM (overpitch).
## - Flapping: the tip-path plane follows the cyclic with a short lag, blows back with
##   forward speed and lags behind body rates (rotor damping).
## - Tail rotor (its own small blade-element rotor), fin, stabiliser, fuselage drag and
##   download, spring-damper skid contacts with friction.
## Body axes (Godot): x right, y up, z back. Body rates: omega.x > 0 nose up,
## omega.y > 0 nose left, omega.z > 0 roll left.

const G := 9.80665
const SUBSTEPS := 4

# ---------------------------------------------------------------- spec
var spec: Dictionary = {}
var mass := 650.0
var inertia := Vector3(760, 640, 270)
var R := 3.85
var sigma := 0.03
var area := 46.6
var omega0 := 55.5
var a_lift := 5.7
var cd0 := 0.0085
var twist := deg_to_rad(-8.0)
var coll_lo := deg_to_rad(0.5)
var coll_hi := deg_to_rad(15.0)
var cyc_lon_max := deg_to_rad(8.0)
var cyc_lat_max := deg_to_rad(7.0)
var rotor_inertia := 170.0
var hub := Vector3(0, 1.85, 0)
var flap_tau := 0.05
var hub_k := 600.0
var rate_coupling := 0.045
var rotor_dir := 1.0                 # +1: counter-clockwise seen from above
var tr_R := 0.54
var tr_sigma := 0.118
var tr_area := 0.916
var tr_gear := 6.2
var tr_pos := Vector3(0, 0.55, 5.35)
var tr_pitch_c := deg_to_rad(4.0)
var tr_pitch_range := deg_to_rad(14.0)
var power_max := 112000.0
var engine_lag := 0.25
var trans_eff := 0.93
var fuel_lph := 36.0
var f_front := 0.75
var f_side := 3.4
var f_top := 4.6
var download_k := 0.22
var fin_area := 0.32
var fin_pos := Vector3(0, 0.55, 5.2)
var stab_area := 0.38
var stab_pos := Vector3(0, 0.1, 4.6)
var damp := Vector3(180, 220, 70)
var skid_pts: Array[Vector3] = []
var skid_k := 70000.0
var skid_c := 3000.0
var mu_long := 0.35
var mu_lat := 0.7
var tail_guard := Vector3(0, -0.25, 5.45)

# ---------------------------------------------------------------- controls (set each tick)
var collective := 0.0        # 0 (full down) .. 1 (full up)
var cyc_lon := 0.0           # -1 (pull back) .. +1 (push forward)
var cyc_lat := 0.0           # -1 (left) .. +1 (right)
var pedal := 0.0             # -1 (left pedal, nose left) .. +1 (right pedal, nose right)
var engine_on := true
var governor_on := true

# ---------------------------------------------------------------- environment
var ground: Object = null    # height_at(x, z), normal_at(x, z), water_at(x, z) (-INF = none)
var wind := Vector3.ZERO     # steady wind (world, m/s, the way the air moves)
var gust := Vector3.ZERO     # turbulence added on top (world)
var temp_offset := 0.0       # ISA temperature offset (deg C)

# ---------------------------------------------------------------- state
var pos := Vector3.ZERO      # centre of gravity (world)
var vel := Vector3.ZERO      # world
var basis := Basis.IDENTITY  # body -> world
var omega := Vector3.ZERO    # body rates (rad/s)
var nr := 1.0                # rotor speed / nominal
var a1 := 0.0                # disc tilt forward (rad)
var b1 := 0.0                # disc tilt right (rad)
var lam := 0.04              # main rotor inflow ratio (warm start)
var lam_tr := 0.06
var q_engine := 0.0          # engine torque at the rotor shaft (N m)
var gov_i := 0.0
var fuel_kg := 60.0
var t := 0.0

# ---------------------------------------------------------------- outputs
var thrust := 0.0
var tr_thrust := 0.0
var q_rotor := 0.0
var power_rotor := 0.0       # W, main + tail rotor shaft power
var induced_v := 7.0         # main rotor induced velocity (m/s)
var ige := 1.0               # induced inflow factor from ground effect (<1 = in ground effect)
var etl := 0.0               # 0 hover .. 1 fully in translational lift
var vrs := 0.0               # 0 .. 1 vortex ring severity
var hub_agl := 99.0          # rotor hub above ground or water (m)
var skid_agl := 1.0e6        # lowest skid point above ground (m)
var contacts := 0            # skid points touching
var skid_load := 0.0         # 0..1 of the weight carried by the skids
var on_ground := false
var crashed := false
var crash_reason := ""
var touchdown_fpm := 0.0     # descent rate at the last touchdown
var touchdowns := 0
var _was_ground := false
var _anchors := {}           # contact index -> world point it is stuck to (stiction)
const ANCHOR_K := 15000.0
const ANCHOR_C := 2500.0
var _impact_vs := 0.0
var in_water := false


func _init(p_spec: Dictionary = {}) -> void:
	if not p_spec.is_empty():
		load_spec(p_spec)


static func _v3(a, d: Vector3) -> Vector3:
	return Vector3(a[0], a[1], a[2]) if a is Array and a.size() >= 3 else d


func load_spec(s: Dictionary) -> void:
	spec = s
	var r: Dictionary = s.get("rotor", {})
	R = float(r.get("radius", R))
	var b := float(r.get("blades", 2))
	var c := float(r.get("chord", 0.18))
	sigma = b * c / (PI * R)
	area = PI * R * R
	omega0 = float(r.get("rpm", 530.0)) * TAU / 60.0
	a_lift = float(r.get("lift_slope", a_lift))
	cd0 = float(r.get("cd0", cd0))
	twist = deg_to_rad(float(r.get("twist_deg", -8.0)))
	coll_lo = deg_to_rad(float(r.get("pitch_min_deg", 0.5)))
	coll_hi = deg_to_rad(float(r.get("pitch_max_deg", 15.0)))
	cyc_lon_max = deg_to_rad(float(r.get("cyclic_lon_deg", 8.0)))
	cyc_lat_max = deg_to_rad(float(r.get("cyclic_lat_deg", 7.0)))
	rotor_inertia = float(r.get("inertia", rotor_inertia))
	hub = _v3(r.get("hub"), hub)
	flap_tau = float(r.get("flap_tau", flap_tau))
	hub_k = float(r.get("hub_stiffness", hub_k))
	rate_coupling = float(r.get("rate_coupling", rate_coupling))
	rotor_dir = 1.0 if str(r.get("direction", "ccw")) == "ccw" else -1.0
	var tr: Dictionary = s.get("tail_rotor", {})
	tr_R = float(tr.get("radius", tr_R))
	tr_sigma = float(tr.get("blades", 2)) * float(tr.get("chord", 0.1)) / (PI * tr_R)
	tr_area = PI * tr_R * tr_R
	tr_gear = float(tr.get("gear", tr_gear))
	tr_pos = _v3(tr.get("pos"), tr_pos)
	tr_pitch_c = deg_to_rad(float(tr.get("pitch_center_deg", 4.0)))
	tr_pitch_range = deg_to_rad(float(tr.get("pitch_range_deg", 14.0)))
	var e: Dictionary = s.get("engine", {})
	power_max = float(e.get("power_kw", 112.0)) * 1000.0
	engine_lag = float(e.get("lag_s", engine_lag))
	fuel_lph = float(e.get("fuel_lph", fuel_lph))
	trans_eff = float(e.get("transmission_eff", trans_eff))
	var f: Dictionary = s.get("fuselage", {})
	f_front = float(f.get("drag_front", f_front))
	f_side = float(f.get("drag_side", f_side))
	f_top = float(f.get("drag_top", f_top))
	download_k = float(f.get("download", download_k))
	fin_area = float(f.get("fin_area", fin_area))
	fin_pos = _v3(f.get("fin_pos"), fin_pos)
	stab_area = float(f.get("stab_area", stab_area))
	stab_pos = _v3(f.get("stab_pos"), stab_pos)
	damp = _v3(f.get("damping"), damp)
	var k: Dictionary = s.get("skids", {})
	var tw := float(k.get("track", 1.9)) * 0.5
	var yb := float(k.get("bottom", -1.08))
	var zf := float(k.get("front", -1.15))
	var zr := float(k.get("rear", 1.0))
	skid_pts.clear()
	for x in [-tw, tw]:
		for z in [zf, (zf + zr) * 0.5, zr]:
			skid_pts.append(Vector3(x, yb, z))
	skid_k = float(k.get("stiffness", skid_k))
	mu_long = float(k.get("mu_long", mu_long))
	mu_lat = float(k.get("mu_lat", mu_lat))
	tail_guard = _v3(s.get("tail_guard"), tail_guard)
	inertia = _v3(s.get("inertia"), inertia)
	fuel_kg = float(s.get("fuel_kg", 60.0))
	mass = float(s.get("mass_empty", 430.0)) + float(s.get("crew_kg", 160.0)) + fuel_kg
	var per_point := mass / float(maxi(skid_pts.size(), 1))
	skid_c = 2.0 * float(k.get("damping_ratio", 0.75)) * sqrt(skid_k * per_point)


# ---------------------------------------------------------------- helpers

static func air_density(alt_m: float, dt_c := 0.0) -> float:
	var tk := 288.15 - 0.0065 * alt_m
	var p := 101325.0 * pow(maxf(tk / 288.15, 0.2), 5.2559)
	return p / (287.05 * (tk + dt_c))


func rho() -> float:
	return air_density(pos.y, temp_offset)


func forward() -> Vector3:
	return -basis.z


func heading_deg() -> float:
	var f := forward()
	return fposmod(rad_to_deg(atan2(f.x, -f.z)), 360.0)


func pitch_deg() -> float:
	return rad_to_deg(asin(clampf(forward().y, -1.0, 1.0)))


func roll_deg() -> float:
	return rad_to_deg(atan2(-basis.x.y, basis.y.y))


func air_vel() -> Vector3:
	return vel - wind - gust


## Airspeed along the nose (m/s), as the airspeed indicator shows it (0 when going backwards).
func ias() -> float:
	return maxf(0.0, air_vel().dot(forward()))


func ground_speed() -> float:
	return Vector2(vel.x, vel.z).length()


func vs() -> float:
	return vel.y


func ground_h(x: float, z: float) -> float:
	if ground == null:
		return 0.0
	return ground.height_at(x, z)


## Surface under a point: ground or water, whichever is higher.
func surface_h(x: float, z: float) -> float:
	var h := ground_h(x, z)
	if ground != null and ground.has_method("water_at"):
		h = maxf(h, ground.water_at(x, z))
	return h


func blade_pitch() -> float:
	return lerpf(coll_lo, coll_hi, clampf(collective, 0.0, 1.0))


## Place the helicopter resting on its skids at (x, z), nose to heading_deg, rotor turning.
func place_on_ground(x: float, z: float, heading: float, rotor_running := true) -> void:
	basis = Basis(Vector3.UP, -deg_to_rad(heading))
	var n := Vector3.UP
	if ground != null:
		n = ground.normal_at(x, z)
	# Tilt the body to the ground slope.
	var up := basis.y
	var axis := up.cross(n)
	if axis.length() > 1e-4:
		basis = Basis(axis.normalized(), up.angle_to(n)) * basis
	var gy := surface_h(x, z)
	pos = Vector3(x, gy, z) - basis * Vector3(0, skid_pts[0].y, 0)
	pos.y += 0.005
	_anchors.clear()
	vel = Vector3.ZERO
	omega = Vector3.ZERO
	a1 = 0.0
	b1 = 0.0
	nr = 1.0 if rotor_running else 0.0
	engine_on = rotor_running
	collective = 0.0
	crashed = false
	crash_reason = ""
	on_ground = true
	_was_ground = true
	q_engine = 0.0
	gov_i = 0.0


## Place in the air at a height, level, moving along the nose at speed (m/s).
func place_in_air(p: Vector3, heading: float, speed: float) -> void:
	basis = Basis(Vector3.UP, -deg_to_rad(heading))
	pos = p
	vel = forward() * speed
	omega = Vector3.ZERO
	nr = 1.0
	engine_on = true
	crashed = false
	crash_reason = ""
	on_ground = false
	_was_ground = false


# ---------------------------------------------------------------- rotor maths

## Solve the inflow of a rotor (momentum theory, Glauert) together with blade-element thrust.
## theta0 = root pitch (rad), tw = linear twist (rad), s2 = sigma * a / 2, mu = advance
## ratio, lc = climb inflow ratio (+ = air going down through the disc), ki = ground-effect
## factor on the induced inflow, l0 = starting guess. Returns [lambda, ct, lambda_i].
static func solve_inflow(theta0: float, tw: float, s2: float, mu: float, lc: float, ki: float, l0: float) -> Array:
	var m2 := mu * mu
	var l := l0
	var ct := 0.0
	for i in 8:
		ct = s2 * (theta0 * (1.0 / 3.0 + 0.5 * m2) + tw * 0.25 * (1.0 + m2) - 0.5 * l)
		var root := sqrt(m2 + l * l + 1e-6)
		var f := l - lc - ki * ct / (2.0 * root)
		var dct := -0.5 * s2
		var df := 1.0 - ki * (dct / (2.0 * root) - ct * l / (2.0 * root * root * root))
		if absf(df) < 1e-4:
			df = 1e-4 * signf(df) if df != 0.0 else 1e-4
		var step := f / df
		l -= clampf(step, -0.03, 0.03)
		if absf(step) < 1e-6:
			break
	ct = s2 * (theta0 * (1.0 / 3.0 + 0.5 * m2) + tw * 0.25 * (1.0 + m2) - 0.5 * l)
	return [l, ct, l - lc]


## Empirical induced inflow in vortex ring state (Leishman's curve fit), as a multiple of the
## hover inflow, for x = climb speed / hover induced speed between -2 and 0.
static func vrs_inflow_ratio(x: float) -> float:
	return 1.0 - 1.125 * x - 1.372 * x * x - 1.718 * x * x * x - 0.655 * x * x * x * x


# ---------------------------------------------------------------- step

func step(dt: float) -> void:
	if crashed:
		return
	var h := dt / float(SUBSTEPS)
	for i in SUBSTEPS:
		_substep(h)
	t += dt
	fuel_kg = maxf(0.0, fuel_kg - fuel_lph * 0.72 / 3600.0 * dt * (1.0 if engine_on else 0.0))


func _substep(h: float) -> void:
	var r := rho()
	var bt := basis.transposed()
	var u := bt * air_vel()                     # air-relative velocity of the CG, body frame
	var F := Vector3.ZERO                       # body-frame force (aero + rotor)
	var M := Vector3.ZERO                       # body-frame moment
	var omega_r := omega0 * maxf(nr, 0.0)
	var tip := omega_r * R

	# ---- main rotor
	var n := Vector3(tan(b1), 1.0, -tan(a1)).normalized()       # disc normal (body)
	var v_hub := u + omega.cross(hub)
	var vn := v_hub.dot(n)
	var v_ip := v_hub - n * vn
	var mu := v_ip.length() / maxf(tip, 1.0)
	var lc := vn / maxf(tip, 1.0)
	var hub_w := pos + basis * hub
	hub_agl = hub_w.y - surface_h(hub_w.x, hub_w.z)
	var theta75 := blade_pitch()
	var theta0 := theta75 - 0.75 * twist
	var s2 := sigma * a_lift * 0.5
	# Ground effect (Cheeseman-Bennett), fading with forward speed.
	var vi_guess := maxf(absf(lam - lc) * maxf(tip, 1.0), 0.5)
	var z := maxf(hub_agl, R * 0.3)
	var g_r := R / (4.0 * z)
	ige = clampf(1.0 - g_r * g_r / (1.0 + pow(v_ip.length() / vi_guess, 2.0)), 0.55, 1.0)
	var res := solve_inflow(theta0, twist, s2, mu, lc, ige, lam)
	lam = res[0]
	var ct: float = res[1]
	var li: float = res[2]
	# Vortex ring state: momentum theory fails in slow, steep descents; blend in the
	# empirical inflow (more inflow = less thrust, rough ride).
	vrs = 0.0
	var lh := sqrt(maxf(absf(ct), 1e-6) * 0.5)
	var x := lc / lh
	if x < 0.0 and x > -2.0 and ct > 0.0:
		var w := clampf(1.0 - (mu / lh - 0.4) / 0.8, 0.0, 1.0)
		if w > 0.0:
			var li_e := lh * vrs_inflow_ratio(x) * ige
			li = lerpf(li, li_e, w)
			lam = lc + li
			ct = s2 * (theta0 * (1.0 / 3.0 + 0.5 * mu * mu) + twist * 0.25 * (1.0 + mu * mu) - 0.5 * lam)
			vrs = w * clampf(1.0 - absf(x + 0.9) / 0.75, 0.0, 1.0)
	# Blade stall: thrust can't rise past ct/sigma ~ 0.14.
	ct = minf(ct, 0.14 * sigma)
	thrust = maxf(ct, -0.02 * sigma) * r * area * tip * tip
	if vrs > 0.15:
		thrust *= 1.0 - 0.18 * vrs * (0.6 + 0.4 * sin(t * 11.0 + pos.x))
	induced_v = li * tip
	etl = clampf((v_ip.length() / maxf(absf(induced_v), 1.0) - 0.6) / 1.4, 0.0, 1.0)
	var cq := ct * (1.15 * li + lc) + sigma * cd0 / 8.0 * (1.0 + 4.65 * mu * mu)
	q_rotor = cq * r * area * tip * tip * R
	var F_rotor := n * thrust
	F += F_rotor
	M += hub.cross(F_rotor)
	M += Vector3(-hub_k * a1, 0.0, -hub_k * b1) * nr * nr
	M.y -= rotor_dir * q_rotor                      # torque reaction yaws the nose (right for ccw)

	# ---- flapping (tip-path plane)
	var a1_t := cyc_lon * cyc_lon_max + rate_coupling * omega.x
	var b1_t := cyc_lat * cyc_lat_max + rate_coupling * omega.z
	if mu > 0.005:
		var bb := mu * (8.0 / 3.0 * theta0 + 2.0 * twist - 2.0 * lam) / maxf(1.0 - 0.5 * mu * mu, 0.3)
		var dir := v_ip / maxf(v_ip.length(), 1e-4)
		a1_t += bb * dir.z                              # moving forward (z < 0): disc blows back
		b1_t -= bb * dir.x                              # moving right: disc tilts left
		b1_t += rotor_dir * 0.8 * mu * 0.06 * (-dir.z)  # small lateral flapping from coning
	var kf := 1.0 - exp(-h / flap_tau)
	a1 += (clampf(a1_t, -0.3, 0.3) - a1) * kf
	b1 += (clampf(b1_t, -0.3, 0.3) - b1) * kf

	# ---- tail rotor
	var tr_tip := omega_r * tr_gear * tr_R
	var v_tr := u + omega.cross(tr_pos)
	var tr_theta := tr_pitch_c - pedal * tr_pitch_range
	var tr_mu := Vector2(v_tr.y, v_tr.z).length() / maxf(tr_tip, 1.0)
	var tr_lc := rotor_dir * v_tr.x / maxf(tr_tip, 1.0)
	var tr_res := solve_inflow(tr_theta, 0.0, tr_sigma * a_lift * 0.5, tr_mu, tr_lc, 1.0, lam_tr)
	lam_tr = tr_res[0]
	var tr_ct: float = clampf(tr_res[1], -0.12 * tr_sigma, 0.12 * tr_sigma)
	tr_thrust = rotor_dir * tr_ct * r * tr_area * tr_tip * tr_tip
	var F_tr := Vector3(tr_thrust, 0.0, 0.0)
	F += F_tr
	M += tr_pos.cross(F_tr)
	var tr_cq := absf(tr_ct) * 1.15 * absf(float(tr_res[2])) + tr_sigma * cd0 / 8.0 * (1.0 + 4.65 * tr_mu * tr_mu)
	var p_tr := tr_cq * r * tr_area * tr_tip * tr_tip * tr_tip

	# ---- fuselage
	F += -0.5 * r * Vector3(f_side * u.x * absf(u.x), f_top * u.y * absf(u.y), f_front * u.z * absf(u.z))
	# Download: the rotor wash pushing down on the cabin and boom (fades with ETL).
	F.y -= 0.5 * r * f_top * download_k * pow(2.0 * maxf(induced_v, 0.0), 2.0) * (1.0 - etl)
	var v_fin := u + omega.cross(fin_pos)
	var vf := Vector2(v_fin.x, v_fin.z).length()
	var cyb := lerpf(2.6, 1.1, clampf(absf(v_fin.x) / maxf(vf, 0.1), 0.0, 1.0))
	var F_fin := Vector3(-0.5 * r * fin_area * cyb * v_fin.x * vf, 0.0, 0.0)
	F += F_fin
	M += fin_pos.cross(F_fin)
	var v_st := u + omega.cross(stab_pos)
	var vs2 := Vector2(v_st.y, v_st.z).length()
	var F_st := Vector3(0.0, -0.5 * r * stab_area * 2.4 * v_st.y * vs2, 0.0)
	F += F_st
	M += stab_pos.cross(F_st)
	M -= damp * omega

	# ---- rotor speed: engine, governor, freewheel
	var p_avail := power_max * clampf(r / 1.225, 0.3, 1.1) if engine_on else 0.0
	var q_load := q_rotor + p_tr / maxf(omega_r, 1.0) + 25.0
	if engine_on and governor_on:
		var e := 1.0 - nr
		gov_i = clampf(gov_i + e * h * 4.0, -0.5, 0.5)
		var q_cmd := q_load / trans_eff + (e * 8.0 + gov_i) * rotor_inertia * omega0 * 0.5
		var q_max := p_avail / maxf(omega_r, omega0 * 0.3)
		q_engine += (clampf(q_cmd, 0.0, q_max) - q_engine) * (1.0 - exp(-h / engine_lag))
	elif engine_on:
		var q_max2 := p_avail / maxf(omega_r, omega0 * 0.3)
		q_engine += (q_max2 * 0.9 - q_engine) * (1.0 - exp(-h / engine_lag))
	else:
		q_engine += (0.0 - q_engine) * (1.0 - exp(-h / 0.4))
	power_rotor = (q_rotor * omega_r + p_tr)
	var q_net := q_engine * trans_eff - q_load
	nr = maxf(0.0, nr + q_net / (rotor_inertia * omega0) * h)

	# ---- ground contacts
	var Fw := basis * F + Vector3(0.0, -mass * G, 0.0)    # world force
	var Mb := M
	contacts = 0
	var load := 0.0
	skid_agl = 1.0e6
	in_water = false
	for pi in skid_pts.size() + 1:
		var p: Vector3 = skid_pts[pi] if pi < skid_pts.size() else tail_guard
		var pw := pos + basis * p
		var gh := ground_h(pw.x, pw.z)
		var wh := -INF
		if ground != null and ground.has_method("water_at"):
			wh = ground.water_at(pw.x, pw.z)
		if wh > gh and pw.y < wh and pi < skid_pts.size():
			in_water = true
		if pi < skid_pts.size():
			skid_agl = minf(skid_agl, pw.y - maxf(gh, wh))
		var d := gh - pw.y
		if d <= 0.0:
			_anchors.erase(pi)
			continue
		var ng: Vector3 = Vector3.UP if ground == null else ground.normal_at(pw.x, pw.z)
		var vp := vel + basis * omega.cross(p)
		var vn_g := vp.dot(ng)
		var fn := maxf(0.0, skid_k * d * ng.y - skid_c * vn_g)
		if fn <= 0.0:
			_anchors.erase(pi)
			continue
		if pi < skid_pts.size():
			contacts += 1
		load += fn
		var vt := vp - ng * vn_g
		var t_long := (forward() - ng * forward().dot(ng)).normalized()
		var t_lat := ng.cross(t_long).normalized()
		var vl := vt.dot(t_long)
		var vla := vt.dot(t_lat)
		var ft := Vector3.ZERO
		var f_max := fn * (mu_long + mu_lat) * 0.5
		if vt.length() < 0.08:
			# Stiction: tie the contact to where it stopped, so it rests on a slope
			# without creeping; it lets go when the force needs more than friction.
			if not _anchors.has(pi):
				_anchors[pi] = pw
			var off: Vector3 = pw - _anchors[pi]
			off -= ng * off.dot(ng)
			ft = -off * ANCHOR_K - vt * ANCHOR_C
			if ft.length() > f_max:
				_anchors.erase(pi)
				ft = ft.normalized() * f_max
		else:
			_anchors.erase(pi)
			var eps := 0.06
			ft = -t_long * mu_long * fn * (vl / eps) / sqrt(1.0 + (vl / eps) * (vl / eps)) \
				- t_lat * mu_lat * fn * (vla / eps) / sqrt(1.0 + (vla / eps) * (vla / eps))
		var fw := ng * fn + ft
		Fw += fw
		Mb += p.cross(bt * fw)
	skid_load = clampf(load / (mass * G), 0.0, 2.0)
	var now_ground := contacts >= 2
	if now_ground and not _was_ground:
		touchdown_fpm = -_impact_vs * 196.85
		touchdowns += 1
	if not now_ground:
		_impact_vs = vel.y
	_was_ground = now_ground
	on_ground = now_ground

	# ---- integrate (semi-implicit Euler)
	vel += Fw / mass * h
	pos += vel * h
	var iw := inertia * omega
	var dw := (Mb - omega.cross(iw)) / inertia
	omega += dw * h
	if omega.length() > 1e-9:
		basis = basis * Basis(omega.normalized(), omega.length() * h)
	basis = basis.orthonormalized()
	_check_crash(h)


func _check_crash(_h: float) -> void:
	if crashed:
		return
	# Tail rotor in the ground (the tail guard itself may touch lightly).
	var trl := pos + basis * (tr_pos + Vector3(0, -tr_R, 0))
	if trl.y < ground_h(trl.x, trl.z):
		crashed = true
		crash_reason = "tail_strike"
		return
	var up := basis.y
	if up.y < 0.35 and (on_ground or skid_agl < 1.0):
		crashed = true
		crash_reason = "rollover"
		return
	if on_ground and touchdown_fpm > 900.0 and t > 1.0:
		crashed = true
		crash_reason = "hard_landing"
		return
	if in_water:
		crashed = true
		crash_reason = "water"
		return
	# Main rotor tips into the ground, trees or buildings.
	var obst := ground != null and ground.has_method("obstacle_at")
	for k in 8:
		var ang := float(k) * PI * 0.25
		var tip_p := pos + basis * (hub + Vector3(cos(ang), 0, sin(ang)) * R * 0.98)
		var top := ground_h(tip_p.x, tip_p.z) + 0.05
		if obst:
			top = maxf(top, ground.obstacle_at(tip_p.x, tip_p.z))
		if tip_p.y < top:
			crashed = true
			crash_reason = "rotor_strike"
			return


# ---------------------------------------------------------------- readouts

func nr_pct() -> float:
	return nr * 100.0


## Engine torque as a percentage of its maximum continuous output at sea level.
func torque_pct() -> float:
	return q_engine / maxf(power_max / omega0, 1.0) * 100.0


func power_pct() -> float:
	return power_rotor / maxf(power_max, 1.0) * 100.0


func altitude_ft() -> float:
	return pos.y * 3.28084


func agl_ft() -> float:
	return maxf(skid_agl, 0.0) * 3.28084


func vs_fpm() -> float:
	return vel.y * 196.85


func ias_kt() -> float:
	return ias() * 1.94384


func gs_kt() -> float:
	return ground_speed() * 1.94384


## Hover-trim helpers used by the assists (forward = along the nose, right = body right).
func ground_vel_heading() -> Vector2:
	var f := forward()
	var fh := Vector2(f.x, f.z).normalized()
	var rh := Vector2(-fh.y, fh.x)
	var v := Vector2(vel.x, vel.z)
	return Vector2(v.dot(rh), v.dot(fh))   # x = right, y = forward

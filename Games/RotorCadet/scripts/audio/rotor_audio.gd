class_name RotorAudio
extends Node
## Helicopter sound made in code (no recordings): main rotor "whop" and blade slap, tail
## rotor buzz, engine (piston or turbine), gearbox whine, wind, and the low rotor RPM horn.
## Everything follows the flight model: rotor speed, thrust, power, airspeed.

const MIX := 16000.0

var player: AudioStreamPlayer
var pb: AudioStreamGeneratorPlayback
var enabled := true
var blades := 2
var tr_blades := 2
var omega0 := 55.5
var tr_gear := 6.2
var piston := true

# Targets set from the flight model (smoothed per block).
var k_nr := 1.0
var k_thrust := 1.0
var k_slap := 0.0
var k_tail := 0.3
var k_power := 0.6
var k_wind := 0.0
var horn := false
var inside := false

var _nr := 1.0
var _thrust := 1.0
var _slap := 0.0
var _tail := 0.3
var _power := 0.6
var _wind := 0.0
var _vol := 0.0
var _ph_rot := 0.0
var _ph_tr := 0.0
var _ph_eng := 0.0
var _ph_gear := 0.0
var _ph_horn := 0.0
var _lp_wind := 0.0
var _lp_wind2 := 0.0
var _lp_slap := 0.0
var _jitter := 0.0


func setup(spec: Dictionary) -> void:
	var r: Dictionary = spec.get("rotor", {})
	blades = int(r.get("blades", 2))
	omega0 = float(r.get("rpm", 530.0)) * TAU / 60.0
	var tr: Dictionary = spec.get("tail_rotor", {})
	tr_blades = int(tr.get("blades", 2))
	tr_gear = float(tr.get("gear", 6.2))
	piston = str(spec.get("engine", {}).get("type", "piston")) == "piston"
	var gen := AudioStreamGenerator.new()
	gen.mix_rate = MIX
	gen.buffer_length = 0.15
	player = AudioStreamPlayer.new()
	player.stream = gen
	player.volume_db = -3.0
	add_child(player)
	player.play()
	pb = player.get_stream_playback()


func update_from(m: HeliModel, cockpit: bool) -> void:
	var w := m.mass * 9.80665
	k_nr = m.nr
	k_thrust = clampf(m.thrust / w, 0.0, 2.0)
	# Blade slap is loudest in a gentle descent at medium speed (the blades meet their own
	# tip vortices) and in hard pulls.
	var kt := m.ias_kt()
	var desc := clampf(-m.vs() / 2.5, 0.0, 1.0)
	var band := clampf((kt - 15.0) / 20.0, 0.0, 1.0) * clampf((95.0 - kt) / 25.0, 0.0, 1.0)
	k_slap = desc * band + clampf((k_thrust - 1.12) * 2.0, 0.0, 0.8)
	k_tail = clampf(absf(m.tr_thrust) / (w * 0.05), 0.25, 1.4)
	k_power = clampf(m.power_pct() / 100.0, 0.0, 1.2) if m.engine_on else 0.0
	k_wind = clampf(m.air_vel().length() / 40.0, 0.0, 1.6)
	horn = m.engine_on and m.nr < 0.95 and not m.on_ground
	inside = cockpit
	_fill()


func silence() -> void:
	_vol = 0.0
	if player:
		player.volume_db = -80.0


func _fill() -> void:
	if pb == null:
		return
	player.volume_db = -3.0 if enabled else -80.0
	var n := pb.get_frames_available()
	if n <= 0:
		return
	# Smooth the targets once per block.
	_nr = lerpf(_nr, k_nr, 0.25)
	_thrust = lerpf(_thrust, k_thrust, 0.2)
	_slap = lerpf(_slap, k_slap, 0.12)
	_tail = lerpf(_tail, k_tail, 0.2)
	_power = lerpf(_power, k_power, 0.2)
	_wind = lerpf(_wind, k_wind, 0.1)
	var v0 := _vol
	_vol = minf(1.0, _vol + n / MIX)
	var f_rot := omega0 * _nr / TAU
	var d_bp := f_rot * blades / MIX
	var d_tr := f_rot * tr_gear * tr_blades / MIX
	var d_eng := (88.0 if piston else 760.0) * _nr / MIX
	var d_gear := f_rot * 57.0 / MIX
	var d_horn := 620.0 / MIX
	var thump_amp := (0.22 + 0.32 * _thrust) * clampf(_nr * 1.4, 0.0, 1.0)
	var slap_amp := 0.35 * _slap * clampf(_nr, 0.0, 1.0)
	var tail_amp := (0.05 + 0.05 * _tail) * clampf(_nr, 0.0, 1.0) * (0.7 if inside else 1.0)
	var eng_amp := (0.06 + 0.1 * _power) * (1.5 if inside else 1.0)
	var gear_amp := 0.018 * clampf(_nr, 0.0, 1.0) * (1.6 if inside else 1.0)
	var wind_amp := 0.16 * _wind * _wind * (0.5 if inside else 1.0)
	var horn_amp := 0.07 if horn else 0.0
	var wind_k := 0.03 + 0.07 * minf(_wind, 1.0)
	var inv_bp := 1.0 / maxf(d_bp * MIX, 1.0)
	var buf := PackedVector2Array()
	buf.resize(n)
	for i in n:
		var g := lerpf(v0, _vol, float(i) / n)
		# Main rotor: one soft low "whop" per blade pass, plus a sharp slap when loaded.
		_ph_rot += d_bp
		if _ph_rot >= 1.0:
			_ph_rot -= 1.0
			_jitter = randf_range(-0.08, 0.08)
		var ts := _ph_rot * inv_bp            # seconds since this blade passed
		var env := exp(-_ph_rot * 7.0)
		var s := sin(TAU * (62.0 + _jitter * 40.0) * ts) * env * thump_amp
		var nz := randf() * 2.0 - 1.0
		_lp_slap += (nz - _lp_slap) * 0.55
		s += _lp_slap * exp(-_ph_rot * 26.0) * slap_amp
		# Tail rotor buzz (a few harmonics).
		_ph_tr = fmod(_ph_tr + d_tr, 1.0)
		var pt := TAU * _ph_tr
		s += (sin(pt) + 0.45 * sin(2.0 * pt)) * tail_amp * (0.8 + 0.4 * env)
		# Engine.
		_ph_eng = fmod(_ph_eng + d_eng, 1.0)
		var pe := TAU * _ph_eng
		if piston:
			s += (sin(pe) + 0.55 * sin(2.0 * pe) + 0.3 * sin(3.0 * pe)) * eng_amp + nz * eng_amp * 0.25 * exp(-_ph_eng * 5.0)
		else:
			s += sin(pe * 4.0) * eng_amp * 0.35 + nz * eng_amp * 0.3
		# Gearbox whine.
		_ph_gear = fmod(_ph_gear + d_gear, 1.0)
		s += sin(TAU * _ph_gear) * gear_amp
		# Wind (filtered noise).
		_lp_wind += (nz - _lp_wind) * wind_k
		_lp_wind2 += (_lp_wind - _lp_wind2) * wind_k
		s += _lp_wind2 * wind_amp * 3.0
		# Low rotor RPM horn: a steady square tone.
		if horn_amp > 0.0:
			_ph_horn = fmod(_ph_horn + d_horn, 1.0)
			s += (horn_amp if _ph_horn < 0.5 else -horn_amp)
		s = clampf(s * g, -0.95, 0.95)
		buf[i] = Vector2(s, s)
	pb.push_buffer(buf)

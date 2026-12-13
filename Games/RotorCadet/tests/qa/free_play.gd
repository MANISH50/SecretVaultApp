extends Node
## Free-flight play-through (started by boot_free.gd): an obedient beginner flies a short circuit with Easy hover.
##   FREE=<spot>[:<assist>[:<weather>]] godot --headless --path . -s res://tests/qa/boot_free.gd
## spot: pad_main | hover | cruise; assist 0 = Easy hover (the circuit assumes it; 1-2 only
## for ABUSE=rollover); weather clear | cloudy.
## ABUSE=vrs (lever full down in a hover) | rollover (full stick on the pad) | none.
## QA_AIR=<s>: a trace line every <s> seconds; QA_MAXT=<s>: give up after this sim time. Prints one "RESULT OK|FAIL | ..." line.

const DT := 1.0 / 60.0
var f: Node
var t := 0.0
var phase := "start"
var phase_t := 0.0
var notes: Array = []
var trace_every := 0.0
var _next_trace := 0.0
var abuse := ""
var top_kt := 0.0
var landed_fpm := -1.0
var maxt := 600.0


func _ready() -> void:
	var parts := OS.get_environment("FREE").split(":") if OS.get_environment("FREE") != "" else PackedStringArray()
	var spot := parts[0] if parts.size() > 0 and parts[0] != "" else "pad_main"
	GameState.persist = false
	GameState.settings.first_launch_done = true
	GameState.settings.assist = int(parts[1]) if parts.size() > 1 else 0
	GameState.settings.weather = parts[2] if parts.size() > 2 else "clear"
	Graphics.auto_drop = false
	abuse = OS.get_environment("ABUSE")
	if OS.get_environment("QA_MAXT") != "":
		maxt = float(OS.get_environment("QA_MAXT"))
	trace_every = float(OS.get_environment("QA_AIR")) if OS.get_environment("QA_AIR") != "" else 0.0
	GameState.start = {"mode": "free", "region": "training_field", "heli": "sparrow", "spot": spot}
	f = load("res://scenes/flight.tscn").instantiate()
	get_tree().root.add_child.call_deferred(f)


func _go(p: String) -> void:
	phase = p
	phase_t = 0.0


func _finish(ok: bool, why: String) -> void:
	var m: HeliModel = f.m
	print("RESULT %s | %s | t=%.0f s top=%.0f kt landing=%.0f fpm crash=%s | %s" % ["OK" if ok else "FAIL",
		OS.get_environment("FREE"), t, top_kt, landed_fpm, m.crash_reason, why])
	get_tree().quit(0 if ok else 1)


func _process(_d: float) -> void:
	if f == null or not f.is_node_ready():
		return
	if phase == "start":
		f.set_physics_process(false)
		f.audio.enabled = false
		_go("lift" if f.m.skid_agl < 90.0 else "fly")
	for i in 4:
		_step()
		if phase == "done":
			return


func _step() -> void:
	var m: HeliModel = f.m
	var a: HeliAssist = f.assist
	f._physics_process(DT)
	t += DT
	phase_t += DT
	top_kt = maxf(top_kt, m.ias_kt())
	if trace_every > 0.0 and t >= _next_trace:
		_next_trace += trace_every
		print("  air t=%.0f %s agl=%.1f ias=%.0f vs=%.0f hdg=%.0f roll=%.0f pwr=%.0f%% %s" % [t, phase, m.skid_agl, m.ias_kt(), m.vs_fpm(), m.heading_deg(), m.roll_deg(), m.power_pct(), a.protect])
	if m.crashed:
		var was := phase
		phase = "done"
		_finish(abuse == "rollover" and a.level >= 1, "crashed in phase %s" % was)
		return
	if t > maxt:
		phase = "done"
		_finish(false, "timed out")
		return
	var lever: CollectiveLever = f.lever
	var pad: CyclicPad = f.pad
	match phase:
		"lift":
			if abuse == "rollover":
				lever.value = 0.4 if a.level == 0 else 0.45
				pad.stick = Vector2(1, 0)
				if phase_t > 10.0:
					phase = "done"
					_finish(a.level == 0, "no rollover after 10 s of full stick (expected for Easy hover)")
				return
			lever.value = 0.6
			if m.skid_agl > 100.0:
				lever.value = 0.0
				_go("hover")
		"hover":
			if abuse == "vrs" and phase_t > 3.0:
				lever.value = -1.0
				if m.vrs > 0.5:
					phase = "done"
					_finish(false, "vortex ring state reached (%.2f)" % m.vrs)
				elif m.on_ground and phase_t > 6.0:
					phase = "done"
					landed_fpm = absf(m.touchdown_fpm)
					_finish(landed_fpm < 300.0, "descended straight down without vortex ring")
				return
			# Point the nose south, away from the hills in the north, with the pedals.
			var off := fposmod(m.heading_deg() - 180.0 + 180.0, 360.0) - 180.0
			f.pedals.value = 0.0 if absf(off) < 4.0 else (-0.8 if off > 0.0 else 0.8)
			if phase_t > 6.0 and absf(off) < 4.0:
				f.pedals.value = 0.0
				_go("fly")
		"fly":
			lever.value = _keep_clear(m)
			pad.stick = Vector2(0, 0.8)
			if phase_t > 40.0:
				_go("turn")
		"turn":
			lever.value = _keep_clear(m)
			pad.stick = Vector2(1.0, 0.8)
			if phase_t > 14.0:
				_go("slow")
		"slow":
			# Fly back to the main pad and stop over it, like the coach will teach.
			lever.value = _keep_clear(m)
			var to := Vector2(-m.pos.x, -m.pos.z)
			var fwd := Vector2(m.forward().x, m.forward().z).normalized()
			var right := Vector2(-fwd.y, fwd.x)
			var want := Vector2(to.dot(right), to.dot(fwd))
			var dist := to.length()
			var bearing := atan2(want.x, want.y)
			if dist > 60.0:
				# Turn toward the pad with the stick, faster when far away.
				pad.stick = Vector2(clampf(bearing * 1.5, -1.0, 1.0), clampf(dist / 400.0, 0.25, 0.8) * maxf(0.0, cos(bearing)))
			else:
				pad.stick = (want / 40.0).limit_length(0.12) if dist > 1.5 else Vector2.ZERO
			if dist < 3.0 and m.gs_kt() < 2.0:
				_go("descend")
		"descend":
			pad.stick = Vector2.ZERO
			lever.value = -1.0 if m.skid_agl > 60.0 or phase_t > 2.0 else 0.0
			if m.on_ground and m.skid_load > 0.5:
				landed_fpm = absf(m.touchdown_fpm)
				lever.value = 0.0
				_go("settle")
		"settle":
			if phase_t > 4.0:
				phase = "done"
				var off := Vector2(m.pos.x, m.pos.z).length()
				var ok := landed_fpm < 300.0 and a.on_ground_mode and top_kt > 40.0 and off < 8.0
				_finish(ok, ("circuit flown, landed %.1f m from the pad centre" if ok else "landing or settle not as expected (%.1f m off)") % off)


## Like a pilot watching the hills: climb when the ground comes within 80 m.
func _keep_clear(m: HeliModel) -> float:
	return 0.7 if m.skid_agl < 80.0 else 0.0

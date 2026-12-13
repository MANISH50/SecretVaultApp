extends Node
## Headless test suite. Run (always into a file: a parse error makes the run hang silently):
##   godot --headless --path . res://tests/run_tests.tscn > log 2>&1
## Only some tests: ONLY=test_hover_trim,test_pack_job ... Exits with code 0 when all pass.

const DT := 1.0 / 60.0
const KT := 0.514444

const ALL := [
	"test_data", "test_hover_trim", "test_ground_effect", "test_etl", "test_vrs",
	"test_vrs_protection", "test_gust_hold", "test_takeoff_landing", "test_forward_flight",
	"test_turn", "test_slope", "test_rollover", "test_hard_landing", "test_water",
	"test_region", "test_graphics_levels", "test_no_scripts_guard", "test_pack_job",
	"test_packs_flow", "test_flight_scene", "test_menu_scene",
]

var failures := 0
var passes := 0


func check(cond: bool, name: String, detail := "") -> void:
	if cond:
		passes += 1
		print("  PASS  ", name, ("  (" + detail + ")") if detail != "" else "")
	else:
		failures += 1
		print("  FAIL  ", name, ("  (" + detail + ")") if detail != "" else "")


func _ready() -> void:
	GameState.persist = false
	GameState.settings.first_launch_done = true
	Graphics.auto_drop = false
	var tests: Array = ALL
	if OS.get_environment("ONLY") != "":
		tests = Array(OS.get_environment("ONLY").split(","))
	print("== RotorCadet tests ==")
	for n in tests:
		print("-- ", n)
		await call(str(n))
	print("== %d passed, %d failed ==" % [passes, failures])
	get_tree().quit(1 if failures > 0 else 0)


# ------------------------------------------------------------------ helpers

func spec() -> Dictionary:
	return GameState.heli_spec("sparrow")


func heli(ground: Object = null) -> HeliModel:
	var m := HeliModel.new(spec())
	m.ground = ground if ground != null else FlatGround.new()
	return m


func helper(level := 0) -> HeliAssist:
	var a := HeliAssist.new()
	a.setup(spec())
	a.level = level
	return a


## Runs the helicopter; `each` (optional) is called after every step with the time.
func fly(m: HeliModel, a: HeliAssist, secs: float, each := Callable()) -> void:
	var t := 0.0
	while t < secs and not m.crashed:
		if a != null:
			a.update(m, DT)
		m.step(DT)
		t += DT
		if each.is_valid():
			each.call(t)


func avg_power(m: HeliModel, a: HeliAssist, secs: float, last: float) -> float:
	var acc := [0.0, 0]
	fly(m, a, secs, func(t: float) -> void:
		if t > secs - last:
			acc[0] += m.power_rotor
			acc[1] += 1)
	return float(acc[0]) / maxf(float(acc[1]), 1.0)


## Beginner stick value that asks for this forward speed.
func stick_for(a: HeliAssist, v: float) -> float:
	var s := 0.5
	for i in 40:
		var f := a.max_fwd * (0.15 * s + 0.85 * s * s * s) - v
		s -= f / (a.max_fwd * (0.15 + 2.55 * s * s))
	return clampf(s, 0.0, 1.0)


func hover_at(height: float, ground: Object = null) -> Array:
	var m := heli(ground)
	var a := helper(0)
	m.place_in_air(Vector3(0, height + 1.08, 0), 0.0, 0.0)
	m.collective = 0.5
	a.reset(m)
	return [m, a]


# ------------------------------------------------------------------ data

func test_data() -> void:
	check(GameState.helis.has("sparrow"), "helicopters.json has the Sparrow")
	for id in GameState.helis:
		var h: Dictionary = GameState.helis[id]
		check(float(h.get("mass_max", 0)) > float(h.get("mass_empty", 0)) and float(h.rotor.get("radius", 0)) > 1.0,
			"%s: masses and rotor make sense" % id)
		check(str(h.get("visual", {}).get("model", "res://dlc/")).begins_with("res://dlc/"), "%s: model comes from a pack" % id)
	check(bool(spec().get("free", false)), "the Sparrow is in the free version")
	var lay := GameState.region_layout("training_field")
	var pad_ids: Array = lay.get("pads", []).map(func(p): return str(p.id))
	check(pad_ids.has("pad_main"), "Training Field has the main pad")
	check(lay.get("spots", {}).has_all(["pad_main", "hover", "cruise"]), "Training Field has the three start spots")
	var cfg = GameState._read_json("res://data/packs_config.json")
	for k in ["base_url_dev", "base_url_stable"]:
		var u := str(cfg.get(k, "")) if cfg is Dictionary else ""
		check(u.begins_with("https://github.com/") and u.ends_with("/"), "packs_config %s is a GitHub release folder" % k, u)
	var cr = GameState._read_json("res://data/credits.json")
	var tex: Array = cr.get("textures", []) if cr is Dictionary else []
	check(tex.size() >= 4 and tex.all(func(x): return str(x.get("licence", "")) == "CC0" and str(x.get("page", "")).begins_with("https://")),
		"credits list CC0 textures with their pages", "%d" % tex.size())
	var pj = GameState._read_json("res://dlc/core/pack.json")
	check(pj is Dictionary and pj.get("id") == "core" and int(pj.get("version", 0)) >= 1 and not bool(pj.get("full", true)),
		"core pack.json: id, version, free")


# ------------------------------------------------------------------ flight model

func test_hover_trim() -> void:
	var h := hover_at(60.0)
	var m: HeliModel = h[0]
	var a: HeliAssist = h[1]
	var p0 := m.pos
	var pw := avg_power(m, a, 25.0, 5.0)
	var drift := Vector2(m.pos.x - p0.x, m.pos.z - p0.z).length()
	var info := "power %.0f%% drift %.2f m dh %.2f m nr %.1f%% coll %.2f" % [pw / m.power_max * 100.0, drift, m.pos.y - p0.y, m.nr_pct(), m.collective]
	check(not m.crashed and drift < 0.5 and absf(m.pos.y - p0.y) < 0.5, "hands-off hover holds the spot", info)
	check(pw > 0.55 * m.power_max and pw < 0.95 * m.power_max, "hover needs 55-95% power", info)
	check(m.nr > 0.97 and m.nr < 1.03, "the governor holds rotor rpm", info)


func test_ground_effect() -> void:
	var h := hover_at(60.0)
	var oge := avg_power(h[0], h[1], 25.0, 5.0)
	check((h[0] as HeliModel).ige > 0.995, "no ground effect at 60 m", "%.4f" % (h[0] as HeliModel).ige)
	h = hover_at(1.0)
	var m: HeliModel = h[0]
	var ige := avg_power(m, h[1], 25.0, 5.0)
	var info := "IGE %.0f W, OGE %.0f W, ratio %.3f, ige %.3f, skid %.2f m" % [ige, oge, ige / oge, m.ige, m.skid_agl]
	check(ige < 0.97 * oge and m.ige < 0.97, "ground effect: a 1 m hover needs less power", info)


func test_etl() -> void:
	var h := hover_at(150.0)
	var hov := avg_power(h[0], h[1], 25.0, 5.0)
	var pw := {}
	for kt: float in [20.0, 40.0, 80.0]:
		var m := heli()
		var a := helper(0)
		m.place_in_air(Vector3(0, 150, 0), 0.0, kt * KT)
		m.collective = 0.5
		a.reset(m)
		a.stick = Vector2(0, stick_for(a, kt * KT))
		pw[kt] = avg_power(m, a, 40.0, 8.0)
		if kt == 20.0:
			check(m.etl > 0.9 and absf(m.ias_kt() - 20.0) < 2.0, "fully in translational lift at 20 kt", "etl %.2f ias %.1f" % [m.etl, m.ias_kt()])
	var info := "hover %.0f, 20 kt %.0f, 40 kt %.0f, 80 kt %.0f W" % [hov, pw[20.0], pw[40.0], pw[80.0]]
	check(pw[20.0] < 0.85 * hov, "translational lift: 20 kt needs much less power than a hover", info)
	check(pw[40.0] < pw[20.0] and pw[40.0] < pw[80.0], "the power curve has its bucket near 40 kt", info)


func _vrs_peak(descent: float, fwd: float) -> float:
	var m := heli()
	m.place_in_air(Vector3(0, 800, 0), 0.0, 0.0)
	m.collective = 0.42
	var peak := 0.0
	var t := 0.0
	while t < 3.0:
		m.vel = Vector3(0, -descent, -fwd)
		m.step(DT)
		t += DT
		peak = maxf(peak, m.vrs)
	return peak


func test_vrs() -> void:
	var steep := _vrs_peak(7.0, 0.0)
	var gentle := _vrs_peak(1.5, 0.0)
	var moving := _vrs_peak(7.0, 40.0 * KT)
	var info := "7 m/s down %.2f, 1.5 m/s down %.2f, 7 m/s down at 40 kt %.2f" % [steep, gentle, moving]
	check(steep > 0.8, "vortex ring state: steep slow descent", info)
	check(gentle < 0.4, "no vortex ring in a gentle descent", info)
	check(moving < 0.1, "no vortex ring with forward speed", info)


func test_vrs_protection() -> void:
	var h := hover_at(150.0)
	var m: HeliModel = h[0]
	var a: HeliAssist = h[1]
	fly(m, a, 3.0)
	a.lever = -1.0
	var worst := [0.0, 0.0, false]
	fly(m, a, 25.0, func(_t: float) -> void:
		worst[0] = minf(worst[0], m.vel.y)
		worst[1] = maxf(worst[1], m.vrs)
		worst[2] = worst[2] or a.protect == "vrs")
	var info := "fastest descent %.1f m/s, vrs peak %.2f" % [worst[0], worst[1]]
	check(not m.crashed and worst[0] > -a.slow_descent * 1.35 and float(worst[1]) < 0.4 and bool(worst[2]),
		"Beginner keeps a slow vertical descent out of vortex ring state", info)


func test_gust_hold() -> void:
	var h := hover_at(20.0)
	var m: HeliModel = h[0]
	var a: HeliAssist = h[1]
	m.wind = Vector3(1, 0, 0.3).normalized() * 15.0 * KT * 0.7
	fly(m, a, 15.0)
	var p0 := m.pos
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var st := {"goal": Vector3.ZERO, "drift": 0.0, "dh": 0.0}
	fly(m, a, 60.0, func(_t: float) -> void:
		if rng.randf() < 0.7 * DT:
			st.goal = Vector3(rng.randfn(0, 1.0), rng.randfn(0, 0.3), rng.randfn(0, 1.0)) * 15.0 * KT * 0.3
		m.gust = m.gust.lerp(st.goal, 1.0 - exp(-0.8 * DT))
		st.drift = maxf(st.drift, Vector2(m.pos.x - p0.x, m.pos.z - p0.z).length())
		st.dh = maxf(st.dh, absf(m.pos.y - p0.y)))
	check(not m.crashed and float(st.drift) < 2.0 and float(st.dh) < 1.0, "easy hover holds within 2 m in 15 kt gusts for 60 s",
		"drift %.2f m, height %.2f m" % [st.drift, st.dh])


func _lift_to(m: HeliModel, a: HeliAssist, agl: float) -> float:
	var t := 0.0
	while m.skid_agl < agl and t < 30.0 and not m.crashed:
		a.update(m, DT)
		m.step(DT)
		t += DT
	return t


func _land(m: HeliModel, a: HeliAssist) -> float:
	var td := m.touchdowns
	var t := 0.0
	while m.touchdowns == td and t < 40.0 and not m.crashed:
		a.update(m, DT)
		m.step(DT)
		t += DT
	return t


func test_takeoff_landing() -> void:
	for release_at_touchdown in [false, true]:
		var tag := "lever let go at touchdown" if release_at_touchdown else "lever held down"
		var m := heli()
		var a := helper(0)
		m.place_on_ground(0, 0, 0.0)
		a.reset(m)
		fly(m, a, 2.0)
		check(m.on_ground and m.skid_load > 0.9, "%s: sits on its skids, rotor turning" % tag)
		a.lever = 0.6
		var t := _lift_to(m, a, 5.0)
		check(t < 10.0 and not m.crashed, "%s: lifts off and climbs to 5 m" % tag, "%.1f s" % t)
		a.lever = 0.0
		var h0 := m.pos.y
		fly(m, a, 10.0)
		check(absf(m.pos.y - h0) < 0.5 and Vector2(m.pos.x, m.pos.z).length() < 1.0, "%s: holds the hover" % tag,
			"dh %.2f drift %.2f" % [m.pos.y - h0, Vector2(m.pos.x, m.pos.z).length()])
		a.lever = -1.0
		_land(m, a)
		var fpm := absf(m.touchdown_fpm)
		check(not m.crashed and fpm < 300.0, "%s: cushioned touchdown" % tag, "%.0f fpm" % fpm)
		a.lever = 0.0 if release_at_touchdown else -1.0
		fly(m, a, 2.0)
		a.lever = 0.0
		fly(m, a, 4.0)
		check(m.on_ground and a.on_ground_mode and m.collective < 0.05 and m.skid_load > 0.9, "%s: settles, lever down" % tag,
			"load %.2f coll %.2f" % [m.skid_load, m.collective])


func test_forward_flight() -> void:
	var h := hover_at(150.0)
	var m: HeliModel = h[0]
	var a: HeliAssist = h[1]
	fly(m, a, 3.0)
	var h0 := m.pos.y
	a.stick = Vector2(0, 1)
	var top := [0.0]
	fly(m, a, 60.0, func(_t: float) -> void: top[0] = maxf(top[0], m.ias_kt()))
	check(not m.crashed and float(top[0]) > 75.0 and absf(m.pos.y - h0) < 30.0 and absf(m.heading_deg()) < 5.0,
		"full stick: speeds up past 75 kt, level and straight",
		"top %.0f kt, dh %.0f m, hdg %.1f" % [top[0], m.pos.y - h0, m.heading_deg()])
	a.stick = Vector2.ZERO
	fly(m, a, 50.0)
	check(not m.crashed and m.gs_kt() < 3.0 and a.hold_active, "stick let go: slows to a hover and holds the spot",
		"%.1f kt" % m.gs_kt())


func test_turn() -> void:
	var m := heli()
	var a := helper(0)
	m.place_in_air(Vector3(0, 200, 0), 0.0, 60.0 * KT)
	m.collective = 0.5
	a.reset(m)
	var s := stick_for(a, 60.0 * KT)
	a.stick = Vector2(0, s)
	fly(m, a, 10.0)
	var hdg0 := m.heading_deg()
	var h0 := m.pos.y
	a.stick = Vector2(1, s)
	var bank := [0.0]
	fly(m, a, 10.0, func(_t: float) -> void: bank[0] = maxf(bank[0], absf(m.roll_deg())))
	var turned := fposmod(m.heading_deg() - hdg0, 360.0)
	check(not m.crashed and turned > 45.0 and turned < 200.0, "full right stick turns right", "%.0f deg in 10 s" % turned)
	check(float(bank[0]) <= 34.0 and absf(m.pos.y - h0) < 30.0, "bank stays within 30 deg, height held",
		"bank %.1f dh %.0f" % [bank[0], m.pos.y - h0])


func test_slope() -> void:
	for deg: float in [6.0, 14.0]:
		for side in [true, false]:
			var g := FlatGround.new()
			var k := tan(deg_to_rad(deg))
			g.slope = Vector2(k, 0) if side else Vector2(0, k)
			var m := heli(g)
			var a := helper(0)
			m.place_on_ground(0, 0, 0.0)
			a.reset(m)
			var p0 := m.pos
			fly(m, a, 10.0)
			check(not m.crashed and m.on_ground and (m.pos - p0).length() < 0.15,
				"stands still on a %.0f deg %s slope" % [deg, "side" if side else "nose"], "moved %.3f m" % (m.pos - p0).length())


func test_rollover() -> void:
	var m := heli()
	var a := helper(2)
	m.place_on_ground(0, 0, 0.0)
	a.reset(m)
	a.lever = 0.45
	a.stick = Vector2(1, 0)
	fly(m, a, 6.0)
	check(m.crashed and m.crash_reason in ["rollover", "rotor_strike"], "Pro: full cyclic on the ground rolls it over", m.crash_reason)
	m = heli()
	a = helper(0)
	m.place_on_ground(0, 0, 0.0)
	a.reset(m)
	fly(m, a, 1.0)
	a.lever = 0.4
	a.stick = Vector2(1, 0)
	fly(m, a, 8.0)
	check(not m.crashed and absf(m.roll_deg()) < 20.0, "Beginner: the same input lifts off level", "roll %.1f" % m.roll_deg())


func test_hard_landing() -> void:
	var m := heli()
	var a := helper(2)
	m.place_in_air(Vector3(0, 11.08, 0), 0.0, 0.0)
	m.t = 5.0
	a.reset(m)
	a.lever = 0.0
	fly(m, a, 6.0)
	check(m.crashed and m.crash_reason == "hard_landing", "a 10 m drop with the lever down is a hard landing",
		"%s %.0f fpm" % [m.crash_reason, m.touchdown_fpm])


func test_water() -> void:
	var g := FlatGround.new()
	g.water_level = 0.5
	g.water_x_min = -1e6
	var h := hover_at(11.0, g)
	var m: HeliModel = h[0]
	var a: HeliAssist = h[1]
	check(m.surface_h(0, 0) > 0.4, "the surface under the helicopter is the water")
	fly(m, a, 3.0)
	a.lever = -1.0
	fly(m, a, 30.0)
	check(m.crashed and m.crash_reason == "water", "setting down on water ends the flight", m.crash_reason)


# ------------------------------------------------------------------ world

func test_region() -> void:
	var r := RegionData.load_region("training_field")
	check(r.ok, "Training Field heights load (run tools/bake_region.py if this fails)")
	var hp := float(r.meta.get("flats", {}).get("heliport", -1.0))
	check(absf(r.height_at(0, 0) - hp) < 0.3 and r.normal_at(0, 0).y > 0.99, "the heliport is flat at its baked height",
		"%.2f vs %.2f" % [r.height_at(0, 0), hp])
	check(r.is_paved(0, 0) and r.is_paved(46, 18) and r.is_paved(6, 21), "pads and apron are paved")
	check(not r.is_paved(300, 300) and not r.is_paved(-230, 60), "fields and the grass hover square are not paved")
	check(r.surface_kind(0, 0) == "concrete" and r.surface_kind(-640, -460) == "water", "surface kinds: concrete pad, pond water")
	check(r.water_at(-640, -460) > r.height_at(-640, -460), "the pond has water above its bed")
	var cz := r.clear_zones()
	var rects := 0
	for c in cz:
		if c.a < 0.0:
			rects += 1
	check(cz.size() >= 9 and cz.size() <= 16 and rects == 1, "grass is cleared from pads, apron and buildings", "%d zones" % cz.size())


func test_graphics_levels() -> void:
	check(Graphics.level_for_gpu("Adreno (TM) 740", "Android") == 3, "Adreno 740 guesses Ultra")
	check(Graphics.level_for_gpu("Adreno (TM) 650", "Android") == 2, "Adreno 650 guesses High")
	check(Graphics.level_for_gpu("Mali-G52 MC2", "Android") == 1, "Mali-G52 guesses Medium")
	check(Graphics.level_for_gpu("PowerVR Rogue GE8320", "Android") == 0, "PowerVR guesses Lite")
	check(Graphics.level_for_gpu("llvmpipe (LLVM 15)", "Linux") == 2, "software rendering guesses High")
	var mk := func(gpu_ms: float, frame_ms: float) -> Array:
		var s: Array = []
		for i in 100:
			s.append([frame_ms, (60.0 if i < 20 else gpu_ms), 3.0])
		return s
	check(Graphics.pick_level(mk.call(8.0, 16.0), 3) == 3, "fast phone: Ultra")
	check(Graphics.pick_level(mk.call(15.0, 16.0), 3) == 2, "mid-range phone: High")
	check(Graphics.pick_level(mk.call(25.0, 33.0), 3) == 1, "slower phone: Medium")
	check(Graphics.pick_level(mk.call(40.0, 50.0), 3) == 0, "slow phone: Lite")
	check(Graphics.pick_level(mk.call(8.0, 16.0), 1) == 2, "never more than one level above the chip guess")
	check(Graphics.pick_level(mk.call(0.0, 25.0), 3) == 1, "no GPU timing: uses the frame time")
	check(Graphics.pick_level([], 2) == 2, "too few frames: keeps the guess")


func test_no_scripts_guard() -> void:
	var root := Node3D.new()
	var child := MeshInstance3D.new()
	root.add_child(child)
	check(HeliVisual._no_scripts(root), "a plain model passes")
	var s := GDScript.new()
	s.source_code = "extends MeshInstance3D\n"
	s.reload()
	child.set_script(s)
	check(not HeliVisual._no_scripts(root), "a model with a script is refused")
	root.free()


# ------------------------------------------------------------------ packs

func _blob(n: int, seed_v: int) -> PackedByteArray:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_v
	var b := PackedByteArray()
	b.resize(n)
	for i in n:
		b[i] = rng.randi() & 255
	return b


func _sha(b: PackedByteArray) -> String:
	var h := HashingContext.new()
	h.start(HashingContext.HASH_SHA256)
	h.update(b)
	return h.finish().hex_encode()


func _pump(srv: HttpTestServer, done: Callable, secs := 20.0) -> void:
	var t0 := Time.get_ticks_msec()
	while not done.call() and Time.get_ticks_msec() - t0 < secs * 1000.0:
		srv.poll()
		OS.delay_msec(1)


func _job(srv: HttpTestServer, path: String, file: String, data: PackedByteArray) -> PackJob:
	var j := PackJob.new()
	j.path = file
	j.expect_bytes = data.size()
	j.expect_sha = _sha(data)
	j.start(srv.url(path))
	_pump(srv, func() -> bool:
		j.poll()
		return j.finished)
	return j


func test_pack_job() -> void:
	var srv := HttpTestServer.new()
	check(srv.start(), "test server listens", "port %d" % srv.port)
	var data := _blob(1500 * 1024 + 7, 11)
	srv.files["a.pck"] = data
	var dir := "user://test_downloads/"
	DirAccess.make_dir_recursive_absolute(dir)
	for f in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir + f)

	var j := _job(srv, "/a.pck", dir + "a.pck", data)
	check(j.error == "" and FileAccess.get_file_as_bytes(dir + "a.pck") == data, "full download, SHA-256 checked", j.error)

	srv.requests.clear()
	j = _job(srv, "/drop/a.pck", dir + "b.pck", data)
	var ranges: Array = srv.requests.map(func(r): return int(r.range))
	check(j.error == "" and FileAccess.get_file_as_bytes(dir + "b.pck") == data, "dropped connection: resumes and completes", j.error)
	check(srv.requests.size() == 2 and ranges[1] > 0, "the resume asks only for the missing part", str(ranges))

	j = _job(srv, "/bad/a.pck", dir + "c.pck", data)
	check(j.error.contains("damaged") and not FileAccess.file_exists(dir + "c.pck") and not FileAccess.file_exists(dir + "c.pck.part"),
		"a damaged file is refused and deleted", j.error)

	j = _job(srv, "/redirect/a.pck", dir + "d.pck", data)
	check(j.error == "" and FileAccess.file_exists(dir + "d.pck"), "follows a relative redirect on the same port", j.error)
	j = _job(srv, "/away/a.pck", dir + "e.pck", data)
	check(j.error == "" and FileAccess.file_exists(dir + "e.pck"), "follows an absolute redirect", j.error)

	j = _job(srv, "/missing.pck", dir + "f.pck", data)
	check(j.error.contains("404"), "a missing file reports the server's answer", j.error)

	# A stale partial file bigger than the real one: the server says 416, start again.
	var big := FileAccess.open(dir + "g.pck.part", FileAccess.WRITE)
	big.store_buffer(_blob(16, 3))
	big.close()
	var small := _blob(10, 5)
	srv.files["small.pck"] = small
	j = _job(srv, "/small.pck", dir + "g.pck", small)
	check(j.error == "" and FileAccess.get_file_as_bytes(dir + "g.pck") == small, "a partial file that no longer fits is thrown away", j.error)

	srv.files["m.json"] = '{"packs": []}'.to_utf8_buffer()
	j = PackJob.new()
	j.to_memory = true
	j.start(srv.url("/m.json?nocache=1"))
	_pump(srv, func() -> bool:
		j.poll()
		return j.finished)
	check(j.error == "" and j.body.get_string_from_utf8() == '{"packs": []}', "small files download into memory", j.error)

	srv.stop()
	for f in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir + f)


func _test_pack(path: String) -> void:
	var p := PCKPacker.new()
	p.pck_start(path)
	var tmp := "user://unit_pack_tmp/"
	DirAccess.make_dir_recursive_absolute(tmp)
	var hello := FileAccess.open(tmp + "hello.txt", FileAccess.WRITE)
	hello.store_string("hello from a pack")
	hello.close()
	var idx := FileAccess.open(tmp + "pack_index.json", FileAccess.WRITE)
	idx.store_string('{"id": "unit_test", "files": []}')
	idx.close()
	p.add_file("res://dlc/unit_test/hello.txt", ProjectSettings.globalize_path(tmp + "hello.txt"))
	p.add_file("res://dlc/unit_test/pack_index.json", ProjectSettings.globalize_path(tmp + "pack_index.json"))
	p.flush()


func test_packs_flow() -> void:
	var srv := HttpTestServer.new()
	srv.start()
	var root := "user://test_packs/"
	DirAccess.make_dir_recursive_absolute(root)
	for f in DirAccess.get_files_at(root):
		DirAccess.remove_absolute(root + f)
	_test_pack("user://unit_test-sd-v1.pck")
	var pck := FileAccess.get_file_as_bytes("user://unit_test-sd-v1.pck")
	DirAccess.remove_absolute("user://unit_test-sd-v1.pck")
	srv.files["unit_test-sd-v1.pck"] = pck
	var manifest := {"format": 1, "packs": [
		{"id": "unit_test", "title": "Unit test", "version": 1, "full": false, "min_app": 1,
			"variants": {"sd": {"file": "unit_test-sd-v1.pck", "bytes": pck.size(), "sha256": _sha(pck)}}},
		{"id": "future", "title": "Future", "version": 1, "min_app": 99, "variants": {"sd": {"file": "x.pck", "bytes": 1}}},
	]}
	srv.files["manifest.json"] = JSON.stringify(manifest).to_utf8_buffer()

	var keep_root := Packs.root
	var keep_url := Packs.base_url
	Packs.use_root(root)
	Packs.base_url = srv.url("/")
	Packs.refresh_manifest()
	_pump(srv, func() -> bool:
		Packs._process(DT)
		return Packs.manifest_status != "loading")
	check(Packs.manifest_status == "ok" and Packs.manifest_pack("unit_test").size() > 0, "reads the manifest", Packs.manifest_status)
	check(FileAccess.file_exists(root + "manifest.json"), "keeps a copy of the manifest for offline use")
	check(Packs.download("future") != "", "a pack for a newer app is refused")
	check(Packs.info("future").too_new, "the Downloads list marks it")
	check(Packs.download("nope") != "", "an unknown pack is refused")

	check(Packs.info("unit_test").state == "remote", "not installed yet")
	var done := []
	var on_done := func(id: String, ok: bool, msg: String) -> void: done.append([id, ok, msg])
	Packs.pack_done.connect(on_done)
	check(Packs.download("unit_test", "sd") == "", "download starts")
	check(Packs.info("unit_test").state == "downloading", "shown as downloading")
	_pump(srv, func() -> bool:
		Packs._process(DT)
		return not Packs.busy())
	Packs.pack_done.disconnect(on_done)
	check(done.size() == 1 and done[0][1], "download finishes", str(done))
	check(Packs.is_installed("unit_test") and FileAccess.get_file_as_string("res://dlc/unit_test/hello.txt") == "hello from a pack",
		"the pack is mounted and its files can be read")
	check(Packs.info("unit_test").state == "installed" and Packs.installed_bytes() == pck.size(), "listed as installed with its size")

	var msg := Packs.remove("unit_test")
	check(msg.contains("next start") and Packs.info("unit_test").state == "restart", "removing a mounted pack waits for a restart", msg)
	check(FileAccess.file_exists(root + "unit_test-sd-v1.pck"), "the file stays until then")
	Packs._apply_pending()
	check(not FileAccess.file_exists(root + "unit_test-sd-v1.pck"), "the next start deletes it")

	var keep_variant := str(GameState.settings.art_variant)
	GameState.settings.art_variant = ""
	check(Packs.variant_for_level(0) == "sd" and Packs.variant_for_level(1) == "sd", "Lite and Medium get Standard art")
	check(Packs.variant_for_level(2) == "hd" and Packs.variant_for_level(3) == "hd", "High and Ultra get HD art")
	GameState.settings.art_variant = "sd"
	check(Packs.variant_for_level(3) == "sd", "the player's choice wins")
	GameState.settings.art_variant = keep_variant
	check(Packs.size_text(25 * 1048576) == "25 MB" and Packs.size_text(3 * 1073741824) == "3.0 GB", "sizes read as MB and GB")

	srv.stop()
	Packs.use_root(keep_root)
	Packs.base_url = keep_url
	for f in DirAccess.get_files_at(root):
		DirAccess.remove_absolute(root + f)


# ------------------------------------------------------------------ scenes

func test_flight_scene() -> void:
	var keep := Graphics.level
	for q in [0, 3]:
		Graphics.set_level(q, false)
		GameState.settings.assist = 0
		GameState.start = {"mode": "free", "region": "training_field", "heli": "sparrow", "spot": "pad_main"}
		var f: Node = load("res://scenes/flight.tscn").instantiate()
		add_child(f)
		await get_tree().process_frame
		f.set_physics_process(false)
		f.audio.enabled = false
		var m: HeliModel = f.m
		check(m.on_ground and not m.crashed, "level %d: starts on the main pad" % q)
		f.lever.value = 0.6
		var t := 0.0
		while t < 20.0 and m.skid_agl < 8.0 and not m.crashed:
			f._physics_process(DT)
			t += DT
		f.lever.value = 0.0
		for i in 600:
			f._physics_process(DT)
		await get_tree().process_frame
		check(not m.crashed and m.skid_agl > 6.0 and m.skid_agl < 11.0, "level %d: lifts off and hovers with the touch lever" % q,
			"agl %.1f" % m.skid_agl)
		check(f.visual != null and f.hud.visible, "level %d: helicopter and HUD are shown" % q)
		f.queue_free()
		await get_tree().process_frame
	Graphics.set_level(keep, false)


func test_menu_scene() -> void:
	GameState.start = {"mode": "free"}
	var mm: Node = load("res://scenes/main_menu.tscn").instantiate()
	add_child(mm)
	await get_tree().process_frame
	var scrolls := mm.find_children("*", "ScrollContainer", true, false)
	var touch := 0
	for s in scrolls:
		for c in s.get_children():
			if c is TouchScroll:
				touch += 1
	check(scrolls.size() >= 1 and touch == scrolls.size(), "every menu list scrolls by touch", "%d lists" % scrolls.size())
	var labels: Array = mm.find_children("*", "Button", true, false).map(func(b): return (b as Button).text)
	check(labels.has("DOWNLOADS") and labels.has("ON THE PAD"), "menu offers free flight and Downloads")
	mm._show_downloads()
	await get_tree().process_frame
	var panels := mm.find_children("*", "VBoxContainer", true, false).filter(func(c): return c is DownloadsPanel)
	check(panels.size() == 1, "the Downloads screen opens")
	mm.queue_free()
	await get_tree().process_frame

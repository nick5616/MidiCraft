extends Node
## Playtest bot: plays the Meadow the way a new player would, through the real
## controls (synthetic key, mouse-look and click events), and measures how it
## feels: does what you aim at get built, how long things take, hitches,
## whether the light lands with the sound, how long until you hear an edit.
##
## There is never dead air: the Tide runs from the first second and every wait
## is spent watching it or building, so a recording is worth watching.
##
##   godot --path . --windowed --resolution 1920x1080 -- --capture --playtest
##   (add --write-movie out.avi --fixed-fps 30 before "--" to record with sound)
##
## Writes user://playtest/report.json and prints a summary.

var main: Node
var t := 0.0 # game seconds since the bot started
var phase := "boot"
var timeline: Array = [] # {t, phase}
var results: Array = [] # {phase, check, ok, detail}
var frame_ms := {} # phase -> PackedFloat32Array
var gpu_ms := {} # phase -> PackedFloat32Array (GPU time per frame)
var rebuild_ms: Array = [] # {phase, ms, items}
var av_err_ms := PackedFloat32Array()
var edit_waits: Array = [] # {placed_t, heard_s, expected_s}
var toasts: Array = [] # {t, text}
var _last_us := 0
var _watch := {} # tag -> {t, expected}
var hitches: Array = [] # {t, phase, ms, pipelines}
var _pipelines := 0
var _log := PackedStringArray() # printed at the end: console writes can stall a frame


func say(line: String) -> void:
	_log.append(line)


func _process(delta: float) -> void:
	t += delta
	var now_us := Time.get_ticks_usec()
	if _last_us > 0:
		if not frame_ms.has(phase):
			frame_ms[phase] = PackedFloat32Array()
		var ms := (now_us - _last_us) / 1000.0
		frame_ms[phase].append(ms)
		if not gpu_ms.has(phase):
			gpu_ms[phase] = PackedFloat32Array()
		gpu_ms[phase].append(RenderingServer.viewport_get_measured_render_time_gpu(get_viewport().get_viewport_rid()))
		var pc := 0
		for info in [RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_CANVAS, RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_MESH,
				RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_SURFACE, RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_DRAW,
				RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_SPECIALIZATION]:
			pc += RenderingServer.get_rendering_info(info)
		if ms > 33.4:
			var vp := get_viewport().get_viewport_rid()
			hitches.append({"t": snappedf(t, 0.01), "phase": phase, "ms": snappedf(ms, 0.1), "pipelines": pc - _pipelines,
				"process_ms": snappedf(Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0, 0.1),
				"physics_ms": snappedf(Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0, 0.1),
				"render_cpu_ms": snappedf(RenderingServer.viewport_get_measured_render_time_cpu(vp) + RenderingServer.get_frame_setup_time_cpu(), 0.1),
				"render_gpu_ms": snappedf(RenderingServer.viewport_get_measured_render_time_gpu(vp), 0.1)})
		_pipelines = pc
	_last_us = now_us
	if t > 180.0 and phase != "timed out":
		# A script error kills the session coroutine; don't run forever.
		begin("timed out")
		check("session finished", false, "stuck in an earlier phase")
		_report()
		get_tree().quit(1)


# ---------------------------------------------------------------------------
# Input primitives

func _send(e: InputEvent) -> void:
	e.device = Player.BOT_DEVICE
	Input.parse_input_event(e)


func wait(sec: float) -> void:
	var end := t + sec
	while t < end:
		await get_tree().process_frame


func frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func key_down(code: Key, down: bool, ctrl := false, shift := false) -> void:
	var e := InputEventKey.new()
	e.physical_keycode = code
	e.keycode = code
	e.pressed = down
	e.ctrl_pressed = ctrl
	e.shift_pressed = shift
	_send(e)


func key(code: Key, ctrl := false, shift := false) -> void:
	key_down(code, true, ctrl, shift)
	await wait(0.06)
	key_down(code, false, ctrl, shift)
	await frames(2)


func mouse(btn: MouseButton, down: bool, pos := Vector2(-1, -1), shift := false) -> void:
	var e := InputEventMouseButton.new()
	e.button_index = btn
	e.pressed = down
	e.shift_pressed = shift
	if pos.x < 0:
		pos = get_viewport().get_visible_rect().size * 0.5
	# Events arrive in window pixels; the viewport maps them through its
	# stretch transform, so send what a real cursor at that spot would.
	pos = get_tree().root.get_final_transform() * pos
	e.position = pos
	e.global_position = pos
	e.button_mask = MOUSE_BUTTON_MASK_LEFT if (down and btn == MOUSE_BUTTON_LEFT) else 0
	_send(e)


func _aim(world: Vector3) -> Vector2:
	var pl: Player = main.player
	var d := world - pl.head.global_position
	return Vector2(atan2(-d.x, -d.z), atan2(d.y, Vector2(d.x, d.z).length()))


func _turn(d: Vector2) -> void:
	var m := InputEventMouseMotion.new()
	m.relative = Vector2(-d.x, -d.y) / Player.MOUSE_SENS
	_send(m)


## Turns the head with mouse-motion events, eased like a hand would, then
## settles exactly on target (a person corrects their aim the same way).
func look_to(world: Vector3, secs := 0.35) -> void:
	var p: Player = main.player
	await get_tree().process_frame
	var start := t
	var y0: float = p._yaw
	var p0: float = p._pitch
	var done := Vector2.ZERO
	while true:
		await get_tree().process_frame
		var aim := _aim(world)
		var total := Vector2(wrapf(aim.x - y0, -PI, PI), aim.y - p0)
		var k := clampf((t - start) / maxf(secs, 0.001), 0.0, 1.0)
		var want := total * smoothstep(0.0, 1.0, k)
		_turn(want - done)
		done = want
		if k >= 1.0:
			break
	for i in 12:
		await get_tree().process_frame
		var aim := _aim(world)
		var err := Vector2(wrapf(aim.x - p._yaw, -PI, PI), aim.y - p._pitch)
		if err.length() < 0.0004:
			break
		_turn(err)
	await frames(1)


## Keeps the eyes on the Tide for a while: the thing worth watching.
func watch_tide(l: Ring, secs: float) -> void:
	var end := t + secs
	while t < end:
		await get_tree().process_frame
		var ph := l.tide_step()
		if ph < 0.0:
			continue
		var at := l.to_global(l.point(ph + 1.0, l.floor_y() + 2.4, l.lane_r(0)))
		var aim := _aim(at)
		var p: Player = main.player
		var err := Vector2(wrapf(aim.x - p._yaw, -PI, PI), aim.y - p._pitch)
		_turn(err * clampf(get_process_delta_time() * 4.0, 0.0, 1.0))


func walk_to(goal: Vector3, timeout := 15.0) -> Dictionary:
	var p: Player = main.player
	var start := t
	var start_pos := p.global_position
	await look_to(Vector3(goal.x, p.head.global_position.y, goal.z), 0.4)
	key_down(KEY_W, true)
	var slow_t := 0.0
	var last := p.global_position
	var t_walk := t
	while t - start < timeout:
		await get_tree().process_frame
		var d := goal - p.global_position
		d.y = 0
		if d.length() < 0.6:
			break
		_turn(Vector2(wrapf(atan2(-d.x, -d.z) - p._yaw, -PI, PI) * 0.25, 0))
		var dt := get_process_delta_time()
		if t - t_walk > 0.6 and dt > 0.0 and Vector2(p.global_position.x - last.x, p.global_position.z - last.z).length() / dt < 2.0:
			slow_t += dt
		last = p.global_position
	key_down(KEY_W, false)
	await wait(0.25)
	var dist := Vector2(goal.x - p.global_position.x, goal.z - p.global_position.z).length()
	return {"secs": t - start, "reached": dist < 1.0, "dist": dist, "stuck_s": slow_t, "meters": start_pos.distance_to(p.global_position)}


# ---------------------------------------------------------------------------
# Bookkeeping

func begin(name: String) -> void:
	phase = name
	timeline.append({"t": snappedf(t, 0.01), "phase": name})
	say("[%6.2f] %s" % [t, name])


func check(name: String, ok: bool, detail := "") -> void:
	results.append({"phase": phase, "check": name, "ok": ok, "detail": detail})
	say("    %s %s %s" % ["ok  " if ok else "MISS", name, detail])


func _on_changed(_ids: Array) -> void:
	var p: Pattern = main.ring.pattern() if main.ring else null
	rebuild_ms.append({"phase": phase, "ms": Ring.last_rebuild_usec / 1000.0, "items": p.items.size() if p else 0})


func _on_hit(h: Dictionary, l: Ring) -> void:
	var ph := l._abs_playhead()
	if ph >= 0.0:
		av_err_ms.append((ph - float(h["step"])) * 15000.0 / main.graph.bpm)
	var tag: int = h["tag"]
	if _watch.has(tag) and l == main.home_ring:
		var w: Dictionary = _watch[tag]
		_watch.erase(tag)
		edit_waits.append({"what": w["what"], "at_t": snappedf(w["t"], 0.01), "heard_s": snappedf(t - w["t"], 0.01), "expected_s": snappedf(w["expected"], 0.01)})


func _hook_ring(l: Ring) -> void:
	if l and not l.note_hit.is_connected(_on_hit):
		l.note_hit.connect(_on_hit.bind(l))


# ---------------------------------------------------------------------------
# Building through the crosshair

func cell_world(l: Ring, x: int, y: int, lane := 0, len := 1.0) -> Vector3:
	return l.to_global(l.cell_center(x, l.row_of(y), lane, len))


## Aim at a cell and click (hold and sweep to stretch). Returns the placed item.
func place_fp(x: int, y: int, lane := 0, stretch_to := -1) -> Dictionary:
	var l: Ring = main.ring
	var b: Builder = main.builder
	await look_to(cell_world(l, x, y, lane), 0.3)
	var fp: FirstPersonBuild = main.fp
	var aimed: bool = not fp.target.is_empty() and fp.target["x"] == x and fp.target["row"] == l.row_of(y)
	var n0: int = l.pattern().items.size()
	mouse(MOUSE_BUTTON_LEFT, true)
	await frames(2)
	if stretch_to > x:
		await look_to(cell_world(l, stretch_to, y, lane), 0.3)
	mouse(MOUSE_BUTTON_LEFT, false)
	await frames(2)
	var placed := {}
	if l.pattern().items.size() == n0 + 1:
		placed = l.pattern().items.back()
	var label := "place %d,%s" % [x, Scale.note_name(y)]
	if placed.is_empty():
		var why := "nothing placed; crosshair on %s" % ("nothing" if fp.target.is_empty() else "%d,%d" % [fp.target["x"], fp.target["row"]])
		if not fp.hover.is_empty():
			why += ", hovering an existing block (click previews it instead)"
		check(label, false, why)
	else:
		check(label, aimed and placed["x"] == x, "landed %d,%s l=%d" % [placed["x"], Scale.note_name(placed["y"]), b.graph.item_len(placed)])
	await wait(0.2)
	return placed


# ---------------------------------------------------------------------------
# Ring view: the bot's cursor

func lv_point(c: Vector2i) -> Vector2:
	var lv: RingView = main.ring_view
	var l: Ring = main.ring
	return lv.to_screen(l.cell_center(c.x, l.row_of(c.y), main.builder.lane))


## Press on one cell, sweep to another, release. Positions are taken from what
## is on screen at that moment, as a hand on a mouse would.
func lv_drag(a: Vector2i, b: Vector2i, shift := false, secs := 0.4) -> void:
	var lv: RingView = main.ring_view
	lv.bot_mouse = lv_point(a)
	await frames(2)
	lv.bot_mouse = lv_point(a)
	mouse(MOUSE_BUTTON_LEFT, true, lv.bot_mouse, shift)
	await frames(1)
	var start := t
	while t - start < secs:
		await get_tree().process_frame
		lv.bot_mouse = lv_point(a).lerp(lv_point(b), clampf((t - start) / secs, 0, 1))
	lv.bot_mouse = lv_point(b)
	await frames(2)
	if OS.get_cmdline_user_args().has("--debug-lv"):
		say("      lv_drag %s->%s  screen %s->%s  hover %s  sel %s  follow %s center %s" % [a, b, lv_point(a), lv_point(b), lv.hover, main.builder.selection, lv._follow, lv.center])
	mouse(MOUSE_BUTTON_LEFT, false, lv.bot_mouse, shift)
	await frames(2)


# ---------------------------------------------------------------------------
# The session

## A short tour of whatever song is loaded (an imported MIDI file, say):
## listen from the dais following the Tide, look round, Ring view, step into
## the phrase the Tide is playing, then rise above the whole ring.
func tour(m: Node) -> void:
	main = m
	Input.use_accumulated_input = false
	var home: Ring = main.home_ring
	await frames(3)
	begin("listen from the dais")
	await watch_tide(home, 7.0)
	begin("look round the song")
	var RS := home.ring_steps()
	for k in 6:
		await look_to(home.to_global(home.point(fposmod(home.tide_step() + RS * (k + 1) / 6.0, RS), home.floor_y() + 2.5, home.lane_r(0))), 0.5)
		await wait(0.25)
	await watch_tide(home, 2.0)
	begin("ring view")
	await key(KEY_TAB)
	await wait(5.0)
	await key(KEY_TAB)
	begin("into the phrase under the Tide")
	var ph := home.playhead()
	var it := {}
	for lane in home.lane_count():
		for x in range(int(ph) + 8, int(ph) + 72):
			var c := home.item_at(posmod(x, home.length_steps()), Pattern.HOME, lane)
			if not c.is_empty() and c["t"] == "p":
				it = c
				break
		if not it.is_empty():
			break
	if not it.is_empty():
		await look_to(home.item_world_center(it), 0.5)
		await key(KEY_F)
		await wait(1.0)
		await watch_tide(main.ring, 6.0)
		await key(KEY_BACKSPACE)
		await wait(1.0)
	begin("rise above it")
	await key(KEY_SPACE)
	await wait(0.12)
	await key(KEY_SPACE)
	key_down(KEY_SPACE, true)
	await watch_tide(home, 2.5)
	key_down(KEY_SPACE, false)
	await watch_tide(home, 6.0)
	_report()
	get_tree().quit()


func run(m: Node) -> void:
	main = m
	Input.use_accumulated_input = false
	RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), true)
	var g: SongGraph = main.graph
	var b: Builder = main.builder
	var home: Ring = main.home_ring
	g.changed.connect(_on_changed)
	b.toast.connect(func(s): toasts.append({"t": snappedf(t, 0.01), "text": s}))
	_hook_ring(home)
	await frames(3)
	say("window %s, viewport %s, stretch %s" % [get_window().size, get_viewport().get_visible_rect().size, get_tree().root.get_final_transform()])

	begin("arrive")
	var cam: Camera3D = main.player.camera
	check("the Ring is in view at spawn", cam.is_position_in_frustum(cell_world(home, 6, 64)))
	check("the world is already playing when you arrive", home.is_playing())
	# Standing at the center, every note is about the same distance away.
	var eye: Vector3 = main.player.head.global_position
	var dmin := 1e9
	var dmax := 0.0
	for it in home.pattern().items:
		var dd := eye.distance_to(home.item_world_center(it))
		dmin = minf(dmin, dd)
		dmax = maxf(dmax, dd)
	check("every note is within reach without walking", dmax < FirstPersonBuild.REACH, "nearest %.1f m, farthest %.1f m" % [dmin, dmax])
	if not home.is_playing():
		await key(KEY_P)
	await watch_tide(home, 2.5)

	begin("turn round the loop")
	# The whole song is one turn of the head: aim at the middle of every bar.
	var turned := 0
	var t_turn := t
	var L := home.length_steps()
	for bar in range(1, L / 16 + 1):
		var x := posmod(bar * 16 + 8, L)
		await look_to(cell_world(home, x, 67), 0.22)
		var fpb: FirstPersonBuild = main.fp
		if not fpb.target.is_empty() and fpb.target["x"] == x:
			turned += 1
	check("turning alone reaches every bar", turned == L / 16, "%d of %d bars in %.1f s, no steps taken" % [turned, L / 16, t - t_turn])

	begin("first note")
	await key(KEY_5) # crystal
	var first := await place_fp(8, 64, 0, 9)
	check("hold and sweep stretched it", not first.is_empty() and first["l"] == 2, "l=%s" % first.get("l", "-"))

	var spsec: float = g.bpm * 4.0 / 60.0
	begin("melody")
	for nt in [[10, 67], [12, 69], [14, 72], [16, 71], [18, 67]]:
		await place_fp(nt[0], nt[1])
	await key(KEY_4) # bronze for the answer
	for nt in [[20, 69], [22, 64]]:
		await place_fp(nt[0], nt[1])

	begin("hear it now")
	# Shift-P while looking at what you built: the Tide jumps to that bar.
	await look_to(cell_world(home, 14, 69), 0.3)
	await key(KEY_P, false, true)
	var first_tag := home.pattern().items.find(home.item_at(8, 64, 0))
	_watch[first_tag] = {"t": t, "expected": 8.0 / spsec, "what": "melody after Shift-P"}
	await watch_tide(home, 4.0)
	var heard := edit_waits.filter(func(e): return e["what"] == "melody after Shift-P")
	check("Shift-P plays what you're looking at right away", heard.size() == 1 and heard[0]["heard_s"] < 2.0,
		"%s" % (heard[0] if heard.size() else "never heard"))

	begin("live edit")
	await key(KEY_5)
	var lx := posmod(int(home.playhead()) + 10, home.length_steps())
	var live := await place_fp(lx, 76)
	if not live.is_empty():
		var ahead := fposmod(float(lx) - home.playhead(), float(home.length_steps()))
		_watch[home.pattern().items.find(live)] = {"t": t, "expected": ahead / spsec, "what": "live edit"}
	await watch_tide(home, 2.0)
	var lw := edit_waits.filter(func(e): return e["what"] == "live edit")
	check("heard the live edit when the Tide reached it", lw.size() == 1 and absf(lw[0]["heard_s"] - lw[0]["expected_s"]) < 0.1,
		"%s" % (lw[0] if lw.size() else "never heard"))

	begin("mine and undo")
	var before_mine := home.pattern().items.size()
	await look_to(cell_world(home, 12, 69), 0.3)
	mouse(MOUSE_BUTTON_RIGHT, true)
	await wait(0.12)
	mouse(MOUSE_BUTTON_RIGHT, false)
	await frames(2)
	check("mined exactly the note I aimed at", home.item_at(12, 69, 0).is_empty() and home.pattern().items.size() == before_mine - 1,
		"%d -> %d items" % [before_mine, home.pattern().items.size()])
	await key(KEY_Z, true)
	check("Ctrl-Z put it back", not home.item_at(12, 69, 0).is_empty())

	begin("Ring view and craft")
	await key(KEY_TAB)
	await wait(0.5)
	check("Ring view on", main.ring_view.active)
	await lv_drag(Vector2i(8, 74), Vector2i(23, 64), true)
	var sel: Array = b.selected_items()
	check("shift-drag selected the melody", sel.size() == 8, "%d selected" % sel.size())
	await key(KEY_C)
	var ore := home.item_at(8, 64, 0)
	check("crafted into ore", ore.get("t", "") == "p", "%s" % ore.get("ref", "none"))
	await key(KEY_1)
	var n0 := home.pattern().items.size()
	await lv_drag(Vector2i(28, 72), Vector2i(31, 72), false, 0.3)
	var lvn := home.item_at(28, 72, 0)
	check("Ring view click-drag placed a 4-step note", home.pattern().items.size() == n0 + 1 and lvn.get("l", 0) == 4, "l=%s" % lvn.get("l", "-"))
	await wait(1.0)
	await key(KEY_TAB)
	await wait(0.3)

	begin("place ore copies")
	var slot := -1
	var hb := b.hotbar()
	for i in hb.size():
		if hb[i]["k"] == "p" and hb[i]["ref"] == ore.get("ref", "?"):
			slot = i
	if slot >= 0:
		b.select_slot(slot) # stands in for the scroll wheel
	var copy := await place_fp(40, 67)
	var ev := SongCompiler.flatten(g, g.root_id)
	var a_tag := home.pattern().items.find(home.item_at(8, 64, 0))
	var c_tag := home.pattern().items.find(copy)
	var a_p := ev.filter(func(e): return e["tag"] == a_tag).map(func(e): return e["p"])
	var c_p := ev.filter(func(e): return e["tag"] == c_tag).map(func(e): return e["p"])
	check("the higher copy sounds transposed, in key", copy.get("t", "") == "p" and c_p.size() == a_p.size() and c_p != a_p, "%s -> %s" % [a_p, c_p])
	await look_to(cell_world(home, 41, 67), 0.25)
	await key(KEY_R)
	check("R turned it (retrograde)", home.item_at(41, 67, 0).get("retro", false))
	await watch_tide(home, 2.0)

	begin("step inside")
	await look_to(cell_world(home, 41, 67), 0.25)
	await key(KEY_F)
	await wait(1.2)
	check("stepped inside", main.path.size() == 2)
	_hook_ring(main.pocket_ring)
	check("the pocket Ring plays on", main.ring.is_playing())
	await key(KEY_6) # wool
	await place_fp(1, 62)
	await watch_tide(main.ring, 2.5)
	await key(KEY_BACKSPACE)
	await wait(1.0)
	check("stepped back out", main.path.size() == 1 and main.ring == home)

	begin("undo run")
	var rev := g.revision
	for i in 3:
		await key(KEY_Z, true)
		await wait(0.15)
	check("three undos applied", g.revision > rev)

	begin("fly with the Tide")
	await key(KEY_SPACE)
	await wait(0.12)
	await key(KEY_SPACE)
	check("double-tap Space flies", main.player.flying)
	key_down(KEY_SPACE, true)
	await watch_tide(home, 1.2)
	key_down(KEY_SPACE, false)
	await watch_tide(home, 5.0)

	begin("stop")
	await key(KEY_P)
	check("the Tide stopped", not home.is_playing())
	await wait(0.8)

	if OS.get_cmdline_user_args().has("--profile"):
		_profile()
	_report()
	get_tree().quit()


func _time(label: String, f: Callable, n := 5) -> void:
	var t0 := Time.get_ticks_usec()
	for i in n:
		f.call()
	print("  profile %-28s %.2f ms" % [label, (Time.get_ticks_usec() - t0) / 1000.0 / n])


func _profile() -> void:
	var b: Builder = main.builder
	var home: Ring = main.home_ring
	var g: SongGraph = main.graph
	_time("hud hotbar rebuild", func(): main.hud._rebuild_hotbar())
	_time("ring rebuild", func(): home.rebuild())
	_time("select_slot (all handlers)", func(): b.select_slot(0))
	_time("place+undo (all handlers)", func():
		b.place(60, home.home_row() + 8, 0)
		g.undo())
	_time("flatten", func(): SongCompiler.flatten(g, g.root_id))
	_time("show_toast", func(): main.hud.show_toast("x"))
	var i := [0]
	for txt in ["plain ascii text %d", "middle dot · %d", "chevron › %d", "play ▶ %d", "stop ■ %d"]:
		_time("shape '%s'" % txt, func():
			i[0] += 1
			var l := Label.new()
			l.text = txt % i[0]
			add_child(l)
			l.get_minimum_size()
			l.free())
	_time("hotbar rebuild + layout", func():
		main.hud._rebuild_hotbar()
		main.hud._hotbar.get_combined_minimum_size())


func _stats(a: PackedFloat32Array) -> Dictionary:
	if a.is_empty():
		return {}
	var s := Array(a)
	s.sort()
	var sum := 0.0
	for v in s:
		sum += v
	return {"n": s.size(), "mean": snappedf(sum / s.size(), 0.01), "p50": snappedf(s[s.size() / 2], 0.01),
		"p95": snappedf(s[int(s.size() * 0.95)], 0.01), "max": snappedf(s.back(), 0.01)}


func _report() -> void:
	var frames_out := {}
	for k in frame_ms:
		var st := _stats(frame_ms[k])
		var hitches := 0
		for v in frame_ms[k]:
			if v > 33.4:
				hitches += 1
		st["over_33ms"] = hitches
		st["gpu_p50"] = _stats(gpu_ms.get(k, PackedFloat32Array())).get("p50", -1)
		frames_out[k] = st
	var rb := PackedFloat32Array()
	for r in rebuild_ms:
		rb.append(r["ms"])
	var ok := results.filter(func(r): return r["ok"]).size()
	var rep := {
		"movie": OS.has_feature("movie"),
		"output_latency_ms": snappedf(AudioServer.get_output_latency() * 1000.0, 0.1),
		"mix_rate": AudioServer.get_mix_rate(),
		"checks_ok": ok, "checks": results.size(),
		"results": results, "timeline": timeline, "frames": frames_out,
		"rebuild_ms": _stats(rb), "rebuilds": rebuild_ms,
		"av_error_ms": _stats(av_err_ms), "edit_waits": edit_waits, "toasts": toasts, "hitches": hitches,
	}
	print("
".join(_log))
	DirAccess.make_dir_recursive_absolute("user://playtest")
	var fname := "report-movie.json" if OS.has_feature("movie") else "report.json"
	var f := FileAccess.open("user://playtest/" + fname, FileAccess.WRITE)
	f.store_string(JSON.stringify(rep, "  "))
	f.close()
	print("\nplaytest: %d/%d checks; report at %s" % [ok, results.size(), ProjectSettings.globalize_path("user://playtest/" + fname)])
	print("frames: ", JSON.stringify(frames_out))
	print("rebuild ms: ", rep["rebuild_ms"], "  a/v error ms: ", rep["av_error_ms"], "  output latency ms: ", rep["output_latency_ms"])
	print("edit waits: ", edit_waits)
	for h in hitches:
		print("hitch ", h)

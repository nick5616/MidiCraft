extends Node3D
## MIDI Craft: the Meadow vertical slice.
##
## Wires the song graph (autoload "Song") to the world: the Meadow, the home
## Loom in its ravine, pocket worlds inside pattern ore, the player, building,
## Loom view, the HUD, and the world clock that turns tempo into time of day.

var graph: SongGraph
var day: DayNight
var meadow: Meadow
var home_loom: Loom
var pocket_loom: Loom
var loom: Loom # the one you're building in
var player: Player
var builder: Builder
var fp: FirstPersonBuild
var loom_view: LoomView
var hud: Hud
var path: Array = []

var _pocket_island: MeshInstance3D
var _pocket_body: StaticBody3D
var _return_xform: Transform3D
var _return_look := Vector2.ZERO
var _fade: ColorRect
var _ambient: AudioStream
var _ambient_player: AudioStreamPlayer
var _clock_steps := 0.0
var _last_foot := -1
var _still_t := 0.0
var _rng := RandomNumberGenerator.new()
var _capture_frames := 0

const POCKET_ORIGIN := Vector3(0, 320, -600)


func _ready() -> void:
	graph = Song.graph
	_setup_audio_buses()

	day = DayNight.new()
	add_child(day)
	day.setup(self)

	home_loom = Loom.new()
	home_loom.name = "HomeLoom"
	var root := graph.root_pattern()
	var L := root.length * Loom.B
	meadow = Meadow.new()
	meadow.name = "Meadow"
	var rim := 0.0
	meadow.set_ravine(-4.0, maxf(L, 64.0) + 3.0, -(root.lanes - 1) * Loom.LANE - 3.5, 2.0, 0.0)
	rim = meadow._base_height(L * 0.5, 6.0)
	var origin_y := rim + 0.35 - (Pattern.HOME - Pattern.LO) * Loom.B
	meadow.set_ravine(-4.0, maxf(L, 64.0) + 3.0, -maxi(root.lanes, 4) * Loom.LANE - 2.5, 2.2, origin_y - 0.55)
	add_child(meadow)
	meadow.build()
	home_loom.position = Vector3(0, origin_y, 0)
	add_child(home_loom)
	home_loom.setup(graph, graph.root_id)
	_add_pillars(home_loom, origin_y)

	player = Player.new()
	player.name = "Player"
	add_child(player)
	_spawn_home()

	builder = Builder.new()
	add_child(builder)
	builder.setup(graph)
	builder.set_loom(home_loom)
	builder.step_inside.connect(enter_ore)
	loom = home_loom

	fp = FirstPersonBuild.new()
	add_child(fp)
	fp.setup(builder, player)

	loom_view = LoomView.new()
	add_child(loom_view)
	loom_view.setup(builder)

	var layer := CanvasLayer.new()
	add_child(layer)
	hud = Hud.new()
	layer.add_child(hud)
	hud.setup(builder, fp, loom_view, self)
	_fade = ColorRect.new()
	_fade.color = Color(1, 0.96, 0.88, 0)
	_fade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(_fade)

	if ClassDB.class_exists("SongStream"):
		_ambient = ClassDB.instantiate("SongStream")
		_ambient_player = AudioStreamPlayer.new()
		_ambient_player.stream = _ambient
		_ambient_player.bus = "Music"
		_ambient_player.volume_db = -6.0
		add_child(_ambient_player)
		_ambient_player.play()
	else:
		hud.show_toast("The audio engine (GDExtension) isn't built. See README: Building the engine.")

	path = [graph.root_id]
	graph.changed.connect(_on_graph_changed)
	OS.open_midi_inputs()

	if _is_capture():
		_setup_capture()
	else:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		if not FileAccess.file_exists("user://seen-help"):
			hud.show_help(true)
			FileAccess.open("user://seen-help", FileAccess.WRITE)
		# The world is already playing when you arrive.
		home_loom.play()
		hud.show_toast("Welcome to the Meadow. P stops the Tide; P again calls it from the bar you're looking at. F1 for help.")


func _setup_audio_buses() -> void:
	if AudioServer.get_bus_index("Music") >= 0:
		return
	AudioServer.add_bus()
	var i := AudioServer.bus_count - 1
	AudioServer.set_bus_name(i, "Music")
	AudioServer.set_bus_send(i, "Master")
	var rev := AudioEffectReverb.new()
	rev.room_size = 0.62
	rev.damping = 0.55
	rev.wet = 0.16
	rev.dry = 0.9
	rev.spread = 0.8
	AudioServer.add_bus_effect(i, rev)
	var lim := AudioEffectHardLimiter.new()
	lim.ceiling_db = -0.5
	AudioServer.add_bus_effect(0, lim)


## Stone pillars hold the hearth and banners up out of the ravine floor.
func _add_pillars(l: Loom, origin_y: float) -> void:
	var stone := StandardMaterial3D.new()
	stone.albedo_color = Color("6e6a64")
	stone.roughness = 1.0
	var h := (Pattern.HOME - Pattern.LO) * Loom.B
	var col := CylinderMesh.new()
	col.top_radius = 0.42
	col.bottom_radius = 0.6
	col.height = h + 0.2
	col.radial_segments = 6
	col.material = stone
	var mi := MeshInstance3D.new()
	mi.mesh = col
	mi.position = Vector3(-1.2 * Loom.B - 0.5, h * 0.5 - 0.5, -(l.lane_count() - 1) * Loom.LANE * 0.5)
	l.add_child(mi)


func _spawn_home() -> void:
	var p := Vector3(-7.0, 0, 10.0)
	p.y = meadow.height_at(p.x, p.z) + 0.2
	player.global_position = p
	player.velocity = Vector3.ZERO
	player.look_at_point(home_loom.to_global(Vector3(24.0, (Pattern.HOME - Pattern.LO) * Loom.B + 1.0, -1.5)))


# ---------------------------------------------------------------------------
# Pocket worlds: stepping inside pattern ore

func enter_ore(ref: String) -> void:
	var p := graph.pattern(ref)
	if p == null:
		return
	var was_playing := loom.is_playing()
	var lv := loom_view.active
	if lv:
		loom_view.exit()
	await _fade_to(1.0, 0.35)
	if loom == home_loom:
		_return_xform = player.global_transform
		_return_look = Vector2(player.rotation.y, player.head.rotation.x)
	loom.stop()
	path.append(ref)
	_show_pocket(ref)
	if was_playing:
		loom.play()
	if lv:
		loom_view.enter()
	hud.show_toast("Inside %s · %s. Backspace steps out." % [p.name, Builder.bars_text(p.length)])
	await _fade_to(0.0, 0.6)


func exit_ore() -> void:
	if path.size() <= 1:
		return
	var was_playing := loom.is_playing()
	var lv := loom_view.active
	if lv:
		loom_view.exit()
	await _fade_to(1.0, 0.3)
	loom.stop()
	path.pop_back()
	if path.size() > 1:
		_show_pocket(path.back())
	else:
		_set_loom(home_loom)
		player.global_transform = _return_xform
		player.set_look(_return_look.x, _return_look.y)
		player.velocity = Vector3.ZERO
		if pocket_loom:
			pocket_loom.visible = false
	if was_playing:
		loom.play()
	if lv:
		loom_view.enter()
	await _fade_to(0.0, 0.5)


func _show_pocket(ref: String) -> void:
	if pocket_loom == null:
		pocket_loom = Loom.new()
		pocket_loom.name = "PocketLoom"
		pocket_loom.position = POCKET_ORIGIN
		add_child(pocket_loom)
		pocket_loom.setup(graph, ref)
	else:
		pocket_loom.set_pattern(ref)
	pocket_loom.visible = true
	_build_island(pocket_loom)
	_set_loom(pocket_loom)
	var hy := (pocket_loom.home_row()) * Loom.B
	player.global_position = pocket_loom.to_global(Vector3(-3.5, hy - 0.4, 4.5))
	player.velocity = Vector3.ZERO
	player.look_at_point(pocket_loom.to_global(Vector3(minf(pocket_loom.length_steps() * Loom.B * 0.5, 10.0), hy + 1.5, -1.0)))


## A floating sky island to stand on beside the pocket Loom: the smaller song
## as its own diorama.
func _build_island(l: Loom) -> void:
	if _pocket_island:
		_pocket_island.queue_free()
		_pocket_body.queue_free()
	var len := l.length_steps() * Loom.B
	var top := l.home_row() * Loom.B - 0.45
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	var lp := LowPoly.new()
	var width := len + 10.0
	var cx := len * 0.5 - 2.5
	var c := Vector3(cx, top - 0.2, 4.0)
	# A flat grassy top over a hanging cone of rock: a floating sky island.
	var ring: Array[Vector3] = []
	var seg := 28
	for i in seg:
		var a := TAU * i / seg
		var j := rng.randf_range(0.92, 1.06)
		ring.append(c + Vector3(cos(a) * width * 0.5 * j, rng.randf_range(-0.05, 0.05), sin(a) * 5.0 * j))
	var tip := c + Vector3(rng.randf_range(-2, 2), -9.0, 0)
	var mid: Array[Vector3] = []
	for i in seg:
		mid.append(c + (ring[i] - c) * 0.62 + Vector3(0, -3.2 + rng.randf_range(-0.6, 0.6), 0))
	for i in seg:
		var k := (i + 1) % seg
		lp.tri_out(c, ring[i], ring[k], Color("6f9a3e").lerp(Color("8aa646"), rng.randf()), c + Vector3(0, -1, 0))
		var rock := Color("6c625a").lerp(Color("57504a"), rng.randf())
		lp.tri_out(ring[i], ring[k], mid[k], Color("5d7a36"), c + Vector3(0, -3, 0))
		lp.tri_out(ring[i], mid[k], mid[i], rock, c + Vector3(0, -3, 0))
		lp.tri_out(mid[i], mid[k], tip, rock * 0.85, c + Vector3(0, -5, 0))
	for i in 7:
		var p := Vector3(rng.randf_range(-6, len + 4), top + rng.randf_range(-14, -4), rng.randf_range(-10, 12))
		lp.blob(p, Vector3.ONE * rng.randf_range(0.8, 2.2), Color("6c625a"), rng, 0.3, 3, 6)
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://game/shaders/foliage.gdshader")
	mat.set_shader_parameter("sway", 0.0)
	_pocket_island = MeshInstance3D.new()
	_pocket_island.mesh = lp.commit(mat)
	l.add_child(_pocket_island)
	_pocket_body = StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(width, 1.0, 9.0)
	cs.shape = box
	cs.position = Vector3(cx, top - 0.7, 4.0)
	_pocket_body.add_child(cs)
	l.add_child(_pocket_body)


func _set_loom(l: Loom) -> void:
	loom = l
	builder.set_loom(l)


func _fade_to(a: float, secs: float) -> void:
	var tw := create_tween()
	tw.tween_property(_fade, "color:a", a, secs)
	var fov_to := 95.0 if a > 0.5 else 72.0
	tw.parallel().tween_property(player.camera, "fov", fov_to, secs)
	await tw.finished


func _on_graph_changed(_ids: Array) -> void:
	_fit_ravine.call_deferred()
	# A restored snapshot or loaded world can replace the whole graph.
	if not graph.patterns.has(path[0]) or path[0] != graph.root_id:
		path = [graph.root_id]
		if loom != home_loom:
			_set_loom(home_loom)
			_spawn_home()
		home_loom.set_pattern(graph.root_id)
	for i in range(path.size() - 1, 0, -1):
		if not graph.patterns.has(path[i]):
			path.resize(i)
			if path.size() == 1:
				_set_loom(home_loom)
				_spawn_home()


## When the song grows longer than its ravine, dig the ravine further east.
func _fit_ravine() -> void:
	var root := graph.root_pattern()
	if root == null:
		return
	var need := root.length * Loom.B + 3.0
	if need <= meadow.ravine_x1:
		return
	meadow.set_ravine(meadow.ravine_x0, need + 8.0, meadow.ravine_z0, meadow.ravine_z1, meadow.ravine_floor)
	meadow.build()
	hud.show_toast("The ravine deepens to make room for your song.")


# ---------------------------------------------------------------------------
# Frame update: world clock, footsteps, attunement

func _process(delta: float) -> void:
	var steps_per_sec := graph.bpm * 4.0 / 60.0
	_clock_steps += delta * steps_per_sec
	day.advance_bars(delta * steps_per_sec / 16.0)
	RenderingServer.global_shader_parameter_set("tempo_phase", fposmod(_clock_steps / 16.0, 1.0))
	var gust := 0.7 + 0.3 * sin(_clock_steps * 0.05) + 0.15 * sin(_clock_steps * 0.17)
	RenderingServer.global_shader_parameter_set("wind", Vector3(1.0, 0.0, 0.35).normalized() * gust)

	# Walking is ambient composing: footsteps land on the beat and pick notes
	# from the biome's mode.
	var beat := int(_clock_steps / (2.0 if Input.is_physical_key_pressed(KEY_SHIFT) else 4.0))
	if beat != _last_foot:
		_last_foot = beat
		if player.is_walking() and _ambient:
			var degs := [0, 2, 4, 0, 4, 1, 2, 4]
			var d: int = degs[_rng.randi() % degs.size()]
			var pitch := Scale.from_deg(d, 0, graph.root, graph.mode) + 48
			_ambient.preview(Materials.HIDE, pitch, 0.18, 0.2, false)
			if beat % 4 == 0:
				_ambient.preview(Materials.OAK, pitch + 12, 0.12, 0.3, false)

	# Resting by the hearth gives the Attuned buff.
	if loom == home_loom and not player.is_walking() and not player.flying:
		var hearth := home_loom.to_global(Vector3(-1.2 * Loom.B - 0.5, (Pattern.HOME - Pattern.LO + 0.5) * Loom.B, -1.5))
		if player.global_position.distance_to(hearth) < 5.0:
			_still_t += delta
			if _still_t > 4.0 and not player.attuned:
				player.attuned = true
				hud.show_toast("Attuned. Resting by the hearth: faster building, longer listening.")
		else:
			_still_t = 0.0
	if _capture_frames > 0:
		_capture_tick()


# ---------------------------------------------------------------------------
# Input

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMIDI:
		_on_midi(event)
		return
	if not Player.accepts(event):
		return
	if event is InputEventMouseButton and event.pressed and not Player.pointer_locked() and not loom_view.active:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		get_viewport().set_input_as_handled()
		return
	if not (event is InputEventKey and event.pressed):
		return
	var k := event as InputEventKey
	var code := k.physical_keycode
	if k.echo and code not in [KEY_COMMA, KEY_PERIOD]:
		return
	if k.ctrl_pressed:
		match code:
			KEY_Z:
				if k.shift_pressed:
					_redo()
				else:
					_undo()
			KEY_Y:
				_redo()
			KEY_S:
				Song.save_now()
				Song.snapshot("manual")
				hud.show_toast("Saved, with a snapshot you can roll back to.")
			KEY_E:
				_export()
		get_viewport().set_input_as_handled()
		return
	match code:
		KEY_ESCAPE:
			if loom_view.active:
				_toggle_loom_view()
			elif not builder.selection.is_empty():
				builder.set_selection({})
			else:
				Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED else Input.MOUSE_MODE_CAPTURED
		KEY_TAB:
			_toggle_loom_view()
		KEY_P:
			# P stops; starting (or Shift-P while running) calls the Tide from
			# the bar you're looking at, so you hear what you just built now.
			if loom.is_playing() and not k.shift_pressed:
				loom.stop()
			else:
				var bar := _bar_in_view()
				loom.play(bar * 16)
				loom_view.follow()
				hud.show_toast("The Tide rises from bar %d" % (bar + 1))
		KEY_BACKSPACE:
			if builder.selection.is_empty():
				exit_ore()
		KEY_BRACKETLEFT:
			builder.next_lane(-1)
			_lane_changed()
		KEY_BRACKETRIGHT:
			builder.next_lane(1)
			_lane_changed()
		KEY_G:
			builder.cycle_velocity()
		KEY_K:
			builder.toggle_lock()
		KEY_COMMA, KEY_PERIOD:
			var bpm := clampf(graph.bpm + (-5.0 if code == KEY_COMMA else 5.0), 40.0, 240.0)
			graph.execute({"op": "set_song", "set": {"bpm": bpm}})
			hud.show_toast("%d bpm" % int(bpm))
		KEY_MINUS:
			builder.resize_pattern(-16 if loom.length_steps() > 16 else -4)
		KEY_EQUAL:
			builder.resize_pattern(16 if loom.length_steps() >= 16 else 4)
		KEY_N:
			if k.shift_pressed:
				day.frozen = not day.frozen
				hud.show_toast("Time of day %s" % ("held" if day.frozen else "flowing"))
			else:
				day.skip(0.125)
		KEY_F1:
			hud.toggle_help()
		KEY_F2:
			_screenshot()
		KEY_F3:
			hud.toggle_fps()
		KEY_1, KEY_2, KEY_3, KEY_4, KEY_5, KEY_6, KEY_7, KEY_8, KEY_9:
			builder.select_slot(code - KEY_1)
		KEY_0:
			builder.select_slot(9)
		_:
			return
	get_viewport().set_input_as_handled()


## The bar under the crosshair (or at the left of the Loom view).
func _bar_in_view() -> int:
	var x := -1
	if loom_view.active:
		var half_w := loom_view.zoom * 0.5 * get_viewport().get_visible_rect().size.aspect()
		x = int((loom_view.center.x - half_w) / Loom.B) + 1
	elif not fp.hover.is_empty():
		x = fp.hover["item"]["x"]
	elif not fp.target.is_empty():
		x = fp.target["x"]
	if x < 0:
		return 0
	return clampi(x / 16, 0, maxi(0, loom.length_steps() / 16 - 1))


func _lane_changed() -> void:
	if loom_view.active:
		loom.show_grid(builder.lane, true)
	hud.show_toast("Lane %d" % (builder.lane + 1))


func _toggle_loom_view() -> void:
	if loom_view.active:
		loom_view.exit()
		player.controls_enabled = true
		fp.enabled = true
		player.camera.current = true
		if not Player.bot:
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	else:
		# Open on what you were looking at, not wherever the Tide happens to be.
		var focus := -1.0
		if not fp.hover.is_empty():
			focus = (float(fp.hover["item"]["x"]) + 0.5) * Loom.B
		elif not fp.target.is_empty():
			focus = (float(fp.target["x"]) + 0.5) * Loom.B
		player.controls_enabled = false
		fp.enabled = false
		loom_view.enter(focus)


func _undo() -> void:
	hud.show_toast("Undone" if graph.undo() else "Nothing to undo")


func _redo() -> void:
	hud.show_toast("Redone" if graph.redo() else "Nothing to redo")


func _export() -> void:
	Song.save_now()
	var dir := Exporter.default_dir(graph)
	var res := Exporter.export_song(graph, dir, true)
	if res["ok"]:
		hud.show_toast("Exported MIDI, stems and the world file to %s" % dir)
		OS.shell_open(dir)
	else:
		hud.show_toast("Export failed: %s" % res.get("error", "unknown error"))


func _screenshot() -> void:
	DirAccess.make_dir_recursive_absolute("user://screenshots")
	var path_png := "user://screenshots/%s.png" % Time.get_datetime_string_from_system().replace(":", "-")
	get_viewport().get_texture().get_image().save_png(path_png)
	hud.show_toast("Screenshot saved: %s" % ProjectSettings.globalize_path(path_png))


## A MIDI keyboard drops blocks at the Tide in the active lane.
func _on_midi(e: InputEventMIDI) -> void:
	if e.message != MIDI_MESSAGE_NOTE_ON or e.velocity == 0:
		return
	var held := builder.held()
	var m: int = held["m"] if held["k"] == "m" else Materials.CRYSTAL
	var ph := loom.playhead()
	if ph < 0.0 or loom.is_drum():
		loom.preview(m, e.pitch, e.velocity / 127.0, 0.4)
		return
	var x := int(round(ph)) % loom.length_steps()
	var row := loom.row_of(clampi(e.pitch, Pattern.LO, Pattern.HI))
	var it := Pattern.normalize_item({"t": "n", "x": x, "y": loom.y_of(row), "lane": builder.lane, "l": 1, "v": e.velocity, "m": m})
	if loom.item_at(x, it["y"], builder.lane).is_empty():
		graph.execute({"op": "add_item", "pid": loom.pid, "item": it})


# ---------------------------------------------------------------------------
# Capture mode: scripted camera for the screenshot test.
#   godot --path . -- --capture=<seconds> [--loom-view] [--night]

func _is_capture() -> bool:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--capture"):
			return true
	return false


func _setup_capture() -> void:
	get_window().content_scale_aspect = Window.CONTENT_SCALE_ASPECT_KEEP
	player.controls_enabled = false
	day.time_of_day = 0.715
	day.apply()
	_capture_frames = 1
	for a in OS.get_cmdline_user_args():
		if a == "--night":
			day.time_of_day = 0.93
			day.apply()
		elif a == "--noon":
			day.time_of_day = 0.5
			day.apply()
		elif a.begins_with("--pose="):
			_capture_pose(int(a.get_slice("=", 1)))
		elif a == "--loom-view":
			_toggle_loom_view.call_deferred()
		elif a == "--inside":
			var ref := ""
			for it in graph.root_pattern().items:
				if it["t"] == "p":
					ref = it["ref"]
			enter_ore.call_deferred(ref)
	var args := OS.get_cmdline_user_args()
	if args.has("--playtest"):
		# The playtest bot plays like a person: real controls, real clock,
		# and arrives to a world that's already playing, like a player does.
		home_loom.play()
		day.time_of_day = DayNight.ARRIVE
		day.apply()
		Player.bot = true
		player.controls_enabled = true
		var bot: Node = load("res://tests/playtest.gd").new()
		add_child(bot)
		bot.run.call_deferred(self)
		return
	day.frozen = true
	if args.has("--stress"):
		_stress(20000)
	if not args.has("--silent"):
		home_loom.play()
	if OS.get_cmdline_user_args().has("--smoke"):
		var smoke: Node = load("res://tests/smoke.gd").new()
		add_child(smoke)
		smoke.run.call_deferred(self)


func _capture_pose(i: int) -> void:
	var poses := [
		[Vector3(-7, 0, 10), Vector3(24, 12.5, -1.5)],
		[Vector3(70, 6, 14), Vector3(30, 8, -2)],
		[Vector3(30, 0, 22), Vector3(30, 9, -2)],
		[Vector3(-30, 8, 30), Vector3(30, 6, -2)],
		[Vector3(10, -9, 3.5), Vector3(40, -4, -2)],
	]
	var p: Array = poses[i % poses.size()]
	var pos: Vector3 = p[0]
	if pos.y == 0.0:
		pos.y = meadow.height_at(pos.x, pos.z) + 0.2
	else:
		pos.y += home_loom.position.y + 12.0
		player.flying = true
	player.global_position = pos
	var look: Vector3 = p[1]
	player.look_at_point(Vector3(look.x, look.y + home_loom.position.y, look.z))


## Performance target: 20,000 placed blocks.
func _stress(n: int) -> void:
	var p := graph.root_pattern()
	var arr: Array[Dictionary] = p.items.duplicate()
	var rng := RandomNumberGenerator.new()
	var lanes := 4
	var i := 0
	while arr.size() < n and i < n * 4:
		i += 1
		var x := rng.randi_range(0, p.length - 1)
		var y := rng.randi_range(Pattern.LO, Pattern.HI)
		arr.append(Pattern.normalize_item({"t": "n", "x": x, "y": y, "lane": rng.randi_range(0, lanes - 1), "l": 1, "v": 60, "m": rng.randi_range(0, 5)}))
	p.items = arr
	graph.revision += 1
	var t0 := Time.get_ticks_msec()
	home_loom.rebuild()
	print("stress: %d items, rebuild %d ms" % [p.items.size(), Time.get_ticks_msec() - t0])


func _capture_tick() -> void:
	_capture_frames += 1
	if OS.get_cmdline_user_args().has("--bench") and _capture_frames % 60 == 0:
		var fps := Engine.get_frames_per_second()
		print("fps %d  frame %.1f ms  draw calls %d  voices %d" % [fps, 1000.0 / maxf(1.0, fps),
			RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME), loom.stream.get_active_voices() if loom.stream else 0])

extends Node3D
## MIDI Craft: the Meadow vertical slice.
##
## Wires the song graph (autoload "Song") to the world: the Meadow, the home
## Ring in its well, pocket worlds inside pattern ore, the player, building,
## Ring view, the HUD, and the world clock that turns tempo into time of day.

var graph: SongGraph
var day: DayNight
var meadow: Meadow
var home_ring: Ring
var pocket_ring: Ring
var ring: Ring # the one you're building in
var player: Player
var builder: Builder
var fp: FirstPersonBuild
var ring_view: RingView
var hud: Hud
var path: Array = []

var _pocket_island: MeshInstance3D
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

	home_ring = Ring.new()
	home_ring.name = "HomeRing"
	meadow = Meadow.new()
	meadow.name = "Meadow"
	# The home Ring stands in a round well: its dais level with the meadow,
	# the bass down in the earth, the leads up in the sky.
	var rim := meadow._base_height(0.0, 0.0)
	var origin_y := rim + 0.35 - (Pattern.HOME - Pattern.LO) * Ring.B
	meadow.set_pit(Vector2.ZERO, _pit_radius(), origin_y - 0.55)
	add_child(meadow)
	meadow.build()
	home_ring.position = Vector3(0, origin_y, 0)
	add_child(home_ring)
	home_ring.setup(graph, graph.root_id)
	_build_bridge()

	player = Player.new()
	player.name = "Player"
	add_child(player)
	_spawn_home()

	builder = Builder.new()
	add_child(builder)
	builder.setup(graph)
	builder.set_ring(home_ring)
	builder.step_inside.connect(enter_ore)
	ring = home_ring

	fp = FirstPersonBuild.new()
	add_child(fp)
	fp.setup(builder, player)

	ring_view = RingView.new()
	add_child(ring_view)
	ring_view.setup(builder)

	var layer := CanvasLayer.new()
	add_child(layer)
	hud = Hud.new()
	layer.add_child(hud)
	hud.setup(builder, fp, ring_view, self)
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
	# Drop a .mid on the window (or pass --import-midi=<path>) to stand in it.
	get_window().files_dropped.connect(_on_files_dropped)
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--import-midi="):
			import_midi.call_deferred(arg.substr("--import-midi=".length()))

	if _is_capture():
		_setup_capture()
	else:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		if not FileAccess.file_exists("user://seen-help"):
			hud.show_help(true)
			FileAccess.open("user://seen-help", FileAccess.WRITE)
		# The world is already playing when you arrive.
		home_ring.play()
		hud.show_toast("Welcome to the Meadow. You stand at the center of your song: turn to find any part of it. P stops the Tide. F1 for help.")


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


## How wide the well must be for the home Ring, its henge stones and a margin.
func _pit_radius() -> float:
	var root := graph.root_pattern()
	var lanes := maxi(root.lanes, 4)
	for it in root.items:
		lanes = maxi(lanes, int(it["lane"]) + 1)
	return Ring.radius_for(Ring.ring_steps_for(root.length)) + (lanes - 1) * Ring.LANE + 2.6


var _bridge: StaticBody3D

## A plank bridge from the dais out through the north gate to the meadow:
## the seam where the loop begins is also the way in.
func _build_bridge() -> void:
	if _bridge:
		_bridge.queue_free()
	_bridge = StaticBody3D.new()
	_bridge.name = "Bridge"
	var r0 := Ring.DAIS - 0.2
	var r1 := meadow.pit_radius + 5.5
	var len := r1 - r0
	var plank := StandardMaterial3D.new()
	plank.albedo_texture = PixelTextures.planks()
	plank.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST_WITH_MIPMAPS
	plank.uv1_triplanar = true
	plank.uv1_scale = Vector3(1.5, 1.5, 1.5)
	plank.roughness = 0.9
	var deck := BoxMesh.new()
	deck.size = Vector3(1.3, 0.2, len)
	deck.material = plank
	var mi := MeshInstance3D.new()
	mi.mesh = deck
	_bridge.add_child(mi)
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = deck.size
	cs.shape = box
	_bridge.add_child(cs)
	var top := home_ring.floor_y()
	_bridge.position = home_ring.position + Vector3(0, top - 0.1, -(r0 + len * 0.5))
	add_child(_bridge)


## Arrive on the dais beside the hearth, facing the start of the loop.
func _spawn_home() -> void:
	var fy := home_ring.floor_y()
	player.global_position = home_ring.to_global(Vector3(0.0, fy + 0.15, 1.3))
	player.velocity = Vector3.ZERO
	player.look_at_point(home_ring.to_global(home_ring.point(6.0, fy + 2.6, home_ring.lane_r(0))))


# ---------------------------------------------------------------------------
# Pocket worlds: stepping inside pattern ore

func enter_ore(ref: String) -> void:
	var p := graph.pattern(ref)
	if p == null:
		return
	var was_playing := ring.is_playing()
	var lv := ring_view.active
	if lv:
		ring_view.exit()
	await _fade_to(1.0, 0.35)
	if ring == home_ring:
		_return_xform = player.global_transform
		_return_look = Vector2(player.rotation.y, player.head.rotation.x)
	ring.stop()
	path.append(ref)
	_show_pocket(ref)
	if was_playing:
		ring.play()
	if lv:
		ring_view.enter()
	hud.show_toast("Inside %s · %s. Backspace steps out." % [p.name, Builder.bars_text(p.length)])
	await _fade_to(0.0, 0.6)


func exit_ore() -> void:
	if path.size() <= 1:
		return
	var was_playing := ring.is_playing()
	var lv := ring_view.active
	if lv:
		ring_view.exit()
	await _fade_to(1.0, 0.3)
	ring.stop()
	path.pop_back()
	if path.size() > 1:
		_show_pocket(path.back())
	else:
		_set_ring(home_ring)
		player.global_transform = _return_xform
		player.set_look(_return_look.x, _return_look.y)
		player.velocity = Vector3.ZERO
		if pocket_ring:
			pocket_ring.visible = false
	if was_playing:
		ring.play()
	if lv:
		ring_view.enter()
	await _fade_to(0.0, 0.5)


func _show_pocket(ref: String) -> void:
	if pocket_ring == null:
		pocket_ring = Ring.new()
		pocket_ring.name = "PocketRing"
		pocket_ring.position = POCKET_ORIGIN
		add_child(pocket_ring)
		pocket_ring.setup(graph, ref)
	else:
		pocket_ring.set_pattern(ref)
	pocket_ring.visible = true
	_build_island(pocket_ring)
	_set_ring(pocket_ring)
	var fy := pocket_ring.floor_y()
	player.global_position = pocket_ring.to_global(Vector3(0.0, fy + 0.15, 1.3))
	player.velocity = Vector3.ZERO
	player.look_at_point(pocket_ring.to_global(pocket_ring.point(pocket_ring.length_steps() * 0.12, fy + 2.4, pocket_ring.lane_r(0))))


## Inside ore, the Ring hangs in the sky: its dais becomes a floating spire
## with a root of rock beneath, and stones drift in orbit round it.
func _build_island(l: Ring) -> void:
	if _pocket_island:
		_pocket_island.queue_free()
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	var lp := LowPoly.new()
	var rock := Color("6c625a")
	# The root under the dais, tapering to a point.
	lp.cone(Vector3(0, -0.8, 0), Ring.DAIS * 0.62, 0.0, -5.5, 9, rock, 0.12, rng)
	var mossy := func(p: Vector3, c: Color) -> Color:
		return c.lerp(Color("5d7a3a"), smoothstep(0.2, 0.7, p.y))
	var ro := l.outer_r() + 3.5
	for i in 9:
		var a := TAU * (i + rng.randf_range(-0.3, 0.3)) / 9.0
		var p := Vector3(sin(a) * ro * rng.randf_range(1.0, 1.5), l.floor_y() + rng.randf_range(-9.0, 6.0), -cos(a) * ro * rng.randf_range(1.0, 1.5))
		lp.blob(p, Vector3.ONE * rng.randf_range(0.7, 2.0), rock, rng, 0.3, 3, 6, mossy)
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://game/shaders/foliage.gdshader")
	mat.set_shader_parameter("sway", 0.0)
	_pocket_island = MeshInstance3D.new()
	_pocket_island.mesh = lp.commit(mat)
	l.add_child(_pocket_island)


func _set_ring(l: Ring) -> void:
	ring = l
	builder.set_ring(l)


func _fade_to(a: float, secs: float) -> void:
	var tw := create_tween()
	tw.tween_property(_fade, "color:a", a, secs)
	var fov_to := 95.0 if a > 0.5 else 72.0
	tw.parallel().tween_property(player.camera, "fov", fov_to, secs)
	await tw.finished


func _on_graph_changed(_ids: Array) -> void:
	_fit_pit.call_deferred()
	# A restored snapshot or loaded world can replace the whole graph.
	if not graph.patterns.has(path[0]) or path[0] != graph.root_id:
		path = [graph.root_id]
		if ring != home_ring:
			_set_ring(home_ring)
			_spawn_home()
		home_ring.set_pattern(graph.root_id)
	for i in range(path.size() - 1, 0, -1):
		if not graph.patterns.has(path[i]):
			path.resize(i)
			if path.size() == 1:
				_set_ring(home_ring)
				_spawn_home()


## When the song grows longer (or wider) than its well, widen the well.
func _fit_pit() -> void:
	if graph.root_pattern() == null:
		return
	var need := _pit_radius()
	if need <= meadow.pit_radius + 0.01:
		return
	meadow.set_pit(meadow.pit_center, need + 2.0, meadow.pit_floor)
	meadow.build()
	_build_bridge()
	hud.show_toast("The well widens to make room for your song.")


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
	if ring == home_ring and not player.is_walking() and not player.flying:
		var hearth := home_ring.to_global(Vector3(0, home_ring.floor_y() + 0.4, 0))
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
	if event is InputEventMouseButton and event.pressed and not Player.pointer_locked() and not ring_view.active:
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
			if ring_view.active:
				_toggle_ring_view()
			elif not builder.selection.is_empty():
				builder.set_selection({})
			else:
				Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED else Input.MOUSE_MODE_CAPTURED
		KEY_TAB:
			_toggle_ring_view()
		KEY_P:
			# P stops; starting (or Shift-P while running) calls the Tide from
			# the bar you're looking at, so you hear what you just built now.
			if ring.is_playing() and not k.shift_pressed:
				ring.stop()
			else:
				var bar := _bar_in_view()
				ring.play(bar * 16)
				ring_view.follow()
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
			builder.resize_pattern(-16 if ring.length_steps() > 16 else -4)
		KEY_EQUAL:
			builder.resize_pattern(16 if ring.length_steps() >= 16 else 4)
		KEY_N:
			if k.shift_pressed:
				day.frozen = not day.frozen
				hud.show_toast("Time of day %s" % ("held" if day.frozen else "flowing"))
			else:
				day.skip(0.125)
		KEY_M:
			# The Sky: the song as a constellation.
			if Song.persist:
				Song.save_now()
			get_tree().change_scene_to_file("res://game/sky/sky.tscn")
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


## The bar under the crosshair (or at the left of the Ring view).
func _bar_in_view() -> int:
	var x := -1
	if ring_view.active:
		x = int(fposmod(ring_view.center.x - ring_view.half_steps() + 1.0, float(ring.ring_steps()))) % ring.length_steps()
	elif not fp.hover.is_empty():
		x = fp.hover["item"]["x"]
	elif not fp.target.is_empty():
		x = fp.target["x"]
	if x < 0:
		return 0
	return clampi(x / 16, 0, maxi(0, ring.length_steps() / 16 - 1))


func _lane_changed() -> void:
	ring_view.lane_changed()
	hud.show_toast("Lane %d" % (builder.lane + 1))


func _toggle_ring_view() -> void:
	if ring_view.active:
		ring_view.exit()
		player.controls_enabled = true
		fp.enabled = true
		player.camera.current = true
		if not Player.bot:
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	else:
		# Open on what you were looking at, not wherever the Tide happens to be.
		var focus := -1.0
		if not fp.hover.is_empty():
			focus = float(fp.hover["item"]["x"]) + fp.hover.get("copy", 0) * ring.length_steps() + 0.5
		elif not fp.target.is_empty():
			focus = float(fp.target["x"]) + fp.target.get("copy", 0) * ring.length_steps() + 0.5
		player.controls_enabled = false
		fp.enabled = false
		ring_view.enter(focus)


func _on_files_dropped(files: PackedStringArray) -> void:
	for f in files:
		if f.get_extension().to_lower() in ["mid", "midi"]:
			import_midi(f)
			return


## Replaces the world with a MIDI file: a ring of phrase ore, one lane per
## channel. Your previous world is snapshotted first.
func import_midi(file: String) -> void:
	var res := MidiImport.import_file(file)
	if not res.get("ok", false):
		hud.show_toast("Couldn't import %s: %s" % [file.get_file(), res.get("error", "unknown error")])
		return
	if Song.persist:
		Song.snapshot("before import")
	graph.load_dict(res["graph"].to_dict())
	if Song.persist:
		Song.save_now()
	_set_ring(home_ring)
	_spawn_home()
	home_ring.play()
	var msg := "%s: %d bars in %s at %d bpm, %d lanes, %d phrase ore" % [file.get_file().get_basename(), res["bars"], res["key"], int(res["bpm"]), res["lanes"], res["ore"]]
	if res.get("skipped_bars", 0) > 0:
		msg += " (%d silent bars left out)" % res["skipped_bars"]
	print("imported ", msg)
	hud.show_toast(msg)
	if OS.get_cmdline_user_args().has("--quit-after-import"):
		get_tree().quit()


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
	var ph := ring.playhead()
	if ph < 0.0 or ring.is_drum():
		ring.preview(m, e.pitch, e.velocity / 127.0, 0.4)
		return
	var x := int(round(ph)) % ring.length_steps()
	var row := ring.row_of(clampi(e.pitch, Pattern.LO, Pattern.HI))
	var it := Pattern.normalize_item({"t": "n", "x": x, "y": ring.y_of(row), "lane": builder.lane, "l": 1, "v": e.velocity, "m": m})
	if ring.item_at(x, it["y"], builder.lane).is_empty():
		graph.execute({"op": "add_item", "pid": ring.pid, "item": it})


# ---------------------------------------------------------------------------
# Capture mode: scripted camera for the screenshot test.
#   godot --path . -- --capture=<seconds> [--ring-view] [--night]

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
		elif a == "--ring-view":
			_toggle_ring_view.call_deferred()
		elif a == "--inside":
			var ref := ""
			for it in graph.root_pattern().items:
				if it["t"] == "p":
					ref = it["ref"]
			enter_ore.call_deferred(ref)
	var args := OS.get_cmdline_user_args()
	if args.has("--tour"):
		home_ring.play()
		day.time_of_day = DayNight.ARRIVE
		day.apply()
		Player.bot = true
		player.controls_enabled = true
		var tour: Node = load("res://tests/playtest.gd").new()
		add_child(tour)
		# After any --import-midi has loaded (it runs deferred too).
		tour.tour.call_deferred(self)
		return
	if args.has("--playtest"):
		# The playtest bot plays like a person: real controls, real clock,
		# and arrives to a world that's already playing, like a player does.
		home_ring.play()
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
		home_ring.play()
	if OS.get_cmdline_user_args().has("--smoke"):
		var smoke: Node = load("res://tests/smoke.gd").new()
		add_child(smoke)
		smoke.run.call_deferred(self)


func _capture_pose(i: int) -> void:
	# [where you stand, what you look at], in the home Ring's space, relative
	# to the top of the dais. y = 0 for "on the ground".
	var h := home_ring
	var R := h.outer_r()
	var poses := [
		[Vector3(0, 0, 1.3), h.point(6.0, 2.6, h.lane_r(0))], # on the dais
		[Vector3(0, 13, R + 12), Vector3(0, -2, -2)], # over the rim, looking in
		[Vector3(0, 0, -(meadow.pit_radius + 8.0)), Vector3(0, 1.5, 0)], # at the gate
		[Vector3(-R - 22, 20, R + 22), Vector3(0, -2, 0)], # from the hills
		[h.point(h.length_steps() * 0.5, -9.0, h.lane_r(0) - 2.2), h.point(h.length_steps() * 0.5, -5.0, R)], # down by the bass
	]
	var p: Array = poses[i % poses.size()]
	var lift := Vector3(0, h.floor_y(), 0)
	var pos: Vector3 = h.to_global(p[0] + lift)
	if p[0].y == 0.0:
		var ground := meadow.height_at(pos.x, pos.z) if p[0].length() > meadow.pit_radius else pos.y
		pos.y = maxf(ground, pos.y) + 0.15
	else:
		player.flying = true
	player.global_position = pos
	player.look_at_point(h.to_global(p[1] + lift))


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
	home_ring.rebuild()
	print("stress: %d items, rebuild %d ms" % [p.items.size(), Time.get_ticks_msec() - t0])


func _capture_tick() -> void:
	_capture_frames += 1
	if OS.get_cmdline_user_args().has("--bench") and _capture_frames % 60 == 0:
		var fps := Engine.get_frames_per_second()
		print("fps %d  frame %.1f ms  draw calls %d  voices %d" % [fps, 1000.0 / maxf(1.0, fps),
			RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME), ring.stream.get_active_voices() if ring.stream else 0])

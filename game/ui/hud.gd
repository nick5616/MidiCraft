class_name Hud
extends Control
## Heads-up display: where you are in the song, what's in your hand, what
## you're looking at, and the Ring view's note and bar labels.

var builder: Builder
var fp: FirstPersonBuild
var ring_view: RingView
var main: Node

var _crumbs: Label
var _info: Label
var _transport: Label
var _target: Label
var _held: Label
var _toast: Label
var _toast_t := 0.0
var _help: PanelContainer
var _hotbar: HBoxContainer
var _overlay: Control
var _crosshair: Control
var _fps: Label
var _font: Font


func setup(b: Builder, f: FirstPersonBuild, lv: RingView, m: Node) -> void:
	builder = b
	fp = f
	ring_view = lv
	main = m
	builder.changed.connect(_rebuild_hotbar)
	builder.graph.changed.connect(func(_ids): _rebuild_hotbar())
	builder.toast.connect(show_toast)
	_rebuild_hotbar()


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_font = ThemeDB.fallback_font

	_overlay = Control.new()
	_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_overlay.draw.connect(_draw_overlay)
	add_child(_overlay)

	_crosshair = Control.new()
	_crosshair.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_crosshair.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_crosshair.draw.connect(_draw_crosshair)
	add_child(_crosshair)

	var tl := _panel(Vector2(18, 16))
	var vb := VBoxContainer.new()
	tl.add_child(vb)
	_crumbs = _label(20, Color(1, 0.93, 0.8))
	_info = _label(15, Color(0.88, 0.88, 0.85))
	vb.add_child(_crumbs)
	vb.add_child(_info)

	var tr := _panel(Vector2.ZERO)
	tr.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	tr.offset_left = -330
	tr.offset_right = -18
	tr.offset_top = 16
	tr.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_transport = _label(17, Color(1, 0.93, 0.8))
	_transport.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	tr.add_child(_transport)

	_target = _label(16, Color(1, 1, 1, 0.92))
	_target.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	_target.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_target.offset_top = 26
	_target.offset_left = -400
	_target.offset_right = 400
	_target.add_theme_constant_override("outline_size", 6)
	_target.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.8))
	add_child(_target)

	_toast = _label(19, Color(1, 0.95, 0.85))
	_toast.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	_toast.offset_top = 90
	_toast.offset_left = -520
	_toast.offset_right = 520
	_toast.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_toast.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_toast.add_theme_constant_override("outline_size", 8)
	_toast.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	_toast.modulate.a = 0.0
	add_child(_toast)

	var bottom := VBoxContainer.new()
	bottom.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	bottom.offset_top = -118
	bottom.offset_bottom = -14
	bottom.offset_left = -560
	bottom.offset_right = 560
	bottom.alignment = BoxContainer.ALIGNMENT_END
	bottom.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bottom)
	_held = _label(16, Color(1, 0.95, 0.85))
	_held.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_held.add_theme_constant_override("outline_size", 6)
	_held.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.8))
	bottom.add_child(_held)
	_hotbar = HBoxContainer.new()
	_hotbar.alignment = BoxContainer.ALIGNMENT_CENTER
	_hotbar.add_theme_constant_override("separation", 6)
	_hotbar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bottom.add_child(_hotbar)

	_fps = _label(13, Color(1, 1, 1, 0.5))
	_fps.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT)
	_fps.offset_left = -140
	_fps.offset_top = -30
	_fps.visible = false
	add_child(_fps)

	_help = _build_help()
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	center.add_child(_help)
	add_child(center)
	_help.visible = false


func _panel(pos: Vector2) -> PanelContainer:
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.06, 0.06, 0.08, 0.55)
	sb.corner_radius_top_left = 4
	sb.corner_radius_top_right = 4
	sb.corner_radius_bottom_left = 4
	sb.corner_radius_bottom_right = 4
	sb.content_margin_left = 14
	sb.content_margin_right = 14
	sb.content_margin_top = 8
	sb.content_margin_bottom = 8
	p.add_theme_stylebox_override("panel", sb)
	p.position = pos
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(p)
	return p


func _label(size: int, color: Color) -> Label:
	var l := Label.new()
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


func _build_help() -> PanelContainer:
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.05, 0.05, 0.07, 0.86)
	sb.content_margin_left = 28
	sb.content_margin_right = 28
	sb.content_margin_top = 20
	sb.content_margin_bottom = 20
	sb.border_color = Color(1, 0.8, 0.5, 0.4)
	sb.set_border_width_all(1)
	p.add_theme_stylebox_override("panel", sb)
	p.custom_minimum_size = Vector2(940, 0)
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var rt := RichTextLabel.new()
	rt.bbcode_enabled = true
	rt.fit_content = true
	rt.scroll_active = false
	rt.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rt.add_theme_font_size_override("normal_font_size", 16)
	rt.add_theme_font_size_override("bold_font_size", 17)
	rt.text = """[b][color=#ffd38a]MIDI Craft[/color][/b]   everything turns: time runs sunwise round you · height is pitch · materials are instruments

You stand at the center of your song. Turn to find any moment of it; the Tide comes round to you every loop.

[b]Build[/b]  click to place a note, hold and sweep sunwise (right) to stretch it · right-click mine
        middle-click pick · scroll or 1–9 to choose · [ ] change lane (lanes are rings further out) · K snap to mode · G velocity
[b]Tide[/b]  P stop, or call it from the bar you're looking at · Shift-P jump it there · , and . tempo · - and = loop length
[b]Ore[/b]  Shift-drag to select · C craft into pattern ore: a small ring you can set into this one
        F step inside it · Backspace step out · R turn it widdershins (plays backwards) · T flip it (mirrors intervals) · Y fork
[b]Ring view[/b]  Tab: a steady grid of the active lane. Click/drag to place, move, resize;
        double-click ore to enter · A D turn · W S rise and sink · wheel zoom · Ctrl-wheel hotbar
[b]Walk[/b]  WASD · Shift run · Space jump · double-tap Space to fly · the bridge at the north gate leads out
[b]Keep it[/b]  Ctrl-Z undo · Ctrl-Y redo · Ctrl-S snapshot · Ctrl-E export MIDI, stems and world
[b]World[/b]  N skip ahead in the day · F2 screenshot · F3 fps · Esc free the mouse · F1 this help

Ore placed higher or lower transposes by scale degree, so it always stays in key.
Every copy of an ore is live: change the original and every copy changes.

[color=#ffd38a]Press any key or click to close.[/color]"""
	p.add_child(rt)
	return p


func toggle_help() -> void:
	_help.visible = not _help.visible


func show_help(on: bool) -> void:
	_help.visible = on


## Any key or click closes the help (the key isn't swallowed unless it's F1,
## Esc or a click, so you can start walking straight away).
func _input(event: InputEvent) -> void:
	if _help == null or not _help.visible or not Player.accepts(event):
		return
	if event is InputEventKey and event.pressed and not event.echo:
		_help.visible = false
		if event.physical_keycode in [KEY_F1, KEY_ESCAPE]:
			get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton and event.pressed:
		_help.visible = false
		get_viewport().set_input_as_handled()


func show_toast(text: String) -> void:
	_toast.text = text
	_toast.modulate.a = 1.0
	_toast_t = 3.2


func toggle_fps() -> void:
	_fps.visible = not _fps.visible


func _rebuild_hotbar() -> void:
	if builder == null or _hotbar == null:
		return
	for c in _hotbar.get_children():
		c.queue_free()
	var hb := builder.hotbar()
	for i in hb.size():
		var h: Dictionary = hb[i]
		var slot := PanelContainer.new()
		var sb := StyleBoxFlat.new()
		var on := i == builder.slot
		sb.bg_color = Color(0.1, 0.1, 0.12, 0.7) if not on else Color(0.3, 0.24, 0.14, 0.85)
		sb.border_color = Color(1, 0.82, 0.5) if on else Color(1, 1, 1, 0.15)
		sb.set_border_width_all(2 if on else 1)
		sb.content_margin_left = 4
		sb.content_margin_right = 4
		sb.content_margin_top = 4
		sb.content_margin_bottom = 2
		slot.add_theme_stylebox_override("panel", sb)
		slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var v := VBoxContainer.new()
		v.add_theme_constant_override("separation", 0)
		v.mouse_filter = Control.MOUSE_FILTER_IGNORE
		slot.add_child(v)
		var icon := TextureRect.new()
		icon.custom_minimum_size = Vector2(48, 48)
		icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var name := ""
		if h["k"] == "m":
			icon.texture = PixelTextures.icon(h["m"])
			name = Materials.INFO[h["m"]]["name"]
		else:
			var p := builder.graph.pattern(h["ref"])
			icon.texture = PixelTextures.icon(PixelTextures.ORE_LAYER, p.color)
			name = p.name
			if not h.get("ok", true):
				slot.modulate = Color(1, 1, 1, 0.35)
		v.add_child(icon)
		var key := _label(11, Color(1, 1, 1, 0.75))
		key.text = (str((i + 1) % 10) + " " if i < 10 else "") + name.left(9)
		key.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		key.custom_minimum_size.x = 56
		key.clip_text = true
		v.add_child(key)
		_hotbar.add_child(slot)
	var held := builder.held()
	if held["k"] == "m":
		var info: Dictionary = Materials.INFO[held["m"]]
		_held.text = "%s · %s · %s" % [info["name"], info["voice"], Builder.VEL_NAMES.get(builder.velocity, "")]
	else:
		var p := builder.graph.pattern(held["ref"])
		_held.text = "%s ore · %s" % [p.name, Builder.bars_text(p.length)]


func _process(delta: float) -> void:
	if builder == null or builder.ring == null:
		return
	var ring := builder.ring
	var g := builder.graph
	var p := ring.pattern()
	var path: Array = main.path
	var names := path.map(func(id): return g.pattern(id).name if g.pattern(id) else "?")
	_crumbs.text = " › ".join(names)
	var biome: String = Scale.BIOMES.get(g.mode, "")
	_info.text = "%s · %s %s · %d bpm · %s\nLane %d of %d · %s%s" % [
		biome, Scale.NOTE_NAMES[g.root], g.mode, int(g.bpm), Builder.bars_text(p.length),
		builder.lane + 1, ring.lane_count(), "snap to mode" if builder.lock else "chromatic",
		" · flying" if main.player.flying else ""]
	var ph := ring.playhead()
	if ph >= 0.0:
		_transport.text = "▶  bar %d.%d   (P to stop)" % [int(ph / 16.0) + 1, int(fmod(ph, 16.0) / 4.0) + 1]
	else:
		_transport.text = "■  P calls the Tide from here"
	_crosshair.visible = not ring_view.active
	_crosshair.queue_redraw()
	_overlay.queue_redraw()

	var tgt := ""
	var hov: Dictionary = fp.hover if not ring_view.active else {}
	if ring_view.active and not ring_view.hover.is_empty():
		var it := ring.item_at(ring_view.hover["x"], ring.y_of(ring_view.hover["row"]), builder.lane)
		if not it.is_empty():
			hov = {"item": it}
		elif not ring.is_drum():
			tgt = Scale.note_name(ring.y_of(ring_view.hover["row"]))
	if not hov.is_empty():
		var it: Dictionary = hov["item"]
		if it["t"] == "n":
			var pitch: String = Materials.KIT[clampi(it["y"], 0, 8)]["name"] if ring.is_drum() else Scale.note_name(it["y"])
			tgt = "%s · %s · %s" % [pitch, Materials.INFO[it["m"]]["name"], Builder.bars_text(it["l"])]
		else:
			var c := g.pattern(it["ref"])
			var tier: String = Ring.ORE_TIER_NAMES[clampi(g.depth_of(it["ref"]), 0, 4)]
			var t := "%s · %s ore" % [c.name if c else "?", tier]
			if it.get("retro", false):
				t += " · backwards"
			if it.get("inv", false):
				t += " · inverted"
			tgt = t + "\nF step inside · R turn · T flip · Y fork"
	_target.text = tgt

	if _toast_t > 0.0:
		_toast_t -= delta
		_toast.modulate.a = clampf(_toast_t / 0.6, 0.0, 1.0)
	if _fps.visible:
		_fps.text = "%d fps · %d voices" % [Engine.get_frames_per_second(), ring.stream.get_active_voices() if ring.stream else 0]


func _draw_crosshair() -> void:
	var c := _crosshair.size * 0.5
	var col := Color(1, 1, 1, 0.85)
	_crosshair.draw_line(c + Vector2(-9, 0), c + Vector2(-3, 0), col, 2.0)
	_crosshair.draw_line(c + Vector2(3, 0), c + Vector2(9, 0), col, 2.0)
	_crosshair.draw_line(c + Vector2(0, -9), c + Vector2(0, -3), col, 2.0)
	_crosshair.draw_line(c + Vector2(0, 3), c + Vector2(0, 9), col, 2.0)


## Ring view: note names down the left edge, bar numbers along the top.
func _draw_overlay() -> void:
	if ring_view == null or not ring_view.active or builder.ring == null:
		return
	var ring := builder.ring
	var g := builder.graph
	var sz := _overlay.size
	_overlay.draw_rect(Rect2(0, 0, 64, sz.y), Color(0.05, 0.05, 0.07, 0.75))
	_overlay.draw_rect(Rect2(0, 0, sz.x, 28), Color(0.05, 0.05, 0.07, 0.75))
	var row_px := absf(ring_view.screen_y(ring_view.center.y + Ring.B) - ring_view.screen_y(ring_view.center.y))
	var fs := clampi(int(row_px * 0.6), 9, 15)
	for r in ring.rows():
		var y := ring_view.screen_y((r + 0.5) * Ring.B)
		if y < 28 or y > sz.y:
			continue
		var text := ""
		var col := Color(0.85, 0.85, 0.85)
		if ring.is_drum():
			text = Materials.KIT[r]["name"]
		else:
			var pitch := ring.y_of(r)
			if row_px < 11 and not Scale.in_scale(pitch, g.root, g.mode):
				continue
			text = Scale.note_name(pitch)
			if not Scale.in_scale(pitch, g.root, g.mode):
				col = Color(0.55, 0.55, 0.58)
			if posmod(pitch - g.root, 12) == 0:
				col = Color(1.0, 0.8, 0.4)
		_overlay.draw_string(_font, Vector2(8, y + fs * 0.35), text, HORIZONTAL_ALIGNMENT_LEFT, 54, fs, col)
	var last_label := -1e9
	for s in range(0, ring.ring_steps(), 4):
		var x := ring_view.screen_x(s)
		if x < 64 or x > sz.x:
			continue
		var bar := s % 16 == 0
		if bar and x - last_label < 70.0:
			continue # a long song on one ring: bars too narrow to number them all
		if bar:
			last_label = x
			_overlay.draw_string(_font, Vector2(x + 4, 20), "Bar %d" % ((s % ring.length_steps()) / 16 + 1), HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color(1, 0.93, 0.8))
		else:
			_overlay.draw_line(Vector2(x, 20), Vector2(x, 28), Color(1, 1, 1, 0.3), 1.0)
	var ph := ring.tide_step()
	if ph >= 0.0:
		var x := ring_view.screen_x(ph)
		_overlay.draw_colored_polygon(PackedVector2Array([Vector2(x - 7, 2), Vector2(x + 7, 2), Vector2(x, 26)]), Color(1, 0.85, 0.35))
	_overlay.draw_string(_font, Vector2(76, sz.y - 16), "RING VIEW · lane %d · Tab to return · Shift-drag select, C craft" % (builder.lane + 1), HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color(1, 1, 1, 0.65))

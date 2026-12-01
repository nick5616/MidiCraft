extends Node3D
## The Sky: the song as a constellation you fly through.
##
## Every note is a star. Lines are the relations that make music a graph:
## each voice's melody as a thread from note to note, chords binding notes
## that sound together, echoes linking a phrase to its returns, and each
## note to the next time that same note sounds anywhere. The song plays; a
## star flares as its note sounds and light runs along each line as the music
## moves from one end to the other.
##
## Views (1-6) place the same stars by different cycles of the music: a
## spiral where each turn is a phrase, a helix with a turn per bar, a pitch
## spiral where octaves stack, the night sky around you, islands of voices,
## and a plain timeline. Stars glide between views in the order they play.
##
## No ground and no gravity: it isn't a realm you walk, you fly.

const STAR_SHADER := preload("res://game/shaders/star.gdshader")
const LINE_SHADER := preload("res://game/shaders/starline.gdshader")
const TEX_W := 256
const PHRASE := 64

## The views: id, name, what places the stars, star size (m).
const VIEWS := [
	["spiral", "Phrase spiral", "each turn is four bars; the same beat lines up on spokes, so repeats show as rays", 0.42],
	["helix", "Bar helix", "a turn per bar, rising through the song; the same beat stacks in a column", 0.38],
	["pitch", "Pitch spiral", "the circle of fifths around, octaves upward, time outward: every C stacks on every C", 0.42],
	["sky", "Night sky", "the whole song once around the horizon, pitch is altitude; you are at the center", 1.3],
	["islands", "Islands of voices", "each instrument its own island; within one, time spirals out", 0.4],
	["timeline", "Timeline", "time runs left to right, one lane per voice: the score, for reference", 0.36],
]

## Line layers: key, name, what links, curve, default on.
const LAYERS := [
	[KEY_Z, "thread", "Melody threads", "each note to the next in the same voice", 0.0, true],
	[KEY_X, "chords", "Chords", "notes that start together, low to high", 0.0, false],
	[KEY_C, "echoes", "Echoes", "a note to its return: same voice, same beat of the phrase, same pitch", 0.55, true],
	[KEY_V, "same", "Same note", "each note to the next time that pitch sounds, in any voice", 0.35, false],
]

const PALETTE := ["#7dd3fc", "#a5b4fc", "#c4b5fd", "#f0abfc", "#fda4af", "#fdba74", "#fde68a", "#bef264", "#6ee7b7", "#5eead4"]
const DAWN := ["#5bcefa", "#a9dcf7", "#f1eef6", "#f7c6d2", "#f5a9b8"]
const COLOR_MODES := ["voice", "pitch", "time"]

var graph: SongGraph
var title := ""
var L := 64
var n := 0
var s := PackedFloat32Array()
var len_ := PackedFloat32Array()
var pitch := PackedInt32Array()
var vel := PackedFloat32Array()
var lane := PackedInt32Array()
var drum := PackedByteArray()
var lanes := 1
var lane_names: Array = []

var _positions := {} # view id -> PackedVector3Array
var _view := 0
var _from_view := 0
var _morph := 1.0
var _pos_a: ImageTexture
var _pos_b: ImageTexture
var _note_tex: ImageTexture
var _col_tex: ImageTexture
var _color_mode := 0
var _star_mat: ShaderMaterial
var _line_mats := {} # layer id -> ShaderMaterial
var _line_nodes := {} # layer id -> MeshInstance3D
var _line_counts := {}
var _reveal := false
var _drums := true
var _order := PackedInt32Array() # stars sorted by start

var camera: Camera3D
var _yaw := 0.0
var _pitch := -0.5
var _vel := Vector3.ZERO
var _follow := false
var _glide := 0.0 # seconds left of an automatic glide
var bot := false

var stream: AudioStream
var _player: AudioStreamPlayer
var _hud: Label
var _keys: Label
var _toast: Label
var _toast_t := 0.0
var _help := true


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	# Scripted tests and captures of the Meadow still go to the Meadow.
	if args.has("--meadow") or (args.has("--capture") and not args.has("--sky")):
		get_tree().change_scene_to_file.call_deferred("res://game/main.tscn")
		return
	graph = Song.graph
	for a in args:
		if a.begins_with("--import-midi="):
			var res := MidiImport.import_file(a.substr("--import-midi=".length()))
			print("imported: %d bars, %d silent bars left out" % [res.get("bars", 0), res.get("skipped_bars", 0)])
			if res.get("ok", false):
				if Song.persist:
					Song.snapshot("before import")
				graph.load_dict(res["graph"].to_dict())
				if Song.persist:
					Song.save_now()
	get_window().files_dropped.connect(_on_files_dropped)
	_build_env()
	_build_camera()
	_build_hud()
	_load_song()
	if args.has("--sky-tour"):
		bot = true
		get_window().content_scale_aspect = Window.CONTENT_SCALE_ASPECT_KEEP
		var t: Node = load("res://tests/sky_tour.gd").new()
		add_child(t)
		t.run.call_deferred(self)
	else:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


# ---------------------------------------------------------------------------
# The song as stars

func _load_song() -> void:
	var root := graph.root_pattern()
	title = root.name
	L = root.length
	var events := SongCompiler.flatten(graph, graph.root_id)
	events = events.filter(func(e): return e["s"] >= 0.0 and e["s"] < L)
	n = events.size()
	s.resize(n)
	len_.resize(n)
	pitch.resize(n)
	vel.resize(n)
	lane.resize(n)
	drum.resize(n)
	lanes = maxi(1, root.lanes)
	for i in n:
		var e: Dictionary = events[i]
		s[i] = e["s"]
		len_[i] = maxf(e["l"], 0.5)
		pitch[i] = e["p"]
		vel[i] = e["v"] / 127.0
		lane[i] = e["lane"]
		drum[i] = 1 if e["drum"] else 0
		lanes = maxi(lanes, int(e["lane"]) + 1)
	_order = PackedInt32Array(range(n)) # flatten already sorts by start
	lane_names = _lane_names(root)
	_positions.clear()
	_note_tex = _texture(func(i): return Color(s[i], len_[i], vel[i], float(drum[i])))
	_col_tex = _texture(func(i): return _color_of(i))
	_pos_a = _pos_texture(_layout(VIEWS[_view][0]))
	_pos_b = _pos_a
	_build_stars()
	_build_lines()
	_start_audio()
	_place_camera_for_view()
	_toast_text("%s · %d bars · %d notes · %d voices" % [title, L / 16, n, lanes])


func _lane_names(root: Pattern) -> Array:
	var out: Array = []
	out.resize(lanes)
	for it in root.items:
		var ln: int = it["lane"]
		if ln < lanes and out[ln] == null and it["t"] == "p":
			var c := graph.pattern(it["ref"])
			if c:
				out[ln] = c.name.get_slice(" ", 0)
	for i in lanes:
		if out[i] == null:
			out[i] = "Voice %d" % (i + 1)
	return out


func _texture(f: Callable) -> ImageTexture:
	var rows := maxi(1, ceili(float(n) / TEX_W))
	var img := Image.create(TEX_W, rows, false, Image.FORMAT_RGBAF)
	for i in n:
		img.set_pixel(i % TEX_W, i / TEX_W, f.call(i))
	return ImageTexture.create_from_image(img)


func _pos_texture(p: PackedVector3Array) -> ImageTexture:
	return _texture(func(i): return Color(p[i].x, p[i].y, p[i].z, 1.0))


static func _palette(stops: Array, x: float) -> Color:
	var f := clampf(x, 0.0, 1.0) * (stops.size() - 1)
	var i := mini(floori(f), stops.size() - 2)
	return Color(stops[i]).lerp(Color(stops[i + 1]), f - i)


func _color_of(i: int) -> Color:
	match COLOR_MODES[_color_mode]:
		"pitch":
			if drum[i]:
				return Color("e0e7ff")
			# Around the circle of fifths, so harmonically close notes share a hue.
			var fifths := posmod((pitch[i] - graph.root) * 7, 12)
			return _palette(PALETTE, fifths / 11.0)
		"time":
			return _palette(DAWN, s[i] / L)
	if drum[i]:
		return Color("e0e7ff")
	return _palette(PALETTE, float(lane[i]) / maxf(1.0, lanes - 1))


## Where every star sits in a view.
func _layout(id: String) -> PackedVector3Array:
	if _positions.has(id):
		return _positions[id]
	var out := PackedVector3Array()
	out.resize(n)
	var golden := PI * (3.0 - sqrt(5.0))
	match id:
		"spiral":
			for i in n:
				var a := fposmod(s[i], PHRASE) / PHRASE * TAU
				var r := 6.0 + s[i] / PHRASE * 2.3
				out[i] = Vector3(sin(a) * r, (pitch[i] - 60) * 0.3 + _jit(i) * 0.3, -cos(a) * r)
		"helix":
			var height := maxf(L / 16.0 * 0.6, 40.0)
			for i in n:
				var a := fposmod(s[i], 16.0) / 16.0 * TAU
				var r := 7.0 + (pitch[i] - 36) * 0.38 + _jit(i) * 0.25
				out[i] = Vector3(sin(a) * r, s[i] / L * height - height * 0.5, -cos(a) * r)
		"pitch":
			for i in n:
				var fifths := posmod((pitch[i] - graph.root) * 7, 12)
				var a := fifths / 12.0 * TAU + _jit(i) * 0.04
				var r := 8.0 + s[i] / L * 55.0
				out[i] = Vector3(sin(a) * r, (pitch[i] - 60) * 0.7, -cos(a) * r)
		"sky":
			for i in n:
				var lon := s[i] / L * TAU
				var lat := clampf((pitch[i] - 58) / 26.0, -1.0, 1.0) * 1.05 + _jit(i) * 0.03
				var R := 110.0 + _jit(i) * 3.0
				out[i] = Vector3(cos(lat) * sin(lon) * R, sin(lat) * R, -cos(lat) * cos(lon) * R)
		"islands":
			var counts := PackedInt32Array()
			counts.resize(lanes)
			for i in n:
				counts[lane[i]] += 1
			var seen := PackedInt32Array()
			seen.resize(lanes)
			var ring := 46.0
			for i in n:
				var ln := lane[i]
				var ang := float(ln) / lanes * TAU
				var ir := 1.6 * sqrt(float(counts[ln])) * 0.22 + 2.0
				var k := seen[ln]
				seen[ln] += 1
				var rr := ir * sqrt((k + 0.5) / maxf(1.0, counts[ln]))
				var a := k * golden
				out[i] = Vector3(sin(ang) * ring + cos(a) * rr, (pitch[i] - 60) * 0.25, -cos(ang) * ring + sin(a) * rr)
		_:
			for i in n:
				out[i] = Vector3(s[i] / L * 220.0 - 110.0, (pitch[i] - 60) * 0.55, (lane[i] - lanes * 0.5) * 3.0)
	_positions[id] = out
	return out


func _jit(i: int) -> float:
	return fposmod(sin(i * 12.9898 + 4.1) * 43758.5453, 1.0) - 0.5


func _build_stars() -> void:
	var verts := PackedVector3Array()
	verts.resize(n)
	for i in n:
		verts[i] = Vector3(i, 0, 0)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_POINTS, arrays)
	_star_mat = ShaderMaterial.new()
	_star_mat.shader = STAR_SHADER
	var mi := MeshInstance3D.new()
	mi.name = "Stars"
	mi.mesh = mesh
	mi.material_override = _star_mat
	mi.custom_aabb = AABB(Vector3(-400, -400, -400), Vector3(800, 800, 800))
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	_bind(_star_mat)


func _bind(m: ShaderMaterial) -> void:
	m.set_shader_parameter("pos_a", _pos_a)
	m.set_shader_parameter("pos_b", _pos_b)
	m.set_shader_parameter("note_tex", _note_tex)
	m.set_shader_parameter("col_tex", _col_tex)
	m.set_shader_parameter("loop_len", float(L))


func _edges(id: String) -> Array:
	var out: Array = [] # [a, b] with a earlier
	match id:
		"thread":
			var last := {}
			for i in _order:
				if drum[i]:
					continue
				if last.has(lane[i]):
					var j: int = last[lane[i]]
					if s[i] - s[j] < 32.0:
						out.append([j, i])
				last[lane[i]] = i
		"chords":
			var k := 0
			while k < n:
				var group: Array = []
				var t0 := s[_order[k]]
				while k < n and s[_order[k]] == t0:
					if not drum[_order[k]]:
						group.append(_order[k])
					k += 1
				if group.size() >= 2:
					group.sort_custom(func(a, b): return pitch[a] < pitch[b])
					for g in group.size() - 1:
						out.append([group[g], group[g + 1]])
		"echoes":
			var last := {}
			for i in _order:
				var key := Vector3i(lane[i], int(fposmod(s[i], PHRASE) * 2.0), pitch[i])
				if last.has(key):
					out.append([last[key], i])
				last[key] = i
		"same":
			var last := {}
			for i in _order:
				if drum[i]:
					continue
				if last.has(pitch[i]):
					var j: int = last[pitch[i]]
					if lane[j] != lane[i]:
						out.append([j, i])
				last[pitch[i]] = i
	return out


func _build_lines() -> void:
	for l in LAYERS:
		var id: String = l[1]
		var edges := _edges(id)
		_line_counts[id] = edges.size()
		var seg := 6 if l[4] > 0.0 else 3
		var verts := PackedVector3Array()
		verts.resize(edges.size() * seg * 2)
		var v := 0
		for e in edges:
			for k in seg:
				verts[v] = Vector3(e[0], e[1], float(k) / seg)
				verts[v + 1] = Vector3(e[0], e[1], float(k + 1) / seg)
				v += 2
		var mi := MeshInstance3D.new()
		mi.name = "Lines " + id
		if not verts.is_empty():
			var arrays := []
			arrays.resize(Mesh.ARRAY_MAX)
			arrays[Mesh.ARRAY_VERTEX] = verts
			var mesh := ArrayMesh.new()
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_LINES, arrays)
			mi.mesh = mesh
		var m := ShaderMaterial.new()
		m.shader = LINE_SHADER
		m.set_shader_parameter("curve", l[4])
		m.set_shader_parameter("opacity", {"thread": 1.0, "chords": 0.7, "echoes": 0.45, "same": 0.4}[id])
		mi.material_override = m
		mi.custom_aabb = AABB(Vector3(-400, -400, -400), Vector3(800, 800, 800))
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.visible = l[5]
		add_child(mi)
		_bind(m)
		_line_mats[id] = m
		_line_nodes[id] = mi


# ---------------------------------------------------------------------------
# Sound

func _start_audio() -> void:
	if not ClassDB.class_exists("SongStream"):
		_toast_text("The audio engine isn't built; the sky is silent.")
		return
	if stream == null:
		stream = ClassDB.instantiate("SongStream")
		_player = AudioStreamPlayer.new()
		_player.stream = stream
		_player.bus = "Master"
		_player.volume_db = -3.0
		add_child(_player)
		_player.play()
	var events := SongCompiler.flatten(graph, graph.root_id)
	stream.set_tempo(graph.bpm)
	stream.set_events(SongCompiler.pack(events, L), L)
	stream.play(0.0)


func playhead() -> float:
	if stream == null or not stream.is_playing():
		return -1.0
	var a: float = stream.get_playhead(AudioServer.get_time_since_last_mix() - AudioServer.get_output_latency())
	return fposmod(a, float(L)) if a >= 0.0 else -1.0


# ---------------------------------------------------------------------------
# Views

func set_view(i: int) -> void:
	i = clampi(i, 0, VIEWS.size() - 1)
	if i == _view and _morph >= 1.0:
		return
	# Freeze wherever the stars are now as the start of the glide.
	var from := _layout(VIEWS[_view][0])
	if _morph < 1.0:
		var a := _layout(VIEWS[_from_view][0])
		var blended := PackedVector3Array()
		blended.resize(n)
		for k in n:
			var m := smoothstep(0.0, 1.0, clampf(_morph * 1.6 - s[k] / L * 0.6, 0.0, 1.0))
			blended[k] = a[k].lerp(from[k], m)
		from = blended
	_from_view = _view
	_view = i
	_pos_a = _pos_texture(from)
	_pos_b = _pos_texture(_layout(VIEWS[i][0]))
	for m in [_star_mat] + _line_mats.values():
		m.set_shader_parameter("pos_a", _pos_a)
		m.set_shader_parameter("pos_b", _pos_b)
		m.set_shader_parameter("sky_a", 1.0 if VIEWS[_from_view][0] == "sky" else 0.0)
		m.set_shader_parameter("sky_b", 1.0 if VIEWS[i][0] == "sky" else 0.0)
	_star_mat.set_shader_parameter("size_a", VIEWS[_from_view][3])
	_star_mat.set_shader_parameter("size_b", VIEWS[i][3])
	_morph = 0.0
	_glide_to_view(2.2)
	_toast_text("%s: %s" % [VIEWS[i][1], VIEWS[i][2]])


func cycle_colors() -> void:
	_color_mode = (_color_mode + 1) % COLOR_MODES.size()
	_col_tex = _texture(func(i): return _color_of(i))
	for m in [_star_mat] + _line_mats.values():
		m.set_shader_parameter("col_tex", _col_tex)
	_toast_text("Colors: %s" % {"voice": "by voice", "pitch": "by pitch, round the circle of fifths", "time": "by time, dawn to dusk"}[COLOR_MODES[_color_mode]])


func toggle_layer(id: String) -> void:
	var mi: MeshInstance3D = _line_nodes[id]
	mi.visible = not mi.visible
	for l in LAYERS:
		if l[1] == id:
			_toast_text("%s %s: %s" % [l[2], "on" if mi.visible else "off", l[3]])


## A good place to see a view from.
func view_pose(id: String) -> Array:
	match id:
		"spiral":
			return [Vector3(0, 78, 105), Vector3(0, -8, 0)]
		"helix":
			return [Vector3(0, 10, 75), Vector3(0, 0, 0)]
		"pitch":
			return [Vector3(0, 70, 90), Vector3(0, 0, 0)]
		"sky":
			return [Vector3(0, 2, 0), Vector3(0, 10, -100)]
		"islands":
			return [Vector3(0, 58, 78), Vector3(0, 0, 0)]
	return [Vector3(-60, 20, 70), Vector3(-20, 0, 0)]


var _glide_from := Transform3D()
var _glide_to := Transform3D()
var _glide_len := 1.0

func _glide_to_view(secs: float) -> void:
	var pose := view_pose(VIEWS[_view][0])
	glide_to(pose[0], pose[1], secs)


func glide_to(pos: Vector3, look: Vector3, secs: float) -> void:
	_glide_from = camera.global_transform
	_glide_to = Transform3D(Basis.looking_at(look - pos, Vector3.UP), pos)
	_glide_len = secs
	_glide = secs
	_vel = Vector3.ZERO


func _place_camera_for_view() -> void:
	var pose := view_pose(VIEWS[_view][0])
	camera.global_transform = Transform3D(Basis.looking_at(pose[1] - pose[0], Vector3.UP), pose[0])
	_sync_look()


func _sync_look() -> void:
	var e := camera.global_transform.basis.get_euler()
	_pitch = e.x
	_yaw = e.y


# ---------------------------------------------------------------------------
# Scene: sky, camera, HUD

func _build_env() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color("05060d")
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.glow_enabled = true
	env.glow_intensity = 0.9
	env.glow_strength = 1.0
	env.glow_bloom = 0.05
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_ADDITIVE
	env.set_glow_level(1, 1.0)
	env.set_glow_level(3, 0.6)
	env.set_glow_level(5, 0.4)
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)
	# Faint far dust for depth, so motion reads even between the song's stars.
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	var verts := PackedVector3Array()
	var cols := PackedColorArray()
	for i in 2500:
		var d := Vector3(rng.randfn(), rng.randfn(), rng.randfn()).normalized()
		verts.append(d * rng.randf_range(400.0, 700.0))
		cols.append(Color(0.55, 0.6, 0.8) * rng.randf_range(0.08, 0.3))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_COLOR] = cols
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_POINTS, arrays)
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.vertex_color_use_as_albedo = true
	m.use_point_size = true
	m.point_size = 2.0
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = m
	add_child(mi)


func _build_camera() -> void:
	camera = Camera3D.new()
	camera.fov = 70.0
	camera.near = 0.1
	camera.far = 2000.0
	add_child(camera)
	camera.current = true


func _build_hud() -> void:
	var canvas := CanvasLayer.new()
	add_child(canvas)
	var layer := Control.new()
	layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	canvas.add_child(layer)
	_hud = Label.new()
	_hud.position = Vector2(24, 18)
	_hud.add_theme_font_size_override("font_size", 17)
	_hud.add_theme_color_override("font_color", Color(0.88, 0.9, 1.0, 0.85))
	_hud.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.6))
	_hud.add_theme_constant_override("outline_size", 6)
	layer.add_child(_hud)
	_keys = Label.new()
	_keys.anchor_top = 1.0
	_keys.anchor_bottom = 1.0
	_keys.offset_left = 24
	_keys.offset_top = -92
	_keys.offset_bottom = -16
	_keys.add_theme_font_size_override("font_size", 14)
	_keys.add_theme_color_override("font_color", Color(0.8, 0.84, 1.0, 0.6))
	_keys.text = "1–6 views · Z threads · X chords · C echoes · V same note · B colors · N draw as it plays · K drums\nWASD fly · Space/Ctrl up/down · Shift fast · F follow the music · P play/stop · , . skip 4 bars\nM the Meadow · drop a .mid on the window to see another song · H hide this"
	layer.add_child(_keys)
	_toast = Label.new()
	_toast.anchor_left = 0.0
	_toast.anchor_right = 1.0
	_toast.offset_top = 70
	_toast.offset_bottom = 110
	_toast.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_toast.add_theme_font_size_override("font_size", 19)
	_toast.add_theme_color_override("font_color", Color(1, 0.96, 0.9))
	_toast.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.7))
	_toast.add_theme_constant_override("outline_size", 8)
	layer.add_child(_toast)


func _toast_text(t: String) -> void:
	_toast.text = t
	_toast.modulate.a = 1.0
	_toast_t = 4.0


# ---------------------------------------------------------------------------
# Frame

func _process(delta: float) -> void:
	if n == 0:
		return
	var ph := playhead()
	if _morph < 1.0:
		_morph = minf(1.0, _morph + delta / 2.4)
	var px := get_viewport().get_visible_rect().size.y * 0.5 / tan(deg_to_rad(camera.fov) * 0.5)
	_star_mat.set_shader_parameter("morph", _morph)
	_star_mat.set_shader_parameter("playhead", ph)
	_star_mat.set_shader_parameter("px_scale", px)
	_star_mat.set_shader_parameter("reveal", 1.0 if _reveal else 0.0)
	_star_mat.set_shader_parameter("drums", 1.0 if _drums else 0.0)
	for m in _line_mats.values():
		m.set_shader_parameter("morph", _morph)
		m.set_shader_parameter("playhead", ph)
		m.set_shader_parameter("reveal", 1.0 if _reveal else 0.0)
		m.set_shader_parameter("drums", 1.0 if _drums else 0.0)

	_move(delta, ph)

	var bar := "■ stopped" if ph < 0.0 else "▶ bar %d of %d" % [int(ph / 16.0) + 1, L / 16]
	var on: Array = []
	for l in LAYERS:
		if _line_nodes[l[1]].visible:
			on.append(l[2].to_lower())
	_hud.text = "%s · %s %s · %d bpm\n%s · %s\n%s" % [title, Scale.NOTE_NAMES[graph.root], graph.mode, int(graph.bpm), VIEWS[_view][1], ", ".join(on) if on else "no lines", bar]
	if _toast_t > 0.0:
		_toast_t -= delta
		_toast.modulate.a = clampf(_toast_t / 0.8, 0.0, 1.0)


func _move(delta: float, ph: float) -> void:
	if _glide > 0.0:
		_glide = maxf(0.0, _glide - delta)
		var k := smoothstep(0.0, 1.0, 1.0 - _glide / _glide_len)
		camera.global_transform = _glide_from.interpolate_with(_glide_to, k)
		if _glide <= 0.0:
			_sync_look()
		return
	if _follow and ph >= 0.0:
		_follow_music(delta, ph)
		return
	camera.rotation = Vector3(_pitch, _yaw, 0)
	if bot:
		return
	var dir := Vector3.ZERO
	if Input.is_physical_key_pressed(KEY_W):
		dir.z -= 1
	if Input.is_physical_key_pressed(KEY_S):
		dir.z += 1
	if Input.is_physical_key_pressed(KEY_A):
		dir.x -= 1
	if Input.is_physical_key_pressed(KEY_D):
		dir.x += 1
	var up := 0.0
	if Input.is_physical_key_pressed(KEY_SPACE):
		up += 1
	if Input.is_physical_key_pressed(KEY_CTRL):
		up -= 1
	var speed := 48.0 if Input.is_physical_key_pressed(KEY_SHIFT) else 14.0
	var want := (camera.global_transform.basis * dir + Vector3.UP * up).normalized() * speed if (dir != Vector3.ZERO or up != 0.0) else Vector3.ZERO
	_vel = _vel.lerp(want, clampf(delta * 6.0, 0.0, 1.0))
	camera.global_position += _vel * delta


## Rides alongside the music: keeps the notes sounding now in view, drifting
## round with them.
func _follow_music(delta: float, ph: float) -> void:
	var pos := _layout(VIEWS[_view][0])
	var c := Vector3.ZERO
	var w := 0.0
	# Notes from a beat ago to a bar ahead.
	var lo := _first_at(ph - 4.0)
	var k := lo
	while k < n and s[_order[k]] < ph + 16.0:
		var i := _order[k]
		var wt := 1.0 / (1.0 + absf(s[i] - ph))
		c += pos[i] * wt
		w += wt
		k += 1
	if w <= 0.0:
		return
	c /= w
	var id: String = VIEWS[_view][0]
	var eye: Vector3
	if id == "sky":
		eye = Vector3.ZERO + Vector3(0, 2, 0)
	else:
		var out := Vector3(c.x, 0, c.z)
		if out.length() < 1.0:
			out = Vector3(0, 0, 1)
		eye = c + out.normalized() * 22.0 + Vector3(0, 12, 0)
		if id == "timeline":
			eye = c + Vector3(-6, 8, 26)
		elif id == "islands":
			# The voices sounding now are on different islands: watch from above.
			eye = c * 0.3 + Vector3(0, 62, 58)
	var t := clampf(delta * 1.2, 0.0, 1.0)
	camera.global_position = camera.global_position.lerp(eye, t)
	var target := Transform3D(Basis.looking_at(c - camera.global_position, Vector3.UP), camera.global_position)
	camera.global_transform = Transform3D(camera.global_transform.basis.slerp(target.basis, clampf(delta * 2.5, 0.0, 1.0)), camera.global_position)
	_sync_look()


func _first_at(step: float) -> int:
	var lo := 0
	var hi := n
	while lo < hi:
		var mid := (lo + hi) / 2
		if s[_order[mid]] < step:
			lo = mid + 1
		else:
			hi = mid
	return lo


# ---------------------------------------------------------------------------
# Input

func _unhandled_input(event: InputEvent) -> void:
	if bot and event.device != Player.BOT_DEVICE:
		return
	if event is InputEventMouseMotion and (Input.mouse_mode == Input.MOUSE_MODE_CAPTURED or bot):
		_yaw -= event.relative.x * 0.0022
		_pitch = clampf(_pitch - event.relative.y * 0.0022, -1.5, 1.5)
		_follow = false
		_glide = 0.0
		return
	if event is InputEventMouseButton and event.pressed and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED and not bot:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		return
	if not (event is InputEventKey and event.pressed and not event.echo):
		return
	var code: int = event.physical_keycode
	for l in LAYERS:
		if code == l[0]:
			toggle_layer(l[1])
			return
	match code:
		KEY_1, KEY_2, KEY_3, KEY_4, KEY_5, KEY_6:
			set_view(code - KEY_1)
		KEY_B:
			cycle_colors()
		KEY_N:
			_reveal = not _reveal
			_toast_text("Drawing itself as it plays" if _reveal else "The whole song at once")
		KEY_K:
			_drums = not _drums
			_toast_text("Drums shown" if _drums else "Drums hidden")
		KEY_F:
			_follow = not _follow
			_glide = 0.0
			_toast_text("Following the music" if _follow else "Flying free")
		KEY_P:
			if stream and stream.is_playing():
				stream.stop()
			elif stream:
				stream.play(0.0)
		KEY_COMMA, KEY_PERIOD:
			var ph := playhead()
			if stream and ph >= 0.0:
				stream.play(fposmod(ph + (64.0 if code == KEY_PERIOD else -64.0), float(L)))
		KEY_H:
			_keys.visible = not _keys.visible
		KEY_M:
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
			get_tree().change_scene_to_file("res://game/main.tscn")
		KEY_ESCAPE:
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED else Input.MOUSE_MODE_CAPTURED


func _on_files_dropped(files: PackedStringArray) -> void:
	for f in files:
		if f.get_extension().to_lower() in ["mid", "midi"]:
			var res := MidiImport.import_file(f)
			if not res.get("ok", false):
				_toast_text("Couldn't read %s: %s" % [f.get_file(), res.get("error", "")])
				return
			if Song.persist:
				Song.snapshot("before import")
			graph.load_dict(res["graph"].to_dict())
			if Song.persist:
				Song.save_now()
			get_tree().reload_current_scene()
			return

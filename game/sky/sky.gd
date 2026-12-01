extends Node3D
## The Sky: the song as a constellation you fly through.
##
## Every note is a star. Lines are the relations that make music a graph:
## each voice's melody as a thread from note to note, chords binding notes
## that sound together, echoes linking a phrase to its returns, and each note
## to the next time that same note sounds anywhere.
##
## Everything means something, chosen for how people already hear and see
## (see "Meaning" in the spec, with its sources):
##   up / paler      higher pitch            (pitch-elevation, pitch-lightness)
##   bigger/brighter louder                  (loudness-size, loudness-brightness)
##   hue             the note's role in the key: gold home, coral settled,
##                   blue tension, violet outside the key (hue for kinds)
##   afterglow       what just sounded fades like a memory; the unheard is dim
##   line shimmer    dissonance: two notes that rub beat against each other
##   where you hear  each voice sounds from where its stars are sounding; near
##                   is loud and clear, far is soft and dull (distance cues)
##   the sky         warms when the music rests at home, cools under tension,
##                   brightens when it is loud and busy (music-color emotion)
##
## No ground and no gravity: it isn't a realm you walk, you fly.

const STAR_SHADER := preload("res://game/shaders/star.gdshader")
const LINE_SHADER := preload("res://game/shaders/starline.gdshader")
const TEX_W := 256
const PHRASE := 64

## The views: id, name, what places the stars, star size (m), audio unit size (m).
const VIEWS := [
	["ensemble", "Ensemble", "each instrument has its own place around you, and you hear it from there; its notes wind out in four-bar turns, low voices low and high voices high", 0.42, 16.0],
	["spiral", "Phrase spiral", "each turn is four bars; the same beat lines up on spokes, so repeats show as rays", 0.42, 45.0],
	["helix", "Bar helix", "a turn per bar, rising through the song; the same beat stacks in a column", 0.38, 34.0],
	["pitch", "Pitch spiral", "the circle of fifths around, octaves upward, time outward: every C stacks on every C", 0.42, 40.0],
	["sky", "Night sky", "the whole song once around the horizon, pitch is altitude; you are at the center", 1.3, 70.0],
	["timeline", "Timeline", "time runs left to right, one lane per voice: the score, for reference", 0.36, 50.0],
]

## Line layers: key, id, name, what links, curve, default on, brightness.
const LAYERS := [
	[KEY_Z, "thread", "Melody threads", "each note to the next in the same voice", 0.0, true, 1.0],
	[KEY_X, "chords", "Chords", "notes that start together, low to high", 0.0, false, 0.7],
	[KEY_C, "echoes", "Echoes", "a note to its return: same voice, same beat of the phrase, same pitch", 0.55, true, 0.45],
	[KEY_V, "same", "Same note", "each note to the next time that pitch sounds, in any voice", 0.35, false, 0.4],
]

## The note's role in the key: home (the root), settled (the rest of the home
## chord), tension (other notes of the key), outside the key.
const ROLE_COLORS := [Color("ffb21f"), Color("ff6a45"), Color("3d8eff"), Color("b15cff")]
const ROLE_WORDS := ["home: the key's root", "settled: part of the home chord", "tension: wants to move on", "outside the key: a color note"]
const VOICE_PALETTE := ["#7dd3fc", "#a5b4fc", "#c4b5fd", "#f0abfc", "#fda4af", "#fdba74", "#fde68a", "#bef264", "#6ee7b7", "#5eead4"]
const DAWN := ["#5bcefa", "#a9dcf7", "#f1eef6", "#f7c6d2", "#f5a9b8"]
const COLOR_MODES := ["feeling", "voice", "time"]
## Consonant interval classes (unison, thirds, fourth, fifth, sixths).
const CONSONANT := [0, 3, 4, 5, 7, 8, 9]
## How light each kit piece is (kick deep, cymbals bright).
const KIT_LIGHT := {36: 0.0, 37: 0.6, 38: 0.45, 39: 0.5, 45: 0.25, 50: 0.4, 42: 0.9, 46: 0.85, 49: 1.0}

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
var role := PackedByteArray()
var lanes := 1
var lane_names: Array = []
var lane_order: Array = [] # lane -> Array of its stars' indices, by start
var voice_dir: Array = [] # lane -> Vector3 (its place in the ensemble)
var voice_center: Array = []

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
var _reveal := false
var _drums := true
var _env: Environment
var _mood := Color("05060d")
var _hover := -1
var _hover_frame := 0

var camera: Camera3D
var _yaw := 0.0
var _pitch := -0.2
var _vel := Vector3.ZERO
var _follow := false
var _glide := 0.0 # seconds left of an automatic glide
var bot := false

## One voice of sound per instrument, each placed where its stars sound.
var _voices: Array = [] # {lane, stream, player, pos}
var _hud: Label
var _keys: Label
var _toast: Label
var _detail: Label
var _legend: PanelContainer
var _cross: Control
var _toast_t := 0.0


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
			if res.get("ok", false):
				if Song.persist:
					Song.snapshot("before import")
				graph.load_dict(res["graph"].to_dict())
				if Song.persist:
					Song.save_now()
	get_window().files_dropped.connect(_on_files_dropped)
	_setup_audio_buses()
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


func _setup_audio_buses() -> void:
	if AudioServer.get_bus_index("Music") >= 0:
		return
	AudioServer.add_bus()
	var i := AudioServer.bus_count - 1
	AudioServer.set_bus_name(i, "Music")
	AudioServer.set_bus_send(i, "Master")
	# A little room, so distance has its natural cue: far sounds are more echo.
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


# ---------------------------------------------------------------------------
# The song as stars

func _load_song() -> void:
	var root := graph.root_pattern()
	title = root.name
	L = root.length
	var events := SongCompiler.flatten(graph, graph.root_id)
	events = events.filter(func(e): return e["s"] >= 0.0 and e["s"] < L)
	n = events.size()
	# (Packed arrays are values in GDScript: each is resized in place.)
	s.resize(n)
	len_.resize(n)
	pitch.resize(n)
	vel.resize(n)
	lane.resize(n)
	drum.resize(n)
	role.resize(n)
	lanes = maxi(1, root.lanes)
	for i in n:
		var e: Dictionary = events[i]
		s[i] = e["s"]
		len_[i] = maxf(e["l"], 0.5)
		pitch[i] = e["p"]
		vel[i] = e["v"] / 127.0
		lane[i] = e["lane"]
		drum[i] = 1 if e["drum"] else 0
		role[i] = 1 if e["drum"] else Scale.degree_role(e["p"], graph.root, graph.mode)
		lanes = maxi(lanes, int(e["lane"]) + 1)
	lane_order = []
	for l in lanes:
		lane_order.append([])
	for i in n: # flatten sorts by start, so each lane's list is in time order
		lane_order[lane[i]].append(i)
	lane_names = _lane_names(root)
	_place_voices()
	_positions.clear()
	_note_tex = _texture(func(i): return Color(s[i], len_[i], vel[i], float(drum[i])))
	_col_tex = _texture(func(i): return _color_of(i))
	_pos_a = _pos_texture(_layout(VIEWS[_view][0]))
	_pos_b = _pos_a
	_build_stars()
	_build_lines()
	_start_audio()
	_place_camera_for_view()
	_toast_text("%s · %d bars · %d notes · %d instruments. L shows what everything means." % [title, L / 16, n, lanes])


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


## Where each instrument stands around you, as a band is mixed: drums and the
## lowest voice in front, the busiest voices next to them, the rest spreading
## out to the sides and behind. Height follows each voice's register.
func _place_voices() -> void:
	voice_dir = []
	voice_center = []
	var info: Array = []
	for l in lanes:
		var cnt: int = lane_order[l].size()
		var sum := 0.0
		var dr := false
		for i in lane_order[l]:
			sum += pitch[i]
			dr = dr or drum[i] == 1
		info.append({"lane": l, "count": cnt, "mean": sum / maxf(1.0, cnt), "drum": dr})
	var by: Array = info.duplicate()
	by.sort_custom(func(a, b):
		if a["drum"] != b["drum"]:
			return a["drum"]
		return a["count"] > b["count"])
	# The lowest voice goes front and center with the drums.
	var bass := -1
	var low := 999.0
	for v in info:
		if not v["drum"] and v["count"] > 0 and v["mean"] < low:
			low = v["mean"]
			bass = v["lane"]
	var angles := {}
	var slot := 0
	for v in by:
		var l: int = v["lane"]
		if v["drum"]:
			angles[l] = 0.0
		elif l == bass:
			angles[l] = 0.0
		else:
			slot += 1
			var side := 1.0 if slot % 2 == 1 else -1.0
			angles[l] = side * minf(28.0 * ceili(slot / 2.0), 165.0)
	for l in lanes:
		var a := deg_to_rad(angles.get(l, 0.0))
		var d := Vector3(sin(a), 0.0, -cos(a))
		voice_dir.append(d)
		var mean: float = info[l]["mean"]
		var y := -6.0 if info[l]["drum"] else (mean - 60.0) * 0.45
		var dist := 22.0 if (info[l]["drum"] or l == bass) else 26.0
		if info[l]["drum"]:
			dist = 18.0
		voice_center.append(d * dist + Vector3(0, y, 0))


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


## Lighter as notes go higher, deeper as they go lower (pitch-lightness).
func _by_height(c: Color, i: int) -> Color:
	var h := clampf((pitch[i] - 40.0) / 44.0, 0.0, 1.0)
	return c.darkened(0.3 * (1.0 - h)).lerp(Color(1, 1, 1), 0.16 * h * h)


func _color_of(i: int) -> Color:
	if drum[i]:
		# Kit pieces are colorless, from a deep kick to bright cymbals.
		var k: float = KIT_LIGHT.get(pitch[i], 0.5)
		return Color("b8704f").lerp(Color("eef2ff"), k)
	match COLOR_MODES[_color_mode]:
		"voice":
			return _by_height(_palette(VOICE_PALETTE, float(lane[i]) / maxf(1.0, lanes - 1)), i)
		"time":
			return _palette(DAWN, s[i] / L)
	return _by_height(ROLE_COLORS[role[i]], i)


## Where every star sits in a view.
func _layout(id: String) -> PackedVector3Array:
	if _positions.has(id):
		return _positions[id]
	var out := PackedVector3Array()
	out.resize(n)
	match id:
		"ensemble":
			# Each instrument is a small spiral facing you: the clock hand is the
			# beat of the four-bar phrase, time winds outward, and pitch lifts
			# notes above or below the instrument's own register.
			var mean := PackedFloat32Array()
			mean.resize(lanes)
			for l in lanes:
				var sm := 0.0
				for i in lane_order[l]:
					sm += pitch[i]
				mean[l] = sm / maxf(1.0, lane_order[l].size())
			for i in n:
				var l := lane[i]
				var d: Vector3 = voice_dir[l]
				var right := Vector3(-d.z, 0, d.x) # facing you, so left and right are yours
				var a := fposmod(s[i], PHRASE) / PHRASE * TAU
				var r := 1.2 + s[i] / L * 6.5
				var up := cos(a) * r + (pitch[i] - mean[l]) * (0.08 if drum[i] else 0.16)
				out[i] = voice_center[l] + right * (sin(a) * r) + Vector3(0, up, 0) + d * (_jit(i) * 0.6)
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
	_star_mat.set_shader_parameter("size_a", VIEWS[_view][3])
	_star_mat.set_shader_parameter("size_b", VIEWS[_view][3])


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
			for l in lanes:
				var prev := -1
				for i in lane_order[l]:
					if drum[i]:
						continue
					if prev >= 0 and s[i] - s[prev] < 32.0:
						out.append([prev, i])
					prev = i
		"chords":
			var k := 0
			while k < n:
				var group: Array = []
				var t0 := s[k]
				while k < n and s[k] == t0:
					if not drum[k]:
						group.append(k)
					k += 1
				if group.size() >= 2:
					group.sort_custom(func(a, b): return pitch[a] < pitch[b])
					for g in group.size() - 1:
						out.append([group[g], group[g + 1]])
		"echoes":
			var last := {}
			for i in n:
				var key := Vector3i(lane[i], int(fposmod(s[i], PHRASE) * 2.0), pitch[i])
				if last.has(key):
					out.append([last[key], i])
				last[key] = i
		"same":
			var last := {}
			for i in n:
				if drum[i]:
					continue
				if last.has(pitch[i]):
					var j: int = last[pitch[i]]
					if lane[j] != lane[i]:
						out.append([j, i])
				last[pitch[i]] = i
	return out


## Two notes rub when their interval is a second, a tritone or a seventh.
func _rubs(a: int, b: int) -> bool:
	if drum[a] or drum[b]:
		return false
	return not (posmod(pitch[b] - pitch[a], 12) in CONSONANT)


func _build_lines() -> void:
	for l in LAYERS:
		var id: String = l[1]
		var edges := _edges(id)
		var seg := 6 if l[4] > 0.0 else 3
		var harmonic: bool = id == "thread" or id == "chords"
		var verts := PackedVector3Array()
		verts.resize(edges.size() * seg * 2)
		var v := 0
		for e in edges:
			# Dissonant pairs carry +2 on "along", so the shader can make them shimmer.
			var d := 2.0 if harmonic and _rubs(e[0], e[1]) else 0.0
			for k in seg:
				verts[v] = Vector3(e[0], e[1], float(k) / seg + d)
				verts[v + 1] = Vector3(e[0], e[1], float(k + 1) / seg + d)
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
		m.set_shader_parameter("opacity", l[6])
		mi.material_override = m
		mi.custom_aabb = AABB(Vector3(-400, -400, -400), Vector3(800, 800, 800))
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.visible = l[5]
		add_child(mi)
		_bind(m)
		_line_mats[id] = m
		_line_nodes[id] = mi


# ---------------------------------------------------------------------------
# Sound: one source per instrument, where its music is

func _start_audio() -> void:
	if not ClassDB.class_exists("SongStream"):
		_toast_text("The audio engine isn't built; the sky is silent.")
		return
	for v in _voices:
		v["player"].queue_free()
	_voices.clear()
	var events := SongCompiler.flatten(graph, graph.root_id)
	var per := {}
	for e in events:
		var l: int = e["lane"]
		if not per.has(l):
			per[l] = []
		per[l].append(e)
	for l in per:
		var st: AudioStream = ClassDB.instantiate("SongStream")
		var p := AudioStreamPlayer3D.new()
		p.stream = st
		p.bus = "Music"
		p.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		p.unit_size = VIEWS[_view][4]
		p.max_db = 4.0
		p.max_distance = 600.0
		p.panning_strength = 1.0
		# Distance dulls a sound as well as quietening it.
		p.attenuation_filter_cutoff_hz = 3500.0
		p.attenuation_filter_db = -16.0
		p.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_DISABLED
		p.position = voice_center[l] if l < voice_center.size() else Vector3.ZERO
		add_child(p)
		st.set_tempo(graph.bpm)
		st.set_events(SongCompiler.pack(per[l], L), L)
		p.play()
		_voices.append({"lane": l, "stream": st, "player": p, "pos": p.position})
	_play_from(0.0)


## Starts every instrument together (all in the same audio block).
func _play_from(step: float) -> void:
	for v in _voices:
		v["stream"].play(step)


func _stop() -> void:
	for v in _voices:
		v["stream"].stop()


func playhead() -> float:
	if _voices.is_empty():
		return -1.0
	var st: AudioStream = _voices[0]["stream"]
	if not st.is_playing():
		return -1.0
	var a: float = st.get_playhead(AudioServer.get_time_since_last_mix() - AudioServer.get_output_latency())
	return fposmod(a, float(L)) if a >= 0.0 else -1.0


## Each instrument's sound moves to where its stars are sounding now.
func _move_voices(delta: float, ph: float) -> void:
	if ph < 0.0:
		return
	var pos := _layout(VIEWS[_view][0])
	var k := clampf(delta * 6.0, 0.0, 1.0)
	for v in _voices:
		var idx: Array = lane_order[v["lane"]]
		var c := Vector3.ZERO
		var w := 0.0
		var j := _first_in(idx, ph - 3.0)
		while j < idx.size() and s[idx[j]] < ph + 1.0:
			var i: int = idx[j]
			var wt := vel[i] / (1.0 + absf(s[i] - ph))
			c += pos[i] * wt
			w += wt
			j += 1
		if w > 0.0:
			v["pos"] = (v["pos"] as Vector3).lerp(c / w, k)
		v["player"].position = v["pos"]


func _first_in(idx: Array, step: float) -> int:
	var lo := 0
	var hi := idx.size()
	while lo < hi:
		var mid := (lo + hi) / 2
		if s[idx[mid]] < step:
			lo = mid + 1
		else:
			hi = mid
	return lo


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
	for v in _voices:
		v["player"].unit_size = VIEWS[i][4]
	_morph = 0.0
	_glide_to_view(2.2)
	_toast_text("%s: %s" % [VIEWS[i][1], VIEWS[i][2]])


func cycle_colors() -> void:
	_color_mode = (_color_mode + 1) % COLOR_MODES.size()
	_col_tex = _texture(func(i): return _color_of(i))
	for m in [_star_mat] + _line_mats.values():
		m.set_shader_parameter("col_tex", _col_tex)
	_toast_text("Colors: %s" % {"feeling": "by feeling: gold home, coral settled, blue tension, violet outside the key", "voice": "one color per instrument", "time": "by time, dawn to dusk"}[COLOR_MODES[_color_mode]])
	_legend_text()


func toggle_layer(id: String) -> void:
	var mi: MeshInstance3D = _line_nodes[id]
	mi.visible = not mi.visible
	for l in LAYERS:
		if l[1] == id:
			_toast_text("%s %s: %s" % [l[2], "on" if mi.visible else "off", l[3]])


## A good place to see a view from.
func view_pose(id: String) -> Array:
	match id:
		"ensemble":
			return [Vector3(0, 1.5, 4.0), Vector3(0, 0, -20)]
		"spiral":
			return [Vector3(0, 78, 105), Vector3(0, -8, 0)]
		"helix":
			return [Vector3(0, 10, 75), Vector3(0, 0, 0)]
		"pitch":
			return [Vector3(0, 70, 90), Vector3(0, 0, 0)]
		"sky":
			return [Vector3(0, 2, 0), Vector3(0, 10, -100)]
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
	_env = Environment.new()
	_env.background_mode = Environment.BG_COLOR
	_env.background_color = _mood
	_env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	_env.glow_enabled = true
	_env.glow_intensity = 0.9
	_env.glow_strength = 1.0
	_env.glow_bloom = 0.05
	_env.glow_blend_mode = Environment.GLOW_BLEND_MODE_ADDITIVE
	_env.set_glow_level(1, 1.0)
	_env.set_glow_level(3, 0.6)
	_env.set_glow_level(5, 0.4)
	var we := WorldEnvironment.new()
	we.environment = _env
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
	# You hear from where you are.
	var ear := AudioListener3D.new()
	camera.add_child(ear)
	ear.make_current()


func _label(size: int, alpha := 0.85) -> Label:
	var l := Label.new()
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", Color(0.9, 0.92, 1.0, alpha))
	l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.6))
	l.add_theme_constant_override("outline_size", 6)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


func _build_hud() -> void:
	var canvas := CanvasLayer.new()
	add_child(canvas)
	var layer := Control.new()
	layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	canvas.add_child(layer)
	_hud = _label(17)
	_hud.position = Vector2(24, 18)
	layer.add_child(_hud)
	_keys = _label(14, 0.6)
	_keys.anchor_top = 1.0
	_keys.anchor_bottom = 1.0
	_keys.offset_left = 24
	_keys.offset_top = -92
	_keys.offset_bottom = -16
	_keys.text = "1–6 views · Z threads · X chords · C echoes · V same note · B colors · N draw as it plays · K drums · L what it all means\nWASD fly · Space/Ctrl up/down · Shift fast · F follow the music · P play/stop · , . skip 4 bars · aim at a star to read it\nM the Meadow · drop a .mid on the window to see another song · H hide this"
	layer.add_child(_keys)
	_toast = _label(19, 1.0)
	_toast.anchor_left = 0.0
	_toast.anchor_right = 1.0
	_toast.offset_top = 70
	_toast.offset_bottom = 110
	_toast.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_toast.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	layer.add_child(_toast)
	# Details on demand: what the star under the crosshair is.
	_detail = _label(16, 0.95)
	_detail.anchor_left = 0.5
	_detail.anchor_right = 0.5
	_detail.anchor_top = 0.5
	_detail.anchor_bottom = 0.5
	_detail.offset_left = 22
	_detail.offset_top = 14
	_detail.offset_right = 620
	layer.add_child(_detail)
	_cross = Control.new()
	_cross.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_cross.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_cross.draw.connect(func():
		var c := _cross.size * 0.5
		var col := Color(1, 1, 1, 0.5)
		_cross.draw_arc(c, 9.0, 0.0, TAU, 24, col, 1.2))
	layer.add_child(_cross)
	# The legend: what everything means, in plain words.
	_legend = PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.03, 0.035, 0.07, 0.82)
	sb.border_color = Color(0.75, 0.8, 1.0, 0.25)
	sb.set_border_width_all(1)
	sb.set_content_margin_all(18)
	_legend.add_theme_stylebox_override("panel", sb)
	_legend.anchor_left = 1.0
	_legend.anchor_right = 1.0
	_legend.offset_left = -520
	_legend.offset_right = -20
	_legend.offset_top = 20
	_legend.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var rt := RichTextLabel.new()
	rt.name = "Text"
	rt.bbcode_enabled = true
	rt.fit_content = true
	rt.scroll_active = false
	rt.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rt.add_theme_font_size_override("normal_font_size", 15)
	rt.add_theme_font_size_override("bold_font_size", 15)
	_legend.add_child(rt)
	layer.add_child(_legend)
	_legend.visible = false
	_legend_text()


func _legend_text() -> void:
	if _legend == null:
		return
	var rt: RichTextLabel = _legend.get_node("Text")
	var hue := ""
	match COLOR_MODES[_color_mode]:
		"feeling":
			hue = "[color=#ffb21f]Gold[/color] is home, the key's root. [color=#ff6a45]Coral[/color] is the rest of the home chord: settled. [color=#3d8eff]Blue[/color] is tension, notes that want to move on. [color=#b15cff]Violet[/color] is outside the key."
		"voice":
			hue = "Each instrument has its own color."
		"time":
			hue = "Color runs from the start of the song (blue) to its end (pink)."
	rt.text = "[b]What everything means[/b]\n\n" + \
		"[b]Up[/b] is higher, and higher notes are paler; low notes are deeper in color.\n" + \
		"[b]Bigger and brighter[/b] is louder.\n" + hue + " Drums are colorless, from a deep kick to bright cymbals.\n" + \
		"[b]A star flares[/b] when it sounds and keeps an afterglow for a few bars, like a memory.\n" + \
		"[b]Lines[/b] are warm and steady when two notes agree, cool and shimmering when they rub, the way close notes beat against each other.\n" + \
		"[b]Sound comes from where its stars are.[/b] Near is loud and clear, far is soft and dull. Fly to an instrument to hear it up close.\n" + \
		"[b]The sky[/b] warms when the music rests at home and cools under tension, and brightens when it gets loud and busy.\n\n" + \
		"[color=#9aa3c0]L hides this.[/color]"


func _toast_text(t: String) -> void:
	_toast.text = t
	_toast.modulate.a = 1.0
	_toast_t = 4.5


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
	_star_mat.set_shader_parameter("hover", float(_hover))
	for m in _line_mats.values():
		m.set_shader_parameter("morph", _morph)
		m.set_shader_parameter("playhead", ph)
		m.set_shader_parameter("reveal", 1.0 if _reveal else 0.0)
		m.set_shader_parameter("drums", 1.0 if _drums else 0.0)

	_move(delta, ph)
	_move_voices(delta, ph)
	_feel_mood(delta, ph)
	_hover_frame += 1
	if _hover_frame % 3 == 0:
		_pick()

	var bar := "■ stopped" if ph < 0.0 else "▶ bar %d of %d" % [int(ph / 16.0) + 1, L / 16]
	var on: Array = []
	for l in LAYERS:
		if _line_nodes[l[1]].visible:
			on.append(l[2].to_lower())
	_hud.text = "%s · %s %s · %d bpm\n%s · %s\n%s" % [title, Scale.NOTE_NAMES[graph.root], graph.mode, int(graph.bpm), VIEWS[_view][1], ", ".join(on) if on else "no lines", bar]
	if _toast_t > 0.0:
		_toast_t -= delta
		_toast.modulate.a = clampf(_toast_t / 0.8, 0.0, 1.0)


## The sky's mood follows the music: warm when it rests at home, cool under
## tension; brighter and its glow stronger when loud and busy.
func _feel_mood(delta: float, ph: float) -> void:
	var tension := 0.5
	var loud := 0.0
	if ph >= 0.0:
		var weights := [0.0, 0.25, 0.75, 1.0]
		var t := 0.0
		var w := 0.0
		var lo := _first_all(ph - 2.0)
		var k := lo
		while k < n and s[k] < ph + 0.25:
			if not drum[k]:
				t += weights[role[k]] * vel[k]
				w += vel[k]
			loud += vel[k]
			k += 1
		if w > 0.0:
			tension = t / w
		loud = clampf(loud / 7.0, 0.0, 1.0)
	var minor := graph.mode in ["Aeolian", "Dorian", "Phrygian", "Locrian"]
	var warm := Color("1c0f12")
	var cool := Color("070c22")
	var target := warm.lerp(cool, clampf(tension + (0.15 if minor else -0.1), 0.0, 1.0))
	target = Color("04050b").lerp(target, 0.35 + 0.65 * loud)
	_mood = _mood.lerp(target, clampf(delta * 1.5, 0.0, 1.0))
	_env.background_color = _mood
	_env.glow_intensity = lerpf(_env.glow_intensity, 0.75 + 0.45 * loud, clampf(delta * 2.0, 0.0, 1.0))


func _first_all(step: float) -> int:
	var lo := 0
	var hi := n
	while lo < hi:
		var mid := (lo + hi) / 2
		if s[mid] < step:
			lo = mid + 1
		else:
			hi = mid
	return lo


## Details on demand: the star nearest the crosshair, within a couple of degrees.
func _pick() -> void:
	_hover = -1
	if _morph < 1.0:
		_detail.text = ""
		return
	var pos := _layout(VIEWS[_view][0])
	var o := camera.global_position
	var f := -camera.global_transform.basis.z
	var best := 0.9993 # about 2 degrees
	var best_d := 1e9
	for i in n:
		if drum[i] and not _drums:
			continue
		var d := pos[i] - o
		var dl := d.length()
		if dl < 0.5:
			continue
		var c := d.dot(f) / dl
		if c > best or (c > 0.9993 and absf(c - best) < 0.0002 and dl < best_d):
			best = c
			best_d = dl
			_hover = i
	if _hover < 0:
		_detail.text = ""
		return
	var i := _hover
	var bar := int(s[i] / 16.0) + 1
	var beat := int(fmod(s[i], 16.0) / 4.0) + 1
	var who: String = lane_names[lane[i]] if lane[i] < lane_names.size() else "?"
	if drum[i]:
		var kit := "drum"
		for k in Materials.KIT:
			if k["note"] == pitch[i]:
				kit = k["name"]
		_detail.text = "%s · %s\nbar %d, beat %d · %s" % [kit, who, bar, beat, _loud_word(vel[i])]
	else:
		_detail.text = "%s · %s\nbar %d, beat %d · %s · %s\n%s" % [Scale.note_name(pitch[i]), who, bar, beat, _len_word(len_[i]), _loud_word(vel[i]), ROLE_WORDS[role[i]]]


func _loud_word(v: float) -> String:
	if v > 0.85:
		return "loud"
	if v > 0.6:
		return "firm"
	if v > 0.35:
		return "soft"
	return "very soft"


func _len_word(l: float) -> String:
	if l >= 16.0:
		return "held for a bar or more"
	if l >= 4.0:
		return "%d beats" % int(round(l / 4.0)) if l >= 8.0 else "a beat"
	return "short"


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
	var dir := Vector3.ZERO
	var up := 0.0
	var fast := false
	if bot:
		dir = _bot_move
		up = _bot_up
	else:
		if Input.is_physical_key_pressed(KEY_W):
			dir.z -= 1
		if Input.is_physical_key_pressed(KEY_S):
			dir.z += 1
		if Input.is_physical_key_pressed(KEY_A):
			dir.x -= 1
		if Input.is_physical_key_pressed(KEY_D):
			dir.x += 1
		if Input.is_physical_key_pressed(KEY_SPACE):
			up += 1
		if Input.is_physical_key_pressed(KEY_CTRL):
			up -= 1
		fast = Input.is_physical_key_pressed(KEY_SHIFT)
	var speed := 48.0 if fast else 14.0
	var want := (camera.global_transform.basis * dir + Vector3.UP * up).normalized() * speed if (dir != Vector3.ZERO or up != 0.0) else Vector3.ZERO
	_vel = _vel.lerp(want, clampf(delta * 6.0, 0.0, 1.0))
	camera.global_position += _vel * delta


## The tour bot's hands on the keys.
var _bot_move := Vector3.ZERO
var _bot_up := 0.0


## Rides alongside the music: keeps the notes sounding now in view, drifting
## round with them.
func _follow_music(delta: float, ph: float) -> void:
	var pos := _layout(VIEWS[_view][0])
	var c := Vector3.ZERO
	var w := 0.0
	var k := _first_all(ph - 4.0)
	while k < n and s[k] < ph + 16.0:
		var wt := 1.0 / (1.0 + absf(s[k] - ph))
		c += pos[k] * wt
		w += wt
		k += 1
	if w <= 0.0:
		return
	c /= w
	var id: String = VIEWS[_view][0]
	var eye: Vector3
	match id:
		"sky":
			eye = Vector3(0, 2, 0)
		"ensemble":
			eye = Vector3(0, 1.5, 4.0) # you stay in the middle of the band and turn to what's playing
		"timeline":
			eye = c + Vector3(-6, 8, 26)
		_:
			var out := Vector3(c.x, 0, c.z)
			if out.length() < 1.0:
				out = Vector3(0, 0, 1)
			eye = c + out.normalized() * 22.0 + Vector3(0, 12, 0)
	var t := clampf(delta * 1.2, 0.0, 1.0)
	camera.global_position = camera.global_position.lerp(eye, t)
	var target := Basis.looking_at(c - camera.global_position, Vector3.UP)
	camera.global_transform = Transform3D(camera.global_transform.basis.slerp(target, clampf(delta * 2.0, 0.0, 1.0)), camera.global_position)
	_sync_look()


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
		KEY_L:
			_legend.visible = not _legend.visible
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
			if playhead() >= 0.0:
				_stop()
			else:
				_play_from(0.0)
		KEY_COMMA, KEY_PERIOD:
			var ph := playhead()
			if ph >= 0.0:
				_play_from(fposmod(ph + (64.0 if code == KEY_PERIOD else -64.0), float(L)))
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

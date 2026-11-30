class_name Loom
extends Node3D
## A Loom is the prototype's grid stood up in the world: east is time (one
## block per 16th note), height is pitch (one block per semitone), and each
## north-south lane is a voice that exports as its own MIDI track.
##
## Local space: x = step * B, y = row * B, z = -lane * LANE. The Loom owns one
## SongStream (one 3D emitter per frame), draws every block with a single
## MultiMesh, and plays the Tide and the note-on light show.

signal note_hit(hit: Dictionary)

const B := 0.5
const LANE := 1.0
const BLOCK_DEPTH := 0.42
const LANE_COLORS := [Color("c8553d"), Color("3f7cac"), Color("e0a83b"), Color("5b8c5a"), Color("8e6bb8"), Color("d07aa0"), Color("4fb3b3"), Color("b07a3f")]
const ORE_TIER_NAMES := ["Copper", "Iron", "Silver", "Gold", "Starmetal"]

static var _block_shader: Shader = preload("res://game/shaders/block.gdshader")
static var _ring_shader: Shader = preload("res://game/shaders/ring.gdshader")
static var _tide_shader: Shader = preload("res://game/shaders/tide.gdshader")
static var _ghost_shader: Shader = preload("res://game/shaders/ghost.gdshader")
static var _grid_shader: Shader = preload("res://game/shaders/grid.gdshader")
static var _banner_shader: Shader = preload("res://game/shaders/banner.gdshader")

var graph: SongGraph
var pid := ""
var stream: AudioStream # SongStream from the GDExtension
var audio: AudioStreamPlayer3D
var events: Array = []

var _mm: MultiMesh
var _veins: MultiMesh
var _echoes: MultiMesh
var _echo_index := {}

var _item_count := 0
var _hearth_index := -1
var _pending: Array = [] # note-ons waiting for their moment
var _structure: Node3D
var _labels: Node3D
var _struct_key := ""
var _tide: MeshInstance3D
var _tide_mat: ShaderMaterial
var _tide_light: OmniLight3D
var _tide_dust: GPUParticles3D
var _rings: Array[MeshInstance3D] = []
var _ring_life := PackedFloat32Array()
var _ring_next := 0
var _ghost: MeshInstance3D
var _selection: MeshInstance3D
var _grid: MeshInstance3D
var _grid_mat: ShaderMaterial
var _banners: Array[ShaderMaterial] = []
var _banner_glow := PackedFloat32Array()
var _lanes_cache := 1
var _lanes_rev := -1
var _lanes_pid := ""
var _cells := {}
var _cells_rev := -1
var _cells_pid := ""
var _tide_level := 0.0
var _last_playhead := -1.0
var _vein_cache := {}
var _vein_rev := -1


static var _clock := 0.0
static var _clock_frame := -1
static var last_rebuild_usec := 0


## Shared game clock for shader-side fades (the "now" global uniform) and
## double-taps. Advances with frame delta, so Movie Maker recordings fade at
## the right speed even when frames take longer than real time to render.
static func now() -> float:
	return _clock


static func tick(delta: float) -> void:
	var f := Engine.get_process_frames()
	if f != _clock_frame:
		_clock_frame = f
		_clock += delta


func setup(g: SongGraph, pattern_id: String) -> void:
	graph = g
	pid = pattern_id
	_build_nodes()
	graph.changed.connect(_on_graph_changed)
	graph.settings_changed.connect(_on_settings_changed)
	rebuild()


func set_pattern(pattern_id: String) -> void:
	if pattern_id == pid:
		return
	var was := is_playing()
	stop()
	pid = pattern_id
	_struct_key = ""
	rebuild()
	if was:
		play()


func pattern() -> Pattern:
	return graph.pattern(pid)


# ---------------------------------------------------------------------------
# Geometry helpers

func length_steps() -> int:
	var p := pattern()
	return p.length if p else 16


func rows() -> int:
	var p := pattern()
	return p.rows() if p else 1


func lane_count() -> int:
	var p := pattern()
	if p == null:
		return 1
	if _lanes_rev != graph.revision or _lanes_pid != pid:
		var n := p.lanes
		for it in p.items:
			n = maxi(n, int(it["lane"]) + 1)
		_lanes_cache = n
		_lanes_rev = graph.revision
		_lanes_pid = pid
	return _lanes_cache


## O(1) lookup of the item covering a cell (y is a pitch, or a kit row).
func item_at(x: int, y: int, lane: int) -> Dictionary:
	if _cells_rev != graph.revision or _cells_pid != pid:
		_index_cells()
	var i: int = _cells.get(Vector3i(x, y, lane), -1)
	var p := pattern()
	return p.items[i] if i >= 0 and i < p.items.size() else {}


func _index_cells() -> void:
	_cells.clear()
	var p := pattern()
	_cells_rev = graph.revision
	_cells_pid = pid
	if p == null:
		return
	for i in p.items.size():
		var it: Dictionary = p.items[i]
		var l := graph.item_len(it)
		for k in l:
			_cells[Vector3i(int(it["x"]) + k, int(it["y"]), int(it["lane"]))] = i


func is_drum() -> bool:
	var p := pattern()
	return p != null and p.is_drum()


func row_of(y: int) -> int:
	return y if is_drum() else y - Pattern.LO


func y_of(row: int) -> int:
	return row if is_drum() else row + Pattern.LO


func home_row() -> int:
	return 0 if is_drum() else Pattern.HOME - Pattern.LO


func height() -> float:
	return rows() * B


func cell_center(x: float, row: int, lane: int, len := 1.0) -> Vector3:
	return Vector3((x + len * 0.5) * B, (row + 0.5) * B, -lane * LANE)


func lane_z(lane: int) -> float:
	return -lane * LANE


## Intersects a world-space ray with a lane's plane.
func ray_cell(from: Vector3, dir: Vector3, lane: int) -> Dictionary:
	var inv := global_transform.affine_inverse()
	var o := inv * from
	var d := inv.basis * dir
	if absf(d.z) < 1e-6:
		return {}
	var t := (lane_z(lane) - o.z) / d.z
	if t < 0.0:
		return {}
	var p := o + d * t
	var x := floori(p.x / B)
	var row := floori(p.y / B)
	return {"x": x, "row": row, "lane": lane, "t": t, "local": p,
		"inside": x >= 0 and x < length_steps() and row >= 0 and row < rows()}


## Nearest existing item along a ray, across all lanes.
func pick(from: Vector3, dir: Vector3, max_dist := 1e9) -> Dictionary:
	var best := {}
	for lane in lane_count():
		var c := ray_cell(from, dir, lane)
		if c.is_empty() or not c["inside"] or c["t"] > max_dist:
			continue
		var it := item_at(c["x"], y_of(c["row"]), lane)
		if it.is_empty():
			continue
		if best.is_empty() or c["t"] < best["t"]:
			best = c.duplicate()
			best["item"] = it
	return best


func item_world_center(it: Dictionary) -> Vector3:
	return to_global(cell_center(it["x"], row_of(it["y"]), it["lane"], graph.item_len(it)))


# ---------------------------------------------------------------------------
# Transport

func play(from_step := 0.0) -> void:
	_pending.clear()
	if stream:
		stream.play(clampf(from_step, 0.0, float(length_steps() - 1)))


func stop() -> void:
	if stream:
		stream.stop()
	_pending.clear()


func is_playing() -> bool:
	return stream != null and stream.is_playing()


## Where the Tide is, in steps within the loop, compensated for output latency
## so light lands with sound. -1 when stopped.
func playhead() -> float:
	if stream == null or not stream.is_playing():
		return -1.0
	var abs_step: float = stream.get_playhead(AudioServer.get_time_since_last_mix() - AudioServer.get_output_latency())
	if abs_step < 0.0:
		return -1.0
	return fposmod(abs_step, float(length_steps()))


func _abs_playhead() -> float:
	if stream == null or not stream.is_playing():
		return -1.0
	return stream.get_playhead(AudioServer.get_time_since_last_mix() - AudioServer.get_output_latency())


func preview(m: int, pitch: int, velocity := 0.7, seconds := 0.35, drum := false) -> void:
	if stream:
		stream.preview(m, pitch, velocity, seconds, drum)


func preview_item(it: Dictionary) -> void:
	if it.is_empty():
		return
	if it["t"] == "p":
		return
	if is_drum():
		var row: int = it["y"]
		if row >= 0 and row < Materials.KIT.size():
			preview(it["m"], Materials.KIT[row]["note"], it["v"] / 127.0, 0.3, true)
	else:
		preview(it["m"], it["y"], it["v"] / 127.0, maxf(0.25, it["l"] * 60.0 / (graph.bpm * 4.0)))


# ---------------------------------------------------------------------------
# Building the scene

func _build_nodes() -> void:
	if ClassDB.class_exists("SongStream"):
		stream = ClassDB.instantiate("SongStream")
	audio = AudioStreamPlayer3D.new()
	audio.name = "Voice"
	audio.stream = stream
	audio.bus = "Music" if AudioServer.get_bus_index("Music") >= 0 else "Master"
	audio.unit_size = 22.0
	audio.max_distance = 260.0
	audio.attenuation_filter_cutoff_hz = 7000.0
	audio.attenuation_filter_db = -14.0
	audio.panning_strength = 0.6
	add_child(audio)
	if stream:
		audio.play()

	var mat := ShaderMaterial.new()
	mat.shader = _block_shader
	mat.set_shader_parameter("blocks", PixelTextures.block_array())
	mat.set_shader_parameter("block_size", B)
	_mm = MultiMesh.new()
	_mm.transform_format = MultiMesh.TRANSFORM_3D
	_mm.use_colors = true
	_mm.use_custom_data = true
	var box := BoxMesh.new()
	box.material = mat
	_mm.mesh = box
	var mmi := MultiMeshInstance3D.new()
	mmi.name = "Blocks"
	mmi.multimesh = _mm
	add_child(mmi)

	_veins = MultiMesh.new()
	_veins.transform_format = MultiMesh.TRANSFORM_3D
	_veins.use_colors = true
	var vbox := BoxMesh.new()
	var vmat := StandardMaterial3D.new()
	vmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	vmat.vertex_color_use_as_albedo = true
	vbox.material = vmat
	_veins.mesh = vbox
	var vmi := MultiMeshInstance3D.new()
	vmi.name = "Veins"
	vmi.multimesh = _veins
	vmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(vmi)

	_echoes = MultiMesh.new()
	_echoes.transform_format = MultiMesh.TRANSFORM_3D
	_echoes.use_colors = true
	_echoes.use_custom_data = true
	var ebox := BoxMesh.new()
	var emat := ShaderMaterial.new()
	emat.shader = preload("res://game/shaders/echo.gdshader")
	ebox.material = emat
	_echoes.mesh = ebox
	var emi := MultiMeshInstance3D.new()
	emi.name = "Echoes"
	emi.multimesh = _echoes
	emi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(emi)

	_labels = Node3D.new()
	_labels.name = "Labels"
	add_child(_labels)

	# The Tide
	_tide_mat = ShaderMaterial.new()
	_tide_mat.shader = _tide_shader
	_tide = MeshInstance3D.new()
	_tide.name = "Tide"
	_tide.mesh = BoxMesh.new()
	_tide.material_override = _tide_mat
	_tide.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_tide.visible = false
	add_child(_tide)
	_tide_light = OmniLight3D.new()
	_tide_light.light_color = Color(1.0, 0.8, 0.55)
	_tide_light.omni_range = 9.0
	_tide_light.light_energy = 0.0
	_tide_light.light_volumetric_fog_energy = 2.0
	add_child(_tide_light)
	_tide_dust = _make_dust()
	add_child(_tide_dust)

	# Rings of displaced air
	var quad := QuadMesh.new()
	var rmat := ShaderMaterial.new()
	rmat.shader = _ring_shader
	quad.material = rmat
	for i in 48:
		var r := MeshInstance3D.new()
		r.mesh = quad
		r.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		r.visible = false
		add_child(r)
		_rings.append(r)
	_ring_life.resize(_rings.size())
	_ring_life.fill(1.0)

	# Build preview and selection boxes
	var gmat := ShaderMaterial.new()
	gmat.shader = _ghost_shader
	_ghost = MeshInstance3D.new()
	_ghost.mesh = BoxMesh.new()
	_ghost.material_override = gmat
	_ghost.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_ghost.visible = false
	add_child(_ghost)
	var smat := ShaderMaterial.new()
	smat.shader = _ghost_shader
	smat.set_shader_parameter("color", Color(0.6, 0.85, 1.0))
	smat.set_shader_parameter("strength", 0.25)
	_selection = MeshInstance3D.new()
	_selection.mesh = BoxMesh.new()
	_selection.material_override = smat
	_selection.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_selection.visible = false
	add_child(_selection)

	# Loom view backdrop
	_grid_mat = ShaderMaterial.new()
	_grid_mat.shader = _grid_shader
	_grid = MeshInstance3D.new()
	_grid.mesh = QuadMesh.new()
	_grid.material_override = _grid_mat
	_grid.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_grid.visible = false
	add_child(_grid)


func _make_dust() -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.amount = 120
	p.lifetime = 2.5
	p.emitting = false
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(0.3, 4, 2)
	pm.direction = Vector3(-0.3, 1, 0)
	pm.spread = 35.0
	pm.initial_velocity_min = 0.1
	pm.initial_velocity_max = 0.5
	pm.gravity = Vector3(0, 0.05, 0)
	pm.scale_min = 0.5
	pm.scale_max = 1.0
	p.process_material = pm
	var q := QuadMesh.new()
	q.size = Vector2(0.05, 0.05)
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.albedo_color = Color(1.0, 0.85, 0.55, 0.8)
	q.material = m
	p.draw_pass_1 = q
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return p


func _on_graph_changed(ids: Array) -> void:
	if pid in ids:
		rebuild()


func _on_settings_changed() -> void:
	if stream:
		stream.set_tempo(graph.bpm)
	_update_grid()


## Recompiles the song and redraws every block.
func rebuild() -> void:
	var p := pattern()
	if p == null:
		return
	var t0 := Time.get_ticks_usec()
	events = SongCompiler.flatten(graph, pid)
	if stream:
		stream.set_tempo(graph.bpm)
		stream.set_events(SongCompiler.pack(events, p.length), p.length)
	_rebuild_blocks(p)
	_rebuild_veins(p)
	_rebuild_echoes(p)
	_rebuild_labels(p)
	var span := _music_span(p)
	var key := "%d|%d|%d|%s|%d" % [p.length, rows(), lane_count(), p.kind, span.y]
	if key != _struct_key:
		_struct_key = key
		_rebuild_structure(p)
	_update_grid()
	last_rebuild_usec = Time.get_ticks_usec() - t0


## Rows the music occupies, so the frame hugs it (x = lowest, y = highest).
func _music_span(p: Pattern) -> Vector2i:
	var lo := home_row()
	var hi := home_row() + 2
	for it in p.items:
		var r := row_of(it["y"])
		lo = mini(lo, r)
		hi = maxi(hi, r)
	return Vector2i(clampi(lo - 2, 0, rows() - 1), clampi(hi + 3, 0, rows()))


func _rebuild_blocks(p: Pattern) -> void:
	_item_count = p.items.size()
	_hearth_index = _item_count
	_mm.instance_count = 0
	_mm.instance_count = _item_count + 1
	for i in _item_count:
		var it: Dictionary = p.items[i]
		var l := graph.item_len(it)
		var row := row_of(it["y"])
		var center := cell_center(it["x"], row, it["lane"], l)
		var size := Vector3(l * B - 0.03, B - 0.03, BLOCK_DEPTH)
		_mm.set_instance_transform(i, Transform3D(Basis.from_scale(size), center))
		if it["t"] == "p":
			var c := graph.pattern(it["ref"])
			var tier := clampi(graph.depth_of(it["ref"]), 0, 4)
			_mm.set_instance_color(i, c.color if c else Color.WHITE)
			_mm.set_instance_custom_data(i, Color(PixelTextures.ORE_LAYER, 0.0, tier / 4.0, 1.0))
		else:
			var role := 1
			if not p.is_drum():
				role = Scale.degree_role(it["y"], graph.root, graph.mode)
			_mm.set_instance_color(i, Color.WHITE)
			_mm.set_instance_custom_data(i, Color(it["m"], 0.0, role / 4.0, it["v"] / 127.0))
	# The hearthstone marks the frame's root note, west of step 0.
	var hz := -(lane_count() - 1) * LANE * 0.5
	var hs := Vector3(B * 1.6, B * 1.6, B * 1.6)
	_mm.set_instance_transform(_hearth_index, Transform3D(Basis.from_scale(hs), Vector3(-1.4 * B - 0.5, (home_row() + 0.5) * B, hz)))
	_mm.set_instance_color(_hearth_index, Color.WHITE)
	_mm.set_instance_custom_data(_hearth_index, Color(PixelTextures.HEARTH_LAYER, 0.0, 0.0, 1.0))


func _child_events(ref: String) -> Array:
	if _vein_rev != graph.revision:
		_vein_cache.clear()
		_vein_rev = graph.revision
	if not _vein_cache.has(ref):
		_vein_cache[ref] = SongCompiler.flatten(graph, ref)
	return _vein_cache[ref]


## Ore shows the shape of the music inside it as glowing veins on its face.
func _rebuild_veins(p: Pattern) -> void:
	var list: Array = []
	for it in p.items:
		if it["t"] != "p":
			continue
		var c := graph.pattern(it["ref"])
		if c == null:
			continue
		var ev := _child_events(it["ref"])
		if ev.is_empty():
			continue
		var lo := 127
		var hi := 0
		for e in ev:
			lo = mini(lo, e["p"])
			hi = maxi(hi, e["p"])
		var span := maxf(1.0, hi - lo)
		var l := graph.item_len(it)
		var w := l * B - 0.08
		var x0: float = it["x"] * B + 0.04
		var y0: float = row_of(it["y"]) * B + 0.07
		var hgt := B - 0.14
		var col: Color = c.color.lightened(0.35)
		for e in ev:
			if e["s"] >= c.length:
				continue
			var s: float = e["s"] / c.length
			var el: float = minf(e["l"], c.length - e["s"]) / c.length
			if it.get("retro", false):
				s = 1.0 - s - el
			var py: float = (e["p"] - lo) / span
			if it.get("inv", false):
				py = 1.0 - py
			var cx := x0 + (s + el * 0.5) * w
			var cy := y0 + py * hgt
			var vw := maxf(el * w - 0.015, 0.02)
			for face in [1.0, -1.0]:
				var z: float = -it["lane"] * LANE + face * (BLOCK_DEPTH * 0.5 + 0.004)
				list.append([Transform3D(Basis.from_scale(Vector3(vw, 0.025, 0.004)), Vector3(cx, cy, z)), col])
	_veins.instance_count = 0
	_veins.instance_count = list.size()
	for i in list.size():
		_veins.set_instance_transform(i, list[i][0])
		_veins.set_instance_color(i, list[i][1])


## Every note inside the ore, drawn where it actually sounds after
## transposition and transforms. They light up exactly when they play.
func _rebuild_echoes(p: Pattern) -> void:
	var list: Array = []
	_echo_index.clear()
	for e in events:
		var tag: int = e["tag"]
		if tag < 0 or tag >= p.items.size():
			continue
		var it: Dictionary = p.items[tag]
		if it["t"] != "p":
			continue
		var row := 0
		if p.is_drum():
			row = row_of(it["y"]) + 1 + Materials.KIT.map(func(k): return k["note"]).find(int(e["p"]))
		elif e["drum"]:
			continue # a kit hit isn't a pitch; the ore's veins show the rhythm
		else:
			row = row_of(e["p"])
		if row < 0 or row >= rows():
			continue
		if row == row_of(it["y"]) and not e["drum"]:
			pass # sits inside the ore block itself; still draw a sliver
		var c := graph.pattern(it["ref"])
		var col: Color = Materials.INFO[clampi(e["m"], 0, Materials.COUNT - 1)]["glow"]
		if c:
			col = col.lerp(c.color, 0.55)
		var center := cell_center(e["s"], row, it["lane"], e["l"])
		var size := Vector3(maxf(e["l"] * B - 0.06, 0.08), B * 0.42, 0.16)
		_echo_index["%d|%d|%d" % [tag, int(round(e["s"] * 8.0)), int(e["p"])]] = list.size()
		list.append([Transform3D(Basis.from_scale(size), center), col])
	_echoes.instance_count = 0
	_echoes.instance_count = list.size()
	for i in list.size():
		_echoes.set_instance_transform(i, list[i][0])
		_echoes.set_instance_color(i, list[i][1])
		_echoes.set_instance_custom_data(i, Color(0, 0, 0, 0))


func _rebuild_labels(p: Pattern) -> void:
	for c in _labels.get_children():
		c.queue_free()
	for it in p.items:
		if it["t"] != "p":
			continue
		var c := graph.pattern(it["ref"])
		if c == null:
			continue
		var tier := clampi(graph.depth_of(it["ref"]), 0, 4)
		var marks := ""
		if it.get("retro", false):
			marks += " ◂"
		if it.get("inv", false):
			marks += " ⇅"
		var lbl := _label("%s%s" % [c.name, marks], 40)
		lbl.modulate = c.color.lightened(0.5)
		lbl.position = Vector3(it["x"] * B + 0.05, (row_of(it["y"]) + 1) * B + 0.12 + it["lane"] * 0.16, -it["lane"] * LANE)
		lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		lbl.visibility_range_end = 45.0
		lbl.set_meta("tier", ORE_TIER_NAMES[tier])
		_labels.add_child(lbl)
	if p.is_drum():
		for r in Materials.KIT.size():
			var k := _label(Materials.KIT[r]["name"], 32)
			k.position = Vector3(-0.15, (r + 0.5) * B, 0.3)
			k.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
			k.modulate = Color(1, 1, 1, 0.8)
			_labels.add_child(k)


func _label(text: String, size: int) -> Label3D:
	var l := Label3D.new()
	l.text = text
	l.font_size = size
	l.pixel_size = 0.004
	l.outline_size = 10
	l.outline_modulate = Color(0, 0, 0, 0.7)
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	l.double_sided = true
	return l


## Posts and beams at the bar lines, a rail with beat studs, lane banners.
func _rebuild_structure(p: Pattern) -> void:
	if _structure:
		_structure.queue_free()
	_structure = Node3D.new()
	_structure.name = "Structure"
	add_child(_structure)
	_banners.clear()
	var lanes := lane_count()
	var L := p.length * B
	var H := height()
	var back := -(lanes - 1) * LANE - 0.65
	var front := 0.65

	var bark := StandardMaterial3D.new()
	bark.albedo_texture = PixelTextures.bark()
	bark.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST_WITH_MIPMAPS
	bark.uv1_scale = Vector3(1, 6, 1)
	bark.roughness = 0.95
	var plank := StandardMaterial3D.new()
	plank.albedo_texture = PixelTextures.planks()
	plank.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST_WITH_MIPMAPS
	plank.uv1_triplanar = true
	plank.uv1_scale = Vector3(1.5, 1.5, 1.5)
	plank.roughness = 0.9

	var top := _music_span(p).y * B + 0.5
	var post := CylinderMesh.new()
	post.top_radius = 0.2
	post.bottom_radius = 0.26
	post.radial_segments = 6
	post.rings = 1
	post.height = top + 0.4
	post.material = bark
	var bars := int(ceil(p.length / 16.0))
	for b in bars + 1:
		var x := minf(b * 16 * B, L)
		var mi := MeshInstance3D.new()
		mi.mesh = post
		mi.position = Vector3(x, top * 0.5 - 0.2, back)
		mi.rotation.y = b * 0.7
		_structure.add_child(mi)
	var beam := BoxMesh.new()
	beam.size = Vector3(L + 0.6, 0.22, 0.26)
	beam.material = plank
	for y in [top, -0.2]:
		var mi := MeshInstance3D.new()
		mi.mesh = beam
		mi.position = Vector3(L * 0.5, y, back)
		_structure.add_child(mi)
	# Front rail with beat studs and bar numbers
	var rail := BoxMesh.new()
	rail.size = Vector3(L + 0.6, 0.14, 0.2)
	rail.material = plank
	var rmi := MeshInstance3D.new()
	rmi.mesh = rail
	rmi.position = Vector3(L * 0.5, -0.12, front)
	_structure.add_child(rmi)
	var stud := BoxMesh.new()
	stud.size = Vector3(0.08, 0.06, 0.08)
	var studm := StandardMaterial3D.new()
	studm.albedo_color = Color("d8c9a3")
	studm.emission_enabled = true
	studm.emission = Color("ffd38a")
	studm.emission_energy_multiplier = 0.4
	stud.material = studm
	for s in range(0, p.length + 1, 4):
		var mi := MeshInstance3D.new()
		mi.mesh = stud
		mi.position = Vector3(s * B, -0.02, front)
		mi.scale = Vector3.ONE * (2.0 if s % 16 == 0 else 1.0)
		_structure.add_child(mi)
		if s % 16 == 0 and s < p.length:
			var lbl := _label(str(s / 16 + 1), 44)
			lbl.position = Vector3(s * B + 0.12, 0.2, front)
			lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
			lbl.modulate = Color(1, 0.95, 0.85, 0.85)
			_structure.add_child(lbl)

	# Lane banners at the west end
	var pole := CylinderMesh.new()
	pole.top_radius = 0.04
	pole.bottom_radius = 0.05
	pole.height = 2.6
	pole.radial_segments = 5
	pole.material = bark
	var hy := (home_row() + 0.5) * B
	_banner_glow.resize(lanes)
	_banner_glow.fill(0.0)
	for lane in lanes:
		var z := lane_z(lane)
		var pm := MeshInstance3D.new()
		pm.mesh = pole
		pm.position = Vector3(-2.6, hy + 0.3, z)
		_structure.add_child(pm)
		var cloth := QuadMesh.new()
		cloth.size = Vector2(0.9, 0.55)
		cloth.subdivide_width = 8
		cloth.subdivide_depth = 2
		var bm := ShaderMaterial.new()
		bm.shader = _banner_shader
		bm.set_shader_parameter("color", LANE_COLORS[lane % LANE_COLORS.size()])
		var cm := MeshInstance3D.new()
		cm.mesh = cloth
		cm.material_override = bm
		cm.position = Vector3(-2.6 + 0.47, hy + 1.2, z)
		cm.rotation.y = PI * 0.5
		cm.rotation.y = 0.0
		_structure.add_child(cm)
		_banners.append(bm)

	# Tide sizing
	var depth := lanes * LANE + 0.6
	var tb: BoxMesh = _tide.mesh
	tb.size = Vector3(2.2, H + 1.0, depth)
	_tide_mat.set_shader_parameter("size", tb.size)
	var dm: ParticleProcessMaterial = _tide_dust.process_material
	dm.emission_box_extents = Vector3(0.4, H * 0.5, depth * 0.5)
	_tide_dust.visibility_aabb = AABB(Vector3(-4, -H, -depth), Vector3(8, H * 3, depth * 2))


func _update_grid() -> void:
	var p := pattern()
	if p == null:
		return
	var L := p.length
	var R := rows()
	var q: QuadMesh = _grid.mesh
	q.size = Vector2(L * B, R * B)
	_grid_mat.set_shader_parameter("cells", Vector2(L, R))
	_grid_mat.set_shader_parameter("home_row", float(home_row()))
	_grid_mat.set_shader_parameter("drum", 1.0 if p.is_drum() else 0.0)
	var img := Image.create(maxi(R, 1), 1, false, Image.FORMAT_R8)
	for r in R:
		var ok := p.is_drum() or Scale.in_scale(y_of(r), graph.root, graph.mode)
		img.set_pixel(r, 0, Color(1, 0, 0) if ok else Color(0, 0, 0))
	_grid_mat.set_shader_parameter("row_mask", ImageTexture.create_from_image(img))


func show_grid(lane: int, on: bool) -> void:
	_grid.visible = on
	if on:
		_grid.position = Vector3(length_steps() * B * 0.5, height() * 0.5, lane_z(lane) - 0.3)


# ---------------------------------------------------------------------------
# Previews

func show_ghost(x: int, row: int, lane: int, len := 1, color := Color(1, 0.95, 0.8)) -> void:
	_ghost.visible = true
	_ghost.position = cell_center(x, row, lane, len)
	_ghost.scale = Vector3(len * B + 0.04, B + 0.04, BLOCK_DEPTH + 0.06)
	(_ghost.material_override as ShaderMaterial).set_shader_parameter("color", color)


func hide_ghost() -> void:
	_ghost.visible = false


func show_selection(sel: Dictionary) -> void:
	if sel.is_empty():
		_selection.visible = false
		return
	var x0: int = sel["x0"]
	var x1: int = sel["x1"]
	var r0: int = sel["r0"]
	var r1: int = sel["r1"]
	_selection.visible = true
	var w := (x1 - x0 + 1) * B
	var h := (r1 - r0 + 1) * B
	_selection.position = Vector3(x0 * B + w * 0.5, r0 * B + h * 0.5, lane_z(sel["lane"]))
	_selection.scale = Vector3(w + 0.06, h + 0.06, BLOCK_DEPTH + 0.1)


# ---------------------------------------------------------------------------
# Frame update: the Tide, note-on light, rings

func _process(delta: float) -> void:
	Loom.tick(delta)
	var p := pattern()
	if p == null:
		return
	RenderingServer.global_shader_parameter_set("now", now())
	if stream:
		var ons: PackedFloat64Array = stream.poll_note_ons()
		for i in range(0, ons.size(), 8):
			_pending.append({"step": ons[i + 1], "pitch": int(ons[i + 2]), "vel": ons[i + 3], "m": int(ons[i + 4]), "lane": int(ons[i + 5]), "tag": int(ons[i + 6]), "drum": ons[i + 7] > 0.5})
	var abs_ph := _abs_playhead()
	if abs_ph >= 0.0 and not _pending.is_empty():
		var keep: Array = []
		# More than a quarter second late means the hit belongs to a Tide
		# that was stopped or jumped; drop it rather than flash out of time.
		var stale := 0.25 * graph.bpm * 4.0 / 60.0
		for h in _pending:
			if h["step"] <= abs_ph + 0.02:
				if abs_ph - h["step"] < stale:
					_fire(h, p)
			elif h["step"] - abs_ph > 64.0:
				pass # stale (transport restarted); drop
			else:
				keep.append(h)
		_pending = keep

	# Tide
	var playing := abs_ph >= 0.0
	_tide_level = move_toward(_tide_level, 1.0 if playing else 0.0, delta * 2.0)
	_tide.visible = _tide_level > 0.01
	_tide_dust.emitting = playing
	if playing:
		var ph := fposmod(abs_ph, float(p.length))
		var lanes := lane_count()
		var tb: BoxMesh = _tide.mesh
		var x := ph * B
		_tide.position = Vector3(x - tb.size.x * 0.5, height() * 0.5, -(lanes - 1) * LANE * 0.5)
		_tide_light.position = Vector3(x, height() * 0.55, -(lanes - 1) * LANE * 0.5 + 1.2)
		_tide_dust.position = Vector3(x, height() * 0.5, -(lanes - 1) * LANE * 0.5)
		_last_playhead = ph
	_tide_mat.set_shader_parameter("intensity", _tide_level)
	_tide_light.light_energy = _tide_level * 1.6

	# Rings
	for i in _rings.size():
		if _ring_life[i] >= 1.0:
			continue
		_ring_life[i] = minf(1.0, _ring_life[i] + delta / 0.75)
		var r := _rings[i]
		var l := _ring_life[i]
		r.scale = Vector3.ONE * lerpf(0.5, 2.4, 1.0 - pow(1.0 - l, 2.0))
		r.set_instance_shader_parameter("life", l)
		if l >= 1.0:
			r.visible = false

	# Banners
	for i in _banners.size():
		if _banner_glow[i] > 0.0:
			_banner_glow[i] = maxf(0.0, _banner_glow[i] - delta * 3.0)
			_banners[i].set_shader_parameter("glow", _banner_glow[i])


func _fire(h: Dictionary, p: Pattern) -> void:
	var tag: int = h["tag"]
	var it: Dictionary = p.items[tag] if tag >= 0 and tag < p.items.size() else {}
	var vel: float = h["vel"]
	var t := now()
	if tag >= 0 and tag < _item_count:
		var c := _mm.get_instance_custom_data(tag)
		c.g = t
		_mm.set_instance_custom_data(tag, c)
	var ekey := "%d|%d|%d" % [tag, int(round(fposmod(float(h["step"]), float(p.length)) * 8.0)), int(h["pitch"])]
	if _echo_index.has(ekey):
		_echoes.set_instance_custom_data(_echo_index[ekey], Color(t, 0.5 + vel * 0.7, 0, 0))
	# The hearth pulses with the root.
	if not h["drum"] and posmod(int(h["pitch"]) - graph.root, 12) == 0:
		var hc := _mm.get_instance_custom_data(_hearth_index)
		hc.g = t
		_mm.set_instance_custom_data(_hearth_index, hc)
	var lane: int = it.get("lane", h["lane"])
	if lane < _banner_glow.size():
		_banner_glow[lane] = 1.0
	# Ring at the note's own place: inside ore, rings rise from the ore at the
	# pitch they actually sound.
	var x := fposmod(float(h["step"]), float(p.length))
	var row := 0
	if it.is_empty():
		row = home_row()
	elif h["drum"] and not p.is_drum():
		row = row_of(it["y"])
	elif p.is_drum():
		row = row_of(it["y"]) if it["t"] == "p" else int(it["y"])
	else:
		row = clampi(row_of(h["pitch"]), 0, rows() - 1)
	var col: Color = Materials.INFO[clampi(h["m"], 0, Materials.COUNT - 1)]["glow"]
	if not h["drum"] and not p.is_drum():
		match Scale.degree_role(h["pitch"], graph.root, graph.mode):
			0: col = col.lerp(Color(1.0, 0.8, 0.35), 0.5)
			2: col = col.lerp(Color(0.5, 0.75, 1.0), 0.4)
	var r := _rings[_ring_next]
	_ring_next = (_ring_next + 1) % _rings.size()
	_ring_life[_rings.find(r)] = 0.0
	r.visible = true
	r.position = cell_center(x, row, lane) + Vector3(0, 0, 0.3)
	r.set_instance_shader_parameter("ring_color", col * (0.5 + vel))
	r.set_instance_shader_parameter("life", 0.0)
	note_hit.emit(h)

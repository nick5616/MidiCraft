class_name Ring
extends Node3D
## A Ring is a loop stood up around you. Time runs sunwise around a circle
## (the loop starts at the north gate), height is pitch (one block per
## semitone), and each lane is another ring further out that exports as its
## own MIDI track. You stand on the dais at the center, by the hearth, so
## everything you've made is one turn of the head away, every note is the
## same distance from you, and the Tide comes back to you every loop.
##
## Local space: angle = step / length * TAU, sunwise from -Z (north);
## radius = radius0() + lane * LANE; y = row * B. The Ring owns one SongStream
## (its emitter rides the Tide around you), draws every block with one
## MultiMesh (one curved segment per step), and plays the Tide and the light
## show.

signal note_hit(hit: Dictionary)

const B := 0.5
const LANE := 1.0
const BLOCK_DEPTH := 0.42
const ARC := 0.6 # meters of ring per step on the innermost lane
const R_MIN := 3.6
const R_MAX := 14.0
const DAIS := 2.3 # radius of the stone you stand on
const TIDE_W := 2.0
## A ring is never shorter than this many steps around: shorter loops repeat
## round it, one copy after another, and the Tide passes through each in turn.
const MIN_RING_STEPS := 64
const SEG := 0.6 # longest curved block segment, in meters
const LANE_COLORS := [Color("c8553d"), Color("3f7cac"), Color("e0a83b"), Color("5b8c5a"), Color("8e6bb8"), Color("d07aa0"), Color("4fb3b3"), Color("b07a3f")]
const ORE_TIER_NAMES := ["Copper", "Iron", "Silver", "Gold", "Starmetal"]

static var _block_shader: Shader = preload("res://game/shaders/block.gdshader")
static var _ripple_shader: Shader = preload("res://game/shaders/ripple.gdshader")
static var _tide_shader: Shader = preload("res://game/shaders/tide.gdshader")
static var _ghost_shader: Shader = preload("res://game/shaders/ghost.gdshader")
static var _grid_shader: Shader = preload("res://game/shaders/grid.gdshader")
static var _banner_shader: Shader = preload("res://game/shaders/banner.gdshader")

var graph: SongGraph
var pid := ""
var stream: AudioStream # SongStream from the GDExtension
var audio: AudioStreamPlayer3D
var events: Array = []
## Ring view draws only this lane (-1: all of them).
var solo_lane := -1

var _mm: MultiMesh
var _tag_inst: Array = [] # item index -> PackedInt32Array of its block segments
var _veins: MultiMesh
var _echoes: MultiMesh
var _echo_index := {} # "tag|step*8|pitch" -> PackedInt32Array of echo segments

var _item_count := 0
var _hearth_index := -1
var _pending: Array = [] # note-ons waiting for their moment
var _structure: Node3D
var _dais: Node3D
var _dais_key := ""
var _labels: Node3D
var _struct_key := ""
var _tide: MeshInstance3D
var _tide_mat: ShaderMaterial
var _tide_light: OmniLight3D
var _tide_dust: GPUParticles3D
var _hand: MeshInstance3D
var _hand_mat: StandardMaterial3D
var _ripples: Array[MeshInstance3D] = []
var _ripple_life := PackedFloat32Array()
var _ripple_next := 0
var _ghost_mm: MultiMesh
var _ghost: MultiMeshInstance3D
var _ghost_mat: ShaderMaterial
var _ghost_key := ""
var _sel_mm: MultiMesh
var _selection: MultiMeshInstance3D
var _grid: MeshInstance3D
var _grid_mat: ShaderMaterial
var _grid_key := ""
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
	_grid_key = ""
	_ghost_key = ""
	rebuild()
	if was:
		play()


func pattern() -> Pattern:
	return graph.pattern(pid)


# ---------------------------------------------------------------------------
# Geometry: steps around, rows up, lanes out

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


## Radius of the innermost lane for a ring of this many steps. Longer loops
## make wider rings so a step stays about the same size.
static func radius_for(steps: int) -> float:
	return clampf(steps * ARC / TAU, R_MIN, R_MAX)


## How many times a loop of this length goes round its ring (short loops tile
## it, so a one-bar loop is four bars of ring playing the same bar).
static func reps_for(loop_steps: int) -> int:
	return maxi(1, ceili(float(MIN_RING_STEPS) / maxi(loop_steps, 1)))


static func ring_steps_for(loop_steps: int) -> int:
	return loop_steps * reps_for(loop_steps)


func reps() -> int:
	return reps_for(length_steps())


## Steps all the way round: the loop times its repeats.
func ring_steps() -> int:
	return ring_steps_for(length_steps())


func radius0() -> float:
	return radius_for(ring_steps())


func lane_r(lane: int) -> float:
	return radius0() + lane * LANE


func outer_r() -> float:
	return lane_r(lane_count() - 1)


## Meters of ring one step takes at a radius.
func step_arc(r: float) -> float:
	return r * TAU / float(ring_steps())


## Angle of a step round the ring (steps past the loop's end land on its
## repeats).
func angle(step: float) -> float:
	return step / float(ring_steps()) * TAU


## Facing out from the center at an angle: x runs sunwise, z points back in.
static func basis_at(theta: float) -> Basis:
	return Basis(Vector3.UP, -theta)


static func radial(theta: float) -> Vector3:
	return Vector3(sin(theta), 0.0, -cos(theta))


func point(step: float, y: float, r: float) -> Vector3:
	return radial(angle(step)) * r + Vector3(0, y, 0)


## A box that spans [x0, x0 + len) steps of ring at radius r, as the chord
## between its ends.
func arc_box(x0: float, len: float, y: float, r: float, size_y: float, depth: float) -> Transform3D:
	var half := angle(len) * 0.5
	var mid := angle(x0) + half
	var chord := 2.0 * r * sin(absf(half))
	return Transform3D(basis_at(mid) * Basis.from_scale(Vector3(maxf(chord, 0.001), size_y, depth)), radial(mid) * (r * cos(half)) + Vector3(0, y, 0))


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


## Where you stand: the top of the dais, level with the home row.
func floor_y() -> float:
	return home_row() * B


func cell_center(x: float, row: int, lane: int, len := 1.0) -> Vector3:
	return point(x + len * 0.5, (row + 0.5) * B, lane_r(lane))


## Intersects a world-space ray with a lane's cylinder. From inside the Ring
## (where you stand) that's the wall in front of you; from outside, the near
## wall.
func ray_cell(from: Vector3, dir: Vector3, lane: int) -> Dictionary:
	var inv := global_transform.affine_inverse()
	var o := inv * from
	var d := inv.basis * dir
	var r := lane_r(lane)
	var a := d.x * d.x + d.z * d.z
	if a < 1e-8:
		return {}
	var b := 2.0 * (o.x * d.x + o.z * d.z)
	var c := o.x * o.x + o.z * o.z - r * r
	var disc := b * b - 4.0 * a * c
	if disc < 0.0:
		return {}
	var sq := sqrt(disc)
	var t := (-b - sq) / (2.0 * a)
	if t < 0.0:
		t = (-b + sq) / (2.0 * a)
	if t < 0.0:
		return {}
	var p := o + d * t
	var L := length_steps()
	var RS := ring_steps()
	var th := fposmod(atan2(p.x, -p.z), TAU)
	var xv := clampi(floori(th / TAU * RS), 0, RS - 1)
	var row := floori(p.y / B)
	return {"x": xv % L, "copy": xv / L, "row": row, "lane": lane, "t": t, "local": p, "inside": row >= 0 and row < rows()}


## Nearest existing item along a ray, across all lanes.
func pick(from: Vector3, dir: Vector3, max_dist := 1e9) -> Dictionary:
	var best := {}
	for lane in lane_count():
		if solo_lane >= 0 and lane != solo_lane:
			continue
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


## Signed shortest distance in steps from a to b around the ring.
func step_delta(a: float, b: float) -> float:
	var L := float(ring_steps())
	return fposmod(b - a + L * 0.5, L) - L * 0.5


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


## Where the Tide is round the ring, in ring steps (it passes through each
## repeat of a short loop in turn). -1 when stopped.
func tide_step() -> float:
	var a := _abs_playhead()
	return fposmod(a, float(ring_steps())) if a >= 0.0 else -1.0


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
	# The music rides the Tide around you, gently: you can hear where it is.
	audio.panning_strength = 0.35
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
	box.size = Vector3.ONE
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

	# The Tide: a band of light sweeping sunwise round the wall...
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
	# ...and a hand of light on the dais at your feet that points at it.
	_hand_mat = StandardMaterial3D.new()
	_hand_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_hand_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_hand_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	_hand_mat.albedo_color = Color(1.0, 0.8, 0.45)
	var hb := BoxMesh.new()
	hb.size = Vector3(0.07, 0.02, DAIS - 0.55)
	hb.material = _hand_mat
	_hand = MeshInstance3D.new()
	_hand.name = "Hand"
	_hand.mesh = hb
	_hand.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_hand.visible = false
	add_child(_hand)

	# Ripples of displaced air
	var quad := QuadMesh.new()
	var rmat := ShaderMaterial.new()
	rmat.shader = _ripple_shader
	quad.material = rmat
	for i in 48:
		var r := MeshInstance3D.new()
		r.mesh = quad
		r.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		r.visible = false
		add_child(r)
		_ripples.append(r)
	_ripple_life.resize(_ripples.size())
	_ripple_life.fill(1.0)

	# Build preview and selection: one curved segment per step.
	_ghost_mat = ShaderMaterial.new()
	_ghost_mat.shader = _ghost_shader
	var gbox := BoxMesh.new()
	gbox.material = _ghost_mat
	_ghost_mm = MultiMesh.new()
	_ghost_mm.transform_format = MultiMesh.TRANSFORM_3D
	_ghost_mm.mesh = gbox
	_ghost = MultiMeshInstance3D.new()
	_ghost.name = "Ghost"
	_ghost.multimesh = _ghost_mm
	_ghost.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_ghost.visible = false
	add_child(_ghost)
	var smat := ShaderMaterial.new()
	smat.shader = _ghost_shader
	smat.set_shader_parameter("color", Color(0.6, 0.85, 1.0))
	smat.set_shader_parameter("strength", 0.25)
	var sbox := BoxMesh.new()
	sbox.material = smat
	_sel_mm = MultiMesh.new()
	_sel_mm.transform_format = MultiMesh.TRANSFORM_3D
	_sel_mm.mesh = sbox
	_selection = MultiMeshInstance3D.new()
	_selection.name = "Selection"
	_selection.multimesh = _sel_mm
	_selection.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_selection.visible = false
	add_child(_selection)

	# Ring view backdrop: a cylinder of grid behind the active lane.
	_grid_mat = ShaderMaterial.new()
	_grid_mat.shader = _grid_shader
	_grid = MeshInstance3D.new()
	_grid.material_override = _grid_mat
	_grid.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_grid.visible = false
	add_child(_grid)


func _make_dust() -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.amount = 120
	p.lifetime = 2.5
	p.emitting = false
	p.local_coords = false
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


## Ring view shows one lane at a time; -1 shows them all again.
func set_solo(lane: int) -> void:
	if lane == solo_lane:
		return
	solo_lane = lane
	var p := pattern()
	if p == null:
		return
	_rebuild_blocks(p)
	_rebuild_veins(p)
	_rebuild_echoes(p)
	_rebuild_labels(p)
	if _dais:
		_dais.visible = lane < 0
	if _structure:
		_structure.visible = lane < 0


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
	var dk := "%d|%s" % [home_row(), p.kind]
	if dk != _dais_key:
		_dais_key = dk
		_rebuild_dais()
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


func _shown(it: Dictionary) -> bool:
	return solo_lane < 0 or int(it["lane"]) == solo_lane


func _rebuild_blocks(p: Pattern) -> void:
	_item_count = p.items.size()
	_tag_inst.resize(_item_count)
	var xf: Array[Transform3D] = []
	var cols := PackedColorArray()
	var data := PackedColorArray()
	for i in _item_count:
		var it: Dictionary = p.items[i]
		var per: Array = [] # one PackedInt32Array of segments per repeat
		if not _shown(it):
			_tag_inst[i] = per
			continue
		var l := graph.item_len(it)
		var row := row_of(it["y"])
		var col := Color.WHITE
		var cd: Color
		if it["t"] == "p":
			var c := graph.pattern(it["ref"])
			var tier := clampi(graph.depth_of(it["ref"]), 0, 4)
			col = c.color if c else Color.WHITE
			cd = Color(PixelTextures.ORE_LAYER, 0.0, tier / 4.0, 1.0)
		else:
			var role := 1
			if not p.is_drum():
				role = Scale.degree_role(it["y"], graph.root, graph.mode)
			cd = Color(it["m"], 0.0, role / 4.0, it["v"] / 127.0)
		var r := lane_r(it["lane"])
		var gap := 0.015 / step_arc(r)
		var y := (row + 0.5) * B
		for c in reps():
			var idx := PackedInt32Array()
			var x0 := int(it["x"]) + c * p.length
			# Curved segments about SEG meters long (a step each when steps are
			# big), so long notes and ore follow the circle.
			var n := clampi(ceili(l * step_arc(r) / SEG), 1, l)
			var seg := float(l) / n
			for k in n:
				var a := x0 + k * seg + (gap if k == 0 else -0.004)
				var b := x0 + (k + 1) * seg - (gap if k == n - 1 else -0.004)
				idx.append(xf.size())
				xf.append(arc_box(a, b - a, y, r, B - 0.03, BLOCK_DEPTH))
				cols.append(col)
				data.append(cd)
			per.append(idx)
		_tag_inst[i] = per
	# The hearthstone burns at the center of the Ring, on the dais.
	_hearth_index = xf.size()
	var hs := B * 1.6
	var show_hearth := solo_lane < 0
	xf.append(Transform3D(Basis.from_scale(Vector3.ONE * (hs if show_hearth else 0.0001)), Vector3(0, floor_y() + hs * 0.5, 0)))
	cols.append(Color.WHITE)
	data.append(Color(PixelTextures.HEARTH_LAYER, 0.0, 0.0, 1.0))
	_mm.instance_count = 0
	_mm.instance_count = xf.size()
	for i in xf.size():
		_mm.set_instance_transform(i, xf[i])
		_mm.set_instance_color(i, cols[i])
		_mm.set_instance_custom_data(i, data[i])


func _child_events(ref: String) -> Array:
	if _vein_rev != graph.revision:
		_vein_cache.clear()
		_vein_rev = graph.revision
	if not _vein_cache.has(ref):
		_vein_cache[ref] = SongCompiler.flatten(graph, ref)
	return _vein_cache[ref]


## Ore shows the shape of the music inside it as glowing veins on its faces.
func _rebuild_veins(p: Pattern) -> void:
	var list: Array = []
	for it in p.items:
		if it["t"] != "p" or not _shown(it):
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
		var r := lane_r(it["lane"])
		var arc := step_arc(r)
		var x0: float = it["x"] + 0.04 / arc
		var w := l - 0.08 / arc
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
			var vw := maxf(el * w - 0.015 / arc, 0.02 / arc)
			for rc in reps():
				var cx := x0 + rc * p.length + (s + el * 0.5) * w
				for face in [1.0, -1.0]:
					var rf: float = r - face * (BLOCK_DEPTH * 0.5 + 0.004)
					list.append([arc_box(cx - vw * 0.5, vw, y0 + py * hgt, rf, 0.025, 0.004), col])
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
	var kit_notes: Array = Materials.KIT.map(func(k): return k["note"])
	for e in events:
		var tag: int = e["tag"]
		if tag < 0 or tag >= p.items.size():
			continue
		var it: Dictionary = p.items[tag]
		if it["t"] != "p" or not _shown(it):
			continue
		var row := 0
		if p.is_drum():
			row = row_of(it["y"]) + 1 + kit_notes.find(int(e["p"]))
		elif e["drum"]:
			continue # a kit hit isn't a pitch; the ore's veins show the rhythm
		else:
			row = row_of(e["p"])
		if row < 0 or row >= rows():
			continue
		var c := graph.pattern(it["ref"])
		var col: Color = Materials.INFO[clampi(e["m"], 0, Materials.COUNT - 1)]["glow"]
		if c:
			col = col.lerp(c.color, 0.55)
		var r := lane_r(it["lane"])
		var inset := 0.03 / step_arc(r)
		var el: float = e["l"]
		var n := clampi(ceili(el * step_arc(r) / SEG), 1, maxi(1, ceili(el)))
		var seg := el / n
		var per: Array = []
		for rc in reps():
			var idx := PackedInt32Array()
			var s0: float = e["s"] + rc * p.length
			for k in n:
				var a: float = s0 + k * seg + (inset if k == 0 else 0.0)
				var b: float = s0 + (k + 1) * seg - (inset if k == n - 1 else 0.0)
				idx.append(list.size())
				list.append([arc_box(a, maxf(b - a, 0.05), (row + 0.5) * B, r, B * 0.42, 0.16), col])
			per.append(idx)
		_echo_index["%d|%d|%d" % [tag, int(round(e["s"] * 8.0)), int(e["p"])]] = per
	_echoes.instance_count = 0
	_echoes.instance_count = list.size()
	for i in list.size():
		_echoes.set_instance_transform(i, list[i][0])
		_echoes.set_instance_color(i, list[i][1])
		_echoes.set_instance_custom_data(i, Color(0, 0, 0, 0))


func _rebuild_labels(p: Pattern) -> void:
	for c in _labels.get_children():
		c.queue_free()
	# A whole imported song is hundreds of ore: names would be a fog of text.
	# The HUD still names whatever you aim at.
	var ore := 0
	for it in p.items:
		if it["t"] == "p":
			ore += 1
	for it in p.items:
		if ore > 48:
			break
		if it["t"] != "p" or not _shown(it):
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
		for rc in reps():
			var lbl := _label("%s%s" % [c.name, marks], 40)
			lbl.modulate = c.color.lightened(0.5)
			lbl.position = point(float(it["x"]) + rc * p.length + 0.15, (row_of(it["y"]) + 1) * B + 0.12 + it["lane"] * 0.16, lane_r(it["lane"]) - 0.3)
			lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
			lbl.visibility_range_end = 45.0
			lbl.set_meta("tier", ORE_TIER_NAMES[tier])
			_labels.add_child(lbl)
	if p.is_drum():
		for r in Materials.KIT.size():
			var k := _label(Materials.KIT[r]["name"], 32)
			k.position = point(-0.2, (r + 0.5) * B, lane_r(0) - 0.4)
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


func _stone_material() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_texture = ImageTexture.create_from_image(PixelTextures.layer(Materials.STONE))
	m.albedo_color = Color(0.95, 0.93, 0.9)
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST_WITH_MIPMAPS
	m.uv1_triplanar = true
	m.uv1_world_triplanar = true
	m.uv1_scale = Vector3(0.8, 0.8, 0.8)
	m.roughness = 1.0
	return m


## A henge: a standing stone at every bar line, lintels round the top, the
## north gate where the loop begins, and a clock face of beat studs and bar
## numbers round the rim of the dais.
func _rebuild_structure(p: Pattern) -> void:
	if _structure:
		_structure.queue_free()
	_structure = Node3D.new()
	_structure.name = "Henge"
	_structure.visible = solo_lane < 0
	add_child(_structure)
	_banners.clear()
	var lanes := lane_count()
	var L := p.length
	var RS := ring_steps()
	var H := height()
	var stone := _stone_material()
	var plank := StandardMaterial3D.new()
	plank.albedo_texture = PixelTextures.planks()
	plank.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST_WITH_MIPMAPS
	plank.uv1_triplanar = true
	plank.uv1_world_triplanar = true
	plank.uv1_scale = Vector3(1.0, 1.0, 1.0)
	plank.roughness = 0.9
	var bark := StandardMaterial3D.new()
	bark.albedo_texture = PixelTextures.bark()
	bark.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST_WITH_MIPMAPS
	bark.uv1_scale = Vector3(1, 6, 1)
	bark.roughness = 0.95

	# The stones stand from below the lowest music to a little over your head,
	# so from the dais they read as a henge, with the lintels just above you.
	var top := floor_y() + 4.2
	var bottom := minf(_music_span(p).x * B, floor_y()) - 0.8
	var ro := outer_r() + 0.9
	var unit := BoxMesh.new()
	unit.material = stone
	var rng := RandomNumberGenerator.new()
	rng.seed = 77
	# A stone every bar, or every few bars when bars are narrow (a long song
	# on one ring), so stones stay a few meters apart.
	var stride := 16 * maxi(1, ceili(5.0 / (16.0 * step_arc(ro))))
	var bars := int(ceil(RS / float(stride)))
	var gate_half := 1.0 / ro # radians either side of north for the gate
	for b in bars:
		var w := rng.randf_range(1.0, 1.35)
		var h := top - bottom + rng.randf_range(-0.15, 0.25)
		var ths := [angle(b * stride)]
		if b == 0:
			ths = [-gate_half, gate_half] # the gate: two stones you pass between
		for th in ths:
			var mi := MeshInstance3D.new()
			mi.mesh = unit
			mi.transform = Transform3D(basis_at(th) * Basis(Vector3.UP, rng.randf_range(-0.12, 0.12)) * Basis.from_scale(Vector3(w, h, 0.8)), radial(th) * ro + Vector3(0, bottom + h * 0.5, 0))
			_structure.add_child(mi)
	# Lintels: one plank per beat, so the crown reads as a circle.
	var lunit := BoxMesh.new()
	lunit.material = plank
	var lint := maxi(4, 4 * ceili(1.5 / (4.0 * step_arc(ro))))
	for i in int(ceil(RS / float(lint))):
		var mi := MeshInstance3D.new()
		mi.mesh = lunit
		mi.transform = arc_box(i * lint, float(lint), top + 0.12, ro, 0.3, 0.7)
		_structure.add_child(mi)

	# Clock face on the dais rim: a stud per beat, bar numbers.
	var stud := BoxMesh.new()
	stud.size = Vector3(0.07, 0.05, 0.07)
	var studm := StandardMaterial3D.new()
	studm.albedo_color = Color("d8c9a3")
	studm.emission_enabled = true
	studm.emission = Color("ffd38a")
	studm.emission_energy_multiplier = 0.5
	stud.material = studm
	var fy := floor_y()
	# At most 64 studs and 16 numbers round the dais, however long the loop.
	var every := 4 * maxi(1, ceili(RS / 4.0 / 64.0))
	var label_every := 16 * maxi(1, ceili(RS / 16.0 / 16.0))
	for s in range(0, RS, every):
		var mi := MeshInstance3D.new()
		mi.mesh = stud
		mi.position = point(s, fy + 0.03, DAIS - 0.18)
		mi.scale = Vector3.ONE * (3.0 if s % L == 0 else (2.2 if s % 16 == 0 else 1.0))
		_structure.add_child(mi)
		if s % label_every == 0:
			var lbl := _label(str((s % L) / 16 + 1), 30)
			lbl.position = point(s + 0.5, fy + 0.18, DAIS - 0.5)
			lbl.modulate = Color(1, 0.95, 0.85, 0.9)
			_structure.add_child(lbl)

	# Lane banners at the gate, one on each lane's ring, so you can see where
	# the loop begins and which ring is which.
	var pole := CylinderMesh.new()
	pole.top_radius = 0.035
	pole.bottom_radius = 0.05
	pole.height = fy + 3.0
	pole.radial_segments = 5
	pole.material = bark
	_banner_glow.resize(lanes)
	_banner_glow.fill(0.0)
	for lane in lanes:
		var r := lane_r(lane)
		var th := -0.85 / r # just west of north, beside the bridge
		var pm := MeshInstance3D.new()
		pm.mesh = pole
		pm.position = radial(th) * r + Vector3(0, (fy + 3.0) * 0.5 - 0.8, 0)
		_structure.add_child(pm)
		var cloth := QuadMesh.new()
		cloth.size = Vector2(0.55, 0.45)
		cloth.subdivide_width = 6
		cloth.subdivide_depth = 2
		var bm := ShaderMaterial.new()
		bm.shader = _banner_shader
		bm.set_shader_parameter("color", LANE_COLORS[lane % LANE_COLORS.size()])
		var cm := MeshInstance3D.new()
		cm.mesh = cloth
		cm.material_override = bm
		# Hangs westward off the pole, facing the center.
		cm.transform = Transform3D(basis_at(th), radial(th) * r + Vector3(0, fy + 1.9, 0) - basis_at(th).x * 0.3)
		_structure.add_child(cm)
		_banners.append(bm)

	# Tide sizing: spans every lane, inner sheet to outer sheet.
	var depth := (lanes - 1) * LANE + 1.2
	var tb: BoxMesh = _tide.mesh
	tb.size = Vector3(TIDE_W, H + 1.0, depth)
	_tide_mat.set_shader_parameter("size", tb.size)
	var dm: ParticleProcessMaterial = _tide_dust.process_material
	dm.emission_box_extents = Vector3(0.4, H * 0.5, depth * 0.5)
	_tide_dust.visibility_aabb = AABB(Vector3(-ro, -H, -ro), Vector3(ro * 2.0, H * 3.0, ro * 2.0))


## The dais you stand on: a stone drum from the floor of the Ring up to the
## home row, the hearth at its center.
func _rebuild_dais() -> void:
	if _dais:
		_dais.queue_free()
	_dais = Node3D.new()
	_dais.name = "Dais"
	add_child(_dais)
	var top := floor_y()
	var base := -0.8
	var col := CylinderMesh.new()
	col.top_radius = DAIS
	col.bottom_radius = DAIS * 0.62
	col.height = top - base
	col.radial_segments = 14
	col.rings = 2
	col.material = _stone_material()
	var mi := MeshInstance3D.new()
	mi.mesh = col
	mi.position.y = (top + base) * 0.5
	_dais.add_child(mi)
	var cap := CylinderMesh.new()
	cap.top_radius = DAIS + 0.08
	cap.bottom_radius = DAIS + 0.08
	cap.height = 0.14
	cap.radial_segments = 28
	var capm := StandardMaterial3D.new()
	capm.albedo_texture = ImageTexture.create_from_image(PixelTextures.layer(Materials.STONE))
	capm.albedo_color = Color(0.72, 0.68, 0.62)
	capm.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST_WITH_MIPMAPS
	capm.uv1_triplanar = true
	capm.uv1_scale = Vector3(1.4, 1.4, 1.4)
	capm.roughness = 1.0
	cap.material = capm
	var cmi := MeshInstance3D.new()
	cmi.mesh = cap
	cmi.position.y = top - 0.07
	_dais.add_child(cmi)
	var body := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var shape := CylinderShape3D.new()
	shape.radius = DAIS + 0.08
	shape.height = top - base
	cs.shape = shape
	cs.position.y = (top + base) * 0.5
	body.add_child(cs)
	_dais.add_child(body)
	_dais.visible = solo_lane < 0


func _update_grid() -> void:
	var p := pattern()
	if p == null:
		return
	var L := p.length
	var R := rows()
	_grid_mat.set_shader_parameter("cells", Vector2(L, R))
	_grid_mat.set_shader_parameter("home_row", float(home_row()))
	_grid_mat.set_shader_parameter("drum", 1.0 if p.is_drum() else 0.0)
	var img := Image.create(maxi(R, 1), 1, false, Image.FORMAT_R8)
	for r in R:
		var ok := p.is_drum() or Scale.in_scale(y_of(r), graph.root, graph.mode)
		img.set_pixel(r, 0, Color(1, 0, 0) if ok else Color(0, 0, 0))
	_grid_mat.set_shader_parameter("row_mask", ImageTexture.create_from_image(img))


## A cylinder of grid just behind a lane: u runs sunwise in steps, v up in rows.
func _grid_mesh(lane: int) -> ArrayMesh:
	var L := length_steps()
	var seg := clampi(L * 2, 48, 256)
	var r := lane_r(lane) + BLOCK_DEPTH * 0.5 + 0.08
	var h := height()
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in seg:
		var u0 := float(i) / seg
		var u1 := float(i + 1) / seg
		var p0 := radial(u0 * TAU) * r
		var p1 := radial(u1 * TAU) * r
		var q := [[p0, Vector2(u0, 0)], [p1, Vector2(u1, 0)], [p1 + Vector3(0, h, 0), Vector2(u1, 1)], [p0 + Vector3(0, h, 0), Vector2(u0, 1)]]
		for k in [0, 1, 2, 0, 2, 3]:
			st.set_uv(q[k][1] * Vector2(reps(), 1))
			st.add_vertex(q[k][0])
	return st.commit()


func show_grid(lane: int, on: bool) -> void:
	_grid.visible = on
	if on:
		var key := "%d|%d|%d|%d|%d" % [length_steps(), rows(), lane, lane_count(), reps()]
		if key != _grid_key:
			_grid_key = key
			_grid.mesh = _grid_mesh(lane)


# ---------------------------------------------------------------------------
# Previews

func show_ghost(x: int, row: int, lane: int, len := 1, color := Color(1, 0.95, 0.8)) -> void:
	_ghost.visible = true
	var key := "%d|%d|%d|%d|%d|%s" % [x, row, lane, len, length_steps(), color.to_html()]
	if key == _ghost_key:
		return
	_ghost_key = key
	_ghost_mat.set_shader_parameter("color", color)
	var r := lane_r(lane)
	var pad := 0.02 / step_arc(r)
	var n := reps()
	_ghost_mm.instance_count = len * n
	for c in n:
		for k in len:
			_ghost_mm.set_instance_transform(c * len + k, arc_box(x + c * length_steps() + k - pad, 1.0 + pad * 2.0, (row + 0.5) * B, r, B + 0.04, BLOCK_DEPTH + 0.06))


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
	var h := (r1 - r0 + 1) * B
	var r := lane_r(sel["lane"])
	var w := x1 - x0 + 1
	var n := reps()
	_sel_mm.instance_count = w * n
	for c in n:
		for k in w:
			_sel_mm.set_instance_transform(c * w + k, arc_box(x0 + c * length_steps() + k, 1.0, r0 * B + h * 0.5, r, h + 0.06, BLOCK_DEPTH + 0.1))


# ---------------------------------------------------------------------------
# Frame update: the Tide, note-on light, ripples

func _process(delta: float) -> void:
	Ring.tick(delta)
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

	# The Tide sweeps sunwise round the wall; the hand on the dais points at it.
	var playing := abs_ph >= 0.0
	_tide_level = move_toward(_tide_level, 1.0 if playing else 0.0, delta * 2.0)
	_tide.visible = _tide_level > 0.01
	_hand.visible = _tide_level > 0.01 and solo_lane < 0
	_tide_dust.emitting = playing
	if playing:
		var ph := fposmod(abs_ph, float(ring_steps()))
		var lanes := lane_count()
		var midr := (lane_r(0) + lane_r(lanes - 1)) * 0.5
		var tw := TIDE_W / step_arc(midr)
		var thc := angle(ph - tw * 0.5)
		var th := angle(ph)
		var h := height()
		_tide.transform = Transform3D(basis_at(thc), radial(thc) * midr + Vector3(0, h * 0.5, 0))
		_tide_light.position = radial(th) * (lane_r(0) - 1.2) + Vector3(0, h * 0.55, 0)
		_tide_dust.transform = Transform3D(basis_at(th), radial(th) * midr + Vector3(0, h * 0.5, 0))
		var hand_len := DAIS - 0.55
		_hand.transform = Transform3D(basis_at(th), radial(th) * (0.45 + hand_len * 0.5) + Vector3(0, floor_y() + 0.012, 0))
		audio.position = radial(th) * lane_r(0) + Vector3(0, floor_y() + 1.6, 0)
		_last_playhead = ph
	_tide_mat.set_shader_parameter("intensity", _tide_level)
	_tide_light.light_energy = _tide_level * 1.6
	_hand_mat.albedo_color.a = _tide_level

	# Ripples
	for i in _ripples.size():
		if _ripple_life[i] >= 1.0:
			continue
		_ripple_life[i] = minf(1.0, _ripple_life[i] + delta / 0.75)
		var r := _ripples[i]
		var l := _ripple_life[i]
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
	var copy := posmod(floori(float(h["step"]) / p.length), reps())
	if tag >= 0 and tag < _tag_inst.size() and copy < _tag_inst[tag].size():
		for k in _tag_inst[tag][copy]:
			var c := _mm.get_instance_custom_data(k)
			c.g = t
			_mm.set_instance_custom_data(k, c)
	var ekey := "%d|%d|%d" % [tag, int(round(fposmod(float(h["step"]), float(p.length)) * 8.0)), int(h["pitch"])]
	if _echo_index.has(ekey) and copy < _echo_index[ekey].size():
		for k in _echo_index[ekey][copy]:
			_echoes.set_instance_custom_data(k, Color(t, 0.5 + vel * 0.7, 0, 0))
	# The hearth pulses with the root.
	if not h["drum"] and posmod(int(h["pitch"]) - graph.root, 12) == 0:
		var hc := _mm.get_instance_custom_data(_hearth_index)
		hc.g = t
		_mm.set_instance_custom_data(_hearth_index, hc)
	var lane: int = it.get("lane", h["lane"])
	if lane < _banner_glow.size():
		_banner_glow[lane] = 1.0
	if solo_lane >= 0 and lane != solo_lane:
		note_hit.emit(h)
		return
	# A ripple at the note's own place: inside ore, ripples rise from the ore
	# at the pitch they actually sound.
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
	var r := _ripples[_ripple_next]
	_ripple_life[_ripple_next] = 0.0
	_ripple_next = (_ripple_next + 1) % _ripples.size()
	r.visible = true
	x += copy * p.length
	r.position = cell_center(x, row, lane) - radial(angle(x + 0.5)) * 0.3
	r.set_instance_shader_parameter("ripple_color", col * (0.5 + vel))
	r.set_instance_shader_parameter("life", 0.0)
	note_hit.emit(h)

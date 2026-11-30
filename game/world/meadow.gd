class_name Meadow
extends Node3D
## The Meadow biome (Ionian): open, warm, rolling grass in a bowl of hills,
## a pond, birches and pines, and the Loom ravine cut through the middle so
## bass lives in the earth and leads in the sky.

const CELL := 1.6
const GRID := 200 # cells per side
const SIZE := CELL * GRID
const SEED := 1179

## The ravine the home Loom stands in (world space, set before build()).
var ravine_x0 := -8.0
var ravine_x1 := 72.0
var ravine_z0 := -5.5
var ravine_z1 := 2.0
var ravine_floor := -12.6
var center := Vector2(32, -2)
var pond_center := Vector2(-30, 38)
var pond_radius := 14.0
var water_level := -0.7

var _noise := FastNoiseLite.new()
var _detail := FastNoiseLite.new()
var _color_noise := FastNoiseLite.new()
var _rng := RandomNumberGenerator.new()
var _terrain: MeshInstance3D
var _body: StaticBody3D
var _scatter: Node3D


func _init() -> void:
	_noise.seed = SEED
	_noise.frequency = 0.0075
	_noise.fractal_octaves = 3
	_detail.seed = SEED + 1
	_detail.frequency = 0.04
	_color_noise.seed = SEED + 2
	_color_noise.frequency = 0.03


func set_ravine(x0: float, x1: float, z0: float, z1: float, floor_y: float) -> void:
	ravine_x0 = x0
	ravine_x1 = x1
	ravine_z0 = z0
	ravine_z1 = z1
	ravine_floor = floor_y
	center = Vector2((x0 + x1) * 0.5, (z0 + z1) * 0.5)


func build() -> void:
	_rng.seed = SEED
	_build_terrain()
	_build_water()
	_build_scatter()


## Rebuild only the ground (when the Loom grows longer).
func rebuild_ground() -> void:
	_build_terrain()


# ---------------------------------------------------------------------------
# Height

func _base_height(x: float, z: float) -> float:
	var p := Vector2(x, z)
	var r := p.distance_to(center)
	var n := _noise.get_noise_2d(x, z) * 7.0 + _detail.get_noise_2d(x, z) * 0.6
	var flat := 1.0 - smoothstep(18.0, 70.0, r)
	var h := n * (1.0 - flat * 0.85)
	# A bowl of hills around the meadow.
	h += smoothstep(80.0, 170.0, r) * 26.0 + smoothstep(140.0, 160.0, r) * _noise.get_noise_2d(x * 2.0, z * 2.0) * 10.0
	# The pond.
	var pd := p.distance_to(pond_center)
	h -= (1.0 - smoothstep(pond_radius * 0.4, pond_radius * 1.25, pd)) * 2.6
	return h


func height_at(x: float, z: float) -> float:
	var h := _base_height(x, z)
	var f := ravine_factor(x, z)
	return lerpf(h, ravine_floor, f)


## 1 inside the ravine floor, falling to 0 at the top of its banks. The west
## end is a long ramp so you can walk down to the bass.
func ravine_factor(x: float, z: float) -> float:
	var dx := 0.0
	if x < ravine_x0:
		dx = (ravine_x0 - x) / 22.0
	elif x > ravine_x1:
		dx = (x - ravine_x1) / 7.0
	var dz := 0.0
	if z < ravine_z0:
		dz = (ravine_z0 - z) / 6.0
	elif z > ravine_z1:
		dz = (z - ravine_z1) / 6.0
	var d := sqrt(dx * dx + dz * dz)
	return 1.0 - smoothstep(0.0, 1.0, d)


func in_ravine(x: float, z: float) -> bool:
	return ravine_factor(x, z) > 0.02


# ---------------------------------------------------------------------------
# Terrain mesh and collision

func _build_terrain() -> void:
	if _terrain:
		_terrain.queue_free()
	if _body:
		_body.queue_free()
	var n := GRID + 1
	var origin := Vector2(center.x - SIZE * 0.5, center.y - SIZE * 0.5)
	var hs := PackedFloat32Array()
	hs.resize(n * n)
	for j in n:
		for i in n:
			hs[j * n + i] = height_at(origin.x + i * CELL, origin.y + j * CELL)

	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var cols := PackedColorArray()
	verts.resize(GRID * GRID * 6)
	norms.resize(GRID * GRID * 6)
	cols.resize(GRID * GRID * 6)
	var k := 0
	for j in GRID:
		for i in GRID:
			var x0 := origin.x + i * CELL
			var z0 := origin.y + j * CELL
			var a := Vector3(x0, hs[j * n + i], z0)
			var b := Vector3(x0 + CELL, hs[j * n + i + 1], z0)
			var c := Vector3(x0 + CELL, hs[(j + 1) * n + i + 1], z0 + CELL)
			var d := Vector3(x0, hs[(j + 1) * n + i], z0 + CELL)
			# Alternate the diagonal for a less regular, more hand-made look.
			var tris := [[a, b, c], [a, c, d]] if (i + j) % 2 == 0 else [[a, b, d], [b, c, d]]
			for t in tris:
				var p0: Vector3 = t[0]
				var p1: Vector3 = t[1]
				var p2: Vector3 = t[2]
				var nn := (p1 - p0).cross(p2 - p0).normalized()
				if nn.y < 0.0:
					nn = -nn
					var tmp := p1
					p1 = p2
					p2 = tmp
				# Godot front faces are clockwise seen from the normal side.
				var col := _face_color((p0 + p1 + p2) / 3.0, nn)
				verts[k] = p0
				verts[k + 1] = p2
				verts[k + 2] = p1
				for q in 3:
					norms[k + q] = nn
					cols[k + q] = col
				k += 3
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_COLOR] = cols
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://game/shaders/terrain.gdshader")
	mesh.surface_set_material(0, mat)
	_terrain = MeshInstance3D.new()
	_terrain.name = "Terrain"
	_terrain.mesh = mesh
	_terrain.gi_mode = GeometryInstance3D.GI_MODE_STATIC
	add_child(_terrain)

	_body = StaticBody3D.new()
	_body.name = "Ground"
	var shape := HeightMapShape3D.new()
	shape.map_width = n
	shape.map_depth = n
	shape.map_data = hs
	var cs := CollisionShape3D.new()
	cs.shape = shape
	cs.scale = Vector3(CELL, 1.0, CELL)
	cs.position = Vector3(center.x, 0.0, center.y)
	_body.add_child(cs)
	add_child(_body)


func _face_color(p: Vector3, nrm: Vector3) -> Color:
	var cn := _color_noise.get_noise_2d(p.x, p.z) * 0.5 + 0.5
	var rv := ravine_factor(p.x, p.z)
	var grass := Color("36621c").lerp(Color("6a8a2a"), cn)
	grass = grass.lerp(Color("a39552"), smoothstep(8.0, 26.0, p.y) * 0.6)
	var dirt := Color("7d6848")
	var rock := Color("77706a").lerp(Color("5f5a55"), cn)
	var col := grass
	if nrm.y < 0.9:
		col = grass.lerp(dirt, smoothstep(0.9, 0.78, nrm.y))
	if nrm.y < 0.74:
		col = dirt.lerp(rock, smoothstep(0.74, 0.6, nrm.y))
	if rv > 0.05 and nrm.y < 0.85:
		# Ravine walls show strata, one band per octave of the Loom.
		var band := posmod(floori((p.y - ravine_floor) / 6.0), 2)
		col = Color("6b5a48") if band == 0 else Color("4f4842")
		col = col.lerp(Color("3d5a2a"), smoothstep(0.5, 0.85, nrm.y) * 0.6)
	if rv > 0.9 and nrm.y >= 0.85:
		col = Color("5e5446").lerp(Color("6e6a4a"), cn)
	var pd := Vector2(p.x, p.z).distance_to(pond_center)
	if pd < pond_radius * 1.15 and p.y < water_level + 0.5:
		col = Color("b3a476").lerp(Color("7f7350"), smoothstep(water_level + 0.4, water_level - 0.6, p.y))
	if p.y > 40.0:
		col = col.lerp(Color("e8ecef"), smoothstep(40.0, 55.0, p.y))
	return col


func _build_water() -> void:
	var w := MeshInstance3D.new()
	w.name = "Pond"
	var m := PlaneMesh.new()
	m.size = Vector2(pond_radius * 2.6, pond_radius * 2.6)
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://game/shaders/water.gdshader")
	m.material = mat
	w.mesh = m
	w.position = Vector3(pond_center.x, water_level, pond_center.y)
	w.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(w)


# ---------------------------------------------------------------------------
# Grass, flowers, trees, rocks and distant mountains

func _build_scatter() -> void:
	if _scatter:
		_scatter.queue_free()
	_scatter = Node3D.new()
	_scatter.name = "Scatter"
	add_child(_scatter)
	_build_grass()
	_build_flowers()
	_build_trees()
	_build_rocks()
	_build_mountains()


func _slope_ok(x: float, z: float, max_tilt := 0.35) -> bool:
	var e := 0.8
	var dx := height_at(x + e, z) - height_at(x - e, z)
	var dz := height_at(x, z + e) - height_at(x, z - e)
	return Vector2(dx, dz).length() / (2.0 * e) < max_tilt


func _dry(x: float, z: float) -> bool:
	return Vector2(x, z).distance_to(pond_center) > pond_radius * 1.05


func _build_grass() -> void:
	var lp := LowPoly.new()
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED + 10
	for b in 5:
		var a := TAU * b / 5.0 + rng.randf() * 0.5
		var off := Vector3(cos(a), 0, sin(a)) * rng.randf_range(0.02, 0.09)
		var lean := Vector3(cos(a), 0, sin(a)) * rng.randf_range(0.04, 0.14)
		var w := rng.randf_range(0.02, 0.032)
		var h := rng.randf_range(0.22, 0.4)
		var side := Vector3(-sin(a), 0, cos(a)) * w
		var c := Color.WHITE * rng.randf_range(0.85, 1.05)
		lp.tri(off - side, off + side, off + lean + Vector3(0, h, 0), c)
		lp.tri(off + side, off - side, off + lean + Vector3(0, h, 0), c)
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://game/shaders/grass.gdshader")
	var mesh := lp.commit(mat)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = mesh
	var xf: Array[Transform3D] = []
	var cs: Array[Color] = []
	var tries := 0
	while xf.size() < 70000 and tries < 200000:
		tries += 1
		var r := sqrt(rng.randf()) * 95.0
		var a := rng.randf() * TAU
		var x := center.x + cos(a) * r * 1.3
		var z := center.y + sin(a) * r
		if in_ravine(x, z) or not _dry(x, z):
			continue
		var y := height_at(x, z)
		if not _slope_ok(x, z, 0.5):
			continue
		var s := rng.randf_range(0.7, 1.35) * (1.0 + _color_noise.get_noise_2d(x * 3.0, z * 3.0) * 0.4)
		var basis := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(s, s, s))
		xf.append(Transform3D(basis, Vector3(x, y - 0.03, z)))
		var cn := _color_noise.get_noise_2d(x, z) * 0.5 + 0.5
		cs.append(Color(0.85, 0.95, 0.75).lerp(Color(1.15, 1.05, 0.8), cn))
	mm.instance_count = xf.size()
	for i in xf.size():
		mm.set_instance_transform(i, xf[i])
		mm.set_instance_color(i, cs[i])
	var mmi := MultiMeshInstance3D.new()
	mmi.name = "Grass"
	mmi.multimesh = mm
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mmi.visibility_range_end = 150.0
	_scatter.add_child(mmi)


func _build_flowers() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED + 20
	var palette := [Color("f2e3a0"), Color("f6f2ea"), Color("b58ad6"), Color("e8a33d")]
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://game/shaders/foliage.gdshader")
	for pi in palette.size():
		var lp := LowPoly.new()
		lp.cone(Vector3.ZERO, 0.012, 0.008, 0.32, 3, Color("4f7a2c"))
		lp.blob(Vector3(0, 0.34, 0), Vector3(0.06, 0.03, 0.06), palette[pi], rng, 0.1, 2, 5)
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = lp.commit(mat)
		var xf: Array[Transform3D] = []
		var tries := 0
		while xf.size() < 900 and tries < 6000:
			tries += 1
			# Flowers grow in drifts.
			var cx := center.x + rng.randf_range(-90, 90)
			var cz := center.y + rng.randf_range(-70, 70)
			for k in 12:
				var x := cx + rng.randf_range(-3, 3)
				var z := cz + rng.randf_range(-3, 3)
				if in_ravine(x, z) or not _dry(x, z) or not _slope_ok(x, z, 0.4):
					continue
				var s := rng.randf_range(0.8, 1.4)
				xf.append(Transform3D(Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3.ONE * s), Vector3(x, height_at(x, z), z)))
		mm.instance_count = xf.size()
		for i in xf.size():
			mm.set_instance_transform(i, xf[i])
		var mmi := MultiMeshInstance3D.new()
		mmi.multimesh = mm
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mmi.visibility_range_end = 110.0
		_scatter.add_child(mmi)


func _tree_mesh(kind: int, variant: int) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED + 100 + kind * 10 + variant
	var lp := LowPoly.new()
	if kind == 0:
		# Pine: dark tiers over a bark trunk.
		var h := rng.randf_range(9.0, 14.0)
		lp.cone(Vector3.ZERO, 0.35, 0.2, h * 0.35, 6, Color("5a4330"))
		var tiers := 4
		for t in tiers:
			var y := h * (0.22 + 0.19 * t)
			var r := lerpf(2.6, 0.9, float(t) / tiers) * rng.randf_range(0.9, 1.1)
			var green := Color("2f4f2c").lerp(Color("3f6234"), float(t) / tiers)
			lp.cone(Vector3(0, y, 0), r, 0.0, h * 0.32, 7, green, 0.12, rng)
	else:
		# Birch: white trunk, golden-green crown.
		var h := rng.randf_range(7.0, 10.0)
		lp.cone(Vector3.ZERO, 0.18, 0.12, h * 0.7, 5, Color("e7e2d6"))
		var crown := Color("8aa443").lerp(Color("c2b34a"), rng.randf() * 0.6)
		for c in 3:
			var o := Vector3(rng.randf_range(-0.9, 0.9), h * rng.randf_range(0.62, 0.85), rng.randf_range(-0.9, 0.9))
			var r := rng.randf_range(1.6, 2.4)
			lp.blob(o, Vector3(r, r * 0.9, r), crown, rng, 0.25, 4, 7)
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://game/shaders/foliage.gdshader")
	return lp.commit(mat)


func _build_trees() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED + 30
	for kind in 2:
		for variant in 3:
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.mesh = _tree_mesh(kind, variant)
			var xf: Array[Transform3D] = []
			var want := 70 if kind == 0 else 40
			var tries := 0
			while xf.size() < want and tries < 4000:
				tries += 1
				var a := rng.randf() * TAU
				var r := rng.randf_range(42.0, 160.0) if kind == 0 else rng.randf_range(28.0, 110.0)
				var x := center.x + cos(a) * r * 1.2
				var z := center.y + sin(a) * r
				# Keep the view down the Loom open.
				if absf(z - center.y) < 20.0 and x > ravine_x0 - 30.0 and x < ravine_x1 + 30.0:
					continue
				if in_ravine(x, z) or not _dry(x, z) or not _slope_ok(x, z, 0.6):
					continue
				var s := rng.randf_range(0.8, 1.25)
				xf.append(Transform3D(Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3.ONE * s), Vector3(x, height_at(x, z) - 0.2, z)))
			mm.instance_count = xf.size()
			for i in xf.size():
				mm.set_instance_transform(i, xf[i])
			var mmi := MultiMeshInstance3D.new()
			mmi.multimesh = mm
			mmi.gi_mode = GeometryInstance3D.GI_MODE_DYNAMIC
			_scatter.add_child(mmi)
	# A few birches close by for framing.
	var near := [Vector2(-10, 12), Vector2(-14, -14), Vector2(80, 10), Vector2(52, 14), Vector2(18, -18)]
	var mmn := MultiMesh.new()
	mmn.transform_format = MultiMesh.TRANSFORM_3D
	mmn.mesh = _tree_mesh(1, 1)
	mmn.instance_count = near.size()
	for i in near.size():
		var p: Vector2 = near[i]
		mmn.set_instance_transform(i, Transform3D(Basis(Vector3.UP, i * 1.7), Vector3(p.x, height_at(p.x, p.y) - 0.2, p.y)))
	var mmin := MultiMeshInstance3D.new()
	mmin.multimesh = mmn
	_scatter.add_child(mmin)


func _build_rocks() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED + 40
	var lp := LowPoly.new()
	var moss := func(p: Vector3, c: Color) -> Color:
		return c.lerp(Color("5d7a3a"), smoothstep(0.1, 0.6, p.y))
	lp.blob(Vector3.ZERO, Vector3(1.0, 0.7, 0.85), Color("7f7a73"), rng, 0.28, 3, 6, moss)
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://game/shaders/foliage.gdshader")
	mat.set_shader_parameter("sway", 0.0)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = lp.commit(mat)
	var xf: Array[Transform3D] = []
	var tries := 0
	while xf.size() < 140 and tries < 3000:
		tries += 1
		var x := center.x + rng.randf_range(-150, 150)
		var z := center.y + rng.randf_range(-150, 150)
		if in_ravine(x, z) or not _dry(x, z):
			continue
		var s := rng.randf_range(0.3, 1.6) * (2.5 if rng.randf() < 0.08 else 1.0)
		var b := Basis(Vector3(rng.randf(), 1, rng.randf()).normalized(), rng.randf() * TAU).scaled(Vector3(s, s * rng.randf_range(0.6, 1.0), s))
		xf.append(Transform3D(b, Vector3(x, height_at(x, z) - 0.15 * s, z)))
	# Boulders on the ravine rim frame the Loom.
	for p in [Vector2(-9, 4), Vector2(-7, -8), Vector2(74, 4.5), Vector2(30, 5.5), Vector2(55, -9)]:
		var s := rng.randf_range(1.6, 2.4)
		xf.append(Transform3D(Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(s, s * 0.8, s)), Vector3(p.x, height_at(p.x, p.y) - 0.3, p.y)))
	mm.instance_count = xf.size()
	for i in xf.size():
		mm.set_instance_transform(i, xf[i])
	var mmi := MultiMeshInstance3D.new()
	mmi.name = "Rocks"
	mmi.multimesh = mm
	_scatter.add_child(mmi)


func _build_mountains() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED + 50
	var lp := LowPoly.new()
	for i in 22:
		var a := TAU * i / 22.0 + rng.randf_range(-0.1, 0.1)
		var r := rng.randf_range(260.0, 340.0)
		var base := Vector3(center.x + cos(a) * r, -5.0, center.y + sin(a) * r)
		var h := rng.randf_range(70.0, 140.0)
		var rad := rng.randf_range(60.0, 110.0)
		var snow := func(p: Vector3, c: Color) -> Color:
			return c.lerp(Color("eef1f4"), smoothstep(h * 0.55, h * 0.75, p.y + 5.0))
		lp.blob(base, Vector3(rad, h, rad * 0.8), Color("6d6a70"), rng, 0.22, 5, 9, snow)
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://game/shaders/foliage.gdshader")
	mat.set_shader_parameter("sway", 0.0)
	var mi := MeshInstance3D.new()
	mi.name = "Mountains"
	mi.mesh = lp.commit(mat)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_scatter.add_child(mi)

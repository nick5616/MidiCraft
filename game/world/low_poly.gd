class_name LowPoly
## Tiny flat-shaded mesh builders with per-face vertex colors. Chunky
## silhouettes, cheap geometry: the light does the expensive work.

var st := SurfaceTool.new()


func _init() -> void:
	st.begin(Mesh.PRIMITIVE_TRIANGLES)


## a, b, c counter-clockwise as seen from outside.
func tri(a: Vector3, b: Vector3, c: Vector3, col: Color) -> void:
	var n := (b - a).cross(c - a).normalized()
	# Godot's front faces wind clockwise, so emit a, c, b.
	st.set_color(col)
	st.set_normal(n)
	st.add_vertex(a)
	st.set_normal(n)
	st.add_vertex(c)
	st.set_normal(n)
	st.add_vertex(b)


## Like tri, but orients the face away from `inside`.
func tri_out(a: Vector3, b: Vector3, c: Vector3, col: Color, inside: Vector3) -> void:
	var n := (b - a).cross(c - a)
	if n.dot((a + b + c) / 3.0 - inside) < 0.0:
		tri(a, c, b, col)
	else:
		tri(a, b, c, col)


func quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3, col: Color) -> void:
	tri(a, b, c, col)
	tri(a, c, d, col)


## Cone or frustum around the y axis. r1 = 0 gives a point.
func cone(base: Vector3, r0: float, r1: float, h: float, seg: int, col: Color, jitter := 0.0, rng: RandomNumberGenerator = null) -> void:
	var ring0: Array[Vector3] = []
	var ring1: Array[Vector3] = []
	for i in seg:
		var a := TAU * i / seg
		var j := 1.0
		if rng and jitter > 0.0:
			j = 1.0 + rng.randf_range(-jitter, jitter)
		ring0.append(base + Vector3(cos(a) * r0 * j, 0, sin(a) * r0 * j))
		ring1.append(base + Vector3(cos(a) * r1 * j, h, sin(a) * r1 * j))
	for i in seg:
		var k := (i + 1) % seg
		var shade := 0.88 + 0.12 * cos(TAU * i / seg)
		var c := Color(col.r * shade, col.g * shade, col.b * shade)
		if r1 <= 0.001:
			tri(ring0[i], base + Vector3(0, h, 0), ring0[k], c)
		else:
			quad(ring0[i], ring1[i], ring1[k], ring0[k], c)
	if r1 > 0.001:
		for i in seg:
			tri(base + Vector3(0, h, 0), ring1[(i + 1) % seg], ring1[i], col)


## A lumpy low-poly blob (rocks, birch crowns).
func blob(center: Vector3, radius: Vector3, col: Color, rng: RandomNumberGenerator, jitter := 0.2, rings := 4, seg := 6, color_fn := Callable()) -> void:
	var pts: Array = []
	for r in rings + 1:
		var row: Array = []
		var v := float(r) / rings
		var phi := PI * v
		for s in seg:
			var th := TAU * s / seg + (0.5 if r % 2 else 0.0) * TAU / seg
			var j := 1.0 + rng.randf_range(-jitter, jitter)
			if r == 0 or r == rings:
				j = 1.0
			row.append(center + Vector3(sin(phi) * cos(th) * radius.x * j, cos(phi) * radius.y * j, sin(phi) * sin(th) * radius.z * j))
		pts.append(row)
	for r in rings:
		for s in seg:
			var k := (s + 1) % seg
			var a: Vector3 = pts[r][s]
			var b: Vector3 = pts[r][k]
			var c: Vector3 = pts[r + 1][k]
			var d: Vector3 = pts[r + 1][s]
			var cc := col
			if color_fn.is_valid():
				cc = color_fn.call((a + b + c + d) * 0.25, col)
			var shade := 0.85 + 0.15 * (1.0 - float(r) / rings)
			cc = Color(cc.r * shade, cc.g * shade, cc.b * shade)
			if r == 0:
				tri(a, c, d, cc)
			elif r == rings - 1:
				tri(a, b, d, cc)
			else:
				quad(a, b, c, d, cc)


func box(center: Vector3, size: Vector3, col: Color) -> void:
	var h := size * 0.5
	var p := [
		center + Vector3(-h.x, -h.y, -h.z), center + Vector3(h.x, -h.y, -h.z), center + Vector3(h.x, -h.y, h.z), center + Vector3(-h.x, -h.y, h.z),
		center + Vector3(-h.x, h.y, -h.z), center + Vector3(h.x, h.y, -h.z), center + Vector3(h.x, h.y, h.z), center + Vector3(-h.x, h.y, h.z),
	]
	var faces := [[4, 5, 6, 7, 1.0], [3, 2, 1, 0, 0.7], [0, 1, 5, 4, 0.85], [2, 3, 7, 6, 0.9], [1, 2, 6, 5, 0.8], [3, 0, 4, 7, 0.95]]
	for f in faces:
		var c := Color(col.r * f[4], col.g * f[4], col.b * f[4])
		tri_out(p[f[0]], p[f[1]], p[f[2]], c, center)
		tri_out(p[f[0]], p[f[2]], p[f[3]], c, center)


func commit(material: Material = null) -> ArrayMesh:
	var m := st.commit()
	if material:
		m.surface_set_material(0, material)
	return m

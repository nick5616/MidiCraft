class_name PixelTextures
## Hand-authored 16 px textures, drawn procedurally with a seeded RNG (the
## prototype's approach). No generated art: every pattern below is a rule a
## person wrote, so the set stays small and consistent.
##
## Layers of the block texture array:
##   0..5  materials (oak, stone, hide, bronze, crystal, wool)
##   6     ore (grey matrix; alpha marks the vein pixels that take the ore color)
##   7     hearthstone (alpha marks the glowing rune)

const SIZE := 16
const ORE_LAYER := 6
const HEARTH_LAYER := 7

static var _array: Texture2DArray
static var _icons := {}
static var _rng_state := 1


static func block_array() -> Texture2DArray:
	if _array == null:
		var imgs: Array[Image] = []
		for i in 8:
			imgs.append(layer(i))
		_array = Texture2DArray.new()
		_array.create_from_images(imgs)
	return _array


## A 48 px icon for the hotbar.
static func icon(i: int, tint := Color.WHITE) -> ImageTexture:
	var key := "%d-%s" % [i, tint.to_html()]
	if _icons.has(key):
		return _icons[key]
	var img := layer(i)
	img.clear_mipmaps()
	for y in SIZE:
		for x in SIZE:
			var c := img.get_pixel(x, y)
			if i == ORE_LAYER and c.a > 0.5:
				img.set_pixel(x, y, Color(c.r * tint.r, c.g * tint.g, c.b * tint.b, 1.0))
			else:
				img.set_pixel(x, y, Color(c.r, c.g, c.b, 1.0))
	img.resize(48, 48, Image.INTERPOLATE_NEAREST)
	var t := ImageTexture.create_from_image(img)
	_icons[key] = t
	return t


static func layer(i: int) -> Image:
	var img := Image.create(SIZE, SIZE, false, Image.FORMAT_RGBA8)
	_rng_state = 7 + i * 131
	match i:
		0: _oak(img)
		1: _stone(img)
		2: _hide(img)
		3: _bronze(img)
		4: _crystal(img)
		5: _wool(img)
		6: _ore(img)
		7: _hearth(img)
	img.generate_mipmaps()
	return img


static func bark() -> ImageTexture:
	var img := Image.create(SIZE, SIZE, false, Image.FORMAT_RGBA8)
	_rng_state = 991
	_fill(img, Color("5a412b"), 0.14)
	for x in [2, 6, 11, 14]:
		for y in SIZE:
			if _r() < 0.8:
				img.set_pixel(x, y, Color("3b2a1b"))
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


static func planks() -> ImageTexture:
	var img := Image.create(SIZE, SIZE, false, Image.FORMAT_RGBA8)
	_rng_state = 577
	_fill(img, Color("8a6a45"), 0.1)
	for y in [0, 5, 10, 15]:
		for x in SIZE:
			img.set_pixel(x, y, Color("4d3826"))
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


# ---------------------------------------------------------------------------

static func _r() -> float:
	_rng_state = (_rng_state * 1103515245 + 12345) & 0x7fffffff
	return float(_rng_state) / float(0x7fffffff)


static func _shade(c: Color, a: float) -> Color:
	return Color(clampf(c.r + a, 0, 1), clampf(c.g + a, 0, 1), clampf(c.b + a, 0, 1), c.a)


static func _fill(img: Image, base: Color, amt: float, y0 := 0, y1 := SIZE, alpha := 0.0) -> void:
	for y in range(y0, y1):
		for x in SIZE:
			var c := _shade(base, (_r() - 0.5) * amt)
			c.a = alpha
			img.set_pixel(x, y, c)


static func _dot(img: Image, x: int, y: int, c: Color) -> void:
	if x >= 0 and y >= 0 and x < SIZE and y < SIZE:
		img.set_pixel(x, y, c)


static func _oak(img: Image) -> void:
	_fill(img, Color("b8945f"), 0.1)
	for y in [3, 7, 11, 15]:
		for x in SIZE:
			_dot(img, x, y, Color("7d5e34", 0))
	for p in [[5, 0], [12, 4], [2, 8], [9, 12]]:
		for k in 3:
			_dot(img, p[0], p[1] + k, Color("7d5e34", 0))


static func _stone(img: Image) -> void:
	_fill(img, Color("8c8f94"), 0.18)
	var x := 3
	var y := 0
	for i in 9:
		_dot(img, x, y, Color("5e6166", 0))
		y += 1
		x += 1 if _r() < 0.5 else 0
	for i in 6:
		_dot(img, 9 + i, 11 + (i % 2), Color("5e6166", 0))
	for i in 8:
		_dot(img, int(_r() * 16), int(_r() * 16), Color("b3b6ba", 0))


static func _hide(img: Image) -> void:
	_fill(img, Color("c09468"), 0.12)
	for k in SIZE:
		var c := Color("6b4a2f", 0)
		if k % 3 != 2:
			_dot(img, k, 0, c)
			_dot(img, k, 15, c)
			_dot(img, 0, k, c)
			_dot(img, 15, k, c)
	for p in [[4, 4], [11, 4], [4, 11], [11, 11]]:
		_dot(img, p[0], p[1], Color("efe6d2", 0))
		_dot(img, p[0] + 1, p[1], Color("efe6d2", 0))


static func _bronze(img: Image) -> void:
	_fill(img, Color("c98b3c"), 0.1)
	for k in SIZE:
		_dot(img, k, 0, Color("f3d08a", 0))
		_dot(img, 0, k, Color("f3d08a", 0))
		_dot(img, k, 15, Color("7a4f1d", 0))
		_dot(img, 15, k, Color("7a4f1d", 0))
	for p in [[3, 3], [12, 3], [3, 12], [12, 12]]:
		_dot(img, p[0], p[1], Color("fff1c4", 0))
		_dot(img, p[0] + 1, p[1] + 1, Color("7a4f1d", 0))
	for p in [[6, 6], [7, 6], [9, 9]]:
		_dot(img, p[0], p[1], Color("ffe7a8", 0))


static func _crystal(img: Image) -> void:
	_fill(img, Color("8fd6e6"), 0.08)
	for k in SIZE:
		_dot(img, k, 0, Color("e8fcff", 0))
		_dot(img, 0, k, Color("e8fcff", 0))
		_dot(img, k, 15, Color("5aa6bd", 0))
		_dot(img, 15, k, Color("5aa6bd", 0))
	for p in [[3, 5], [4, 4], [5, 3], [10, 12], [11, 11], [12, 10], [8, 8]]:
		_dot(img, p[0], p[1], Color("ffffff", 0))


static func _wool(img: Image) -> void:
	_fill(img, Color("d9709f"), 0.14)
	for i in 26:
		_dot(img, int(_r() * 16), int(_r() * 16), Color("b2557f", 0))
	for i in 10:
		_dot(img, int(_r() * 16), int(_r() * 16), Color("f2a5c7", 0))


static func _ore(img: Image) -> void:
	_fill(img, Color("6e6f73"), 0.16)
	for i in 6:
		var x := 1 + int(_r() * 12)
		var y := 1 + int(_r() * 12)
		img.set_pixel(x, y, Color(1, 1, 1, 1))
		img.set_pixel(x + 1, y, Color(0.85, 0.85, 0.85, 1))
		img.set_pixel(x, y + 1, Color(0.85, 0.85, 0.85, 1))
		img.set_pixel(x + 1, y + 1, Color(0.7, 0.7, 0.7, 1))
	for k in SIZE:
		_dot(img, k, 0, Color("8b8c90", 0))
		_dot(img, 0, k, Color("8b8c90", 0))
		_dot(img, k, 15, Color("3f4044", 0))
		_dot(img, 15, k, Color("3f4044", 0))


static func _hearth(img: Image) -> void:
	_fill(img, Color("3d3a38"), 0.12)
	# a simple carved rune: a vertical stave with two branches
	for y in range(3, 13):
		img.set_pixel(7, y, Color("ffc35a", 1))
	for k in 4:
		img.set_pixel(8 + k, 4 + k, Color("ffc35a", 1))
		img.set_pixel(6 - k, 4 + k, Color("ffc35a", 1))

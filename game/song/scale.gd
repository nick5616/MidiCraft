class_name Scale
## Scale-degree math. Ported from the web prototype: pattern ore transposes by
## scale degree, so harmony stays in key wherever you place it.

const NOTE_NAMES := ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]

const MODES := {
	"Major pentatonic": [0, 2, 4, 7, 9],
	"Ionian": [0, 2, 4, 5, 7, 9, 11],
	"Dorian": [0, 2, 3, 5, 7, 9, 10],
	"Phrygian": [0, 1, 3, 5, 7, 8, 10],
	"Lydian": [0, 2, 4, 6, 7, 9, 11],
	"Mixolydian": [0, 2, 4, 5, 7, 9, 10],
	"Aeolian": [0, 2, 3, 5, 7, 8, 10],
	"Locrian": [0, 1, 3, 5, 6, 8, 10],
	"Chromatic": [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11],
}

## Biome order runs bright to dark (spec: Biomes, survival and progression).
const BIOMES := {
	"Major pentatonic": "Hearth Isles",
	"Ionian": "Meadow",
	"Dorian": "Pinewood",
	"Mixolydian": "Heath",
	"Aeolian": "Fen",
	"Lydian": "Sunspire",
	"Phrygian": "Ashpeaks",
	"Locrian": "Hollow North",
	"Chromatic": "Ginnungagap",
}

## Aliases so worlds saved by the web prototype still load.
const ALIASES := {"Major": "Ionian", "Minor": "Aeolian"}


static func steps(mode: String) -> Array:
	mode = ALIASES.get(mode, mode)
	return MODES.get(mode, MODES["Ionian"])


static func normalize_mode(mode: String) -> String:
	mode = ALIASES.get(mode, mode)
	return mode if MODES.has(mode) else "Ionian"


static func in_scale(pitch: int, root: int, mode: String) -> bool:
	return steps(mode).has(posmod(pitch - root, 12))


## Returns [degree, chromatic offset]. Degree counts scale steps from the root
## in octave 0; offset is how far a non-scale pitch sits above that degree.
static func deg_of(pitch: int, root: int, mode: String) -> Vector2i:
	var s := steps(mode)
	var rel := pitch - root
	var o := floori(rel / 12.0)
	var pc := rel - o * 12
	var i := s.size() - 1
	while s[i] > pc:
		i -= 1
	return Vector2i(o * s.size() + i, pc - s[i])


static func from_deg(deg: int, off: int, root: int, mode: String) -> int:
	var s := steps(mode)
	var n := s.size()
	var o := floori(float(deg) / n)
	return root + o * 12 + s[deg - o * n] + off


static func shift_deg(pitch: int, k: int, root: int, mode: String) -> int:
	if k == 0:
		return pitch
	var g := deg_of(pitch, root, mode)
	return from_deg(g.x + k, g.y, root, mode)


## Mirror a pitch around `axis` in scale-degree space (inversion).
static func mirror(pitch: int, axis: int, root: int, mode: String) -> int:
	var g := deg_of(pitch, root, mode)
	var a := deg_of(axis, root, mode)
	return from_deg(2 * a.x - g.x, -g.y, root, mode)


static func snap(pitch: int, root: int, mode: String, lo: int, hi: int) -> int:
	for d in 7:
		if pitch + d <= hi and in_scale(pitch + d, root, mode):
			return pitch + d
		if pitch - d >= lo and in_scale(pitch - d, root, mode):
			return pitch - d
	return pitch


static func note_name(pitch: int) -> String:
	return "%s%d" % [NOTE_NAMES[posmod(pitch, 12)], floori(pitch / 12.0) - 1]


## Degree function used by "degree glow": 0 root, 1 stable (3rd, 5th), 2 tension.
static func degree_role(pitch: int, root: int, mode: String) -> int:
	var pc := posmod(pitch - root, 12)
	if pc == 0:
		return 0
	if not in_scale(pitch, root, mode):
		return 3
	if pc in [3, 4, 7]:
		return 1
	return 2

class_name Materials
## Block materials are instruments. Ids match mc::Material in the C++ engine.

enum { OAK, STONE, HIDE, BRONZE, CRYSTAL, WOOL }

const COUNT := 6

const INFO := [
	{"name": "Oak", "voice": "Marimba", "family": "Plucked and struck wood", "program": 12, "color": Color("b8945f"), "glow": Color("ffcf8a")},
	{"name": "Stone", "voice": "Dry percussion", "family": "Stone and slate", "program": 115, "color": Color("8c8f94"), "glow": Color("e8e2d0")},
	{"name": "Hide", "voice": "Frame drum", "family": "Hide and bone", "program": 117, "color": Color("a8794f"), "glow": Color("ffb27a")},
	{"name": "Bronze", "voice": "Bell", "family": "Bronze, iron, gold", "program": 14, "color": Color("c98b3c"), "glow": Color("ffd36b")},
	{"name": "Crystal", "voice": "Glass lead", "family": "Crystal and ice", "program": 10, "color": Color("9fe3f0"), "glow": Color("b8f6ff")},
	{"name": "Wool", "voice": "Pad", "family": "Wool and linen", "program": 89, "color": Color("d9709f"), "glow": Color("ffa6cf")},
]

## Drum patterns use kit rows, bottom to top (ported from the prototype).
const KIT := [
	{"name": "Kick", "note": 36},
	{"name": "Rim", "note": 37},
	{"name": "Snare", "note": 38},
	{"name": "Clap", "note": 39},
	{"name": "Lo tom", "note": 45},
	{"name": "Hi tom", "note": 50},
	{"name": "Hat", "note": 42},
	{"name": "Open hat", "note": 46},
	{"name": "Crash", "note": 49},
]

## Ore color by nesting depth: copper, iron, silver, gold, then crystal.
const ORE_TIERS := [Color("d9814a"), Color("9aa4ad"), Color("e6edf2"), Color("f2c94c"), Color("b38cff")]

## Distinct hues for crafted ore so ideas are easy to tell apart on a wall.
const ORE_COLORS := [Color("3fd0c9"), Color("e0433a"), Color("3fbf5f"), Color("3a6ae0"), Color("f2c94c"), Color("b06be8"), Color("e08a4a"), Color("f0ece2")]


static func name_of(m: int) -> String:
	return INFO[clampi(m, 0, COUNT - 1)]["name"]


static func is_percussive(m: int) -> bool:
	return m == STONE or m == HIDE

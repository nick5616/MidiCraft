class_name Pattern
extends Resource
## A pattern is a clip: a grid of notes and ore references.
##
## Items are plain dictionaries so commands, undo and the world file can copy
## them without ceremony:
##   note  {id, t:"n", x, y, lane, l, v, m}
##   ore   {id, t:"p", x, y, lane, ref, retro, inv, ts, dye}
## x and l are in steps (16th notes). For melodic patterns y is a MIDI pitch;
## for drum patterns y is a kit row (see Materials.KIT).

const LO := 36
const HI := 84
const HOME := 60

@export var id: String
@export var name: String = "Pattern"
@export var kind: String = "melodic" # "melodic" or "drum"
@export var length: int = 16 # steps
@export var lanes: int = 4
@export var color: Color = Color.WHITE
@export var items: Array[Dictionary] = []


func is_drum() -> bool:
	return kind == "drum"


func rows() -> int:
	return Materials.KIT.size() if is_drum() else HI - LO + 1


func find(item_id: String) -> int:
	for i in items.size():
		if items[i]["id"] == item_id:
			return i
	return -1


func get_item(item_id: String) -> Dictionary:
	var i := find(item_id)
	return items[i] if i >= 0 else {}


func to_dict() -> Dictionary:
	return {
		"id": id,
		"name": name,
		"kind": kind,
		"len": length,
		"lanes": lanes,
		"color": color.to_html(false),
		"items": items.duplicate(true),
	}


static func from_dict(d: Dictionary) -> Pattern:
	var p := Pattern.new()
	p.id = str(d.get("id", ""))
	p.name = str(d.get("name", "Pattern"))
	p.kind = "drum" if str(d.get("kind", "melodic")) == "drum" else "melodic"
	p.length = maxi(1, int(d.get("len", d.get("length", 16))))
	p.lanes = clampi(int(d.get("lanes", 4)), 1, 16)
	p.color = Color.from_string(str(d.get("color", "ffffff")), Color.WHITE)
	var arr: Array[Dictionary] = []
	for raw in d.get("items", []):
		if raw is Dictionary:
			arr.append(normalize_item(raw))
	p.items = arr
	return p


## Fills defaults and coerces JSON floats back to ints.
static func normalize_item(raw: Dictionary) -> Dictionary:
	var it := {
		"id": str(raw.get("id", SongGraph.uid())),
		"t": "p" if str(raw.get("t", "n")) == "p" else "n",
		"x": int(raw.get("x", 0)),
		"y": int(raw.get("y", HOME)),
		"lane": int(raw.get("lane", 0)),
	}
	if it["t"] == "n":
		it["l"] = maxi(1, int(raw.get("l", 1)))
		it["v"] = clampi(int(raw.get("v", 100)), 1, 127)
		it["m"] = _material(raw.get("m", 0))
	else:
		it["ref"] = str(raw.get("ref", ""))
		it["retro"] = bool(raw.get("retro", false))
		it["inv"] = bool(raw.get("inv", false))
		it["ts"] = float(raw.get("ts", 1.0))
		it["dye"] = str(raw.get("dye", ""))
	return it


## Prototype worlds stored materials as names.
static func _material(m) -> int:
	if m is String:
		match m:
			"grass", "gold": return Materials.BRONZE if m == "gold" else Materials.OAK
			"oak": return Materials.OAK
			"glass": return Materials.CRYSTAL
			"wool", "amethyst": return Materials.WOOL
			"drum": return Materials.STONE
		return Materials.OAK
	return clampi(int(m), 0, Materials.COUNT - 1)

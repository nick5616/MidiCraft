class_name MidiImport
## Turns a MIDI file into a world you can stand in.
##
## Each channel becomes a lane (a ring). The song is cut into four-bar phrases
## and every phrase of every lane becomes pattern ore; a phrase that repeats
## exactly reuses the same ore, so the song's repeats are visible as repeats.
## The ore goes round the home Ring in order, so the whole song is one turn of
## the Tide. Step inside any ore to see that phrase as its own small ring.

const PHRASE := 64 # steps (four bars of 16ths)
const MAX_LANES := 16

## General MIDI families (program / 8) to the instrument names and materials.
const FAMILY := [
	["Piano", Materials.OAK], ["Bells", Materials.BRONZE], ["Organ", Materials.WOOL], ["Guitar", Materials.OAK],
	["Bass", Materials.OAK], ["Strings", Materials.WOOL], ["Ensemble", Materials.WOOL], ["Brass", Materials.BRONZE],
	["Reed", Materials.CRYSTAL], ["Pipe", Materials.CRYSTAL], ["Lead", Materials.CRYSTAL], ["Pad", Materials.WOOL],
	["Synth", Materials.CRYSTAL], ["Folk", Materials.OAK], ["Percussion", Materials.HIDE], ["Effects", Materials.STONE],
]


static func import_file(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {"ok": false, "error": "No file at %s" % path}
	var mid := MidiReader.parse(FileAccess.get_file_as_bytes(path))
	if not mid.get("ok", false):
		return mid
	return build(mid, path.get_file().get_basename())


## GM drum note -> kit row (Materials.KIT).
static func kit_row(note: int) -> int:
	match note:
		35, 36: return 0
		37: return 1
		38, 40: return 2
		39: return 3
		41, 43, 45, 47: return 4
		48, 50: return 5
		42, 44: return 6
		46, 51, 53, 59: return 7
		49, 52, 55, 57: return 8
	return 4 if note < 48 else 5


static func _fold(p: int) -> int:
	while p > Pattern.HI:
		p -= 12
	while p < Pattern.LO:
		p += 12
	return p


static func build(mid: Dictionary, title: String) -> Dictionary:
	var tps: float = mid["ppq"] / 4.0 # ticks per step
	# Type 0 files keep every channel in one track: split by channel.
	var chans := {} # ch -> {program, notes}
	for tr in mid["tracks"]:
		var progs: Dictionary = tr.get("programs", {})
		for n in tr["notes"]:
			var ch: int = n["ch"]
			if not chans.has(ch):
				chans[ch] = {"program": progs.get(ch, tr["program"]), "notes": []}
			chans[ch]["notes"].append(n)
	if chans.is_empty():
		return {"ok": false, "error": "No notes in that file"}
	var order: Array = chans.keys()
	order.sort()
	if order.has(9):
		order.erase(9)
		order.push_front(9) # drums on the innermost ring
	order = order.slice(0, MAX_LANES)

	var end_step := 0
	var w := PackedFloat32Array()
	w.resize(12)
	for ch in order:
		for n in chans[ch]["notes"]:
			end_step = maxi(end_step, int(ceil((n["tick"] + n["len"]) / tps)))
			if ch != 9:
				w[posmod(n["pitch"], 12)] += maxf(1.0, n["len"] / tps)
	var phrases := maxi(1, ceili(end_step / float(PHRASE)))
	# Long silences (eight bars or more) are left out, so the Tide never sweeps
	# round empty ring for a minute. ``place`` maps a phrase to where it goes.
	var busy := PackedByteArray()
	busy.resize(phrases)
	for ch in order:
		for nn in chans[ch]["notes"]:
			busy[clampi(int(round(nn["tick"] / tps)) / PHRASE, 0, phrases - 1)] = 1
	var place := PackedInt32Array()
	place.resize(phrases)
	var kept := 0
	var skipped := 0
	var i0 := 0
	while i0 < phrases:
		var run := 0
		while i0 + run < phrases and busy[i0 + run] == 0:
			run += 1
		if run >= 2:
			for k in run:
				place[i0 + k] = -1
			skipped += run
			i0 += run
			continue
		place[i0] = kept
		kept += 1
		i0 += 1

	# Key: the major scale that holds the most sound, or its relative minor
	# when that tonic weighs more.
	var best := 0
	var best_s := -1.0
	for r in 12:
		var sc := 0.0
		for s in Scale.steps("Ionian"):
			sc += w[(r + s) % 12]
		if sc > best_s:
			best_s = sc
			best = r
	var g := SongGraph.new()
	g.root = best
	g.mode = "Ionian"
	if w[(best + 9) % 12] > w[best]:
		g.root = (best + 9) % 12
		g.mode = "Aeolian"
	g.bpm = clampf(round(float(mid.get("first_bpm", mid["bpm"]))), 40.0, 240.0)

	var root := Pattern.new()
	root.id = SongGraph.uid()
	root.name = title
	root.kind = "melodic"
	root.length = maxi(1, kept) * PHRASE
	root.lanes = order.size()
	root.color = Color("f0ece2")
	g.patterns[root.id] = root
	g.root_id = root.id
	var root_items: Array[Dictionary] = []
	var cache := {} # phrase content -> pattern id
	var counts := {} # instrument name -> ore made
	var ore_total := 0
	for li in order.size():
		var ch: int = order[li]
		var drum := ch == 9
		var prog: int = chans[ch]["program"]
		var fam: Array = FAMILY[clampi(prog, 0, 127) / 8] if prog >= 0 else ["Voice", Materials.OAK]
		var inst: String = "Drums" if drum else fam[0]
		var mat: int = Materials.STONE if drum else fam[1]
		var per: Array = []
		per.resize(phrases)
		for i in phrases:
			per[i] = {}
		for n in chans[ch]["notes"]:
			var x := int(round(n["tick"] / tps))
			var ph := clampi(x / PHRASE, 0, phrases - 1)
			var lx := x - ph * PHRASE
			if lx >= PHRASE:
				continue
			var l := clampi(int(round(n["len"] / tps)), 1, PHRASE - lx)
			var y := kit_row(n["pitch"]) if drum else _fold(n["pitch"])
			var key := Vector2i(lx, y)
			var prev: Dictionary = per[ph].get(key, {})
			if prev.is_empty() or prev["l"] < l:
				per[ph][key] = {"t": "n", "x": lx, "y": y, "l": l, "v": int(n["vel"]), "m": mat, "lane": 0}
		for ph in phrases:
			if per[ph].is_empty():
				continue
			var notes: Array = per[ph].values()
			notes.sort_custom(func(a, b): return a["x"] < b["x"] if a["x"] != b["x"] else a["y"] < b["y"])
			var sig := "%s|%s" % [inst, str(notes.map(func(e): return [e["x"], e["y"], e["l"], e["v"]]))]
			var pid: String = cache.get(sig, "")
			if pid == "":
				var p := Pattern.new()
				p.id = SongGraph.uid()
				counts[inst] = counts.get(inst, 0) + 1
				p.name = "%s %d" % [inst, counts[inst]]
				p.kind = "drum" if drum else "melodic"
				p.length = PHRASE
				p.lanes = 1
				p.color = Materials.ORE_COLORS[li % Materials.ORE_COLORS.size()]
				var arr: Array[Dictionary] = []
				for e in notes:
					arr.append(Pattern.normalize_item(e))
				p.items = arr
				g.patterns[p.id] = p
				cache[sig] = p.id
				pid = p.id
				ore_total += 1
			if place[ph] < 0:
				continue
			root_items.append(Pattern.normalize_item({"t": "p", "x": place[ph] * PHRASE, "y": Pattern.HOME, "ref": pid, "lane": li}))
	root.items = root_items
	return {"ok": true, "graph": g, "bars": root.length / 16, "skipped_bars": skipped * PHRASE / 16, "lanes": order.size(), "ore": ore_total,
		"placed": root_items.size(), "key": "%s %s" % [Scale.NOTE_NAMES[g.root], g.mode], "bpm": g.bpm}

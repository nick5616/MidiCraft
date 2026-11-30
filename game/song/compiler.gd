class_name SongCompiler
## Flattens a tree of patterns into timed note events.
##
## A straight port of the prototype's flatten(), plus the physical transforms
## from the spec: retrograde (ore turned to face west), inversion (flipped),
## time scale (plinths) and mode dye (modal interchange).
##
## Event dictionaries:
##   {s: start step, l: length, p: pitch, v: velocity 1..127, m: material,
##    lane, drum: bool, tag: index of the top-level item it came from}

const MAX_DEPTH := 16


static func flatten(g: SongGraph, pid: String) -> Array:
	var out: Array = []
	_flatten(g, pid, g.mode, 0, out, -1)
	out.sort_custom(func(a, b): return a["s"] < b["s"] if a["s"] != b["s"] else a["p"] < b["p"])
	return out


## Returns events at their written pitch in `mode`. Transposition and
## transforms are applied by the parent, so they compose all the way down.
static func _flatten(g: SongGraph, pid: String, mode: String, depth: int, out: Array, tag: int) -> void:
	var p: Pattern = g.patterns.get(pid)
	if p == null or depth > MAX_DEPTH:
		return
	var home_deg := Scale.deg_of(Pattern.HOME, g.root, mode).x
	for i in p.items.size():
		var it: Dictionary = p.items[i]
		var t := i if depth == 0 else tag
		if it["t"] == "n":
			if p.is_drum():
				var row: int = it["y"]
				if row < 0 or row >= Materials.KIT.size():
					continue
				out.append({"s": float(it["x"]), "l": float(it["l"]), "p": Materials.KIT[row]["note"], "v": it["v"], "m": it["m"], "lane": it["lane"], "drum": true, "tag": t})
			else:
				out.append({"s": float(it["x"]), "l": float(it["l"]), "p": clampi(it["y"], 0, 127), "v": it["v"], "m": it["m"], "lane": it["lane"], "drum": false, "tag": t})
			continue
		var c: Pattern = g.patterns.get(it["ref"])
		if c == null:
			continue
		# A dye replays the ore through another mode: each written note keeps
		# its scale degree but takes that degree from the dye's mode.
		var dye: String = it.get("dye", "")
		var child_mode := Scale.normalize_mode(dye) if dye != "" else mode
		var sub: Array = []
		_flatten(g, c.id, mode, depth + 1, sub, t)
		# Ore in a melodic frame transposes by the scale degree of its height.
		var k := 0
		if not p.is_drum():
			k = Scale.deg_of(it["y"], g.root, mode).x - home_deg
		var ts: float = maxf(float(it.get("ts", 1.0)), 0.0625)
		var retro: bool = it.get("retro", false)
		var inv: bool = it.get("inv", false)
		var clen := float(c.length)
		for e in sub:
			var s: float = e["s"]
			var l: float = e["l"]
			if s >= clen:
				continue
			l = minf(l, clen - s)
			if retro:
				s = clen - s - l
			var ptch: int = e["p"]
			if not e["drum"]:
				if child_mode != mode:
					var dg := Scale.deg_of(ptch, g.root, mode)
					ptch = Scale.from_deg(dg.x, dg.y, g.root, child_mode)
				if inv:
					ptch = Scale.mirror(ptch, Pattern.HOME, g.root, child_mode)
				ptch = clampi(Scale.shift_deg(ptch, k, g.root, child_mode), 0, 127)
			out.append({"s": float(it["x"]) + s * ts, "l": l * ts, "p": ptch, "v": e["v"], "m": e["m"], "lane": int(it["lane"]) + int(e["lane"]), "drum": e["drum"], "tag": t})


## Packs events for SongStream.set_events (stride 8, see song_stream.h).
static func pack(events: Array, loop_len: float) -> PackedFloat64Array:
	var a := PackedFloat64Array()
	a.resize(events.size() * 8)
	var n := 0
	for e in events:
		if e["s"] < 0.0 or e["s"] >= loop_len:
			continue
		var i := n * 8
		a[i] = e["s"]
		a[i + 1] = minf(e["l"], loop_len - e["s"])
		a[i + 2] = e["p"]
		a[i + 3] = e["v"] / 127.0
		a[i + 4] = e["m"]
		a[i + 5] = e["lane"]
		a[i + 6] = 1.0 if e["drum"] else 0.0
		a[i + 7] = e["tag"]
		n += 1
	a.resize(n * 8)
	return a

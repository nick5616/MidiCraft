class_name SongGraph
extends RefCounted
## The song graph: every pattern, the song settings, and the command history.
##
## Every edit is a serializable command applied through execute(). apply()
## returns the inverse command, which is what gives us one global undo history
## (spec: "Every edit is a command"). Commands are plain dictionaries:
##   {op:"add_item", pid, item}
##   {op:"remove_item", pid, id}
##   {op:"update_item", pid, id, set:{...}}
##   {op:"add_pattern", pattern:{...}}
##   {op:"remove_pattern", pid}
##   {op:"update_pattern", pid, set:{name?, length?, lanes?, color?}}
##   {op:"set_song", set:{bpm?, root?, mode?}}
##   {op:"batch", cmds:[...], label?}

signal changed(pattern_ids: Array)
signal settings_changed

const MAX_HISTORY := 500
const FORMAT := "midicraft-world"
const VERSION := 2

var patterns: Dictionary = {} # id -> Pattern
var root_id: String = ""
var bpm: float = 100.0
var root: int = 0 # key root pitch class
var mode: String = "Ionian"

var undo_stack: Array = []
var redo_stack: Array = []
var revision: int = 0 # bumps on every applied command


static func uid() -> String:
	const CHARS := "abcdefghijklmnopqrstuvwxyz0123456789"
	var s := ""
	for i in 8:
		s += CHARS[randi() % CHARS.length()]
	return s


func pattern(pid: String) -> Pattern:
	return patterns.get(pid)


func root_pattern() -> Pattern:
	return patterns.get(root_id)


## Length in steps an item occupies in its parent.
func item_len(it: Dictionary) -> int:
	if it["t"] == "n":
		return it["l"]
	var c: Pattern = patterns.get(it["ref"])
	if c == null:
		return 1
	return maxi(1, int(round(c.length * float(it.get("ts", 1.0)))))


## True if pattern `a` is `b` or contains it anywhere below.
func contains(a: String, b: String, depth := 0) -> bool:
	if a == b or depth > 16:
		return true
	var p: Pattern = patterns.get(a)
	if p == null:
		return false
	for it in p.items:
		if it["t"] == "p" and contains(it["ref"], b, depth + 1):
			return true
	return false


## Every pattern id that contains `pid` (including itself).
func ancestors_of(pid: String) -> Array:
	var out: Array = []
	for id in patterns:
		if contains(id, pid):
			out.append(id)
	return out


## Nesting depth below this pattern; drives the ore tier color.
func depth_of(pid: String, d := 0) -> int:
	var p: Pattern = patterns.get(pid)
	if p == null or d > 16:
		return 0
	var best := 0
	for it in p.items:
		if it["t"] == "p":
			best = maxi(best, 1 + depth_of(it["ref"], d + 1))
	return best


func item_at(pid: String, x: int, y: int, lane: int) -> Dictionary:
	var p: Pattern = patterns.get(pid)
	if p == null:
		return {}
	for i in range(p.items.size() - 1, -1, -1):
		var it: Dictionary = p.items[i]
		if it["y"] == y and it["lane"] == lane and x >= it["x"] and x < it["x"] + item_len(it):
			return it
	return {}


# ---------------------------------------------------------------------------
# Commands

func execute(cmd: Dictionary) -> void:
	var inverse := apply(cmd)
	if inverse.is_empty():
		return
	undo_stack.append(inverse)
	if undo_stack.size() > MAX_HISTORY:
		undo_stack.pop_front()
	redo_stack.clear()


func undo() -> bool:
	if undo_stack.is_empty():
		return false
	redo_stack.append(apply(undo_stack.pop_back()))
	return true


func redo() -> bool:
	if redo_stack.is_empty():
		return false
	undo_stack.append(apply(redo_stack.pop_back()))
	return true


## Applies a command and returns its inverse ({} if it did nothing).
func apply(cmd: Dictionary) -> Dictionary:
	var touched: Array = []
	var inv := _apply(cmd, touched)
	if not inv.is_empty():
		revision += 1
		var all: Dictionary = {}
		for pid in touched:
			for a in ancestors_of(pid):
				all[a] = true
		changed.emit(all.keys())
	return inv


func _apply(cmd: Dictionary, touched: Array) -> Dictionary:
	match cmd.get("op", ""):
		"add_item":
			var p: Pattern = patterns.get(cmd["pid"])
			if p == null:
				return {}
			var it := Pattern.normalize_item(cmd["item"])
			var at: int = cmd.get("index", -1)
			if at < 0 or at > p.items.size():
				p.items.append(it)
			else:
				p.items.insert(at, it)
			touched.append(p.id)
			return {"op": "remove_item", "pid": p.id, "id": it["id"]}
		"remove_item":
			var p: Pattern = patterns.get(cmd["pid"])
			if p == null:
				return {}
			var i := p.find(cmd["id"])
			if i < 0:
				return {}
			var it: Dictionary = p.items[i]
			p.items.remove_at(i)
			touched.append(p.id)
			return {"op": "add_item", "pid": p.id, "item": it.duplicate(true), "index": i}
		"update_item":
			var p: Pattern = patterns.get(cmd["pid"])
			if p == null:
				return {}
			var it := p.get_item(cmd["id"])
			if it.is_empty():
				return {}
			var before := {}
			for k in cmd["set"]:
				before[k] = it.get(k)
				it[k] = cmd["set"][k]
			var fixed := Pattern.normalize_item(it)
			it.merge(fixed, true)
			touched.append(p.id)
			return {"op": "update_item", "pid": p.id, "id": it["id"], "set": before}
		"add_pattern":
			var p := Pattern.from_dict(cmd["pattern"])
			if p.id.is_empty() or patterns.has(p.id):
				return {}
			patterns[p.id] = p
			touched.append(p.id)
			return {"op": "remove_pattern", "pid": p.id}
		"remove_pattern":
			var p: Pattern = patterns.get(cmd["pid"])
			if p == null or p.id == root_id:
				return {}
			# Remove every reference to it first, so undo restores them too.
			var undo_refs: Array = []
			for q in patterns.values():
				for i in range(q.items.size() - 1, -1, -1):
					var it: Dictionary = q.items[i]
					if it["t"] == "p" and it["ref"] == p.id:
						undo_refs.push_front({"op": "add_item", "pid": q.id, "item": it.duplicate(true), "index": i})
						q.items.remove_at(i)
						touched.append(q.id)
			patterns.erase(p.id)
			var cmds: Array = [{"op": "add_pattern", "pattern": p.to_dict()}]
			cmds.append_array(undo_refs)
			return {"op": "batch", "cmds": cmds}
		"update_pattern":
			var p: Pattern = patterns.get(cmd["pid"])
			if p == null:
				return {}
			var before := {}
			var s: Dictionary = cmd["set"]
			if s.has("name"):
				before["name"] = p.name
				p.name = str(s["name"])
			if s.has("length"):
				before["length"] = p.length
				p.length = clampi(int(s["length"]), 1, 4096)
			if s.has("lanes"):
				before["lanes"] = p.lanes
				p.lanes = clampi(int(s["lanes"]), 1, 16)
			if s.has("color"):
				before["color"] = p.color.to_html(false)
				p.color = Color.from_string(str(s["color"]), p.color)
			touched.append(p.id)
			return {"op": "update_pattern", "pid": p.id, "set": before}
		"set_song":
			var before := {}
			var s: Dictionary = cmd["set"]
			if s.has("bpm"):
				before["bpm"] = bpm
				bpm = clampf(float(s["bpm"]), 40.0, 240.0)
			if s.has("root"):
				before["root"] = root
				root = posmod(int(s["root"]), 12)
			if s.has("mode"):
				before["mode"] = mode
				mode = Scale.normalize_mode(str(s["mode"]))
			touched.append(root_id)
			settings_changed.emit()
			return {"op": "set_song", "set": before}
		"batch":
			var invs: Array = []
			for c in cmd["cmds"]:
				var inv := _apply(c, touched)
				if not inv.is_empty():
					invs.push_front(inv)
			if invs.is_empty():
				return {}
			return {"op": "batch", "cmds": invs, "label": cmd.get("label", "")}
	push_warning("Unknown command: %s" % cmd)
	return {}


# ---------------------------------------------------------------------------
# Serialization (the world file)

func to_dict() -> Dictionary:
	var ps := {}
	for id in patterns:
		ps[id] = patterns[id].to_dict()
	return {
		"app": FORMAT,
		"version": VERSION,
		"rootId": root_id,
		"bpm": bpm,
		"root": root,
		"mode": mode,
		"patterns": ps,
	}


func to_json() -> String:
	return JSON.stringify(to_dict(), "  ")


## Loads a world file, including ones exported by the web prototype.
func load_dict(d: Dictionary) -> bool:
	if not d.has("patterns") or not d["patterns"] is Dictionary:
		return false
	var ps := {}
	for id in d["patterns"]:
		var raw = d["patterns"][id]
		if raw is Dictionary:
			var p := Pattern.from_dict(raw)
			if p.id.is_empty():
				p.id = str(id)
			ps[p.id] = p
	var rid := str(d.get("rootId", ""))
	if not ps.has(rid):
		return false
	patterns = ps
	root_id = rid
	bpm = clampf(float(d.get("bpm", 100.0)), 40.0, 240.0)
	root = posmod(int(d.get("root", 0)), 12)
	mode = Scale.normalize_mode(str(d.get("mode", "Ionian")))
	undo_stack.clear()
	redo_stack.clear()
	revision += 1
	settings_changed.emit()
	changed.emit(patterns.keys())
	return true


func load_json(text: String) -> bool:
	var d = JSON.parse_string(text)
	return d is Dictionary and load_dict(d)


# ---------------------------------------------------------------------------
# The demo world, ported from the prototype so a new save sounds good at once.

static func demo() -> SongGraph:
	var g := SongGraph.new()
	var oc := Materials.ORE_COLORS
	var mk := func(pname: String, kind: String, len: int, color: Color, items: Array) -> String:
		var p := Pattern.new()
		p.id = uid()
		p.name = pname
		p.kind = kind
		p.length = len
		p.color = color
		p.lanes = 1 if kind == "drum" else 4
		var arr: Array[Dictionary] = []
		for it in items:
			arr.append(Pattern.normalize_item(it))
		p.items = arr
		g.patterns[p.id] = p
		return p.id
	var n := func(x: int, y: int, l: int, m: int, v := 100, lane := 0) -> Dictionary:
		return {"t": "n", "x": x, "y": y, "l": l, "m": m, "v": v, "lane": lane}
	var d := func(x: int, y: int, v := 100) -> Dictionary:
		return {"t": "n", "x": x, "y": y, "l": 1, "m": Materials.STONE, "v": v, "lane": 0}
	var ore := func(x: int, y: int, ref: String, lane := 0) -> Dictionary:
		return {"t": "p", "x": x, "y": y, "ref": ref, "lane": lane}

	var beat_items := [d.call(0, 0, 120), d.call(6, 0), d.call(10, 0, 110), d.call(4, 2, 115), d.call(12, 2, 115), d.call(12, 3, 80), d.call(14, 7, 80)]
	for x in [0, 2, 4, 6, 8, 10, 12]:
		beat_items.append(d.call(x, 6, 60 if x % 4 else 85))
	var beat: String = mk.call("Beat", "drum", 16, oc[1], beat_items)
	var fill: String = mk.call("Fill", "drum", 16, oc[6], [d.call(0, 0, 120), d.call(8, 0, 110), d.call(4, 2, 115), d.call(12, 2, 110), d.call(13, 2, 50), d.call(14, 2, 85), d.call(15, 2, 105), d.call(10, 5), d.call(11, 4), d.call(8, 6, 60)])
	var drums: String = mk.call("Drums", "drum", 64, oc[4], [d.call(0, 8), ore.call(0, 4, beat), ore.call(16, 4, beat), ore.call(32, 4, beat), ore.call(48, 4, fill)])
	var bass: String = mk.call("Bass riff", "melodic", 16, oc[3], [n.call(0, 45, 3, Materials.OAK), n.call(3, 45, 3, Materials.OAK), n.call(6, 57, 2, Materials.OAK), n.call(8, 45, 3, Materials.OAK), n.call(11, 45, 3, Materials.OAK), n.call(14, 52, 2, Materials.OAK)])
	var chords: String = mk.call("Chords", "melodic", 16, oc[5], [n.call(0, 45, 16, Materials.WOOL, 80), n.call(0, 48, 16, Materials.WOOL, 80), n.call(0, 52, 16, Materials.WOOL, 80)])
	var prog: String = mk.call("Progression", "melodic", 64, oc[2], [ore.call(0, 60, bass), ore.call(16, 57, bass), ore.call(32, 64, bass), ore.call(48, 59, bass), ore.call(0, 72, chords, 1), ore.call(16, 69, chords, 1), ore.call(32, 76, chords, 1), ore.call(48, 71, chords, 1)])
	var hook_items := []
	for e in [[0, 2, 64], [2, 2, 60], [4, 3, 62], [7, 1, 60], [8, 4, 57], [12, 2, 60], [14, 2, 64], [16, 3, 65], [19, 1, 64], [20, 2, 60], [22, 2, 57], [24, 4, 55], [28, 4, 57]]:
		hook_items.append(n.call(e[0], e[2], e[1], Materials.CRYSTAL, 110 if e[0] % 8 == 0 else 90))
	var hook: String = mk.call("Hook", "melodic", 32, oc[0], hook_items)
	var bells: String = mk.call("Bells", "melodic", 16, oc[7], [n.call(0, 69, 2, Materials.BRONZE, 70), n.call(6, 72, 2, Materials.BRONZE, 60), n.call(10, 76, 2, Materials.BRONZE, 64)])
	var world: String = mk.call("World", "melodic", 128, Color("f0ece2"), [
		ore.call(0, 60, drums, 0), ore.call(64, 60, drums, 0),
		ore.call(0, 60, prog, 1), ore.call(64, 60, prog, 1),
		ore.call(64, 72, hook, 3), ore.call(96, 72, hook, 3),
		ore.call(32, 60, bells, 3),
	])
	g.root_id = world
	g.bpm = 100.0
	g.root = 0
	g.mode = "Ionian"
	return g

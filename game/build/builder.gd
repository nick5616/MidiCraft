class_name Builder
extends Node
## What's in your hand and what your hands do. Every edit here goes through
## the song graph as a command, so it's undoable and autosaved.

signal changed
signal toast(text: String)
signal step_inside(ref: String)

const VELOCITIES := [50, 90, 120]
const VEL_NAMES := {50: "Soft", 90: "Mid", 120: "Hard"}

var graph: SongGraph
var ring: Ring
var slot := 0
var lane := 0
var velocity := 90
var lock := true
var selection := {}

# drag state for stretching or moving
var _drag := {}


func setup(g: SongGraph) -> void:
	graph = g
	graph.changed.connect(func(_ids): _sanitize())


func set_ring(l: Ring) -> void:
	ring = l
	lane = clampi(lane, 0, maxi(0, l.lane_count() - 1))
	selection = {}
	_sanitize()
	changed.emit()


# ---------------------------------------------------------------------------
# Hotbar

## Materials first, then the most recent pattern ore (an imported song can
## hold hundreds; the hotbar keeps the newest).
const HOTBAR_ORE := 12

func hotbar() -> Array:
	var out: Array = []
	for m in Materials.COUNT:
		out.append({"k": "m", "m": m})
	var ore: Array = []
	for p in graph.patterns.values():
		if p.id != graph.root_id:
			ore.append(p.id)
	for id in ore.slice(maxi(0, ore.size() - HOTBAR_ORE)):
		out.append({"k": "p", "ref": id, "ok": ring == null or not graph.contains(id, ring.pid)})
	return out


func held() -> Dictionary:
	var hb := hotbar()
	return hb[clampi(slot, 0, hb.size() - 1)]


func select_slot(i: int) -> void:
	var n := hotbar().size()
	slot = posmod(i, n)
	var h := held()
	if h["k"] == "m" and ring:
		var pitch := Pattern.HOME if not ring.is_drum() else 0
		if ring.is_drum():
			ring.preview(h["m"], 38, 0.6, 0.2, true)
		else:
			ring.preview(h["m"], pitch, 0.6, 0.3)
	changed.emit()


func cycle_slot(d: int) -> void:
	select_slot(slot + d)


func set_lane(i: int) -> void:
	if ring == null:
		return
	lane = clampi(i, 0, maxi(ring.lane_count(), ring.pattern().lanes) - 1)
	selection = {}
	ring.show_selection(selection)
	changed.emit()


func next_lane(d: int) -> void:
	if ring == null:
		return
	var n := ring.lane_count()
	# Stepping past the last lane adds a new one (up to 8).
	if lane + d >= n and n < 8 and d > 0:
		graph.execute({"op": "update_pattern", "pid": ring.pid, "set": {"lanes": n + 1}})
		toast.emit("Added lane %d" % (n + 1))
	set_lane(lane + d)


func cycle_velocity() -> void:
	velocity = VELOCITIES[(VELOCITIES.find(velocity) + 1) % VELOCITIES.size()]
	changed.emit()


func toggle_lock() -> void:
	lock = not lock
	toast.emit("Notes snap to the %s" % ("biome's mode" if lock else "chromatic grid (any note)"))
	changed.emit()


func _sanitize() -> void:
	var n := hotbar().size()
	if slot >= n:
		slot = 0
	if ring and selection.has("lane") and selection["lane"] >= ring.lane_count():
		selection = {}


# ---------------------------------------------------------------------------
# Edits

func place(x: int, row: int, ln: int) -> Dictionary:
	if ring == null:
		return {}
	var p := ring.pattern()
	if x < 0 or row < 0 or row >= ring.rows():
		return {}
	if x >= p.length:
		toast.emit("That's past the end of this phrase. Press = to make it longer.")
		return {}
	var h := held()
	var y := ring.y_of(row)
	var item := {}
	if h["k"] == "m":
		if not p.is_drum() and lock:
			y = Scale.snap(y, graph.root, graph.mode, Pattern.LO, Pattern.HI)
		if not ring.item_at(x, y, ln).is_empty():
			return {}
		item = Pattern.normalize_item({"t": "n", "x": x, "y": y, "lane": ln, "l": 1, "v": velocity, "m": h["m"]})
	else:
		if graph.contains(h["ref"], ring.pid):
			toast.emit("An ore can't go inside itself.")
			return {}
		if not ring.item_at(x, y, ln).is_empty():
			return {}
		item = Pattern.normalize_item({"t": "p", "x": x, "y": y, "lane": ln, "ref": h["ref"]})
	graph.execute({"op": "add_item", "pid": ring.pid, "item": item})
	ring.preview_item(item)
	return item


func mine(it: Dictionary) -> void:
	if ring == null or it.is_empty():
		return
	graph.execute({"op": "remove_item", "pid": ring.pid, "id": it["id"]})
	ring.preview(Materials.STONE, 40, 0.35, 0.1)


## Start a drag on an item: stretching a fresh note, or moving/resizing an
## existing one. The drag edits silently and commits one undo step on release.
func begin_drag(it: Dictionary, mode: String, fresh: bool) -> void:
	_drag = {"id": it["id"], "mode": mode, "fresh": fresh, "orig": it.duplicate(), "x0": it["x"], "y0": it["y"]}


func drag_to(fields: Dictionary) -> void:
	if _drag.is_empty() or ring == null:
		return
	var it := ring.pattern().get_item(_drag["id"])
	if it.is_empty():
		_drag = {}
		return
	var changed_any := false
	for k in fields:
		if it.get(k) != fields[k]:
			changed_any = true
	if not changed_any:
		return
	var pitch_moved: bool = fields.has("y") and fields["y"] != it["y"]
	graph.apply({"op": "update_item", "pid": ring.pid, "id": it["id"], "set": fields})
	if pitch_moved:
		ring.preview_item(ring.pattern().get_item(_drag["id"]))


func end_drag() -> void:
	if _drag.is_empty() or ring == null:
		_drag = {}
		return
	var d := _drag
	_drag = {}
	if d["fresh"]:
		return # the add_item command already undoes the whole gesture
	var it := ring.pattern().get_item(d["id"])
	if it.is_empty():
		return
	var orig: Dictionary = d["orig"]
	var final := {}
	var back := {}
	for k in ["x", "y", "l", "lane"]:
		if it.has(k) and it[k] != orig.get(k):
			final[k] = it[k]
			back[k] = orig[k]
	if final.is_empty():
		return
	graph.apply({"op": "update_item", "pid": ring.pid, "id": it["id"], "set": back})
	graph.execute({"op": "update_item", "pid": ring.pid, "id": it["id"], "set": final})


func dragging() -> Dictionary:
	return _drag


func pick(it: Dictionary) -> void:
	if it.is_empty():
		return
	var hb := hotbar()
	for i in hb.size():
		var h: Dictionary = hb[i]
		if it["t"] == "n" and h["k"] == "m" and h["m"] == it["m"]:
			slot = i
		elif it["t"] == "p" and h["k"] == "p" and h["ref"] == it["ref"]:
			slot = i
	velocity = it.get("v", velocity) if it["t"] == "n" else velocity
	if it["t"] == "n" and not VELOCITIES.has(velocity):
		velocity = 90
	changed.emit()


## Turning an ore to face west plays it backwards (retrograde).
func turn(it: Dictionary) -> void:
	if it.is_empty() or it["t"] != "p":
		toast.emit("Turn works on pattern ore.")
		return
	var on: bool = not it.get("retro", false)
	graph.execute({"op": "update_item", "pid": ring.pid, "id": it["id"], "set": {"retro": on}})
	toast.emit("Turned to face %s: %s" % ["west" if on else "east", "plays backwards (retrograde)" if on else "plays forwards"])


## Flipping an ore upside down mirrors its intervals (inversion).
func flip(it: Dictionary) -> void:
	if it.is_empty() or it["t"] != "p":
		toast.emit("Flip works on pattern ore.")
		return
	var on: bool = not it.get("inv", false)
	graph.execute({"op": "update_item", "pid": ring.pid, "id": it["id"], "set": {"inv": on}})
	toast.emit("Flipped: %s" % ("intervals mirror around the ore's root (inversion)" if on else "back upright"))


func set_selection(sel: Dictionary) -> void:
	selection = sel
	if ring:
		ring.show_selection(sel)
	changed.emit()


func selected_items() -> Array:
	if selection.is_empty() or ring == null:
		return []
	var out: Array = []
	for it in ring.pattern().items:
		var r := ring.row_of(it["y"])
		if it["lane"] == selection["lane"] and it["x"] >= selection["x0"] and it["x"] <= selection["x1"] and r >= selection["r0"] and r <= selection["r1"]:
			out.append(it)
	return out


func break_selection() -> void:
	var its := selected_items()
	if its.is_empty():
		return
	var cmds: Array = []
	for it in its:
		cmds.append({"op": "remove_item", "pid": ring.pid, "id": it["id"]})
	graph.execute({"op": "batch", "cmds": cmds, "label": "break"})
	set_selection({})


## Crafting collapses the selected blocks into one pattern ore, transposed so
## the ore's own root sits on the hearth row. Ported from the prototype.
func craft() -> void:
	var its := selected_items()
	if its.is_empty():
		toast.emit("Select some blocks first (Shift-drag), then craft.")
		return
	var p := ring.pattern()
	var mel := not p.is_drum()
	var x0: int = selection["x0"]
	var x1: int = selection["x1"]
	var ay := ring.y_of(selection["r0"])
	if mel:
		while not Scale.in_scale(ay, graph.root, graph.mode) and ay < Pattern.HI:
			ay += 1
	var k := 0
	if mel:
		k = Scale.deg_of(ay, graph.root, graph.mode).x - Scale.deg_of(Pattern.HOME, graph.root, graph.mode).x
	var len := maxi(4, ceili((x1 - x0 + 1) / 4.0) * 4)
	var items: Array = []
	for it in its:
		var c: Dictionary = it.duplicate(true)
		c["id"] = SongGraph.uid()
		c["x"] = it["x"] - x0
		c["lane"] = 0
		if it["t"] == "n":
			if mel:
				c["y"] = Scale.shift_deg(it["y"], -k, graph.root, graph.mode)
			c["l"] = mini(it["l"], len - c["x"])
		elif mel:
			c["y"] = Scale.from_deg(Scale.deg_of(it["y"], graph.root, graph.mode).x - k, 0, graph.root, graph.mode)
		items.append(c)
	var n := 1
	for q in graph.patterns.values():
		if q.name.begins_with("Pattern "):
			n += 1
	var id := SongGraph.uid()
	var color: Color = Materials.ORE_COLORS[graph.patterns.size() % Materials.ORE_COLORS.size()]
	var cmds: Array = [{"op": "add_pattern", "pattern": {"id": id, "name": "Pattern %d" % n, "kind": p.kind, "len": len, "lanes": 1, "color": color.to_html(false), "items": items}}]
	for it in its:
		cmds.append({"op": "remove_item", "pid": p.id, "id": it["id"]})
	cmds.append({"op": "add_item", "pid": p.id, "item": {"t": "p", "x": x0, "y": ay, "lane": selection["lane"], "ref": id}})
	graph.execute({"op": "batch", "cmds": cmds, "label": "craft"})
	set_selection({})
	# Put the new ore in your hand.
	var hb := hotbar()
	for i in hb.size():
		if hb[i]["k"] == "p" and hb[i]["ref"] == id:
			slot = i
	changed.emit()
	toast.emit("Crafted Pattern %d. It's in your hand: place it again anywhere. Its copies stay live." % n)


## Fork: an independent copy of an ore, so you can change it without changing
## every other copy.
func fork(it: Dictionary) -> void:
	if it.is_empty() or it["t"] != "p":
		return
	var src := graph.pattern(it["ref"])
	if src == null:
		return
	var d := src.to_dict()
	d["id"] = SongGraph.uid()
	d["name"] = src.name + " fork"
	for i in d["items"]:
		i["id"] = SongGraph.uid()
	d["color"] = (Materials.ORE_COLORS[graph.patterns.size() % Materials.ORE_COLORS.size()] as Color).to_html(false)
	graph.execute({"op": "batch", "cmds": [
		{"op": "add_pattern", "pattern": d},
		{"op": "update_item", "pid": ring.pid, "id": it["id"], "set": {"ref": d["id"]}},
	], "label": "fork"})
	toast.emit("Forked %s. This copy is now its own idea." % src.name)


func resize_pattern(delta_steps: int) -> void:
	var p := ring.pattern()
	var n := clampi(p.length + delta_steps, 4, 1024)
	if n == p.length:
		return
	graph.execute({"op": "update_pattern", "pid": p.id, "set": {"length": n}})
	toast.emit("%s is now %s" % [p.name, bars_text(n)])


static func bars_text(len: int) -> String:
	if len % 16 == 0:
		return "%d bar%s" % [len / 16, "" if len == 16 else "s"]
	if len % 4 == 0:
		return "%d beat%s" % [len / 4, "" if len == 4 else "s"]
	return "%d step%s" % [len, "" if len == 1 else "s"]

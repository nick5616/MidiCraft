extends Node
## End-to-end smoke test of the real game scene, run headless:
##   godot --headless --path . -- --capture --smoke
## Drives the builder the way a player would and checks the song graph.

var main: Node
var fails := 0
var checks := 0


func check(cond: bool, msg: String) -> void:
	checks += 1
	if not cond:
		fails += 1
		printerr("  FAIL ", msg)
	else:
		print("  ok   ", msg)


func run(m: Node) -> void:
	main = m
	await get_tree().process_frame
	await get_tree().process_frame
	var g: SongGraph = main.graph
	var b: Builder = main.builder
	var home: Ring = main.home_ring
	var start_json := g.to_json()
	var root := g.root_pattern()
	var n0 := root.items.size()

	# Place a crystal note one row above the hearth: it snaps into C major.
	b.select_slot(Materials.CRYSTAL)
	b.lane = 2
	var it := b.place(40, home.home_row() + 1, 2)
	check(not it.is_empty(), "placed a note")
	check(Scale.in_scale(it["y"], g.root, g.mode), "note snapped into the mode (%s)" % Scale.note_name(it["y"]))
	check(home.item_at(40, it["y"], 2)["id"] == it["id"], "cell index finds it")

	# Stretch it as one gesture, then undo the whole gesture in one step.
	b.begin_drag(it, "size", true)
	b.drag_to({"l": 4})
	b.end_drag()
	check(root.get_item(it["id"])["l"] == 4, "stretched to 4 steps")
	g.undo()
	check(root.get_item(it["id"]).is_empty(), "one undo removes the stretched note")
	g.redo()
	check(root.get_item(it["id"])["l"] == 4, "redo restores it, stretched")

	# Move an existing note: silent preview, one undoable commit.
	b.begin_drag(root.get_item(it["id"]), "grab", false)
	b.drag_to({"x": 44})
	b.end_drag()
	check(root.get_item(it["id"])["x"] == 44, "moved")
	g.undo()
	check(root.get_item(it["id"])["x"] == 40, "undo move")

	# Three more notes, then craft the four into pattern ore.
	for k in 3:
		b.place(44 + k, home.home_row() + 3 + k * 2, 2)
	var r0 := home.home_row()
	b.set_selection({"lane": 2, "x0": 40, "x1": 47, "r0": r0, "r1": r0 + 9})
	var before := g.patterns.size()
	b.craft()
	check(g.patterns.size() == before + 1, "crafting made a new pattern")
	var ore := {}
	for x in root.items:
		if x["t"] == "p" and x["x"] == 40 and x["lane"] == 2:
			ore = x
	check(not ore.is_empty(), "ore placed where the selection was")
	var crafted := g.pattern(ore.get("ref", ""))
	check(crafted != null and crafted.items.size() == 4, "the ore holds the 4 notes")
	check(b.held().get("ref", "") == ore.get("ref", "-"), "the new ore is in your hand")

	# Place a copy two scale degrees up: its notes transpose by degree.
	var copy := b.place(56, home.row_of(ore["y"]) + 3, 2)
	check(not copy.is_empty() and copy["t"] == "p", "placed a copy of the ore")
	var ev := SongCompiler.flatten(g, g.root_id)
	var a_p := ev.filter(func(e): return e["tag"] == root.items.find(ore)).map(func(e): return e["p"])
	var c_p := ev.filter(func(e): return e["tag"] == root.items.find(copy)).map(func(e): return e["p"])
	check(a_p.size() == 4 and c_p.size() == 4, "both copies sound")
	var in_key := c_p.all(func(p): return Scale.in_scale(p, g.root, g.mode))
	check(in_key and c_p != a_p, "the higher copy is transposed and stays in key: %s -> %s" % [a_p, c_p])

	# Turn and flip.
	b.turn(copy)
	b.flip(root.get_item(copy["id"]))
	var cc := root.get_item(copy["id"])
	check(cc["retro"] and cc["inv"], "turned west and flipped")

	# Step inside the ore and edit: every copy changes (live reference).
	var events_before: int = home.events.size()
	await main.enter_ore(ore["ref"])
	check(main.ring != home and main.path.size() == 2, "stepped inside the ore")
	b.select_slot(Materials.BRONZE)
	var inner := b.place(1, main.ring.home_row(), 0)
	check(not inner.is_empty(), "placed a note inside the ore")
	check(home.events.size() == events_before + 2, "both copies in the home Ring got the new note (%d -> %d)" % [events_before, home.events.size()])
	await main.exit_ore()
	check(main.ring == home and main.path.size() == 1, "stepped back out")

	# Ring view round trip.
	main._toggle_ring_view()
	await get_tree().process_frame
	check(main.ring_view.active, "Ring view on")
	main._toggle_ring_view()
	check(not main.ring_view.active, "Ring view off")

	# Export.
	var dir := OS.get_user_data_dir().path_join("smoke-export")
	var res := Exporter.export_song(g, dir, false)
	check(res["ok"] and FileAccess.file_exists(dir.path_join("World.mid")), "exported")

	# Undo everything: back to exactly where we started.
	while g.undo():
		pass
	check(g.to_json() == start_json, "undoing everything restores the original song")
	check(root.items.size() == n0, "root back to %d items" % n0)

	print("\nsmoke: %d checks, %d failed" % [checks, fails])
	get_tree().quit(1 if fails > 0 else 0)

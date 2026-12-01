extends SceneTree
## Headless test runner.
##   godot --headless --path . --script res://tests/run_tests.gd
## Exits with code 1 if any test fails.

var failures := 0
var passes := 0
var _current := ""


func _initialize() -> void:
	var tests := [
		"test_scale_degrees",
		"test_flatten_demo",
		"test_transposition_by_degree",
		"test_transforms",
		"test_lane_offsets",
		"test_commands_and_undo",
		"test_remove_pattern_undo_restores_refs",
		"test_world_round_trip",
		"test_prototype_world_loads",
		"test_midi_round_trip_lossless",
		"test_midi_header",
		"test_midi_import_rings_of_phrases",
		"test_engine_exact_timing_any_block_size",
		"test_engine_tempo_change_no_drift",
		"test_engine_live_swap_keeps_time",
		"test_engine_renders_clean_audio",
		"test_stems_and_export",
	]
	for t in tests:
		_current = t
		var before := failures
		call(t)
		print(("  ok    " if failures == before else "  FAIL  ") + t)
	print("\n%d checks passed, %d failed" % [passes, failures])
	quit(1 if failures > 0 else 0)


func check(cond: bool, msg: String) -> void:
	if cond:
		passes += 1
	else:
		failures += 1
		printerr("    [%s] %s" % [_current, msg])


# ---------------------------------------------------------------------------

func test_scale_degrees() -> void:
	for mode in Scale.MODES:
		for p in range(24, 100):
			var g := Scale.deg_of(p, 0, mode)
			check(Scale.from_deg(g.x, g.y, 0, mode) == p, "%s round trip %d" % [mode, p])
	check(Scale.shift_deg(60, 2, 0, "Ionian") == 64, "C + 2 degrees is E")
	check(Scale.shift_deg(60, 7, 0, "Ionian") == 72, "C + 7 degrees is C an octave up")
	check(Scale.shift_deg(60, 1, 0, "Major pentatonic") == 62, "pentatonic step")
	check(Scale.shift_deg(64, -2, 0, "Ionian") == 60, "E - 2 degrees is C")
	check(Scale.mirror(64, 60, 0, "Ionian") == 57, "E mirrored around C is A below")
	check(Scale.snap(61, 0, "Ionian", 36, 84) in [60, 62], "C# snaps into C major")


func test_flatten_demo() -> void:
	var g := SongGraph.demo()
	var ev := SongCompiler.flatten(g, g.root_id)
	check(ev.size() > 100, "demo has plenty of events (%d)" % ev.size())
	var root := g.root_pattern()
	for e in ev:
		check(e["s"] >= 0 and e["s"] < root.length, "event inside loop")
		check(e["p"] >= 0 and e["p"] <= 127, "pitch in range")
	var drums := ev.filter(func(e): return e["drum"])
	check(drums.size() > 20, "drum events present")
	check(drums.all(func(e): return e["p"] in [36, 37, 38, 39, 42, 45, 46, 49, 50]), "drum notes are GM kit notes")


func test_transposition_by_degree() -> void:
	var g := _tiny_graph()
	var child := _pattern(g, "child", 4, [{"t": "n", "x": 0, "y": 60, "l": 1, "m": 0}, {"t": "n", "x": 1, "y": 64, "l": 1, "m": 0}])
	var root := g.root_pattern()
	root.items.append(Pattern.normalize_item({"t": "p", "x": 0, "y": 60, "ref": child}))
	root.items.append(Pattern.normalize_item({"t": "p", "x": 4, "y": 62, "ref": child}))
	root.items.append(Pattern.normalize_item({"t": "p", "x": 8, "y": 57, "ref": child}))
	var ev := SongCompiler.flatten(g, g.root_id)
	var pitches := ev.map(func(e): return e["p"])
	check(pitches == [60, 64, 62, 65, 57, 60], "ore transposes by scale degree, staying in C major: %s" % [pitches])


func test_transforms() -> void:
	var g := _tiny_graph()
	var child := _pattern(g, "motif", 4, [{"t": "n", "x": 0, "y": 60, "l": 1, "m": 0}, {"t": "n", "x": 1, "y": 62, "l": 1, "m": 0}, {"t": "n", "x": 2, "y": 64, "l": 2, "m": 0}])
	var root := g.root_pattern()
	var it := Pattern.normalize_item({"t": "p", "x": 0, "y": 60, "ref": child, "retro": true})
	root.items.append(it)
	var ev := SongCompiler.flatten(g, g.root_id)
	check(ev.map(func(e): return [e["s"], e["p"]]) == [[0.0, 64], [2.0, 62], [3.0, 60]], "retrograde plays backwards: %s" % [ev.map(func(e): return [e["s"], e["p"]])])
	it["retro"] = false
	it["inv"] = true
	ev = SongCompiler.flatten(g, g.root_id)
	check(ev.map(func(e): return e["p"]) == [60, 59, 57], "inversion mirrors intervals: %s" % [ev.map(func(e): return e["p"])])
	it["inv"] = false
	it["ts"] = 2.0
	ev = SongCompiler.flatten(g, g.root_id)
	check(ev.map(func(e): return [e["s"], e["l"]]) == [[0.0, 2.0], [2.0, 2.0], [4.0, 4.0]], "augmentation doubles time")
	check(g.item_len(it) == 8, "augmented ore is twice as long")
	it["ts"] = 1.0
	it["dye"] = "Aeolian"
	root.items.clear()
	root.items.append(Pattern.normalize_item({"t": "p", "x": 0, "y": 62, "ref": child, "dye": "Aeolian"}))
	ev = SongCompiler.flatten(g, g.root_id)
	check(ev.map(func(e): return e["p"]) == [62, 63, 65], "a dye plays the ore through another mode: %s" % [ev.map(func(e): return e["p"])])


func test_lane_offsets() -> void:
	var g := SongGraph.demo()
	var ev := SongCompiler.flatten(g, g.root_id)
	var lanes := {}
	for e in ev:
		lanes[e["lane"]] = true
	check(lanes.keys().size() >= 3, "nested ore keeps its inner lanes: %s" % [lanes.keys()])


func test_commands_and_undo() -> void:
	var g := _tiny_graph()
	var pid := g.root_id
	var fired := []
	g.changed.connect(func(ids): fired.append(ids))
	var item := Pattern.normalize_item({"t": "n", "x": 3, "y": 64, "l": 2, "m": 4})
	g.execute({"op": "add_item", "pid": pid, "item": item})
	check(g.pattern(pid).items.size() == 1, "added")
	check(fired.size() == 1 and pid in fired[0], "changed signal names the pattern")
	g.execute({"op": "update_item", "pid": pid, "id": item["id"], "set": {"l": 5}})
	check(g.pattern(pid).items[0]["l"] == 5, "updated")
	g.undo()
	check(g.pattern(pid).items[0]["l"] == 2, "undo update")
	g.undo()
	check(g.pattern(pid).items.is_empty(), "undo add")
	g.redo()
	check(g.pattern(pid).items.size() == 1, "redo add")
	g.redo()
	check(g.pattern(pid).items[0]["l"] == 5, "redo update")
	g.execute({"op": "batch", "cmds": [
		{"op": "add_item", "pid": pid, "item": Pattern.normalize_item({"t": "n", "x": 0, "y": 60})},
		{"op": "remove_item", "pid": pid, "id": item["id"]},
		{"op": "set_song", "set": {"bpm": 128}},
	]})
	check(g.pattern(pid).items.size() == 1 and g.bpm == 128.0, "batch applied")
	g.undo()
	check(g.pattern(pid).items.size() == 1 and g.pattern(pid).items[0]["id"] == item["id"] and g.bpm == 100.0, "batch undone as one step")


func test_remove_pattern_undo_restores_refs() -> void:
	var g := SongGraph.demo()
	var hook := ""
	for p in g.patterns.values():
		if p.name == "Hook":
			hook = p.id
	var before := g.to_json()
	g.execute({"op": "remove_pattern", "pid": hook})
	check(not g.patterns.has(hook), "removed")
	check(g.root_pattern().items.all(func(it): return it["t"] != "p" or it["ref"] != hook), "references removed")
	g.undo()
	check(g.to_json() == before, "undo restores the pattern and every reference in place")


func test_world_round_trip() -> void:
	var g := SongGraph.demo()
	var text := g.to_json()
	var h := SongGraph.new()
	check(h.load_json(text), "loads")
	check(h.to_json() == text, "identical after round trip")


func test_prototype_world_loads() -> void:
	var proto := {"v": 1, "rootId": "w", "bpm": 90, "root": 9, "mode": "Minor", "patterns": {
		"w": {"id": "w", "name": "World", "kind": "melodic", "len": 32, "color": "#f0ece2", "items": [{"t": "n", "x": 0, "y": 57, "l": 4, "m": "glass", "v": 90}, {"t": "p", "x": 8, "y": 60, "ref": "b"}]},
		"b": {"id": "b", "name": "Beat", "kind": "drum", "len": 16, "color": "#e0433a", "items": [{"t": "n", "x": 0, "y": 0, "l": 1, "m": "drum", "v": 120}]},
	}}
	var g := SongGraph.new()
	check(g.load_dict(proto), "prototype world loads")
	check(g.mode == "Aeolian" and g.root == 9, "mode alias maps Minor to Aeolian")
	check(g.root_pattern().items[0]["m"] == Materials.CRYSTAL, "glass becomes crystal")
	var ev := SongCompiler.flatten(g, g.root_id)
	check(ev.size() == 2, "both notes compile")


func test_midi_round_trip_lossless() -> void:
	var g := SongGraph.demo()
	for pid in g.patterns:
		var p := g.pattern(pid)
		var bytes := MidiWriter.write(g, pid)
		var m := MidiReader.parse(bytes)
		check(m["ok"], "parses %s" % p.name)
		check(m["format"] == 1 and m["ppq"] == MidiWriter.PPQ, "type 1, 96 ppq")
		check(absf(m["bpm"] - g.bpm) < 0.01, "tempo survives")
		check(m["end_tick"] == p.length * MidiWriter.TICKS_PER_STEP, "padded to the full pattern (%s)" % p.name)
		var got: Array = []
		for t in m["tracks"]:
			for n in t["notes"]:
				got.append([n["tick"], n["len"], n["pitch"], n["vel"]])
		var want: Array = []
		for e in SongCompiler.flatten(g, pid):
			var t0 := int(round(e["s"] * MidiWriter.TICKS_PER_STEP))
			var t1 := mini(int(round((e["s"] + e["l"]) * MidiWriter.TICKS_PER_STEP)), p.length * MidiWriter.TICKS_PER_STEP)
			want.append([t0, t1 - t0, e["p"], e["v"]])
		got.sort()
		want.sort()
		check(got == want, "notes, lengths and velocities identical after round trip (%s: %d vs %d)" % [p.name, got.size(), want.size()])
	# Drums land on channel 10.
	var m := MidiReader.parse(MidiWriter.write(g, g.root_id))
	var drum_ch := false
	for t in m["tracks"]:
		for n in t["notes"]:
			if n["pitch"] == 36 and n["ch"] == 9:
				drum_ch = true
	check(drum_ch, "kick on channel 10")


## A MIDI file comes in as a ring of four-bar phrase ore, one lane per
## channel, and plays back the same notes; repeated phrases share one ore.
func test_midi_import_rings_of_phrases() -> void:
	var g := SongGraph.demo()
	var m := MidiReader.parse(MidiWriter.write(g, g.root_id))
	var res := MidiImport.build(m, "Demo")
	check(res["ok"], "imports")
	var ig: SongGraph = res["graph"]
	var root := ig.root_pattern()
	check(root.length == 128 and root.length % MidiImport.PHRASE == 0, "loop is whole phrases (%d)" % root.length)
	check(absf(ig.bpm - g.bpm) < 0.5, "tempo")
	var key := func(e): return [int(round(e["s"])), int(e["p"]), int(e["v"]), int(round(e["l"])), e["drum"]]
	var want: Array = SongCompiler.flatten(g, g.root_id).map(key)
	var got: Array = SongCompiler.flatten(ig, ig.root_id).map(key)
	want.sort()
	got.sort()
	check(got == want, "same notes after import (%d vs %d)" % [got.size(), want.size()])
	var drum_ore := {}
	for it in root.items:
		if ig.pattern(it["ref"]).is_drum():
			drum_ore[it["ref"]] = true
	check(drum_ore.size() == 1, "the repeated drum phrase is one ore placed twice (%d)" % drum_ore.size())
	check(MidiImport.kit_row(38) == 2 and MidiImport.kit_row(42) == 6, "GM drums map onto the kit")


func test_midi_header() -> void:
	var g := _tiny_graph()
	var b := MidiWriter.write(g, g.root_id)
	check(b.slice(0, 14) == PackedByteArray([0x4D, 0x54, 0x68, 0x64, 0, 0, 0, 6, 0, 1, 0, 1, 0, 96]), "MThd header")


func _render_note_on_samples(bpm: float, steps: int, loop_len: int, blocks: PackedInt32Array, total_frames: int) -> PackedInt64Array:
	var r = ClassDB.instantiate("SongRenderer")
	r.setup(48000.0)
	r.set_tempo(bpm)
	var evs: Array = []
	for i in steps:
		evs.append({"s": float(i), "l": 1.0, "p": 60, "v": 100, "m": 1, "lane": 0, "drum": false, "tag": i})
	r.set_events(SongCompiler.pack(evs, loop_len), loop_len)
	r.play(0.0)
	var out := PackedInt64Array()
	var done := 0
	var chunk := 48000 * 5
	while done < total_frames:
		var n := mini(chunk, total_frames - done)
		r.render_blocks(n, blocks)
		done += n
		var ons: PackedFloat64Array = r.poll_note_ons()
		for i in range(0, ons.size(), 8):
			out.append(int(ons[i]))
	return out


func test_engine_exact_timing_any_block_size() -> void:
	if not _has_engine():
		return
	var bpm := 120.0
	var frames := 48000 * 600 # ten minutes
	var jitter := _render_note_on_samples(bpm, 16, 16, PackedInt32Array([17, 512, 1, 4096, 333, 64, 2048, 128, 7, 1024]), frames)
	var steady := _render_note_on_samples(bpm, 16, 16, PackedInt32Array([256]), frames)
	var sps := 48000.0 * 60.0 / (bpm * 4.0)
	check(jitter.size() == steady.size(), "same number of hits regardless of block size")
	var exact := true
	var start := jitter[0] if jitter.size() > 0 else 0
	for k in jitter.size():
		if jitter[k] != steady[k] or jitter[k] - start != int(floor(k * sps + 0.5)):
			exact = false
			printerr("    hit %d at %d, expected %d" % [k, jitter[k] - start, int(floor(k * sps + 0.5))])
			break
	check(exact, "every hit over 10 minutes lands on its exact sample (%d hits)" % jitter.size())
	check(jitter.size() == int(600.0 / (60.0 / bpm / 4.0)), "hit count matches 10 minutes of 16ths (%d)" % jitter.size())
	# A non-integer samples-per-step tempo is where accumulation would drift.
	var odd := _render_note_on_samples(97.3, 16, 16, PackedInt32Array([480, 17, 999]), frames)
	var sps2 := 48000.0 * 60.0 / (97.3 * 4.0)
	var last := odd.size() - 1
	check(odd[last] - odd[0] == int(floor(last * sps2 + 0.5)), "no drift at 97.3 bpm after %d hits" % last)


func test_engine_tempo_change_no_drift() -> void:
	if not _has_engine():
		return
	var r = ClassDB.instantiate("SongRenderer")
	r.setup(48000.0)
	r.set_tempo(100.0)
	var evs := [{"s": 0.0, "l": 1.0, "p": 60, "v": 100, "m": 0, "lane": 0, "drum": false, "tag": 0}]
	r.set_events(SongCompiler.pack(evs, 4.0), 4.0)
	r.play(0.0)
	r.render_blocks(48000, PackedInt32Array([300]))
	r.set_tempo(150.0)
	r.render_blocks(48000 * 4, PackedInt32Array([300]))
	var ons: PackedFloat64Array = r.poll_note_ons()
	var steps: Array = []
	for i in range(0, ons.size(), 8):
		steps.append(ons[i + 1])
	var ok := true
	for i in steps.size():
		if absf(steps[i] - 4.0 * i) > 1e-9:
			ok = false
	check(ok and steps.size() >= 6, "after a tempo change hits stay on the beat grid: %s" % [steps])


func test_engine_live_swap_keeps_time() -> void:
	if not _has_engine():
		return
	var r = ClassDB.instantiate("SongRenderer")
	r.setup(48000.0)
	r.set_tempo(120.0)
	var a := [{"s": 0.0, "l": 1.0, "p": 60, "v": 100, "m": 0, "lane": 0, "drum": false, "tag": 0}]
	r.set_events(SongCompiler.pack(a, 16.0), 16.0)
	r.play(0.0)
	r.render_blocks(10000, PackedInt32Array([256]))
	# Edit mid-loop: add a hit at step 8. It must land at exactly step 8.
	var b := a.duplicate(true)
	b.append({"s": 8.0, "l": 1.0, "p": 64, "v": 100, "m": 0, "lane": 0, "drum": false, "tag": 1})
	r.set_events(SongCompiler.pack(b, 16.0), 16.0)
	r.render_blocks(48000 * 2, PackedInt32Array([256]))
	var ons: PackedFloat64Array = r.poll_note_ons()
	var sps := 48000.0 * 60.0 / (120.0 * 4.0)
	var found := false
	for i in range(0, ons.size(), 8):
		if int(ons[i + 2]) == 64 and int(ons[i]) == int(floor(8 * sps + 0.5)):
			found = true
	check(found, "edited event plays on time without restarting the loop")


func test_engine_renders_clean_audio() -> void:
	if not _has_engine():
		return
	var g := SongGraph.demo()
	var r = ClassDB.instantiate("SongRenderer")
	r.setup(48000.0)
	r.set_tempo(g.bpm)
	var p := g.root_pattern()
	r.set_events(SongCompiler.pack(SongCompiler.flatten(g, g.root_id), p.length), p.length)
	r.play(0.0)
	var buf: PackedVector2Array = r.render(48000 * 6)
	var sum := 0.0
	var peak := 0.0
	var bad := false
	for v in buf:
		if is_nan(v.x) or is_nan(v.y) or is_inf(v.x):
			bad = true
		sum += v.x * v.x
		peak = maxf(peak, absf(v.x))
	var rms := sqrt(sum / buf.size())
	check(not bad, "no NaN or inf in the mix")
	check(rms > 0.01, "the demo makes sound (rms %.3f)" % rms)
	check(peak <= 1.0, "soft clip keeps the mix in range (peak %.3f)" % peak)
	for m in Materials.COUNT:
		var r2 = ClassDB.instantiate("SongRenderer")
		r2.setup(48000.0)
		r2.set_events(SongCompiler.pack([{"s": 0.0, "l": 4.0, "p": 60, "v": 110, "m": m, "lane": 0, "drum": false, "tag": 0}], 16.0), 16.0)
		r2.play(0.0)
		var b2: PackedVector2Array = r2.render(24000)
		var e := 0.0
		for v in b2:
			e = maxf(e, absf(v.x))
		check(e > 0.02 and e <= 1.0, "%s voice sounds (peak %.3f)" % [Materials.name_of(m), e])


func test_stems_and_export() -> void:
	if not _has_engine():
		return
	var g := SongGraph.demo()
	var dir := OS.get_user_data_dir().path_join("test-export")
	var res := Exporter.export_song(g, dir, true)
	check(res["ok"], "export succeeds")
	var files: Array = res.get("files", [])
	check(files.any(func(f): return f.ends_with("World.mid")), "song MIDI written")
	check(files.filter(func(f): return f.contains("patterns")).size() == g.patterns.size() - 1, "one MIDI per ore")
	var wavs := files.filter(func(f): return f.ends_with(".wav"))
	check(wavs.size() >= 4, "stems rendered (%d)" % wavs.size())
	if wavs.size() > 0:
		var bytes := FileAccess.get_file_as_bytes(wavs[0])
		var frames := (bytes.size() - 44) / 6
		var want := int(round(g.root_pattern().length * 48000 * 60.0 / (g.bpm * 4.0)))
		check(frames == want, "stem is exactly one loop long (%d vs %d frames)" % [frames, want])


# ---------------------------------------------------------------------------

func _has_engine() -> bool:
	var ok := ClassDB.class_exists("SongRenderer")
	check(ok, "the MIDI Craft GDExtension is loaded")
	return ok


func _tiny_graph() -> SongGraph:
	var g := SongGraph.new()
	var p := Pattern.new()
	p.id = "root"
	p.name = "Root"
	p.length = 16
	g.patterns["root"] = p
	g.root_id = "root"
	return g


func _pattern(g: SongGraph, pid: String, len: int, items: Array) -> String:
	var p := Pattern.new()
	p.id = pid
	p.name = pid
	p.length = len
	var arr: Array[Dictionary] = []
	for it in items:
		arr.append(Pattern.normalize_item(it))
	p.items = arr
	g.patterns[pid] = p
	return pid

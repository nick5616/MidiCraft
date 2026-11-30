class_name Exporter
## Render and export: the clean handoff to Ableton.
##
##   <song>.mid           Type 1, one track per lane and instrument family
##   patterns/<ore>.mid   every pattern ore on its own, for clip slots
##   stems/<track>.wav    offline render of each track, loop-seamless
##   <song>.world.json    the song graph, loadable back into the game

const SAMPLE_RATE := 48000


static func default_dir(g: SongGraph) -> String:
	var docs := OS.get_system_dir(OS.SYSTEM_DIR_DOCUMENTS)
	if docs.is_empty():
		docs = ProjectSettings.globalize_path("user://")
	var stamp := Time.get_datetime_string_from_system().replace(":", "").replace("T", "-")
	return docs.path_join("MIDI Craft").path_join("%s %s" % [safe_name(g.root_pattern().name), stamp])


static func export_song(g: SongGraph, dir: String, stems := true) -> Dictionary:
	var files: Array[String] = []
	if DirAccess.make_dir_recursive_absolute(dir.path_join("patterns")) != OK:
		return {"ok": false, "error": "Couldn't create %s" % dir}
	var root := g.root_pattern()
	var used := {}
	var main_name := _unique(safe_name(root.name), used)
	if not _write(dir.path_join(main_name + ".mid"), MidiWriter.write(g, root.id), files):
		return {"ok": false, "error": "Couldn't write MIDI"}
	for p in g.patterns.values():
		if p.id != root.id:
			_write(dir.path_join("patterns").path_join(_unique(safe_name(p.name), used) + ".mid"), MidiWriter.write(g, p.id), files)
	_write(dir.path_join(main_name + ".world.json"), g.to_json().to_utf8_buffer(), files)
	if stems and ClassDB.class_exists("SongRenderer"):
		DirAccess.make_dir_recursive_absolute(dir.path_join("stems"))
		for stem in render_stems(g, root.id):
			_write(dir.path_join("stems").path_join(safe_name(stem["name"]) + ".wav"), stem["wav"], files)
	return {"ok": true, "dir": dir, "files": files}


## One WAV per (lane, instrument family), matching the MIDI tracks. Rendered
## over two loops and keeping the second, so tails that ring past the loop end
## wrap to the start exactly as they do in the game.
static func render_stems(g: SongGraph, pid: String) -> Array:
	var p := g.pattern(pid)
	var events := SongCompiler.flatten(g, pid)
	var groups := {}
	for e in events:
		var key := Vector2i(int(e["lane"]), -1 if e["drum"] else int(e["m"]))
		if not groups.has(key):
			groups[key] = []
		groups[key].append(e)
	var loop_frames := int(round(p.length * SAMPLE_RATE * 60.0 / (g.bpm * 4.0)))
	var out: Array = []
	var keys := groups.keys()
	keys.sort_custom(func(a, b): return a.x < b.x if a.x != b.x else a.y < b.y)
	for key in keys:
		var r = ClassDB.instantiate("SongRenderer")
		r.setup(SAMPLE_RATE)
		r.set_tempo(g.bpm)
		r.set_events(SongCompiler.pack(groups[key], p.length), p.length)
		r.play(0.0)
		r.render_pcm(loop_frames, 24) # first loop: only for its tails
		r.poll_note_ons()
		var pcm: PackedByteArray = r.render_pcm(loop_frames, 24)
		var label := "Lane %d %s" % [key.x + 1, "Drums" if key.y < 0 else Materials.INFO[key.y]["name"]]
		out.append({"name": label, "wav": wav(pcm, SAMPLE_RATE, 2, 24)})
	return out


static func wav(pcm: PackedByteArray, rate: int, channels: int, bits: int) -> PackedByteArray:
	var b := PackedByteArray()
	b.resize(44)
	var block := channels * bits / 8
	b.encode_u32(0, 0x46464952) # RIFF
	b.encode_u32(4, 36 + pcm.size())
	b.encode_u32(8, 0x45564157) # WAVE
	b.encode_u32(12, 0x20746d66) # fmt
	b.encode_u32(16, 16)
	b.encode_u16(20, 1)
	b.encode_u16(22, channels)
	b.encode_u32(24, rate)
	b.encode_u32(28, rate * block)
	b.encode_u16(32, block)
	b.encode_u16(34, bits)
	b.encode_u32(36, 0x61746164) # data
	b.encode_u32(40, pcm.size())
	b.append_array(pcm)
	return b


static func safe_name(s: String) -> String:
	var out := ""
	for ch in s:
		if ch.is_valid_identifier() or ch in " -" or (ch >= "0" and ch <= "9"):
			out += ch
	out = out.strip_edges().left(40)
	return out if not out.is_empty() else "pattern"


static func _unique(base: String, used: Dictionary) -> String:
	var s := base
	var i := 2
	while used.has(s.to_lower()):
		s = "%s %d" % [base, i]
		i += 1
	used[s.to_lower()] = true
	return s


static func _write(path: String, data: PackedByteArray, files: Array[String]) -> bool:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_buffer(data)
	f.close()
	files.append(path)
	return true

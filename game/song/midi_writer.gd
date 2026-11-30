class_name MidiWriter
## Standard MIDI File writer, Type 1. Ported from the prototype.
##
## Track 0 carries the song name, tempo and 4/4 time signature. Then one track
## per lane and instrument family, with a General MIDI program change as a
## hint and drums on channel 10. Every track is padded to the full pattern
## length so loops stay aligned when dropped into Ableton.

const PPQ := 96
const TICKS_PER_STEP := 24 # 16th note


static func write(g: SongGraph, pid: String) -> PackedByteArray:
	var p: Pattern = g.pattern(pid)
	if p == null:
		return PackedByteArray()
	return write_events(SongCompiler.flatten(g, pid), p.length, g.bpm, p.name)


static func write_events(events: Array, length_steps: int, bpm: float, title: String) -> PackedByteArray:
	var end_t := length_steps * TICKS_PER_STEP
	var tempo := int(round(60000000.0 / bpm))
	var tracks: Array[PackedByteArray] = []
	tracks.append(_track([
		[0, _meta(0x03, title.to_utf8_buffer())],
		[0, _meta(0x51, PackedByteArray([(tempo >> 16) & 255, (tempo >> 8) & 255, tempo & 255]))],
		[0, _meta(0x58, PackedByteArray([4, 2, 24, 8]))],
	], end_t))

	# Group by lane, then by instrument family, so a bass and a pad that share
	# a lane still land on separate tracks.
	var groups := {}
	for e in events:
		if e["s"] < 0.0 or e["s"] >= length_steps:
			continue
		var key := Vector2i(int(e["lane"]), -1 if e["drum"] else int(e["m"]))
		if not groups.has(key):
			groups[key] = []
		groups[key].append(e)
	var keys := groups.keys()
	keys.sort_custom(func(a, b): return a.x < b.x if a.x != b.x else a.y < b.y)

	var next_ch := 0
	for key in keys:
		var drum: bool = key.y < 0
		var ch := 9
		if not drum:
			ch = next_ch
			next_ch += 1
			if next_ch == 9:
				next_ch = 10
			if next_ch > 15:
				next_ch = 0
		var label := "Lane %d %s" % [key.x + 1, "Drums" if drum else "%s %s" % [Materials.INFO[key.y]["name"], Materials.INFO[key.y]["voice"]]]
		var evs: Array = [[0, _meta(0x03, label.to_utf8_buffer()), 0]]
		if not drum:
			evs.append([0, PackedByteArray([0xC0 | ch, Materials.INFO[key.y]["program"]]), 0])
		for e in groups[key]:
			var pitch := clampi(int(e["p"]), 0, 127)
			var vel := clampi(int(e["v"]), 1, 127)
			var t0 := int(round(e["s"] * TICKS_PER_STEP))
			var t1 := mini(int(round((e["s"] + e["l"]) * TICKS_PER_STEP)), end_t)
			t1 = maxi(t1, t0 + 1)
			evs.append([t0, PackedByteArray([0x90 | ch, pitch, vel]), 2])
			evs.append([t1, PackedByteArray([0x80 | ch, pitch, 0]), 1])
		tracks.append(_track(evs, end_t))

	var out := PackedByteArray()
	out.append_array("MThd".to_ascii_buffer())
	out.append_array(_u32(6))
	out.append_array(PackedByteArray([0, 1]))
	out.append_array(_u16(tracks.size()))
	out.append_array(_u16(PPQ))
	for t in tracks:
		out.append_array(t)
	return out


## events: [tick, bytes, order]; at equal ticks lower order goes first, so a
## note-off always precedes a note-on of the same pitch.
static func _track(events: Array, end_t: int) -> PackedByteArray:
	events.sort_custom(func(a, b): return a[0] < b[0] if a[0] != b[0] else (a[2] if a.size() > 2 else 0) < (b[2] if b.size() > 2 else 0))
	var data := PackedByteArray()
	var last := 0
	for ev in events:
		data.append_array(_vlq(ev[0] - last))
		data.append_array(ev[1])
		last = ev[0]
	data.append_array(_vlq(maxi(0, end_t - last)))
	data.append_array(PackedByteArray([0xFF, 0x2F, 0]))
	var out := PackedByteArray()
	out.append_array("MTrk".to_ascii_buffer())
	out.append_array(_u32(data.size()))
	out.append_array(data)
	return out


static func _meta(type: int, data: PackedByteArray) -> PackedByteArray:
	var b := PackedByteArray([0xFF, type])
	b.append_array(_vlq(data.size()))
	b.append_array(data)
	return b


static func _vlq(n: int) -> PackedByteArray:
	var bytes := [n & 127]
	n >>= 7
	while n > 0:
		bytes.push_front((n & 127) | 128)
		n >>= 7
	return PackedByteArray(bytes)


static func _u32(n: int) -> PackedByteArray:
	return PackedByteArray([(n >> 24) & 255, (n >> 16) & 255, (n >> 8) & 255, n & 255])


static func _u16(n: int) -> PackedByteArray:
	return PackedByteArray([(n >> 8) & 255, n & 255])

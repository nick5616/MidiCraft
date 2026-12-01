class_name MidiReader
## Standard MIDI File reader (Type 0 and 1). Used for the lossless round-trip
## test and as the base of MIDI import.
##
## Returns {ok, format, ppq, bpm, tracks:[{name, program, notes:[{tick, len,
## pitch, vel, ch}], programs: {ch: first program}}], end_tick, first_bpm}
## or {ok:false, error}.


static func parse(bytes: PackedByteArray) -> Dictionary:
	var r := {"pos": 0, "b": bytes}
	if bytes.size() < 14 or _str(r, 4) != "MThd":
		return {"ok": false, "error": "Not a MIDI file"}
	var hlen := _u32(r)
	var format := _u16(r)
	var ntracks := _u16(r)
	var division := _u16(r)
	r["pos"] = 8 + hlen
	if division & 0x8000:
		return {"ok": false, "error": "SMPTE time division isn't supported"}
	var out := {"ok": true, "format": format, "ppq": division, "bpm": 120.0, "tracks": [], "end_tick": 0}
	for ti in ntracks:
		if r["pos"] + 8 > bytes.size():
			break
		var id := _str(r, 4)
		var len := _u32(r)
		var end: int = r["pos"] + len
		if id != "MTrk":
			r["pos"] = end
			continue
		var track := {"name": "", "program": -1, "programs": {}, "notes": []}
		var tick := 0
		var status := 0
		var open := {} # (ch << 8 | pitch) -> Array of [tick, vel]
		while r["pos"] < end:
			tick += _vlq(r)
			var b: int = bytes[r["pos"]]
			if b & 0x80:
				status = b
				r["pos"] += 1
			if status == 0xFF:
				var type: int = bytes[r["pos"]]
				r["pos"] += 1
				var mlen := _vlq(r)
				var data := bytes.slice(r["pos"], r["pos"] + mlen)
				r["pos"] += mlen
				if type == 0x03:
					track["name"] = data.get_string_from_utf8()
				elif type == 0x51 and mlen == 3:
					out["bpm"] = 60000000.0 / float((data[0] << 16) | (data[1] << 8) | data[2])
					if not out.has("first_bpm"):
						out["first_bpm"] = out["bpm"]
				elif type == 0x2F:
					out["end_tick"] = maxi(out["end_tick"], tick)
				status = 0
				continue
			if status == 0xF0 or status == 0xF7:
				r["pos"] += _vlq(r)
				status = 0
				continue
			var kind := status & 0xF0
			var ch := status & 0x0F
			var d1: int = bytes[r["pos"]]
			r["pos"] += 1
			var d2 := 0
			if kind != 0xC0 and kind != 0xD0:
				d2 = bytes[r["pos"]]
				r["pos"] += 1
			var key := (ch << 8) | d1
			if kind == 0x90 and d2 > 0:
				if not open.has(key):
					open[key] = []
				open[key].append([tick, d2])
			elif kind == 0x80 or (kind == 0x90 and d2 == 0):
				if open.has(key) and not open[key].is_empty():
					var on: Array = open[key].pop_front()
					track["notes"].append({"tick": on[0], "len": tick - on[0], "pitch": d1, "vel": on[1], "ch": ch})
			elif kind == 0xC0:
				track["program"] = d1
				if not track["programs"].has(ch):
					track["programs"][ch] = d1
		r["pos"] = end
		track["notes"].sort_custom(func(a, b): return a["tick"] < b["tick"] if a["tick"] != b["tick"] else a["pitch"] < b["pitch"])
		out["tracks"].append(track)
	return out


static func _str(r: Dictionary, n: int) -> String:
	var s: String = r["b"].slice(r["pos"], r["pos"] + n).get_string_from_ascii()
	r["pos"] += n
	return s


static func _u32(r: Dictionary) -> int:
	var b: PackedByteArray = r["b"]
	var p: int = r["pos"]
	r["pos"] += 4
	return (b[p] << 24) | (b[p + 1] << 16) | (b[p + 2] << 8) | b[p + 3]


static func _u16(r: Dictionary) -> int:
	var b: PackedByteArray = r["b"]
	var p: int = r["pos"]
	r["pos"] += 2
	return (b[p] << 8) | b[p + 1]


static func _vlq(r: Dictionary) -> int:
	var b: PackedByteArray = r["b"]
	var n := 0
	while true:
		var c: int = b[r["pos"]]
		r["pos"] += 1
		n = (n << 7) | (c & 127)
		if c & 128 == 0:
			break
	return n

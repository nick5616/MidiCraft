extends SceneTree
## Measures how long the engine takes to render audio under load.
##   godot --headless --path . --script res://tests/bench_audio.gd

func _initialize() -> void:
	for voices_per_step in [4, 16, 64, 160]:
		var r = ClassDB.instantiate("SongRenderer")
		r.setup(48000.0)
		r.set_tempo(100.0)
		var evs: Array = []
		var rng := RandomNumberGenerator.new()
		for s in 128:
			for k in voices_per_step:
				evs.append({"s": float(s), "l": 1.0, "p": rng.randi_range(36, 84), "v": 80, "m": rng.randi_range(0, 5), "lane": 0, "drum": false, "tag": 0})
		r.set_events(SongCompiler.pack(evs, 128.0), 128.0)
		r.play(0.0)
		var t0 := Time.get_ticks_usec()
		var secs := 10.0
		r.render_blocks(int(48000 * secs), PackedInt32Array([256]))
		var dt := (Time.get_ticks_usec() - t0) / 1e6
		r.poll_note_ons()
		print("%3d notes/step: %.2f s to render %.0f s of audio (%.1f%% of one core)" % [voices_per_step, dt, secs, dt / secs * 100.0])
	quit()

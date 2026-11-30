// Godot-facing classes around mc::Engine.
//
//   SongStream    AudioStream played by an AudioStreamPlayer(3D). One per frame
//                 (Loom). Rendered on Godot's audio thread.
//   SongRenderer  The same engine driven by hand, for offline renders (stems,
//                 export) and timing tests.
//
// Packed formats (flat PackedFloat64Array, fixed stride):
//   events   [start, length, pitch, velocity(0..1), material, lane, drum, tag] * n
//   note-ons [sample, step, pitch, velocity, material, lane, tag, drum] * n

#pragma once

#include "engine.h"

#include <godot_cpp/classes/audio_frame.hpp>
#include <godot_cpp/classes/audio_stream.hpp>
#include <godot_cpp/classes/audio_stream_playback.hpp>
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/packed_float64_array.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/packed_vector2_array.hpp>

#include <memory>
#include <vector>

namespace godot {

class SongStream : public AudioStream {
	GDCLASS(SongStream, AudioStream)

	std::shared_ptr<mc::Engine> engine;

protected:
	static void _bind_methods();

public:
	SongStream();

	Ref<AudioStreamPlayback> _instantiate_playback() const override;
	String _get_stream_name() const override { return "MIDI Craft song"; }
	double _get_length() const override { return 0.0; }
	bool _is_monophonic() const override { return true; }

	void set_events(const PackedFloat64Array &events, double loop_length);
	void play(double from_step);
	void stop();
	bool is_playing() const;
	void set_tempo(double bpm);
	double get_tempo() const;
	void set_master_gain(double gain);
	void preview(int material, int pitch, double velocity, double seconds, bool drum);
	double get_playhead(double extra_seconds) const;
	PackedFloat64Array poll_note_ons();
	double get_sample_rate() const;
	int get_active_voices() const;
};

class SongPlayback : public AudioStreamPlayback {
	GDCLASS(SongPlayback, AudioStreamPlayback)

	std::shared_ptr<mc::Engine> engine;
	bool active = false;
	std::vector<float> scratch;

protected:
	static void _bind_methods() {}

public:
	void setup(const std::shared_ptr<mc::Engine> &e);

	void _start(double from_pos) override { active = true; }
	void _stop() override { active = false; }
	bool _is_playing() const override { return active; }
	int32_t _get_loop_count() const override { return 0; }
	double _get_playback_position() const override { return 0.0; }
	void _seek(double position) override {}
	int32_t _mix(AudioFrame *buffer, float rate_scale, int32_t frames) override;
};

class SongRenderer : public RefCounted {
	GDCLASS(SongRenderer, RefCounted)

	std::unique_ptr<mc::Engine> engine;
	std::vector<float> scratch;

protected:
	static void _bind_methods();

public:
	SongRenderer();

	void setup(double sample_rate);
	void set_events(const PackedFloat64Array &events, double loop_length);
	void play(double from_step);
	void stop();
	void set_tempo(double bpm);
	void set_master_gain(double gain);
	// Renders `frames` stereo frames on the calling thread.
	PackedVector2Array render(int frames);
	// Renders `frames` frames as interleaved little-endian PCM (16 or 24 bit),
	// ready to drop into a WAV data chunk.
	PackedByteArray render_pcm(int frames, int bits);
	// Renders `frames` frames in blocks of the given sizes (cycled), returning
	// nothing; used by tests to prove timing is independent of block size.
	void render_blocks(int frames, const PackedInt32Array &block_sizes);
	PackedFloat64Array poll_note_ons();
	double get_playhead() const;
	int64_t get_sample_clock() const;
	double get_sample_rate() const;
};

} // namespace godot

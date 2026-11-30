// MIDI Craft audio engine core.
//
// Pure C++ with no Godot dependency so it can be driven by the Godot audio
// thread (SongStream) and by offline renders and tests (SongRenderer).
//
// Threading model
//   game thread  -> set_events / play / stop / set_tempo / preview / pop_note_on
//   audio thread -> render
// The two talk only through lock-free single-producer/single-consumer rings
// and an atomic pointer swap for the event list. The audio thread never
// allocates or frees memory.
//
// Timing model
//   Every event time is derived from an anchor (sample, step) and the number
//   of samples per step, by multiplication, never by accumulation. That's what
//   keeps a 10-minute loop drift-free, however the host slices the blocks.

#pragma once

#include <array>
#include <atomic>
#include <cstdint>
#include <memory>
#include <vector>

namespace mc {

// Instrument families. Order matches game/song/materials.gd.
enum Material : int32_t {
	MAT_OAK = 0, // modal wood: marimba, bass
	MAT_STONE = 1, // dry percussion
	MAT_HIDE = 2, // membrane drums
	MAT_BRONZE = 3, // FM bells
	MAT_CRYSTAL = 4, // additive glass lead
	MAT_WOOL = 5, // detuned saw pad
	MAT_COUNT = 6,
};

struct Event {
	double start = 0.0; // steps (16th notes) from the start of the loop
	double length = 1.0; // steps
	int32_t pitch = 60; // MIDI note; for drum events a GM drum note
	float velocity = 0.7f; // 0..1
	int32_t material = MAT_OAK;
	int32_t lane = 0;
	int32_t drum = 0; // 1 = General MIDI drum kit voice
	int32_t tag = -1; // opaque id handed back with the note-on (which block to light)
};

struct NoteOn {
	int64_t sample = 0; // absolute sample clock time of the hit
	double step = 0.0; // absolute (monotonic, unwrapped) step of the hit
	int32_t pitch = 0;
	float velocity = 0.0f;
	int32_t material = 0;
	int32_t lane = 0;
	int32_t tag = -1;
	int32_t drum = 0;
};

// Single-producer single-consumer ring. Capacity must be a power of two.
template <typename T, size_t N>
class SpscRing {
	static_assert((N & (N - 1)) == 0, "capacity must be a power of two");
	std::array<T, N> buf{};
	std::atomic<size_t> head{ 0 }; // written by producer
	std::atomic<size_t> tail{ 0 }; // written by consumer

public:
	bool push(const T &v) {
		const size_t h = head.load(std::memory_order_relaxed);
		if (h - tail.load(std::memory_order_acquire) >= N) {
			return false;
		}
		buf[h & (N - 1)] = v;
		head.store(h + 1, std::memory_order_release);
		return true;
	}
	bool pop(T &out) {
		const size_t t = tail.load(std::memory_order_relaxed);
		if (t == head.load(std::memory_order_acquire)) {
			return false;
		}
		out = buf[t & (N - 1)];
		tail.store(t + 1, std::memory_order_release);
		return true;
	}
};

struct EventList {
	std::vector<Event> events; // sorted by start
	double loop_length = 16.0; // steps
};

// Topology-preserving transfer filter (state variable filter).
struct Svf {
	float ic1 = 0, ic2 = 0, g = 0, k = 1, a1 = 0, a2 = 0, a3 = 0;
	void set(float cutoff, float q, float sr);
	// mode: 0 low, 1 band, 2 high
	float process(float x, int mode);
};

struct Voice {
	bool active = false;
	int kind = 0; // material, or 100 + GM note for kit voices
	uint64_t serial = 0; // for oldest-first voice stealing
	int64_t age = 0; // samples since trigger
	int64_t gate = 0; // samples until note-off
	float freq = 440.0f;
	float amp = 0.5f;
	float pan_l = 0.707f, pan_r = 0.707f;
	float env = 0.0f; // main amplitude envelope
	float env2 = 0.0f; // secondary (modulation, click, pitch)
	float env3 = 0.0f; // tertiary (noise, second burst)
	// ADSR for sustaining voices: linear attack, exponential decay and release
	int stage = 0; // 0 attack, 1 decay/sustain, 2 release
	float a_inc = 1.0f, d_mul = 0.999f, s_lvl = 0.0f, r_mul = 0.999f;
	float m2 = 0.999f, m3 = 0.999f; // per-sample decay multipliers for env2 and env3
	bool released = false;
	double phase[6] = { 0, 0, 0, 0, 0, 0 };
	float mode_amp[6] = { 0, 0, 0, 0, 0, 0 };
	float mode_decay[6] = { 0, 0, 0, 0, 0, 0 }; // per-sample multiplier
	float lp1 = 0, lp2 = 0; // one-pole states
	Svf svf;
	Svf svf2;
	uint32_t rng = 1;
};

class Engine {
public:
	explicit Engine(double sample_rate);
	~Engine();

	// ---- game thread -------------------------------------------------------
	void set_events(std::vector<Event> events, double loop_length);
	void play(double from_step);
	void stop();
	void set_tempo(double bpm);
	void set_master_gain(float gain);
	void preview(int material, int pitch, float velocity, double seconds, int drum);
	bool pop_note_on(NoteOn &out);
	// Absolute step position `extra_seconds` after the end of the last mixed
	// block. Pass (time since last mix - output latency) for what is heard now.
	// Returns a negative number when stopped.
	double playhead(double extra_seconds) const;
	bool is_playing() const { return pub_playing.load(std::memory_order_acquire); }
	double tempo() const { return tempo_game; }
	double sample_rate() const { return sr; }
	int64_t sample_clock() const { return pub_clock.load(std::memory_order_acquire); }
	int active_voices() const { return pub_voices.load(std::memory_order_relaxed); }

	// ---- audio thread ------------------------------------------------------
	// Writes interleaved stereo frames (L, R, L, R, ...).
	void render(float *out, int frames);

private:
	struct Cmd {
		enum Type { PLAY, STOP, TEMPO, PREVIEW, GAIN } type = PLAY;
		double a = 0, b = 0;
		int32_t i0 = 0, i1 = 0, i2 = 0;
	};

	double sr;
	double tempo_game = 100.0;

	std::atomic<EventList *> pending{ nullptr };
	SpscRing<EventList *, 64> retired; // audio -> game, freed on the game thread
	SpscRing<Cmd, 1024> cmds; // game -> audio
	SpscRing<NoteOn, 8192> note_ons; // audio -> game

	// published transport state (seqlock)
	mutable std::atomic<uint32_t> pub_seq{ 0 };
	std::atomic<double> pub_step_end{ 0.0 };
	std::atomic<double> pub_sps{ 1.0 };
	std::atomic<bool> pub_playing{ false };
	std::atomic<int64_t> pub_clock{ 0 };
	std::atomic<int> pub_voices{ 0 };

	// ---- audio-thread-only state --------------------------------------------
	EventList *list = nullptr;
	int64_t clock = 0; // absolute sample clock
	bool playing = false;
	double sps = 1.0; // samples per step
	int64_t anchor_sample = 0;
	double anchor_step = 0.0;
	int64_t loop_index = 0;
	size_t ev_index = 0;
	float master = 0.5f;
	uint64_t serial = 0;
	static constexpr int MAX_VOICES = 96;
	Voice voices[MAX_VOICES];

	void free_retired();
	double step_at(int64_t sample) const { return anchor_step + double(sample - anchor_sample) / sps; }
	int64_t sample_at(double step) const;
	void reseek(int64_t at_sample);
	void apply_cmd(const Cmd &c);
	void trigger(int kind, int pitch, float velocity, int64_t gate_samples, int lane, int offset);
	void render_voices(float *out, int from, int to);
	float voice_sample(Voice &v);
	void publish();
};

} // namespace mc

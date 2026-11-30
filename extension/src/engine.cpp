#include "engine.h"

#include <algorithm>
#include <cmath>
#include <cstring>

namespace mc {

namespace {

constexpr double TAU = 6.283185307179586;
constexpr int SINE_SIZE = 4096;
float g_sine[SINE_SIZE + 1];

struct SineInit {
	SineInit() {
		for (int i = 0; i <= SINE_SIZE; i++) {
			g_sine[i] = float(std::sin(TAU * double(i) / SINE_SIZE));
		}
	}
} g_sine_init;

// phase in cycles; any real value
inline float fsin(double phase) {
	double p = phase - std::floor(phase);
	double x = p * SINE_SIZE;
	int i = int(x);
	float f = float(x - i);
	return g_sine[i] + (g_sine[i + 1] - g_sine[i]) * f;
}

inline float t60_mul(double seconds, double sr) {
	if (seconds <= 0.0) {
		return 0.0f;
	}
	return float(std::pow(0.001, 1.0 / (seconds * sr)));
}

inline float noise(uint32_t &s) {
	s ^= s << 13;
	s ^= s >> 17;
	s ^= s << 5;
	return float(int32_t(s)) * (1.0f / 2147483648.0f);
}

inline float poly_blep(double t, double dt) {
	if (t < dt) {
		t /= dt;
		return float(t + t - t * t - 1.0);
	}
	if (t > 1.0 - dt) {
		t = (t - 1.0) / dt;
		return float(t * t + t + t + 1.0);
	}
	return 0.0f;
}

inline float saw(double &phase, double inc) {
	phase += inc;
	phase -= std::floor(phase);
	return float(2.0 * phase - 1.0) - poly_blep(phase, inc);
}

inline float soft_clip(float x) {
	if (x > 3.0f) {
		return 1.0f;
	}
	if (x < -3.0f) {
		return -1.0f;
	}
	return x * (27.0f + x * x) / (27.0f + 9.0f * x * x);
}

inline double midi_hz(double m) {
	return 440.0 * std::pow(2.0, (m - 69.0) / 12.0);
}

} // namespace

// ---------------------------------------------------------------------------
// Svf

void Svf::set(float cutoff, float q, float sr) {
	cutoff = std::min(std::max(cutoff, 20.0f), sr * 0.45f);
	g = float(std::tan(3.141592653589793 * cutoff / sr));
	k = 1.0f / std::max(q, 0.05f);
	a1 = 1.0f / (1.0f + g * (g + k));
	a2 = g * a1;
	a3 = g * a2;
}

float Svf::process(float x, int mode) {
	const float v3 = x - ic2;
	const float v1 = a1 * ic1 + a2 * v3;
	const float v2 = ic2 + a2 * ic1 + a3 * v3;
	ic1 = 2.0f * v1 - ic1;
	ic2 = 2.0f * v2 - ic2;
	if (mode == 0) {
		return v2;
	}
	if (mode == 1) {
		return v1;
	}
	return x - k * v1 - v2;
}

// ---------------------------------------------------------------------------
// Engine: game thread

Engine::Engine(double sample_rate) :
		sr(sample_rate > 0 ? sample_rate : 48000.0) {
	sps = sr * 60.0 / (tempo_game * 4.0);
	pub_sps.store(sps);
}

Engine::~Engine() {
	free_retired();
	delete pending.exchange(nullptr);
	delete list;
}

void Engine::free_retired() {
	EventList *old = nullptr;
	while (retired.pop(old)) {
		delete old;
	}
}

void Engine::set_events(std::vector<Event> events, double loop_length) {
	free_retired();
	auto *l = new EventList();
	l->loop_length = loop_length > 0.0 ? loop_length : 16.0;
	l->events.reserve(events.size());
	for (const Event &e : events) {
		if (e.start >= 0.0 && e.start < l->loop_length) {
			l->events.push_back(e);
		}
	}
	std::stable_sort(l->events.begin(), l->events.end(), [](const Event &a, const Event &b) { return a.start < b.start; });
	// If the audio thread never picked up the previous list, we still own it.
	delete pending.exchange(l, std::memory_order_acq_rel);
}

void Engine::play(double from_step) {
	free_retired();
	Cmd c;
	c.type = Cmd::PLAY;
	c.a = from_step;
	cmds.push(c);
}

void Engine::stop() {
	Cmd c;
	c.type = Cmd::STOP;
	cmds.push(c);
}

void Engine::set_tempo(double bpm) {
	bpm = std::min(std::max(bpm, 20.0), 400.0);
	tempo_game = bpm;
	Cmd c;
	c.type = Cmd::TEMPO;
	c.a = bpm;
	cmds.push(c);
}

void Engine::set_master_gain(float gain) {
	Cmd c;
	c.type = Cmd::GAIN;
	c.a = gain;
	cmds.push(c);
}

void Engine::preview(int material, int pitch, float velocity, double seconds, int drum) {
	Cmd c;
	c.type = Cmd::PREVIEW;
	c.i0 = drum ? 100 + pitch : material;
	c.i1 = pitch;
	c.a = velocity;
	c.b = seconds;
	cmds.push(c);
}

bool Engine::pop_note_on(NoteOn &out) {
	return note_ons.pop(out);
}

double Engine::playhead(double extra_seconds) const {
	for (;;) {
		const uint32_t s0 = pub_seq.load(std::memory_order_acquire);
		if (s0 & 1u) {
			continue;
		}
		const bool p = pub_playing.load(std::memory_order_acquire);
		const double end = pub_step_end.load(std::memory_order_acquire);
		const double s = pub_sps.load(std::memory_order_acquire);
		if (pub_seq.load(std::memory_order_acquire) != s0) {
			continue;
		}
		if (!p) {
			return -1.0;
		}
		return end + extra_seconds * sr / s;
	}
}

// ---------------------------------------------------------------------------
// Engine: audio thread

int64_t Engine::sample_at(double step) const {
	return anchor_sample + int64_t(std::floor((step - anchor_step) * sps + 0.5));
}

void Engine::reseek(int64_t at) {
	loop_index = 0;
	ev_index = 0;
	if (!list || list->events.empty()) {
		return;
	}
	const double L = list->loop_length;
	const double cur = step_at(at);
	loop_index = int64_t(std::floor(cur / L));
	const double pos = cur - double(loop_index) * L;
	const auto &ev = list->events;
	auto it = std::lower_bound(ev.begin(), ev.end(), pos - 1.0, [](const Event &e, double v) { return e.start < v; });
	ev_index = size_t(it - ev.begin());
	while (ev_index < ev.size() && sample_at(double(loop_index) * L + ev[ev_index].start) < at) {
		ev_index++;
	}
	if (ev_index >= ev.size()) {
		ev_index = 0;
		loop_index++;
	}
}

void Engine::apply_cmd(const Cmd &c) {
	switch (c.type) {
		case Cmd::PLAY:
			anchor_sample = clock;
			anchor_step = c.a;
			playing = true;
			reseek(clock);
			break;
		case Cmd::STOP:
			playing = false;
			for (Voice &v : voices) {
				if (v.active && v.gate > 0) {
					v.gate = 1; // release held notes; let tails ring out
				}
			}
			break;
		case Cmd::TEMPO: {
			const double new_sps = sr * 60.0 / (c.a * 4.0);
			if (playing) {
				anchor_step = step_at(clock);
				anchor_sample = clock;
				sps = new_sps;
				reseek(clock);
			} else {
				sps = new_sps;
			}
		} break;
		case Cmd::PREVIEW:
			trigger(c.i0, c.i1, float(c.a), std::max<int64_t>(1, int64_t(c.b * sr)), 0, 0);
			break;
		case Cmd::GAIN:
			master = float(c.a);
			break;
	}
}

void Engine::render(float *out, int frames) {
	EventList *nl = pending.exchange(nullptr, std::memory_order_acq_rel);
	if (nl) {
		if (list && !retired.push(list)) {
			// Retire ring full: the game thread hasn't collected in a long
			// time. Leaking one list beats freeing on the audio thread.
		}
		list = nl;
		if (playing) {
			reseek(clock);
		}
	}
	Cmd c;
	while (cmds.pop(c)) {
		apply_cmd(c);
	}

	std::memset(out, 0, sizeof(float) * size_t(frames) * 2);
	const int64_t block_start = clock;
	const int64_t block_end = clock + frames;
	int pos = 0;

	if (playing && list && !list->events.empty() && list->loop_length > 0.0) {
		const double L = list->loop_length;
		const auto &ev = list->events;
		for (;;) {
			const Event &e = ev[ev_index];
			const double abs_step = double(loop_index) * L + e.start;
			const int64_t s = sample_at(abs_step);
			if (s >= block_end) {
				break;
			}
			const int off = int(std::max<int64_t>(0, s - block_start));
			if (off > pos) {
				render_voices(out, pos, off);
				pos = off;
			}
			const int64_t gate = std::max<int64_t>(1, sample_at(abs_step + e.length) - s);
			trigger(e.drum ? 100 + e.pitch : e.material, e.pitch, e.velocity, gate, e.lane, 0);
			NoteOn n;
			n.sample = s;
			n.step = abs_step;
			n.pitch = e.pitch;
			n.velocity = e.velocity;
			n.material = e.material;
			n.lane = e.lane;
			n.tag = e.tag;
			n.drum = e.drum;
			note_ons.push(n);
			if (++ev_index >= ev.size()) {
				ev_index = 0;
				loop_index++;
			}
		}
	}
	render_voices(out, pos, frames);
	clock = block_end;
	publish();
}

void Engine::publish() {
	int n = 0;
	for (const Voice &v : voices) {
		n += v.active ? 1 : 0;
	}
	pub_seq.fetch_add(1, std::memory_order_acq_rel);
	pub_playing.store(playing, std::memory_order_release);
	pub_step_end.store(playing ? step_at(clock) : -1.0, std::memory_order_release);
	pub_sps.store(sps, std::memory_order_release);
	pub_clock.store(clock, std::memory_order_release);
	pub_seq.fetch_add(1, std::memory_order_acq_rel);
	pub_voices.store(n, std::memory_order_relaxed);
}

// ---------------------------------------------------------------------------
// Voices

void Engine::trigger(int kind, int pitch, float velocity, int64_t gate_samples, int lane, int /*offset*/) {
	Voice *v = nullptr;
	for (Voice &c : voices) {
		if (!c.active) {
			v = &c;
			break;
		}
	}
	if (!v) {
		v = &voices[0];
		for (Voice &c : voices) {
			if (c.serial < v->serial) {
				v = &c;
			}
		}
	}
	const uint32_t seed = v->rng ? v->rng : 1u;
	*v = Voice();
	v->rng = seed * 1664525u + 1013904223u + uint32_t(serial * 2654435761u);
	if (!v->rng) {
		v->rng = 0x9E3779B9u;
	}
	v->active = true;
	v->kind = kind;
	v->serial = ++serial;
	v->gate = gate_samples;
	v->freq = float(midi_hz(pitch));
	const float vel = std::min(std::max(velocity, 0.0f), 1.0f);
	const float pan = 0.5f + float((lane % 5) - 2) * 0.12f;
	v->pan_l = float(std::cos(pan * 1.5707963));
	v->pan_r = float(std::sin(pan * 1.5707963));
	const float f = v->freq;
	const float fsr = float(sr);
	const auto mul = [&](double s) { return t60_mul(s, sr); };

	switch (kind) {
		case MAT_OAK: {
			// marimba-like bar: free-free modes 1 : 3.99 : 10.65
			const double t = std::min(std::max(1.7 - (pitch - 36) * 0.028, 0.35), 1.7);
			const float ratios[3] = { 1.0f, 3.99f, 10.65f };
			const float amps[3] = { 1.0f, 0.35f, 0.12f };
			for (int i = 0; i < 3; i++) {
				const bool ok = f * ratios[i] < fsr * 0.45f;
				v->mode_amp[i] = ok ? amps[i] : 0.0f;
				v->mode_decay[i] = mul(t / (1.0 + i * 2.5));
			}
			v->env2 = 1.0f; // mallet click
			v->m2 = mul(0.012);
			v->svf.set(std::min(f * 6.0f, 6000.0f), 0.8f, fsr);
			v->amp = 0.42f * vel;
		} break;
		case MAT_STONE:
			v->env = 1.0f;
			v->m3 = mul(0.2);
			v->env2 = 1.0f; // pitch drop
			v->m2 = mul(0.06);
			v->env3 = 1.0f; // noise
			v->mode_decay[0] = mul(0.12);
			v->svf.set(std::min(std::max(f * 4.0f, 300.0f), 8000.0f), 1.3f, fsr);
			v->amp = 0.55f * vel;
			break;
		case MAT_HIDE:
			v->env = 1.0f;
			v->m3 = mul(std::min(std::max(0.75 - (pitch - 36) * 0.012, 0.2), 0.75));
			v->env2 = 1.0f;
			v->m2 = mul(0.08);
			v->mode_amp[1] = 0.35f;
			v->mode_amp[2] = 0.2f;
			v->mode_decay[1] = mul(0.22);
			v->mode_decay[2] = mul(0.15);
			v->env3 = 1.0f;
			v->mode_decay[0] = mul(0.025);
			v->svf.set(3200.0f, 1.0f, fsr);
			v->amp = 0.6f * vel;
			break;
		case MAT_BRONZE:
			v->env = 1.0f;
			v->m3 = mul(std::min(std::max(4.0 - (pitch - 48) * 0.05, 1.2), 4.0));
			v->env2 = 1.0f; // FM index
			v->m2 = mul(1.1);
			v->mode_amp[2] = 0.25f; // a fast-fading upper partial
			v->mode_decay[2] = mul(0.6);
			v->mode_decay[3] = std::min(v->m3, mul(1.2)); // damped after note-off
			v->amp = 0.3f * vel;
			break;
		case MAT_CRYSTAL:
			v->a_inc = 1.0f / float(0.004 * sr);
			v->s_lvl = 0.3f;
			v->d_mul = mul(0.9);
			v->r_mul = mul(0.45);
			v->amp = 0.2f * vel;
			break;
		case MAT_WOOL:
			v->a_inc = 1.0f / float(0.22 * sr);
			v->s_lvl = 0.85f;
			v->d_mul = mul(1.4);
			v->r_mul = mul(0.9);
			v->svf.set(std::min(f * 5.0f + 350.0f, 4200.0f), 0.75f, fsr);
			v->svf2.set(std::min(f * 5.0f + 350.0f, 4200.0f), 0.6f, fsr);
			v->amp = 0.12f * vel;
			break;
		default: {
			// General MIDI drum kit
			const int n = kind - 100;
			v->env = 1.0f;
			v->amp = 0.7f * vel;
			switch (n) {
				case 35:
				case 36: // kick
					v->m3 = mul(0.45);
					v->env2 = 1.0f;
					v->m2 = mul(0.12);
					v->env3 = 1.0f;
					v->mode_decay[0] = mul(0.01);
					break;
				case 37: // rim
					v->m3 = mul(0.05);
					v->svf.set(1700.0f, 6.0f, fsr);
					break;
				case 38:
				case 40: // snare
					v->m3 = mul(0.12);
					v->env3 = 1.0f;
					v->mode_decay[0] = mul(0.2);
					v->svf.set(1800.0f, 0.8f, fsr);
					v->amp = 0.6f * vel;
					break;
				case 39: // clap
					v->m3 = mul(0.25);
					v->svf.set(1100.0f, 0.9f, fsr);
					break;
				case 42:
				case 44: // closed hat
					v->m3 = mul(0.06);
					v->svf.set(7500.0f, 0.7f, fsr);
					v->amp = 0.35f * vel;
					break;
				case 46: // open hat
					v->m3 = mul(0.4);
					v->svf.set(7500.0f, 0.7f, fsr);
					v->amp = 0.3f * vel;
					break;
				case 49:
				case 57: // crash
					v->m3 = mul(1.4);
					v->svf.set(4500.0f, 0.5f, fsr);
					v->amp = 0.3f * vel;
					break;
				default: // toms and everything else
					v->m3 = mul(0.35);
					v->env2 = 1.0f;
					v->m2 = mul(0.1);
					break;
			}
		} break;
	}
}

float Engine::voice_sample(Voice &v) {
	const double inv_sr = 1.0 / sr;
	const float f = v.freq;
	if (!v.released && v.gate > 0 && --v.gate == 0) {
		v.released = true;
	}
	v.age++;
	float out = 0.0f;

	switch (v.kind) {
		case MAT_OAK: {
			const float ratios[3] = { 1.0f, 3.99f, 10.65f };
			float sum = 0.0f;
			for (int i = 0; i < 3; i++) {
				v.phase[i] += f * ratios[i] * inv_sr;
				sum += fsin(v.phase[i]) * v.mode_amp[i];
				v.mode_amp[i] *= v.released ? std::min(v.mode_decay[i], 0.9995f) : v.mode_decay[i];
			}
			const float click = v.svf.process(noise(v.rng), 1) * v.env2 * 0.6f;
			v.env2 *= v.m2;
			out = sum + click;
			if (v.mode_amp[0] + v.mode_amp[1] + v.mode_amp[2] < 1e-4f && v.age > 64) {
				v.active = false;
			}
		} break;
		case MAT_STONE: {
			const float glide = 1.0f + 0.6f * v.env2;
			v.env2 *= v.m2;
			v.phase[0] += f * glide * inv_sr;
			const float body = fsin(v.phase[0]) * v.env;
			const float n = v.svf.process(noise(v.rng), 1) * v.env3 * 1.4f;
			v.env *= v.m3;
			v.env3 *= v.mode_decay[0];
			out = body * 0.8f + n;
			if (v.env < 1e-4f && v.env3 < 1e-4f) {
				v.active = false;
			}
		} break;
		case MAT_HIDE: {
			const float glide = 1.0f + 1.0f * v.env2;
			v.env2 *= v.m2;
			v.phase[0] += f * glide * inv_sr;
			v.phase[1] += f * 1.59f * glide * inv_sr;
			v.phase[2] += f * 2.14f * glide * inv_sr;
			float s = fsin(v.phase[0]) * v.env;
			s += fsin(v.phase[1]) * v.mode_amp[1] + fsin(v.phase[2]) * v.mode_amp[2];
			v.mode_amp[1] *= v.mode_decay[1];
			v.mode_amp[2] *= v.mode_decay[2];
			const float click = v.svf.process(noise(v.rng), 1) * v.env3 * 0.5f;
			v.env3 *= v.mode_decay[0];
			v.env *= v.m3;
			out = s + click;
			if (v.env < 1e-4f) {
				v.active = false;
			}
		} break;
		case MAT_BRONZE: {
			v.phase[0] += f * inv_sr;
			v.phase[1] += f * 3.5 * inv_sr;
			v.phase[2] += f * 2.76 * inv_sr;
			const float index = 2.6f * v.env2 + 0.15f;
			v.env2 *= v.m2;
			const float mod = fsin(v.phase[1]) * index;
			float s = fsin(v.phase[0] + mod * 0.15915494f);
			s += fsin(v.phase[2]) * v.mode_amp[2];
			v.mode_amp[2] *= v.mode_decay[2];
			out = s * v.env;
			v.env *= v.released ? v.mode_decay[3] : v.m3;
			if (v.env < 1e-4f) {
				v.active = false;
			}
		} break;
		case MAT_CRYSTAL:
		case MAT_WOOL: {
			// ADSR
			if (v.released && v.stage < 2) {
				v.stage = 2;
			}
			if (v.stage == 0) {
				v.env += v.a_inc;
				if (v.env >= 1.0f) {
					v.env = 1.0f;
					v.stage = 1;
				}
			} else if (v.stage == 1) {
				v.env = v.s_lvl + (v.env - v.s_lvl) * v.d_mul;
			} else {
				v.env *= v.r_mul;
				if (v.env < 1e-4f) {
					v.active = false;
				}
			}
			if (v.kind == MAT_CRYSTAL) {
				const float ratios[5] = { 1.0f, 1.0032f, 2.0f, 3.01f, 4.2f };
				const float amps[5] = { 0.55f, 0.4f, 0.3f, 0.14f, 0.1f };
				float s = 0.0f;
				for (int i = 0; i < 5; i++) {
					if (f * ratios[i] < sr * 0.45) {
						v.phase[i] += f * ratios[i] * inv_sr;
						s += fsin(v.phase[i]) * amps[i];
					}
				}
				out = s * v.env;
			} else {
				const double vib_depth = std::min(1.0, double(v.age) / (0.6 * sr)) * 0.0035;
				v.phase[4] += 5.2 * inv_sr;
				const double fm = f * (1.0 + vib_depth * fsin(v.phase[4]));
				float s = saw(v.phase[0], fm * inv_sr);
				s += saw(v.phase[1], fm * 1.0045 * inv_sr);
				s += saw(v.phase[2], fm * 0.9955 * inv_sr);
				s = v.svf.process(s, 0);
				s = v.svf2.process(s, 0);
				out = s * v.env;
			}
		} break;
		default: {
			const int n = v.kind - 100;
			switch (n) {
				case 35:
				case 36: {
					const float hz = 45.0f + 115.0f * v.env2;
					v.env2 *= v.m2;
					v.phase[0] += hz * inv_sr;
					const float click = noise(v.rng) * v.env3 * 0.25f;
					v.env3 *= v.mode_decay[0];
					out = fsin(v.phase[0]) * v.env + click;
				} break;
				case 37:
					v.phase[0] += 1700.0 * inv_sr;
					out = (v.svf.process(noise(v.rng), 1) * 1.5f + fsin(v.phase[0]) * 0.5f) * v.env;
					break;
				case 38:
				case 40: {
					v.phase[0] += (150.0 + 40.0 * v.env3) * inv_sr;
					const float body = fsin(v.phase[0]) * v.env3 * 0.5f;
					v.env3 *= v.mode_decay[0];
					out = v.svf.process(noise(v.rng), 1) * 1.6f * v.env + body;
				} break;
				case 39: {
					// three quick bursts then a tail
					const double t = double(v.age) * inv_sr;
					float e = v.env;
					if (t < 0.036) {
						const double ph = std::fmod(t, 0.012) / 0.012;
						e = float(1.0 - ph) * 0.9f;
					}
					out = v.svf.process(noise(v.rng), 1) * 1.8f * e;
				} break;
				case 42:
				case 44:
				case 46:
				case 49:
				case 57:
					out = v.svf.process(noise(v.rng), 2) * v.env;
					break;
				default: {
					const float base = n < 45 ? 90.0f : n < 48 ? 115.0f : 175.0f;
					const float hz = base * (1.0f + 0.45f * v.env2);
					v.env2 *= v.m2;
					v.phase[0] += hz * inv_sr;
					out = fsin(v.phase[0]) * v.env;
				} break;
			}
			v.env *= v.m3;
			if (v.env < 1e-4f && v.age > 32) {
				v.active = false;
			}
		} break;
	}
	return out * v.amp;
}

void Engine::render_voices(float *out, int from, int to) {
	if (to <= from) {
		return;
	}
	for (Voice &v : voices) {
		if (!v.active) {
			continue;
		}
		for (int i = from; i < to && v.active; i++) {
			const float s = voice_sample(v);
			out[i * 2] += s * v.pan_l;
			out[i * 2 + 1] += s * v.pan_r;
		}
	}
	const float g = master;
	for (int i = from; i < to; i++) {
		out[i * 2] = soft_clip(out[i * 2] * g);
		out[i * 2 + 1] = soft_clip(out[i * 2 + 1] * g);
	}
}

} // namespace mc

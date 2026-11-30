#include "song_stream.h"

#include <godot_cpp/classes/audio_server.hpp>
#include <godot_cpp/core/class_db.hpp>

#include <algorithm>

using namespace godot;

namespace {

constexpr int EVENT_STRIDE = 8;
constexpr int NOTE_STRIDE = 8;
constexpr int MAX_BLOCK = 4096;

std::vector<mc::Event> unpack_events(const PackedFloat64Array &a) {
	std::vector<mc::Event> out;
	const int64_t n = a.size() / EVENT_STRIDE;
	out.reserve(size_t(n));
	const double *p = a.ptr();
	for (int64_t i = 0; i < n; i++, p += EVENT_STRIDE) {
		mc::Event e;
		e.start = p[0];
		e.length = std::max(p[1], 1e-3);
		e.pitch = int32_t(p[2]);
		e.velocity = float(p[3]);
		e.material = std::min(std::max(int32_t(p[4]), 0), int32_t(mc::MAT_COUNT - 1));
		e.lane = int32_t(p[5]);
		e.drum = p[6] != 0.0 ? 1 : 0;
		e.tag = int32_t(p[7]);
		out.push_back(e);
	}
	return out;
}

PackedFloat64Array drain(mc::Engine &engine) {
	PackedFloat64Array out;
	mc::NoteOn n;
	while (engine.pop_note_on(n)) {
		out.push_back(double(n.sample));
		out.push_back(n.step);
		out.push_back(n.pitch);
		out.push_back(n.velocity);
		out.push_back(n.material);
		out.push_back(n.lane);
		out.push_back(n.tag);
		out.push_back(n.drum);
	}
	return out;
}

double server_mix_rate() {
	AudioServer *as = AudioServer::get_singleton();
	const double r = as ? as->get_mix_rate() : 0.0;
	return r > 0.0 ? r : 48000.0;
}

} // namespace

// ---------------------------------------------------------------------------
// SongStream

SongStream::SongStream() {
	engine = std::make_shared<mc::Engine>(server_mix_rate());
}

Ref<AudioStreamPlayback> SongStream::_instantiate_playback() const {
	Ref<SongPlayback> pb;
	pb.instantiate();
	pb->setup(engine);
	return pb;
}

void SongStream::set_events(const PackedFloat64Array &events, double loop_length) {
	engine->set_events(unpack_events(events), loop_length);
}

void SongStream::play(double from_step) { engine->play(from_step); }
void SongStream::stop() { engine->stop(); }
bool SongStream::is_playing() const { return engine->is_playing(); }
void SongStream::set_tempo(double bpm) { engine->set_tempo(bpm); }
double SongStream::get_tempo() const { return engine->tempo(); }
void SongStream::set_master_gain(double gain) { engine->set_master_gain(float(gain)); }
double SongStream::get_playhead(double extra_seconds) const { return engine->playhead(extra_seconds); }
PackedFloat64Array SongStream::poll_note_ons() { return drain(*engine); }
double SongStream::get_sample_rate() const { return engine->sample_rate(); }
int SongStream::get_active_voices() const { return engine->active_voices(); }

void SongStream::preview(int material, int pitch, double velocity, double seconds, bool drum) {
	engine->preview(material, pitch, float(velocity), seconds, drum ? 1 : 0);
}

void SongStream::_bind_methods() {
	ClassDB::bind_method(D_METHOD("set_events", "events", "loop_length"), &SongStream::set_events);
	ClassDB::bind_method(D_METHOD("play", "from_step"), &SongStream::play, DEFVAL(0.0));
	ClassDB::bind_method(D_METHOD("stop"), &SongStream::stop);
	ClassDB::bind_method(D_METHOD("is_playing"), &SongStream::is_playing);
	ClassDB::bind_method(D_METHOD("set_tempo", "bpm"), &SongStream::set_tempo);
	ClassDB::bind_method(D_METHOD("get_tempo"), &SongStream::get_tempo);
	ClassDB::bind_method(D_METHOD("set_master_gain", "gain"), &SongStream::set_master_gain);
	ClassDB::bind_method(D_METHOD("preview", "material", "pitch", "velocity", "seconds", "drum"), &SongStream::preview, DEFVAL(0.7), DEFVAL(0.3), DEFVAL(false));
	ClassDB::bind_method(D_METHOD("get_playhead", "extra_seconds"), &SongStream::get_playhead, DEFVAL(0.0));
	ClassDB::bind_method(D_METHOD("poll_note_ons"), &SongStream::poll_note_ons);
	ClassDB::bind_method(D_METHOD("get_sample_rate"), &SongStream::get_sample_rate);
	ClassDB::bind_method(D_METHOD("get_active_voices"), &SongStream::get_active_voices);
}

// ---------------------------------------------------------------------------
// SongPlayback

void SongPlayback::setup(const std::shared_ptr<mc::Engine> &e) {
	engine = e;
	scratch.assign(size_t(MAX_BLOCK) * 2, 0.0f);
}

int32_t SongPlayback::_mix(AudioFrame *buffer, float /*rate_scale*/, int32_t frames) {
	if (!engine) {
		for (int i = 0; i < frames; i++) {
			buffer[i] = { 0.0f, 0.0f };
		}
		return frames;
	}
	int done = 0;
	while (done < frames) {
		const int n = std::min(frames - done, MAX_BLOCK);
		engine->render(scratch.data(), n);
		for (int i = 0; i < n; i++) {
			buffer[done + i].left = scratch[size_t(i) * 2];
			buffer[done + i].right = scratch[size_t(i) * 2 + 1];
		}
		done += n;
	}
	return frames;
}

// ---------------------------------------------------------------------------
// SongRenderer

SongRenderer::SongRenderer() {
	setup(48000.0);
}

void SongRenderer::setup(double sample_rate) {
	engine = std::make_unique<mc::Engine>(sample_rate);
	scratch.assign(size_t(MAX_BLOCK) * 2, 0.0f);
}

void SongRenderer::set_events(const PackedFloat64Array &events, double loop_length) {
	engine->set_events(unpack_events(events), loop_length);
}

void SongRenderer::play(double from_step) { engine->play(from_step); }
void SongRenderer::stop() { engine->stop(); }
void SongRenderer::set_tempo(double bpm) { engine->set_tempo(bpm); }
void SongRenderer::set_master_gain(double gain) { engine->set_master_gain(float(gain)); }
PackedFloat64Array SongRenderer::poll_note_ons() { return drain(*engine); }
double SongRenderer::get_playhead() const { return engine->playhead(0.0); }
int64_t SongRenderer::get_sample_clock() const { return engine->sample_clock(); }
double SongRenderer::get_sample_rate() const { return engine->sample_rate(); }

PackedVector2Array SongRenderer::render(int frames) {
	PackedVector2Array out;
	out.resize(std::max(frames, 0));
	Vector2 *w = out.ptrw();
	int done = 0;
	while (done < frames) {
		const int n = std::min(frames - done, MAX_BLOCK);
		engine->render(scratch.data(), n);
		for (int i = 0; i < n; i++) {
			w[done + i] = Vector2(scratch[size_t(i) * 2], scratch[size_t(i) * 2 + 1]);
		}
		done += n;
	}
	return out;
}

PackedByteArray SongRenderer::render_pcm(int frames, int bits) {
	const int bytes = bits == 24 ? 3 : 2;
	PackedByteArray out;
	out.resize(int64_t(std::max(frames, 0)) * 2 * bytes);
	uint8_t *w = out.ptrw();
	int done = 0;
	while (done < frames) {
		const int n = std::min(frames - done, MAX_BLOCK);
		engine->render(scratch.data(), n);
		for (int i = 0; i < n * 2; i++) {
			const float s = std::min(std::max(scratch[size_t(i)], -1.0f), 1.0f);
			if (bytes == 3) {
				const int32_t v = int32_t(s * 8388607.0f);
				*w++ = uint8_t(v & 255);
				*w++ = uint8_t((v >> 8) & 255);
				*w++ = uint8_t((v >> 16) & 255);
			} else {
				const int32_t v = int32_t(s * 32767.0f);
				*w++ = uint8_t(v & 255);
				*w++ = uint8_t((v >> 8) & 255);
			}
		}
		done += n;
	}
	return out;
}

void SongRenderer::render_blocks(int frames, const PackedInt32Array &block_sizes) {
	int done = 0;
	int64_t k = 0;
	while (done < frames) {
		int n = block_sizes.is_empty() ? 512 : block_sizes[k++ % block_sizes.size()];
		n = std::min(std::max(n, 1), std::min(MAX_BLOCK, frames - done));
		engine->render(scratch.data(), n);
		done += n;
	}
}

void SongRenderer::_bind_methods() {
	ClassDB::bind_method(D_METHOD("setup", "sample_rate"), &SongRenderer::setup);
	ClassDB::bind_method(D_METHOD("set_events", "events", "loop_length"), &SongRenderer::set_events);
	ClassDB::bind_method(D_METHOD("play", "from_step"), &SongRenderer::play, DEFVAL(0.0));
	ClassDB::bind_method(D_METHOD("stop"), &SongRenderer::stop);
	ClassDB::bind_method(D_METHOD("set_tempo", "bpm"), &SongRenderer::set_tempo);
	ClassDB::bind_method(D_METHOD("set_master_gain", "gain"), &SongRenderer::set_master_gain);
	ClassDB::bind_method(D_METHOD("render", "frames"), &SongRenderer::render);
	ClassDB::bind_method(D_METHOD("render_pcm", "frames", "bits"), &SongRenderer::render_pcm, DEFVAL(24));
	ClassDB::bind_method(D_METHOD("render_blocks", "frames", "block_sizes"), &SongRenderer::render_blocks);
	ClassDB::bind_method(D_METHOD("poll_note_ons"), &SongRenderer::poll_note_ons);
	ClassDB::bind_method(D_METHOD("get_playhead"), &SongRenderer::get_playhead);
	ClassDB::bind_method(D_METHOD("get_sample_clock"), &SongRenderer::get_sample_clock);
	ClassDB::bind_method(D_METHOD("get_sample_rate"), &SongRenderer::get_sample_rate);
}

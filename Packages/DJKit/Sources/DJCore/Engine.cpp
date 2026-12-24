#include "DJCore.h"

#include "Deck.h"
#include "Sampler.h"

#include <algorithm>
#include <atomic>
#include <cmath>
#include <new>

namespace {

constexpr double kTwoPi = 6.283185307179586;
constexpr double kHalfPi = 1.5707963267948966;
constexpr float kToneAmplitude = 0.25f; // -12 dBFS
constexpr double kSmoothingSeconds = 0.01;
constexpr float kLimiterCeiling = 0.98f;
constexpr double kLimiterReleaseSeconds = 0.1;
constexpr int64_t kMaxTrackFrames = int64_t(1) << 31;

} // namespace

struct DJEngine {
    // Parameters: written by control threads, read by the audio thread.
    std::atomic<double> sampleRate{48000.0};
    std::atomic<float> masterGain{1.0f};
    std::atomic<float> crossfader{0.0f};
    std::atomic<bool> toneEnabled{false};
    std::atomic<float> toneFrequency{440.0f};

    // Meters: written by the audio thread, consumed by control threads.
    std::atomic<float> peak[2] = {{0.0f}, {0.0f}};

    std::atomic<float> samplerGain{1.0f};

    Deck decks[DJ_DECK_COUNT];
    SamplerSlot sampler[DJ_SAMPLER_SLOT_COUNT];

    // Audio-thread-only state.
    float smoothedGain = 1.0f;
    float smoothedToneLevel = 0.0f;
    double tonePhase = 0.0;
    float limiterGain = 1.0f;
    float samplerGainCurrent = 1.0f;

    void render(float *left, float *right, int32_t frameCount) {
        const double rate = sampleRate.load(std::memory_order_relaxed);
        const float targetGain = masterGain.load(std::memory_order_relaxed);
        const float targetTone = toneEnabled.load(std::memory_order_relaxed) ? kToneAmplitude : 0.0f;
        const double phaseStep = kTwoPi * toneFrequency.load(std::memory_order_relaxed) / rate;
        const float smoothing = static_cast<float>(1.0 - std::exp(-1.0 / (kSmoothingSeconds * rate)));
        const float limiterRelease =
            static_cast<float>(1.0 - std::exp(-1.0 / (kLimiterReleaseSeconds * rate)));

        for (Deck &deck : decks) deck.beginBlock();
        for (SamplerSlot &slot : sampler) slot.beginBlock();
        // One gain step per render call is fine for a volume knob.
        samplerGainCurrent = samplerGain.load(std::memory_order_relaxed);
        for (int d = 0; d < DJ_DECK_COUNT; ++d) {
            const int master = decks[d].syncRequest.exchange(-1, std::memory_order_relaxed);
            if (master >= 0 && master < DJ_DECK_COUNT && master != d) {
                decks[d].alignBeatsTo(decks[master]);
            }
        }

        float peakLeft = 0.0f;
        float peakRight = 0.0f;

        for (int32_t offset = 0; offset < frameCount; offset += kChunkFrames) {
            const int count = std::min<int32_t>(kChunkFrames, frameCount - offset);
            float busLeft[kChunkFrames] = {};
            float busRight[kChunkFrames] = {};

            const double fade = (crossfader.load(std::memory_order_relaxed) + 1.0) * 0.5;
            decks[0].renderChunk(busLeft, busRight, count, rate,
                                 static_cast<float>(std::cos(fade * kHalfPi)));
            decks[1].renderChunk(busLeft, busRight, count, rate,
                                 static_cast<float>(std::sin(fade * kHalfPi)));
            for (SamplerSlot &slot : sampler) {
                slot.renderChunk(busLeft, busRight, count, rate, samplerGainCurrent);
            }

            for (int i = 0; i < count; ++i) {
                smoothedGain += (targetGain - smoothedGain) * smoothing;
                smoothedToneLevel += (targetTone - smoothedToneLevel) * smoothing;

                float tone = 0.0f;
                if (smoothedToneLevel > 1.0e-6f) {
                    tone = static_cast<float>(std::sin(tonePhase)) * smoothedToneLevel;
                    tonePhase += phaseStep;
                    if (tonePhase >= kTwoPi) tonePhase -= kTwoPi;
                }

                float l = (busLeft[i] + tone) * smoothedGain;
                float r = (busRight[i] + tone) * smoothedGain;

                // Stereo-linked limiter: instant attack so the ceiling is never
                // exceeded, gradual release. Adds no latency.
                const float level = std::max(std::fabs(l), std::fabs(r));
                const float needed = level > kLimiterCeiling ? kLimiterCeiling / level : 1.0f;
                limiterGain = std::min(needed, limiterGain + (1.0f - limiterGain) * limiterRelease);
                l *= limiterGain;
                r *= limiterGain;

                left[offset + i] = l;
                right[offset + i] = r;
                peakLeft = std::max(peakLeft, std::fabs(l));
                peakRight = std::max(peakRight, std::fabs(r));
            }
        }

        storeMax(peak[0], peakLeft);
        storeMax(peak[1], peakRight);
    }
};

namespace {

Deck *deckAt(DJEngine *engine, int32_t index) {
    return index >= 0 && index < DJ_DECK_COUNT ? &engine->decks[index] : nullptr;
}

SamplerSlot *slotAt(DJEngine *engine, int32_t index) {
    return index >= 0 && index < DJ_SAMPLER_SLOT_COUNT ? &engine->sampler[index] : nullptr;
}

} // namespace

// ---------------------------------------------------------------- Engine

DJEngine *dj_engine_create(double sample_rate) {
    auto *engine = new DJEngine();
    dj_engine_set_sample_rate(engine, sample_rate);
    return engine;
}

void dj_engine_destroy(DJEngine *engine) {
    delete engine;
}

void dj_engine_set_sample_rate(DJEngine *engine, double sample_rate) {
    if (sample_rate > 0.0) engine->sampleRate.store(sample_rate, std::memory_order_relaxed);
}

void dj_engine_render(DJEngine *engine, float *left, float *right, int32_t frame_count) {
    engine->render(left, right, frame_count);
}

void dj_engine_collect_garbage(DJEngine *engine) {
    for (Deck &deck : engine->decks) deck.collectGarbage();
    for (SamplerSlot &slot : engine->sampler) slot.collectGarbage();
}

void dj_engine_set_master_gain(DJEngine *engine, float linear_gain) {
    engine->masterGain.store(std::clamp(linear_gain, 0.0f, 2.0f), std::memory_order_relaxed);
}

float dj_engine_get_master_gain(DJEngine *engine) {
    return engine->masterGain.load(std::memory_order_relaxed);
}

void dj_engine_set_crossfader(DJEngine *engine, float position) {
    engine->crossfader.store(std::clamp(position, -1.0f, 1.0f), std::memory_order_relaxed);
}

void dj_engine_set_test_tone(DJEngine *engine, bool enabled, float frequency_hz) {
    engine->toneFrequency.store(std::clamp(frequency_hz, 20.0f, 20000.0f), std::memory_order_relaxed);
    engine->toneEnabled.store(enabled, std::memory_order_relaxed);
}

float dj_engine_get_peak(DJEngine *engine, int32_t channel) {
    if (channel < 0 || channel > 1) return 0.0f;
    return engine->peak[channel].exchange(0.0f, std::memory_order_relaxed);
}

// ---------------------------------------------------------------- Tracks

DJTrack *dj_track_create(int64_t frame_count, double sample_rate) {
    if (frame_count < 0 || frame_count > kMaxTrackFrames || !(sample_rate > 0.0)) return nullptr;
    auto *track = new (std::nothrow) DJTrack();
    if (track == nullptr) return nullptr;
    const auto length = static_cast<size_t>(frame_count) + DJTrack::kPadBefore + DJTrack::kPadAfter;
    for (auto &channel : track->storage) {
        channel.reset(new (std::nothrow) float[length]());
        if (!channel) {
            delete track;
            return nullptr;
        }
    }
    track->frames = frame_count;
    track->sampleRate = sample_rate;
    return track;
}

float *dj_track_channel(DJTrack *track, int32_t channel) {
    return channel == 0 || channel == 1 ? track->channel(channel) : nullptr;
}

void dj_track_truncate(DJTrack *track, int64_t frame_count) {
    if (frame_count < 0 || frame_count >= track->frames) return;
    // Re-zero what becomes padding so the interpolator reads silence past the end.
    for (int c = 0; c < 2; ++c) {
        std::fill_n(track->channel(c) + frame_count, DJTrack::kPadAfter, 0.0f);
    }
    track->frames = frame_count;
}

void dj_track_destroy(DJTrack *track) {
    delete track;
}

// ---------------------------------------------------------------- Decks

void dj_deck_load(DJEngine *engine, int32_t deck, DJTrack *track) {
    Deck *d = deckAt(engine, deck);
    if (d == nullptr) {
        delete track;
        return;
    }
    if (track == nullptr) track = dj_track_create(0, 44100.0); // empty track = unloaded
    if (track != nullptr) d->load(track);
}

void dj_deck_set_playing(DJEngine *engine, int32_t deck, bool playing) {
    if (Deck *d = deckAt(engine, deck)) d->playing.store(playing, std::memory_order_relaxed);
}

bool dj_deck_is_playing(DJEngine *engine, int32_t deck) {
    Deck *d = deckAt(engine, deck);
    return d != nullptr && d->playing.load(std::memory_order_relaxed);
}

void dj_deck_seek(DJEngine *engine, int32_t deck, double seconds) {
    if (Deck *d = deckAt(engine, deck)) {
        d->pendingSeekSeconds.store(std::max(seconds, 0.0), std::memory_order_relaxed);
    }
}

double dj_deck_get_position(DJEngine *engine, int32_t deck) {
    Deck *d = deckAt(engine, deck);
    return d != nullptr ? d->positionSeconds.load(std::memory_order_relaxed) : 0.0;
}

double dj_deck_get_duration(DJEngine *engine, int32_t deck) {
    Deck *d = deckAt(engine, deck);
    return d != nullptr ? d->durationSeconds.load(std::memory_order_relaxed) : 0.0;
}

void dj_deck_set_tempo(DJEngine *engine, int32_t deck, float ratio) {
    if (Deck *d = deckAt(engine, deck)) {
        d->tempo.store(std::clamp(ratio, 0.5f, 1.5f), std::memory_order_relaxed);
    }
}

void dj_deck_set_key_lock(DJEngine *engine, int32_t deck, bool enabled) {
    if (Deck *d = deckAt(engine, deck)) d->keyLock.store(enabled, std::memory_order_relaxed);
}

void dj_deck_set_beatgrid(DJEngine *engine, int32_t deck, double bpm, double first_beat_seconds) {
    Deck *d = deckAt(engine, deck);
    if (d == nullptr) return;
    d->firstBeatSeconds.store(first_beat_seconds, std::memory_order_relaxed);
    d->beatPeriodSeconds.store(bpm > 0.0 ? 60.0 / bpm : 0.0, std::memory_order_relaxed);
}

void dj_deck_sync_phase(DJEngine *engine, int32_t deck, int32_t master_deck) {
    Deck *d = deckAt(engine, deck);
    if (d == nullptr || deckAt(engine, master_deck) == nullptr || deck == master_deck) return;
    d->syncRequest.store(master_deck, std::memory_order_relaxed);
}

void dj_deck_set_trim(DJEngine *engine, int32_t deck, float linear_gain) {
    if (Deck *d = deckAt(engine, deck)) {
        d->trim.store(std::clamp(linear_gain, 0.0f, 4.0f), std::memory_order_relaxed);
    }
}

void dj_deck_set_fader(DJEngine *engine, int32_t deck, float linear_gain) {
    if (Deck *d = deckAt(engine, deck)) {
        d->fader.store(std::clamp(linear_gain, 0.0f, 1.0f), std::memory_order_relaxed);
    }
}

void dj_deck_set_eq(DJEngine *engine, int32_t deck, int32_t band, float decibels) {
    Deck *d = deckAt(engine, deck);
    if (d == nullptr || band < 0 || band > 2) return;
    d->eqDecibels[band].store(std::clamp(decibels, -26.0f, 6.0f), std::memory_order_relaxed);
}

void dj_deck_set_filter(DJEngine *engine, int32_t deck, float amount) {
    if (Deck *d = deckAt(engine, deck)) {
        d->filterAmount.store(std::clamp(amount, -1.0f, 1.0f), std::memory_order_relaxed);
    }
}

float dj_deck_get_peak(DJEngine *engine, int32_t deck, int32_t channel) {
    Deck *d = deckAt(engine, deck);
    if (d == nullptr || channel < 0 || channel > 1) return 0.0f;
    return d->peak[channel].exchange(0.0f, std::memory_order_relaxed);
}

void dj_deck_set_loop(DJEngine *engine, int32_t deck, double start_seconds, double end_seconds) {
    Deck *d = deckAt(engine, deck);
    if (d == nullptr || !(start_seconds >= 0.0) || !(end_seconds > start_seconds)) return;
    d->loopStartSeconds.store(start_seconds, std::memory_order_relaxed);
    d->loopEndSeconds.store(end_seconds, std::memory_order_relaxed);
    d->loopActive.store(true, std::memory_order_relaxed);
    d->loopEpoch.fetch_add(1, std::memory_order_relaxed);
}

void dj_deck_clear_loop(DJEngine *engine, int32_t deck) {
    if (Deck *d = deckAt(engine, deck)) d->loopActive.store(false, std::memory_order_relaxed);
}

void dj_deck_jump(DJEngine *engine, int32_t deck, double delta_seconds) {
    Deck *d = deckAt(engine, deck);
    if (d != nullptr && std::isfinite(delta_seconds)) atomicAdd(d->pendingJumpSeconds, delta_seconds);
}

void dj_deck_set_slip(DJEngine *engine, int32_t deck, bool enabled) {
    if (Deck *d = deckAt(engine, deck)) d->slip.store(enabled, std::memory_order_relaxed);
}

double dj_deck_get_slip_position(DJEngine *engine, int32_t deck) {
    Deck *d = deckAt(engine, deck);
    return d != nullptr ? d->slipPositionSeconds.load(std::memory_order_relaxed) : -1.0;
}

void dj_deck_set_scratching(DJEngine *engine, int32_t deck, bool scratching) {
    if (Deck *d = deckAt(engine, deck)) d->scratching.store(scratching, std::memory_order_relaxed);
}

void dj_deck_scratch_move(DJEngine *engine, int32_t deck, double delta_seconds) {
    Deck *d = deckAt(engine, deck);
    if (d != nullptr && std::isfinite(delta_seconds)) atomicAdd(d->scratchDeltaSeconds, delta_seconds);
}

void dj_deck_set_fx_type(DJEngine *engine, int32_t deck, int32_t type) {
    Deck *d = deckAt(engine, deck);
    if (d == nullptr || type < DJ_FX_NONE || type >= DJ_FX_COUNT) return;
    d->fx.type.store(type, std::memory_order_relaxed);
}

void dj_deck_set_fx_enabled(DJEngine *engine, int32_t deck, bool enabled) {
    if (Deck *d = deckAt(engine, deck)) d->fx.enabled.store(enabled, std::memory_order_relaxed);
}

void dj_deck_set_fx_amount(DJEngine *engine, int32_t deck, float amount) {
    if (Deck *d = deckAt(engine, deck)) {
        d->fx.amount.store(std::clamp(amount, 0.0f, 1.0f), std::memory_order_relaxed);
    }
}

void dj_deck_set_fx_beats(DJEngine *engine, int32_t deck, float beats) {
    if (Deck *d = deckAt(engine, deck)) {
        d->fx.beats.store(std::clamp(beats, 1.0f / 16.0f, 16.0f), std::memory_order_relaxed);
    }
}

// --------------------------------------------------------------- Sampler

void dj_sampler_load(DJEngine *engine, int32_t slot, DJTrack *sample) {
    SamplerSlot *s = slotAt(engine, slot);
    if (s == nullptr) {
        delete sample;
        return;
    }
    if (sample == nullptr) sample = dj_track_create(0, 44100.0); // empty sample = empty slot
    if (sample != nullptr) s->load(sample);
}

void dj_sampler_trigger(DJEngine *engine, int32_t slot) {
    if (SamplerSlot *s = slotAt(engine, slot)) s->trigger();
}

void dj_sampler_stop(DJEngine *engine, int32_t slot) {
    if (SamplerSlot *s = slotAt(engine, slot)) s->stop();
}

bool dj_sampler_is_playing(DJEngine *engine, int32_t slot) {
    SamplerSlot *s = slotAt(engine, slot);
    return s != nullptr && s->playing.load(std::memory_order_relaxed);
}

void dj_sampler_set_gain(DJEngine *engine, float linear_gain) {
    engine->samplerGain.store(std::clamp(linear_gain, 0.0f, 2.0f), std::memory_order_relaxed);
}

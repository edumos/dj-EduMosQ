#include "DJCore.h"

#include "Biquad.h"
#include "Deck.h"
#include "FFT.h"
#include "Sampler.h"

#include <algorithm>
#include <atomic>
#include <cmath>
#include <memory>
#include <new>
#include <vector>

namespace {

constexpr double kTwoPi = 6.283185307179586;
constexpr double kHalfPi = 1.5707963267948966;
constexpr float kToneAmplitude = 0.25f; // -12 dBFS
constexpr double kSmoothingSeconds = 0.01;
constexpr float kLimiterCeiling = 0.98f;
constexpr double kLimiterReleaseSeconds = 0.1;
constexpr int64_t kMaxTrackFrames = int64_t(1) << 31;
constexpr uint64_t kRecordFrames = uint64_t(1) << 18; // 5.4 s at 48 kHz
constexpr uint64_t kRecordMask = kRecordFrames - 1;

// Master graphic equaliser: one peaking filter per octave.
constexpr double kGraphicFrequencies[DJ_GRAPHIC_EQ_BAND_COUNT] = {
    31.25, 62.5, 125.0, 250.0, 500.0, 1000.0, 2000.0, 4000.0, 8000.0, 16000.0};
constexpr double kGraphicQ = 1.41;
constexpr float kGraphicRange = 12.0f;
// Largest gain change per 64-frame chunk, so moving a slider never clicks.
constexpr float kGraphicStep = 0.25f;
constexpr float kGraphicFlat = 0.01f;
constexpr float kNoiseAmplitude = 0.07f; // about -20 dBFS RMS
constexpr int kMeasureSize = 8192;

} // namespace

struct DJEngine {
    // Parameters: written by control threads, read by the audio thread.
    std::atomic<double> sampleRate{48000.0};
    std::atomic<float> masterGain{1.0f};
    std::atomic<float> crossfader{0.0f};
    std::atomic<bool> toneEnabled{false};
    std::atomic<float> toneFrequency{440.0f};
    std::atomic<bool> noiseEnabled{false};

    // Meters: written by the audio thread, consumed by control threads.
    std::atomic<float> peak[2] = {{0.0f}, {0.0f}};

    std::atomic<float> samplerGain{1.0f};
    std::atomic<float> cueMix{0.0f};
    std::atomic<float> phonesGain{1.0f};
    std::atomic<bool> splitCue{false};
    std::atomic<bool> graphicEnabled{true};
    std::atomic<float> graphicDecibels[DJ_GRAPHIC_EQ_BAND_COUNT] = {};

    // Recording: single-producer (audio thread), single-consumer ring of
    // interleaved stereo frames. The indices only ever grow.
    std::atomic<bool> recording{false};
    std::atomic<uint64_t> recordWritten{0};
    std::atomic<uint64_t> recordRead{0};
    std::atomic<int64_t> recordDropped{0};
    std::unique_ptr<float[]> recordBuffer{new float[2 * kRecordFrames]()};

    Deck decks[DJ_DECK_COUNT];
    SamplerSlot sampler[DJ_SAMPLER_SLOT_COUNT];
    // Spoken announcements, mixed into the headphones only.
    SamplerSlot voice;
    // Sounds that dress a transition, on voices of their own.
    SamplerSlot transition[DJ_TRANSITION_VOICE_COUNT];
    std::atomic<float> transitionGain[DJ_TRANSITION_VOICE_COUNT] = {};

    // Audio-thread-only state.
    float smoothedGain = 1.0f;
    float smoothedToneLevel = 0.0f;
    double tonePhase = 0.0;
    float limiterGain = 1.0f;
    float samplerGainCurrent = 1.0f;
    float phonesLimiterGain = 1.0f;
    float cueMixCurrent = 0.0f;
    float phonesGainCurrent = 1.0f;
    float splitCurrent = 0.0f;
    Biquad graphicFilter[DJ_GRAPHIC_EQ_BAND_COUNT];
    float graphicCurrent[DJ_GRAPHIC_EQ_BAND_COUNT] = {};
    double graphicRate = 0.0;
    float smoothedNoiseLevel = 0.0f;
    uint32_t noiseSeed = 0x9E3779B9u;
    float pink[3] = {0.0f, 0.0f, 0.0f};

    // Pink noise: white noise through Paul Kellett's three-pole filter.
    float nextPink() {
        noiseSeed ^= noiseSeed << 13;
        noiseSeed ^= noiseSeed >> 17;
        noiseSeed ^= noiseSeed << 5;
        const float white = static_cast<float>(noiseSeed) * (2.0f / 4294967296.0f) - 1.0f;
        pink[0] = 0.99765f * pink[0] + white * 0.0990460f;
        pink[1] = 0.96300f * pink[1] + white * 0.2965164f;
        pink[2] = 0.57000f * pink[2] + white * 1.0526913f;
        return pink[0] + pink[1] + pink[2] + white * 0.1848f;
    }

    // Applies the graphic equaliser to one chunk of the master bus. Bands at
    // 0 dB are skipped, so a flat equaliser costs nothing and changes nothing.
    void applyGraphic(float *left, float *right, int count, double rate) {
        const bool enabled = graphicEnabled.load(std::memory_order_relaxed);
        const bool rateChanged = rate != graphicRate;
        graphicRate = rate;
        for (int band = 0; band < DJ_GRAPHIC_EQ_BAND_COUNT; ++band) {
            const float target =
                enabled ? graphicDecibels[band].load(std::memory_order_relaxed) : 0.0f;
            float current = graphicCurrent[band];
            const bool wasFlat = std::fabs(current) < kGraphicFlat;
            if (current != target) {
                current += std::clamp(target - current, -kGraphicStep, kGraphicStep);
            } else if (wasFlat) {
                continue;
            } else if (!rateChanged) {
                graphicFilter[band].process(left, right, count);
                continue;
            }
            graphicCurrent[band] = current;
            if (std::fabs(current) < kGraphicFlat) {
                if (wasFlat) continue;
                // Finish the ramp with the identity filter, then rest.
                graphicCurrent[band] = current = 0.0f;
            }
            if (wasFlat) graphicFilter[band].reset();
            graphicFilter[band].setPeak(kGraphicFrequencies[band], rate, kGraphicQ, current);
            graphicFilter[band].process(left, right, count);
        }
    }

    // `phonesLeft` and `phonesRight` may be null.
    void render(float *left, float *right, float *phonesLeft, float *phonesRight, int32_t frameCount) {
        const double rate = sampleRate.load(std::memory_order_relaxed);
        const float targetGain = masterGain.load(std::memory_order_relaxed);
        const float targetTone = toneEnabled.load(std::memory_order_relaxed) ? kToneAmplitude : 0.0f;
        const float targetNoise = noiseEnabled.load(std::memory_order_relaxed) ? kNoiseAmplitude : 0.0f;
        const double phaseStep = kTwoPi * toneFrequency.load(std::memory_order_relaxed) / rate;
        const float smoothing = static_cast<float>(1.0 - std::exp(-1.0 / (kSmoothingSeconds * rate)));
        const float limiterRelease =
            static_cast<float>(1.0 - std::exp(-1.0 / (kLimiterReleaseSeconds * rate)));

        for (Deck &deck : decks) deck.beginBlock();
        for (SamplerSlot &slot : sampler) slot.beginBlock();
        voice.beginBlock();
        for (SamplerSlot &slot : transition) slot.beginBlock();
        // One gain step per render call is fine for a volume knob.
        samplerGainCurrent = samplerGain.load(std::memory_order_relaxed);
        for (int d = 0; d < DJ_DECK_COUNT; ++d) {
            const int master = decks[d].syncRequest.exchange(-1, std::memory_order_relaxed);
            if (master >= 0 && master < DJ_DECK_COUNT && master != d) {
                decks[d].alignBeatsTo(decks[master]);
            }
        }

        const float cueMixTarget = cueMix.load(std::memory_order_relaxed);
        const float phonesGainTarget = phonesGain.load(std::memory_order_relaxed);
        const float splitTarget = splitCue.load(std::memory_order_relaxed) ? 1.0f : 0.0f;

        const bool record = recording.load(std::memory_order_relaxed);
        uint64_t written = recordWritten.load(std::memory_order_relaxed);
        const uint64_t readSoFar = recordRead.load(std::memory_order_acquire);
        float *recorded = recordBuffer.get();
        int64_t dropped = 0;

        float peakLeft = 0.0f;
        float peakRight = 0.0f;

        for (int32_t offset = 0; offset < frameCount; offset += kChunkFrames) {
            const int count = std::min<int32_t>(kChunkFrames, frameCount - offset);
            float busLeft[kChunkFrames] = {};
            float busRight[kChunkFrames] = {};
            float cueLeft[kChunkFrames] = {};
            float cueRight[kChunkFrames] = {};

            const double fade = (crossfader.load(std::memory_order_relaxed) + 1.0) * 0.5;
            decks[0].renderChunk(busLeft, busRight, cueLeft, cueRight, count, rate,
                                 static_cast<float>(std::cos(fade * kHalfPi)));
            decks[1].renderChunk(busLeft, busRight, cueLeft, cueRight, count, rate,
                                 static_cast<float>(std::sin(fade * kHalfPi)));
            for (SamplerSlot &slot : sampler) {
                slot.renderChunk(busLeft, busRight, count, rate, samplerGainCurrent);
            }
            for (int v = 0; v < DJ_TRANSITION_VOICE_COUNT; ++v) {
                transition[v].renderChunk(busLeft, busRight, count, rate,
                                          transitionGain[v].load(std::memory_order_relaxed));
            }
            applyGraphic(busLeft, busRight, count, rate);
            float voiceLeft[kChunkFrames] = {};
            float voiceRight[kChunkFrames] = {};
            voice.renderChunk(voiceLeft, voiceRight, count, rate, 1.0f);

            for (int i = 0; i < count; ++i) {
                smoothedGain += (targetGain - smoothedGain) * smoothing;
                smoothedToneLevel += (targetTone - smoothedToneLevel) * smoothing;

                float tone = 0.0f;
                if (smoothedToneLevel > 1.0e-6f) {
                    tone = static_cast<float>(std::sin(tonePhase)) * smoothedToneLevel;
                    tonePhase += phaseStep;
                    if (tonePhase >= kTwoPi) tonePhase -= kTwoPi;
                }

                smoothedNoiseLevel += (targetNoise - smoothedNoiseLevel) * smoothing;
                if (smoothedNoiseLevel > 1.0e-6f) tone += nextPink() * smoothedNoiseLevel;

                float l = (busLeft[i] + tone) * smoothedGain;
                float r = (busRight[i] + tone) * smoothedGain;

                // Stereo-linked limiter: instant attack so the ceiling is never
                // exceeded, gradual release. Adds no latency.
                const float level = std::max(std::fabs(l), std::fabs(r));
                const float needed = level > kLimiterCeiling ? kLimiterCeiling / level : 1.0f;
                limiterGain = std::min(needed, limiterGain + (1.0f - limiterGain) * limiterRelease);
                l *= limiterGain;
                r *= limiterGain;

                peakLeft = std::max(peakLeft, std::fabs(l));
                peakRight = std::max(peakRight, std::fabs(r));

                if (record) {
                    if (written - readSoFar < kRecordFrames) {
                        const uint64_t slot = 2 * (written & kRecordMask);
                        recorded[slot] = l;
                        recorded[slot + 1] = r;
                        ++written;
                    } else {
                        ++dropped;
                    }
                }

                // Headphones: pre-listened decks against the master, with
                // their own limiter.
                cueMixCurrent += (cueMixTarget - cueMixCurrent) * smoothing;
                phonesGainCurrent += (phonesGainTarget - phonesGainCurrent) * smoothing;
                float pl = (cueLeft[i] * (1.0f - cueMixCurrent) + l * cueMixCurrent + voiceLeft[i]) *
                           phonesGainCurrent;
                float pr = (cueRight[i] * (1.0f - cueMixCurrent) + r * cueMixCurrent + voiceRight[i]) *
                           phonesGainCurrent;
                const float phonesLevel = std::max(std::fabs(pl), std::fabs(pr));
                const float phonesNeeded =
                    phonesLevel > kLimiterCeiling ? kLimiterCeiling / phonesLevel : 1.0f;
                phonesLimiterGain = std::min(
                    phonesNeeded, phonesLimiterGain + (1.0f - phonesLimiterGain) * limiterRelease);
                pl *= phonesLimiterGain;
                pr *= phonesLimiterGain;
                if (phonesLeft != nullptr && phonesRight != nullptr) {
                    phonesLeft[offset + i] = pl;
                    phonesRight[offset + i] = pr;
                }

                // Split cue: headphone mix on the left, master on the right.
                splitCurrent += (splitTarget - splitCurrent) * smoothing;
                if (splitCurrent > 1.0e-4f) {
                    const float monoPhones = 0.5f * (pl + pr);
                    const float monoMaster = 0.5f * (l + r);
                    l += (monoPhones - l) * splitCurrent;
                    r += (monoMaster - r) * splitCurrent;
                } else {
                    splitCurrent = splitTarget > 0.0f ? splitCurrent : 0.0f;
                }

                left[offset + i] = l;
                right[offset + i] = r;
            }
        }

        if (record) recordWritten.store(written, std::memory_order_release);
        if (dropped > 0) recordDropped.fetch_add(dropped, std::memory_order_relaxed);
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
    engine->render(left, right, nullptr, nullptr, frame_count);
}

void dj_engine_render_with_phones(DJEngine *engine, float *left, float *right, float *phones_left,
                                  float *phones_right, int32_t frame_count) {
    engine->render(left, right, phones_left, phones_right, frame_count);
}

void dj_engine_set_cue_mix(DJEngine *engine, float mix) {
    engine->cueMix.store(std::clamp(mix, 0.0f, 1.0f), std::memory_order_relaxed);
}

void dj_engine_set_phones_gain(DJEngine *engine, float linear_gain) {
    engine->phonesGain.store(std::clamp(linear_gain, 0.0f, 2.0f), std::memory_order_relaxed);
}

void dj_engine_set_split_cue(DJEngine *engine, bool enabled) {
    engine->splitCue.store(enabled, std::memory_order_relaxed);
}

void dj_engine_set_graphic_eq_band(DJEngine *engine, int32_t band, float decibels) {
    if (band < 0 || band >= DJ_GRAPHIC_EQ_BAND_COUNT || !std::isfinite(decibels)) return;
    engine->graphicDecibels[band].store(std::clamp(decibels, -kGraphicRange, kGraphicRange),
                                        std::memory_order_relaxed);
}

void dj_engine_set_graphic_eq_enabled(DJEngine *engine, bool enabled) {
    engine->graphicEnabled.store(enabled, std::memory_order_relaxed);
}

double dj_graphic_eq_frequency(int32_t band) {
    return band >= 0 && band < DJ_GRAPHIC_EQ_BAND_COUNT ? kGraphicFrequencies[band] : 0.0;
}

void dj_engine_set_test_noise(DJEngine *engine, bool enabled) {
    engine->noiseEnabled.store(enabled, std::memory_order_relaxed);
}

bool dj_measure_octave_bands(const float *samples, int64_t sample_count, double sample_rate,
                             float *out_decibels) {
    if (samples == nullptr || out_decibels == nullptr || !(sample_rate > 0.0)) return false;
    // Short recordings get a shorter transform, down to a quarter of a second.
    int size = kMeasureSize;
    while (size > 1024 && sample_count < 2 * size) size /= 2;
    if (sample_count < size || sample_count < static_cast<int64_t>(0.25 * sample_rate)) return false;

    FFT fft(size);
    std::vector<float> magnitudes(size / 2 + 1);
    std::vector<double> power(size / 2 + 1, 0.0);
    int frames = 0;
    for (int64_t start = 0; start + size <= sample_count; start += size / 2) {
        fft.magnitudes(samples + start, samples + start, magnitudes.data());
        for (int k = 0; k <= size / 2; ++k) power[k] += double(magnitudes[k]) * magnitudes[k];
        ++frames;
    }
    const double binWidth = sample_rate / size;
    for (int band = 0; band < DJ_GRAPHIC_EQ_BAND_COUNT; ++band) {
        const double low = kGraphicFrequencies[band] * 0.7071067811865476;
        const double high = std::min(kGraphicFrequencies[band] * 1.4142135623730951, 0.5 * sample_rate);
        const int first = std::max(static_cast<int>(std::ceil(low / binWidth)), 1);
        const int last = std::min(static_cast<int>(std::floor(high / binWidth)), size / 2);
        double sum = 0.0;
        for (int k = first; k <= last; ++k) sum += power[k];
        out_decibels[band] = static_cast<float>(10.0 * std::log10(sum / frames + 1.0e-20));
    }
    return true;
}

void dj_engine_set_recording(DJEngine *engine, bool recording) {
    if (recording && !engine->recording.load(std::memory_order_relaxed)) {
        // Skip what an earlier recording left unread.
        engine->recordRead.store(engine->recordWritten.load(std::memory_order_acquire),
                                 std::memory_order_release);
        engine->recordDropped.store(0, std::memory_order_relaxed);
    }
    engine->recording.store(recording, std::memory_order_relaxed);
}

int32_t dj_engine_read_recording(DJEngine *engine, float *interleaved, int32_t max_frames) {
    if (interleaved == nullptr || max_frames <= 0) return 0;
    const uint64_t read = engine->recordRead.load(std::memory_order_relaxed);
    const uint64_t written = engine->recordWritten.load(std::memory_order_acquire);
    const auto count = static_cast<int32_t>(std::min<uint64_t>(written - read, max_frames));
    const float *recorded = engine->recordBuffer.get();
    for (int32_t i = 0; i < count; ++i) {
        const uint64_t slot = 2 * ((read + i) & kRecordMask);
        interleaved[2 * i] = recorded[slot];
        interleaved[2 * i + 1] = recorded[slot + 1];
    }
    engine->recordRead.store(read + count, std::memory_order_release);
    return count;
}

int64_t dj_engine_recording_dropped_frames(DJEngine *engine) {
    return engine->recordDropped.load(std::memory_order_relaxed);
}

void dj_engine_collect_garbage(DJEngine *engine) {
    for (Deck &deck : engine->decks) deck.collectGarbage();
    for (SamplerSlot &slot : engine->sampler) slot.collectGarbage();
    engine->voice.collectGarbage();
    for (SamplerSlot &slot : engine->transition) slot.collectGarbage();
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

// ----------------------------------------------------------------- Voice

void dj_voice_play(DJEngine *engine, DJTrack *speech) {
    if (speech == nullptr) return;
    engine->voice.load(speech);
    engine->voice.trigger();
}

void dj_voice_stop(DJEngine *engine) {
    engine->voice.stop();
}

bool dj_voice_is_playing(DJEngine *engine) {
    return engine->voice.playing.load(std::memory_order_relaxed);
}

// ----------------------------------------------------- Transition sounds

void dj_transition_play(DJEngine *engine, int32_t voice, DJTrack *sound, float linear_gain) {
    if (sound == nullptr) return;
    if (voice < 0 || voice >= DJ_TRANSITION_VOICE_COUNT) {
        delete sound;
        return;
    }
    engine->transitionGain[voice].store(std::clamp(linear_gain, 0.0f, 2.0f), std::memory_order_relaxed);
    engine->transition[voice].load(sound);
    engine->transition[voice].trigger();
}

void dj_transition_stop(DJEngine *engine) {
    for (SamplerSlot &slot : engine->transition) slot.stop();
}

bool dj_transition_is_playing(DJEngine *engine, int32_t voice) {
    return voice >= 0 && voice < DJ_TRANSITION_VOICE_COUNT &&
           engine->transition[voice].playing.load(std::memory_order_relaxed);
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

DJTrack *dj_track_share(const DJTrack *track) {
    if (track == nullptr) return nullptr;
    auto *twin = new (std::nothrow) DJTrack();
    if (twin == nullptr) return nullptr;
    twin->frames = track->frames;
    twin->sampleRate = track->sampleRate;
    twin->storage[0] = track->storage[0];
    twin->storage[1] = track->storage[1];
    return twin;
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

void dj_deck_adopt_stems(DJEngine *engine, int32_t deck, DJTrack *twin) {
    if (twin == nullptr) return;
    Deck *d = deckAt(engine, deck);
    if (d == nullptr || !twin->hasStems()) {
        delete twin;
        return;
    }
    d->adoptStems(twin);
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

void dj_deck_set_cue(DJEngine *engine, int32_t deck, bool enabled) {
    if (Deck *d = deckAt(engine, deck)) d->cue.store(enabled, std::memory_order_relaxed);
}

void dj_deck_set_stem_gain(DJEngine *engine, int32_t deck, int32_t stem, float linear_gain) {
    Deck *d = deckAt(engine, deck);
    if (d == nullptr || stem < 0 || stem > DJ_STEM_OTHER) return;
    d->stemGain[stem].store(std::clamp(linear_gain, 0.0f, 1.0f), std::memory_order_relaxed);
}

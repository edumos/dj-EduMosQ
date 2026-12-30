// Platform-independent tests for DJCore. Run with Scripts/test-core.sh.
#include "DJCore.h"

#include <cmath>
#include <cstdio>
#include <functional>
#include <string>
#include <vector>

namespace {

constexpr double kRate = 48000.0;
constexpr double kPi = 3.141592653589793;

int failures = 0;
std::string currentTest;

#define CHECK(condition)                                                              \
    do {                                                                              \
        if (!(condition)) {                                                           \
            std::printf("FAIL %s:%d  %s\n", currentTest.c_str(), __LINE__, #condition); \
            ++failures;                                                               \
        }                                                                             \
    } while (0)

#define CHECK_NEAR(actual, expected, tolerance)                                       \
    do {                                                                              \
        const double a_ = (actual), e_ = (expected);                                  \
        if (!(std::fabs(a_ - e_) <= (tolerance))) {                                   \
            std::printf("FAIL %s:%d  %s = %g, expected %g\n", currentTest.c_str(),    \
                        __LINE__, #actual, a_, e_);                                   \
            ++failures;                                                               \
        }                                                                             \
    } while (0)

struct Output {
    std::vector<float> left, right;

    double peak(double lastSeconds) const {
        const size_t count = std::min(left.size(), static_cast<size_t>(lastSeconds * kRate));
        double result = 0.0;
        for (size_t i = left.size() - count; i < left.size(); ++i) {
            result = std::max<double>(result, std::fabs(left[i]));
            result = std::max<double>(result, std::fabs(right[i]));
        }
        return result;
    }

    // Amplitude of a sine, from its RMS, over the last `lastSeconds`.
    double amplitude(double lastSeconds) const {
        const size_t count = static_cast<size_t>(lastSeconds * kRate);
        double sum = 0.0;
        for (size_t i = left.size() - count; i < left.size(); ++i) sum += left[i] * left[i];
        return std::sqrt(2.0 * sum / count);
    }

    // Upward zero crossings per second over the last `lastSeconds`.
    double frequency(double lastSeconds) const {
        const size_t count = static_cast<size_t>(lastSeconds * kRate);
        int crossings = 0;
        for (size_t i = left.size() - count + 1; i < left.size(); ++i) {
            if (left[i - 1] < 0.0f && left[i] >= 0.0f) ++crossings;
        }
        return crossings / lastSeconds;
    }
};

// Amplitude of a sine, from its RMS, between two times of an output.
double amplitudeBetween(const Output &out, double from, double to) {
    const auto first = static_cast<size_t>(from * kRate);
    const auto last = std::min(out.left.size(), static_cast<size_t>(to * kRate));
    double sum = 0.0;
    for (size_t i = first; i < last; ++i) sum += out.left[i] * out.left[i];
    return std::sqrt(2.0 * sum / static_cast<double>(last - first));
}

bool allFinite(const Output &out) {
    for (size_t i = 0; i < out.left.size(); ++i) {
        if (!std::isfinite(out.left[i]) || !std::isfinite(out.right[i])) return false;
    }
    return true;
}

double largestDifference(const Output &a, const Output &b) {
    double result = 0.0;
    for (size_t i = 0; i < std::min(a.left.size(), b.left.size()); ++i) {
        result = std::max<double>(result, std::fabs(a.left[i] - b.left[i]));
    }
    return result;
}

Output render(DJEngine *engine, double seconds, int blockSize = 256) {
    Output out;
    const auto total = static_cast<size_t>(seconds * kRate);
    out.left.assign(total, 9.0f);
    out.right.assign(total, 9.0f);
    for (size_t offset = 0; offset < total; offset += blockSize) {
        const auto count = static_cast<int32_t>(std::min<size_t>(blockSize, total - offset));
        dj_engine_render(engine, out.left.data() + offset, out.right.data() + offset, count);
    }
    return out;
}

DJTrack *makeTrack(double seconds, double rate, const std::function<float(double)> &signal) {
    const auto frames = static_cast<int64_t>(seconds * rate);
    DJTrack *track = dj_track_create(frames, rate);
    float *left = dj_track_channel(track, 0);
    float *right = dj_track_channel(track, 1);
    for (int64_t i = 0; i < frames; ++i) {
        left[i] = right[i] = signal(static_cast<double>(i) / rate);
    }
    return track;
}

std::function<float(double)> sine(double frequency, double amplitude) {
    return [=](double t) { return static_cast<float>(amplitude * std::sin(2.0 * kPi * frequency * t)); };
}

// Engine with a sine loaded on deck 0, crossfader fully on deck 0, playing.
DJEngine *engineWithSine(double frequency, double amplitude = 0.5, double seconds = 4.0,
                         double trackRate = 44100.0) {
    DJEngine *engine = dj_engine_create(kRate);
    dj_engine_set_crossfader(engine, -1.0f);
    dj_deck_load(engine, 0, makeTrack(seconds, trackRate, sine(frequency, amplitude)));
    dj_deck_set_playing(engine, 0, true);
    return engine;
}

double fraction(double x) {
    return x - std::floor(x);
}

// Distance between two phases in [0, 1), going the short way round.
double phaseDistance(double a, double b) {
    const double d = std::fabs(fraction(a) - fraction(b));
    return std::min(d, 1.0 - d);
}

// Kick drum on every beat, quieter hi-hat on the off-beats.
std::function<float(double)> drumLoop(double bpm, double firstBeat) {
    const double period = 60.0 / bpm;
    return [=](double t) {
        if (t < firstBeat) return 0.0f;
        const double sinceKick = fraction((t - firstBeat) / period) * period;
        double sample = 0.8 * std::exp(-sinceKick * 25.0) * std::sin(2.0 * kPi * 60.0 * sinceKick);
        const double sinceHat = sinceKick - period / 2.0;
        if (sinceHat >= 0.0) {
            sample += 0.15 * std::exp(-sinceHat * 150.0) * std::sin(2.0 * kPi * 7919.0 * t) *
                      std::sin(2.0 * kPi * 10007.0 * t);
        }
        return static_cast<float>(sample);
    };
}

// Four triads, two seconds each, looping. Notes are MIDI numbers.
std::function<float(double)> chordLoop(const std::vector<std::vector<int>> &chords) {
    return [=](double t) {
        const auto &chord = chords[static_cast<size_t>(t / 2.0) % chords.size()];
        double sample = 0.0;
        for (const int note : chord) {
            const double hz = 440.0 * std::pow(2.0, (note - 69) / 12.0);
            for (int harmonic = 1; harmonic <= 3; ++harmonic) {
                sample += 0.08 / harmonic * std::sin(2.0 * kPi * hz * harmonic * t);
            }
        }
        return static_cast<float>(sample);
    };
}

std::vector<int> triad(int root, bool minor) {
    return {root, root + (minor ? 3 : 4), root + 7};
}

void test(const char *name, const std::function<void()> &body) {
    currentTest = name;
    body();
}

} // namespace

int main() {
    test("silent by default", [] {
        DJEngine *e = dj_engine_create(kRate);
        CHECK(render(e, 0.1).peak(0.1) == 0.0);
        CHECK(dj_engine_get_peak(e, 0) == 0.0f);
        dj_engine_destroy(e);
    });

    test("test tone level, fade-out and master gain", [] {
        DJEngine *e = dj_engine_create(kRate);
        dj_engine_set_test_tone(e, true, 1000);
        CHECK_NEAR(render(e, 0.5).peak(0.05), 0.25, 0.005);
        dj_engine_set_master_gain(e, 0.5f);
        CHECK_NEAR(render(e, 0.5).peak(0.05), 0.125, 0.005);
        dj_engine_set_test_tone(e, false, 1000);
        CHECK(render(e, 0.5).peak(0.05) < 0.0001);
        dj_engine_set_master_gain(e, 10);
        CHECK(dj_engine_get_master_gain(e) == 2.0f);
        dj_engine_set_master_gain(e, -1);
        CHECK(dj_engine_get_master_gain(e) == 0.0f);
        dj_engine_destroy(e);
    });

    test("master peak resets after read", [] {
        DJEngine *e = dj_engine_create(kRate);
        dj_engine_set_test_tone(e, true, 1000);
        render(e, 0.5);
        CHECK_NEAR(dj_engine_get_peak(e, 0), 0.25, 0.005);
        CHECK(dj_engine_get_peak(e, 0) == 0.0f);
        CHECK_NEAR(dj_engine_get_peak(e, 1), 0.25, 0.005);
        CHECK(dj_engine_get_peak(e, 7) == 0.0f);
        dj_engine_destroy(e);
    });

    test("loaded deck stays silent until played", [] {
        DJEngine *e = dj_engine_create(kRate);
        dj_deck_load(e, 0, makeTrack(2.0, 44100.0, sine(1000, 0.5)));
        CHECK_NEAR(dj_deck_get_duration(e, 0), 2.0, 1e-9);
        CHECK(render(e, 0.2).peak(0.2) == 0.0);
        CHECK(dj_deck_get_position(e, 0) == 0.0);
        CHECK(!dj_deck_is_playing(e, 0));
        dj_engine_destroy(e);
    });

    test("playback resamples to the output rate at the right pitch and level", [] {
        DJEngine *e = engineWithSine(1000);
        const Output out = render(e, 1.0);
        CHECK_NEAR(out.peak(0.2), 0.5, 0.005);
        CHECK_NEAR(out.frequency(0.5), 1000.0, 3.0);
        CHECK_NEAR(dj_deck_get_position(e, 0), 1.0, 0.01);
        CHECK_NEAR(dj_deck_get_peak(e, 0, 0), 0.5, 0.005);
        dj_engine_destroy(e);
    });

    test("resampling keeps the top of the audio band", [] {
        for (const double hz : {5000.0, 10000.0, 15000.0, 18000.0}) {
            DJEngine *e = engineWithSine(hz);
            CHECK_NEAR(render(e, 0.5).amplitude(0.2), 0.5, 0.01);
            dj_engine_destroy(e);
        }
    });

    test("odd block sizes give the same result", [] {
        DJEngine *a = engineWithSine(1000);
        DJEngine *b = engineWithSine(1000);
        const Output x = render(a, 0.5, 256);
        const Output y = render(b, 0.5, 1000);
        double difference = 0.0;
        for (size_t i = 0; i < x.left.size(); ++i) {
            difference = std::max<double>(difference, std::fabs(x.left[i] - y.left[i]));
        }
        CHECK(difference < 1e-6);
        dj_engine_destroy(a);
        dj_engine_destroy(b);
    });

    test("tempo changes speed and pitch", [] {
        DJEngine *e = engineWithSine(1000);
        dj_deck_set_tempo(e, 0, 1.5f);
        const Output out = render(e, 1.0);
        CHECK_NEAR(out.frequency(0.5), 1500.0, 4.0);
        CHECK_NEAR(dj_deck_get_position(e, 0), 1.5, 0.02);
        dj_deck_set_tempo(e, 0, 9.0f); // clamped to 1.5
        render(e, 0.5);
        CHECK_NEAR(dj_deck_get_position(e, 0), 2.25, 0.03);
        dj_engine_destroy(e);
    });

    test("pause fades out and holds position", [] {
        DJEngine *e = engineWithSine(1000);
        render(e, 0.5);
        dj_deck_set_playing(e, 0, false);
        const Output out = render(e, 0.5);
        CHECK(out.peak(0.4) == 0.0);
        const double position = dj_deck_get_position(e, 0);
        CHECK_NEAR(position, 0.5, 0.03);
        render(e, 0.5);
        CHECK(dj_deck_get_position(e, 0) == position);
        dj_engine_destroy(e);
    });

    test("seek moves the playhead without a discontinuity", [] {
        DJEngine *e = engineWithSine(200);
        render(e, 0.5);
        dj_deck_seek(e, 0, 3.0);
        const Output out = render(e, 0.25);
        CHECK_NEAR(dj_deck_get_position(e, 0), 3.25, 0.01);
        // A 200 Hz sine at 0.5 moves at most ~0.013 per sample; a hard cut would jump far more.
        double largestStep = 0.0;
        for (size_t i = 1; i < out.left.size(); ++i) {
            largestStep = std::max<double>(largestStep, std::fabs(out.left[i] - out.left[i - 1]));
        }
        CHECK(largestStep < 0.03);
        dj_deck_seek(e, 0, 999.0); // past the end: clamps and stops
        render(e, 0.1);
        CHECK(!dj_deck_is_playing(e, 0));
        CHECK_NEAR(dj_deck_get_position(e, 0), 4.0, 1e-6);
        dj_engine_destroy(e);
    });

    test("stops by itself at the end of the track", [] {
        DJEngine *e = engineWithSine(1000, 0.5, 0.5);
        const Output out = render(e, 1.0);
        CHECK(!dj_deck_is_playing(e, 0));
        CHECK_NEAR(dj_deck_get_position(e, 0), 0.5, 1e-6);
        CHECK(out.peak(0.4) == 0.0);
        dj_engine_destroy(e);
    });

    test("crossfader and channel fader", [] {
        DJEngine *e = engineWithSine(1000);
        dj_engine_set_crossfader(e, 1.0f);
        CHECK(render(e, 0.5).peak(0.2) < 1e-6);
        dj_engine_set_crossfader(e, 0.0f);
        CHECK_NEAR(render(e, 0.5).peak(0.2), 0.5 * std::sqrt(0.5), 0.005);
        dj_engine_set_crossfader(e, -1.0f);
        dj_deck_set_fader(e, 0, 0.5f);
        CHECK_NEAR(render(e, 0.5).peak(0.2), 0.25, 0.005);
        dj_deck_set_fader(e, 0, 0.0f);
        CHECK(render(e, 0.5).peak(0.2) < 1e-6);
        dj_engine_destroy(e);
    });

    test("both decks mix", [] {
        DJEngine *e = engineWithSine(1000, 0.25);
        dj_engine_set_crossfader(e, 0.0f);
        dj_deck_load(e, 1, makeTrack(4.0, 48000.0, sine(1000, 0.25)));
        dj_deck_set_playing(e, 1, true);
        // Same signal on both decks, each at -3 dB: 2 * 0.25 * 0.7071.
        CHECK_NEAR(render(e, 0.5).peak(0.2), 0.3536, 0.01);
        dj_engine_destroy(e);
    });

    test("trim", [] {
        DJEngine *e = engineWithSine(1000, 0.2);
        dj_deck_set_trim(e, 0, 2.0f);
        CHECK_NEAR(render(e, 0.5).peak(0.2), 0.4, 0.005);
        dj_engine_destroy(e);
    });

    test("EQ bands cut their own range and leave the others", [] {
        struct Case { int band; double cutHz; double keepHz; };
        for (const Case c : {Case{0, 60, 8000}, Case{2, 12000, 60}}) {
            for (const double hz : {c.cutHz, c.keepHz}) {
                DJEngine *e = engineWithSine(hz);
                dj_deck_set_eq(e, 0, c.band, -26.0f);
                const double level = render(e, 1.0).amplitude(0.2);
                if (hz == c.cutHz) {
                    CHECK(level < 0.5 * 0.08); // more than 22 dB down
                } else {
                    CHECK_NEAR(level, 0.5, 0.03);
                }
                dj_engine_destroy(e);
            }
        }
        DJEngine *e = engineWithSine(1000);
        dj_deck_set_eq(e, 0, 1, -26.0f);
        CHECK(render(e, 1.0).amplitude(0.2) < 0.5 * 0.08);
        dj_deck_set_eq(e, 0, 1, 6.0f);
        CHECK_NEAR(render(e, 1.0).peak(0.2), 0.98, 0.005); // +6 dB would be 0.998: limited
        dj_deck_set_eq(e, 0, 1, 0.0f);
        CHECK_NEAR(render(e, 1.0).amplitude(0.2), 0.5, 0.005);
        dj_engine_destroy(e);
    });

    test("filter knob: low-pass to the left, high-pass to the right, off at centre", [] {
        DJEngine *high = engineWithSine(8000);
        dj_deck_set_filter(high, 0, -1.0f);
        CHECK(render(high, 1.0).amplitude(0.2) < 0.001);
        dj_deck_set_filter(high, 0, 1.0f);
        CHECK(render(high, 1.0).amplitude(0.2) > 0.3);
        dj_deck_set_filter(high, 0, 0.0f);
        CHECK_NEAR(render(high, 1.0).amplitude(0.2), 0.5, 0.005);
        dj_engine_destroy(high);

        DJEngine *low = engineWithSine(60);
        dj_deck_set_filter(low, 0, 1.0f);
        CHECK(render(low, 1.0).amplitude(0.2) < 0.001);
        dj_deck_set_filter(low, 0, -1.0f);
        CHECK(render(low, 1.0).amplitude(0.2) > 0.3);
        dj_engine_destroy(low);
    });

    test("limiter keeps the master under full scale", [] {
        DJEngine *e = engineWithSine(1000, 1.0);
        dj_deck_set_trim(e, 0, 4.0f);
        dj_engine_set_master_gain(e, 2.0f);
        const Output out = render(e, 1.0);
        CHECK(out.peak(1.0) <= 0.9801);
        CHECK(out.peak(0.2) > 0.9);
        dj_engine_destroy(e);
    });

    test("reloading and unloading while playing", [] {
        DJEngine *e = engineWithSine(1000);
        render(e, 0.2);
        dj_deck_load(e, 0, makeTrack(1.0, 48000.0, sine(500, 0.3)));
        CHECK(!dj_deck_is_playing(e, 0));
        CHECK_NEAR(dj_deck_get_duration(e, 0), 1.0, 1e-9);
        render(e, 0.2);
        dj_engine_collect_garbage(e);
        dj_deck_set_playing(e, 0, true);
        const Output out = render(e, 0.5);
        CHECK_NEAR(out.peak(0.2), 0.3, 0.005);
        CHECK_NEAR(out.frequency(0.2), 500.0, 5.0);

        // Two loads with no render in between: the first is never adopted.
        dj_deck_load(e, 0, makeTrack(1.0, 48000.0, sine(500, 0.3)));
        dj_deck_load(e, 0, makeTrack(1.0, 48000.0, sine(500, 0.3)));
        render(e, 0.1);

        dj_deck_load(e, 0, nullptr);
        dj_deck_set_playing(e, 0, true);
        CHECK(render(e, 0.2).peak(0.1) == 0.0);
        CHECK(dj_deck_get_duration(e, 0) == 0.0);
        dj_engine_destroy(e);
    });

    test("tempo and first beat detection", [] {
        struct Case { double bpm; double firstBeat; };
        for (const Case c : {Case{128.0, 0.21}, Case{100.0, 0.05}, Case{123.45, 0.30},
                             Case{140.0, 0.0}, Case{174.0, 0.10}, Case{87.0, 0.40}}) {
            DJTrack *track = makeTrack(40.0, 44100.0, drumLoop(c.bpm, c.firstBeat));
            DJAnalysis *analysis = dj_analyze(track);
            double bpm = dj_analysis_bpm(analysis);
            // Half or double time is an acceptable reading at the edges of the range.
            if (std::fabs(bpm * 2.0 - c.bpm) < 0.2) bpm *= 2.0;
            if (std::fabs(bpm / 2.0 - c.bpm) < 0.2) bpm /= 2.0;
            CHECK_NEAR(bpm, c.bpm, 0.06);
            // Compare on the finer of the two grids, so a double-time reading still counts.
            const double period = 60.0 / std::max(c.bpm, dj_analysis_bpm(analysis));
            const double error =
                phaseDistance(dj_analysis_first_beat(analysis) / period, c.firstBeat / period) * period;
            CHECK(error < 0.008);
            CHECK(dj_analysis_first_beat(analysis) >= 0.0);
            CHECK(dj_analysis_first_beat(analysis) < 60.0 / dj_analysis_bpm(analysis));
            dj_analysis_destroy(analysis);
            dj_track_destroy(track);
        }
    });

    test("tempo detection at a 48 kHz file rate", [] {
        DJTrack *track = makeTrack(40.0, 48000.0, drumLoop(126.0, 0.25));
        DJAnalysis *analysis = dj_analyze(track);
        CHECK_NEAR(dj_analysis_bpm(analysis), 126.0, 0.06);
        const double period = 60.0 / 126.0;
        CHECK(phaseDistance(dj_analysis_first_beat(analysis) / period, 0.25 / period) * period < 0.008);
        dj_analysis_destroy(analysis);
        dj_track_destroy(track);
    });

    test("key detection", [] {
        struct Case { int tonic; bool minor; };
        for (const Case c : {Case{60, false}, Case{57, true}, Case{54, true}, Case{63, false},
                             Case{67, false}, Case{62, true}}) {
            // I-IV-V-I, or i-iv-v-i in minor.
            DJTrack *track = makeTrack(32.0, 44100.0,
                                       chordLoop({triad(c.tonic, c.minor), triad(c.tonic + 5, c.minor),
                                                  triad(c.tonic + 7, c.minor), triad(c.tonic, c.minor)}));
            DJAnalysis *analysis = dj_analyze(track);
            CHECK(dj_analysis_key(analysis) == (c.minor ? 12 : 0) + c.tonic % 12);
            dj_analysis_destroy(analysis);
            dj_track_destroy(track);
        }
    });

    test("analysis of silence and of very short tracks", [] {
        DJTrack *silence = makeTrack(20.0, 44100.0, [](double) { return 0.0f; });
        DJAnalysis *analysis = dj_analyze(silence);
        CHECK(dj_analysis_bpm(analysis) == 0.0);
        CHECK(dj_analysis_key(analysis) == -1);
        CHECK(dj_analysis_waveform_columns(analysis) == 3000);
        dj_analysis_destroy(analysis);
        dj_track_destroy(silence);

        DJTrack *blip = makeTrack(0.01, 44100.0, sine(1000, 0.5));
        analysis = dj_analyze(blip);
        CHECK(dj_analysis_bpm(analysis) == 0.0);
        CHECK(dj_analysis_waveform_columns(analysis) == 2);
        dj_analysis_destroy(analysis);
        dj_track_destroy(blip);
    });

    test("waveform separates frequency bands", [] {
        DJTrack *track = makeTrack(2.0, 44100.0, [](double t) {
            return static_cast<float>(std::sin(2.0 * kPi * (t < 1.0 ? 60.0 : 8000.0) * t));
        });
        DJAnalysis *analysis = dj_analyze(track);
        CHECK(dj_analysis_waveform_rate(analysis) == 150.0);
        CHECK(dj_analysis_waveform_columns(analysis) == 300);
        const uint8_t *data = dj_analysis_waveform_data(analysis);
        const uint8_t *bass = data + 75 * 3;
        const uint8_t *treble = data + 225 * 3;
        CHECK(bass[0] > 220 && bass[1] < 90 && bass[2] < 10);
        CHECK(treble[0] < 10 && treble[1] < 90 && treble[2] > 220);
        dj_analysis_destroy(analysis);
        dj_track_destroy(track);
    });

    test("key lock changes tempo without changing pitch", [] {
        for (const float tempo : {1.25f, 1.08f, 0.92f, 0.8f}) {
            DJEngine *e = engineWithSine(1000);
            dj_deck_set_key_lock(e, 0, true);
            dj_deck_set_tempo(e, 0, tempo);
            const Output out = render(e, 2.0);
            CHECK_NEAR(out.frequency(1.0), 1000.0, 6.0);
            CHECK_NEAR(dj_deck_get_position(e, 0), 2.0 * tempo, 0.03);
            // No dips or bumps where segments are joined.
            const size_t window = 480;
            for (size_t start = 24000; start + window <= out.left.size(); start += window) {
                double sum = 0.0;
                for (size_t i = start; i < start + window; ++i) sum += out.left[i] * out.left[i];
                const double level = std::sqrt(2.0 * sum / window);
                if (level < 0.45 || level > 0.55) {
                    CHECK_NEAR(level, 0.5, 0.05);
                    break;
                }
            }
            dj_engine_destroy(e);
        }
    });

    test("key lock at original speed is transparent", [] {
        DJEngine *plain = engineWithSine(1000);
        DJEngine *locked = engineWithSine(1000);
        dj_deck_set_key_lock(locked, 0, true);
        const Output x = render(plain, 1.0);
        const Output y = render(locked, 1.0);
        double difference = 0.0;
        for (size_t i = 0; i < x.left.size(); ++i) {
            difference = std::max<double>(difference, std::fabs(x.left[i] - y.left[i]));
        }
        CHECK(difference < 1e-5);
        dj_engine_destroy(plain);
        dj_engine_destroy(locked);
    });

    test("key lock keeps drums on the beat and survives toggling, seeking and the end", [] {
        DJEngine *e = dj_engine_create(kRate);
        dj_engine_set_crossfader(e, -1.0f);
        dj_deck_load(e, 0, makeTrack(6.0, 44100.0, drumLoop(120.0, 0.0)));
        dj_deck_set_key_lock(e, 0, true);
        dj_deck_set_tempo(e, 0, 1.25f);
        dj_deck_set_playing(e, 0, true);
        const Output out = render(e, 2.0);
        // At 1.25x, 120 BPM kicks land every 0.4 s. Each should be the loudest thing around it.
        for (int beat = 1; beat < 5; ++beat) {
            const auto centre = static_cast<size_t>(beat * 0.4 * kRate);
            size_t loudest = 0;
            double peak = 0.0;
            for (size_t i = centre - 4800; i < centre + 4800; ++i) {
                if (std::fabs(out.left[i]) > peak) {
                    peak = std::fabs(out.left[i]);
                    loudest = i;
                }
            }
            CHECK(peak > 0.4);
            CHECK(std::fabs(static_cast<double>(loudest) - static_cast<double>(centre)) < 0.02 * kRate);
        }
        dj_deck_set_key_lock(e, 0, false);
        render(e, 0.2);
        dj_deck_set_key_lock(e, 0, true);
        dj_deck_seek(e, 0, 5.5);
        render(e, 0.1);
        CHECK_NEAR(dj_deck_get_position(e, 0), 5.625, 0.01);
        render(e, 1.0);
        CHECK(!dj_deck_is_playing(e, 0));
        CHECK_NEAR(dj_deck_get_position(e, 0), 6.0, 1e-6);
        dj_engine_destroy(e);
    });

    test("phase sync lines up the beats of both decks", [] {
        struct Case { double bpm; float tempo; double masterPeriod; double deckPeriod; };
        // Same tempo; then a deck at half the master's tempo (aligns to every second master beat).
        for (const Case c : {Case{120.0, 1.0f, 0.5, 0.5}, Case{60.0, 1.0f, 1.0, 1.0},
                             Case{100.0, 1.2f, 0.5, 0.6}}) {
            DJEngine *e = dj_engine_create(kRate);
            dj_deck_load(e, 0, makeTrack(8.0, 44100.0, sine(300, 0.2)));
            dj_deck_load(e, 1, makeTrack(8.0, 48000.0, sine(500, 0.2)));
            dj_deck_set_beatgrid(e, 0, 120.0, 0.10);
            dj_deck_set_beatgrid(e, 1, c.bpm, 0.33);
            dj_deck_set_tempo(e, 1, c.tempo);
            dj_deck_set_playing(e, 0, true);
            render(e, 0.37);
            dj_deck_set_playing(e, 1, true);
            render(e, 0.9);
            const double before = dj_deck_get_position(e, 1);

            dj_deck_sync_phase(e, 1, 0);
            render(e, 0.25);
            const double master = (dj_deck_get_position(e, 0) - 0.10) / c.masterPeriod;
            const double deck = (dj_deck_get_position(e, 1) - 0.33) / c.deckPeriod;
            CHECK(phaseDistance(master, deck) < 1e-4);
            // It moved by at most half a beat, and stays aligned.
            CHECK(std::fabs(dj_deck_get_position(e, 1) - (before + 0.25 * c.tempo)) <= 0.5 * c.deckPeriod + 1e-3);
            render(e, 2.0);
            CHECK(phaseDistance((dj_deck_get_position(e, 0) - 0.10) / c.masterPeriod,
                                (dj_deck_get_position(e, 1) - 0.33) / c.deckPeriod) < 1e-4);
            dj_engine_destroy(e);
        }

        // Without a beat grid on both decks, nothing moves.
        DJEngine *e = engineWithSine(300);
        dj_deck_load(e, 1, makeTrack(4.0, 44100.0, sine(500, 0.2)));
        dj_deck_set_beatgrid(e, 1, 120.0, 0.0);
        render(e, 0.5);
        dj_deck_sync_phase(e, 0, 1);
        dj_deck_sync_phase(e, 0, 0);
        dj_deck_sync_phase(e, 0, 7);
        render(e, 0.5);
        CHECK_NEAR(dj_deck_get_position(e, 0), 1.0, 0.01);
        dj_engine_destroy(e);
    });

    test("loop repeats a region, releases it and pulls in a playhead that is past it", [] {
        DJEngine *e = engineWithSine(1000, 0.5, 6.0, kRate);
        dj_deck_seek(e, 0, 0.9);
        dj_deck_set_loop(e, 0, 1.0, 1.5);
        const Output looped = render(e, 2.0);
        CHECK_NEAR(dj_deck_get_position(e, 0), 1.4, 0.01);
        CHECK(looped.amplitude(1.0) > 0.47); // only brief dips where it wraps
        CHECK(looped.peak(2.0) < 0.75);
        CHECK(dj_deck_is_playing(e, 0));

        dj_deck_clear_loop(e, 0);
        render(e, 0.5);
        CHECK_NEAR(dj_deck_get_position(e, 0), 1.9, 0.01);

        dj_deck_set_loop(e, 0, 0.5, 0.75); // behind the playhead
        render(e, 0.05);
        CHECK_NEAR(dj_deck_get_position(e, 0), 0.70, 0.01);

        dj_deck_clear_loop(e, 0);
        dj_deck_set_loop(e, 0, 2.0, 2.0005); // too short to be a loop
        dj_deck_seek(e, 0, 1.99);
        render(e, 0.5);
        CHECK_NEAR(dj_deck_get_position(e, 0), 2.49, 0.01);

        // With key lock and a faster tempo the playhead still stays inside.
        dj_deck_set_key_lock(e, 0, true);
        dj_deck_set_tempo(e, 0, 1.25f);
        dj_deck_set_loop(e, 0, 3.0, 3.25);
        dj_deck_seek(e, 0, 3.0);
        const Output stretched = render(e, 1.5);
        const double position = dj_deck_get_position(e, 0);
        CHECK(position >= 3.0 && position < 3.25);
        CHECK(stretched.amplitude(0.5) > 0.4);
        CHECK_NEAR(stretched.frequency(0.5), 1000.0, 15.0);
        dj_engine_destroy(e);
    });

    test("beat jump moves relative to the playhead", [] {
        DJEngine *e = engineWithSine(1000, 0.5, 8.0, kRate);
        render(e, 1.0);
        dj_deck_jump(e, 0, 2.0);
        const Output out = render(e, 0.5);
        CHECK_NEAR(dj_deck_get_position(e, 0), 3.5, 0.001);
        CHECK_NEAR(out.amplitude(0.2), 0.5, 0.01);
        dj_deck_jump(e, 0, -0.5);
        dj_deck_jump(e, 0, -0.5); // requests add up
        render(e, 0.25);
        CHECK_NEAR(dj_deck_get_position(e, 0), 2.75, 0.001);
        dj_deck_jump(e, 0, -100.0);
        render(e, 0.1);
        CHECK_NEAR(dj_deck_get_position(e, 0), 0.1, 0.001);
        dj_deck_jump(e, 0, 100.0);
        render(e, 0.1);
        CHECK(!dj_deck_is_playing(e, 0));
        CHECK_NEAR(dj_deck_get_position(e, 0), 8.0, 1e-6);
        dj_engine_destroy(e);
    });

    test("slip mode continues where the track would have been", [] {
        DJEngine *e = engineWithSine(1000, 0.5, 8.0, kRate);
        dj_deck_set_slip(e, 0, true);
        render(e, 0.5);
        CHECK(dj_deck_get_slip_position(e, 0) == -1.0);
        dj_deck_set_loop(e, 0, 0.25, 0.5);
        render(e, 1.0);
        const double position = dj_deck_get_position(e, 0);
        CHECK(position >= 0.25 && position < 0.5);
        CHECK_NEAR(dj_deck_get_slip_position(e, 0), 1.5, 0.01);
        dj_deck_clear_loop(e, 0);
        const Output out = render(e, 0.25);
        CHECK_NEAR(dj_deck_get_position(e, 0), 1.75, 0.01);
        CHECK(dj_deck_get_slip_position(e, 0) == -1.0);
        CHECK_NEAR(out.amplitude(0.1), 0.5, 0.01);

        // Without slip, leaving the loop just plays on from the loop.
        dj_deck_set_slip(e, 0, false);
        dj_deck_set_loop(e, 0, 2.0, 2.25);
        dj_deck_seek(e, 0, 2.0);
        render(e, 1.1);
        dj_deck_clear_loop(e, 0);
        render(e, 0.4);
        CHECK_NEAR(dj_deck_get_position(e, 0), 2.5, 0.01);
        dj_engine_destroy(e);
    });

    test("scratch follows the hand, forwards and backwards", [] {
        DJEngine *e = dj_engine_create(kRate);
        dj_engine_set_crossfader(e, -1.0f);
        dj_deck_load(e, 0, makeTrack(4.0, kRate, sine(1000, 0.5)));
        dj_deck_seek(e, 0, 1.0);
        CHECK(render(e, 0.1).peak(0.1) == 0.0);

        // Paused deck: the record is heard while it moves and silent when held.
        dj_deck_set_scratching(e, 0, true);
        dj_deck_scratch_move(e, 0, 0.5);
        Output out = render(e, 0.3);
        CHECK_NEAR(dj_deck_get_position(e, 0), 1.5, 0.002);
        CHECK(amplitudeBetween(out, 0.0, 0.1) > 0.2);
        CHECK(out.peak(0.05) < 0.01);
        CHECK(allFinite(out));

        dj_deck_scratch_move(e, 0, -1.0);
        out = render(e, 0.4);
        CHECK_NEAR(dj_deck_get_position(e, 0), 0.5, 0.002);
        CHECK(amplitudeBetween(out, 0.0, 0.1) > 0.2);

        dj_deck_scratch_move(e, 0, -100.0); // stops at the start
        out = render(e, 0.5);
        CHECK_NEAR(dj_deck_get_position(e, 0), 0.0, 0.001);
        CHECK(allFinite(out));
        dj_deck_scratch_move(e, 0, 0.25);
        render(e, 0.3);

        dj_deck_set_scratching(e, 0, false);
        out = render(e, 0.2);
        CHECK(out.peak(0.1) < 0.001);
        CHECK(!dj_deck_is_playing(e, 0));
        CHECK_NEAR(dj_deck_get_position(e, 0), 0.25, 0.002);

        // Playing deck: holding stops it, letting go resumes at full speed.
        dj_deck_set_playing(e, 0, true);
        render(e, 0.25);
        dj_deck_set_scratching(e, 0, true);
        out = render(e, 0.5);
        CHECK_NEAR(dj_deck_get_position(e, 0), 0.5, 0.003);
        CHECK(out.peak(0.05) < 0.01);
        dj_deck_set_scratching(e, 0, false);
        out = render(e, 0.5);
        CHECK_NEAR(dj_deck_get_position(e, 0), 1.0, 0.01);
        CHECK_NEAR(out.frequency(0.25), 1000.0, 5.0);
        CHECK_NEAR(out.amplitude(0.25), 0.5, 0.01);

        // With slip the track carries on underneath the scratch.
        dj_deck_set_slip(e, 0, true);
        dj_deck_set_scratching(e, 0, true);
        dj_deck_scratch_move(e, 0, -0.2);
        render(e, 0.5);
        CHECK_NEAR(dj_deck_get_slip_position(e, 0), 1.5, 0.01);
        dj_deck_set_scratching(e, 0, false);
        render(e, 0.1);
        CHECK_NEAR(dj_deck_get_position(e, 0), 1.6, 0.01);

        // Key lock is bypassed while scratching and comes back afterwards.
        dj_deck_set_slip(e, 0, false);
        dj_deck_set_key_lock(e, 0, true);
        dj_deck_set_tempo(e, 0, 1.2f);
        dj_deck_set_scratching(e, 0, true);
        dj_deck_scratch_move(e, 0, 0.3);
        CHECK(allFinite(render(e, 0.3)));
        dj_deck_set_scratching(e, 0, false);
        out = render(e, 0.5);
        CHECK_NEAR(out.frequency(0.25), 1000.0, 15.0);
        dj_engine_destroy(e);
    });

    test("echo repeats in time and rings out after switch-off", [] {
        const auto burst = [](double t) {
            return t < 0.1 ? static_cast<float>(0.5 * std::sin(2.0 * kPi * 1000.0 * t)) : 0.0f;
        };
        const auto start = [&](bool withGrid) {
            DJEngine *e = dj_engine_create(kRate);
            dj_engine_set_crossfader(e, -1.0f);
            dj_deck_load(e, 0, makeTrack(4.0, kRate, burst));
            if (withGrid) dj_deck_set_beatgrid(e, 0, 150.0, 0.0);
            dj_deck_set_fx_type(e, 0, DJ_FX_ECHO);
            dj_deck_set_fx_amount(e, 0, 0.5f);
            dj_deck_set_playing(e, 0, true);
            return e;
        };

        DJEngine *e = start(false); // effect off: nothing repeats
        Output out = render(e, 2.0);
        CHECK(amplitudeBetween(out, 0.2, 2.0) < 1e-4);
        dj_engine_destroy(e);

        e = start(false); // no grid: one beat is half a second
        dj_deck_set_fx_enabled(e, 0, true);
        out = render(e, 2.0);
        CHECK_NEAR(amplitudeBetween(out, 0.02, 0.08), 0.5, 0.01);
        CHECK(amplitudeBetween(out, 0.2, 0.45) < 1e-4);
        CHECK_NEAR(amplitudeBetween(out, 0.52, 0.58), 0.25, 0.01);
        CHECK_NEAR(amplitudeBetween(out, 1.02, 1.08), 0.25 * 0.525, 0.01);
        dj_engine_destroy(e);

        e = start(true); // 150 BPM, half a beat = 0.2 s
        dj_deck_set_fx_beats(e, 0, 0.5f);
        dj_deck_set_fx_enabled(e, 0, true);
        out = render(e, 0.2);
        dj_deck_set_fx_enabled(e, 0, false); // echo out
        out = render(e, 1.0);
        CHECK_NEAR(amplitudeBetween(out, 0.02, 0.08), 0.25, 0.01);
        CHECK_NEAR(amplitudeBetween(out, 0.22, 0.28), 0.25 * 0.525, 0.01);
        // Once it has rung out, switching it on again brings back nothing old.
        render(e, 13.0);
        dj_deck_set_fx_enabled(e, 0, true);
        CHECK(render(e, 1.0).peak(1.0) < 1e-6);
        dj_engine_destroy(e);
    });

    test("reverb leaves a decaying tail", [] {
        DJEngine *e = dj_engine_create(kRate);
        dj_engine_set_crossfader(e, -1.0f);
        dj_deck_load(e, 0, makeTrack(8.0, kRate, [](double t) {
            return t < 0.1 ? static_cast<float>(0.5 * std::sin(2.0 * kPi * 1000.0 * t)) : 0.0f;
        }));
        dj_deck_set_fx_type(e, 0, DJ_FX_REVERB);
        dj_deck_set_fx_amount(e, 0, 1.0f);
        dj_deck_set_fx_enabled(e, 0, true);
        dj_deck_set_playing(e, 0, true);
        const Output out = render(e, 6.0);
        const double early = amplitudeBetween(out, 0.15, 0.4);
        CHECK(allFinite(out));
        CHECK(out.peak(6.0) < 1.0);
        CHECK(early > 0.01);
        CHECK(amplitudeBetween(out, 2.0, 2.3) < early * 0.3);
        CHECK(amplitudeBetween(out, 5.5, 6.0) < early * 0.01);
        dj_engine_destroy(e);
    });

    test("flanger, phaser, gate and crusher change the sound and bypass cleanly", [] {
        const auto start = [] {
            DJEngine *e = engineWithSine(440, 0.5, 6.0, kRate);
            dj_deck_set_beatgrid(e, 0, 120.0, 0.0);
            return e;
        };
        DJEngine *dryEngine = start();
        const Output dry = render(dryEngine, 2.0);
        dj_engine_destroy(dryEngine);

        for (const int type : {DJ_FX_FLANGER, DJ_FX_PHASER, DJ_FX_GATE, DJ_FX_CRUSH}) {
            currentTest = "effect type " + std::to_string(type);
            DJEngine *e = start();
            dj_deck_set_fx_type(e, 0, type);
            dj_deck_set_fx_amount(e, 0, 1.0f);
            dj_deck_set_fx_beats(e, 0, 1.0f);
            dj_deck_set_fx_enabled(e, 0, true);
            const Output wet = render(e, 2.0);
            CHECK(allFinite(wet));
            CHECK(wet.peak(2.0) < 0.98 + 1e-6);
            CHECK(wet.peak(2.0) > 0.2);
            CHECK(largestDifference(wet, dry) > 0.05);
            if (type == DJ_FX_GATE) { // open on the beat, closed on the off-beat
                CHECK_NEAR(amplitudeBetween(wet, 1.05, 1.2), 0.5, 0.01);
                CHECK(amplitudeBetween(wet, 1.3, 1.45) < 0.01);
            }
            dj_deck_set_fx_enabled(e, 0, false);
            const Output off = render(e, 1.0);
            CHECK_NEAR(off.amplitude(0.25), 0.5, 0.005);
            CHECK_NEAR(off.frequency(0.25), 440.0, 4.0);
            dj_engine_destroy(e);
        }

        currentTest = "effect type none";
        DJEngine *e = start();
        dj_deck_set_fx_type(e, 0, DJ_FX_NONE);
        dj_deck_set_fx_enabled(e, 0, true);
        CHECK(largestDifference(render(e, 2.0), dry) == 0.0);
        dj_deck_set_fx_type(e, 0, 99); // ignored
        dj_engine_destroy(e);
    });

    test("stems separated after loading are adopted without moving the playhead", [] {
        DJEngine *e = dj_engine_create(kRate);
        DJTrack *track = makeTrack(4.0, 44100.0, sine(440, 0.5));
        DJTrack *twin = dj_track_share(track);
        CHECK(twin != nullptr);
        CHECK(dj_track_get_frame_count(twin) == dj_track_get_frame_count(track));
        CHECK(dj_track_channel(twin, 0) == dj_track_channel(track, 0));
        dj_deck_load(e, 0, track);
        dj_deck_set_playing(e, 0, true);
        render(e, 1.0);
        // Muting the drums does nothing while there are no stems.
        dj_deck_set_stem_gain(e, 0, DJ_STEM_DRUMS, 0.0f);
        dj_deck_set_stem_gain(e, 0, DJ_STEM_MELODY, 0.0f);
        dj_deck_set_stem_gain(e, 0, DJ_STEM_BASS, 0.0f);
        dj_deck_set_stem_gain(e, 0, DJ_STEM_VOCALS, 0.0f);
        dj_deck_set_stem_gain(e, 0, DJ_STEM_OTHER, 0.0f);
        CHECK(render(e, 0.5).peak(0.25) > 0.3);

        CHECK(dj_track_separate_stems(twin));
        const double before = dj_deck_get_position(e, 0);
        dj_deck_adopt_stems(e, 0, twin);
        render(e, 0.5);
        const double after = dj_deck_get_position(e, 0);
        CHECK_NEAR(after - before, 0.5, 0.02);
        // Now every part can be taken away.
        CHECK(render(e, 0.5).peak(0.25) < 0.05);

        // A twin of a track that has left the deck is not adopted.
        DJTrack *second = makeTrack(2.0, 44100.0, sine(440, 0.5));
        DJTrack *late = dj_track_share(second);
        CHECK(dj_track_separate_stems(late));
        dj_deck_load(e, 0, second);
        DJTrack *third = makeTrack(2.0, 44100.0, sine(880, 0.5));
        dj_deck_load(e, 0, third);
        render(e, 0.1);
        dj_deck_adopt_stems(e, 0, late);
        dj_deck_set_playing(e, 0, true);
        render(e, 0.3);
        CHECK(render(e, 0.3).peak(0.15) > 0.3);
        dj_engine_collect_garbage(e);
        dj_engine_destroy(e);
    });

    test("transition sounds have the length asked for and play on their own voices", [] {
        CHECK(dj_sample_create_transition(DJ_TRANSITION_SOUND_COUNT, 1.0) == nullptr);
        CHECK(dj_sample_create_transition(-1, 1.0) == nullptr);
        CHECK(dj_sample_create_transition(0, 0.0) == nullptr);
        for (int kind = 0; kind < DJ_TRANSITION_SOUND_COUNT; ++kind) {
            DJTrack *sound = dj_sample_create_transition(kind, 1.5);
            CHECK(sound != nullptr);
            CHECK(dj_track_get_frame_count(sound) == static_cast<int64_t>(1.5 * 44100.0));
            const float *samples = dj_track_channel(sound, 0);
            const int64_t frames = dj_track_get_frame_count(sound);
            float peak = 0.0f, early = 0.0f, late = 0.0f;
            for (int64_t i = 0; i < frames; ++i) {
                const float level = std::fabs(samples[i]);
                peak = std::max(peak, level);
                if (i < frames / 4) early = std::max(early, level);
                if (i >= frames * 3 / 4) late = std::max(late, level);
            }
            CHECK(peak > 0.2f);
            CHECK(peak <= 1.0f);
            // The riser and the swell grow; the impact and the downlifter die away.
            if (kind == 0 || kind == 3) CHECK(late > 3.0f * early);
            if (kind == 1 || kind == 2) CHECK(early > 3.0f * late);
            dj_track_destroy(sound);
        }
        // Lengths out of range are brought into it.
        DJTrack *tiny = dj_sample_create_transition(0, 0.01);
        CHECK(dj_track_get_frame_count(tiny) == static_cast<int64_t>(0.25 * 44100.0));
        dj_track_destroy(tiny);

        DJEngine *e = dj_engine_create(kRate);
        CHECK(render(e, 0.1).peak(0.1) == 0.0);
        dj_transition_play(e, 0, makeTrack(0.2, 44100.0, sine(1000, 0.5)), 1.0f);
        CHECK(dj_transition_is_playing(e, 0));
        CHECK(!dj_transition_is_playing(e, 1));
        CHECK_NEAR(render(e, 0.1).amplitude(0.05), 0.5, 0.01);
        render(e, 0.3);
        CHECK(!dj_transition_is_playing(e, 0));

        // Two voices at once, each at its own level; the pads are not touched.
        dj_transition_play(e, 0, makeTrack(0.2, 44100.0, sine(1000, 0.5)), 0.5f);
        dj_transition_play(e, 1, makeTrack(0.2, 44100.0, sine(1000, 0.5)), 0.5f);
        CHECK(!dj_sampler_is_playing(e, 0));
        CHECK_NEAR(render(e, 0.1).amplitude(0.05), 0.5, 0.01);
        dj_transition_stop(e);
        render(e, 0.05);
        CHECK(!dj_transition_is_playing(e, 0));
        CHECK(!dj_transition_is_playing(e, 1));
        CHECK(render(e, 0.1).peak(0.05) == 0.0);

        dj_transition_play(e, 5, makeTrack(0.1, 44100.0, sine(100, 0.1)), 1.0f); // no such voice
        dj_transition_play(e, 0, nullptr, 1.0f);
        CHECK(!dj_transition_is_playing(e, 5));
        dj_engine_destroy(e);
    });

    test("sampler plays one-shots over the mix", [] {
        DJEngine *e = dj_engine_create(kRate);
        dj_sampler_load(e, 0, makeTrack(0.2, 44100.0, sine(1000, 0.5)));
        CHECK(!dj_sampler_is_playing(e, 0));
        CHECK(render(e, 0.1).peak(0.1) == 0.0);

        dj_engine_set_crossfader(e, 1.0f); // the crossfader does not affect it
        dj_sampler_trigger(e, 0);
        CHECK(dj_sampler_is_playing(e, 0));
        CHECK_NEAR(render(e, 0.1).amplitude(0.05), 0.5, 0.01);
        Output out = render(e, 0.3);
        CHECK(!dj_sampler_is_playing(e, 0));
        CHECK(out.peak(0.1) == 0.0);

        dj_sampler_set_gain(e, 0.5f);
        dj_sampler_trigger(e, 0);
        CHECK_NEAR(render(e, 0.1).amplitude(0.05), 0.25, 0.01);
        dj_sampler_trigger(e, 0); // hit again: restarts
        render(e, 0.15);
        CHECK(dj_sampler_is_playing(e, 0));
        dj_sampler_stop(e, 0);
        out = render(e, 0.1);
        CHECK(!dj_sampler_is_playing(e, 0));
        CHECK(out.peak(0.05) == 0.0);

        dj_sampler_trigger(e, 3); // empty slot
        render(e, 0.05);
        CHECK(!dj_sampler_is_playing(e, 3));

        dj_sampler_trigger(e, 0);
        render(e, 0.05);
        dj_sampler_load(e, 0, nullptr); // emptied while sounding
        out = render(e, 0.1);
        dj_engine_collect_garbage(e);
        CHECK(out.peak(0.05) == 0.0);
        CHECK(!dj_sampler_is_playing(e, 0));

        dj_sampler_trigger(e, -1);
        dj_sampler_stop(e, 99);
        dj_sampler_load(e, 99, makeTrack(0.1, 44100.0, sine(100, 0.1)));
        CHECK(!dj_sampler_is_playing(e, 99));
        dj_engine_destroy(e);
    });

    test("built-in samples are audible, bounded and end", [] {
        DJEngine *e = dj_engine_create(kRate);
        for (int kind = 0; kind < DJ_BUILTIN_SAMPLE_COUNT; ++kind) {
            currentTest = "built-in sample " + std::to_string(kind);
            DJTrack *sample = dj_sample_create_builtin(kind);
            CHECK(sample != nullptr);
            if (sample == nullptr) continue;
            dj_sampler_load(e, kind, sample);
            dj_sampler_trigger(e, kind);
            const Output out = render(e, 2.5);
            CHECK(allFinite(out));
            CHECK(out.peak(2.5) > 0.2);
            CHECK(out.peak(2.5) <= 0.98 + 1e-6);
            CHECK(out.peak(0.2) == 0.0);
            CHECK(!dj_sampler_is_playing(e, kind));
        }
        CHECK(dj_sample_create_builtin(-1) == nullptr);
        CHECK(dj_sample_create_builtin(DJ_BUILTIN_SAMPLE_COUNT) == nullptr);
        dj_engine_destroy(e);
    });

    test("headphones carry pre-listened decks, the master, or a mix", [] {
        DJEngine *e = dj_engine_create(kRate);
        dj_deck_load(e, 0, makeTrack(4.0, kRate, sine(1000, 0.5)));
        dj_deck_load(e, 1, makeTrack(4.0, kRate, sine(1000, 0.2)));
        dj_deck_set_playing(e, 0, true);
        dj_deck_set_playing(e, 1, true);
        dj_engine_set_crossfader(e, -1.0f); // master: deck 0 only
        dj_deck_set_fader(e, 1, 0.0f);
        dj_deck_set_cue(e, 1, true); // headphones: deck 1, although its fader is down

        const auto renderBoth = [&](double seconds, Output &phones) {
            Output master;
            const auto total = static_cast<size_t>(seconds * kRate);
            master.left.assign(total, 9.0f);
            master.right.assign(total, 9.0f);
            phones.left.assign(total, 9.0f);
            phones.right.assign(total, 9.0f);
            for (size_t offset = 0; offset < total; offset += 256) {
                const auto count = static_cast<int32_t>(std::min<size_t>(256, total - offset));
                dj_engine_render_with_phones(e, master.left.data() + offset, master.right.data() + offset,
                                             phones.left.data() + offset, phones.right.data() + offset,
                                             count);
            }
            return master;
        };

        Output phones;
        Output master = renderBoth(0.5, phones);
        CHECK_NEAR(master.amplitude(0.1), 0.5, 0.01);
        CHECK_NEAR(phones.amplitude(0.1), 0.2, 0.01);

        dj_engine_set_cue_mix(e, 1.0f); // master only
        master = renderBoth(0.5, phones);
        CHECK_NEAR(phones.amplitude(0.1), 0.5, 0.01);

        dj_engine_set_cue_mix(e, 0.0f);
        dj_engine_set_phones_gain(e, 0.5f);
        master = renderBoth(0.5, phones);
        CHECK_NEAR(phones.amplitude(0.1), 0.1, 0.005);
        CHECK_NEAR(master.amplitude(0.1), 0.5, 0.01); // the master is not affected

        dj_deck_set_cue(e, 1, false);
        master = renderBoth(0.5, phones);
        CHECK(phones.peak(0.1) < 1e-4);

        // Split cue on a plain stereo output: headphone mix left, master right.
        dj_deck_set_cue(e, 1, true);
        dj_engine_set_phones_gain(e, 1.0f);
        dj_engine_set_split_cue(e, true);
        const Output split = render(e, 0.5);
        const size_t count = static_cast<size_t>(0.1 * kRate);
        double sumLeft = 0.0, sumRight = 0.0;
        for (size_t i = split.left.size() - count; i < split.left.size(); ++i) {
            sumLeft += split.left[i] * split.left[i];
            sumRight += split.right[i] * split.right[i];
        }
        CHECK_NEAR(std::sqrt(2.0 * sumLeft / count), 0.2, 0.01);
        CHECK_NEAR(std::sqrt(2.0 * sumRight / count), 0.5, 0.01);
        dj_engine_set_split_cue(e, false);
        CHECK_NEAR(render(e, 0.5).amplitude(0.1), 0.5, 0.01);
        dj_engine_destroy(e);
    });

    test("recording captures the master output exactly, in order", [] {
        DJEngine *e = engineWithSine(1000, 0.5, 20.0, kRate);
        std::vector<float> chunk(2 * 4096);
        CHECK(dj_engine_read_recording(e, chunk.data(), 4096) == 0);
        render(e, 0.25); // not recording yet: nothing is kept
        CHECK(dj_engine_read_recording(e, chunk.data(), 4096) == 0);

        dj_engine_set_recording(e, true);
        std::vector<float> captured;
        Output all;
        for (int block = 0; block < 40; ++block) {
            const Output out = render(e, 0.05, 480);
            all.left.insert(all.left.end(), out.left.begin(), out.left.end());
            all.right.insert(all.right.end(), out.right.begin(), out.right.end());
            int32_t got;
            while ((got = dj_engine_read_recording(e, chunk.data(), 1000)) > 0) {
                captured.insert(captured.end(), chunk.begin(), chunk.begin() + 2 * got);
            }
        }
        CHECK(captured.size() == 2 * all.left.size());
        bool identical = captured.size() == 2 * all.left.size();
        for (size_t i = 0; identical && i < all.left.size(); ++i) {
            identical = captured[2 * i] == all.left[i] && captured[2 * i + 1] == all.right[i];
        }
        CHECK(identical);
        CHECK(dj_engine_recording_dropped_frames(e) == 0);

        // Not drained: it fills up, counts what it loses and keeps the oldest audio.
        render(e, 7.0);
        const int64_t dropped = dj_engine_recording_dropped_frames(e);
        CHECK(dropped == static_cast<int64_t>(7.0 * kRate) - (int64_t(1) << 18));
        int64_t held = 0;
        int32_t got;
        while ((got = dj_engine_read_recording(e, chunk.data(), 4096)) > 0) held += got;
        CHECK(held == int64_t(1) << 18);

        // Stopping and starting again does not replay leftovers.
        render(e, 0.1);
        dj_engine_set_recording(e, false);
        dj_engine_set_recording(e, true);
        CHECK(dj_engine_read_recording(e, chunk.data(), 4096) == 0);
        CHECK(dj_engine_recording_dropped_frames(e) == 0);
        CHECK(dj_engine_read_recording(e, nullptr, 10) == 0);
        dj_engine_destroy(e);
    });

    test("stems separate drum hits from sustained notes", [] {
        // A steady chord with a sharp click four times a second.
        const auto signal = [](double t) {
            double sample = 0.25 * std::sin(2.0 * kPi * 440.0 * t) + 0.15 * std::sin(2.0 * kPi * 660.0 * t);
            const double sinceClick = fraction(t * 4.0) / 4.0;
            if (sinceClick < 0.002) sample += 0.6 * (1.0 - sinceClick / 0.002) * (fraction(t * 9973.0) - 0.5);
            return static_cast<float>(sample);
        };
        const auto start = [&](bool separate) {
            DJTrack *track = makeTrack(4.0, kRate, signal);
            CHECK(!dj_track_has_stems(track));
            if (separate) {
                CHECK(dj_track_separate_stems(track));
                CHECK(dj_track_has_stems(track));
                CHECK(dj_track_separate_stems(track)); // again: nothing to do
            }
            DJEngine *e = dj_engine_create(kRate);
            dj_engine_set_crossfader(e, -1.0f);
            dj_deck_load(e, 0, track);
            dj_deck_set_playing(e, 0, true);
            return e;
        };
        // Energy of the chord (away from clicks) and peak of the clicks, 1 s to 3 s.
        const auto chordLevel = [](const Output &out) {
            double sum = 0.0;
            int count = 0;
            for (double t = 1.0; t < 3.0; t += 0.25) {
                for (size_t i = static_cast<size_t>((t + 0.08) * kRate); i < static_cast<size_t>((t + 0.2) * kRate); ++i) {
                    sum += out.left[i] * out.left[i];
                    ++count;
                }
            }
            return std::sqrt(sum / count);
        };
        const auto clickPeak = [](const Output &out) {
            double peak = 0.0;
            for (double t = 1.0; t < 3.0; t += 0.25) {
                for (size_t i = static_cast<size_t>(t * kRate); i < static_cast<size_t>((t + 0.003) * kRate); ++i) {
                    peak = std::max<double>(peak, std::fabs(out.left[i]));
                }
            }
            return peak;
        };

        DJEngine *e = start(false);
        const Output original = render(e, 3.5);
        dj_engine_destroy(e);

        e = start(true); // prepared but both stems at full level: untouched
        CHECK(largestDifference(render(e, 3.5), original) == 0.0);
        dj_engine_destroy(e);

        e = start(true);
        dj_deck_set_stem_gain(e, 0, DJ_STEM_MELODY, 0.0f); // drums only
        const Output drums = render(e, 3.5);
        CHECK(allFinite(drums));
        CHECK(chordLevel(drums) < 0.15 * chordLevel(original));
        CHECK(clickPeak(drums) > 0.5 * (clickPeak(original) - 0.4));
        dj_engine_destroy(e);

        e = start(true);
        dj_deck_set_stem_gain(e, 0, DJ_STEM_DRUMS, 0.0f); // melody only
        const Output melody = render(e, 3.5);
        CHECK(chordLevel(melody) > 0.9 * chordLevel(original));
        CHECK(chordLevel(melody) < 1.1 * chordLevel(original));
        CHECK(clickPeak(melody) < clickPeak(original) - 0.1);

        // The two parts add up to the track (once the levels have settled).
        double worst = 0.0;
        for (size_t i = static_cast<size_t>(0.2 * kRate); i < original.left.size(); ++i) {
            worst = std::max<double>(worst, std::fabs(drums.left[i] + melody.left[i] - original.left[i]));
        }
        CHECK(worst < 1e-4);

        dj_deck_set_stem_gain(e, 0, 5, 0.0f); // no such stem
        dj_deck_set_stem_gain(e, 9, DJ_STEM_DRUMS, 0.0f);
        dj_engine_destroy(e);

        // A track without stems ignores the levels.
        e = start(false);
        dj_deck_set_stem_gain(e, 0, DJ_STEM_DRUMS, 0.0f);
        dj_deck_set_stem_gain(e, 0, DJ_STEM_MELODY, 0.0f);
        CHECK(largestDifference(render(e, 3.5), original) == 0.0);
        dj_engine_destroy(e);
        CHECK(!dj_track_has_stems(nullptr));
        CHECK(!dj_track_separate_stems(nullptr));
    });

    test("stems take the bass and the middle of the stereo image apart", [] {
        // A bass and a "voice" in the middle, and a "guitar" on the left only.
        const double bassHz = 70.0, voiceHz = 1000.0, guitarHz = 2000.0;
        const auto start = [&](bool separate) {
            const auto frames = static_cast<int64_t>(4.0 * kRate);
            DJTrack *track = dj_track_create(frames, kRate);
            float *left = dj_track_channel(track, 0);
            float *right = dj_track_channel(track, 1);
            for (int64_t i = 0; i < frames; ++i) {
                const double t = static_cast<double>(i) / kRate;
                const double middle = 0.3 * std::sin(2.0 * kPi * bassHz * t) + 0.2 * std::sin(2.0 * kPi * voiceHz * t);
                left[i] = static_cast<float>(middle + 0.2 * std::sin(2.0 * kPi * guitarHz * t));
                right[i] = static_cast<float>(middle);
            }
            if (separate) CHECK(dj_track_separate_stems(track));
            DJEngine *e = dj_engine_create(kRate);
            dj_engine_set_crossfader(e, -1.0f);
            dj_deck_load(e, 0, track);
            dj_deck_set_playing(e, 0, true);
            return e;
        };
        // How much of one frequency is in the left channel, 1 s to 3 s.
        const auto level = [](const Output &out, double hertz) {
            double re = 0.0, im = 0.0;
            const auto first = static_cast<size_t>(1.0 * kRate), last = static_cast<size_t>(3.0 * kRate);
            for (size_t i = first; i < last; ++i) {
                const double phase = 2.0 * kPi * hertz * static_cast<double>(i) / kRate;
                re += out.left[i] * std::cos(phase);
                im += out.left[i] * std::sin(phase);
            }
            return 2.0 * std::sqrt(re * re + im * im) / static_cast<double>(last - first);
        };
        const auto with = [&](int stem) {
            DJEngine *e = start(true);
            if (stem >= 0) dj_deck_set_stem_gain(e, 0, stem, 0.0f);
            const Output out = render(e, 3.5);
            dj_engine_destroy(e);
            return out;
        };

        DJEngine *e = start(false);
        const Output original = render(e, 3.5);
        dj_engine_destroy(e);
        CHECK(level(original, bassHz) > 0.28);
        CHECK(level(original, voiceHz) > 0.18);
        CHECK(level(original, guitarHz) > 0.18);
        CHECK(largestDifference(with(-1), original) == 0.0); // every level at 1: untouched

        const Output noVoice = with(DJ_STEM_VOCALS);
        CHECK(allFinite(noVoice));
        CHECK(level(noVoice, voiceHz) < 0.15 * level(original, voiceHz));
        CHECK(level(noVoice, guitarHz) > 0.85 * level(original, guitarHz));
        CHECK(level(noVoice, bassHz) > 0.85 * level(original, bassHz));

        const Output noBass = with(DJ_STEM_BASS);
        CHECK(level(noBass, bassHz) < 0.15 * level(original, bassHz));
        CHECK(level(noBass, voiceHz) > 0.85 * level(original, voiceHz));
        CHECK(level(noBass, guitarHz) > 0.85 * level(original, guitarHz));

        const Output noOther = with(DJ_STEM_OTHER);
        CHECK(level(noOther, guitarHz) < 0.15 * level(original, guitarHz));
        CHECK(level(noOther, voiceHz) > 0.85 * level(original, voiceHz));
        CHECK(level(noOther, bassHz) > 0.85 * level(original, bassHz));

        // Melody is still the level of everything that is not drums.
        const Output drumsOnly = with(DJ_STEM_MELODY);
        CHECK(level(drumsOnly, bassHz) < 0.1 * level(original, bassHz));
        CHECK(level(drumsOnly, voiceHz) < 0.1 * level(original, voiceHz));
        CHECK(level(drumsOnly, guitarHz) < 0.1 * level(original, guitarHz));
    });

    test("stems from a model follow what the model says", [] {
        const double bassHz = 70.0, voiceHz = 1000.0, drumsHz = 6000.0;
        // A model that knows nothing about music: it gives the low bins to
        // the bass, the middle ones to the voice and the high ones to the drums.
        struct Fake {
            int calls = 0;
            bool fails = false;
            static bool estimate(void *context, const float *mix, float *estimates) {
                auto *self = static_cast<Fake *>(context);
                ++self->calls;
                if (self->fails) return false;
                const double perBin = kRate / 4096.0;
                for (int t = 0; t < DJ_STEM_MODEL_FRAMES; ++t) {
                    for (int b = 0; b < DJ_STEM_MODEL_BINS; ++b) {
                        const double hertz = b * perBin;
                        const int part = hertz < 300.0 ? 2 : hertz < 3000.0 ? 0 : 1;
                        for (int c = 0; c < 2; ++c) {
                            const size_t at = (static_cast<size_t>(t) * DJ_STEM_MODEL_BINS + b) * 2 + c;
                            for (int p = 0; p < 4; ++p) {
                                estimates[(static_cast<size_t>(t) * DJ_STEM_MODEL_BINS + b) * 8 + p * 2 + c] =
                                    p == part ? mix[at] : 0.0f;
                            }
                        }
                    }
                }
                return true;
            }
        };
        const auto make = [&] {
            // Fifteen seconds: more than one stretch for the model.
            return makeTrack(15.0, kRate, [&](double t) {
                return static_cast<float>(
                    0.3 * std::sin(2.0 * kPi * bassHz * t) + 0.2 * std::sin(2.0 * kPi * voiceHz * t)
                    + 0.1 * std::sin(2.0 * kPi * drumsHz * t));
            });
        };
        const auto level = [](const Output &out, double hertz, double from) {
            double re = 0.0, im = 0.0;
            const auto first = static_cast<size_t>(from * kRate), last = static_cast<size_t>((from + 1.0) * kRate);
            for (size_t i = first; i < last; ++i) {
                const double phase = 2.0 * kPi * hertz * static_cast<double>(i) / kRate;
                re += out.left[i] * std::cos(phase);
                im += out.left[i] * std::sin(phase);
            }
            return 2.0 * std::sqrt(re * re + im * im) / static_cast<double>(last - first);
        };
        const auto play = [&](int stem, Fake &fake) {
            DJTrack *track = make();
            CHECK(dj_track_separate_stems_with_model(track, Fake::estimate, &fake));
            CHECK(dj_track_has_stems(track));
            DJEngine *e = dj_engine_create(kRate);
            dj_engine_set_crossfader(e, -1.0f);
            dj_deck_load(e, 0, track);
            dj_deck_set_playing(e, 0, true);
            if (stem >= 0) dj_deck_set_stem_gain(e, 0, stem, 0.0f);
            const Output out = render(e, 14.0);
            dj_engine_destroy(e);
            return out;
        };

        Fake fake;
        const Output original = play(-1, fake);
        CHECK(fake.calls >= 2); // one call per stretch of 512 frames
        // At 2 s, and at 12.5 s, which is in the second stretch.
        for (double from : {2.0, 12.5}) {
            const Output noVoice = play(DJ_STEM_VOCALS, fake);
            CHECK(allFinite(noVoice));
            CHECK(level(noVoice, voiceHz, from) < 0.05 * level(original, voiceHz, from));
            CHECK(level(noVoice, bassHz, from) > 0.9 * level(original, bassHz, from));
            CHECK(level(noVoice, drumsHz, from) > 0.9 * level(original, drumsHz, from));

            const Output noBass = play(DJ_STEM_BASS, fake);
            CHECK(level(noBass, bassHz, from) < 0.05 * level(original, bassHz, from));
            CHECK(level(noBass, voiceHz, from) > 0.9 * level(original, voiceHz, from));

            const Output noDrums = play(DJ_STEM_DRUMS, fake);
            CHECK(level(noDrums, drumsHz, from) < 0.05 * level(original, drumsHz, from));
            CHECK(level(noDrums, voiceHz, from) > 0.9 * level(original, voiceHz, from));
        }

        // A model that gives up leaves the track as it was.
        Fake broken;
        broken.fails = true;
        DJTrack *track = make();
        CHECK(!dj_track_separate_stems_with_model(track, Fake::estimate, &broken));
        CHECK(!dj_track_has_stems(track));
        CHECK(!dj_track_separate_stems_with_model(track, nullptr, nullptr));
        CHECK(!dj_track_separate_stems_with_model(nullptr, Fake::estimate, &broken));
        dj_track_destroy(track);
    });

    test("invalid arguments are ignored", [] {
        DJEngine *e = dj_engine_create(kRate);
        CHECK(dj_track_create(-1, 44100.0) == nullptr);
        CHECK(dj_track_create(100, 0.0) == nullptr);
        dj_deck_set_playing(e, 5, true);
        dj_deck_seek(e, -1, 1.0);
        dj_deck_set_eq(e, 0, 9, 3.0f);
        dj_deck_load(e, 9, makeTrack(0.1, 44100.0, sine(100, 0.1)));
        CHECK(!dj_deck_is_playing(e, 5));
        CHECK(dj_deck_get_peak(e, 0, 3) == 0.0f);
        dj_deck_set_loop(e, 7, 0.0, 1.0);
        dj_deck_set_loop(e, 0, 2.0, 1.0); // end before start
        dj_deck_clear_loop(e, 7);
        dj_deck_jump(e, 7, 1.0);
        dj_deck_jump(e, 0, std::nan(""));
        dj_deck_set_scratching(e, 7, true);
        dj_deck_scratch_move(e, 7, 1.0);
        dj_deck_set_fx_enabled(e, 7, true);
        CHECK(dj_deck_get_slip_position(e, 7) == -1.0);

        DJTrack *track = makeTrack(1.0, 44100.0, sine(100, 0.5));
        CHECK(dj_track_channel(track, 2) == nullptr);
        dj_track_truncate(track, 22050);
        dj_deck_load(e, 0, track);
        CHECK_NEAR(dj_deck_get_duration(e, 0), 0.5, 1e-9);
        dj_engine_destroy(e);
    });

    test("graphic equaliser boosts and cuts its own band only", [] {
        DJEngine *e = dj_engine_create(kRate);
        dj_deck_load(e, 0, makeTrack(20.0, 48000.0, sine(1000, 0.25)));
        dj_engine_set_crossfader(e, -1.0f);
        dj_deck_set_playing(e, 0, true);
        render(e, 0.5);
        const double flat = amplitudeBetween(render(e, 0.5), 0.1, 0.5);
        CHECK(flat > 0.1);

        CHECK_NEAR(dj_graphic_eq_frequency(5), 1000.0, 1e-9);
        CHECK(dj_graphic_eq_frequency(DJ_GRAPHIC_EQ_BAND_COUNT) == 0.0);

        dj_engine_set_graphic_eq_band(e, 5, 6.0f);
        Output out = render(e, 1.0);
        CHECK(allFinite(out));
        CHECK_NEAR(amplitudeBetween(out, 0.5, 1.0) / flat, 1.995, 0.03);

        dj_engine_set_graphic_eq_band(e, 5, -40.0f); // clamped to -12 dB
        out = render(e, 1.0);
        CHECK_NEAR(amplitudeBetween(out, 0.5, 1.0) / flat, 0.251, 0.01);

        // Bypass and re-enable keep the setting.
        dj_engine_set_graphic_eq_enabled(e, false);
        out = render(e, 1.0);
        CHECK_NEAR(amplitudeBetween(out, 0.5, 1.0) / flat, 1.0, 0.002);
        dj_engine_set_graphic_eq_enabled(e, true);
        out = render(e, 1.0);
        CHECK_NEAR(amplitudeBetween(out, 0.5, 1.0) / flat, 0.251, 0.01);

        // Far-away bands barely touch 1 kHz.
        dj_engine_set_graphic_eq_band(e, 5, 0.0f);
        dj_engine_set_graphic_eq_band(e, 0, 12.0f);
        dj_engine_set_graphic_eq_band(e, 9, -12.0f);
        out = render(e, 1.0);
        CHECK_NEAR(amplitudeBetween(out, 0.5, 1.0) / flat, 1.0, 0.03);

        // Every band moving at once, and a sample-rate change, stay finite.
        for (int band = 0; band < DJ_GRAPHIC_EQ_BAND_COUNT; ++band) {
            dj_engine_set_graphic_eq_band(e, band, band % 2 == 0 ? 12.0f : -12.0f);
        }
        out = render(e, 0.3, 37);
        CHECK(allFinite(out));
        CHECK(out.peak(0.3) <= 0.981);
        dj_engine_set_sample_rate(e, 44100.0);
        CHECK(allFinite(render(e, 0.3)));

        dj_engine_set_graphic_eq_band(e, -1, 6.0f);
        dj_engine_set_graphic_eq_band(e, DJ_GRAPHIC_EQ_BAND_COUNT, 6.0f);
        dj_engine_set_graphic_eq_band(e, 3, std::nanf(""));
        dj_engine_destroy(e);
    });

    test("pink noise measures flat across the octave bands", [] {
        DJEngine *e = dj_engine_create(kRate);
        dj_engine_set_test_noise(e, true);
        render(e, 0.5);
        Output out = render(e, 6.0);
        CHECK(allFinite(out));
        CHECK(out.peak(6.0) < 0.9);
        CHECK(amplitudeBetween(out, 0.0, 6.0) / std::sqrt(2.0) > 0.05);
        CHECK(amplitudeBetween(out, 0.0, 6.0) / std::sqrt(2.0) < 0.2);

        float bands[DJ_GRAPHIC_EQ_BAND_COUNT];
        CHECK(dj_measure_octave_bands(out.left.data(), static_cast<int64_t>(out.left.size()), kRate, bands));
        double mean = 0.0;
        for (float band : bands) mean += band / DJ_GRAPHIC_EQ_BAND_COUNT;
        for (float band : bands) CHECK_NEAR(band, mean, 2.0);

        // A room that booms at 1 kHz shows up in that band.
        for (size_t i = 0; i < out.left.size(); ++i) {
            out.left[i] += 0.1f * static_cast<float>(std::sin(6.283185307179586 * 1000.0 * i / kRate));
        }
        float coloured[DJ_GRAPHIC_EQ_BAND_COUNT];
        CHECK(dj_measure_octave_bands(out.left.data(), static_cast<int64_t>(out.left.size()), kRate, coloured));
        CHECK(coloured[5] - bands[5] > 6.0);
        CHECK_NEAR(coloured[1], bands[1], 0.3);
        CHECK_NEAR(coloured[9], bands[9], 0.3);

        // The noise fades out when switched off.
        dj_engine_set_test_noise(e, false);
        render(e, 0.3);
        CHECK(render(e, 0.1).peak(0.1) < 1e-4);

        CHECK(!dj_measure_octave_bands(out.left.data(), 1000, kRate, bands));
        CHECK(!dj_measure_octave_bands(nullptr, 100000, kRate, bands));
        CHECK(dj_measure_octave_bands(out.left.data(), 14000, kRate, bands)); // short: smaller transform
        dj_engine_destroy(e);
    });

    test("flat graphic equaliser leaves the signal untouched", [] {
        DJEngine *plain = dj_engine_create(kRate);
        DJEngine *moved = dj_engine_create(kRate);
        for (DJEngine *e : {plain, moved}) {
            dj_deck_load(e, 0, makeTrack(5.0, 48000.0, sine(440, 0.25)));
            dj_deck_set_playing(e, 0, true);
        }
        dj_engine_set_graphic_eq_band(moved, 4, 9.0f);
        render(plain, 0.5);
        render(moved, 0.5);
        dj_engine_set_graphic_eq_band(moved, 4, 0.0f);
        render(plain, 0.5);
        render(moved, 0.5);
        const Output a = render(plain, 0.5);
        const Output b = render(moved, 0.5);
        CHECK(largestDifference(a, b) == 0.0);
        dj_engine_destroy(plain);
        dj_engine_destroy(moved);
    });

    test("the copilot voice is heard in the headphones only", [] {
        DJEngine *e = dj_engine_create(kRate);
        dj_engine_set_phones_gain(e, 1.0f);
        const auto renderBoth = [&](double seconds, Output &phones) {
            Output master;
            const auto total = static_cast<size_t>(seconds * kRate);
            master.left.assign(total, 9.0f);
            master.right.assign(total, 9.0f);
            phones.left.assign(total, 9.0f);
            phones.right.assign(total, 9.0f);
            for (size_t offset = 0; offset < total; offset += 256) {
                const auto count = static_cast<int32_t>(std::min<size_t>(256, total - offset));
                dj_engine_render_with_phones(e, master.left.data() + offset, master.right.data() + offset,
                                             phones.left.data() + offset, phones.right.data() + offset,
                                             count);
            }
            return master;
        };

        Output phones;
        dj_engine_set_recording(e, true);
        CHECK(!dj_voice_is_playing(e));
        // Half a second of speech, at a rate different from the engine's.
        dj_voice_play(e, makeTrack(0.5, 22050.0, sine(300, 0.4)));
        CHECK(dj_voice_is_playing(e));
        Output master = renderBoth(0.3, phones);
        CHECK(master.peak(0.3) == 0.0);
        CHECK_NEAR(amplitudeBetween(phones, 0.1, 0.3), 0.4, 0.02);

        // Nothing of it reaches the recording.
        std::vector<float> recorded(2 * 4096, 9.0f);
        const int32_t got = dj_engine_read_recording(e, recorded.data(), 4096);
        CHECK(got > 0);
        float loudest = 0.0f;
        for (int32_t i = 0; i < 2 * got; ++i) loudest = std::max(loudest, std::fabs(recorded[i]));
        CHECK(loudest == 0.0f);

        // It ends by itself.
        renderBoth(0.4, phones);
        CHECK(!dj_voice_is_playing(e));
        CHECK(phones.peak(0.1) == 0.0);

        // A new announcement replaces the one sounding, and stop silences it.
        dj_voice_play(e, makeTrack(2.0, 48000.0, sine(300, 0.4)));
        renderBoth(0.2, phones);
        dj_voice_stop(e);
        renderBoth(0.2, phones);
        CHECK(phones.peak(0.1) == 0.0);
        CHECK(!dj_voice_is_playing(e));
        dj_voice_play(e, nullptr); // ignored
        dj_engine_destroy(e);
    });

    if (failures == 0) {
        std::printf("All core tests passed.\n");
        return 0;
    }
    std::printf("%d check(s) failed.\n", failures);
    return 1;
}

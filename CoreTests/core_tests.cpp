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

        DJTrack *track = makeTrack(1.0, 44100.0, sine(100, 0.5));
        CHECK(dj_track_channel(track, 2) == nullptr);
        dj_track_truncate(track, 22050);
        dj_deck_load(e, 0, track);
        CHECK_NEAR(dj_deck_get_duration(e, 0), 0.5, 1e-9);
        dj_engine_destroy(e);
    });

    if (failures == 0) {
        std::printf("All core tests passed.\n");
        return 0;
    }
    std::printf("%d check(s) failed.\n", failures);
    return 1;
}

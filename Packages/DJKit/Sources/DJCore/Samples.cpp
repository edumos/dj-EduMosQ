// Built-in sampler sounds, synthesised so the app ships without audio files.
#include "DJCore.h"

#include <cmath>
#include <cstdint>
#include <initializer_list>

namespace {

constexpr double kRate = 44100.0;
constexpr double kTwoPi = 6.283185307179586;

struct Noise {
    uint32_t state = 0x1234abcd;
    double next() { // white noise in [-1, 1)
        state = state * 1664525u + 1013904223u;
        return static_cast<double>(state >> 8) / 8388608.0 - 1.0;
    }
};

// One-pole high-pass, enough to turn white noise into a hiss.
struct HighPass {
    double coefficient, previousIn = 0.0, previousOut = 0.0;
    explicit HighPass(double hz) : coefficient(1.0 / (1.0 + kTwoPi * hz / kRate)) {}
    double process(double in) {
        previousOut = coefficient * (previousOut + in - previousIn);
        previousIn = in;
        return previousOut;
    }
};

double saw(double phase) {
    return 2.0 * (phase - std::floor(phase)) - 1.0;
}

double softClip(double x) {
    return std::tanh(x);
}

template <typename Generator>
DJTrack *build(double seconds, Generator generator) {
    const auto frames = static_cast<int64_t>(seconds * kRate);
    DJTrack *track = dj_track_create(frames, kRate);
    if (track == nullptr) return nullptr;
    float *left = dj_track_channel(track, 0);
    float *right = dj_track_channel(track, 1);
    const double fadeOut = 0.01 * kRate;
    for (int64_t i = 0; i < frames; ++i) {
        const double edge = std::fmin(1.0, static_cast<double>(frames - 1 - i) / fadeOut);
        const auto sample = static_cast<float>(generator(static_cast<double>(i) / kRate) * edge);
        left[i] = right[i] = sample;
    }
    return track;
}

} // namespace

DJTrack *dj_sample_create_builtin(int32_t kind) {
    switch (kind) {
    case 0: { // kick: sine dropping from 150 to 45 Hz
        double phase = 0.0;
        return build(0.45, [phase](double t) mutable {
            phase += (45.0 + 105.0 * std::exp(-t * 28.0)) / kRate;
            return 0.9 * std::exp(-t * 7.0) * std::sin(kTwoPi * phase);
        });
    }
    case 1: { // snare: noise burst over a short tone
        Noise noise;
        HighPass filter(900.0);
        return build(0.3, [noise, filter](double t) mutable {
            const double body = 0.5 * std::exp(-t * 22.0) * std::sin(kTwoPi * 185.0 * t);
            return softClip(body + 0.7 * std::exp(-t * 16.0) * filter.process(noise.next()));
        });
    }
    case 2: { // clap: four quick noise bursts
        Noise noise;
        HighPass filter(1100.0);
        return build(0.35, [noise, filter](double t) mutable {
            double envelope = 0.0;
            for (const double start : {0.0, 0.011, 0.022, 0.034}) {
                if (t >= start) envelope += std::exp(-(t - start) * (start < 0.03 ? 180.0 : 18.0));
            }
            return softClip(0.6 * envelope * filter.process(noise.next()));
        });
    }
    case 3: { // closed hi-hat
        Noise noise;
        HighPass filter(7000.0);
        return build(0.12, [noise, filter](double t) mutable {
            return 0.8 * std::exp(-t * 55.0) * filter.process(noise.next());
        });
    }
    case 4: { // horn: three detuned saw voices
        return build(1.1, [](double t) {
            const double attack = std::fmin(1.0, t / 0.02);
            const double release = t > 0.9 ? std::exp(-(t - 0.9) * 25.0) : 1.0;
            const double bend = 1.0 - 0.03 * std::exp(-t * 12.0);
            double sum = 0.0;
            for (const double hz : {349.2, 440.0, 523.3}) {
                sum += saw(hz * bend * t) + saw(hz * bend * 1.007 * t);
            }
            return 0.75 * softClip(0.35 * sum) * attack * release;
        });
    }
    case 5: { // siren: tone sweeping up and down
        double phase = 0.0;
        return build(2.0, [phase](double t) mutable {
            phase += (750.0 + 350.0 * std::sin(kTwoPi * 2.0 * t)) / kRate;
            return 0.5 * softClip(2.0 * std::sin(kTwoPi * phase)) * std::fmin(1.0, t / 0.01);
        });
    }
    case 6: { // laser: fast downward sweep
        double phase = 0.0;
        return build(0.4, [phase](double t) mutable {
            phase += (180.0 + 3200.0 * std::exp(-t * 14.0)) / kRate;
            return 0.6 * std::exp(-t * 6.0) * saw(phase);
        });
    }
    case 7: { // riser: noise and tone climbing for two seconds
        Noise noise;
        HighPass filter(2500.0);
        double phase = 0.0;
        return build(2.0, [noise, filter, phase](double t) mutable {
            const double progress = t / 2.0;
            phase += 220.0 * std::pow(8.0, progress) / kRate;
            const double tone = 0.3 * std::sin(kTwoPi * phase);
            return progress * progress * (tone + 0.45 * filter.process(noise.next()));
        });
    }
    default: return nullptr;
    }
}

DJTrack *dj_sample_create_transition(int32_t kind, double seconds) {
    if (!(seconds > 0.0)) return nullptr;
    const double length = std::fmin(std::fmax(seconds, 0.25), 16.0);
    switch (kind) {
    case 0: { // riser: noise and tone climbing three octaves to the end
        Noise noise;
        HighPass filter(2500.0);
        double phase = 0.0;
        return build(length, [noise, filter, phase, length](double t) mutable {
            const double progress = t / length;
            phase += 220.0 * std::pow(8.0, progress) / kRate;
            const double tone = 0.3 * std::sin(kTwoPi * phase);
            return progress * progress * (tone + 0.45 * filter.process(noise.next()));
        });
    }
    case 1: { // impact: a boom dropping to 40 Hz under a burst of noise
        Noise noise;
        HighPass filter(300.0);
        double phase = 0.0;
        return build(length, [noise, filter, phase, length](double t) mutable {
            phase += (40.0 + 60.0 * std::exp(-t * 9.0)) / kRate;
            const double attack = std::fmin(1.0, t / 0.003);
            const double tail = std::fmin(1.0, (length - t) / (0.3 * length));
            const double boom = 0.8 * std::exp(-t * 2.5) * std::sin(kTwoPi * phase);
            const double crash = 0.35 * std::exp(-t * 4.0) * filter.process(noise.next());
            return softClip(boom + crash) * attack * tail;
        });
    }
    case 2: { // downlifter: noise and tone falling three octaves from the start
        Noise noise;
        HighPass filter(1500.0);
        double phase = 0.0;
        return build(length, [noise, filter, phase, length](double t) mutable {
            const double progress = t / length;
            phase += 1760.0 * std::pow(8.0, -progress) / kRate;
            const double level = (1.0 - progress) * (1.0 - progress) * std::fmin(1.0, t / 0.01);
            return level * (0.22 * std::sin(kTwoPi * phase) + 0.4 * filter.process(noise.next()));
        });
    }
    case 3: { // swell: a hiss that grows to the end, like a cymbal backwards
        Noise noise;
        HighPass filter(6000.0);
        return build(length, [noise, filter, length](double t) mutable {
            const double progress = t / length;
            return 0.6 * progress * progress * progress * filter.process(noise.next());
        });
    }
    default: return nullptr;
    }
}

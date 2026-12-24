#include "Effects.h"

#include <algorithm>
#include <cmath>

namespace {

constexpr double kTwoPi = 6.283185307179586;
constexpr double kPi = 3.141592653589793;

// Reverb: the classic Schroeder/Moorer layout of parallel damped combs into
// series all-passes. Lengths in frames at 44.1 kHz, mutually prime-ish.
constexpr int kCombTuning[8] = {1116, 1188, 1277, 1356, 1422, 1491, 1557, 1617};
constexpr int kAllpassTuning[4] = {556, 441, 341, 225};
constexpr int kStereoSpread = 23;
constexpr float kReverbFeedback = 0.84f;
constexpr float kReverbDamping = 0.2f;
constexpr float kReverbInputGain = 0.015f;
constexpr float kReverbOutputGain = 3.0f;

constexpr double kLongTailSeconds = 12.0;
constexpr double kShortTailSeconds = 0.1;

inline double fraction(double x) {
    return x - std::floor(x);
}

inline float flushDenormal(float x) {
    return std::fabs(x) < 1.0e-20f ? 0.0f : x;
}

} // namespace

EffectUnit::EffectUnit() {
    for (int c = 0; c < 2; ++c) {
        delay[c].assign(kDelayFrames, 0.0f);
        shortDelay[c].assign(kShortFrames, 0.0f);
        for (Line &line : combs[c]) line.buffer.assign(kCombFrames, 0.0f);
        for (Line &line : allpasses[c]) line.buffer.assign(kAllpassFrames, 0.0f);
    }
}

void EffectUnit::reset() {
    // The big echo buffer is not cleared: `delayValid` hides its old contents.
    delayValid = 0;
    delayLength = 0.0;
    for (int c = 0; c < 2; ++c) {
        std::fill(shortDelay[c].begin(), shortDelay[c].end(), 0.0f);
        for (Line &line : combs[c]) {
            std::fill(line.buffer.begin(), line.buffer.end(), 0.0f);
            line.store = 0.0f;
        }
        for (Line &line : allpasses[c]) std::fill(line.buffer.begin(), line.buffer.end(), 0.0f);
        std::fill(std::begin(phaserState[c]), std::end(phaserState[c]), 0.0f);
        phaserFeedback[c] = 0.0f;
        heldSample[c] = 0.0f;
    }
    holdCounter = 0.0;
    gateGain = 1.0f;
    send = 0.0f;
    clean = true;
}

void EffectUnit::process(float *left, float *right, int frameCount, double sampleRate,
                         double beatSeconds, bool hasGrid, double beatPosition) {
    const int wanted = type.load(std::memory_order_relaxed);
    if (wanted != activeType) {
        activeType = wanted;
        if (!clean) reset();
    }
    if (activeType <= DJ_FX_NONE || activeType >= DJ_FX_COUNT) return;

    const bool on = enabled.load(std::memory_order_relaxed);
    if (on) {
        const bool rings = activeType == DJ_FX_ECHO || activeType == DJ_FX_REVERB;
        tailFrames = static_cast<int64_t>((rings ? kLongTailSeconds : kShortTailSeconds) * sampleRate);
    } else if (tailFrames <= 0) {
        if (!clean) reset();
        return;
    } else {
        tailFrames -= frameCount;
    }
    clean = false;

    sendStep = ((on ? 1.0f : 0.0f) - send) / static_cast<float>(frameCount);
    levelTarget = std::clamp(amount.load(std::memory_order_relaxed), 0.0f, 1.0f);

    const double cycleBeats = std::clamp<double>(beats.load(std::memory_order_relaxed), 1.0 / 16.0, 16.0);
    const double cycleSeconds = cycleBeats * std::clamp(beatSeconds, 0.1, 4.0);

    switch (activeType) {
    case DJ_FX_ECHO: echo(left, right, frameCount, sampleRate, cycleSeconds); break;
    case DJ_FX_REVERB: reverb(left, right, frameCount, sampleRate); break;
    case DJ_FX_FLANGER: flanger(left, right, frameCount, sampleRate, cycleSeconds); break;
    case DJ_FX_PHASER: phaser(left, right, frameCount, sampleRate, cycleSeconds); break;
    case DJ_FX_GATE:
        gate(left, right, frameCount, sampleRate, cycleSeconds, hasGrid, beatPosition / cycleBeats);
        break;
    default: crush(left, right, frameCount, sampleRate); break;
    }
    send = on ? 1.0f : 0.0f;
}

// Repeats that keep ringing after the effect is switched off ("echo out").
void EffectUnit::echo(float *left, float *right, int frameCount, double sampleRate,
                      double cycleSeconds) {
    const double target = std::clamp(cycleSeconds * sampleRate, 16.0, kDelayFrames - 4.0);
    if (delayLength <= 0.0) delayLength = target;
    const double glide = 1.0 / (0.05 * sampleRate);
    float *buffers[2] = {delay[0].data(), delay[1].data()};
    float *channels[2] = {left, right};

    for (int i = 0; i < frameCount; ++i) {
        send += sendStep;
        level += (levelTarget - level) * 0.002f;
        delayLength += (target - delayLength) * glide;
        const float feedback = 0.3f + 0.45f * level;

        const auto whole = static_cast<int>(delayLength);
        const auto part = static_cast<float>(delayLength - whole);
        const bool valid = whole + 1 < delayValid;
        const int a = (delayWrite - whole) & kDelayMask;
        const int b = (delayWrite - whole - 1) & kDelayMask;
        for (int c = 0; c < 2; ++c) {
            const float delayed = valid ? buffers[c][a] + (buffers[c][b] - buffers[c][a]) * part : 0.0f;
            const float in = channels[c][i];
            buffers[c][delayWrite] = flushDenormal(in * send + delayed * feedback);
            channels[c][i] = in + delayed * level;
        }
        delayWrite = (delayWrite + 1) & kDelayMask;
        ++delayValid;
    }
}

void EffectUnit::reverb(float *left, float *right, int frameCount, double sampleRate) {
    if (reverbRate != sampleRate) {
        reverbRate = sampleRate;
        const double scale = sampleRate / 44100.0;
        for (int c = 0; c < 2; ++c) {
            for (int k = 0; k < kCombCount; ++k) {
                Line &line = combs[c][k];
                line.length = std::clamp(
                    static_cast<int>((kCombTuning[k] + c * kStereoSpread) * scale), 1, kCombFrames);
                line.index = 0;
            }
            for (int k = 0; k < kAllpassCount; ++k) {
                Line &line = allpasses[c][k];
                line.length = std::clamp(
                    static_cast<int>((kAllpassTuning[k] + c * kStereoSpread) * scale), 1, kAllpassFrames);
                line.index = 0;
            }
        }
    }

    float *channels[2] = {left, right};
    for (int i = 0; i < frameCount; ++i) {
        send += sendStep;
        level += (levelTarget - level) * 0.002f;
        const float input = (left[i] + right[i]) * kReverbInputGain * send;

        for (int c = 0; c < 2; ++c) {
            float wet = 0.0f;
            for (Line &line : combs[c]) {
                float *slot = &line.buffer[line.index];
                const float out = *slot;
                line.store = flushDenormal(out * (1.0f - kReverbDamping) + line.store * kReverbDamping);
                *slot = input + line.store * kReverbFeedback;
                if (++line.index >= line.length) line.index = 0;
                wet += out;
            }
            for (Line &line : allpasses[c]) {
                float *slot = &line.buffer[line.index];
                const float held = *slot;
                *slot = flushDenormal(wet + held * 0.5f);
                if (++line.index >= line.length) line.index = 0;
                wet = held - wet;
            }
            channels[c][i] += wet * kReverbOutputGain * level;
        }
    }
}

void EffectUnit::flanger(float *left, float *right, int frameCount, double sampleRate,
                         double cycleSeconds) {
    const double phaseStep = 1.0 / (cycleSeconds * sampleRate);
    const double maxDelay = kShortFrames - 4.0;
    float *buffers[2] = {shortDelay[0].data(), shortDelay[1].data()};
    float *channels[2] = {left, right};

    for (int i = 0; i < frameCount; ++i) {
        send += sendStep;
        level += (levelTarget - level) * 0.002f;
        lfoPhase = fraction(lfoPhase + phaseStep);

        for (int c = 0; c < 2; ++c) {
            // 0.5…5 ms, the right channel slightly behind for width.
            const double sweep = 0.5 + 0.5 * std::sin(kTwoPi * (lfoPhase + c * 0.1));
            const double length = std::min((0.0005 + 0.0045 * sweep) * sampleRate, maxDelay);
            const auto whole = static_cast<int>(length);
            const auto part = static_cast<float>(length - whole);
            const float a = buffers[c][(shortWrite - whole) & kShortMask];
            const float b = buffers[c][(shortWrite - whole - 1) & kShortMask];
            const float delayed = a + (b - a) * part;
            const float in = channels[c][i];
            buffers[c][shortWrite] = flushDenormal(in + delayed * 0.6f * send);
            channels[c][i] = in + delayed * level * send;
        }
        shortWrite = (shortWrite + 1) & kShortMask;
    }
}

void EffectUnit::phaser(float *left, float *right, int frameCount, double sampleRate,
                        double cycleSeconds) {
    // The sweep moves slowly, so one coefficient per chunk is enough.
    lfoPhase = fraction(lfoPhase + frameCount / (cycleSeconds * sampleRate));
    const double sweep = 0.5 + 0.5 * std::sin(kTwoPi * lfoPhase);
    const double frequency = std::min(200.0 * std::pow(12.0, sweep), 0.4 * sampleRate);
    const double tangent = std::tan(kPi * frequency / sampleRate);
    const auto coefficient = static_cast<float>((tangent - 1.0) / (tangent + 1.0));
    float *channels[2] = {left, right};

    for (int i = 0; i < frameCount; ++i) {
        send += sendStep;
        level += (levelTarget - level) * 0.002f;
        const float mix = 0.5f * level * send;
        for (int c = 0; c < 2; ++c) {
            const float in = channels[c][i];
            float x = in + phaserFeedback[c] * 0.5f * send;
            for (float &state : phaserState[c]) {
                const float y = coefficient * x + state;
                state = flushDenormal(x - coefficient * y);
                x = y;
            }
            phaserFeedback[c] = x;
            channels[c][i] = in * (1.0f - mix) + x * mix;
        }
    }
}

// Chops the sound: open for the first half of each cycle, closed for the second.
void EffectUnit::gate(float *left, float *right, int frameCount, double sampleRate,
                      double cycleSeconds, bool hasGrid, double cyclePosition) {
    if (hasGrid) lfoPhase = fraction(cyclePosition);
    const double phaseStep = 1.0 / (cycleSeconds * sampleRate);
    const auto smoothing = static_cast<float>(1.0 - std::exp(-1.0 / (0.002 * sampleRate)));

    for (int i = 0; i < frameCount; ++i) {
        send += sendStep;
        level += (levelTarget - level) * 0.002f;
        const float target = lfoPhase < 0.5 ? 1.0f : 1.0f - level * send;
        gateGain += (target - gateGain) * smoothing;
        left[i] *= gateGain;
        right[i] *= gateGain;
        lfoPhase = fraction(lfoPhase + phaseStep);
    }
}

// Lowers the sample rate and the bit depth.
void EffectUnit::crush(float *left, float *right, int frameCount, double sampleRate) {
    float *channels[2] = {left, right};
    for (int i = 0; i < frameCount; ++i) {
        send += sendStep;
        level += (levelTarget - level) * 0.002f;
        const double hold = std::max(1.0, (1.0 + 30.0 * level * level) * sampleRate / 48000.0);
        const float steps = std::pow(2.0f, 14.0f - 10.0f * level);

        holdCounter += 1.0;
        const bool sample = holdCounter >= hold;
        if (sample) holdCounter -= hold;
        for (int c = 0; c < 2; ++c) {
            const float in = channels[c][i];
            if (sample) heldSample[c] = std::round(in * steps) / steps;
            channels[c][i] = in + (heldSample[c] - in) * send;
        }
    }
}

#include "Deck.h"

#include <algorithm>
#include <cmath>

namespace {

constexpr double kEqLowHz = 250.0;
constexpr double kEqMidHz = 1000.0;
constexpr double kEqMidQ = 0.7;
constexpr double kEqHighHz = 4000.0;

constexpr float kFilterDeadZone = 0.02f;
constexpr double kFilterQ = 0.9;

constexpr double kPlayRampSeconds = 0.003;
constexpr float kSilentGain = 1.0e-4f;

// Moves `current` towards `target`; returns true if it changed.
inline bool approach(float &current, float target, float snapDistance) {
    if (current == target) return false;
    current += (target - current) * 0.3f;
    if (std::fabs(target - current) < snapDistance) current = target;
    return true;
}

} // namespace

Deck::~Deck() {
    delete pending.load();
    delete retired.load();
    delete current;
}

void Deck::load(DJTrack *track) {
    collectGarbage();
    playing.store(false, std::memory_order_relaxed);
    pendingSeekSeconds.store(-1.0, std::memory_order_relaxed);
    durationSeconds.store(static_cast<double>(track->frames) / track->sampleRate,
                          std::memory_order_relaxed);
    positionSeconds.store(0.0, std::memory_order_relaxed);
    // If the audio thread never picked up the previous pending track, it is
    // still ours to free.
    delete pending.exchange(track, std::memory_order_acq_rel);
}

void Deck::collectGarbage() {
    delete retired.exchange(nullptr, std::memory_order_acq_rel);
}

void Deck::beginBlock() {
    // Only adopt a new track when there is room to retire the old one.
    if (retired.load(std::memory_order_acquire) == nullptr) {
        if (DJTrack *next = pending.exchange(nullptr, std::memory_order_acq_rel)) {
            retired.store(current, std::memory_order_release);
            current = next;
            position = 0.0;
            rate = 0.0;
            playGain = 0.0f;
            tailRemaining = 0;
            for (Biquad &band : eq) band.reset();
            filter.reset();
        }
    }

    const double seek = pendingSeekSeconds.exchange(-1.0, std::memory_order_relaxed);
    if (seek >= 0.0 && current != nullptr && current->frames > 0) {
        if (playGain > kSilentGain) {
            tailPosition = position;
            tailGain = playGain;
            tailRemaining = kSeekFadeFrames;
        }
        position = std::min(seek * current->sampleRate, static_cast<double>(current->frames));
        playGain = 0.0f;
        positionSeconds.store(position / current->sampleRate, std::memory_order_relaxed);
    }
}

void Deck::updateFilters(double outputRate) {
    const bool rateChanged = designedRate != outputRate;
    designedRate = outputRate;

    for (int band = 0; band < 3; ++band) {
        const float target = eqDecibels[band].load(std::memory_order_relaxed);
        if (!approach(eqCurrent[band], target, 0.05f) && !rateChanged) continue;
        switch (band) {
        case 0: eq[0].setLowShelf(kEqLowHz, outputRate, eqCurrent[0]); break;
        case 1: eq[1].setPeak(kEqMidHz, outputRate, kEqMidQ, eqCurrent[1]); break;
        default: eq[2].setHighShelf(kEqHighHz, outputRate, eqCurrent[2]); break;
        }
    }

    const float target = filterAmount.load(std::memory_order_relaxed);
    const bool moved = approach(filterCurrent, target, 0.002f);
    const bool active = std::fabs(filterCurrent) >= kFilterDeadZone;
    if (active && (moved || rateChanged || !filterActive)) {
        const double depth = (std::fabs(filterCurrent) - kFilterDeadZone) / (1.0 - kFilterDeadZone);
        if (filterCurrent < 0.0f) {
            filter.setLowPass(20000.0 * std::pow(80.0 / 20000.0, depth), outputRate, kFilterQ);
        } else {
            filter.setHighPass(20.0 * std::pow(8000.0 / 20.0, depth), outputRate, kFilterQ);
        }
    }
    if (!active && filterActive) filter.reset();
    filterActive = active;
}

void Deck::renderChunk(float *busLeft, float *busRight, int frameCount, double outputRate,
                       float crossfaderGain) {
    const float outputGainTarget = fader.load(std::memory_order_relaxed) * crossfaderGain;
    const float trimTarget = trim.load(std::memory_order_relaxed);

    if (current == nullptr || current->frames == 0) {
        trimCurrent = trimTarget;
        outputGainCurrent = outputGainTarget;
        return;
    }

    updateFilters(outputRate);

    const double frames = static_cast<double>(current->frames);
    const float *sourceLeft = current->channel(0);
    const float *sourceRight = current->channel(1);

    const double targetRate =
        current->sampleRate / outputRate * tempo.load(std::memory_order_relaxed);
    rate = rate == 0.0 ? targetRate : rate + (targetRate - rate) * 0.25;

    const float playCoefficient =
        static_cast<float>(1.0 - std::exp(-1.0 / (kPlayRampSeconds * outputRate)));
    bool wantPlay = playing.load(std::memory_order_relaxed);

    float left[kChunkFrames];
    float right[kChunkFrames];

    for (int i = 0; i < frameCount; ++i) {
        float l = 0.0f, r = 0.0f;

        playGain += ((wantPlay ? 1.0f : 0.0f) - playGain) * playCoefficient;
        if (playGain > kSilentGain) {
            if (position >= frames) {
                // Reached the end: stop by ourselves.
                position = frames;
                playGain = 0.0f;
                wantPlay = false;
                playing.store(false, std::memory_order_relaxed);
            } else {
                sinc->read(sourceLeft, sourceRight, position, l, r);
                l *= playGain;
                r *= playGain;
                position += rate;
            }
        } else if (!wantPlay) {
            playGain = 0.0f;
        }

        if (tailRemaining > 0) {
            if (tailPosition < frames) {
                const float g = tailGain * static_cast<float>(tailRemaining) / kSeekFadeFrames;
                float tailLeft, tailRight;
                sinc->read(sourceLeft, sourceRight, tailPosition, tailLeft, tailRight);
                l += tailLeft * g;
                r += tailRight * g;
                tailPosition += rate;
            }
            --tailRemaining;
        }

        left[i] = l;
        right[i] = r;
    }

    const float trimStep = (trimTarget - trimCurrent) / static_cast<float>(frameCount);
    for (int i = 0; i < frameCount; ++i) {
        trimCurrent += trimStep;
        left[i] *= trimCurrent;
        right[i] *= trimCurrent;
    }
    trimCurrent = trimTarget;

    for (Biquad &band : eq) band.process(left, right, frameCount);
    if (filterActive) filter.process(left, right, frameCount);

    float peakLeft = 0.0f, peakRight = 0.0f;
    const float gainStep = (outputGainTarget - outputGainCurrent) / static_cast<float>(frameCount);
    for (int i = 0; i < frameCount; ++i) {
        peakLeft = std::max(peakLeft, std::fabs(left[i]));
        peakRight = std::max(peakRight, std::fabs(right[i]));
        outputGainCurrent += gainStep;
        busLeft[i] += left[i] * outputGainCurrent;
        busRight[i] += right[i] * outputGainCurrent;
    }
    outputGainCurrent = outputGainTarget;

    storeMax(peak[0], peakLeft);
    storeMax(peak[1], peakRight);
    positionSeconds.store(position / current->sampleRate, std::memory_order_relaxed);
}

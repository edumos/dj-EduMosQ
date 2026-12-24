#include "Sampler.h"

#include <algorithm>
#include <cmath>

SamplerSlot::~SamplerSlot() {
    delete pending.load();
    delete retired.load();
    delete current;
}

void SamplerSlot::load(DJTrack *sample) {
    collectGarbage();
    playing.store(false, std::memory_order_relaxed);
    delete pending.exchange(sample, std::memory_order_acq_rel);
}

void SamplerSlot::collectGarbage() {
    delete retired.exchange(nullptr, std::memory_order_acq_rel);
}

void SamplerSlot::trigger() {
    playing.store(true, std::memory_order_relaxed);
    triggerCount.fetch_add(1, std::memory_order_relaxed);
}

void SamplerSlot::stop() {
    stopCount.fetch_add(1, std::memory_order_relaxed);
}

void SamplerSlot::beginBlock() {
    bool adopted = false;
    if (retired.load(std::memory_order_acquire) == nullptr) {
        if (DJTrack *next = pending.exchange(nullptr, std::memory_order_acq_rel)) {
            retired.store(current, std::memory_order_release);
            current = next;
            active = false;
            fadeRemaining = 0;
            adopted = true;
        }
    }

    const int stops = stopCount.load(std::memory_order_relaxed);
    const int triggers = triggerCount.load(std::memory_order_relaxed);
    const bool stopped = stops != seenStops;
    const bool triggered = triggers != seenTriggers;
    seenStops = stops;
    seenTriggers = triggers;
    if (!stopped && !triggered && !adopted) return;

    if (active) {
        fadePosition = position;
        fadeRemaining = kFadeFrames;
    }
    // A stop and a hit in the same block: the hit wins.
    active = triggered && current != nullptr && current->frames > 0;
    position = 0.0;
    if (!active) playing.store(false, std::memory_order_relaxed);
}

void SamplerSlot::renderChunk(float *busLeft, float *busRight, int frameCount, double outputRate,
                              float gain) {
    if (current == nullptr || (!active && fadeRemaining == 0)) return;
    const double rate = current->sampleRate / outputRate;
    const double frames = static_cast<double>(current->frames);
    const float *left = current->channel(0);
    const float *right = current->channel(1);

    for (int i = 0; i < frameCount; ++i) {
        float l = 0.0f, r = 0.0f;
        if (active) {
            if (position >= frames) {
                active = false;
                // Leave the flag alone if the pad was hit again in the meantime.
                if (triggerCount.load(std::memory_order_relaxed) == seenTriggers) {
                    playing.store(false, std::memory_order_relaxed);
                }
            } else {
                sinc->read(left, right, position, l, r);
                position += rate;
            }
        }
        if (fadeRemaining > 0) {
            if (fadePosition < frames) {
                float fadeLeft, fadeRight;
                sinc->read(left, right, fadePosition, fadeLeft, fadeRight);
                const float g = static_cast<float>(fadeRemaining) / kFadeFrames;
                l += fadeLeft * g;
                r += fadeRight * g;
                fadePosition += rate;
            }
            --fadeRemaining;
        }
        busLeft[i] += l * gain;
        busRight[i] += r * gain;
    }
}

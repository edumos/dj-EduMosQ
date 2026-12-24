#ifndef DJCORE_SAMPLER_H
#define DJCORE_SAMPLER_H

#include "Deck.h"

// One pad of the sampler: plays a short sound from its start each time it is
// triggered. Uses the same lock-free hand-off as the decks.
class SamplerSlot {
public:
    ~SamplerSlot();

    // ---- Control side ----
    void load(DJTrack *sample); // takes ownership; must not be null
    void collectGarbage();
    void trigger();
    void stop();

    std::atomic<bool> playing{false};

    // ---- Audio thread ----
    void beginBlock();
    void renderChunk(float *busLeft, float *busRight, int frameCount, double outputRate, float gain);

private:
    static constexpr int kFadeFrames = 128;

    std::atomic<DJTrack *> pending{nullptr};
    std::atomic<DJTrack *> retired{nullptr};
    std::atomic<int> triggerCount{0};
    std::atomic<int> stopCount{0};

    DJTrack *current = nullptr;
    const SincTable *sinc = &sincTable();
    int seenTriggers = 0;
    int seenStops = 0;
    bool active = false;
    double position = 0.0;
    // Short fade of whatever was sounding when the pad was hit again or stopped.
    double fadePosition = 0.0;
    int fadeRemaining = 0;
};

#endif

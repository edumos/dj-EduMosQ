#ifndef DJCORE_DECK_H
#define DJCORE_DECK_H

#include "Biquad.h"
#include "DJCore.h"
#include "Effects.h"
#include "Resampler.h"

#include <atomic>
#include <cstdint>
#include <memory>

// Internal processing block size. Parameters are smoothed once per chunk.
constexpr int kChunkFrames = 64;

// Decoded audio held fully in memory. Each channel is padded with silence so
// the interpolator can read past both ends of the audio.
struct DJTrack {
    static constexpr int kPadBefore = SincTable::kHalf;
    static constexpr int kPadAfter = SincTable::kHalf;

    int64_t frames = 0;
    double sampleRate = 44100.0;
    // Shared, so that a twin of the track (see dj_track_share) can have its
    // stems worked out while this one is already playing.
    std::shared_ptr<float[]> storage[2];
    // Percussive part, when stems were prepared. The rest of the track is
    // what remains after taking this away from `storage`.
    std::unique_ptr<float[]> percussiveStorage[2];

    float *channel(int index) { return storage[index].get() + kPadBefore; }
    // Two mono parts taken out of what is not percussive: the bass (0) and
    // what sits in the middle of the stereo image in the range of a voice
    // (1). May be missing when memory was short: the stems then are two.
    std::unique_ptr<float[]> partStorage[2];

    bool hasStems() const { return percussiveStorage[0] != nullptr && percussiveStorage[1] != nullptr; }
    const float *percussive(int index) const { return percussiveStorage[index].get() + kPadBefore; }
    bool hasParts() const { return partStorage[0] != nullptr && partStorage[1] != nullptr; }
    const float *part(int index) const { return partStorage[index].get() + kPadBefore; }
};

// Adds to an atomic double (std::atomic<double>::fetch_add needs C++20).
inline void atomicAdd(std::atomic<double> &target, double amount) {
    double current = target.load(std::memory_order_relaxed);
    while (!target.compare_exchange_weak(current, current + amount, std::memory_order_relaxed)) {
    }
}

inline void storeMax(std::atomic<float> &target, float value) {
    float current = target.load(std::memory_order_relaxed);
    while (value > current &&
           !target.compare_exchange_weak(current, value, std::memory_order_relaxed)) {
    }
}

class Deck {
public:
    ~Deck();

    // ---- Control side (any non-realtime thread) ----
    void load(DJTrack *track); // takes ownership; must not be null
    // Takes ownership of a twin of the loaded track that now carries stems.
    // It replaces the track without moving the playhead; a twin of some
    // other track is thrown away.
    void adoptStems(DJTrack *twin);
    void collectGarbage();

    std::atomic<bool> playing{false};
    std::atomic<double> pendingSeekSeconds{-1.0}; // negative = no request
    std::atomic<float> tempo{1.0f};
    std::atomic<bool> keyLock{false};
    std::atomic<double> beatPeriodSeconds{0.0}; // 0 = no beat grid
    std::atomic<double> firstBeatSeconds{0.0};
    std::atomic<int> syncRequest{-1}; // index of the deck to align to, or -1
    std::atomic<double> pendingJumpSeconds{0.0}; // relative move, 0 = none

    // Loop region. `loopEpoch` changes whenever the loop is (re)defined.
    std::atomic<bool> loopActive{false};
    std::atomic<double> loopStartSeconds{0.0};
    std::atomic<double> loopEndSeconds{0.0};
    std::atomic<int> loopEpoch{0};

    std::atomic<bool> slip{false};
    std::atomic<double> slipPositionSeconds{-1.0}; // -1 = silent playhead not running
    std::atomic<bool> scratching{false};
    std::atomic<double> scratchDeltaSeconds{0.0};

    EffectUnit fx;

    std::atomic<float> stemGain[5] = {{1.0f}, {1.0f}, {1.0f}, {1.0f}, {1.0f}}; // see DJ_STEM_*
    std::atomic<bool> cue{false}; // pre-listen in the headphones
    std::atomic<float> trim{1.0f};
    std::atomic<float> fader{1.0f};
    std::atomic<float> filterAmount{0.0f};
    std::atomic<float> eqDecibels[3] = {{0.0f}, {0.0f}, {0.0f}};

    std::atomic<double> positionSeconds{0.0};
    std::atomic<double> durationSeconds{0.0};
    std::atomic<float> peak[2] = {{0.0f}, {0.0f}};

    // ---- Audio thread ----
    // Once per render call: adopts a newly loaded track and applies seeks.
    void beginBlock();
    // Shifts the playhead by less than a beat to match the master's beat phase.
    void alignBeatsTo(const Deck &master);
    // Adds up to kChunkFrames of this deck's output into the bus and, while
    // pre-listening, its pre-fader signal into the cue bus.
    void renderChunk(float *busLeft, float *busRight, float *cueLeft, float *cueRight, int frameCount,
                     double outputRate, float crossfaderGain);

private:
    static constexpr int kSeekFadeFrames = 256;

    void updateFilters(double outputRate);
    bool hasTrack() const { return current != nullptr && current->frames > 0; }
    void jump(double seconds);
    void jumpToFrame(double frame);
    void startTail();
    void resetStretch();
    void readTrack(double at, float &left, float &right) const;
    void readOrSilence(double at, float &left, float &right) const;
    void renderStretched(float &left, float &right, int segmentFrames, int overlapFrames);
    double findBestMatch(double nominal, double reference, double overlapSourceFrames) const;

    // Track hand-off. `pending` is written by the control side and taken by
    // the audio thread; `retired` is written by the audio thread and freed by
    // the control side. The audio thread never allocates or frees.
    std::atomic<DJTrack *> pending{nullptr};
    std::atomic<DJTrack *> retired{nullptr};
    std::atomic<DJTrack *> upgrade{nullptr};
    DJTrack *current = nullptr;
    const SincTable *sinc = &sincTable();

    // Playhead in track frames. With key lock on this is the nominal position;
    // the audio heard comes from the stretch heads, which stay within a few
    // milliseconds of it.
    double position = 0.0;
    double rate = 0.0;        // playhead advance per output frame; 0 = snap to target
    double naturalRate = 0.0; // advance per output frame at original speed
    float playGain = 0.0f; // declick ramp for play/pause

    int loopSeenEpoch = 0;

    // Slip: where playback would be had the loop or scratch not happened.
    bool slipDetached = false;
    double slipPosition = 0.0;

    // Scratch: the playhead follows `scratchTarget` like a damped spring, so
    // the coarse steps of touch events become smooth record movement.
    bool scratchActive = false;
    double scratchTarget = 0.0;

    // Short fade-out of the audio at the old position after a seek.
    double tailPosition = 0.0;
    double tailRate = 0.0;
    float tailGain = 0.0f;
    int tailRemaining = 0;

    // Key lock (time-stretch): plays short segments at original speed and
    // crossfades between them, choosing each new segment where the waveform
    // best continues the previous one.
    bool stretching = false;
    double headA = 0.0;         // read head of the current segment
    double headB = 0.0;         // read head of the incoming segment while crossfading
    int segmentCountdown = 0;   // output frames until the next segment is chosen
    int crossfadeRemaining = 0; // output frames left in the current crossfade
    int crossfadeLength = 1;

    float trimCurrent = 1.0f;
    float outputGainCurrent = 0.0f;
    float cueGainCurrent = 0.0f;

    // Stem mix for the current chunk. With rest = melody * other:
    // output = track * rest + percussive * (drums - rest)
    //        + melody * (bass part * (bass - other) + voice part * (vocals - other)).
    float drumsCurrent = 1.0f;
    float melodyCurrent = 1.0f;
    float bassCurrent = 1.0f;
    float vocalsCurrent = 1.0f;
    float otherCurrent = 1.0f;
    bool stemsActive = false;
    bool partsActive = false;

    Biquad eq[3];
    Biquad filter;
    float eqCurrent[3] = {0.0f, 0.0f, 0.0f};
    float filterCurrent = 0.0f;
    bool filterActive = false;
    double designedRate = 0.0; // output rate the coefficients were computed for
};

#endif

#ifndef DJCORE_EFFECTS_H
#define DJCORE_EFFECTS_H

#include "DJCore.h"

#include <atomic>
#include <cstdint>
#include <vector>

// One effect slot on a deck channel, after the EQ and filter and before the
// fader. All memory is allocated in the constructor; process() never allocates.
class EffectUnit {
public:
    EffectUnit();

    // ---- Control side ----
    std::atomic<int> type{DJ_FX_ECHO};
    std::atomic<bool> enabled{false};
    std::atomic<float> amount{0.5f}; // 0…1: how much of the effect is heard
    std::atomic<float> beats{1.0f};  // length of echo / sweep / gate cycle, in beats

    // ---- Audio thread ----
    // `beatSeconds` is the beat length as heard. `beatPosition` is the track
    // position in beats, used when `hasGrid` to keep the gate on the beat.
    void process(float *left, float *right, int frameCount, double sampleRate, double beatSeconds,
                 bool hasGrid, double beatPosition);

private:
    static constexpr int kDelayFrames = 1 << 18; // 5.4 s at 48 kHz
    static constexpr int kDelayMask = kDelayFrames - 1;
    static constexpr int kShortFrames = 1 << 11; // flanger
    static constexpr int kShortMask = kShortFrames - 1;
    static constexpr int kCombCount = 8;
    static constexpr int kAllpassCount = 4;
    static constexpr int kCombFrames = 4096;
    static constexpr int kAllpassFrames = 2048;
    static constexpr int kPhaserStages = 6;

    void reset();
    void echo(float *left, float *right, int frameCount, double sampleRate, double cycleSeconds);
    void reverb(float *left, float *right, int frameCount, double sampleRate);
    void flanger(float *left, float *right, int frameCount, double sampleRate, double cycleSeconds);
    void phaser(float *left, float *right, int frameCount, double sampleRate, double cycleSeconds);
    void gate(float *left, float *right, int frameCount, double sampleRate, double cycleSeconds,
              bool hasGrid, double cyclePosition);
    void crush(float *left, float *right, int frameCount, double sampleRate);

    int activeType = DJ_FX_NONE;
    bool clean = true;        // no audio held in any buffer
    int64_t tailFrames = 0;   // how much longer to keep processing after switch-off
    float send = 0.0f;        // 1 while on, 0 while off; ramped
    float sendStep = 0.0f;
    float level = 0.5f;       // smoothed `amount`
    float levelTarget = 0.5f;

    // Echo
    std::vector<float> delay[2];
    int delayWrite = 0;
    int64_t delayValid = 0; // frames written since reset; older ones read as silence
    double delayLength = 0.0;

    // Flanger
    std::vector<float> shortDelay[2];
    int shortWrite = 0;

    // Reverb
    struct Line {
        std::vector<float> buffer;
        int length = 1;
        int index = 0;
        float store = 0.0f;
    };
    Line combs[2][kCombCount];
    Line allpasses[2][kAllpassCount];
    double reverbRate = 0.0;

    // Phaser
    float phaserState[2][kPhaserStages] = {};
    float phaserFeedback[2] = {0.0f, 0.0f};

    // Shared by the modulated effects
    double lfoPhase = 0.0; // 0…1
    float gateGain = 1.0f;

    // Crusher
    float heldSample[2] = {0.0f, 0.0f};
    double holdCounter = 0.0;
};

#endif

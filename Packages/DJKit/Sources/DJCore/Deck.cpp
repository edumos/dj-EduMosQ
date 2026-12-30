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

// Key lock timing.
constexpr double kSegmentSeconds = 0.060;
constexpr double kOverlapSeconds = 0.010;
constexpr double kSearchSeconds = 0.012;
constexpr int kMaxCorrelationFrames = 1024;

// Loops shorter than this many track frames are ignored.
constexpr double kMinLoopFrames = 64.0;

// Scratch: time constant of the playhead following the finger, the fastest
// the record may move, and the speed (relative to normal) below which the
// output fades, as a stopped record is silent.
constexpr double kScratchFollowSeconds = 0.012;
constexpr double kScratchMaxSpeed = 8.0;
constexpr double kScratchSilentSpeed = 0.04;

// Moves `current` towards `target`; returns true if it changed.
inline bool approach(float &current, float target, float snapDistance) {
    if (current == target) return false;
    current += (target - current) * 0.3f;
    if (std::fabs(target - current) < snapDistance) current = target;
    return true;
}

inline double fraction(double x) {
    return x - std::floor(x);
}

} // namespace

Deck::~Deck() {
    delete pending.load();
    delete upgrade.load();
    delete retired.load();
    delete current;
}

void Deck::load(DJTrack *track) {
    collectGarbage();
    playing.store(false, std::memory_order_relaxed);
    pendingSeekSeconds.store(-1.0, std::memory_order_relaxed);
    syncRequest.store(-1, std::memory_order_relaxed);
    beatPeriodSeconds.store(0.0, std::memory_order_relaxed);
    loopActive.store(false, std::memory_order_relaxed);
    pendingJumpSeconds.store(0.0, std::memory_order_relaxed);
    durationSeconds.store(static_cast<double>(track->frames) / track->sampleRate,
                          std::memory_order_relaxed);
    positionSeconds.store(0.0, std::memory_order_relaxed);
    // If the audio thread never picked up the previous pending track, it is
    // still ours to free.
    delete pending.exchange(track, std::memory_order_acq_rel);
    // Stems on their way belonged to the track that is leaving.
    delete upgrade.exchange(nullptr, std::memory_order_acq_rel);
}

void Deck::adoptStems(DJTrack *twin) {
    collectGarbage();
    delete upgrade.exchange(twin, std::memory_order_acq_rel);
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
            slipDetached = false;
            scratchActive = false;
            resetStretch();
            for (Biquad &band : eq) band.reset();
            filter.reset();
        }
    }
    // The same audio, now with its stems: swapped in without a click, since
    // nothing that is playing changes.
    if (retired.load(std::memory_order_acquire) == nullptr
        && pending.load(std::memory_order_acquire) == nullptr) {
        if (DJTrack *twin = upgrade.exchange(nullptr, std::memory_order_acq_rel)) {
            const bool sameAudio = current != nullptr && twin->frames == current->frames
                && twin->storage[0] == current->storage[0] && twin->storage[1] == current->storage[1];
            if (sameAudio) {
                retired.store(current, std::memory_order_release);
                current = twin;
            } else {
                retired.store(twin, std::memory_order_release);
            }
        }
    }

    const double seek = pendingSeekSeconds.exchange(-1.0, std::memory_order_relaxed);
    if (seek >= 0.0) {
        jump(seek);
        slipPosition = position;
    }

    const double delta = pendingJumpSeconds.exchange(0.0, std::memory_order_relaxed);
    if (delta != 0.0 && hasTrack()) {
        const double frames = delta * current->sampleRate;
        jumpToFrame(position + frames);
        slipPosition += frames;
        scratchTarget += frames;
    }
}

void Deck::startTail() {
    if (playGain <= kSilentGain) return;
    tailPosition = stretching ? headA : position;
    tailRate = stretching ? naturalRate : rate;
    tailGain = playGain;
    tailRemaining = kSeekFadeFrames;
}

void Deck::jump(double seconds) {
    if (hasTrack()) jumpToFrame(seconds * current->sampleRate);
}

void Deck::jumpToFrame(double frame) {
    if (!hasTrack()) return;
    startTail();
    position = std::clamp(frame, 0.0, static_cast<double>(current->frames));
    playGain = 0.0f;
    resetStretch();
    positionSeconds.store(position / current->sampleRate, std::memory_order_relaxed);
}

void Deck::alignBeatsTo(const Deck &master) {
    if (!hasTrack() || !master.hasTrack()) return;
    double period = beatPeriodSeconds.load(std::memory_order_relaxed);
    double masterPeriod = master.beatPeriodSeconds.load(std::memory_order_relaxed);
    if (period <= 0.0 || masterPeriod <= 0.0) return;

    // If one deck runs at half or double the other's tempo, align every
    // second beat of the faster one.
    const double heard = period / tempo.load(std::memory_order_relaxed);
    const double masterHeard = masterPeriod / master.tempo.load(std::memory_order_relaxed);
    if (heard / masterHeard > 1.5) {
        masterPeriod *= 2.0;
    } else if (heard / masterHeard < 1.0 / 1.5) {
        period *= 2.0;
    }

    const double seconds = position / current->sampleRate;
    const double masterSeconds = master.position / master.current->sampleRate;
    const double phase =
        fraction((seconds - firstBeatSeconds.load(std::memory_order_relaxed)) / period);
    const double masterPhase = fraction(
        (masterSeconds - master.firstBeatSeconds.load(std::memory_order_relaxed)) / masterPeriod);

    double shift = masterPhase - phase;
    shift -= std::round(shift); // shortest way round: at most half a beat
    double target = seconds + shift * period;
    if (target < 0.0) target += period;
    jump(target);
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

// ------------------------------------------------------------- Key lock

void Deck::resetStretch() {
    headA = position;
    headB = position;
    crossfadeRemaining = 0;
    segmentCountdown = 0; // choose a segment on the next frame
}

// One frame of the track with the stem levels applied.
void Deck::readTrack(double at, float &left, float &right) const {
    sinc->read(current->channel(0), current->channel(1), at, left, right);
    if (!stemsActive) return;
    float percussiveLeft, percussiveRight;
    sinc->read(current->percussive(0), current->percussive(1), at, percussiveLeft, percussiveRight);
    const float rest = melodyCurrent * otherCurrent;
    const float extra = drumsCurrent - rest;
    left = left * rest + percussiveLeft * extra;
    right = right * rest + percussiveRight * extra;
    if (!partsActive) return;
    float bass, voice;
    sinc->read(current->part(0), current->part(1), at, bass, voice);
    const float middle = melodyCurrent * (bass * (bassCurrent - otherCurrent) + voice * (vocalsCurrent - otherCurrent));
    left += middle;
    right += middle;
}

void Deck::readOrSilence(double at, float &left, float &right) const {
    if (at < 0.0 || at >= static_cast<double>(current->frames)) {
        left = right = 0.0f;
        return;
    }
    readTrack(at, left, right);
}

// Finds where, near `nominal`, the track best matches what follows
// `reference`, so a crossfade from one to the other stays in phase.
double Deck::findBestMatch(double nominal, double reference, double overlapSourceFrames) const {
    const int64_t frames = current->frames;
    const double fallback = std::clamp(nominal, 0.0, static_cast<double>(frames - 1));

    const auto referenceIndex = static_cast<int64_t>(reference);
    const auto length = static_cast<int>(std::min<int64_t>(
        {static_cast<int64_t>(overlapSourceFrames), kMaxCorrelationFrames, frames - referenceIndex}));
    if (length < 64) return fallback;

    const auto search = static_cast<int64_t>(kSearchSeconds * current->sampleRate);
    const auto centre = static_cast<int64_t>(fallback);
    const int64_t low = std::max<int64_t>(centre - search, 0);
    const int64_t high = std::min<int64_t>(centre + search, frames - length);
    if (centre < low || centre > high) return fallback;

    const float *left = current->channel(0);
    const float *right = current->channel(1);

    // Every second sample is enough to judge the match and halves the cost.
    float referenceSamples[kMaxCorrelationFrames / 2];
    const int count = length / 2;
    for (int i = 0; i < count; ++i) {
        referenceSamples[i] = left[referenceIndex + 2 * i] + right[referenceIndex + 2 * i];
    }
    const auto score = [&](int64_t candidate) {
        float correlation = 0.0f, energy = 1.0e-9f;
        const float *l = left + candidate;
        const float *r = right + candidate;
        for (int i = 0; i < count; ++i) {
            const float sample = l[2 * i] + r[2 * i];
            correlation += referenceSamples[i] * sample;
            energy += sample * sample;
        }
        return correlation / std::sqrt(energy);
    };

    // Coarse pass outwards from the centre, so ties go to the smallest shift.
    int64_t best = centre;
    float bestScore = score(centre);
    for (int64_t distance = 2; distance <= search; distance += 2) {
        for (const int64_t candidate : {centre + distance, centre - distance}) {
            if (candidate < low || candidate > high) continue;
            const float value = score(candidate);
            if (value > bestScore) {
                bestScore = value;
                best = candidate;
            }
        }
    }
    for (const int64_t candidate : {best - 1, best + 1}) {
        if (candidate < low || candidate > high) continue;
        const float value = score(candidate);
        if (value > bestScore) {
            bestScore = value;
            best = candidate;
        }
    }

    // Keep the reference's sub-sample offset so the alignment found holds.
    return static_cast<double>(best) + (reference - static_cast<double>(referenceIndex));
}

void Deck::renderStretched(float &left, float &right, int segmentFrames, int overlapFrames) {
    readOrSilence(headA, left, right);
    headA += naturalRate;

    if (crossfadeRemaining > 0) {
        float incomingLeft, incomingRight;
        readOrSilence(headB, incomingLeft, incomingRight);
        headB += naturalRate;
        const float outgoing = static_cast<float>(crossfadeRemaining) / static_cast<float>(crossfadeLength);
        left = left * outgoing + incomingLeft * (1.0f - outgoing);
        right = right * outgoing + incomingRight * (1.0f - outgoing);
        if (--crossfadeRemaining == 0) {
            headA = headB;
            segmentCountdown = segmentFrames - overlapFrames;
        }
        return;
    }

    if (--segmentCountdown > 0) return;

    // Time for the next segment. The head has drifted from the playhead by
    // playing at original speed; aim half a segment's drift past the playhead
    // so the audio stays centred on it.
    const double nominal = position + 0.5 * segmentFrames * (rate - naturalRate);
    if (std::fabs(nominal - headA) < 1.0) {
        segmentCountdown = segmentFrames - overlapFrames; // at original speed: nothing to do
        return;
    }
    headB = findBestMatch(nominal, headA, overlapFrames * naturalRate);
    crossfadeLength = crossfadeRemaining = std::max(overlapFrames, 1);
}

// --------------------------------------------------------------- Render

void Deck::renderChunk(float *busLeft, float *busRight, float *cueLeft, float *cueRight,
                       int frameCount, double outputRate, float crossfaderGain) {
    const float outputGainTarget = fader.load(std::memory_order_relaxed) * crossfaderGain;
    const float trimTarget = trim.load(std::memory_order_relaxed);
    const float cueGainTarget = cue.load(std::memory_order_relaxed) ? 1.0f : 0.0f;

    if (!hasTrack()) {
        trimCurrent = trimTarget;
        outputGainCurrent = outputGainTarget;
        cueGainCurrent = cueGainTarget;
        return;
    }

    updateFilters(outputRate);

    approach(drumsCurrent, stemGain[DJ_STEM_DRUMS].load(std::memory_order_relaxed), 0.001f);
    approach(melodyCurrent, stemGain[DJ_STEM_MELODY].load(std::memory_order_relaxed), 0.001f);
    approach(bassCurrent, stemGain[DJ_STEM_BASS].load(std::memory_order_relaxed), 0.001f);
    approach(vocalsCurrent, stemGain[DJ_STEM_VOCALS].load(std::memory_order_relaxed), 0.001f);
    approach(otherCurrent, stemGain[DJ_STEM_OTHER].load(std::memory_order_relaxed), 0.001f);
    partsActive = current->hasStems() && current->hasParts()
        && (bassCurrent != otherCurrent || vocalsCurrent != otherCurrent);
    stemsActive = current->hasStems()
        && (drumsCurrent != 1.0f || melodyCurrent != 1.0f || otherCurrent != 1.0f || partsActive);

    const double frames = static_cast<double>(current->frames);
    const double trackRate = current->sampleRate;
    naturalRate = trackRate / outputRate;
    const double targetRate = naturalRate * tempo.load(std::memory_order_relaxed);
    bool wantPlay = playing.load(std::memory_order_relaxed);

    const double loopStart = loopStartSeconds.load(std::memory_order_relaxed) * trackRate;
    const double loopEnd =
        std::min(loopEndSeconds.load(std::memory_order_relaxed) * trackRate, frames);
    const bool looping =
        loopActive.load(std::memory_order_relaxed) && loopEnd - loopStart >= kMinLoopFrames;

    // Scratch: on the first chunk the record is held where it is.
    const bool wantScratch = scratching.load(std::memory_order_relaxed);
    const double scratchDelta = scratchDeltaSeconds.exchange(0.0, std::memory_order_relaxed);
    if (wantScratch && !scratchActive) {
        scratchTarget = position;
        if (!wantPlay) rate = 0.0;
    }
    if (!wantScratch && scratchActive && !wantPlay) {
        // Let go of a paused deck: it stays where the hand left it.
        if (std::fabs(rate) > kScratchSilentSpeed * naturalRate) startTail();
        playGain = 0.0f;
    }
    scratchActive = wantScratch;
    if (scratchActive) {
        scratchTarget = std::clamp(scratchTarget + scratchDelta * trackRate, 0.0, frames);
    }

    // Slip: start the silent playhead when a loop or scratch begins, and
    // continue from it when they end.
    const bool slipOn = slip.load(std::memory_order_relaxed);
    const bool detach = slipOn && (looping || scratchActive);
    if (detach && !slipDetached) {
        slipPosition = position;
    } else if (!detach && slipDetached && slipOn) {
        jumpToFrame(slipPosition);
        rate = targetRate;
    }
    slipDetached = detach;

    // A loop defined behind the playhead pulls it in straight away.
    const int epoch = loopEpoch.load(std::memory_order_relaxed);
    if (epoch != loopSeenEpoch) {
        loopSeenEpoch = epoch;
        if (looping && !scratchActive && position >= loopEnd) {
            jumpToFrame(loopStart + std::fmod(position - loopStart, loopEnd - loopStart));
        }
    }

    if (!scratchActive) rate = rate == 0.0 ? targetRate : rate + (targetRate - rate) * 0.25;

    const bool wantStretch = keyLock.load(std::memory_order_relaxed) && !scratchActive;
    if (wantStretch != stretching) {
        // Switching mode changes the pitch at once; fade across the switch.
        startTail();
        playGain = 0.0f;
        stretching = wantStretch;
        resetStretch();
    }
    const int segmentFrames = static_cast<int>(kSegmentSeconds * outputRate);
    const int overlapFrames = static_cast<int>(kOverlapSeconds * outputRate);

    const float playCoefficient =
        static_cast<float>(1.0 - std::exp(-1.0 / (kPlayRampSeconds * outputRate)));
    const double spring = 1.0 / (kScratchFollowSeconds * outputRate);
    const double scratchMaxRate = kScratchMaxSpeed * naturalRate;
    const double scratchGainSlope = 1.0 / (kScratchSilentSpeed * naturalRate);

    float left[kChunkFrames];
    float right[kChunkFrames];

    for (int i = 0; i < frameCount; ++i) {
        float l = 0.0f, r = 0.0f;

        const bool audible = wantPlay || scratchActive;
        playGain += ((audible ? 1.0f : 0.0f) - playGain) * playCoefficient;
        if (playGain > kSilentGain) {
            if (scratchActive) {
                readOrSilence(position, l, r);
                // Critically damped spring towards the finger.
                rate += spring * spring * (scratchTarget - position) - 2.0 * spring * rate;
                rate = std::clamp(rate, -scratchMaxRate, scratchMaxRate);
                position = std::clamp(position + rate, 0.0, frames);
                const auto gain =
                    playGain * static_cast<float>(std::min(1.0, std::fabs(rate) * scratchGainSlope));
                l *= gain;
                r *= gain;
            } else if (position >= frames) {
                // Reached the end: stop by ourselves.
                position = frames;
                playGain = 0.0f;
                wantPlay = false;
                playing.store(false, std::memory_order_relaxed);
            } else {
                if (stretching) {
                    renderStretched(l, r, segmentFrames, overlapFrames);
                } else {
                    readTrack(position, l, r);
                }
                l *= playGain;
                r *= playGain;
                const double before = position;
                position += rate;
                if (looping && before < loopEnd && position >= loopEnd) {
                    jumpToFrame(loopStart + (position - loopEnd));
                }
            }
        } else if (!audible) {
            playGain = 0.0f;
        }

        if (tailRemaining > 0) {
            float tailLeft, tailRight;
            readOrSilence(tailPosition, tailLeft, tailRight);
            const float g = tailGain * static_cast<float>(tailRemaining) / kSeekFadeFrames;
            l += tailLeft * g;
            r += tailRight * g;
            tailPosition += tailRate;
            --tailRemaining;
        }

        left[i] = l;
        right[i] = r;
    }

    if (slipDetached) {
        if (wantPlay) slipPosition = std::min(slipPosition + targetRate * frameCount, frames);
        slipPositionSeconds.store(slipPosition / trackRate, std::memory_order_relaxed);
    } else {
        slipPositionSeconds.store(-1.0, std::memory_order_relaxed);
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

    const double beatPeriod = beatPeriodSeconds.load(std::memory_order_relaxed);
    const bool hasGrid = beatPeriod > 0.0;
    const double heardSpeed = std::max<double>(tempo.load(std::memory_order_relaxed), 0.1);
    fx.process(left, right, frameCount, outputRate, hasGrid ? beatPeriod / heardSpeed : 0.5, hasGrid,
               hasGrid ? (position / trackRate - firstBeatSeconds.load(std::memory_order_relaxed)) /
                             beatPeriod
                       : 0.0);

    float peakLeft = 0.0f, peakRight = 0.0f;
    const float gainStep = (outputGainTarget - outputGainCurrent) / static_cast<float>(frameCount);
    const float cueStep = (cueGainTarget - cueGainCurrent) / static_cast<float>(frameCount);
    for (int i = 0; i < frameCount; ++i) {
        peakLeft = std::max(peakLeft, std::fabs(left[i]));
        peakRight = std::max(peakRight, std::fabs(right[i]));
        outputGainCurrent += gainStep;
        cueGainCurrent += cueStep;
        busLeft[i] += left[i] * outputGainCurrent;
        busRight[i] += right[i] * outputGainCurrent;
        cueLeft[i] += left[i] * cueGainCurrent;
        cueRight[i] += right[i] * cueGainCurrent;
    }
    outputGainCurrent = outputGainTarget;
    cueGainCurrent = cueGainTarget;

    storeMax(peak[0], peakLeft);
    storeMax(peak[1], peakRight);
    positionSeconds.store(std::min(position, frames) / current->sampleRate,
                          std::memory_order_relaxed);
}

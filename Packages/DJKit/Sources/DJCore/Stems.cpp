// Harmonic/percussive separation by median filtering of the spectrogram
// (after Fitzgerald, 2010): sustained notes are ridges along time, drum hits
// are ridges along frequency. A median along one direction keeps one kind and
// rejects the other; the ratio of the two gives a soft mask.
//
// What is not percussive is then split further, without any learned model:
// the bass by frequency, and a rough "voice" as whatever is the same in both
// channels (the middle of the stereo image) in the range a voice sings in.
// Instruments mixed to the middle in that range come along with the voice.
#include "DJCore.h"

#include "Deck.h"
#include "FFT.h"

#include <algorithm>
#include <cmath>
#include <new>
#include <vector>

namespace {

constexpr int kSize = 2048;
constexpr int kHop = kSize / 4;
constexpr int kBins = kSize / 2 + 1;
constexpr int kTimeSpan = 17; // frames, about 0.2 s
constexpr int kTimeHalf = kTimeSpan / 2;
constexpr int kBinHalf = 8;
// Hann analysis and synthesis windows at 75 % overlap add up to this.
constexpr float kOverlapGain = 1.5f;

// 0 below `from`, 1 above `to`, smooth in between.
float rise(double x, double from, double to) {
    const double t = std::clamp((x - from) / (to - from), 0.0, 1.0);
    return static_cast<float>(t * t * (3.0 - 2.0 * t));
}

float medianOf(float *values, int count) {
    std::nth_element(values, values + count / 2, values + count);
    return values[count / 2];
}

} // namespace

int64_t dj_track_get_frame_count(const DJTrack *track) {
    return track != nullptr ? track->frames : 0;
}

double dj_track_get_sample_rate(const DJTrack *track) {
    return track != nullptr ? track->sampleRate : 0.0;
}

bool dj_track_has_stems(const DJTrack *track) {
    return track != nullptr && track->hasStems();
}

bool dj_track_separate_stems(DJTrack *track) {
    if (track == nullptr) return false;
    if (track->hasStems()) return true;
    const int64_t frames = track->frames;
    const size_t padded = static_cast<size_t>(frames) + DJTrack::kPadBefore + DJTrack::kPadAfter;

    std::unique_ptr<float[]> output[2];
    for (auto &channel : output) {
        channel.reset(new (std::nothrow) float[padded]());
        if (!channel) return false;
    }
    float *out[2] = {output[0].get() + DJTrack::kPadBefore, output[1].get() + DJTrack::kPadBefore};

    // The bass and the voice: left out, not failed, when memory is short.
    std::unique_ptr<float[]> parts[2];
    parts[0].reset(new (std::nothrow) float[padded]());
    parts[1].reset(new (std::nothrow) float[padded]());
    const bool splitsParts = parts[0] != nullptr && parts[1] != nullptr;
    float *part[2] = {
        splitsParts ? parts[0].get() + DJTrack::kPadBefore : nullptr,
        splitsParts ? parts[1].get() + DJTrack::kPadBefore : nullptr,
    };
    // How much of each bin belongs to the bass and to the range of a voice.
    std::vector<float> bassWeight(kBins), voiceWeight(kBins);
    for (int b = 0; b < kBins; ++b) {
        const double hertz = b * track->sampleRate / kSize;
        bassWeight[b] = 1.0f - rise(hertz, 150.0, 260.0);
        voiceWeight[b] = (1.0f - bassWeight[b]) * (1.0f - 0.7f * rise(hertz, 4500.0, 9000.0));
    }
    const float *in[2] = {track->channel(0), track->channel(1)};

    FFT fft(kSize);
    const std::vector<float> &window = fft.hann();

    // The last kTimeSpan frames: spectra of both channels and mono magnitudes.
    struct Frame {
        std::vector<float> re[2], im[2], magnitude;
        int64_t start = 0;
        bool valid = false;
    };
    std::vector<Frame> ring(kTimeSpan);
    for (Frame &frame : ring) {
        for (int c = 0; c < 2; ++c) {
            frame.re[c].resize(kSize);
            frame.im[c].resize(kSize);
        }
        frame.magnitude.assign(kBins, 0.0f);
    }
    std::vector<float> harmonic(kBins), mask(kBins);
    float scratch[kTimeSpan];

    // Frames start before the audio and run past its end, so every sample is
    // covered by four windows. Then kTimeHalf empty frames flush the ring.
    const int64_t frameCount = (frames + kSize) / kHop + 1;
    for (int64_t index = 0; index < frameCount + kTimeHalf; ++index) {
        Frame &incoming = ring[static_cast<size_t>(index % kTimeSpan)];
        incoming.start = index * kHop - (kSize - kHop);
        incoming.valid = index < frameCount;
        if (incoming.valid) {
            for (int c = 0; c < 2; ++c) {
                std::vector<float> &re = fft.real();
                std::vector<float> &im = fft.imag();
                for (int i = 0; i < kSize; ++i) {
                    const int64_t at = incoming.start + i;
                    re[i] = at >= 0 && at < frames ? in[c][at] * window[i] : 0.0f;
                    im[i] = 0.0f;
                }
                fft.forward();
                incoming.re[c] = re;
                incoming.im[c] = im;
            }
            for (int b = 0; b < kBins; ++b) {
                const float re = incoming.re[0][b] + incoming.re[1][b];
                const float im = incoming.im[0][b] + incoming.im[1][b];
                incoming.magnitude[b] = std::sqrt(re * re + im * im);
            }
        } else {
            std::fill(incoming.magnitude.begin(), incoming.magnitude.end(), 0.0f);
        }

        // The frame in the middle of the ring now has neighbours on both sides.
        const int64_t centreIndex = index - kTimeHalf;
        if (centreIndex < 0) continue;
        Frame &centre = ring[static_cast<size_t>(centreIndex % kTimeSpan)];
        if (!centre.valid) continue;

        for (int b = 0; b < kBins; ++b) {
            for (int t = 0; t < kTimeSpan; ++t) scratch[t] = ring[t].magnitude[b];
            harmonic[b] = medianOf(scratch, kTimeSpan);
        }
        for (int b = 0; b < kBins; ++b) {
            const int low = std::max(b - kBinHalf, 0);
            const int high = std::min(b + kBinHalf, kBins - 1);
            const int count = high - low + 1;
            for (int i = 0; i < count; ++i) scratch[i] = centre.magnitude[low + i];
            const float percussive = medianOf(scratch, count);
            const float p = percussive * percussive;
            const float h = harmonic[b] * harmonic[b];
            mask[b] = p / (p + h + 1.0e-12f);
        }

        for (int c = 0; c < 2; ++c) {
            std::vector<float> &re = fft.real();
            std::vector<float> &im = fft.imag();
            for (int b = 0; b < kBins; ++b) {
                re[b] = centre.re[c][b] * mask[b];
                im[b] = centre.im[c][b] * mask[b];
            }
            for (int b = kBins; b < kSize; ++b) { // mirror half, same mask
                re[b] = centre.re[c][b] * mask[kSize - b];
                im[b] = centre.im[c][b] * mask[kSize - b];
            }
            fft.inverse();
            for (int i = 0; i < kSize; ++i) {
                const int64_t at = centre.start + i;
                if (at >= 0 && at < frames) out[c][at] += re[i] * window[i] / kOverlapGain;
            }
        }
        if (!splitsParts) continue;

        for (int p = 0; p < 2; ++p) {
            std::vector<float> &re = fft.real();
            std::vector<float> &im = fft.imag();
            for (int b = 0; b < kBins; ++b) {
                const float lr = centre.re[0][b], li = centre.im[0][b];
                const float rr = centre.re[1][b], ri = centre.im[1][b];
                float weight = (1.0f - mask[b]) * (p == 0 ? bassWeight[b] : voiceWeight[b]);
                if (p == 1) {
                    // 1 where both channels carry the same thing, 0 where
                    // it is on one side only or out of phase.
                    const float power = 0.5f * (lr * lr + li * li + rr * rr + ri * ri);
                    const float same = std::max(lr * rr + li * ri, 0.0f) / (power + 1.0e-12f);
                    weight *= same * same;
                }
                re[b] = 0.5f * (lr + rr) * weight;
                im[b] = 0.5f * (li + ri) * weight;
            }
            for (int b = kBins; b < kSize; ++b) { // a real signal: the mirror half
                re[b] = re[kSize - b];
                im[b] = -im[kSize - b];
            }
            fft.inverse();
            for (int i = 0; i < kSize; ++i) {
                const int64_t at = centre.start + i;
                if (at >= 0 && at < frames) part[p][at] += re[i] * window[i] / kOverlapGain;
            }
        }
    }

    track->percussiveStorage[0] = std::move(output[0]);
    track->percussiveStorage[1] = std::move(output[1]);
    if (splitsParts) {
        track->partStorage[0] = std::move(parts[0]);
        track->partStorage[1] = std::move(parts[1]);
    }
    return true;
}

// MARK: - With a trained model

namespace {

constexpr int kModelSize = 4096;
constexpr int kModelHop = kModelSize / 4;
constexpr int kModelHalf = kModelSize / 2 + 1;
constexpr int kModelParts = 4; // vocals, drums, bass, other
constexpr float kModelEpsilon = 1.0e-10f;

} // namespace

bool dj_track_separate_stems_with_model(DJTrack *track, DJStemEstimator estimate, void *context) {
    if (track == nullptr || estimate == nullptr) return false;
    if (track->hasStems()) return true;
    const int64_t frames = track->frames;
    const size_t padded = static_cast<size_t>(frames) + DJTrack::kPadBefore + DJTrack::kPadAfter;
    const int T = DJ_STEM_MODEL_FRAMES, F = DJ_STEM_MODEL_BINS;

    // Drums in stereo, then the bass and the voice in mono.
    std::unique_ptr<float[]> storage[4];
    for (auto &channel : storage) {
        channel.reset(new (std::nothrow) float[padded]());
        if (!channel) return false;
    }
    float *out[4];
    for (int i = 0; i < 4; ++i) out[i] = storage[i].get() + DJTrack::kPadBefore;
    const float *in[2] = {track->channel(0), track->channel(1)};

    // One stretch at a time: its spectra, what goes to the model and what comes back.
    std::unique_ptr<float[]> re[2], im[2], mix, estimates;
    for (int c = 0; c < 2; ++c) {
        re[c].reset(new (std::nothrow) float[static_cast<size_t>(T) * kModelHalf]);
        im[c].reset(new (std::nothrow) float[static_cast<size_t>(T) * kModelHalf]);
        if (!re[c] || !im[c]) return false;
    }
    mix.reset(new (std::nothrow) float[static_cast<size_t>(T) * F * 2]);
    estimates.reset(new (std::nothrow) float[static_cast<size_t>(T) * F * 2 * kModelParts]);
    if (!mix || !estimates) return false;

    FFT fft(kModelSize);
    const std::vector<float> &window = fft.hann();
    // Hann twice, a quarter apart, adds up to 1.5.
    const float gain = 1.0f / 1.5f;

    // Frames start before the audio and run past its end, so every sample is
    // covered by four windows.
    const int64_t frameCount = (frames + kModelSize) / kModelHop + 1;
    for (int64_t first = 0; first < frameCount; first += T) {
        const int count = static_cast<int>(std::min<int64_t>(T, frameCount - first));
        for (int t = 0; t < T; ++t) {
            const int64_t start = (first + t) * kModelHop - (kModelSize - kModelHop);
            for (int c = 0; c < 2; ++c) {
                float *frameRe = re[c].get() + static_cast<size_t>(t) * kModelHalf;
                float *frameIm = im[c].get() + static_cast<size_t>(t) * kModelHalf;
                if (t >= count) { // past the end: silence
                    std::fill(frameRe, frameRe + kModelHalf, 0.0f);
                    std::fill(frameIm, frameIm + kModelHalf, 0.0f);
                } else {
                    std::vector<float> &r = fft.real();
                    std::vector<float> &i = fft.imag();
                    for (int n = 0; n < kModelSize; ++n) {
                        const int64_t at = start + n;
                        r[n] = at >= 0 && at < frames ? in[c][at] * window[n] : 0.0f;
                        i[n] = 0.0f;
                    }
                    fft.forward();
                    std::copy(r.begin(), r.begin() + kModelHalf, frameRe);
                    std::copy(i.begin(), i.begin() + kModelHalf, frameIm);
                }
                float *magnitude = mix.get() + (static_cast<size_t>(t) * F) * 2 + c;
                for (int b = 0; b < F; ++b) {
                    magnitude[static_cast<size_t>(b) * 2] = std::sqrt(frameRe[b] * frameRe[b] + frameIm[b] * frameIm[b]);
                }
            }
        }

        if (!estimate(context, mix.get(), estimates.get())) return false;

        for (int t = 0; t < count; ++t) {
            const int64_t start = (first + t) * kModelHop - (kModelSize - kModelHop);
            const float *frame = estimates.get() + static_cast<size_t>(t) * F * 2 * kModelParts;
            // What to rebuild: drums left, drums right, bass, voice.
            for (int target = 0; target < 4; ++target) {
                std::vector<float> &r = fft.real();
                std::vector<float> &i = fft.imag();
                for (int b = 0; b < kModelHalf; ++b) {
                    float valueRe = 0.0f, valueIm = 0.0f;
                    if (b < F) {
                        // Each part's share of the energy the model sees in the bin.
                        const float *bin = frame + static_cast<size_t>(b) * 2 * kModelParts;
                        const int part = target < 2 ? 1 : target == 2 ? 2 : 0;
                        for (int c = 0; c < 2; ++c) {
                            if (target < 2 && c != target) continue;
                            float total = kModelEpsilon;
                            for (int p = 0; p < kModelParts; ++p) total += bin[p * 2 + c] * bin[p * 2 + c];
                            const float own = bin[part * 2 + c];
                            const float share = (own * own + kModelEpsilon / kModelParts) / total;
                            // Mono parts are the mean of the two channels.
                            const float weight = target < 2 ? share : 0.5f * share;
                            valueRe += weight * re[c][static_cast<size_t>(t) * kModelHalf + b];
                            valueIm += weight * im[c][static_cast<size_t>(t) * kModelHalf + b];
                        }
                    }
                    r[b] = valueRe;
                    i[b] = valueIm;
                }
                for (int b = kModelHalf; b < kModelSize; ++b) { // a real signal: the mirror half
                    r[b] = r[kModelSize - b];
                    i[b] = -i[kModelSize - b];
                }
                fft.inverse();
                for (int n = 0; n < kModelSize; ++n) {
                    const int64_t at = start + n;
                    if (at >= 0 && at < frames) out[target][at] += r[n] * window[n] * gain;
                }
            }
        }
    }

    track->percussiveStorage[0] = std::move(storage[0]);
    track->percussiveStorage[1] = std::move(storage[1]);
    track->partStorage[0] = std::move(storage[2]);
    track->partStorage[1] = std::move(storage[3]);
    return true;
}

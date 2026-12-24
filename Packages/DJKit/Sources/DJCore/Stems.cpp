// Harmonic/percussive separation by median filtering of the spectrogram
// (after Fitzgerald, 2010): sustained notes are ridges along time, drum hits
// are ridges along frequency. A median along one direction keeps one kind and
// rejects the other; the ratio of the two gives a soft mask.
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

float medianOf(float *values, int count) {
    std::nth_element(values, values + count / 2, values + count);
    return values[count / 2];
}

} // namespace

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
    }

    track->percussiveStorage[0] = std::move(output[0]);
    track->percussiveStorage[1] = std::move(output[1]);
    return true;
}

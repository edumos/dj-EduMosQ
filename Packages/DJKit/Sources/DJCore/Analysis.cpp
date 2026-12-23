// Offline track analysis: tempo and beat grid, musical key, waveform summary.
// Runs on a background thread; nothing here is realtime-safe.
#include "DJCore.h"

#include "Biquad.h"
#include "Deck.h"
#include "FFT.h"

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <new>
#include <vector>

struct DJAnalysis {
    double bpm = 0.0;
    double firstBeat = 0.0;
    int32_t key = -1;
    double waveformRate = 0.0;
    std::vector<uint8_t> waveform; // low, mid, high per column
};

namespace {

constexpr double kMinBpm = 75.0;
constexpr double kMaxBpm = 185.0;
constexpr double kMinAnalysisSeconds = 5.0;

// ------------------------------------------------------------------ Tempo

constexpr int kOnsetFftSize = 1024;
constexpr double kOnsetRate = 200.0; // envelope frames per second, approximately
// Where in the analysis window an onset produces its largest flux, as a
// fraction of the window length. Calibrated against synthetic clicks.
constexpr double kOnsetWindowPosition = 0.72;

constexpr double kLowBandHz = 200.0;

struct OnsetEnvelope {
    std::vector<float> full; // all frequencies: every kind of onset
    std::vector<float> low;  // bass only: mostly the kick drum
    int hop = 0;
};

// Subtracts a one-second moving average and keeps what rises above it.
std::vector<float> removeLocalMean(const std::vector<float> &flux, int64_t radius) {
    const auto frameCount = static_cast<int64_t>(flux.size());
    std::vector<float> result(flux.size());
    double running = 0.0;
    int64_t count = 0, lo = 0, hi = 0;
    for (int64_t i = 0; i < frameCount; ++i) {
        while (hi < frameCount && hi <= i + radius) {
            running += flux[static_cast<size_t>(hi++)];
            ++count;
        }
        while (lo < i - radius) {
            running -= flux[static_cast<size_t>(lo++)];
            --count;
        }
        const float mean = static_cast<float>(running / static_cast<double>(count));
        result[static_cast<size_t>(i)] = std::max(0.0f, flux[static_cast<size_t>(i)] - mean);
    }
    return result;
}

// Spectral flux: how much the log spectrum grew since the previous frame.
OnsetEnvelope onsetEnvelope(DJTrack &track) {
    OnsetEnvelope envelope;
    envelope.hop = std::max(1, static_cast<int>(std::lround(track.sampleRate / kOnsetRate)));
    const int64_t frameCount = (track.frames - kOnsetFftSize) / envelope.hop + 1;
    if (frameCount < 8) return envelope;

    FFT fft(kOnsetFftSize);
    const int bins = kOnsetFftSize / 2 + 1;
    std::vector<float> magnitude(bins), previous(bins, 0.0f);
    const int lowBins = std::max(2, static_cast<int>(kLowBandHz * kOnsetFftSize / track.sampleRate) + 1);
    std::vector<float> flux(static_cast<size_t>(frameCount));
    std::vector<float> lowFlux(static_cast<size_t>(frameCount));
    const float *left = track.channel(0);
    const float *right = track.channel(1);

    for (int64_t frame = 0; frame < frameCount; ++frame) {
        const int64_t start = frame * envelope.hop;
        fft.magnitudes(left + start, right + start, magnitude.data());
        float sum = 0.0f, lowSum = 0.0f;
        for (int b = 0; b < bins; ++b) {
            const float compressed = std::log1p(100.0f * magnitude[b]);
            const float rise = std::max(0.0f, compressed - previous[b]);
            sum += rise;
            if (b < lowBins) lowSum += rise;
            previous[b] = compressed;
        }
        flux[static_cast<size_t>(frame)] = sum;
        lowFlux[static_cast<size_t>(frame)] = lowSum;
    }

    const int64_t radius = static_cast<int64_t>(0.5 * track.sampleRate / envelope.hop);
    envelope.full = removeLocalMean(flux, radius);
    envelope.low = removeLocalMean(lowFlux, radius);
    return envelope;
}

double autocorrelation(const std::vector<float> &x, size_t lag) {
    if (lag >= x.size()) return 0.0;
    double sum = 0.0;
    const size_t count = x.size() - lag;
    for (size_t i = 0; i < count; ++i) sum += static_cast<double>(x[i]) * x[i + lag];
    return sum / static_cast<double>(count);
}

struct Fold {
    double score = 0.0;
    double phase = 0.0;    // envelope frames from the start to a beat
    double contrast = 0.0; // tallest bin relative to the average bin
};

// Folds the envelope onto one beat period. If the period is right, onsets
// from the whole track pile up in the same bin; a slightly wrong period
// smears them out. Returns the height and position of the tallest bin.
Fold foldAtPeriod(const std::vector<float> &envelope, double period, std::vector<double> &bins) {
    const int binCount = static_cast<int>(period) + 1;
    bins.assign(static_cast<size_t>(binCount), 0.0);
    double position = 0.0;
    for (const float value : envelope) {
        bins[static_cast<size_t>(position)] += value;
        position += 1.0;
        if (position >= period) position -= period;
    }

    Fold best;
    int bestBin = 0;
    auto smoothed = [&](int index) {
        const int before = (index + binCount - 1) % binCount;
        const int after = (index + 1) % binCount;
        return 0.25 * bins[static_cast<size_t>(before)] + 0.5 * bins[static_cast<size_t>(index)] +
               0.25 * bins[static_cast<size_t>(after)];
    };
    for (int b = 0; b < binCount; ++b) {
        const double value = smoothed(b);
        if (value > best.score) {
            best.score = value;
            bestBin = b;
        }
    }

    // Parabolic interpolation for a sub-bin phase.
    const double before = smoothed((bestBin + binCount - 1) % binCount);
    const double after = smoothed((bestBin + 1) % binCount);
    const double curvature = before - 2.0 * best.score + after;
    const double shift = curvature < 0.0 ? 0.5 * (before - after) / curvature : 0.0;
    best.phase = bestBin + 0.5 + shift;

    double total = 0.0;
    for (const double value : bins) total += value;
    best.contrast = total > 0.0 ? best.score * binCount / total : 0.0;
    return best;
}

void detectTempo(DJTrack &track, DJAnalysis &result) {
    const OnsetEnvelope envelope = onsetEnvelope(track);
    if (envelope.full.empty()) return;
    const double envelopeRate = track.sampleRate / envelope.hop;

    // Stage 1: coarse beat period from the autocorrelation, which tolerates
    // an imprecise period. Rhythms repeat at several related periods (half
    // beats, beat and a half, two beats); take the shortest one in range that
    // is nearly as strong as the strongest.
    const auto minLag = static_cast<size_t>(std::floor(envelopeRate * 60.0 / kMaxBpm));
    const auto maxLag = static_cast<size_t>(std::ceil(envelopeRate * 60.0 / kMinBpm));
    std::vector<double> correlation(maxLag + 2, 0.0);
    double strongest = 0.0;
    for (size_t lag = minLag; lag <= maxLag + 1; ++lag) {
        correlation[lag] = autocorrelation(envelope.full, lag);
        if (lag <= maxLag) strongest = std::max(strongest, correlation[lag]);
    }
    if (strongest <= 0.0) return;

    size_t coarseLag = minLag;
    while (coarseLag < maxLag && correlation[coarseLag] < 0.75 * strongest) ++coarseLag;
    while (coarseLag < maxLag && correlation[coarseLag + 1] > correlation[coarseLag]) ++coarseLag;

    // Stage 2: fine search around the coarse period. The envelope is blurred
    // slightly so the score varies smoothly with the period.
    std::vector<float> blurred(envelope.full.size(), 0.0f);
    constexpr float kKernel[5] = {1.0f / 9, 2.0f / 9, 3.0f / 9, 2.0f / 9, 1.0f / 9};
    for (size_t i = 2; i + 2 < blurred.size(); ++i) {
        for (int k = 0; k < 5; ++k) blurred[i] += kKernel[k] * envelope.full[i + static_cast<size_t>(k) - 2];
    }

    std::vector<double> bins;
    double bestPeriod = static_cast<double>(coarseLag);
    Fold best;
    const double low = bestPeriod * 0.985, high = bestPeriod * 1.015;
    const double step = bestPeriod * 2.5e-5;
    for (double period = low; period <= high; period += step) {
        const Fold fold = foldAtPeriod(blurred, period, bins);
        if (fold.score > best.score) {
            best = fold;
            bestPeriod = period;
        }
    }
    if (best.score <= 0.0) return;

    // Most produced music has a whole-number tempo: prefer it when it fits
    // essentially as well as the best fractional one.
    double bpm = envelopeRate * 60.0 / bestPeriod;
    const double rounded = std::round(bpm);
    if (std::fabs(bpm - rounded) < 0.08) {
        const double roundedPeriod = envelopeRate * 60.0 / rounded;
        if (foldAtPeriod(blurred, roundedPeriod, bins).score >= 0.97 * best.score) {
            bestPeriod = roundedPeriod;
            bpm = rounded;
        }
    }

    // Beat phase: where the bass onsets fall if the track has a clear kick,
    // otherwise where onsets of any kind fall.
    Fold phase = foldAtPeriod(envelope.low, bestPeriod, bins);
    if (phase.contrast < 3.0) phase = foldAtPeriod(envelope.full, bestPeriod, bins);

    const double beatSeconds = 60.0 / bpm;
    const double onsetSeconds =
        (phase.phase * envelope.hop + kOnsetWindowPosition * kOnsetFftSize) / track.sampleRate;
    result.bpm = bpm;
    result.firstBeat = onsetSeconds - std::floor(onsetSeconds / beatSeconds) * beatSeconds;
}

// -------------------------------------------------------------------- Key

constexpr int kKeyFftSize = 16384;

// Krumhansl-Kessler key profiles, starting at the tonic.
constexpr double kMajorProfile[12] = {6.35, 2.23, 3.48, 2.33, 4.38, 4.09,
                                      2.52, 5.19, 2.39, 3.66, 2.29, 2.88};
constexpr double kMinorProfile[12] = {6.33, 2.68, 3.52, 5.38, 2.60, 3.53,
                                      2.54, 4.75, 3.98, 2.69, 3.34, 3.17};

double profileCorrelation(const double *chroma, const double *profile, int tonic) {
    double meanChroma = 0.0, meanProfile = 0.0;
    for (int i = 0; i < 12; ++i) {
        meanChroma += chroma[i] / 12.0;
        meanProfile += profile[i] / 12.0;
    }
    double numerator = 0.0, varianceChroma = 0.0, varianceProfile = 0.0;
    for (int i = 0; i < 12; ++i) {
        const double c = chroma[(tonic + i) % 12] - meanChroma;
        const double p = profile[i] - meanProfile;
        numerator += c * p;
        varianceChroma += c * c;
        varianceProfile += p * p;
    }
    const double denominator = std::sqrt(varianceChroma * varianceProfile);
    return denominator > 0.0 ? numerator / denominator : 0.0;
}

void detectKey(DJTrack &track, DJAnalysis &result) {
    if (track.frames < kKeyFftSize) return;

    FFT fft(kKeyFftSize);
    const int bins = kKeyFftSize / 2 + 1;
    std::vector<float> magnitude(bins);

    // Each bin between A2 and A6 feeds the pitch class of its nearest
    // semitone, weighted by how close to that semitone it is.
    struct BinTarget { int bin; int pitchClass; float weight; };
    std::vector<BinTarget> targets;
    for (int b = 1; b < bins; ++b) {
        const double frequency = b * track.sampleRate / kKeyFftSize;
        if (frequency < 110.0 || frequency > 1760.0) continue;
        const double pitch = 69.0 + 12.0 * std::log2(frequency / 440.0);
        const double nearest = std::round(pitch);
        const double closeness = std::cos((pitch - nearest) * 3.141592653589793);
        const int pitchClass = ((static_cast<int>(nearest) % 12) + 12) % 12;
        targets.push_back({b, pitchClass, static_cast<float>(closeness * closeness)});
    }

    double chroma[12] = {};
    const float *left = track.channel(0);
    const float *right = track.channel(1);
    const int hop = kKeyFftSize / 2;
    for (int64_t start = 0; start + kKeyFftSize <= track.frames; start += hop) {
        fft.magnitudes(left + start, right + start, magnitude.data());
        for (const BinTarget &t : targets) chroma[t.pitchClass] += magnitude[t.bin] * t.weight;
    }

    double total = 0.0;
    for (const double c : chroma) total += c;
    if (total < 1.0e-6) return;

    double bestScore = -2.0;
    for (int tonic = 0; tonic < 12; ++tonic) {
        const double major = profileCorrelation(chroma, kMajorProfile, tonic);
        const double minor = profileCorrelation(chroma, kMinorProfile, tonic);
        if (major > bestScore) {
            bestScore = major;
            result.key = tonic;
        }
        if (minor > bestScore) {
            bestScore = minor;
            result.key = 12 + tonic;
        }
    }
}

// --------------------------------------------------------------- Waveform

constexpr double kWaveformRate = 150.0; // columns per second
constexpr double kLowCrossoverHz = 180.0;
constexpr double kHighCrossoverHz = 2500.0;

void buildWaveform(DJTrack &track, DJAnalysis &result) {
    const double framesPerColumn = track.sampleRate / kWaveformRate;
    const auto columns = static_cast<int64_t>(std::ceil(track.frames / framesPerColumn));
    result.waveformRate = kWaveformRate;
    result.waveform.assign(static_cast<size_t>(columns) * 3, 0);
    if (columns == 0) return;

    Biquad lowPass, midHighPass, midLowPass, highPass;
    lowPass.setLowPass(kLowCrossoverHz, track.sampleRate, 0.707);
    midHighPass.setHighPass(kLowCrossoverHz, track.sampleRate, 0.707);
    midLowPass.setLowPass(kHighCrossoverHz, track.sampleRate, 0.707);
    highPass.setHighPass(kHighCrossoverHz, track.sampleRate, 0.707);

    constexpr int kBlock = 4096;
    std::vector<float> low(kBlock), mid(kBlock), high(kBlock), unused(kBlock);
    std::vector<float> peaks(static_cast<size_t>(columns) * 3, 0.0f);
    const float *left = track.channel(0);
    const float *right = track.channel(1);

    for (int64_t start = 0; start < track.frames; start += kBlock) {
        const int count = static_cast<int>(std::min<int64_t>(kBlock, track.frames - start));
        for (int i = 0; i < count; ++i) {
            low[i] = mid[i] = high[i] = 0.5f * (left[start + i] + right[start + i]);
        }
        lowPass.process(low.data(), unused.data(), count);
        midHighPass.process(mid.data(), unused.data(), count);
        midLowPass.process(mid.data(), unused.data(), count);
        highPass.process(high.data(), unused.data(), count);

        for (int i = 0; i < count; ++i) {
            const auto column = std::min<int64_t>(
                columns - 1, static_cast<int64_t>(static_cast<double>(start + i) / framesPerColumn));
            float *p = &peaks[static_cast<size_t>(column) * 3];
            p[0] = std::max(p[0], std::fabs(low[i]));
            p[1] = std::max(p[1], std::fabs(mid[i]));
            p[2] = std::max(p[2], std::fabs(high[i]));
        }
    }

    for (size_t i = 0; i < peaks.size(); ++i) {
        result.waveform[i] = static_cast<uint8_t>(std::min(255.0f, peaks[i] * 255.0f + 0.5f));
    }
}

} // namespace

DJAnalysis *dj_analyze(DJTrack *track) {
    auto *result = new (std::nothrow) DJAnalysis();
    if (result == nullptr || track == nullptr) return result;
    buildWaveform(*track, *result);
    if (static_cast<double>(track->frames) / track->sampleRate >= kMinAnalysisSeconds) {
        detectTempo(*track, *result);
        detectKey(*track, *result);
    }
    return result;
}

void dj_analysis_destroy(DJAnalysis *analysis) {
    delete analysis;
}

double dj_analysis_bpm(const DJAnalysis *analysis) {
    return analysis->bpm;
}

double dj_analysis_first_beat(const DJAnalysis *analysis) {
    return analysis->firstBeat;
}

int32_t dj_analysis_key(const DJAnalysis *analysis) {
    return analysis->key;
}

double dj_analysis_waveform_rate(const DJAnalysis *analysis) {
    return analysis->waveformRate;
}

int64_t dj_analysis_waveform_columns(const DJAnalysis *analysis) {
    return static_cast<int64_t>(analysis->waveform.size() / 3);
}

const uint8_t *dj_analysis_waveform_data(const DJAnalysis *analysis) {
    return analysis->waveform.data();
}

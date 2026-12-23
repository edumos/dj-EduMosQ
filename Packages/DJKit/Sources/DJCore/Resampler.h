#ifndef DJCORE_RESAMPLER_H
#define DJCORE_RESAMPLER_H

#include <cmath>
#include <cstdint>

// Kaiser-windowed sinc interpolation table for reading a track at an arbitrary
// fractional position. Keeps the response flat to the top of the audio band,
// which cheaper polynomial interpolators do not when converting 44.1 kHz
// material to a 48 kHz output.
struct SincTable {
    static constexpr int kTaps = 32;
    static constexpr int kHalf = kTaps / 2;
    static constexpr int kPhases = 512;

    // Row p holds the taps for a fractional offset of p / kPhases. The extra
    // last row lets readers blend between adjacent rows without wrapping.
    float taps[kPhases + 1][kTaps];

    SincTable() {
        constexpr double kPi = 3.141592653589793;
        constexpr double kBeta = 9.0;
        const double norm = besselI0(kBeta);
        for (int phase = 0; phase <= kPhases; ++phase) {
            const double fraction = static_cast<double>(phase) / kPhases;
            double row[kTaps];
            double sum = 0.0;
            for (int t = 0; t < kTaps; ++t) {
                const double x = (t - (kHalf - 1)) - fraction;
                const double sinc = std::fabs(x) < 1.0e-9 ? 1.0 : std::sin(kPi * x) / (kPi * x);
                const double u = x / kHalf;
                const double window =
                    std::fabs(u) >= 1.0 ? 0.0 : besselI0(kBeta * std::sqrt(1.0 - u * u)) / norm;
                row[t] = sinc * window;
                sum += row[t];
            }
            for (int t = 0; t < kTaps; ++t) taps[phase][t] = static_cast<float>(row[t] / sum);
        }
    }

    // Reads one stereo frame at `position`. The caller guarantees kHalf - 1
    // readable samples before floor(position) and kHalf after it.
    void read(const float *left, const float *right, double position, float &outLeft,
              float &outRight) const {
        const auto index = static_cast<int64_t>(position);
        const double scaled = (position - static_cast<double>(index)) * kPhases;
        const int phase = static_cast<int>(scaled);
        const float blend = static_cast<float>(scaled - phase);
        const float *a = taps[phase];
        const float *b = taps[phase + 1];
        const float *l = left + index - (kHalf - 1);
        const float *r = right + index - (kHalf - 1);
        float sumLeft = 0.0f, sumRight = 0.0f;
        for (int t = 0; t < kTaps; ++t) {
            const float coefficient = a[t] + blend * (b[t] - a[t]);
            sumLeft += coefficient * l[t];
            sumRight += coefficient * r[t];
        }
        outLeft = sumLeft;
        outRight = sumRight;
    }

private:
    static double besselI0(double x) {
        double sum = 1.0, term = 1.0;
        for (int k = 1; k < 40; ++k) {
            term *= (x / (2.0 * k)) * (x / (2.0 * k));
            sum += term;
        }
        return sum;
    }
};

// Built on first use; call once from a non-realtime thread before rendering.
inline const SincTable &sincTable() {
    static const SincTable table;
    return table;
}

#endif

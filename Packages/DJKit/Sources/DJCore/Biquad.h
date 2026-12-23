#ifndef DJCORE_BIQUAD_H
#define DJCORE_BIQUAD_H

#include <algorithm>
#include <cmath>

// Stereo biquad (transposed direct form II) with the RBJ cookbook designs.
// Coefficients may be changed between process() calls without resetting state.
struct Biquad {
    double b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0;
    double z1[2] = {0.0, 0.0};
    double z2[2] = {0.0, 0.0};

    void reset() {
        z1[0] = z1[1] = z2[0] = z2[1] = 0.0;
    }

    void setLowShelf(double frequency, double sampleRate, double decibels) {
        const Design d(frequency, sampleRate);
        const double A = std::pow(10.0, decibels / 40.0);
        const double k = 2.0 * std::sqrt(A) * d.sine * 0.7071067811865476;
        normalize(A * ((A + 1) - (A - 1) * d.cosine + k),
                  2 * A * ((A - 1) - (A + 1) * d.cosine),
                  A * ((A + 1) - (A - 1) * d.cosine - k),
                  (A + 1) + (A - 1) * d.cosine + k,
                  -2 * ((A - 1) + (A + 1) * d.cosine),
                  (A + 1) + (A - 1) * d.cosine - k);
    }

    void setHighShelf(double frequency, double sampleRate, double decibels) {
        const Design d(frequency, sampleRate);
        const double A = std::pow(10.0, decibels / 40.0);
        const double k = 2.0 * std::sqrt(A) * d.sine * 0.7071067811865476;
        normalize(A * ((A + 1) + (A - 1) * d.cosine + k),
                  -2 * A * ((A - 1) + (A + 1) * d.cosine),
                  A * ((A + 1) + (A - 1) * d.cosine - k),
                  (A + 1) - (A - 1) * d.cosine + k,
                  2 * ((A - 1) - (A + 1) * d.cosine),
                  (A + 1) - (A - 1) * d.cosine - k);
    }

    void setPeak(double frequency, double sampleRate, double q, double decibels) {
        const Design d(frequency, sampleRate);
        const double A = std::pow(10.0, decibels / 40.0);
        const double alpha = d.sine / (2.0 * q);
        normalize(1 + alpha * A, -2 * d.cosine, 1 - alpha * A,
                  1 + alpha / A, -2 * d.cosine, 1 - alpha / A);
    }

    void setLowPass(double frequency, double sampleRate, double q) {
        const Design d(frequency, sampleRate);
        const double alpha = d.sine / (2.0 * q);
        normalize((1 - d.cosine) / 2, 1 - d.cosine, (1 - d.cosine) / 2,
                  1 + alpha, -2 * d.cosine, 1 - alpha);
    }

    void setHighPass(double frequency, double sampleRate, double q) {
        const Design d(frequency, sampleRate);
        const double alpha = d.sine / (2.0 * q);
        normalize((1 + d.cosine) / 2, -(1 + d.cosine), (1 + d.cosine) / 2,
                  1 + alpha, -2 * d.cosine, 1 - alpha);
    }

    void process(float *left, float *right, int frameCount) {
        float *channels[2] = {left, right};
        for (int c = 0; c < 2; ++c) {
            double s1 = z1[c], s2 = z2[c];
            float *x = channels[c];
            for (int i = 0; i < frameCount; ++i) {
                const double in = x[i];
                const double out = b0 * in + s1;
                s1 = b1 * in - a1 * out + s2;
                s2 = b2 * in - a2 * out;
                x[i] = static_cast<float>(out);
            }
            // Keep decaying state out of the denormal range.
            z1[c] = std::fabs(s1) < 1.0e-30 ? 0.0 : s1;
            z2[c] = std::fabs(s2) < 1.0e-30 ? 0.0 : s2;
        }
    }

private:
    struct Design {
        double sine, cosine;
        Design(double frequency, double sampleRate) {
            const double w0 = 6.283185307179586 * std::min(frequency, 0.45 * sampleRate) / sampleRate;
            sine = std::sin(w0);
            cosine = std::cos(w0);
        }
    };

    void normalize(double nb0, double nb1, double nb2, double na0, double na1, double na2) {
        b0 = nb0 / na0;
        b1 = nb1 / na0;
        b2 = nb2 / na0;
        a1 = na1 / na0;
        a2 = na2 / na0;
    }
};

#endif

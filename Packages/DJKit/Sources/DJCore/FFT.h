#ifndef DJCORE_FFT_H
#define DJCORE_FFT_H

#include <cmath>
#include <utility>
#include <vector>

// Radix-2 FFT for offline analysis. Not used on the audio thread.
class FFT {
public:
    explicit FFT(int size) : n(size), cosine(size / 2), sine(size / 2), reversed(size), window(size) {
        constexpr double kTwoPi = 6.283185307179586;
        for (int i = 0; i < n / 2; ++i) {
            cosine[i] = static_cast<float>(std::cos(kTwoPi * i / n));
            sine[i] = static_cast<float>(std::sin(kTwoPi * i / n));
        }
        int bits = 0;
        while ((1 << bits) < n) ++bits;
        for (int i = 0; i < n; ++i) {
            int r = 0;
            for (int b = 0; b < bits; ++b) {
                if (i & (1 << b)) r |= 1 << (bits - 1 - b);
            }
            reversed[i] = r;
        }
        for (int i = 0; i < n; ++i) {
            window[i] = static_cast<float>(0.5 - 0.5 * std::cos(kTwoPi * i / n));
        }
        re.resize(n);
        im.resize(n);
    }

    int size() const { return n; }

    // Hann-windows `n` samples of (left + right) / 2 and writes n/2 + 1
    // magnitudes, scaled so a full-scale sine reads about 1.
    void magnitudes(const float *left, const float *right, float *out) {
        for (int i = 0; i < n; ++i) {
            re[i] = 0.5f * (left[i] + right[i]) * window[i];
            im[i] = 0.0f;
        }
        transform();
        const float scale = 4.0f / static_cast<float>(n);
        for (int i = 0; i <= n / 2; ++i) {
            out[i] = std::sqrt(re[i] * re[i] + im[i] * im[i]) * scale;
        }
    }

    // General complex transforms, in place on real() and imag().
    std::vector<float> &real() { return re; }
    std::vector<float> &imag() { return im; }
    const std::vector<float> &hann() const { return window; }
    void forward() { transform(); }
    void inverse() {
        // Swapping the parts turns the forward transform into the inverse.
        re.swap(im);
        transform();
        re.swap(im);
        const float scale = 1.0f / static_cast<float>(n);
        for (int i = 0; i < n; ++i) {
            re[i] *= scale;
            im[i] *= scale;
        }
    }

private:
    void transform() {
        for (int i = 0; i < n; ++i) {
            if (i < reversed[i]) {
                std::swap(re[i], re[reversed[i]]);
                std::swap(im[i], im[reversed[i]]);
            }
        }
        for (int length = 2; length <= n; length <<= 1) {
            const int half = length / 2;
            const int step = n / length;
            for (int start = 0; start < n; start += length) {
                for (int j = 0; j < half; ++j) {
                    const float wr = cosine[j * step];
                    const float wi = -sine[j * step];
                    const int a = start + j;
                    const int b = a + half;
                    const float tr = re[b] * wr - im[b] * wi;
                    const float ti = re[b] * wi + im[b] * wr;
                    re[b] = re[a] - tr;
                    im[b] = im[a] - ti;
                    re[a] += tr;
                    im[a] += ti;
                }
            }
        }
    }

    int n;
    std::vector<float> cosine, sine;
    std::vector<int> reversed;
    std::vector<float> window, re, im;
};

#endif

#pragma once

#include <algorithm>
#include <cmath>
#include <vector>

namespace cra::blur {

inline std::vector<float> gaussianKernel(float sigma) {
    if (sigma <= 0) return {1};
    const int radius = static_cast<int>(std::ceil(3 * sigma));
    std::vector<float> kernel(radius * 2 + 1);
    float total = 0;
    for (int offset = -radius; offset <= radius; ++offset) {
        const float position = static_cast<float>(offset) / sigma;
        const float weight = std::exp(-0.5f * position * position);
        kernel[offset + radius] = weight;
        total += weight;
    }
    for (auto &weight : kernel) weight /= total;
    return kernel;
}

// Transpose after each pass so both dimensions are filtered along contiguous rows.
template <int Channels>
void transposeRows(const float *input, float *output, int width, int height,
                   const std::vector<float> &kernel, bool transparentEdges = false) {
    const int radius = static_cast<int>(kernel.size() / 2);
    for (int y = 0; y < height; ++y) {
        const float *row = input + y * width * Channels;
        for (int x = 0; x < width; ++x) {
            float sum[Channels]{};
            for (int offset = -radius; offset <= radius; ++offset) {
                const int sample = x + offset;
                if (transparentEdges && (sample < 0 || sample >= width)) continue;
                const float *pixel = row + std::clamp(sample, 0, width - 1) * Channels;
                for (int channel = 0; channel < Channels; ++channel) {
                    sum[channel] += pixel[channel] * kernel[offset + radius];
                }
            }
            std::copy_n(sum, Channels, output + (x * height + y) * Channels);
        }
    }
}

} // namespace cra::blur

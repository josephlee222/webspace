#pragma once
// Quantisation for the realtime protocol (spec: Network protocol, Encoding).
// Mirrors server/proto/quant.go exactly: float64 maths, round half away from zero.
// proto/testdata/quant_vectors.json is checked by both sides.

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>

namespace webspace::proto::quant {

inline constexpr double kPosMax = 65535.0;
inline constexpr int kRotBits = 10;
inline constexpr std::uint32_t kRotMask = (1u << kRotBits) - 1;         // 1023
inline constexpr double kRotSteps = static_cast<double>(kRotMask - 1);  // 0..1022, 0 maps to 511
inline constexpr double kSqrt2 = 1.4142135623730951;

struct Bounds {
    std::array<double, 3> min{};
    std::array<double, 3> max{};
};

// v in [lo, hi] -> 0..65535 (clamped). A flat axis quantises to 0.
inline std::uint16_t quantize_axis(double v, double lo, double hi) {
    if (!(hi > lo) || std::isnan(v)) return 0;
    const double t = std::clamp((v - lo) / (hi - lo), 0.0, 1.0);
    return static_cast<std::uint16_t>(std::round(t * kPosMax));
}

inline double dequantize_axis(std::uint16_t q, double lo, double hi) {
    if (!(hi > lo)) return lo;
    return lo + static_cast<double>(q) / kPosMax * (hi - lo);
}

inline std::array<std::uint16_t, 3> quantize_pos(const std::array<double, 3>& p, const Bounds& b) {
    return {quantize_axis(p[0], b.min[0], b.max[0]), quantize_axis(p[1], b.min[1], b.max[1]),
            quantize_axis(p[2], b.min[2], b.max[2])};
}

inline std::array<double, 3> dequantize_pos(const std::array<std::uint16_t, 3>& q, const Bounds& b) {
    return {dequantize_axis(q[0], b.min[0], b.max[0]), dequantize_axis(q[1], b.min[1], b.max[1]),
            dequantize_axis(q[2], b.min[2], b.max[2])};
}

// Metres per second -> centimetres per second, clamped to int16.
inline std::int16_t quantize_vel(double v) {
    if (std::isnan(v)) return 0;
    return static_cast<std::int16_t>(std::clamp(std::round(v * 100.0), -32768.0, 32767.0));
}

inline double dequantize_vel(std::int16_t q) {
    return static_cast<double>(q) / 100.0;
}

// Smallest-three quaternion (x, y, z, w): index of the largest component in
// the top 2 bits, then the other three in index order, 10 bits each.
inline std::uint32_t quantize_rot(std::array<double, 4> q) {
    double n = std::sqrt(q[0] * q[0] + q[1] * q[1] + q[2] * q[2] + q[3] * q[3]);
    if (!(n > 0) || std::isnan(n) || std::isinf(n)) {
        q = {0, 0, 0, 1};
        n = 1;
    }
    int largest = 0;
    for (int i = 1; i < 4; ++i) {
        if (std::fabs(q[i]) > std::fabs(q[largest])) largest = i;
    }
    const double sign = q[largest] < 0 ? -1.0 : 1.0;
    std::uint32_t out = static_cast<std::uint32_t>(largest) << 30;
    int shift = 20;
    for (int i = 0; i < 4; ++i) {
        if (i == largest) continue;
        const double c = std::clamp(sign * q[i] / n * kSqrt2, -1.0, 1.0);
        out |= static_cast<std::uint32_t>(std::round((c + 1.0) / 2.0 * kRotSteps)) << shift;
        shift -= kRotBits;
    }
    return out;
}

inline std::array<double, 4> dequantize_rot(std::uint32_t v) {
    const int largest = static_cast<int>(v >> 30);
    std::array<double, 4> q{};
    double sum = 0;
    int shift = 20;
    for (int i = 0; i < 4; ++i) {
        if (i == largest) continue;
        const double c = (static_cast<double>((v >> shift) & kRotMask) / kRotSteps * 2.0 - 1.0) / kSqrt2;
        q[i] = c;
        sum += c * c;
        shift -= kRotBits;
    }
    q[largest] = std::sqrt(std::max(0.0, 1.0 - sum));
    const double n = std::sqrt(q[0] * q[0] + q[1] * q[1] + q[2] * q[2] + q[3] * q[3]);
    for (auto& c : q) c /= n;
    return q;
}

}  // namespace webspace::proto::quant

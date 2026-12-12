#ifndef AVEN_WINDOWS_WINUI_ESSENTIAL_PALETTE_H_
#define AVEN_WINDOWS_WINUI_ESSENTIAL_PALETTE_H_

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <span>
#include <vector>

namespace aven::winui::essential {
struct RGB {
  double r, g, b;
};
inline RGB Mix(RGB a, RGB b, double amount) {
  return {a.r + (b.r - a.r) * amount, a.g + (b.g - a.g) * amount,
          a.b + (b.b - a.b) * amount};
}
inline double Luminance(RGB color) {
  const auto linear = [](double c) {
    return c <= 0.04045 ? c / 12.92 : std::pow((c + 0.055) / 1.055, 2.4);
  };
  return .2126 * linear(color.r) + .7152 * linear(color.g) +
         .0722 * linear(color.b);
}
inline double Contrast(RGB a, RGB b) {
  const auto x = Luminance(a), y = Luminance(b);
  return (std::max(x, y) + .05) / (std::min(x, y) + .05);
}
inline double Hue(RGB c) {
  const auto hi = std::max({c.r, c.g, c.b}), lo = std::min({c.r, c.g, c.b});
  if (hi == lo)
    return 0;
  double h = hi == c.r   ? (c.g - c.b) / (hi - lo)
             : hi == c.g ? 2 + (c.b - c.r) / (hi - lo)
                         : 4 + (c.r - c.g) / (hi - lo);
  return (h < 0 ? h + 6 : h) / 6;
}
inline std::vector<RGB> Sample(std::span<const uint8_t> rgba) {
  struct Bucket {
    double weight = 0;
    RGB sum{};
    size_t index = 0;
  };
  std::array<Bucket, 12> buckets{};
  double total = 0;
  // Input is the decoder's straight-alpha, 32 by 32 RGBA thumbnail.
  if (rgba.size() != 32 * 32 * 4)
    return {};
  for (size_t i = 0; i < rgba.size(); i += 4) {
    const double alpha = rgba[i + 3] / 255.0;
    if (alpha <= .15)
      continue;
    RGB c{rgba[i] / 255.0, rgba[i + 1] / 255.0, rgba[i + 2] / 255.0};
    const auto hi = std::max({c.r, c.g, c.b}), lo = std::min({c.r, c.g, c.b});
    const double saturation = hi ? (hi - lo) / hi : 0;
    if (saturation <= .25 || hi <= .2)
      continue;
    const size_t index = static_cast<size_t>(std::lround(Hue(c) * 12)) % 12;
    const double weight = alpha * saturation;
    auto& b = buckets[index];
    b.index = index;
    b.weight += weight;
    b.sum.r += c.r * weight;
    b.sum.g += c.g * weight;
    b.sum.b += c.b * weight;
    total += weight;
  }
  std::ranges::sort(buckets, [](const auto& a, const auto& b) {
    return a.weight == b.weight ? a.index < b.index : a.weight > b.weight;
  });
  std::vector<Bucket> selected;
  for (const auto& b : buckets) {
    if (b.weight > std::max(1.0, total * .12) && selected.size() < 4)
      selected.push_back(b);
  }
  std::ranges::sort(selected, {}, &Bucket::index);
  std::vector<RGB> result;
  for (const auto& b : selected)
    result.push_back(
        {b.sum.r / b.weight, b.sum.g / b.weight, b.sum.b / b.weight});
  return result;
}
inline RGB Adapt(RGB c, bool dark) {
  const double hi = std::max({c.r, c.g, c.b}), lo = std::min({c.r, c.g, c.b});
  const double saturation = hi ? std::min(.72, (hi - lo) / hi) : 0;
  const double v = dark ? .95 : .56;
  const double h = Hue(c) * 6, f = h - std::floor(h), p = v * (1 - saturation),
               q = v * (1 - saturation * f), t = v * (1 - saturation * (1 - f));
  switch (static_cast<int>(h) % 6) {
    case 0:
      return {v, t, p};
    case 1:
      return {q, v, p};
    case 2:
      return {p, v, t};
    case 3:
      return {p, q, v};
    case 4:
      return {t, p, v};
    default:
      return {v, p, q};
  }
}
inline RGB Outline(RGB accent, RGB fill) {
  const RGB end = Luminance(fill) < .18 ? RGB{1, 1, 1} : RGB{0, 0, 0};
  for (int i = 0; i <= 20; ++i) {
    const auto candidate = Mix(accent, end, i / 20.0);
    if (Contrast(candidate, fill) >= 3)
      return candidate;
  }
  return end;
}
}  // namespace aven::winui::essential
#endif

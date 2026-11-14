#ifndef AVEN_LINUX_PROTOTYPE_SPACE_ICON_H_
#define AVEN_LINUX_PROTOTYPE_SPACE_ICON_H_

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <span>
#include <string_view>
#include <vector>

#include "include/cef_image.h"

namespace aven::linux_ui {

struct IconPoint {
  int x;
  int y;
};

// Original Linux line drawings on a 16-unit grid. A gap lifts the pen.
inline constexpr IconPoint kGap{-1, -1};
inline constexpr IconPoint kCircle[] = {{6, 3},   {10, 3},  {13, 6},
                                        {13, 10}, {10, 13}, {6, 13},
                                        {3, 10},  {3, 6},   {6, 3}};
inline constexpr IconPoint kHome[] = {{2, 8},  {8, 3},  {14, 8},  kGap,
                                      {4, 7},  {4, 13}, {7, 13},  {7, 10},
                                      {9, 10}, {9, 13}, {12, 13}, {12, 7}};
inline constexpr IconPoint kBriefcase[] = {
    {2, 6}, {14, 6}, {14, 13}, {2, 13}, {2, 6}, kGap,   {6, 6},
    {6, 3}, {10, 3}, {10, 6},  kGap,    {2, 9}, {14, 9}};
inline constexpr IconPoint kTerminal[] = {{2, 4},  {14, 4}, {14, 12}, {2, 12},
                                          {2, 4},  kGap,    {4, 6},   {6, 8},
                                          {4, 10}, kGap,    {8, 10},  {12, 10}};
inline constexpr IconPoint kGlobe[] = {
    {6, 2},   {10, 2}, {14, 6}, {14, 10}, {10, 14}, {6, 14}, {2, 10},
    {2, 6},   {6, 2},  kGap,    {8, 2},   {6, 6},   {6, 10}, {8, 14},
    {10, 10}, {10, 6}, {8, 2},  kGap,     {2, 8},   {14, 8}};
inline constexpr IconPoint kBook[] = {{3, 3},   {13, 3}, {13, 13}, {5, 13},
                                      {3, 11},  {3, 3},  kGap,     {3, 11},
                                      {13, 11}, kGap,    {6, 3},   {6, 11}};
inline constexpr IconPoint kHeart[] = {{8, 13}, {3, 8},  {2, 6},  {3, 4},
                                       {6, 4},  {8, 6},  {10, 4}, {13, 4},
                                       {14, 6}, {13, 8}, {8, 13}};
inline constexpr IconPoint kStar[] = {{8, 2},   {10, 6}, {14, 6}, {11, 9},
                                      {12, 13}, {8, 11}, {4, 13}, {5, 9},
                                      {2, 6},   {6, 6},  {8, 2}};
inline constexpr IconPoint kLeaf[] = {{3, 13}, {11, 5}, kGap,    {5, 11},
                                      {4, 8},  {6, 5},  {13, 3}, {12, 9},
                                      {9, 12}, {5, 11}};
inline constexpr IconPoint kPalette[] = {
    {2, 8},   {4, 4},  {8, 2},  {12, 3}, {14, 6}, {14, 8}, {11, 8}, {9, 10},
    {10, 13}, {7, 14}, {4, 13}, {2, 10}, {2, 8},  kGap,    {5, 7},  {5, 7},
    kGap,     {8, 5},  {8, 5},  kGap,    {11, 5}, {11, 5}};
inline constexpr IconPoint kGameController[] = {
    {4, 5},  {12, 5}, {14, 8}, {14, 11}, {13, 12}, {10, 10}, {6, 10}, {3, 12},
    {2, 11}, {2, 8},  {4, 5},  kGap,     {4, 8},   {7, 8},   kGap,    {5, 7},
    {5, 9},  kGap,    {10, 7}, {10, 7},  kGap,     {12, 8},  {12, 8}};
inline constexpr IconPoint kCoffee[] = {
    {3, 5},  {11, 5}, {11, 9}, {9, 11}, {5, 11}, {3, 9},  {3, 5},  kGap,
    {11, 6}, {14, 6}, {14, 8}, {11, 9}, kGap,    {2, 13}, {13, 13}};

struct SpaceIconPreset {
  std::string_view symbol;
  std::string_view name;
  std::span<const IconPoint> path;
};

inline constexpr auto kSpaceIcons = std::to_array<SpaceIconPreset>({
    {"circle.fill", "Circle", kCircle},
    {"house.fill", "Home", kHome},
    {"briefcase.fill", "Briefcase", kBriefcase},
    {"terminal", "Terminal", kTerminal},
    {"globe", "Globe", kGlobe},
    {"book.closed.fill", "Book", kBook},
    {"heart.fill", "Heart", kHeart},
    {"star.fill", "Star", kStar},
    {"leaf.fill", "Leaf", kLeaf},
    {"paintpalette.fill", "Palette", kPalette},
    {"gamecontroller.fill", "Game Controller", kGameController},
    {"cup.and.saucer.fill", "Coffee", kCoffee},
});

inline const SpaceIconPreset* FindSpaceIcon(std::string_view symbol) {
  const auto icon =
      std::ranges::find(kSpaceIcons, symbol, &SpaceIconPreset::symbol);
  return icon == kSpaceIcons.end() ? nullptr : &*icon;
}

inline CefRefPtr<CefImage> SpaceIconImage(const SpaceIconPreset& icon,
                                          cef_color_t color,
                                          int size_dip) {
  constexpr double kGrid = 16;
  auto image = CefImage::CreateImage();
  for (const int scale : {1, 2}) {
    const int size = size_dip * scale;
    std::vector<uint8_t> pixels(size * size * 4);
    for (int y = 0; y < size; ++y) {
      for (int x = 0; x < size; ++x) {
        const double px = (x + 0.5) * kGrid / size;
        const double py = (y + 0.5) * kGrid / size;
        double distance_squared = kGrid * kGrid;
        for (size_t index = 1; index < icon.path.size(); ++index) {
          const auto [ax, ay] = icon.path[index - 1];
          const auto [bx, by] = icon.path[index];
          if (ax < 0 || bx < 0)
            continue;
          const int dx = bx - ax;
          const int dy = by - ay;
          const int length = dx * dx + dy * dy;
          const double position =
              length == 0
                  ? 0
                  : std::clamp(((px - ax) * dx + (py - ay) * dy) / length, 0.0,
                               1.0);
          const double nx = px - ax - position * dx;
          const double ny = py - ay - position * dy;
          distance_squared = std::min(distance_squared, nx * nx + ny * ny);
        }
        auto* pixel = &pixels[(y * size + x) * 4];
        pixel[0] = CefColorGetR(color);
        pixel[1] = CefColorGetG(color);
        pixel[2] = CefColorGetB(color);
        const double coverage =
            (0.75 - std::sqrt(distance_squared)) * size / kGrid + 0.5;
        pixel[3] = std::lround(255 * std::clamp(coverage, 0.0, 1.0));
      }
    }
    image->AddBitmap(scale, size, size, CEF_COLOR_TYPE_RGBA_8888,
                     CEF_ALPHA_TYPE_POSTMULTIPLIED, pixels.data(),
                     pixels.size());
  }
  return image;
}

}  // namespace aven::linux_ui

#endif  // AVEN_LINUX_PROTOTYPE_SPACE_ICON_H_

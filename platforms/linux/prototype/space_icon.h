#ifndef AVEN_LINUX_PROTOTYPE_SPACE_ICON_H_
#define AVEN_LINUX_PROTOTYPE_SPACE_ICON_H_

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <vector>

#include "../space_icon_paths.h"
#include "include/cef_image.h"

namespace aven::linux_ui {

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

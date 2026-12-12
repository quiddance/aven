#ifndef AVEN_SHARED_RASTER_ICON_H_
#define AVEN_SHARED_RASTER_ICON_H_

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <utility>
#include <vector>

#include "aven_icons.h"

namespace aven::icons {

// CEF's image API needs pixels; its paths come from the same vector catalog.
inline std::vector<uint8_t> Raster(const Path& path,
                                   int size,
                                   uint8_t red,
                                   uint8_t green,
                                   uint8_t blue,
                                   uint8_t alpha = 255) {
  if (size <= 0 || size > 512)
    return {};
  struct Point {
    double x, y;
  };
  struct Edge {
    Point a, b;
  };
  std::vector<Edge> edges;
  Point current{}, start{};
  const auto line = [&](Point next) {
    if (current.y != next.y)
      edges.push_back({current, next});
    current = next;
  };
  for (const auto& command : path.commands) {
    const auto& p = command.p;
    switch (command.verb) {
      case Verb::kMove:
        current = start = {p[0], p[1]};
        break;
      case Verb::kLine:
        line({p[0], p[1]});
        break;
      case Verb::kQuad:
      case Verb::kCubic: {
        const Point origin = current;
        for (int step = 1; step <= 16; ++step) {
          const double t = step / 16.0, u = 1 - t;
          if (command.verb == Verb::kQuad) {
            line({u * u * origin.x + 2 * u * t * p[0] + t * t * p[2],
                  u * u * origin.y + 2 * u * t * p[1] + t * t * p[3]});
          } else {
            line({u * u * u * origin.x + 3 * u * u * t * p[0] +
                      3 * u * t * t * p[2] + t * t * t * p[4],
                  u * u * u * origin.y + 3 * u * u * t * p[1] +
                      3 * u * t * t * p[3] + t * t * t * p[5]});
          }
        }
        break;
      }
      case Verb::kClose:
        line(start);
        break;
    }
  }
  constexpr int samples = 4;
  const int width = size * samples;
  const double scale = 256.0 / width;
  std::vector<uint8_t> coverage(size * size);
  std::vector<std::pair<double, int>> intersections;
  for (int row = 0; row < width; ++row) {
    const double y = (row + 0.5) * scale;
    intersections.clear();
    for (const auto& edge : edges) {
      if ((edge.a.y <= y && edge.b.y > y) || (edge.b.y <= y && edge.a.y > y)) {
        const double x = edge.a.x + (y - edge.a.y) * (edge.b.x - edge.a.x) /
                                        (edge.b.y - edge.a.y);
        intersections.emplace_back(x, edge.b.y > edge.a.y ? 1 : -1);
      }
    }
    std::ranges::sort(intersections);
    int winding = 0;
    for (size_t index = 0; index + 1 < intersections.size(); ++index) {
      winding += intersections[index].second;
      if (!winding)
        continue;
      const int first = std::clamp(
          static_cast<int>(std::ceil(intersections[index].first / scale - 0.5)),
          0, width);
      const int end = std::clamp(
          static_cast<int>(
              std::ceil(intersections[index + 1].first / scale - 0.5)),
          0, width);
      for (int x = first; x < end; ++x)
        ++coverage[(row / samples) * size + x / samples];
    }
  }
  std::vector<uint8_t> pixels(size * size * 4);
  for (size_t index = 0; index < coverage.size(); ++index) {
    pixels[4 * index] = red;
    pixels[4 * index + 1] = green;
    pixels[4 * index + 2] = blue;
    pixels[4 * index + 3] =
        static_cast<uint8_t>((alpha * coverage[index] + samples * samples / 2) /
                             (samples * samples));
  }
  return pixels;
}

}  // namespace aven::icons
#endif

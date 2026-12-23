#ifndef AVEN_WINDOWS_WINUI_FOLDER_GEOMETRY_H_
#define AVEN_WINDOWS_WINUI_FOLDER_GEOMETRY_H_

namespace aven::winui {

// Aven's FolderIcon.swift uses a common lower-left hinge for the two
// panels and the mark. All dimensions are local to the fixed icon slot.
struct FolderGeometry {
  static constexpr double width = 22;
  static constexpr double height = 24;
  static constexpr double left = width * 0.06;
  static constexpr double right = width * 0.94;
  static constexpr double bottom = height * 0.92;
  static constexpr double duration_ms = 180;

  double open;

  double rim_left() const { return left + width * 0.19 * open; }
  double rim_right() const { return right + width * 0.13 * open; }
  double rim_top() const { return height * (0.30 + 0.13 * open); }
  double base_right() const { return right - width * 0.07 * open; }
  double radius() const { return 2.5 - open; }
  double scale() const { return 1 - 0.06 * open; }
  double lift() const { return -1 - 0.5 * open; }
  double back_opacity() const { return 1 - 0.25 * open; }

  // Horizontal scale, vertical scale and horizontal shear about the hinge.
  struct Projection {
    double x, y, shear;
    double dx() const { return left * (1 - x) - bottom * shear; }
    double dy() const { return bottom * (1 - y); }
  };

  Projection back() const {
    return {(base_right() - left) / (right - left), 1, 0.20 * open};
  }

  Projection mark() const {
    constexpr double closed_height = height * 0.62;
    return {back().x, (bottom - rim_top()) / closed_height,
            (left - rim_left()) / closed_height};
  }

  // Solve the ease-out timing curve (0,0), (0.58,1) in the time axis.
  // Reversals begin at the last rendered pose, including its badge.
  static double progress(double from, double to, double elapsed_ms) {
    if (elapsed_ms <= 0)
      return from;
    if (elapsed_ms >= duration_ms)
      return to;
    const double time = elapsed_ms / duration_ms;
    double lo = 0, hi = 1;
    for (int i = 0; i < 16; ++i) {
      const double t = (lo + hi) / 2;
      const double x = t * t * (3 * 0.58 * (1 - t) + t);
      if (x < time)
        lo = t;
      else
        hi = t;
    }
    const double t = (lo + hi) / 2;
    return from + (to - from) * t * t * (3 - 2 * t);
  }
};

}  // namespace aven::winui

#endif  // AVEN_WINDOWS_WINUI_FOLDER_GEOMETRY_H_

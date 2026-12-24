#ifndef AVEN_WINDOWS_WINUI_SIDEBAR_MOTION_H_
#define AVEN_WINDOWS_WINUI_SIDEBAR_MOTION_H_

#include <algorithm>
#include <chrono>
#include <cmath>
#include <optional>

namespace aven::winui {

// An input hold discards both the previous deadline and elapsed time.
// Once released, crossing the corridor always earns a full delay.
struct SidebarReveal {
  using Clock = std::chrono::steady_clock;
  bool inside = false;
  bool waiting_for_exit = false;
  std::optional<Clock::time_point> deadline;

  void Hold(bool shown) {
    inside = shown;
    deadline.reset();
    if (shown)
      waiting_for_exit = false;
  }

  // A click, capture or menu at the same edge must not rearm a dismissal.
  void Dismiss() {
    Hold(false);
    waiting_for_exit = true;
  }

  bool Ready(bool over, Clock::time_point now) {
    if (waiting_for_exit) {
      waiting_for_exit = over;
      return false;
    }
    if (inside != over) {
      inside = over;
      deadline = now + std::chrono::milliseconds(over ? 100 : 220);
    }
    if (!deadline || now < *deadline)
      return false;
    deadline.reset();
    return true;
  }
};

// Docked space changes the viewport. A reveal clips the existing viewport.
// The rendered pane and both native edges must always agree on their sum.
struct SidebarFrame {
  double inset = 0;
  double clip = 0;
  double opacity = 1;

  static SidebarFrame For(double width, bool shown, bool pinned) {
    if (!shown)
      return {};
    return pinned ? SidebarFrame{width, 0} : SidebarFrame{0, width};
  }

  double Offset(double width, bool left) const {
    const double hidden = width - (inset + clip);
    return left ? -hidden : hidden;
  }
};

struct SidebarSlide {
  using Clock = std::chrono::steady_clock;
  SidebarFrame from, to, current;
  std::optional<Clock::time_point> start;
  bool fade;
  bool deferred = false;

  SidebarSlide(SidebarFrame initial,
               SidebarFrame target,
               bool fade_only = false)
      : from(initial), to(target), current(initial), fade(fade_only) {
    // Reduced motion has no moving edge. Hold the clip until the outgoing
    // overlay is transparent so the underlying page never eats a click.
    if (fade) {
      from.opacity = from.clip ? from.opacity : 0;
      to.opacity = to.clip ? 1 : 0;
      from.clip = std::max(from.clip, to.clip);
      current = from;
    }
  }

  bool Overlay() const { return !from.inset && !to.inset; }

  // Evaluate a cubic timing curve by inverting its time component.
  static double Ease(double time, double x1, double y1, double x2) {
    const auto sample = [](double t, double a, double b) {
      const double r = 1 - t;
      return t * (3 * r * (a * r + b * t) + t * t);
    };
    double low = 0, high = 1;
    for (int i = 0; i < 16; ++i) {
      const double mid = (low + high) / 2;
      if (sample(mid, x1, x2) < time)
        low = mid;
      else
        high = mid;
    }
    return sample((low + high) / 2, y1, 1);
  }

  bool Advance(Clock::time_point now) {
    if (!start)
      start = now;
    const auto elapsed =
        std::chrono::duration<double, std::milli>(now - *start);
    const double t = elapsed.count() / (fade ? 100 : Overlay() ? 180 : 260);
    if (t >= 1) {
      current = to;
      return false;
    }
    if (t <= 0)
      return true;
    if (fade) {
      current.opacity =
          std::lerp(from.opacity, to.opacity, Ease(t, 0, 0, 0.58));
      return true;
    }
    const double progress =
        Overlay() ? Ease(t, 0.22, 1, 0.36) : Ease(t, 0.32, 0.72, 0);
    // Round the shared edge once. Rounding two complementary lengths can
    // move a fully visible pane by one DIP during a reveal-to-dock toggle.
    const auto edge = [progress](double a, double b) {
      return std::clamp(std::round(std::lerp(a, b, progress)), std::min(a, b),
                        std::max(a, b));
    };
    const double visible = edge(from.inset + from.clip, to.inset + to.clip);
    const double inset = std::min(visible, edge(from.inset, to.inset));
    current = {inset, visible - inset};
    return true;
  }
};

}  // namespace aven::winui

#endif  // AVEN_WINDOWS_WINUI_SIDEBAR_MOTION_H_

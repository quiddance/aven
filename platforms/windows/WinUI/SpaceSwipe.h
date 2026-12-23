#pragma once

#include <algorithm>
#include <chrono>
#include <cmath>
#include <string>
#include <vector>

namespace aven::winui {

// Windows wheel messages have no end phase. Treat one uninterrupted burst
// as a drag between the original Space and at most one neighbour.
struct SpaceSwipe {
  using Clock = std::chrono::steady_clock;
  static constexpr auto idle = std::chrono::milliseconds(70);
  static constexpr auto axis_lock = std::chrono::milliseconds(150);
  std::string source;
  double width;
  double distance = 0;
  bool dispatched = false;
  Clock::time_point started{};
  int samples = 0;

  int Direction() const { return (distance > 0) - (distance < 0); }
  double Progress() const { return std::abs(distance) / width; }

  std::string Target(const std::vector<std::string>& order) const {
    const auto current = std::find(order.begin(), order.end(), source);
    if (current == order.end() || !Direction() ||
        (Direction() < 0 && current == order.begin()) ||
        (Direction() > 0 && current + 1 == order.end()))
      return {};
    return *(current + Direction());
  }

  bool OpensDownloads(const std::vector<std::string>& order) const {
    return distance < 0 && !order.empty() && source == order.front();
  }

  void Advance(const std::vector<std::string>& order,
               int delta,
               Clock::time_point now,
               bool downloads = false) {
    Track(delta, now);
    if (Target(order).empty() && !(downloads && OpensDownloads(order)))
      distance = 0;
  }

  // A Library return shares the distance and flick rules, but has no
  // neighbouring Space and never requests a change of selection.
  void Track(int delta, Clock::time_point now) {
    if (dispatched || !delta)
      return;
    const int before = Direction();
    distance = std::clamp(distance + delta * (100.0 / 120), -width, width);
    // Opposite high-resolution samples can leave fractional rounding noise.
    if (std::abs(distance) < 0.001)
      distance = 0;
    if (!before || before != Direction() || (delta > 0) != (before > 0)) {
      started = now;
      samples = 0;
    }
    if ((delta > 0 ? 1 : -1) == Direction() && samples < 2)
      ++samples;
  }

  static double DrawerWidth(double sidebar, double pane, double progress) {
    const double source = std::max(0.0, sidebar - 80);
    return std::lerp(source, pane, std::clamp(progress, 0.0, 1.0));
  }

  // Momentum often continues to send deltas after the next panel has
  // completely filled the viewport. These do not extend the release delay.
  bool AtLimit(int delta) const {
    return (distance == width && delta > 0) ||
           (distance == -width && delta < 0);
  }

  bool ShouldCommit(Clock::time_point last) const {
    return Progress() >= 0.5 ||
           (samples >= 2 && Progress() >= 0.3 &&
            last - started <= std::chrono::milliseconds(90));
  }
};

// WinUI can deliver a diagonal touchpad sample as two wheel messages.
// Compare accumulated travel instead of renewing a vertical veto forever.
struct SpaceSwipeAxis {
  using Clock = SpaceSwipe::Clock;
  Clock::time_point last{};
  double vertical = 0;
  double horizontal = 0;
  bool blocked = false;

  void Reject(Clock::time_point now) {
    last = now;
    blocked = true;
  }

  void Finish(bool interrupted) {
    vertical = horizontal = 0;
    if (interrupted)
      Reject(Clock::now());
  }

  bool Accept(bool across,
              int delta,
              Clock::time_point now,
              bool tracking = false) {
    if (!tracking &&
        now - last >= (blocked ? SpaceSwipe::idle : SpaceSwipe::axis_lock)) {
      vertical = horizontal = 0;
      blocked = false;
    }
    last = now;
    if (blocked || !delta)
      return false;
    if (tracking) {
      // The horizontal part of a diagonal pair may arrive first. Keep
      // measuring both axes after the initial preview, including reversals.
      if (across)
        horizontal += std::abs(double(delta));
      else
        vertical += std::abs(double(delta));
      if (horizontal <= vertical * 1.25)
        Reject(now);
      return across && !blocked;
    }
    if (!across) {
      // Bound old samples so changing direction does not require lifting.
      vertical = std::min(120.0, vertical * 0.5 + std::abs(double(delta)));
      horizontal *= 0.5;
      return false;
    }
    horizontal += delta;
    if (std::abs(horizontal) < 4 || std::abs(horizontal) <= vertical * 1.25)
      return false;
    horizontal = std::abs(horizontal);
    return true;
  }
};

}  // namespace aven::winui

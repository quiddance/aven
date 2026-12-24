#ifndef AVEN_WINDOWS_WINUI_DOWNLOAD_FLIGHT_H_
#define AVEN_WINDOWS_WINUI_DOWNLOAD_FLIGHT_H_

#include <algorithm>
#include <chrono>
#include <cmath>
#include <memory>

#include <winrt/Microsoft.UI.Dispatching.h>

#include "SidebarStyle.h"

namespace aven::winui {

struct DownloadMotion {
  static constexpr int kTravel = 520;
  static constexpr int kEnd = kTravel + 340;

  static double Progress(double elapsed) {
    // Invert the time axis of Aven's (0.32, 0.1, 0.32, 1) timing curve.
    if (elapsed <= 0)
      return 0;
    if (elapsed >= kTravel)
      return 1;
    double lo = 0, hi = 1;
    for (int i = 0; i < 14; ++i) {
      const double t = (lo + hi) / 2;
      if (0.96 * t * (1 - t) + t * t * t < elapsed / kTravel)
        lo = t;
      else
        hi = t;
    }
    const double t = (lo + hi) / 2;
    return t * (0.3 + t * (2.4 - 1.7 * t));
  }

  static double Curve(double a, double control, double b, double t) {
    return (1 - t) * ((1 - t) * a + t * control) +
           t * ((1 - t) * control + t * b);
  }

  static double Bounce(double ms) {
    if (ms < 0 || ms >= 340)
      return 1;
    if (ms < 90)
      return 1 + 0.14 * ms / 90;
    if (ms < 210)
      return 1.14 - 0.17 * (ms - 90) / 120;
    return 0.97 + 0.03 * (ms - 210) / 130;
  }
};

// A small, input-transparent layered child can cross the Chromium and XAML
// surfaces without resizing the renderer or installing a window-wide popup.
class DownloadFlight {
 public:
  ~DownloadFlight() { Stop(); }

  void Start(HWND owner,
             const Button& button,
             const Grid& indicator,
             POINT origin) {
    Stop();
    owner_ = owner;
    button_ = button;
    if (!Endpoint(target_, client_))
      return;
    origin_ = origin;
    scale_ = button.XamlRoot().RasterizationScale();
    indicator_ = indicator;
    indicator_.CenterPoint({float(indicator.ActualWidth() / 2),
                            float(indicator.ActualHeight() / 2), 0});
    start_ = Clock::now();
    if (!PtInRect(&client_, origin))
      start_ -= std::chrono::milliseconds(DownloadMotion::kTravel);
    timer_ = button.DispatcherQueue().CreateTimer();
    timer_.Interval(std::chrono::milliseconds(16));
    timer_.Tick(
        [this, life = std::weak_ptr<int>(life_)](auto&& sender, auto&&) {
          if (life.expired() || timer_ != sender)
            return;
          try {
            Tick();
          } catch (...) {
            Stop();
          }
        });
    timer_.Start();
  }

  void Stop() noexcept {
    RemoveGlyph();
    try {
      if (timer_)
        timer_.Stop();
      if (indicator_)
        indicator_.Scale({1, 1, 1});
    } catch (...) {
      // The island can already be detached during window retirement.
    }
    timer_ = nullptr;
    indicator_ = nullptr;
    button_ = nullptr;
  }

 private:
  using Clock = std::chrono::steady_clock;

  bool Endpoint(POINT& target, RECT& client) const {
    if (!owner_ || GetForegroundWindow() != owner_ || IsIconic(owner_) ||
        !IsWindowVisible(owner_) || !IsWindowEnabled(owner_) ||
        !GetClientRect(owner_, &client) || !SidebarAnimationsEnabled() ||
        !button_.IsLoaded() || !button_.IsEnabled() ||
        button_.ActualWidth() <= 0 || button_.ActualHeight() <= 0)
      return false;
    for (auto node = button_.as<DependencyObject>(); node;
         node = VisualTreeHelper::GetParent(node)) {
      const auto element = node.try_as<UIElement>();
      if (element && (element.Visibility() != Visibility::Visible ||
                      element.Opacity() == 0 || !element.IsHitTestVisible()))
        return false;
    }
    const auto root = button_.XamlRoot();
    if (!root)
      return false;
    const auto center = button_.TransformToVisual(nullptr).TransformPoint(
        {float(button_.ActualWidth() / 2), float(button_.ActualHeight() / 2)});
    const double dpi = root.RasterizationScale();
    target = {std::lround(center.X * dpi), std::lround(center.Y * dpi)};
    return PtInRect(&client, target);
  }

  void Tick() {
    POINT end{};
    RECT client{};
    if (!Endpoint(end, client) || end.x != target_.x || end.y != target_.y ||
        !EqualRect(&client, &client_) ||
        button_.XamlRoot().RasterizationScale() != scale_) {
      Stop();
      return;
    }
    const double ms =
        std::chrono::duration<double, std::milli>(Clock::now() - start_)
            .count();
    if (ms >= DownloadMotion::kEnd) {
      Stop();
    } else if (ms >= DownloadMotion::kTravel) {
      RemoveGlyph();
      const float size = static_cast<float>(
          DownloadMotion::Bounce(ms - DownloadMotion::kTravel));
      indicator_.Scale({size, size, 1});
    } else if (!Paint(DownloadMotion::Progress(ms))) {
      Stop();
    }
  }

  void RemoveGlyph() noexcept {
    if (glyph_ && IsWindow(glyph_) && GetParent(glyph_) == owner_)
      DestroyWindow(glyph_);
    glyph_ = nullptr;
  }

  bool Paint(double t) {
    const int side = std::lround(40 * scale_);
    if (side < 1 || side > 512 || client_.right < side || client_.bottom < side)
      return false;
    if (!glyph_) {
      glyph_ = CreateWindowExW(
          WS_EX_LAYERED | WS_EX_TRANSPARENT | WS_EX_NOACTIVATE, L"STATIC",
          nullptr, WS_CHILD | WS_DISABLED, 0, 0, side, side, owner_, nullptr,
          GetModuleHandleW(nullptr), nullptr);
      if (!glyph_)
        return false;
    }
    const auto x = DownloadMotion::Curve(
        origin_.x, origin_.x + 0.3 * (target_.x - origin_.x), target_.x, t);
    const auto y = DownloadMotion::Curve(
        origin_.y,
        std::max(16.0 * scale_,
                 std::min(origin_.y, target_.y) - 100.0 * scale_),
        target_.y, t);
    const auto left =
        std::clamp(std::lround(x) - side / 2, 0L, client_.right - side);
    const auto top =
        std::clamp(std::lround(y) - side / 2, 0L, client_.bottom - side);
    const double zoom = scale_ * (t < 0.7 ? 1 - t / 7 : 0.9 - 2 * (t - 0.7));
    const auto opacity = Byte(std::min({1.0, t / 0.12, (1 - t) / 0.18}));
    if (!Draw(side, zoom, opacity))
      return false;
    return SetWindowPos(glyph_, HWND_TOP, left, top, side, side,
                        SWP_NOACTIVATE | SWP_SHOWWINDOW);
  }

  bool Draw(int side, double zoom, BYTE opacity) {
    BITMAPINFO info{};
    info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    info.bmiHeader.biWidth = side;
    info.bmiHeader.biHeight = -side;
    info.bmiHeader.biPlanes = 1;
    info.bmiHeader.biBitCount = 32;
    void* bits = nullptr;
    const auto dc = CreateCompatibleDC(nullptr);
    if (!dc)
      return false;
    const auto bitmap =
        CreateDIBSection(dc, &info, DIB_RGB_COLORS, &bits, nullptr, 0);
    bool painted = false;
    if (bitmap) {
      auto* pixels = static_cast<uint32_t*>(bits);
      for (int row = 0; row < side; ++row) {
        for (int col = 0; col < side; ++col) {
          // Folded white page, dark outline and a soft shadow. The pixel
          // buffer contains artwork only, never the file or a page capture.
          const double x = (col + 0.5 - side / 2.0) / zoom;
          const double y = (row + 0.5 - side / 2.0) / zoom;
          const double edge =
              std::max({std::abs(x) - 11, std::abs(y) - 15, x - y - 19});
          uint32_t pixel = 0;
          if (edge < 0)
            pixel = edge > -0.8 ? 0xff687586
                                : (x > 4 && y < -8 ? 0xffb4c3d6 : 0xffffffff);
          else if (edge < 4)
            pixel = uint32_t((4 - edge) * 15) << 24;
          *pixels++ = pixel;
        }
      }
      const auto previous = SelectObject(dc, bitmap);
      POINT source{};
      SIZE size{side, side};
      BLENDFUNCTION blend{AC_SRC_OVER, 0, opacity, AC_SRC_ALPHA};
      painted = UpdateLayeredWindow(glyph_, nullptr, nullptr, &size, dc,
                                    &source, 0, &blend, ULW_ALPHA);
      SelectObject(dc, previous);
      DeleteObject(bitmap);
    }
    DeleteDC(dc);
    return painted;
  }

  HWND owner_ = nullptr;
  HWND glyph_ = nullptr;
  Button button_{nullptr};
  Grid indicator_{nullptr};
  POINT origin_{}, target_{};
  RECT client_{};
  double scale_ = 1;
  Clock::time_point start_;
  Microsoft::UI::Dispatching::DispatcherQueueTimer timer_{nullptr};
  std::shared_ptr<int> life_ = std::make_shared<int>(0);
};

}  // namespace aven::winui
#endif  // AVEN_WINDOWS_WINUI_DOWNLOAD_FLIGHT_H_

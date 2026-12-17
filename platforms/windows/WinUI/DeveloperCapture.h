#ifndef AVEN_WINDOWS_WINUI_DEVELOPER_CAPTURE_H_
#define AVEN_WINDOWS_WINUI_DEVELOPER_CAPTURE_H_

#include <algorithm>
#include <cmath>
#include <cstring>
#include <memory>
#include <winrt/Microsoft.UI.Xaml.Controls.Primitives.h>
#include <winrt/Microsoft.UI.Xaml.Input.h>
#include <winrt/Microsoft.UI.Xaml.Media.Imaging.h>
#include <winrt/Microsoft.UI.Xaml.Shapes.h>
#include <winrt/Windows.System.h>
#include "../chromium/settings_shortcut_icon_bridge.h"
#include "SidebarStyle.h"

namespace aven::winui {

// A windowed popup stays above the native Chromium child. No desktop pixels
// are read. The frozen frame and the resulting crop use the same coordinates.
class DeveloperCapture : public std::enable_shared_from_this<DeveloperCapture> {
  using Point = Windows::Foundation::Point;
  using PointerArgs = Microsoft::UI::Xaml::Input::PointerRoutedEventArgs;
  using Popup = Controls::Primitives::Popup;

 public:
  DeveloperCapture(ShortcutRouteKey key,
                   const CaptureDisplay& data,
                   const Button& anchor)
      : key_(key),
        serial_(data.serial),
        send_(data.act),
        anchor_(anchor),
        region_(data.region) {}
  ~DeveloperCapture() {
    try {
      Close();
    } catch (...) {
    }
  }
  uint64_t serial() const { return serial_; }
  void Close() {
    if (popup_) {
      auto popup = std::exchange(popup_, nullptr);
      popup.IsOpen(false);
      popup.Child(nullptr);
    }
  }
  bool Receive(const CaptureDisplay& data) {
    if (data.event == CaptureEvent::kHighlight) {
      if (selecting_ && !pressed_)
        Highlight(data.rect);
      return true;
    }
    if (data.event == CaptureEvent::kError) {
      status_.Text(data.message);
      if (panel_) {
        scroll_.IsEnabled(true);
        if (!popup_)
          Show(preview_shell_, preview_x_, preview_y_, copy_);
      }
      return true;
    }
    if (!data.pixels || data.width < 1 || data.height < 1 ||
        int64_t(data.width) * data.height > 48000000)
      return false;
    Imaging::WriteableBitmap bitmap(data.width, data.height);
    auto buffer = bitmap.PixelBuffer();
    if (buffer.Length() != uint64_t(data.width) * data.height * 4)
      return false;
    std::memcpy(buffer.data(), data.pixels, buffer.Length());
    bitmap.Invalidate();
    if (data.event == CaptureEvent::kSelect) {
      viewport_ = data.rect;
      selecting_ = true;
      Select(bitmap);
    } else {
      if (!panel_) {
        Close();
        selecting_ = false;
        Preview(bitmap);
      } else {
        preview_.Source(bitmap);
        scroll_.IsEnabled(true);
        status_.Text(L"");
      }
    }
    return popup_ && popup_.IsOpen() && !popup_.IsConstrainedToRootBounds();
  }

 private:
  void Request(CaptureAction action, CaptureRect rect = {}) {
    if (!popup_ || !send_)
      return;
    if (panel_ &&
        (action == CaptureAction::kLibrary || action == CaptureAction::kSave ||
         action == CaptureAction::kWallpaper))
      scroll_.IsEnabled(false);
    // The system Save dialog deactivates a light-dismiss popup. Park its
    // content explicitly so cancellation can restore the same preview.
    if (action == CaptureAction::kSave)
      Close();
    send_(key_, serial_, action, rect);
  }
  void Cancel() {
    if (send_)
      send_(key_, serial_, CaptureAction::kCancel, {});
  }
  Button Action(const wchar_t* label, CaptureAction action) {
    Button button;
    button.Content(box_value(label));
    Name(button, label);
    button.Click([weak = weak_from_this(), action](auto&&, auto&&) {
      if (auto self = weak.lock())
        self->Request(action);
    });
    return button;
  }
  void Show(const FrameworkElement& body,
            double x,
            double y,
            const Button& focus) {
    const auto root = anchor_.XamlRoot();
    Popup popup;
    popup.XamlRoot(root);
    popup.ShouldConstrainToRootBounds(false);
    popup.IsLightDismissEnabled(!selecting_);
    popup.HorizontalOffset(x);
    popup.VerticalOffset(y);
    body.RequestedTheme(anchor_.ActualTheme());
    body.PreviewKeyDown(
        [weak = weak_from_this()](auto&&, const Input::KeyRoutedEventArgs& e) {
          if (e.Key() == Windows::System::VirtualKey::Escape) {
            e.Handled(true);
            if (auto self = weak.lock())
              self->Cancel();
          }
        });
    popup.Child(body);
    popup.Closed([weak = weak_from_this()](auto&& sender, auto&&) {
      if (auto self = weak.lock(); self && self->popup_ == sender)
        self->Cancel();
    });
    popup_ = popup;
    popup.IsOpen(true);
    focus.Focus(FocusState::Programmatic);
  }
  void Preview(const Imaging::WriteableBitmap& bitmap) {
    auto size = anchor_.XamlRoot().Size();
    const double width = std::min(366., size.Width - 16.);
    const auto point =
        anchor_.TransformToVisual(nullptr).TransformPoint({0, 0});
    const double top = point.Y + anchor_.ActualHeight() + 5;
    Border shell;
    shell.Width(width);
    shell.CornerRadius(Radius(12));
    const bool dark = anchor_.ActualTheme() == ElementTheme::Dark;
    shell.Background(dark ? Brush({255, 36, 38, 43})
                          : Brush({255, 248, 248, 250}));
    shell.BorderBrush(dark ? Brush({255, 78, 79, 84})
                           : Brush({255, 204, 204, 209}));
    shell.BorderThickness({1, 1, 1, 1});
    scroll_ = ScrollViewer();
    scroll_.MaxHeight(std::max(80., size.Height - top - 10));
    scroll_.VerticalScrollBarVisibility(ScrollBarVisibility::Auto);
    shell.Child(scroll_);
    panel_ = StackPanel();
    panel_.Padding({14, 12, 14, 14});
    panel_.Spacing(10);
    scroll_.Content(panel_);
    Grid heading;
    TextBlock title;
    title.Text(region_ ? L"Region Capture" : L"Page Screenshot");
    title.VerticalAlignment(VerticalAlignment::Center);
    title.FontWeight(Windows::UI::Text::FontWeights::SemiBold());
    heading.Children().Append(title);
    auto close = Action(L"Dismiss screenshot", CaptureAction::kCancel);
    close.Content(Glyph(L"\uE711", 12));
    close.Padding({7, 4, 7, 4});
    close.HorizontalAlignment(HorizontalAlignment::Right);
    heading.Children().Append(close);
    panel_.Children().Append(heading);
    Name(preview_, L"Screenshot Preview");
    preview_.Stretch(Stretch::Uniform);
    preview_.MaxHeight(205);
    preview_.Source(bitmap);
    panel_.Children().Append(preview_);
    if (!region_) {
      Grid style;
      Slider hue;
      hue.Maximum(359);
      hue.Value(210);
      hue.Margin({0, 0, 111, 0});
      Name(hue, L"Screenshot background hue");
      hue.ValueChanged(
          [weak = weak_from_this()](
              auto&&,
              const Controls::Primitives::RangeBaseValueChangedEventArgs& e) {
            if (auto self = weak.lock())
              self->ChangeHue(e.NewValue());
          });
      style.Children().Append(hue);
      auto wallpaper = Action(L"Wallpaper", CaptureAction::kWallpaper);
      wallpaper.HorizontalAlignment(HorizontalAlignment::Right);
      style.Children().Append(wallpaper);
      panel_.Children().Append(style);
    }
    auto library = Action(L"Add to Library", CaptureAction::kLibrary);
    library.HorizontalAlignment(HorizontalAlignment::Stretch);
    panel_.Children().Append(library);
    status_ = TextBlock();
    status_.TextWrapping(TextWrapping::Wrap);
    Automation::AutomationProperties::SetLiveSetting(
        status_, Automation::Peers::AutomationLiveSetting::Polite);
    panel_.Children().Append(status_);
    Grid actions;
    actions.ColumnSpacing(6);
    auto copy = Action(L"Copy", CaptureAction::kCopy);
    int column = 0;
    for (const auto& button : {copy, Action(L"Save…", CaptureAction::kSave),
                               Action(L"Retake", CaptureAction::kRetake)}) {
      actions.ColumnDefinitions().Append(ColumnDefinition());
      Grid::SetColumn(button, column++);
      button.HorizontalAlignment(HorizontalAlignment::Stretch);
      actions.Children().Append(button);
    }
    panel_.Children().Append(actions);
    preview_shell_ = shell;
    preview_x_ =
        std::clamp(double(point.X) - width / 2, 8., size.Width - width - 8.);
    preview_y_ = top;
    copy_ = copy;
    Show(shell, preview_x_, preview_y_, copy);
  }
  void ChangeHue(double value) {
    if (!timer_) {
      timer_ = anchor_.DispatcherQueue().CreateTimer();
      timer_.IsRepeating(false);
      timer_.Interval(std::chrono::milliseconds(110));
      timer_.Tick([weak = weak_from_this()](auto&&, auto&&) {
        if (auto self = weak.lock())
          self->Request(CaptureAction::kHue, {self->hue_, 0, 0, 0});
      });
    }
    hue_ = value;
    timer_.Stop();
    timer_.Start();
  }
  void Highlight(CaptureRect rect) {
    const double w = viewport_.width, h = viewport_.height;
    const double x = rect.x * w, y = rect.y * h,
                 dx = std::max(0., rect.width * w),
                 dy = std::max(0., rect.height * h);
    auto box = [](const FrameworkElement& layer, double left, double top,
                  double width, double height) {
      Canvas::SetLeft(layer, left);
      Canvas::SetTop(layer, top);
      layer.Width(std::max(0., width));
      layer.Height(std::max(0., height));
    };
    box(shade_[0], 0, 0, w, y);
    box(shade_[1], 0, y, x, dy);
    box(shade_[2], x + dx, y, w - x - dx, dy);
    box(shade_[3], 0, y + dy, w, h - y - dy);
    box(outline_, x, y, dx, dy);
  }
  Point Position(const PointerArgs& e) const {
    auto p = e.GetCurrentPoint(surface_).Position();
    return {std::clamp(p.X, 0.f, float(viewport_.width)),
            std::clamp(p.Y, 0.f, float(viewport_.height))};
  }
  void Motion(const PointerArgs& e, bool release) {
    SetCursor(LoadCursorW(nullptr, IDC_CROSS));
    const auto p = Position(e);
    const double w = viewport_.width, h = viewport_.height;
    CaptureRect point{p.X / w, p.Y / h, 0, 0};
    if (!pressed_) {
      if (!release)
        Request(CaptureAction::kHover, point);
      return;
    }
    auto dx = std::abs(p.X - start_.X), dy = std::abs(p.Y - start_.Y);
    dragging_ = dragging_ || std::max(dx, dy) >= 4;
    const CaptureRect area{std::min(start_.X, p.X) / w,
                           std::min(start_.Y, p.Y) / h, dx / w, dy / h};
    if (dragging_)
      Highlight(area);
    if (!release)
      return;
    pressed_ = false;
    surface_.ReleasePointerCapture(e.Pointer());
    if (!dragging_)
      Request(CaptureAction::kElement, point);
    else if (dx >= 2 && dy >= 2)
      Request(CaptureAction::kCrop, area);
    else
      status_.Text(L"Select a larger area");
  }
  void Select(const Imaging::WriteableBitmap& bitmap) {
    Grid root;
    root.Width(viewport_.width);
    root.Height(viewport_.height);
    surface_ = Image();
    surface_.Source(bitmap);
    surface_.Stretch(Stretch::Fill);
    Name(surface_, L"Screenshot selection area");
    root.Children().Append(surface_);
    Canvas mask;
    mask.IsHitTestVisible(false);
    const auto dim = Brush({255, 0, 0, 0}, 0.32);
    for (auto& shade : shade_) {
      shade.Background(dim);
      mask.Children().Append(shade);
    }
    outline_.Stroke(Brush({255, 255, 255, 255}));
    outline_.StrokeThickness(1.5);
    DoubleCollection dashes;
    dashes.Append(4);
    dashes.Append(3);
    outline_.StrokeDashArray(dashes);
    mask.Children().Append(outline_);
    root.Children().Append(mask);
    Highlight({});
    surface_.PointerPressed([weak = weak_from_this()](auto&&,
                                                      const PointerArgs& e) {
      auto self = weak.lock();
      if (!self ||
          !e.GetCurrentPoint(self->surface_).Properties().IsLeftButtonPressed())
        return;
      self->pressed_ = self->surface_.CapturePointer(e.Pointer());
      self->dragging_ = false;
      self->start_ = self->Position(e);
      e.Handled(true);
    });
    surface_.PointerMoved(
        [weak = weak_from_this()](auto&&, const PointerArgs& e) {
          if (auto self = weak.lock())
            self->Motion(e, false);
        });
    surface_.PointerReleased(
        [weak = weak_from_this()](auto&&, const PointerArgs& e) {
          if (auto self = weak.lock())
            self->Motion(e, true);
        });
    surface_.PointerCaptureLost([weak = weak_from_this()](auto&&, auto&&) {
      if (auto self = weak.lock())
        self->pressed_ = false;
    });
    StackPanel hint;
    hint.Orientation(Orientation::Horizontal);
    hint.Spacing(10);
    hint.Padding({14, 4, 6, 4});
    hint.Background(Brush({255, 0, 0, 0}, 0.80));
    hint.CornerRadius(Radius(18));
    hint.HorizontalAlignment(HorizontalAlignment::Center);
    hint.VerticalAlignment(VerticalAlignment::Top);
    hint.Margin({0, 10, 0, 0});
    status_.Foreground(Brush({255, 255, 255, 255}));
    status_.Text(L"Drag a rectangle or click an element");
    status_.VerticalAlignment(VerticalAlignment::Center);
    hint.Children().Append(status_);
    auto cancel = Action(L"Cancel", CaptureAction::kCancel);
    cancel.RequestedTheme(ElementTheme::Dark);
    hint.Children().Append(cancel);
    root.Children().Append(hint);
    Show(root, viewport_.x, viewport_.y, cancel);
  }
  ShortcutRouteKey key_;
  uint64_t serial_;
  decltype(CaptureDisplay::act) send_;
  Button anchor_;
  Border preview_shell_{nullptr};
  Button copy_{nullptr};
  double preview_x_ = 0, preview_y_ = 0;
  bool region_, selecting_ = false, pressed_ = false, dragging_ = false;
  CaptureRect viewport_{};
  Point start_{};
  Popup popup_{nullptr};
  StackPanel panel_{nullptr};
  ScrollViewer scroll_{nullptr};
  Image preview_, surface_{nullptr};
  Border shade_[4];
  Shapes::Rectangle outline_;
  TextBlock status_;
  Microsoft::UI::Dispatching::DispatcherQueueTimer timer_{nullptr};
  double hue_ = 210;
};
}  // namespace aven::winui
#endif

#ifndef AVEN_WINDOWS_WINUI_DEVELOPER_CAPTURE_H_
#define AVEN_WINDOWS_WINUI_DEVELOPER_CAPTURE_H_

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstring>
#include <memory>
#include <optional>
#include <utility>
#include <winrt/Microsoft.UI.Dispatching.h>
#include <winrt/Microsoft.UI.Xaml.Controls.Primitives.h>
#include <winrt/Microsoft.UI.Xaml.Input.h>
#include <winrt/Microsoft.UI.Xaml.Media.Imaging.h>
#include <winrt/Microsoft.UI.Xaml.Shapes.h>
#include <winrt/Windows.System.h>
#include "../../desktop/prototype/aven_core_bridge.h"
#include "../chromium/settings_shortcut_icon_bridge.h"
#include "CommandScrim.h"
#include "PopoverMotion.h"
#include "PopoverPolicy.h"

namespace aven::winui {

// A windowed popup stays above the native Chromium child. The frozen frame
// and crop use the same viewport. All XAML geometry stays in host DIPs.
class DeveloperCapture : public std::enable_shared_from_this<DeveloperCapture> {
  using Point = Windows::Foundation::Point;
  using PointerArgs = Microsoft::UI::Xaml::Input::PointerRoutedEventArgs;
  using Popup = Controls::Primitives::Popup;
  using Clock = std::chrono::steady_clock;

 public:
  DeveloperCapture(ShortcutRouteKey key,
                   const CaptureDisplay& data,
                   const FrameworkElement& host,
                   CommandScrim& shield)
      : key_(key),
        serial_(data.serial),
        send_(data.act),
        host_(host),
        shield_(shield),
        region_(data.region),
        full_page_(data.event == CaptureEvent::kFullPagePreview) {}

  bool Matches(ShortcutRouteKey key, uint64_t serial) const {
    return key_ == key && serial_ == serial;
  }

  void Close() {
    send_ = nullptr;
    Detach();
  }

  bool CanDismiss() const {
    return send_ && popup_ && !retiring_ && !saving_ &&
           ResolvePopover(PopoverKind::kClick).handles_escape;
  }

  void Dismiss() {
    if (!CanDismiss())
      return;
    if (!preview_shell_)
      return Cancel();
    retiring_ = true;
    preview_shell_.IsHitTestVisible(false);
    motion_.HideAccessibility(preview_shell_);
    motion_.Play(preview_shell_, offset_, false, [weak = weak_from_this()] {
      if (auto self = weak.lock()) {
        self->faded_ = true;
        self->FinishOutsideInput(true);
      }
    });
  }

  void FinishOutsideInput(bool released) {
    if (!released || (retiring_ && faded_ && !shield_.input_pending()))
      Cancel();
  }

  void OnOwnerDeactivated() {
    // Activation can transfer to the popup's own HWND, or to the Save dialog.
    auto check = [weak = weak_from_this()] {
      const auto self = weak.lock();
      if (!self || !self->popup_)
        return;
      const HWND active = GetForegroundWindow();
      if (active != self->key_.window &&
          GetWindow(active, GW_OWNER) != self->key_.window)
        self->Cancel();
    };
    if (!host_.DispatcherQueue().TryEnqueue(check))
      check();
  }

  void Invalidate() { Cancel(); }

  void Reposition() {
    if (popup_ && preview_shell_ && (!shield_.Place() || !PlacePreview()))
      Cancel();
  }

  bool Receive(const CaptureDisplay& data) {
    if (!send_ || send_ != data.act || region_ != data.region)
      return false;
    if (retiring_)
      return true;
    if (data.event == CaptureEvent::kDismiss) {
      Dismiss();
      return true;
    }
    if (data.event == CaptureEvent::kHighlight) {
      probing_ = false;
      auto pending = std::exchange(next_hover_, std::nullopt);
      if (surface_ && !pointer_ && !busy_ && hovering_) {
        Highlight(data.rect);
        if (pending)
          Request(CaptureAction::kHover, *pending);
      }
      return true;
    }
    busy_ = probing_ = false;
    next_hover_.reset();
    if (data.event == CaptureEvent::kError) {
      Status(data.message);
      if (!preview_shell_) {
        Paint({});
        target_ = {};
        return surface_ && popup_;
      }
      if (std::exchange(saving_, false) && !OpenPreview())
        return false;
      return FinishUpdate();
    }
    if (data.event == CaptureEvent::kPick ||
        data.event == CaptureEvent::kPicked ||
        data.event == CaptureEvent::kResumePicking)
      return ReceivePicker(data);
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
      if (!region_ || popup_ || !LoadSelectionRules())
        return false;
      viewport_ = data.rect;
      const auto size = host_.XamlRoot().Size();
      if (!(viewport_.width > 0 && viewport_.height > 0 && viewport_.x >= 0 &&
            viewport_.y >= 0 &&
            viewport_.x + viewport_.width <= size.Width + 1 &&
            viewport_.y + viewport_.height <= size.Height + 1))
        return false;
      return Select(bitmap);
    }
    const auto expected =
        full_page_ ? CaptureEvent::kFullPagePreview : CaptureEvent::kPreview;
    if (data.event != expected || saving_ || (full_page_ && region_))
      return false;
    anchor_ = data.anchor;
    if (preview_shell_) {
      preview_.Source(bitmap);
      if (!region_ && !full_page_) {
        const auto label = data.uses_wallpaper ? L"Use Gradient" : L"Wallpaper";
        wallpaper_.Content(box_value(label));
        Name(wallpaper_, label);
      }
      Status(data.message);
      return FinishUpdate();
    }
    Detach();
    if (!send_)
      return false;
    Preview(bitmap, data.can_library);
    Status(data.message);
    return OpenPreview();
  }

 private:
  void Detach() {
    hover_motion_.revoke();
    motion_.Stop();
    pointer_.reset();
    if (surface_) {
      surface_.ReleasePointerCaptures();
      surface_.Source(nullptr);
      surface_ = nullptr;
    }
    shield_.CloseAfterInput();
    if (auto popup = std::exchange(popup_, nullptr)) {
      popup.IsOpen(false);
      popup.Child(nullptr);
    }
  }

  void Cancel() {
    if (const auto send = std::exchange(send_, nullptr))
      send(key_, serial_, CaptureAction::kCancel, {});
  }

  void Status(const wchar_t* message, bool error = true) {
    if (preview_shell_) {
      if (error && message && *message)
        status_.Foreground(host_.ActualTheme() == ElementTheme::Dark
                               ? Brush({255, 255, 179, 170})
                               : Brush({255, 150, 35, 28}));
      else
        status_.ClearValue(TextBlock::ForegroundProperty());
    }
    status_.Text(message ? message : L"");
    status_.Visibility(message && *message ? Visibility::Visible
                                           : Visibility::Collapsed);
  }

  bool FinishUpdate() {
    // Keep export bound to the visible style. Only the latest slider sample
    // needs rendering when another asynchronous preview is in flight.
    if (auto hue = std::exchange(next_hue_, std::nullopt))
      Request(CaptureAction::kHue, {*hue, 0, 0, 0});
    else {
      exports_.IsEnabled(true);
      wallpaper_.IsEnabled(true);
      hue_.IsEnabled(true);
      if (popup_ && !PlacePreview())
        return false;
    }
    return true;
  }

  void Request(CaptureAction action, CaptureRect rect = {}) {
    if (!popup_ || !send_ || retiring_)
      return;
    if (action == CaptureAction::kCancel)
      return Dismiss();
    if (full_page_ &&
        (action == CaptureAction::kHue || action == CaptureAction::kWallpaper))
      return;
    if (busy_) {
      if (action == CaptureAction::kHue)
        next_hue_ = rect.x;
      return;
    }
    // Allow one outstanding DOM probe. Selection takes precedence over hover.
    if (action == CaptureAction::kHover && probing_) {
      next_hover_ = rect;
      return;
    }
    probing_ = action == CaptureAction::kHover;
    next_hover_.reset();
    busy_ = !probing_;
    if (preview_shell_) {
      exports_.IsEnabled(false);
      wallpaper_.IsEnabled(false);
      hue_.IsEnabled(action == CaptureAction::kHue);
      if (action == CaptureAction::kWallpaper)
        Status(L"Loading wallpaper…", false);
      // Park the preview during the native dialog. Cancellation reopens
      // the same panel and bitmap with its handlers still attached.
      if (action == CaptureAction::kSave) {
        saving_ = true;
        Detach();
      }
    }
    if (send_)
      send_(key_, serial_, action, rect);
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

  void Prepare(const FrameworkElement& body) {
    body.RequestedTheme(host_.ActualTheme());
    body.TabFocusNavigation(Input::KeyboardNavigationMode::Cycle);
    body.PreviewKeyDown(
        [weak = weak_from_this()](auto&&, const Input::KeyRoutedEventArgs& e) {
          if (auto self = weak.lock()) {
            if (self->retiring_)
              e.Handled(true);
            else if (e.Key() == Windows::System::VirtualKey::Escape) {
              e.Handled(true);
              self->Dismiss();
            }
          }
        });
    Automation::AutomationProperties::SetLiveSetting(
        status_, Automation::Peers::AutomationLiveSetting::Polite);
  }

  bool Show(const FrameworkElement& body, const Button& focus) {
    popup_.XamlRoot(host_.XamlRoot());
    popup_.ShouldConstrainToRootBounds(false);
    popup_.IsLightDismissEnabled(false);
    popup_.Child(body);
    if (preview_shell_ && (!PlacePreview() || !shield_.Open(false)))
      return false;
    popup_.Closed([weak = weak_from_this()](auto&& sender, auto&&) {
      if (auto self = weak.lock(); self && self->popup_ == sender)
        self->Cancel();
    });
    popup_.IsOpen(true);
    if (!popup_ || !popup_.IsOpen() || popup_.IsConstrainedToRootBounds())
      return false;
    body.UpdateLayout();
    return popup_ && focus.Focus(FocusState::Programmatic);
  }

  bool PlacePreview() {
    const auto root = host_.XamlRoot();
    if (!root)
      return false;
    const auto size = root.Size();
    const auto fit = [&](double height) {
      return FitPopover(region_ ? PopoverEdge::kTrailing : PopoverEdge::kBottom,
                        {anchor_.x, anchor_.y, anchor_.width, anchor_.height},
                        size.Width, size.Height, 366, height);
    };
    const auto limit = fit(size.Height);
    if (!limit || limit->height < 60)
      return false;
    preview_shell_.MaxHeight(limit->height);
    preview_shell_.Width(limit->width);
    preview_shell_.Measure(
        {static_cast<float>(limit->width), static_cast<float>(limit->height)});
    const auto frame = fit(preview_shell_.DesiredSize().Height);
    if (!frame)
      return false;
    popup_.HorizontalOffset(frame->x);
    popup_.VerticalOffset(frame->y);
    return true;
  }

  bool OpenPreview() {
    const auto policy = ResolvePopover(PopoverKind::kClick);
    if (!policy.takes_precedence || !policy.consumes_outside)
      return false;
    popup_ = Popup();
    exports_.IsEnabled(true);
    motion_.Prepare(preview_shell_, offset_);
    if (!Show(preview_shell_, copy_))
      return false;
    motion_.Play(preview_shell_, offset_, true, [] {});
    return true;
  }

  void Preview(const Imaging::WriteableBitmap& bitmap, bool can_library) {
    Border shell;
    shell.RenderTransform(offset_);
    shell.CornerRadius(Radius(12));
    const bool dark = host_.ActualTheme() == ElementTheme::Dark;
    shell.Background(dark ? Brush({255, 36, 38, 43})
                          : Brush({255, 248, 248, 250}));
    shell.BorderBrush(dark ? Brush({255, 78, 79, 84})
                           : Brush({255, 204, 204, 209}));
    shell.BorderThickness({1, 1, 1, 1});
    ScrollViewer scroll;
    scroll.VerticalScrollBarVisibility(ScrollBarVisibility::Auto);
    shell.Child(scroll);
    StackPanel panel;
    panel.Padding({14, 12, 14, 14});
    panel.Spacing(10);
    scroll.Content(panel);
    Grid heading;
    TextBlock title;
    title.Text(full_page_ ? L"Full Page Capture"
                          : (region_ ? L"Region Capture" : L"Page Screenshot"));
    Name(shell, title.Text());
    title.VerticalAlignment(VerticalAlignment::Center);
    title.FontWeight(Windows::UI::Text::FontWeights::SemiBold());
    heading.Children().Append(title);
    auto close = Action(L"Dismiss screenshot", CaptureAction::kCancel);
    close.Content(NamedGlyph(L"xmark", 12));
    close.Padding({7, 4, 7, 4});
    close.HorizontalAlignment(HorizontalAlignment::Right);
    heading.Children().Append(close);
    panel.Children().Append(heading);
    Name(preview_, L"Screenshot Preview");
    preview_.Stretch(Stretch::Uniform);
    preview_.MaxHeight(205);
    preview_.Source(bitmap);
    panel.Children().Append(preview_);
    if (!region_ && !full_page_) {
      Grid style;
      hue_.Maximum(359);
      hue_.Value(210);
      hue_.Margin({0, 0, 111, 0});
      Name(hue_, L"Screenshot background hue");
      hue_.ValueChanged(
          [weak = weak_from_this()](
              auto&&,
              const Controls::Primitives::RangeBaseValueChangedEventArgs& e) {
            if (auto self = weak.lock())
              self->Request(CaptureAction::kHue, {e.NewValue(), 0, 0, 0});
          });
      style.Children().Append(hue_);
      wallpaper_ = Action(L"Wallpaper", CaptureAction::kWallpaper);
      wallpaper_.HorizontalAlignment(HorizontalAlignment::Right);
      style.Children().Append(wallpaper_);
      panel.Children().Append(style);
    }
    status_ = TextBlock();
    status_.TextWrapping(TextWrapping::Wrap);
    panel.Children().Append(status_);
    StackPanel output;
    output.Spacing(10);
    exports_.IsTabStop(false);
    exports_.HorizontalContentAlignment(HorizontalAlignment::Stretch);
    exports_.Content(output);
    if (can_library) {
      auto library = Action(L"Add to Library", CaptureAction::kLibrary);
      library.HorizontalAlignment(HorizontalAlignment::Stretch);
      output.Children().Append(library);
    }
    Grid actions;
    actions.ColumnSpacing(6);
    copy_ = Action(L"Copy", CaptureAction::kCopy);
    int column = 0;
    for (const auto& button : {copy_, Action(L"Save…", CaptureAction::kSave),
                               Action(L"Retake", CaptureAction::kRetake)}) {
      actions.ColumnDefinitions().Append(ColumnDefinition());
      Grid::SetColumn(button, column++);
      button.HorizontalAlignment(HorizontalAlignment::Stretch);
      actions.Children().Append(button);
    }
    output.Children().Append(actions);
    panel.Children().Append(exports_);
    preview_shell_ = shell;
    Prepare(shell);
  }

  bool LoadSelectionRules() {
    const auto core = GetModuleHandleW(L"AvenCoreDesktopBridge.dll");
    if (!core)
      return false;
    point_ = reinterpret_cast<decltype(point_)>(
        GetProcAddress(core, "aven_core_capture_point"));
    drag_ = reinterpret_cast<decltype(drag_)>(
        GetProcAddress(core, "aven_core_capture_drag"));
    valid_ = reinterpret_cast<decltype(valid_)>(
        GetProcAddress(core, "aven_core_capture_valid_rect"));
    return point_ && drag_ && valid_;
  }

  void Paint(CaptureRect rect) {
    displayed_ = rect;
    const float x = static_cast<float>(rect.x * viewport_.width);
    const float y = static_cast<float>(rect.y * viewport_.height);
    const float w = static_cast<float>(rect.width * viewport_.width);
    const float h = static_cast<float>(rect.height * viewport_.height);
    opening_.Rect({x, y, w, h});
    for (const auto& line : {shadow_, outline_}) {
      Canvas::SetLeft(line, x);
      Canvas::SetTop(line, y);
      line.Width(w);
      line.Height(h);
    }
  }

  // Solve the (0.22, 1, 0.36, 1) timing curve in the time axis. Each frame
  // updates the cutout and its outline together, even during a reversal.
  static CaptureRect Interpolate(CaptureRect from,
                                 CaptureRect to,
                                 double elapsed_ms) {
    if (elapsed_ms <= 0)
      return from;
    if (elapsed_ms >= 140)
      return to;
    double lo = 0, hi = 1;
    for (int i = 0; i < 16; ++i) {
      const double t = (lo + hi) / 2, u = 1 - t;
      const double x = 3 * u * t * (0.22 * u + 0.36 * t) + t * t * t;
      if (x < elapsed_ms / 140)
        lo = t;
      else
        hi = t;
    }
    const double u = 1 - (lo + hi) / 2;
    const double eased = 1 - u * u * u;
    return {std::lerp(from.x, to.x, eased), std::lerp(from.y, to.y, eased),
            std::lerp(from.width, to.width, eased),
            std::lerp(from.height, to.height, eased)};
  }

  void Highlight(CaptureRect rect) {
    if (!valid_(rect.x, rect.y, rect.width, rect.height))
      rect = {};
    if (target_.x == rect.x && target_.y == rect.y &&
        target_.width == rect.width && target_.height == rect.height)
      return;
    hover_motion_.revoke();
    target_ = rect;
    if (!displayed_.width || !rect.width || !SidebarAnimationsEnabled())
      return Paint(rect);
    hover_motion_ = CompositionTarget::Rendering(
        auto_revoke, [weak = weak_from_this(), from = displayed_, rect,
                      start = Clock::now()](auto&&, auto&&) {
          if (auto self = weak.lock()) {
            const double ms =
                std::chrono::duration<double, std::milli>(Clock::now() - start)
                    .count();
            if (ms >= 140 || !SidebarAnimationsEnabled()) {
              self->hover_motion_.revoke();
              self->Paint(rect);
            } else {
              self->Paint(Interpolate(from, rect, ms));
            }
          }
        });
  }

  bool ReceivePicker(const CaptureDisplay& data) {
    if (data.event == CaptureEvent::kPick) {
      if (popup_ || !region_ || !LoadSelectionRules())
        return false;
      viewport_ = data.rect;
      const auto size = host_.XamlRoot().Size();
      if (!(viewport_.width > 0 && viewport_.height > 0 && viewport_.x >= 0 &&
            viewport_.y >= 0 &&
            viewport_.x + viewport_.width <= size.Width + 1 &&
            viewport_.y + viewport_.height <= size.Height + 1))
        return false;
      picking_ = true;
      // Use an empty hit target over the live document. No pixels leave the
      // pane.
      Imaging::WriteableBitmap empty(1, 1);
      std::memset(empty.PixelBuffer().data(), 0, 4);
      return Select(empty);
    }
    if (!picking_ || !popup_ || !surface_)
      return false;
    const bool picked = data.event == CaptureEvent::kPicked;
    hovering_ = false;
    hover_motion_.revoke();
    target_ = {};
    Paint({});
    surface_.IsHitTestVisible(!picked);
    selection_mask_.Visibility(picked ? Visibility::Collapsed
                                      : Visibility::Visible);
    choices_.Visibility(picked ? Visibility::Visible : Visibility::Collapsed);
    Status(data.message, false);
    return cancel_.Focus(FocusState::Programmatic);
  }
  bool picking_ = false;
  Canvas selection_mask_{nullptr};
  StackPanel choices_{nullptr};
  Button cancel_{nullptr};

  void Motion(const PointerArgs& e, bool release) {
    e.Handled(true);
    if (!surface_ || busy_ ||
        (pointer_ && *pointer_ != e.Pointer().PointerId()))
      return;
    SetCursor(LoadCursorW(nullptr, IDC_CROSS));
    const auto p = e.GetCurrentPoint(surface_).Position();
    const double w = viewport_.width, h = viewport_.height;
    CaptureRect point{};
    if (!point_(w, h, p.X, p.Y, &point.x, &point.y)) {
      if (release && pointer_)
        surface_.ReleasePointerCapture(e.Pointer());
      return;
    }
    if (!pointer_) {
      if (!release) {
        hovering_ = true;
        Request(CaptureAction::kHover, point);
      }
      return;
    }
    CaptureRect area{};
    const auto kind = drag_(w, h, start_.X, start_.Y, p.X, p.Y, dragging_,
                            &area.x, &area.y, &area.width, &area.height);
    if (kind > 0) {
      dragging_ = true;
      target_ = picking_ ? CaptureRect{} : area;
      Paint(target_);
    }
    if (!release)
      return;
    pointer_.reset();
    surface_.ReleasePointerCapture(e.Pointer());
    if (kind == 0)
      Request(CaptureAction::kElement, point);
    else if (picking_)
      Status(L"Click an element to hide it", false);
    else if (kind == 2)
      Request(CaptureAction::kCrop, area);
    else
      Status(L"Select a larger area");
  }

  bool Select(const Imaging::WriteableBitmap& bitmap) {
    Grid root;
    root.Width(viewport_.width);
    root.Height(viewport_.height);
    root.PointerWheelChanged(
        [](auto&&, const PointerArgs& e) { e.Handled(true); });
    surface_ = Image();
    surface_.Source(bitmap);
    surface_.Stretch(Stretch::Fill);
    Name(surface_, picking_ ? L"Select an element to hide"
                            : L"Screenshot selection area");
    root.Children().Append(surface_);
    Canvas mask;
    selection_mask_ = mask;
    mask.IsHitTestVisible(false);
    // One fill covers the complement of the opening. No stacked dimmers or
    // translucent seams cross the selected pixels at fractional DPI.
    GeometryGroup shade;
    shade.FillRule(FillRule::EvenOdd);
    RectangleGeometry viewport;
    viewport.Rect({0, 0, static_cast<float>(viewport_.width),
                   static_cast<float>(viewport_.height)});
    shade.Children().Append(viewport);
    shade.Children().Append(opening_);
    Shapes::Path dim;
    dim.Data(shade);
    dim.Fill(Brush({255, 0, 0, 0}, 0.32));
    mask.Children().Append(dim);
    shadow_.Stroke(Brush({255, 0, 0, 0}, 0.5));
    shadow_.StrokeThickness(2.5);
    mask.Children().Append(shadow_);
    outline_.Stroke(Brush({255, 255, 255, 255}));
    outline_.StrokeThickness(1.5);
    DoubleCollection dashes;
    dashes.Append(4);
    dashes.Append(3);
    outline_.StrokeDashArray(dashes);
    mask.Children().Append(outline_);
    root.Children().Append(mask);
    Paint({});
    surface_.PointerPressed(
        [weak = weak_from_this()](auto&&, const PointerArgs& e) {
          e.Handled(true);
          auto self = weak.lock();
          if (!self || !self->surface_ || self->busy_ || self->pointer_)
            return;
          const auto point = e.GetCurrentPoint(self->surface_);
          if (!point.Properties().IsLeftButtonPressed() ||
              !self->surface_.CapturePointer(e.Pointer()))
            return;
          self->hover_motion_.revoke();
          self->next_hover_.reset();
          self->target_ = self->displayed_;
          self->hovering_ = self->dragging_ = false;
          self->pointer_ = e.Pointer().PointerId();
          self->start_ = point.Position();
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
    surface_.PointerCaptureLost(
        [weak = weak_from_this()](auto&&, const PointerArgs& e) {
          if (auto self = weak.lock();
              self && self->pointer_ == e.Pointer().PointerId()) {
            self->pointer_.reset();
            self->target_ = {};
            self->Paint({});
          }
        });
    surface_.PointerExited([weak = weak_from_this()](auto&&, auto&&) {
      if (auto self = weak.lock(); self && !self->pointer_) {
        self->hovering_ = false;
        self->next_hover_.reset();
        self->Highlight({});
      }
    });
    Grid hint;
    ColumnDefinition text, button;
    button.Width({1, GridUnitType::Auto});
    hint.ColumnDefinitions().Append(text);
    hint.ColumnDefinitions().Append(button);
    hint.ColumnSpacing(10);
    hint.Padding({14, 4, 6, 4});
    hint.Background(Brush({255, 0, 0, 0}, 0.80));
    hint.CornerRadius(Radius(18));
    hint.HorizontalAlignment(HorizontalAlignment::Center);
    hint.VerticalAlignment(VerticalAlignment::Top);
    hint.Margin({0, 10, 0, 0});
    status_.Foreground(Brush({255, 255, 255, 255}));
    status_.Text(picking_ ? L"Click an element to hide it"
                          : L"Drag a rectangle or click an element");
    status_.TextWrapping(TextWrapping::Wrap);
    status_.VerticalAlignment(VerticalAlignment::Center);
    hint.Children().Append(status_);
    auto cancel = Action(L"Cancel", CaptureAction::kCancel);
    Name(cancel, picking_ ? L"Cancel element selection" : L"Cancel capture");
    Automation::AutomationProperties::SetAcceleratorKey(cancel, L"Esc");
    cancel.RequestedTheme(ElementTheme::Dark);
    StackPanel actions;
    actions.Orientation(Orientation::Horizontal);
    actions.Spacing(6);
    Grid::SetColumn(actions, 1);
    actions.Children().Append(cancel);
    if (picking_) {
      cancel_ = cancel;
      choices_ = StackPanel();
      choices_.RequestedTheme(ElementTheme::Dark);
      choices_.Orientation(Orientation::Horizontal);
      choices_.Spacing(6);
      choices_.Visibility(Visibility::Collapsed);
      choices_.Children().Append(Action(L"Undo", CaptureAction::kUndoElement));
      choices_.Children().Append(Action(L"Save", CaptureAction::kSaveElement));
      actions.Children().Append(choices_);
    }
    hint.Children().Append(actions);
    root.Children().Append(hint);
    Prepare(root);
    popup_ = Popup();
    popup_.HorizontalOffset(viewport_.x);
    popup_.VerticalOffset(viewport_.y);
    return Show(root, cancel);
  }

  ShortcutRouteKey key_;
  uint64_t serial_;
  decltype(CaptureDisplay::act) send_;
  FrameworkElement host_;
  CommandScrim& shield_;
  bool region_, full_page_, retiring_ = false, faded_ = false, saving_ = false,
                            busy_ = false;
  Popup popup_{nullptr};
  TextBlock status_;
  CaptureRect viewport_{}, anchor_{}, displayed_{}, target_{};
  decltype(&aven_core_capture_point) point_ = nullptr;
  decltype(&aven_core_capture_drag) drag_ = nullptr;
  decltype(&aven_core_capture_valid_rect) valid_ = nullptr;
  Image surface_{nullptr};
  RectangleGeometry opening_;
  Shapes::Rectangle shadow_, outline_;
  CompositionTarget::Rendering_revoker hover_motion_;
  Point start_{};
  std::optional<uint32_t> pointer_;
  bool dragging_ = false, hovering_ = false, probing_ = false;
  std::optional<CaptureRect> next_hover_;
  Border preview_shell_{nullptr};
  Button copy_{nullptr}, wallpaper_;
  ContentControl exports_;
  Image preview_;
  Slider hue_;
  std::optional<double> next_hue_;
  PopoverMotion motion_;
  TranslateTransform offset_;
};
}  // namespace aven::winui
#endif

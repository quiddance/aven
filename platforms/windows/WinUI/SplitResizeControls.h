#ifndef AVEN_WINDOWS_WINUI_SPLIT_RESIZE_CONTROLS_H_
#define AVEN_WINDOWS_WINUI_SPLIT_RESIZE_CONTROLS_H_

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <functional>
#include <limits>
#include <memory>
#include <optional>
#include <span>
#include <string_view>
#include <utility>
#include <vector>

#include <winrt/Microsoft.UI.Input.Interop.h>
#include <winrt/Microsoft.UI.Xaml.Controls.Primitives.h>
#include <winrt/Microsoft.UI.Xaml.Markup.h>
#include <winrt/Microsoft.UI.Xaml.Media.h>
#include <winrt/Windows.Devices.Haptics.h>
#include <winrt/Windows.Devices.Input.h>
#include <winrt/Windows.Foundation.Metadata.h>
#include <winrt/Windows.System.h>

#include "../chromium/split_resize_bridge.h"
#include "SidebarStyle.h"

namespace aven::winui {

// Native publishes the shared divider geometry; these controls never size
// pages.
class SplitResizeControls {
 public:
  explicit SplitResizeControls(const SidebarStyle& style) : style_(style) {}
  ~SplitResizeControls() {
    const auto current = std::exchange(gesture_, std::nullopt);
    const auto callbacks = callbacks_;
    const HWND owner = owner_;
    lifetime_.reset();
    RevokeMoveFrame();
    RevokeCaptureHandlers();
    ClearFeedback();
    if (current)
      ReleaseCapture(*current);
    Close();
    if (current && current->ticket && callbacks.cancel)
      callbacks.cancel(callbacks.context, owner, current->ticket,
                       current->serial);
  }

  void Bind(HWND owner,
            SplitResizeCallbacks callbacks,
            std::function<bool()> available) {
    const auto life = std::weak_ptr<int>(lifetime_);
    Cancel();
    if (life.expired())
      return;
    Close();
    owner_ = owner;
    callbacks_ = callbacks;
    available_ = std::move(available);
    generation_ = 0;
  }

  bool Update(const XamlRoot& root,
              uint64_t generation,
              std::span<const SplitResizeDisplay> records) {
    RECT client{};
    const UINT dpi = owner_ ? GetDpiForWindow(owner_) : 0;
    bool valid = root && dpi && records.size() <= 4 &&
                 (records.empty() || generation) &&
                 GetClientRect(owner_, &client);
    std::vector<SplitResizeKind> kinds;
    for (const auto& item : records) {
      valid = valid && item.kind <= SplitResizeKind::kRight &&
              std::ranges::find(kinds, item.kind) == kinds.end() &&
              item.frame.left >= 0 && item.frame.top >= 0 &&
              item.frame.right <= client.right &&
              item.frame.bottom <= client.bottom &&
              item.frame.right > item.frame.left &&
              item.frame.bottom > item.frame.top &&
              (item.horizontal ? item.frame.right - item.frame.left
                               : item.frame.bottom - item.frame.top) <=
                  std::ceil(6.0 * dpi / 96) &&
              std::isfinite(item.value) && std::isfinite(item.minimum) &&
              std::isfinite(item.maximum) && item.minimum > 0 &&
              item.minimum <= item.maximum && item.maximum < 1 &&
              item.value > 0 && item.value < 1;
      kinds.push_back(item.kind);
    }
    const auto life = std::weak_ptr<int>(lifetime_);
    const auto publication = ++publication_;
    const auto current = [&] {
      return !life.expired() && publication_ == publication;
    };
    const bool committing = gesture_ && gesture_->committing;
    if (!valid || root != root_ || dpi != dpi_ ||
        (!committing &&
         (generation != generation_ ||
          (gesture_ &&
           std::ranges::find(kinds, gesture_->handle->display.kind) ==
               kinds.end())))) {
      Cancel();
      if (!current())
        return false;
    }
    if (!valid) {
      Close();
      return false;
    }
    const bool replace =
        generation != generation_ || root != root_ || dpi != dpi_;
    const HWND origin = GetFocus();
    const HWND foreground = GetForegroundWindow();
    const auto focused = replace && root == root_ ? KeyboardHandle() : nullptr;
    if (!current())
      return false;
    root_ = root;
    dpi_ = dpi;
    generation_ = generation;
    std::vector<std::shared_ptr<Handle>> next;
    for (const auto& item : records) {
      const auto previous = std::ranges::find_if(handles_, [&](const auto& h) {
        return h->display.kind == item.kind;
      });
      auto handle = replace || previous == handles_.end() ||
                            (*previous)->display.horizontal != item.horizontal
                        ? Make(item)
                        : *previous;
      handle->display = item;
      Sync(handle);
      if (!current())
        return false;
      next.push_back(handle);
    }
    // Retire old peers before closing their popups can dispatch UIA events.
    // Transfer keyboard focus only from the exact still-focused slider.
    const auto previous = std::exchange(handles_, next);
    if (focused) {
      const auto replacement =
          std::ranges::find_if(handles_, [&](const auto& h) {
            return h->display.kind == focused->display.kind &&
                   h->display.horizontal == focused->display.horizontal;
          });
      if (replacement != handles_.end() && GetFocus() == origin &&
          GetForegroundWindow() == foreground) {
        const auto h = *replacement;
        h->popup.XamlRoot(root_);
        if (current())
          h->popup.IsOpen(true);
        if (current() && GetFocus() == origin && !GetCapture() &&
            GetForegroundWindow() == foreground &&
            focused->input.FocusState() == FocusState::Keyboard &&
            Input::FocusManager::GetFocusedElement(root) == focused->input)
          h->input.Focus(FocusState::Keyboard);
      }
    }
    for (const auto& handle : previous) {
      if (std::ranges::find(next, handle) == next.end())
        handle->popup.IsOpen(false);
    }
    if (!current())
      return false;
    Refresh();
    return true;
  }

  void Refresh() {
    const auto life = std::weak_ptr<int>(lifetime_);
    const bool visible = available_ && available_();
    if (life.expired())
      return;
    if (!visible) {
      Cancel();
      if (life.expired())
        return;
    }
    for (const auto& h : handles_) {
      h->input.IsEnabled(visible);
      h->input.IsHitTestVisible(visible);
      h->input.IsTabStop(visible);
      Automation::AutomationProperties::SetAccessibilityView(
          h->input, visible ? Automation::Peers::AccessibilityView::Content
                            : Automation::Peers::AccessibilityView::Raw);
      if (visible)
        h->popup.XamlRoot(root_);
      h->popup.IsOpen(visible);
    }
  }

  bool Captured(uint64_t serial, HWND capture, bool released) const {
    if (!gesture_ || gesture_->serial != serial ||
        gesture_->released != released || GetCapture() != capture ||
        (capture && !OwnsCaptureWindow(capture)))
      return false;
    try {
      if (!gesture_->capture || !gesture_->contact ||
          gesture_->capture != CaptureTarget() ||
          gesture_->contact.PointerId() != gesture_->pointer)
        return false;
      bool captured = false;
      for (const auto& pointer : gesture_->capture.PointerCaptures())
        captured |= pointer.PointerId() == gesture_->pointer;
      return released ? !capture && !captured : captured;
    } catch (const winrt::hresult_error&) {
      return false;
    }
  }

  bool OwnsCaptureWindow(HWND capture) const {
    for (HWND at = GetAncestor(capture, GA_ROOT); at;
         at = GetWindow(at, GW_OWNER))
      if (at == owner_)
        return true;
    return false;
  }

  bool Invalidate(uint64_t serial) {
    if (serial ? (!gesture_ || gesture_->serial != serial)
               : gesture_.has_value())
      return false;
    const auto life = std::weak_ptr<int>(lifetime_);
    const auto before_serial = serial_, before_generation = generation_;
    Cancel();
    if (!life.expired() && !gesture_ && serial_ == before_serial &&
        generation_ == before_generation)
      Close();
    return true;
  }

  void Hide() {
    const auto life = std::weak_ptr<int>(lifetime_);
    Cancel();
    if (life.expired())
      return;
    for (const auto& h : handles_)
      h->popup.IsOpen(false);
  }

  bool OwnsPopup(const UIElement& child) const {
    return std::ranges::any_of(handles_, [&](const auto& h) {
      return h->popup.IsOpen() && child == h->input;
    });
  }
  bool OwnsIdlePopup(HWND owner,
                     const Controls::Primitives::Popup& popup) const {
    if (!owner || owner != owner_ || !root_ || !popup || !popup.IsOpen() ||
        popup.XamlRoot() != root_ || Active() || GetCapture())
      return false;
    const auto child = popup.Child();
    const auto focused = Input::FocusManager::GetFocusedElement(root_);
    return child && std::ranges::any_of(handles_, [&](const auto& h) {
             return h->popup == popup && h->input == child && !h->setting &&
                    h->input != focused &&
                    h->input.FocusState() == FocusState::Unfocused;
           });
  }
  bool OwnsFocusedPopup(HWND foreground) const {
    const HWND owner = owner_;
    const auto root = root_;
    const auto life = std::weak_ptr<int>(lifetime_);
    const HWND focus = GetFocus();
    if (!owner || !root || !foreground || foreground == owner ||
        GetAncestor(owner, GA_ROOT) != owner ||
        GetAncestor(foreground, GA_ROOT) != foreground ||
        GetWindow(foreground, GW_OWNER) != owner || !IsWindowVisible(owner) ||
        !IsWindowEnabled(owner) || IsIconic(owner) ||
        !IsWindowVisible(foreground) || !IsWindowEnabled(foreground) ||
        !focus || GetAncestor(focus, GA_ROOT) != foreground)
      return false;
    DWORD process = 0;
    const auto current = [&](HWND window) {
      return GetWindowThreadProcessId(window, &process) ==
                 GetCurrentThreadId() &&
             process == GetCurrentProcessId();
    };
    wchar_t name[96]{};
    if (!current(owner) || !current(foreground) || !current(focus) ||
        !GetClassNameW(foreground, name, 96) ||
        std::wstring_view(name) !=
            L"Microsoft.UI.Content.PopupWindowSiteBridge")
      return false;
    try {
      const auto focused =
          Input::FocusManager::GetFocusedElement(root).try_as<Slider>();
      if (!focused || !focused.IsLoaded() || !focused.IsEnabled() ||
          !focused.IsHitTestVisible() || focused.XamlRoot() != root ||
          focused.FocusState() == FocusState::Unfocused)
        return false;
      return !life.expired() && owner_ == owner && root_ == root &&
             OwnsPopup(focused);
    } catch (const winrt::hresult_error&) {
      return false;
    }
  }

  bool Active() const { return gesture_.has_value(); }

 private:
  friend struct SidebarSpacesTest;
  struct Handle {
    SplitResizeDisplay display;
    uint64_t generation = 0;
    Slider input;
    Controls::Primitives::Popup popup;
    bool setting = false, hovered = false;
  };
  std::shared_ptr<Handle> KeyboardHandle() const {
    const auto life = std::weak_ptr<int>(lifetime_);
    if (!root_ || gesture_ || GetCapture() || !available_ || !available_() ||
        life.expired())
      return nullptr;
    const HWND focus = GetFocus();
    const HWND foreground = GetForegroundWindow();
    wchar_t name[64]{};
    if (!focus || GetAncestor(focus, GA_ROOT) != foreground ||
        !GetClassNameW(focus, name, 64) ||
        std::wstring_view(name) != L"InputSiteWindowClass" ||
        (foreground != owner_ && !OwnsFocusedPopup(foreground)) ||
        life.expired())
      return nullptr;
    const auto focused = Input::FocusManager::GetFocusedElement(root_);
    if (life.expired())
      return nullptr;
    for (const auto& h : handles_)
      if (h->popup.IsOpen() && h->input == focused && h->input.IsEnabled() &&
          h->input.FocusState() == FocusState::Keyboard)
        return h;
    return nullptr;
  }
  struct PointerSample {
    POINT screen;
    uint32_t frame_id;
    uint64_t timestamp;
  };
  struct Gesture {
    std::shared_ptr<Handle> handle;
    uint64_t serial, ticket;
    uint32_t pointer;
    UIElement capture{nullptr};
    Input::Pointer contact{nullptr};
    std::optional<std::pair<uint32_t, uint64_t>> last_move = std::nullopt;
    std::optional<POINT> pending_move = std::nullopt;
    std::optional<POINT> last_dispatched_move = std::nullopt;
    bool released = false, committing = false, dispatching_move = false;
    bool capture_dropped = false;
  };

  UIElement CaptureTarget() const {
    try {
      const auto content = root_ ? root_.Content() : nullptr;
      return content && content.XamlRoot() == root_ ? content : nullptr;
    } catch (const winrt::hresult_error&) {
      return nullptr;
    }
  }

  static bool ReleaseCapture(const Gesture& gesture) noexcept {
    if (gesture.capture_dropped)
      return true;
    try {
      if (gesture.capture && gesture.contact)
        gesture.capture.ReleasePointerCapture(gesture.contact);
      return true;
    } catch (const winrt::hresult_error&) {
      return false;
    }
  }

  void RevokeCaptureHandlers() noexcept {
    // Detach this generation before removal can reenter another gesture.
    auto moved = std::move(capture_moved_);
    auto released = std::move(capture_released_);
    auto canceled = std::move(capture_canceled_);
    auto lost = std::move(capture_lost_);
    moved.revoke();
    released.revoke();
    canceled.revoke();
    lost.revoke();
  }

  bool CaptureEvents(const UIElement& capture, uint64_t serial) {
    const auto life = std::weak_ptr<int>(lifetime_);
    try {
      auto moved = capture.PointerMoved(
          auto_revoke, [this, life, serial](auto&&, const auto& e) {
            if (!life.expired() && gesture_ && gesture_->serial == serial) {
              const auto h = gesture_->handle;
              Move(h, e);
            }
          });
      auto released = capture.PointerReleased(
          auto_revoke, [this, life, serial](auto&&, const auto& e) {
            if (!life.expired() && gesture_ && gesture_->serial == serial) {
              const auto h = gesture_->handle;
              End(h, e);
            }
          });
      auto canceled = capture.PointerCanceled(
          auto_revoke, [this, life, serial](auto&&, const auto& e) {
            if (!life.expired() && gesture_ && gesture_->serial == serial &&
                gesture_->pointer == e.Pointer().PointerId())
              Cancel();
          });
      auto lost = capture.PointerCaptureLost(
          auto_revoke, [this, life, serial](auto&&, const auto& e) {
            if (!life.expired() && gesture_ && gesture_->serial == serial &&
                gesture_->pointer == e.Pointer().PointerId() &&
                !gesture_->released)
              Cancel();
          });
      if (life.expired() || !gesture_ || gesture_->serial != serial)
        return false;
      capture_moved_ = std::move(moved);
      capture_released_ = std::move(released);
      capture_canceled_ = std::move(canceled);
      capture_lost_ = std::move(lost);
      return true;
    } catch (const winrt::hresult_error&) {
      return false;
    }
  }

  static const wchar_t* Title(const SplitResizeDisplay& d) {
    switch (d.kind) {
      case SplitResizeKind::kTop:
        return L"Resize top pages";
      case SplitResizeKind::kBottom:
        return L"Resize bottom pages";
      case SplitResizeKind::kLeft:
        return L"Resize left pages";
      case SplitResizeKind::kRight:
        return L"Resize right pages";
      default:
        return d.horizontal ? L"Resize pages horizontally"
                            : L"Resize pages vertically";
    }
  }

  std::shared_ptr<Handle> Make(const SplitResizeDisplay& display) {
    auto h = std::make_shared<Handle>();
    h->display = display;
    h->generation = generation_;
    h->input.Orientation(display.horizontal ? Orientation::Horizontal
                                            : Orientation::Vertical);
    Name(h->input, Title(display));
    h->input.MinWidth(0);
    h->input.MinHeight(0);
    h->input.AllowFocusOnInteraction(false);
    h->input.UseSystemFocusVisuals(false);
    h->input.IsThumbToolTipEnabled(false);
    h->input.Background(Brush({255, 0, 0, 0}, 0));
    h->input.Foreground(style_.primary());
    h->input.SmallChange(1);
    h->input.StepFrequency(.01);
    const auto shape =
        display.horizontal
            ? L"<Border Width='2' Height='28' MaxHeight='{TemplateBinding "
              L"Height}' HorizontalAlignment='Center' "
              L"VerticalAlignment='Center' CornerRadius='1' "
              L"Background='{TemplateBinding Foreground}'/>"
            : L"<Border Width='28' MaxWidth='{TemplateBinding Width}' "
              L"Height='2' HorizontalAlignment='Center' "
              L"VerticalAlignment='Center' CornerRadius='1' "
              L"Background='{TemplateBinding Foreground}'/>";
    h->input.Template(
        Markup::XamlReader::Load(
            hstring(L"<ControlTemplate "
                    L"xmlns='http://schemas.microsoft.com/winfx/2006/xaml/"
                    L"presentation' TargetType='Slider'><Border "
                    L"Background='{TemplateBinding Background}'>") +
            shape + L"</Border></ControlTemplate>")
            .as<ControlTemplate>());
    Automation::AutomationProperties::SetHelpText(
        h->input,
        L"Drag to resize. Snaps to equal sizes. Use arrow keys to adjust.");
    h->popup.ShouldConstrainToRootBounds(false);
    h->popup.IsLightDismissEnabled(false);
    h->popup.Child(h->input);
    const auto life = std::weak_ptr<int>(lifetime_);
    const auto weak = std::weak_ptr<Handle>(h);
    using namespace Input;
    const auto handler = [&](auto event, auto callback) {
      h->input.AddHandler(event, box_value(PointerEventHandler(callback)),
                          true);
    };
    handler(UIElement::PointerPressedEvent(),
            [this, life, weak](auto&&, const auto& e) {
              if (const auto h = weak.lock();
                  h && !life.expired() &&
                  std::ranges::find(handles_, h) != handles_.end())
                Begin(h, e);
            });
    h->input.PointerEntered([this, life, weak](auto&&, auto&&) {
      if (const auto h = weak.lock(); h && !life.expired()) {
        h->hovered = true;
        Paint(h);
        SetCursor(LoadCursorW(nullptr,
                              h->display.horizontal ? IDC_SIZEWE : IDC_SIZENS));
      }
    });
    h->input.PointerExited([this, life, weak](auto&&, auto&&) {
      if (const auto h = weak.lock(); h && !life.expired()) {
        h->hovered = false;
        Paint(h);
        StopFeedback();
      }
    });
    h->input.GotFocus([this, life, weak](auto&&, auto&&) {
      if (const auto h = weak.lock(); h && !life.expired())
        Paint(h);
    });
    h->input.LostFocus([this, life, weak](auto&&, auto&&) {
      if (const auto h = weak.lock(); h && !life.expired())
        Paint(h);
    });
    h->input.PreviewKeyDown(
        [this, life, weak](auto&&, const KeyRoutedEventArgs& e) {
          const auto h = weak.lock();
          if (!h || life.expired() ||
              std::ranges::find(handles_, h) == handles_.end())
            return;
          using Key = Windows::System::VirtualKey;
          if (e.Key() == Key::Escape) {
            e.Handled(true);
            Cancel();
            return;
          }
          const bool decrease =
              e.Key() == (h->display.horizontal ? Key::Left : Key::Up);
          const bool increase =
              e.Key() == (h->display.horizontal ? Key::Right : Key::Down);
          if (decrease || increase) {
            e.Handled(true);
            Adjust(h,
                   decrease ? SplitResizeAdjustment::kDecrement
                            : SplitResizeAdjustment::kIncrement,
                   0);
          }
        });
    h->input.ValueChanged([this, life, weak](auto&&, const auto& e) {
      const auto h = weak.lock();
      if (h && !life.expired() && !h->setting)
        Adjust(h, SplitResizeAdjustment::kSetValue, e.NewValue() / 100);
    });
    return h;
  }

  void Paint(const std::shared_ptr<Handle>& h) {
    h->input.Foreground(style_.primary());
    const bool highlighted = h->hovered ||
                             h->input.FocusState() != FocusState::Unfocused ||
                             (gesture_ && gesture_->handle == h);
    const double opacity = highlighted ? .8 : .5;
    if (!h->input.IsLoaded()) {
      h->input.Opacity(opacity);
    } else if (h->input.Opacity() != opacity || !SidebarAnimationsEnabled()) {
      SidebarOpacity(h->input, opacity, 120);
    }
  }

  void Sync(const std::shared_ptr<Handle>& h) {
    h->setting = true;
    const double minimum = std::min(h->display.minimum, h->display.value) * 100;
    const double maximum = std::max(h->display.maximum, h->display.value) * 100;
    // Expand first so moving the whole range never coerces its other endpoint.
    if (minimum < h->input.Minimum())
      h->input.Minimum(minimum);
    if (maximum != h->input.Maximum())
      h->input.Maximum(maximum);
    if (minimum != h->input.Minimum())
      h->input.Minimum(minimum);
    if (h->input.Value() != h->display.value * 100)
      h->input.Value(h->display.value * 100);
    h->setting = false;
    const double scale = 96.0 / dpi_;
    h->input.Width((h->display.frame.right - h->display.frame.left) * scale);
    h->input.Height((h->display.frame.bottom - h->display.frame.top) * scale);
    h->popup.HorizontalOffset(h->display.frame.left * scale);
    h->popup.VerticalOffset(h->display.frame.top * scale);
    Paint(h);
  }

  std::optional<PointerSample> Point(
      const Input::PointerRoutedEventArgs& e) const {
    if (!owner_ || !dpi_ || GetDpiForWindow(owner_) != dpi_ || !root_)
      return std::nullopt;
    try {
      const auto content = root_.Content();
      if (!content || content.XamlRoot() != root_)
        return std::nullopt;
      const auto sample = e.GetCurrentPoint(content);
      if (e.Pointer().PointerDeviceType() ==
          Microsoft::UI::Input::PointerDeviceType::Mouse) {
        // The resize popup moves under capture, so its routed point can lag.
        POINT screen{};
        if (!GetCursorPos(&screen))
          return std::nullopt;
        return PointerSample{screen, sample.FrameId(), sample.Timestamp()};
      }
      const auto p = sample.Position();
      const double x = p.X * dpi_ / 96.0;
      const double y = p.Y * dpi_ / 96.0;
      if (!std::isfinite(x) || !std::isfinite(y) ||
          x < std::numeric_limits<LONG>::min() ||
          x > std::numeric_limits<LONG>::max() ||
          y < std::numeric_limits<LONG>::min() ||
          y > std::numeric_limits<LONG>::max())
        return std::nullopt;
      POINT result{static_cast<LONG>(std::lround(x)),
                   static_cast<LONG>(std::lround(y))};
      if (!ClientToScreen(owner_, &result))
        return std::nullopt;
      return PointerSample{result, sample.FrameId(), sample.Timestamp()};
    } catch (const winrt::hresult_error&) {
      return std::nullopt;
    }
  }

  void Begin(const std::shared_ptr<Handle>& h,
             const Input::PointerRoutedEventArgs& e) {
    if (gesture_ || capture_cleanup_ || !available_ || !available_() ||
        !callbacks_.begin || !e.Pointer().IsInContact() ||
        e.GetCurrentPoint(h->input).Properties().IsRightButtonPressed() ||
        serial_ == std::numeric_limits<uint64_t>::max())
      return;
    const auto point = Point(e);
    const auto capture = CaptureTarget();
    if (!point || !capture)
      return;
    const auto serial = ++serial_;
    const auto life = std::weak_ptr<int>(lifetime_);
    const auto callbacks = callbacks_;
    const HWND owner = owner_;
    const auto contact = e.Pointer();
    const Gesture armed{h, serial, 0, contact.PointerId(), capture, contact};
    gesture_ = armed;
    bool captured = false;
    try {
      captured = capture.CapturePointer(contact);
    } catch (const winrt::hresult_error&) {
    }
    if (life.expired()) {
      ReleaseCapture(armed);
      return;
    }
    if (!gesture_ || gesture_->serial != serial)
      return;
    if (!captured || !CaptureEvents(capture, serial)) {
      if (!life.expired() && gesture_ && gesture_->serial == serial)
        Cancel();
      return;
    }
    const auto ticket =
        callbacks.begin(callbacks.context, owner, h->generation,
                        h->display.kind, serial, point->screen, GetCapture());
    if (life.expired() || !gesture_ || gesture_->serial != serial) {
      if (ticket && callbacks.cancel)
        callbacks.cancel(callbacks.context, owner, ticket, serial);
      return;
    }
    if (!ticket) {
      Cancel();
      return;
    }
    gesture_->ticket = ticket;
    ArmFeedback(e);
    if (life.expired())
      return;
    Paint(h);
    e.Handled(true);
  }

  void Move(const std::shared_ptr<Handle>& h,
            const Input::PointerRoutedEventArgs& e) {
    if (!gesture_ || gesture_->handle != h || gesture_->released ||
        e.Pointer().PointerId() != gesture_->pointer)
      return;
    e.Handled(true);
    const auto serial = gesture_->serial;
    const auto life = std::weak_ptr<int>(lifetime_);
    const auto point = Point(e);
    const bool available = point && e.Pointer().IsInContact() && available_ &&
                           available_();
    if (life.expired() || !gesture_ || gesture_->serial != serial ||
        gesture_->released)
      return;
    if (!available || !gesture_->ticket || !callbacks_.move) {
      Cancel();
      return;
    }
    // Moving a popup can replay its last input frame with shifted coordinates.
    if (point->frame_id || point->timestamp) {
      const auto frame = std::pair{point->frame_id, point->timestamp};
      if (gesture_->last_move == frame) {
        SetCursor(LoadCursorW(nullptr,
                              h->display.horizontal ? IDC_SIZEWE : IDC_SIZENS));
        return;
      }
      gesture_->last_move = frame;
    } else {
      gesture_->last_move.reset();
    }
    const bool queued = gesture_->pending_move.has_value();
    gesture_->pending_move = point->screen;
    if (queued || move_rendering_)
      return;
    try {
      auto rendering = CompositionTarget::Rendering(
          auto_revoke, [this, life, serial](auto&&, auto&&) {
            if (!life.expired())
              RenderMove(serial);
          });
      if (!life.expired() && gesture_ && gesture_->serial == serial &&
          !gesture_->released && gesture_->pending_move)
        move_rendering_ = std::move(rendering);
    } catch (const winrt::hresult_error&) {
      if (!life.expired() && gesture_ && gesture_->serial == serial)
        Cancel();
    }
  }

  void RenderMove(uint64_t serial) {
    if (!gesture_ || gesture_->serial != serial || gesture_->released ||
        gesture_->dispatching_move || !gesture_->pending_move)
      return;
    const auto life = std::weak_ptr<int>(lifetime_);
    gesture_->dispatching_move = true;
    try {
      const bool available = available_ && available_();
      if (life.expired() || !gesture_ || gesture_->serial != serial ||
          gesture_->released)
        return;
      if (!available) {
        Cancel();
        return;
      }
      const auto h = gesture_->handle;
      const auto point = std::exchange(gesture_->pending_move, std::nullopt);
      const auto& last = gesture_->last_dispatched_move;
      if (last && last->x == point->x && last->y == point->y) {
        SetCursor(LoadCursorW(
            nullptr, h->display.horizontal ? IDC_SIZEWE : IDC_SIZENS));
        gesture_->dispatching_move = false;
        RevokeMoveFrame();
        return;
      }
      gesture_->last_dispatched_move = point;
      const auto callbacks = callbacks_;
      const auto result =
          callbacks.move(callbacks.context, owner_, gesture_->ticket, serial,
                         *point, GetCapture());
      if (life.expired() || !gesture_ || gesture_->serial != serial ||
          gesture_->released)
        return;
      if (!result.accepted) {
        Cancel();
        return;
      }
      SetCursor(
          LoadCursorW(nullptr, h->display.horizontal ? IDC_SIZEWE : IDC_SIZENS));
      if (result.snapped)
        Pulse();
      if (life.expired() || !gesture_ || gesture_->serial != serial ||
          gesture_->released)
        return;
    } catch (...) {
      if (!life.expired() && gesture_ && gesture_->serial == serial) {
        try {
          Cancel();
        } catch (...) {
          // Preserve the original frame dispatch failure.
        }
      }
      throw;
    }
    gesture_->dispatching_move = false;
    if (!gesture_->pending_move)
      RevokeMoveFrame();
  }

  void RevokeMoveFrame() noexcept {
    if (gesture_)
      gesture_->pending_move.reset();
    auto rendering = std::move(move_rendering_);
    rendering.revoke();
  }

  void End(const std::shared_ptr<Handle>& h,
           const Input::PointerRoutedEventArgs& e) {
    if (!gesture_ || gesture_->handle != h || gesture_->released ||
        e.Pointer().PointerId() != gesture_->pointer)
      return;
    e.Handled(true);
    const auto point = Point(e);
    if (!point) {
      Cancel();
      return;
    }
    const auto current = *gesture_;
    gesture_->released = true;
    gesture_->committing = true;
    const auto life = std::weak_ptr<int>(lifetime_);
    RevokeMoveFrame();
    if (life.expired() || !gesture_ || gesture_->serial != current.serial)
      return;
    RevokeCaptureHandlers();
    if (life.expired() || !gesture_ || gesture_->serial != current.serial)
      return;
    // Mark before dispatch. A reentrant cancel must not release the same
    // pointer again after another control has acquired it.
    gesture_->capture_dropped = true;
    const bool dropped = ReleaseCapture(current);
    if (life.expired() || !gesture_ || gesture_->serial != current.serial)
      return;
    if (!dropped) {
      gesture_->capture_dropped = false;
      Cancel();
      return;
    }
    // ReleasePointerCapture can synchronously activate another owned popup.
    const bool available = available_ && available_();
    if (life.expired() || !gesture_ || gesture_->serial != current.serial)
      return;
    if (!available || GetCapture() || h->generation != generation_) {
      Cancel();
      return;
    }
    const auto callbacks = callbacks_;
    const bool accepted =
        callbacks.end(callbacks.context, owner_, current.ticket, current.serial,
                      point->screen, GetCapture());
    if (life.expired() || !gesture_ || gesture_->serial != current.serial)
      return;
    if (!accepted) {
      Cancel();
      return;
    }
    gesture_.reset();
    ClearFeedback();
    if (!life.expired())
      Paint(h);
  }

  void Adjust(const std::shared_ptr<Handle>& h,
              SplitResizeAdjustment action,
              double value) {
    const auto life = std::weak_ptr<int>(lifetime_);
    if (gesture_ || !available_ || !available_() || life.expired() ||
        !callbacks_.adjust || h->generation != generation_ ||
        std::ranges::find(handles_, h) == handles_.end() ||
        !h->popup.IsOpen() || !h->input.IsEnabled() ||
        GetDpiForWindow(owner_) != dpi_)
      return;
    callbacks_.adjust(callbacks_.context, owner_, h->generation,
                      h->display.kind, action, value);
    if (!life.expired() && std::ranges::find(handles_, h) != handles_.end())
      Sync(h);
  }

  void Cancel() {
    const auto life = std::weak_ptr<int>(lifetime_);
    const auto callbacks = callbacks_;
    const HWND owner = owner_;
    const auto current = std::exchange(gesture_, std::nullopt);
    if (!current) {
      ClearFeedback();
      return;
    }
    capture_cleanup_ = true;
    RevokeMoveFrame();
    if (!life.expired())
      RevokeCaptureHandlers();
    if (!life.expired())
      ClearFeedback();
    ReleaseCapture(*current);
    if (!life.expired())
      Paint(current->handle);
    if (callbacks.cancel && current->ticket)
      callbacks.cancel(callbacks.context, owner, current->ticket,
                       current->serial);
    if (!life.expired())
      capture_cleanup_ = false;
  }

  void StopFeedback() noexcept {
    const auto controller = haptics_;
    try {
      if (controller)
        controller.StopFeedback();
    } catch (const hresult_error&) {
    }
  }
  void ClearFeedback() noexcept {
    const auto controller = std::exchange(haptics_, nullptr);
    feedback_ = nullptr;
    try {
      if (controller)
        controller.StopFeedback();
    } catch (const hresult_error&) {
    }
  }
  void ArmFeedback(const Input::PointerRoutedEventArgs& e) noexcept {
    const auto life = std::weak_ptr<int>(lifetime_);
    try {
      if (e.Pointer().PointerDeviceType() !=
              Microsoft::UI::Input::PointerDeviceType::Pen ||
          !Windows::Foundation::Metadata::ApiInformation::IsPropertyPresent(
              L"Windows.Devices.Input.PenDevice", L"SimpleHapticsController"))
        return;
      const auto pen =
          Microsoft::UI::Input::Interop::PenDeviceInterop::FromPointerPoint(
              e.GetCurrentPoint(nullptr));
      if (life.expired() || !pen)
        return;
      const auto controller = pen.SimpleHapticsController();
      if (life.expired() || !controller)
        return;
      for (const auto& feedback : controller.SupportedFeedback()) {
        if (life.expired())
          return;
        if (feedback.Waveform() ==
            Windows::Devices::Haptics::KnownSimpleHapticsControllerWaveforms::
                Click()) {
          if (life.expired())
            return;
          haptics_ = controller;
          feedback_ = feedback;
          break;
        }
      }
    } catch (const hresult_error&) {
      if (!life.expired())
        ClearFeedback();
    }
  }
  void Pulse() {
    const auto controller = haptics_;
    const auto feedback = feedback_;
    try {
      if (controller && feedback)
        controller.SendHapticFeedback(feedback);
    } catch (const hresult_error&) {
    }
  }

  void Close() {
    ++publication_;
    const auto retired = std::exchange(handles_, {});
    for (const auto& h : retired)
      h->popup.IsOpen(false);
  }

  const SidebarStyle& style_;
  HWND owner_ = nullptr;
  UINT dpi_ = 0;
  XamlRoot root_{nullptr};
  uint64_t generation_ = 0, serial_ = 0, publication_ = 0;
  SplitResizeCallbacks callbacks_{};
  std::function<bool()> available_;
  std::vector<std::shared_ptr<Handle>> handles_;
  std::optional<Gesture> gesture_;
  bool capture_cleanup_ = false;
  CompositionTarget::Rendering_revoker move_rendering_;
  UIElement::PointerMoved_revoker capture_moved_;
  UIElement::PointerReleased_revoker capture_released_;
  UIElement::PointerCanceled_revoker capture_canceled_;
  UIElement::PointerCaptureLost_revoker capture_lost_;
  Windows::Devices::Haptics::SimpleHapticsController haptics_{nullptr};
  Windows::Devices::Haptics::SimpleHapticsControllerFeedback feedback_{nullptr};
  std::shared_ptr<int> lifetime_ = std::make_shared<int>(0);
};

}  // namespace aven::winui
#endif  // AVEN_WINDOWS_WINUI_SPLIT_RESIZE_CONTROLS_H_

#ifndef AVEN_WINDOWS_WINUI_SPLIT_BOARD_H_
#define AVEN_WINDOWS_WINUI_SPLIT_BOARD_H_

#include <algorithm>
#include <array>
#include <cmath>
#include <chrono>
#include <functional>
#include <memory>
#include <optional>
#include <span>
#include <string>
#include <utility>
#include <vector>

#include <winrt/Microsoft.UI.Dispatching.h>
#include <winrt/Microsoft.UI.Xaml.Controls.Primitives.h>
#include <winrt/Microsoft.UI.Xaml.Input.h>
#include <winrt/Microsoft.UI.Xaml.Media.Animation.h>
#include <winrt/Windows.System.h>

#include "../chromium/ui_bridge.h"
#include "SidebarStyle.h"

namespace aven::winui {

struct SplitActions {
  std::function<
      bool(const std::string&, uint64_t, PinnedSplitAction, const std::string&)>
      query;
  std::function<uint64_t(const std::string&,
                         uint64_t,
                         PinnedSplitAction,
                         const std::string&)>
      prepare;
  std::function<bool(uint64_t)> commit;
  std::function<bool()> can_commit;
  std::function<void()> dismiss;
};

struct SplitDragSource {
  std::string key, profile;
  uint64_t ticket = 0;
};
struct SplitGripActions {
  std::function<bool(const std::string&,
                     const Button&,
                     const Input::PointerRoutedEventArgs&,
                     uint64_t)>
      begin;
  std::function<void(const Input::PointerRoutedEventArgs&)> move, release;
  std::function<void()> cancel;
};
struct SplitDropActions {
  std::function<uint64_t(const std::string&, uint64_t, uint64_t, POINT, bool)>
      preview;
  std::function<bool(uint64_t, uint64_t)> commit;
  std::function<void(uint64_t)> cancel;
  std::function<std::optional<POINT>(const UIElement&,
                                     Windows::Foundation::Point)>
      screen;
  std::function<std::optional<SplitDragSource>(const std::string&, uint64_t)>
      source;
  std::function<uint64_t(const std::string&,
                         uint64_t,
                         int32_t,
                         const std::string&,
                         uint64_t,
                         bool)>
      sidebar;
  std::function<void(uint64_t, bool)> finished;
};

class SplitBoard {
 public:
  explicit SplitBoard(const SidebarStyle& style) : style_(style) {
    layer_.IsHitTestVisible(false);
    ring_.BorderThickness({4, 4, 4, 4});
    ring_.BorderBrush(Brush({255, 0, 0, 0}, 0.7));
    ring_.CornerRadius(Radius(10));
    accent_.BorderThickness({2, 2, 2, 2});
    accent_.BorderBrush(style.accent());
    accent_.CornerRadius(Radius(9));
    accent_.Visibility(Visibility::Collapsed);
    ring_.Visibility(Visibility::Collapsed);
    layer_.Children().Append(ring_);
    layer_.Children().Append(accent_);

    strip_.CornerRadius(Radius(6));
    strip_.Width(73);
    strip_.Height(25);
    strip_.Padding({2, 2, 2, 2});
    Name(strip_, L"Split pane controls");
    controls_.Orientation(Orientation::Horizontal);
    controls_.Spacing(2);
    const auto button = [&](const wchar_t* label, const wchar_t* icon,
                            double width) {
      auto result = style.MakeButton(label, true);
      result.AllowFocusOnInteraction(false);
      result.MinWidth(0);
      result.MinHeight(0);
      result.Width(width);
      result.Height(21);
      result.Padding({0, 0, 0, 0});
      result.CornerRadius(Radius(4));
      result.Content(NamedGlyph(icon, 10, true));
      controls_.Children().Append(result);
      return result;
    };
    grip_ = button(L"Split layout and pane actions", L"line.3.horizontal", 23);
    detach_ = button(L"Unsplit Tile", L"rectangle.on.rectangle", 21);
    close_ = button(L"Close Tile", L"xmark", 21);
    strip_.Child(controls_);
    using namespace Input;
    grip_.AddHandler(
        UIElement::PointerPressedEvent(),
        box_value(PointerEventHandler([this](auto&&, const auto& args) {
          if (grip_drag_ || !drop_.preview || pane_.empty() ||
              !args.GetCurrentPoint(grip_).Properties().IsLeftButtonPressed() ||
              grip_serial_ == (uint64_t{1} << 63) - 1)
            return;
          const auto point = GripPoint(args);
          if (point && grip_.CapturePointer(args.Pointer()))
            grip_drag_ = GripDrag{++grip_serial_ | (uint64_t{1} << 63),
                                  args.Pointer().PointerId(), *point, pane_};
        })),
        true);
    grip_.AddHandler(
        UIElement::PointerMovedEvent(),
        box_value(PointerEventHandler([this](auto&&, const auto& args) {
          if (!grip_drag_ || grip_drag_->released ||
              args.Pointer().PointerId() != grip_drag_->pointer)
            return;
          if (!args.GetCurrentPoint(grip_).Properties().IsLeftButtonPressed()) {
            Hide();
            return;
          }
          const auto point = GripPoint(args);
          if (!point)
            return;
          const double scale = dpi_ / 96.0;
          const double dx = (point->x - grip_drag_->origin.x) / scale;
          const double dy = (point->y - grip_drag_->origin.y) / scale;
          if (!grip_drag_->started && dx * dx + dy * dy < 25)
            return;
          const bool starting = !grip_drag_->started;
          grip_drag_->started = true;
          if (const auto menu = grip_.Flyout())
            menu.Hide();
          grip_.Flyout(nullptr);
          menu_open_ = false;
          const auto serial = grip_drag_->serial;
          if (starting && grip_actions_.begin) {
            grip_drag_->handoff = true;
            const bool delegated =
                grip_actions_.begin(grip_drag_->id, grip_, args, serial);
            if (!grip_drag_ || grip_drag_->serial != serial)
              return;
            grip_drag_->handoff = false;
            grip_drag_->delegated = delegated;
            if (delegated && popup_ && popup_.IsOpen())
              popup_.IsOpen(false);
          }
          if (grip_drag_ && grip_drag_->serial == serial &&
              grip_drag_->delegated) {
            if (grip_actions_.move)
              grip_actions_.move(args);
            args.Handled(true);
            return;
          }
          const auto ticket =
              drop_.preview(grip_drag_->id, 0, serial, *point, false);
          if (grip_drag_ && grip_drag_->serial == serial)
            grip_drag_->ticket = ticket;
          args.Handled(true);
        })),
        true);
    grip_.AddHandler(
        UIElement::PointerReleasedEvent(),
        box_value(PointerEventHandler([this](auto&&, const auto& args) {
          if (!grip_drag_ || args.Pointer().PointerId() != grip_drag_->pointer)
            return;
          if (!grip_drag_->started) {
            grip_drag_.reset();
            return;  // An ordinary click retains the existing menu action.
          }
          args.Handled(true);
          grip_drag_->released = true;
          if (grip_drag_->delegated) {
            if (grip_actions_.release)
              grip_actions_.release(args);
            return;
          }
          const auto serial = grip_drag_->serial;
          const auto point = GripPoint(args);
          const auto ticket =
              point && drop_.preview
                  ? drop_.preview(grip_drag_->id, 0, serial, *point, true)
                  : 0;
          grip_.ReleasePointerCaptures();
          const auto lifetime = std::weak_ptr<int>(lifetime_);
          const auto queue = strip_.DispatcherQueue();
          if (!queue || !queue.TryEnqueue([this, lifetime, serial, ticket] {
                if (lifetime.expired() || !grip_drag_ ||
                    grip_drag_->serial != serial)
                  return;
                const bool saved = ticket && !GetCapture() && drop_.commit &&
                                   drop_.commit(serial, ticket);
                if (!lifetime.expired() && grip_drag_ &&
                    grip_drag_->serial == serial) {
                  Hide();
                  if (!saved && actions_.can_commit && actions_.can_commit() &&
                      actions_.dismiss)
                    actions_.dismiss();
                }
              }))
            Hide();
        })),
        true);
    grip_.AddHandler(
        UIElement::PointerCanceledEvent(),
        box_value(PointerEventHandler([this](auto&&, auto&&) {
          if (grip_drag_ && (grip_drag_->released || grip_drag_->handoff ||
                             grip_drag_->delegated))
            return;  // The release or new capture owner now finishes the drag.
          Hide();
        })),
        true);
    grip_.AddHandler(UIElement::PointerCaptureLostEvent(),
                     box_value(PointerEventHandler([this](auto&&, auto&&) {
                       if (grip_drag_ && !grip_drag_->released &&
                           !grip_drag_->handoff && !grip_drag_->delegated) {
                         if (grip_drag_->started)
                           QueueUnreleasedGripCancellation();
                         else
                           CancelGrip();
                       }
                     })),
                     true);
    grip_.Click(
        [this, lifetime = std::weak_ptr<int>(lifetime_)](auto&&, auto&&) {
          if (!lifetime.expired())
            DeferCapturedGripMenu();
        });
    strip_.KeyDown([this, lifetime = std::weak_ptr<int>(lifetime_)](
                       auto&&, const Input::KeyRoutedEventArgs& args) {
      if (!lifetime.expired() && !menu_open_ &&
          args.Key() == Windows::System::VirtualKey::Escape) {
        args.Handled(true);
        Hide();
        if (actions_.dismiss)
          actions_.dismiss();
      }
    });
    strip_.LostFocus(
        [this, lifetime = std::weak_ptr<int>(lifetime_)](auto&&, auto&&) {
          if (lifetime.expired())
            return;
          if (const auto queue = strip_.DispatcherQueue()) {
            queue.TryEnqueue([this, lifetime] {
              if (!lifetime.expired() && !GestureActive() && !menu_open_ &&
                  !HasFocus() && !PointerInPane())
                Hide(true);
            });
          }
        });
    detach_.Click(
        [this, lifetime = std::weak_ptr<int>(lifetime_)](auto&&, auto&&) {
          if (!lifetime.expired())
            Invoke(PinnedSplitAction::kDetach);
        });
    close_.Click(
        [this, lifetime = std::weak_ptr<int>(lifetime_)](auto&&, auto&&) {
          if (!lifetime.expired())
            Invoke(PinnedSplitAction::kClosePane);
        });
    strip_.PointerExited([this, lifetime = std::weak_ptr<int>(lifetime_)](
                             auto&&, const Input::PointerRoutedEventArgs&) {
      if (lifetime.expired())
        return;
      if (!GestureActive() && !menu_open_ && !HasFocus() && !PointerInPane())
        Hide(true);
    });
  }

  ~SplitBoard() {
    lifetime_.reset();
    Hide();
  }

  Canvas Root() const { return layer_; }

  void Bind(SplitActions actions) {
    Hide();
    actions_ = std::move(actions);
    panes_.clear();
  }

  void ApplyTheme(Windows::UI::Color surface,
                  ElementTheme theme,
                  bool high_contrast) {
    EnsurePopup();
    strip_.RequestedTheme(high_contrast ? ElementTheme::Default : theme);
    popup_.RequestedTheme(strip_.RequestedTheme());
    strip_.Background(high_contrast ? Brush(surface)
                                    : Brush({255, 0, 0, 0}, 0.83));
    for (const auto& button : {grip_, detach_, close_}) {
      button.Foreground(high_contrast ? style_.primary()
                                      : Brush({255, 255, 255, 255}, 0.85));
      button.Resources().Insert(box_value(L"ButtonBackgroundPointerOver"),
                                high_contrast
                                    ? style_.selected()
                                    : Brush({255, 255, 255, 255}, 0.12));
    }
  }

  void Update(double x, double y, double width, double height, bool visible) {
    ring_.Visibility(visible ? Visibility::Visible : Visibility::Collapsed);
    accent_.Visibility(ring_.Visibility());
    if (!visible)
      return;
    Canvas::SetLeft(ring_, x);
    Canvas::SetTop(ring_, y);
    ring_.Width(width);
    ring_.Height(height);
    Canvas::SetLeft(accent_, x + 1);
    Canvas::SetTop(accent_, y + 1);
    accent_.Width(std::max(0.0, width - 2));
    accent_.Height(std::max(0.0, height - 2));
  }

  bool UpdateControls(const XamlRoot& root,
                      HWND owner,
                      std::span<const PinnedSplitPaneDisplay> panes) {
    if (!root || !owner || panes.size() > 4 ||
        (!panes.empty() && panes.size() < 2)) {
      ClearControls();
      return false;
    }
    const UINT dpi = GetDpiForWindow(owner);
    RECT client{};
    if (!dpi || !GetClientRect(owner, &client)) {
      ClearControls();
      return false;
    }
    std::vector<Pane> next;
    size_t selected = 0;
    for (const auto& pane : panes) {
      if (!pane.id || !*pane.id || pane.frame.left < 0 || pane.frame.top < 0 ||
          pane.frame.right > client.right ||
          pane.frame.bottom > client.bottom ||
          pane.frame.right <= pane.frame.left ||
          pane.frame.bottom <= pane.frame.top ||
          std::ranges::any_of(
              next, [&](const auto& row) { return row.id == pane.id; })) {
        ClearControls();
        return false;
      }
      selected += pane.selected;
      const double scale = 96.0 / dpi;
      next.push_back({pane.id, pane.frame.left * scale, pane.frame.top * scale,
                      (pane.frame.right - pane.frame.left) * scale,
                      (pane.frame.bottom - pane.frame.top) * scale});
    }
    if (!next.empty() && selected != 1) {
      ClearControls();
      return false;
    }
    if (owner_ != owner || dpi_ != dpi || root_ != root)
      Hide();
    owner_ = owner;
    dpi_ = dpi;
    root_ = root;
    panes_ = std::move(next);
    if (!pane_.empty() && !Place())
      Hide();
    return true;
  }

  void BindDrop(SplitDropActions actions) {
    CancelGrip();
    drop_ = std::move(actions);
  }

  void BindGrip(SplitGripActions actions) {
    CancelGrip();
    grip_actions_ = std::move(actions);
  }

  void FinishGrip(uint64_t serial) {
    if (!grip_drag_ || grip_drag_->serial != serial || !grip_drag_->delegated)
      return;
    grip_drag_.reset();
    Hide();
  }

  bool Dragging() const { return grip_drag_ && grip_drag_->started; }
  bool GestureActive() const { return grip_drag_.has_value(); }
  uint64_t GestureSerial() const { return grip_drag_ ? grip_drag_->serial : 0; }
  bool DelegatedGesture(uint64_t serial) const {
    return grip_drag_ && grip_drag_->serial == serial && grip_drag_->delegated;
  }

  bool OwnsDropCapture(uint64_t serial, HWND capture, bool released) const {
    if (!grip_drag_ || (serial && grip_drag_->serial != serial) ||
        (serial && !grip_drag_->started) || grip_drag_->released != released ||
        GetCapture() != capture)
      return false;
    if (released)
      return !capture || HasGripCapture();
    return HasGripCapture();
  }

  void ClearControls() {
    Hide();
    panes_.clear();
    root_ = nullptr;
    owner_ = nullptr;
    dpi_ = 0;
  }

  bool Hover(const std::string& id) {
    if (GestureActive())
      return true;
    if (id.empty()) {
      if (!menu_open_ && !HasFocus() && !PointerInPane())
        Hide(true);
      return true;
    }
    if (!actions_.query || !actions_.prepare || !actions_.commit ||
        !actions_.can_commit || !actions_.can_commit() ||
        std::ranges::find(panes_, id, &Pane::id) == panes_.end()) {
      Hide();
      return false;
    }
    if (pane_ != id) {
      Hide();
      pane_ = id;
      const auto valid = [this, id, lifetime = std::weak_ptr<int>(lifetime_)] {
        return !lifetime.expired() && pane_ == id &&
               std::ranges::find(panes_, id, &Pane::id) != panes_.end();
      };
      MenuFlyout menu;
      AppendActions(
          menu, id, [] { return uint64_t{0}; }, true, actions_, valid,
          strip_.DispatcherQueue(), std::weak_ptr<int>(lifetime_),
          [this] { return panes_.size(); });
      menu.Opening(
          [this, lifetime = std::weak_ptr<int>(lifetime_)](auto&&, auto&&) {
            if (!lifetime.expired())
              menu_open_ = true;
          });
      menu.Closed(
          [this, lifetime = std::weak_ptr<int>(lifetime_)](auto&&, auto&&) {
            if (!lifetime.expired())
              menu_open_ = false;
          });
      grip_.Flyout(menu);
    }
    EnsurePopup();
    if (!Place()) {
      Hide();
      return false;
    }
    detach_.IsEnabled(actions_.query(id, 0, PinnedSplitAction::kDetach, ""));
    close_.IsEnabled(actions_.query(id, 0, PinnedSplitAction::kClosePane, ""));
    strip_.IsHitTestVisible(true);
    Automation::AutomationProperties::SetAccessibilityView(
        strip_, Automation::Peers::AccessibilityView::Content);
    if (!popup_.IsOpen()) {
      popup_.XamlRoot(root_);
      popup_.IsOpen(true);  // Popup presentation never requests keyboard focus.
      Fade(true);
    }
    if (popup_.IsConstrainedToRootBounds()) {
      Hide();
      return false;
    }
    return true;
  }

  void Hide(bool animate = false) {
    CancelGrip();
    pane_.clear();
    menu_open_ = false;
    if (const auto flyout = grip_.Flyout())
      flyout.Hide();
    grip_.Flyout(nullptr);
    strip_.IsHitTestVisible(false);
    Automation::AutomationProperties::SetAccessibilityView(
        strip_, Automation::Peers::AccessibilityView::Raw);
    if (animate && popup_ && popup_.IsOpen()) {
      Fade(false);
    } else {
      StopFade();
      if (popup_ && popup_.IsOpen())
        popup_.IsOpen(false);
    }
  }

  bool MenuOpen() const { return menu_open_; }

  bool OwnsPopup(const UIElement& child) const {
    return popup_ && popup_.IsOpen() && child == strip_;
  }
  bool OwnsIdlePopup(HWND owner,
                     const Controls::Primitives::Popup& popup) const {
    return owner && owner == owner_ && root_ && popup && popup == popup_ &&
           popup.XamlRoot() == root_ && OwnsPopup(popup.Child()) &&
           !GestureActive() && !MenuOpen() && !HasFocus() && !GetCapture();
  }

  static void AppendActions(const MenuFlyout& menu,
                            const std::string& id,
                            std::function<uint64_t()> row_ticket,
                            bool in_split,
                            SplitActions actions,
                            std::function<bool()> valid,
                            Microsoft::UI::Dispatching::DispatcherQueue queue,
                            std::weak_ptr<int> lifetime,
                            std::function<size_t()> pane_count) {
    const auto chosen = std::make_shared<uint64_t>(0);
    const auto append = [&](const wchar_t* title, PinnedSplitAction action,
                            const char* layout = "") {
      MenuFlyoutItem item;
      item.Text(title);
      const std::string choice(layout);
      item.Click([id, row_ticket, actions, valid, action, choice, chosen,
                  lifetime](auto&&, auto&&) {
        if (!lifetime.expired() && valid() && actions.prepare)
          *chosen = actions.prepare(id, row_ticket(), action, choice);
      });
      menu.Opening([id, row_ticket, actions, valid, action, choice, pane_count,
                    item = make_weak(item), chosen, lifetime](auto&&, auto&&) {
        if (lifetime.expired())
          return;
        *chosen = 0;
        if (const auto target = item.get()) {
          const bool available =
              valid() && actions.query &&
              actions.query(id, row_ticket(), action, choice);
          if (lifetime.expired())
            return;
          if (available && (action == PinnedSplitAction::kCloseGroup ||
                            action == PinnedSplitAction::kDissolve)) {
            const auto count = std::to_wstring(pane_count());
            const hstring help(
                action == PinnedSplitAction::kCloseGroup
                    ? L"Close all " + count + L" tabs in this Split View"
                    : L"Keep all " + count + L" tabs open separately");
            Automation::AutomationProperties::SetHelpText(target, help);
            ToolTipService::SetToolTip(target, box_value(help));
          }
          target.IsEnabled(available);
          target.Visibility(available ? Visibility::Visible
                                      : Visibility::Collapsed);
        }
      });
      menu.Items().Append(item);
    };
    if (!in_split)
      append(L"Open in Split View", PinnedSplitAction::kOpen);
    else {
      append(L"Add a Tab to Split View…", PinnedSplitAction::kAddPane);
      for (const auto& layout :
           std::to_array<std::pair<const wchar_t*, const char*>>(
               {{L"Side by Side", "sideBySide"},
                {L"Stacked", "stacked"},
                {L"Three Columns", "columns"},
                {L"Tall Tile on Left", "leadingColumn"},
                {L"Tall Tile on Right", "trailingColumn"},
                {L"Wide Tile on Top", "topRow"},
                {L"Wide Tile on Bottom", "bottomRow"},
                {L"Four Tiles", "grid"}}))
        append(layout.first, PinnedSplitAction::kSetLayout, layout.second);
      append(L"Move Selected Pane Left", PinnedSplitAction::kMoveLeft);
      append(L"Move Selected Pane Right", PinnedSplitAction::kMoveRight);
      append(L"Move Selected Pane Up", PinnedSplitAction::kMoveUp);
      append(L"Move Selected Pane Down", PinnedSplitAction::kMoveDown);
      append(L"Rotate Splits Clockwise", PinnedSplitAction::kRotate);
      append(L"Duplicate", PinnedSplitAction::kDuplicatePane);
      append(L"Unsplit Tile", PinnedSplitAction::kDetach);
      append(L"Unsplit All", PinnedSplitAction::kDissolve);
      append(L"Close Tile", PinnedSplitAction::kClosePane);
      append(L"Close Split View", PinnedSplitAction::kCloseGroup);
    }
    menu.Closed([actions, valid, chosen, queue, lifetime](auto&&, auto&&) {
      const auto ticket = std::exchange(*chosen, uint64_t{0});
      if (!ticket || lifetime.expired() || !queue)
        return;
      queue.TryEnqueue([actions, ticket, lifetime] {
        if (!lifetime.expired() && actions.can_commit && actions.can_commit() &&
            actions.commit)
          actions.commit(ticket);
      });
    });
  }

 private:
  friend struct SidebarSpacesTest;
  struct GripDrag {
    uint64_t serial;
    uint32_t pointer;
    POINT origin;
    std::string id;
    uint64_t ticket = 0;
    bool started = false, released = false, delegated = false, handoff = false;
  };

  std::optional<POINT> GripPoint(
      const Input::PointerRoutedEventArgs& args) const {
    if (!owner_ || !dpi_ || dpi_ != GetDpiForWindow(owner_) || !popup_)
      return std::nullopt;
    const auto local = args.GetCurrentPoint(strip_).Position();
    const double x = popup_.HorizontalOffset() + local.X;
    const double y = popup_.VerticalOffset() + local.Y;
    if (!std::isfinite(x) || !std::isfinite(y))
      return std::nullopt;
    POINT point{static_cast<LONG>(std::lround(x * dpi_ / 96.0)),
                static_cast<LONG>(std::lround(y * dpi_ / 96.0))};
    return ClientToScreen(owner_, &point) ? std::optional(point) : std::nullopt;
  }

  bool HasGripCapture() const {
    if (!grip_drag_)
      return false;
    // WinUI can return a null list when no pointer is captured.
    const auto captures = grip_.PointerCaptures();
    if (!captures)
      return false;
    for (const auto& pointer : captures) {
      if (pointer.PointerId() == grip_drag_->pointer)
        return true;
    }
    return false;
  }

  void QueueUnreleasedGripCancellation() {
    const auto serial = grip_drag_->serial;
    const auto lifetime = std::weak_ptr<int>(lifetime_);
    const auto cancel = [this, serial, lifetime] {
      if (!lifetime.expired() && grip_drag_ && grip_drag_->serial == serial &&
          !grip_drag_->released && !grip_drag_->handoff &&
          !grip_drag_->delegated && !HasGripCapture())
        Hide();
    };
    // WinUI may drop capture before routing the matching pointer release.
    const auto queue = strip_.DispatcherQueue();
    if (!queue || !queue.TryEnqueue(cancel))
      cancel();
  }

  void CancelGrip() {
    if (!grip_drag_)
      return;
    const auto drag = std::exchange(grip_drag_, std::nullopt);
    grip_.ReleasePointerCaptures();
    if (drag->delegated && grip_actions_.cancel)
      grip_actions_.cancel();
    if (drag->started && drop_.cancel)
      drop_.cancel(drag->serial);
  }

  struct Pane {
    std::string id;
    double x, y, width, height;
  };
  using Popup = Microsoft::UI::Xaml::Controls::Primitives::Popup;

  void StopFade() {
    ++fade_generation_;
    if (fade_) {
      fade_.Completed(fade_completed_);
      fade_.Stop();
      fade_ = nullptr;
    }
    strip_.Opacity(1);
  }

  void Fade(bool showing) {
    using namespace Microsoft::UI::Xaml::Media::Animation;
    const double from = showing ? 0 : strip_.Opacity();
    StopFade();
    if (!Windows::UI::ViewManagement::UISettings().AnimationsEnabled()) {
      if (!showing && popup_ && popup_.IsOpen())
        popup_.IsOpen(false);
      return;
    }
    const auto generation = fade_generation_;
    fade_ = Storyboard();
    DoubleAnimation animation;
    animation.From(
        box_value(from).as<Windows::Foundation::IReference<double>>());
    animation.To(box_value(showing ? 1.0 : 0.0)
                     .as<Windows::Foundation::IReference<double>>());
    animation.Duration(
        {std::chrono::milliseconds(120), DurationType::TimeSpan});
    CubicEase ease;
    ease.EasingMode(EasingMode::EaseOut);
    animation.EasingFunction(ease);
    Storyboard::SetTarget(animation, strip_);
    Storyboard::SetTargetProperty(animation, L"Opacity");
    fade_.Children().Append(animation);
    fade_completed_ = fade_.Completed(
        [this, generation, showing, lifetime = std::weak_ptr<int>(lifetime_)](
            auto&&, auto&&) {
          if (!lifetime.expired() && generation == fade_generation_ &&
              !showing && popup_ && popup_.IsOpen())
            popup_.IsOpen(false);
        });
    fade_.Begin();
  }

  void EnsurePopup() {
    if (popup_)
      return;
    popup_ = Popup();
    popup_.ShouldConstrainToRootBounds(false);
    popup_.IsLightDismissEnabled(false);
    popup_.Child(strip_);
  }

  bool PointerInPane() const {
    const auto pane = std::ranges::find(panes_, pane_, &Pane::id);
    POINT point{};
    if (!owner_ || !dpi_ || pane == panes_.end() || !GetCursorPos(&point) ||
        !ScreenToClient(owner_, &point))
      return false;
    const double x = point.x * 96.0 / dpi_;
    const double y = point.y * 96.0 / dpi_;
    return x >= pane->x && x < pane->x + pane->width && y >= pane->y &&
           y < pane->y + pane->height;
  }

  bool ControlsContain(double x, double y) const {
    const auto pane = std::ranges::find(panes_, pane_, &Pane::id);
    if (pane == panes_.end())
      return false;
    const double left = pane->x + (pane->width - strip_.Width()) / 2;
    const double top = pane->y + 19 - strip_.Height() / 2;
    return x >= left && x < left + strip_.Width() && y >= top &&
           y < top + strip_.Height();
  }

  bool HasFocus() const {
    return grip_.FocusState() != FocusState::Unfocused ||
           detach_.FocusState() != FocusState::Unfocused ||
           close_.FocusState() != FocusState::Unfocused;
  }

  bool Place() {
    const auto pane = std::ranges::find(panes_, pane_, &Pane::id);
    if (!root_ || !owner_ || dpi_ != GetDpiForWindow(owner_) ||
        pane == panes_.end() || pane->width < 81 || pane->height < 52)
      return false;
    EnsurePopup();
    popup_.HorizontalOffset(pane->x + (pane->width - 73) / 2);
    popup_.VerticalOffset(pane->y + 19 - strip_.Height() / 2);
    return true;
  }

  void DeferCapturedGripMenu() {
    if (!GetCapture() || pane_.empty() || Dragging())
      return;
    const auto lifetime = std::weak_ptr<int>(lifetime_);
    const auto id = pane_;
    const auto owner = owner_;
    const auto root = root_;
    const auto grip = grip_;
    const auto flyout = grip.Flyout();
    const auto serial = grip_serial_;
    const auto current = [this, lifetime, id, owner, root, grip,
                          flyout](bool restored) {
      return !lifetime.expired() && pane_ == id && owner_ == owner &&
             root_ == root && grip_ == grip && !Dragging() && !menu_open_ &&
             popup_ && popup_.IsOpen() && strip_.IsHitTestVisible() &&
             grip.IsEnabled() && grip.Visibility() == Visibility::Visible &&
             grip.XamlRoot() == root &&
             std::ranges::find(panes_, id, &Pane::id) != panes_.end() &&
             (restored ? grip.Flyout() == flyout : !grip.Flyout());
    };
    if (!current(true))
      return;
    if (grip_drag_)
      grip_drag_->released = true;
    if (!flyout)
      return;
    grip.Flyout(nullptr);
    if (!current(false))
      return;
    const auto show = [this, grip, flyout, current, serial] {
      if (!current(false))
        return;
      grip.Flyout(flyout);
      if (!current(true) || grip_serial_ != serial || GestureActive() ||
          GetCapture())
        return;
      const auto available = actions_.can_commit;
      if (available && available() && current(true) && grip_serial_ == serial &&
          !GestureActive() && !GetCapture())
        flyout.ShowAt(grip);
    };
    const auto queue = strip_.DispatcherQueue();
    if ((!queue || !queue.TryEnqueue(show)) && current(false))
      grip.Flyout(flyout);
  }

  void Invoke(PinnedSplitAction action) {
    if (pane_.empty() || !actions_.prepare || !actions_.commit ||
        !actions_.can_commit || !actions_.can_commit())
      return;
    const auto ticket = actions_.prepare(pane_, 0, action, "");
    if (!ticket)
      return;
    const auto queue = strip_.DispatcherQueue();
    const auto actions = actions_;
    const auto lifetime = std::weak_ptr<int>(lifetime_);
    Hide();
    if (queue)
      queue.TryEnqueue([actions, ticket, lifetime] {
        if (!lifetime.expired() && actions.can_commit && actions.can_commit())
          actions.commit(ticket);
      });
  }

  const SidebarStyle& style_;
  Canvas layer_;
  Border ring_, accent_, strip_;
  StackPanel controls_;
  Button grip_{nullptr}, detach_{nullptr}, close_{nullptr};
  Popup popup_{nullptr};
  Microsoft::UI::Xaml::Media::Animation::Storyboard fade_{nullptr};
  event_token fade_completed_{};
  uint64_t fade_generation_ = 0;
  XamlRoot root_{nullptr};
  HWND owner_ = nullptr;
  UINT dpi_ = 0;
  std::vector<Pane> panes_;
  std::string pane_;
  bool menu_open_ = false;
  SplitActions actions_;
  SplitDropActions drop_;
  SplitGripActions grip_actions_;
  std::optional<GripDrag> grip_drag_;
  uint64_t grip_serial_ = 0;
  std::shared_ptr<int> lifetime_ = std::make_shared<int>(0);
};

}  // namespace aven::winui

#endif  // AVEN_WINDOWS_WINUI_SPLIT_BOARD_H_

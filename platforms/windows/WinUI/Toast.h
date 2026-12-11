#ifndef AVEN_WINDOWS_WINUI_TOAST_H_
#define AVEN_WINDOWS_WINUI_TOAST_H_

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <functional>
#include <limits>
#include <memory>
#include <string>

#include <winrt/Microsoft.UI.Composition.SystemBackdrops.h>
#include <winrt/Microsoft.UI.Dispatching.h>
#include <winrt/Microsoft.UI.Xaml.Automation.Peers.h>
#include <winrt/Microsoft.UI.Xaml.Controls.Primitives.h>
#include <winrt/Microsoft.UI.Xaml.Input.h>
#include <winrt/Microsoft.UI.Xaml.Media.Animation.h>
#include <winrt/Windows.UI.ViewManagement.h>

#include "../chromium/pinned_browser_bridge.h"
#include "SidebarStyle.h"

namespace aven::winui {

// One transient message owned by the regular view. The Popup escapes the
// Island's Chromium aperture without taking focus when shown.
class Toast {
 public:
  explicit Toast(const SidebarStyle& style) : style_(style) {
    panel_.CornerRadius(Radius(12));
    panel_.BorderThickness({0.5, 0.5, 0.5, 0.5});
    panel_.BorderBrush(style.divider());
    panel_.Shadow(ThemeShadow());
    panel_.Translation({0, 0, 16});
    panel_.RenderTransform(offset_);
    Name(panel_, L"Notification");
    row_.Padding({14, 7, 6, 7});
    row_.ColumnSpacing(10);
    ColumnDefinition body_column;
    row_.ColumnDefinitions().Append(body_column);
    ColumnDefinition close_column;
    close_column.Width({0, GridUnitType::Auto});
    row_.ColumnDefinitions().Append(close_column);
    ColumnDefinition icon_column;
    icon_column.Width({0, GridUnitType::Auto});
    body_.ColumnDefinitions().Append(icon_column);
    body_.ColumnDefinitions().Append(ColumnDefinition());
    body_.ColumnSpacing(10);
    action_ = style.MakeButton(L"Switch to new tab");
    action_.Padding({0, 0, 0, 0});
    action_.MinWidth(0);
    action_.MinHeight(24);
    action_.HorizontalAlignment(HorizontalAlignment::Stretch);
    action_.HorizontalContentAlignment(HorizontalAlignment::Stretch);
    action_.Content(body_);
    row_.Children().Append(action_);
    icon_.FontFamily(SharedIconFont());
    icon_.FontSize(16);
    icon_.Foreground(style.secondary());
    icon_.VerticalAlignment(VerticalAlignment::Center);
    Automation::AutomationProperties::SetAccessibilityView(
        icon_, Automation::Peers::AccessibilityView::Raw);
    body_.Children().Append(icon_);
    message_.FontSize(13);
    message_.FontWeight(Windows::UI::Text::FontWeight{500});
    message_.Foreground(style.primary());
    message_.TextWrapping(TextWrapping::Wrap);
    message_.TextTrimming(TextTrimming::CharacterEllipsis);
    message_.MaxLines(2);
    message_.VerticalAlignment(VerticalAlignment::Center);
    Automation::AutomationProperties::SetLiveSetting(
        message_, Automation::Peers::AutomationLiveSetting::Polite);
    Grid::SetColumn(message_, 1);
    body_.Children().Append(message_);
    dismiss_ = style.MakeButton(L"Dismiss notification", true);
    dismiss_.Width(24);
    dismiss_.Height(24);
    dismiss_.IsTabStop(true);
    dismiss_.Content(Glyph(L"\uE711", 10));
    dismiss_.VerticalAlignment(VerticalAlignment::Center);
    Grid::SetColumn(dismiss_, 1);
    row_.Children().Append(dismiss_);
    panel_.Child(row_);
    const auto focus_changed = [this, lifetime = std::weak_ptr<int>(lifetime_)](
                                   auto&&, auto&&) {
      if (lifetime.expired())
        return;
      StopExpiry();
      panel_.DispatcherQueue().TryEnqueue([this, lifetime] {
        if (!lifetime.expired() && identity_ && !hovered_ && !Focused() &&
            !StartExpiry(identity_))
          Close();
      });
    };
    panel_.GotFocus(focus_changed);
    panel_.LostFocus(focus_changed);
    panel_.PointerEntered(
        [this, lifetime = std::weak_ptr<int>(lifetime_)](auto&&, auto&&) {
          if (!lifetime.expired())
            Hover(true);
        });
    panel_.PointerExited([this, lifetime = std::weak_ptr<int>(lifetime_)](
                             auto&&,
                             const Input::PointerRoutedEventArgs& args) {
      if (lifetime.expired())
        return;
      const auto point = args.GetCurrentPoint(panel_).Position();
      Hover(point.X >= 0 && point.Y >= 0 && point.X < panel_.ActualWidth() &&
            point.Y < panel_.ActualHeight());
    });
    panel_.SizeChanged(
        [this, lifetime = std::weak_ptr<int>(lifetime_)](auto&&, auto&&) {
          if (!lifetime.expired() && identity_)
            Place();
        });
  }

  ~Toast() {
    lifetime_.reset();
    Close();
  }

  UIElement Root() {
    EnsurePopup();
    return popup_;
  }

  void ApplyTheme(Windows::UI::Color surface,
                  ElementTheme theme,
                  bool high_contrast) {
    using Microsoft::UI::Composition::SystemBackdrops::DesktopAcrylicController;
    EnsurePopup();
    panel_.RequestedTheme(high_contrast ? ElementTheme::Default : theme);
    popup_.RequestedTheme(panel_.RequestedTheme());
    bool acrylic = false;
    try {
      if (!high_contrast &&
          Windows::UI::ViewManagement::UISettings().AdvancedEffectsEnabled() &&
          DesktopAcrylicController::IsSupported()) {
        if (!popup_.SystemBackdrop())
          popup_.SystemBackdrop(DesktopAcrylicBackdrop());
        acrylic = true;
      } else if (popup_.SystemBackdrop()) {
        popup_.SystemBackdrop(nullptr);
      }
    } catch (const hresult_error&) {
      // Backdrop interfaces and composition are optional at runtime.
    }
    panel_.Background(Brush(surface, acrylic ? 0.0 : 1.0));
    panel_.BorderBrush(high_contrast ? style_.secondary() : style_.divider());
  }

  void Layout(double left, double right, double top, double height) {
    left_ = left;
    right_ = right;
    top_ = top;
    height_ = height;
    Reposition();
  }

  void Reposition() {
    if (identity_ && !Place())
      Close();
  }

  bool OwnsPopup(const UIElement& child) const {
    return popup_ && popup_.IsOpen() && child == panel_;
  }

  bool Show(const XamlRoot& root,
            const wchar_t* message,
            PinnedToastSymbol symbol,
            std::function<void()> activate = {}) {
    const auto glyph = Symbol(symbol);
    if (!root || !message || !*message || !glyph)
      return false;
    StopExpiry();
    StopTransition();
    const bool appearing = !identity_;
    if (appearing)
      hovered_ = false;
    identity_ = ++next_identity_;
    const auto identity = identity_;
    message_.Text(message);
    Name(message_, message);
    icon_.Glyph(glyph);
    action_click_.revoke();
    const bool actionable = static_cast<bool>(activate);
    action_.IsHitTestVisible(actionable);
    action_.IsTabStop(actionable);
    Automation::AutomationProperties::SetAccessibilityView(
        action_, actionable ? Automation::Peers::AccessibilityView::Content
                            : Automation::Peers::AccessibilityView::Raw);
    if (activate) {
      action_click_ = action_.Click(
          auto_revoke,
          [this, identity, activate = std::move(activate),
           lifetime = std::weak_ptr<int>(lifetime_)](auto&&, auto&&) {
            if (lifetime.expired() || identity != identity_)
              return;
            const auto invoke = activate;
            Close();
            invoke();
          });
    }
    dismiss_click_.revoke();
    dismiss_click_ = dismiss_.Click(
        auto_revoke, [this, identity, lifetime = std::weak_ptr<int>(lifetime_)](
                         auto&&, auto&&) {
          if (!lifetime.expired())
            Dismiss(identity);
        });
    EnsurePopup();
    if (!popup_.IsOpen()) {
      popup_.XamlRoot(root);
      popup_.IsOpen(true);
    }
    if (popup_.IsConstrainedToRootBounds() || !Place()) {
      Close();
      return false;
    }
    if (appearing)
      Animate(true, identity);
    if (!hovered_ && !Focused() && !StartExpiry(identity)) {
      Close();
      return false;
    }
    if (auto peer =
            Automation::Peers::FrameworkElementAutomationPeer::FromElement(
                message_))
      peer.RaiseAutomationEvent(
          Automation::Peers::AutomationEvents::LiveRegionChanged);
    return true;
  }

  void Close() {
    identity_ = 0;
    hovered_ = false;
    action_click_.revoke();
    StopExpiry();
    StopTransition();
    dismiss_click_.revoke();
    if (popup_ && popup_.IsOpen())
      popup_.IsOpen(false);
  }

 private:
  using Popup = Microsoft::UI::Xaml::Controls::Primitives::Popup;
  using Timer = Microsoft::UI::Dispatching::DispatcherQueueTimer;
  using Storyboard = Microsoft::UI::Xaml::Media::Animation::Storyboard;

  void EnsurePopup() {
    if (popup_)
      return;
    popup_ = Popup();
    popup_.ShouldConstrainToRootBounds(false);
    popup_.IsLightDismissEnabled(false);
    popup_.Child(panel_);
    popup_closed_ = popup_.Closed(
        auto_revoke,
        [this, lifetime = std::weak_ptr<int>(lifetime_)](auto&&, auto&&) {
          if (!lifetime.expired() && popup_ && !popup_.IsOpen())
            Close();
        });
  }

  static const wchar_t* Symbol(PinnedToastSymbol symbol) {
    switch (symbol) {
      case PinnedToastSymbol::kCheckmark:
        return L"\uE73E";
      case PinnedToastSymbol::kLink:
        return L"\uE71B";
      case PinnedToastSymbol::kDuplicate:
        return L"\uE8C8";
      case PinnedToastSymbol::kBackgroundTab:
        return L"\uE8F4";
      case PinnedToastSymbol::kPage:
        return L"\uE8A5";
      case PinnedToastSymbol::kGrid:
        return L"\uE80A";
      case PinnedToastSymbol::kProfileWarning:
        return L"\uE7BA";
    }
    return nullptr;
  }

  bool Place() {
    if (!std::isfinite(left_) || !std::isfinite(right_) ||
        !std::isfinite(top_) || !std::isfinite(height_) || left_ < 0 ||
        top_ < 0 || right_ - left_ < 140 || height_ - top_ < 60)
      return false;
    const double maximum_width = std::min(420.0, right_ - left_ - 40);
    panel_.MaxWidth(maximum_width);
    panel_.MaxHeight(std::max(0.0, height_ - top_ - 44));
    panel_.Measure({static_cast<float>(maximum_width),
                    std::numeric_limits<float>::infinity()});
    const double width = panel_.DesiredSize().Width;
    const double height = panel_.DesiredSize().Height;
    if (!std::isfinite(width) || width <= 0 || !std::isfinite(height) ||
        height <= 0)
      return false;
    if (popup_) {
      popup_.HorizontalOffset(left_ + (right_ - left_ - width) / 2);
      popup_.VerticalOffset(std::max(top_, height_ - height - 22));
    }
    return true;
  }

  bool Focused() const {
    return action_.FocusState() != FocusState::Unfocused ||
           dismiss_.FocusState() != FocusState::Unfocused;
  }

  void Hover(bool hovered) {
    if (!identity_ || hovered_ == hovered)
      return;
    hovered_ = hovered;
    StopExpiry();
    if (!hovered && !Focused() && !StartExpiry(identity_))
      Close();
  }

  void StopExpiry() {
    ++expiry_generation_;
    expiry_tick_.revoke();
    if (expiry_) {
      expiry_.Stop();
      expiry_ = nullptr;
    }
  }

  bool StartExpiry(uint64_t identity) {
    StopExpiry();
    if (!identity || identity != identity_ || hovered_ || Focused())
      return false;
    const auto queue = panel_.DispatcherQueue();
    if (!queue)
      return false;
    const auto generation = expiry_generation_;
    expiry_ = queue.CreateTimer();
    expiry_.IsRepeating(false);
    expiry_.Interval(std::chrono::seconds(3));
    expiry_tick_ = expiry_.Tick(
        auto_revoke,
        [this, identity, generation, lifetime = std::weak_ptr<int>(lifetime_)](
            auto&&, auto&&) {
          if (!lifetime.expired() && generation == expiry_generation_ &&
              !hovered_ && !Focused())
            Dismiss(identity);
        });
    expiry_.Start();
    return true;
  }

  void Dismiss(uint64_t identity) {
    if (!identity || identity != identity_)
      return;
    StopExpiry();
    Animate(false, identity);
  }

  void StopTransition() {
    ++transition_generation_;
    if (transition_) {
      transition_.Completed(transition_completed_);
      transition_.Stop();
      transition_ = nullptr;
    }
    panel_.Opacity(1);
    offset_.Y(0);
  }

  void Animate(bool showing, uint64_t identity) {
    using namespace Microsoft::UI::Xaml::Media::Animation;
    StopTransition();
    if (!Windows::UI::ViewManagement::UISettings().AnimationsEnabled()) {
      if (!showing)
        Close();
      return;
    }
    const auto generation = transition_generation_;
    transition_ = Storyboard();
    const auto append = [&](const DependencyObject& target,
                            const wchar_t* property, double from, double to) {
      DoubleAnimation animation;
      animation.From(
          box_value(from).as<Windows::Foundation::IReference<double>>());
      animation.To(box_value(to).as<Windows::Foundation::IReference<double>>());
      animation.Duration(
          {std::chrono::milliseconds(180), DurationType::TimeSpan});
      CubicEase ease;
      ease.EasingMode(EasingMode::EaseOut);
      animation.EasingFunction(ease);
      Storyboard::SetTarget(animation, target);
      Storyboard::SetTargetProperty(animation, property);
      transition_.Children().Append(animation);
    };
    append(panel_, L"Opacity", showing ? 0 : 1, showing ? 1 : 0);
    append(offset_, L"Y", showing ? 8 : 0, showing ? 0 : 8);
    transition_completed_ = transition_.Completed(
        [this, identity, generation, showing,
         lifetime = std::weak_ptr<int>(lifetime_)](auto&&, auto&&) {
          if (!lifetime.expired() && identity == identity_ &&
              generation == transition_generation_ && !showing) {
            Close();
          }
        });
    transition_.Begin();
  }

  const SidebarStyle& style_;
  Border panel_;
  Grid row_;
  Grid body_;
  Button action_{nullptr};
  Button::Click_revoker action_click_;
  FontIcon icon_;
  TextBlock message_;
  Button dismiss_{nullptr};
  TranslateTransform offset_;
  Popup popup_{nullptr};
  Popup::Closed_revoker popup_closed_;
  Button::Click_revoker dismiss_click_;
  Timer expiry_{nullptr};
  Timer::Tick_revoker expiry_tick_;
  Storyboard transition_{nullptr};
  event_token transition_completed_{};
  std::shared_ptr<int> lifetime_ = std::make_shared<int>(0);
  uint64_t identity_ = 0, next_identity_ = 0;
  uint64_t expiry_generation_ = 0, transition_generation_ = 0;
  bool hovered_ = false;
  double left_ = 0, right_ = 0, top_ = 0, height_ = 0;
};

}  // namespace aven::winui

#endif  // AVEN_WINDOWS_WINUI_TOAST_H_

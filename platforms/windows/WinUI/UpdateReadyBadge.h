#ifndef AVEN_WINDOWS_WINUI_UPDATE_READY_BADGE_H_
#define AVEN_WINDOWS_WINUI_UPDATE_READY_BADGE_H_

#include <functional>
#include <limits>
#include <memory>

#include <winrt/Microsoft.UI.Dispatching.h>
#include <winrt/Microsoft.UI.Xaml.Automation.Peers.h>

#include "../chromium/update_ready_bridge.h"
#include "SidebarStyle.h"

namespace aven::winui {

class UpdateReadyBadge {
  friend struct SidebarSpacesTest;
  using Timer = Microsoft::UI::Dispatching::DispatcherQueueTimer;

  // A detached control, timer or queued invocation cannot address a later
  // offer, even if the helper invalidates it inside the action callback.
  struct Offer : std::enable_shared_from_this<Offer> {
    UpdateReadyDisplay display;
    std::function<bool()> available;
    std::function<bool(UpdateReadyAction, bool)> send;
    StackPanel card, details;
    Border reveal;
    Button header{nullptr}, restart;
    CheckBox automatic;
    TextBlock message;
    Timer dwell{nullptr}, motion{nullptr};
    bool hovered = false, expanded = false, busy = false, retired = false;
    bool announced = false;

    static void Stop(Timer& timer) {
      if (timer) {
        timer.Stop();
        timer = nullptr;
      }
    }

    static void Announce(const Button& button, const hstring& text) {
      using namespace Automation::Peers;
      try {
        if (auto peer =
                FrameworkElementAutomationPeer::CreatePeerForElement(button))
          peer.RaiseNotificationEvent(
              AutomationNotificationKind::Other,
              AutomationNotificationProcessing::MostRecent, text,
              L"Aven.UpdateReady");
      } catch (const hresult_error&) {
        // The controls remain usable without a UIA listener.
      }
    }

    FocusState CurrentFocus() const {
      if (!card.XamlRoot())
        return FocusState::Unfocused;
      const auto focus =
          Input::FocusManager::GetFocusedElement(card.XamlRoot());
      if (focus != header && focus != automatic && focus != restart)
        return FocusState::Unfocused;
      return focus.as<Control>().FocusState();
    }

    bool Focused(bool keyboard_only = false) const {
      const auto focus = CurrentFocus();
      return focus != FocusState::Unfocused &&
             (!keyboard_only || focus != FocusState::Pointer);
    }

    void ReturnToHeader() {
      // Pointer focus must not pin the next hover disclosure open.
      const auto focus = CurrentFocus();
      if (focus != FocusState::Unfocused &&
          header.FocusState() == FocusState::Unfocused)
        header.Focus(focus);
    }

    void Settle() {
      Stop(motion);
      reveal.Visibility(expanded ? Visibility::Visible : Visibility::Collapsed);
      reveal.Height(std::numeric_limits<double>::quiet_NaN());
      details.Opacity(expanded ? 1 : 0);
    }

    void Expand(bool show, bool animate = true) {
      Stop(dwell);
      if (retired || expanded == show)
        return;
      expanded = show;
      if (!show)
        ReturnToHeader();
      Automation::AutomationProperties::SetItemStatus(
          header, show ? L"Expanded" : L"Collapsed");
      reveal.IsHitTestVisible(show);
      for (const auto& control :
           {automatic.as<Control>(), restart.as<Control>()})
        Automation::AutomationProperties::SetAccessibilityView(
            control, show ? Automation::Peers::AccessibilityView::Content
                          : Automation::Peers::AccessibilityView::Raw);
      automatic.IsTabStop(show);
      restart.IsTabStop(show);
      UpdateControls();
      Stop(motion);
      if (!animate || !SidebarAnimationsEnabled() || card.ActualWidth() <= 0) {
        Settle();
        return;
      }
      const double start = reveal.Visibility() == Visibility::Collapsed
                               ? 0
                               : reveal.ActualHeight();
      const double alpha = details.Opacity();
      reveal.Visibility(Visibility::Visible);
      details.Measure({static_cast<float>(card.ActualWidth()),
                       std::numeric_limits<float>::infinity()});
      const double end = show ? details.DesiredSize().Height : 0;
      reveal.Height(start);
      const auto began = std::chrono::steady_clock::now();
      motion = card.DispatcherQueue().CreateTimer();
      motion.Interval(std::chrono::milliseconds(16));
      motion.Tick([weak = weak_from_this(), start, end, alpha, began, show](
                      auto const& timer, auto&&) {
        auto row = weak.lock();
        if (!row || row->motion != timer) {
          timer.Stop();
          return;
        }
        const auto t = std::chrono::duration<double>(
                           std::chrono::steady_clock::now() - began)
                           .count();
        if (t >= .32) {
          row->Settle();
          return;
        }
        constexpr double omega = 2 * 3.141592653589793 / .28;
        constexpr double damping = .86;
        const double root = std::sqrt(1 - damping * damping);
        const double angle = omega * root * t;
        const double tail =
            std::exp(-damping * omega * t) *
            (std::cos(angle) + damping / root * std::sin(angle));
        row->reveal.Height(std::max(0., end + (start - end) * tail));
        const double fade = std::min(1., t / (show ? .18 : .10));
        row->details.Opacity(alpha + ((show ? 1. : 0.) - alpha) * fade);
      });
      motion.Start();
    }

    void Hover(bool inside) {
      Stop(dwell);
      hovered = inside;
      if (retired || inside == expanded)
        return;
      dwell = card.DispatcherQueue().CreateTimer();
      dwell.IsRepeating(false);
      dwell.Interval(std::chrono::milliseconds(inside ? 240 : 90));
      dwell.Tick([weak = weak_from_this(), inside](auto const& timer, auto&&) {
        auto row = weak.lock();
        if (!row || row->dwell != timer)
          return;
        row->dwell = nullptr;
        if (inside || !row->Focused(true))
          row->Expand(inside);
      });
      dwell.Start();
    }

    void UpdateControls() {
      automatic.IsChecked(display.automatic);
      automatic.IsEnabled(expanded && display.can_change &&
                          !display.restarting);
      restart.IsEnabled(expanded && !display.restarting);
    }

    void Status(const hstring& text) {
      message.Text(text);
      message.Visibility(text.empty() ? Visibility::Collapsed
                                      : Visibility::Visible);
      if (!text.empty())
        Announce(header, text);
    }

    void Act(UpdateReadyAction action) {
      const bool preference = action == UpdateReadyAction::kAutomatic;
      if (retired || busy || !expanded || display.restarting ||
          (preference && !display.can_change) || !available()) {
        UpdateControls();
        return;
      }
      busy = true;
      const bool accepted = send(action, preference && !display.automatic);
      busy = false;
      if (retired)
        return;
      UpdateControls();
      if (!accepted)
        Status(preference
                   ? L"Could not save Automatic Updates. Try again."
                   : L"Could not restart. Finish other actions and try again.");
    }

    static TextBlock Label(const wchar_t* text) {
      TextBlock label;
      label.Text(text);
      label.TextWrapping(TextWrapping::Wrap);
      label.FontSize(13);
      return label;
    }

    void Build(const SidebarStyle& style, bool announce) {
      const auto weak = weak_from_this();
      card.Background(style.row_hover());
      card.CornerRadius(Radius(11));
      card.Padding({6, 3, 6, 3});
      header = style.MakeButton(L"Aven Update Ready");
      if (announce) {
        header.Loaded([weak](auto&&, auto&&) {
          if (auto row = weak.lock(); row && !row->retired && !row->announced) {
            row->announced = true;
            Announce(row->header, L"Aven Update Ready");
          }
        });
      }
      header.Content(Label(L"Aven Update Ready"));
      header.MinWidth(0);
      header.MinHeight(28);
      header.HorizontalAlignment(HorizontalAlignment::Stretch);
      Automation::AutomationProperties::SetItemStatus(header, L"Collapsed");
      card.Children().Append(header);
      details.VerticalAlignment(VerticalAlignment::Top);
      details.Spacing(4);
      details.Padding({2, 3, 2, 5});
      automatic.MinWidth(0);
      automatic.Foreground(style.primary());
      automatic.Content(Label(L"Automatic Updates"));
      Name(automatic, L"Automatic Updates");
      restart.MinWidth(0);
      restart.HorizontalAlignment(HorizontalAlignment::Stretch);
      restart.Content(Label(L"Restart to Update"));
      Name(restart, L"Restart to Update");
      message.TextWrapping(TextWrapping::Wrap);
      message.FontSize(12);
      message.Foreground(style.primary());
      message.Visibility(Visibility::Collapsed);
      details.Children().Append(automatic);
      details.Children().Append(restart);
      details.Children().Append(message);
      reveal.Child(details);
      card.Children().Append(reveal);
      Settle();
      card.PointerEntered([weak](auto&&, auto&&) {
        if (auto row = weak.lock())
          row->Hover(true);
      });
      card.PointerExited([weak](auto&&, auto&&) {
        if (auto row = weak.lock())
          row->Hover(false);
      });
      card.LostFocus([weak](auto&&, auto&&) {
        if (auto row = weak.lock())
          row->card.DispatcherQueue().TryEnqueue([weak] {
            if (auto row = weak.lock(); row && !row->hovered && !row->Focused())
              row->Expand(false);
          });
      });
      header.Click([weak](auto&&, auto&&) {
        if (auto row = weak.lock())
          row->Expand(!row->expanded);
      });
      automatic.Click([weak](auto&&, auto&&) {
        if (auto row = weak.lock())
          row->Act(UpdateReadyAction::kAutomatic);
      });
      restart.Click([weak](auto&&, auto&&) {
        if (auto row = weak.lock())
          row->Act(UpdateReadyAction::kRestart);
      });
    }
  };

 public:
  UpdateReadyBadge() {
    root_.Visibility(Visibility::Collapsed);
    root_.Margin({10, 3, 10, 6});
  }

  Border Root() const { return root_; }

  void SettleMotion() {
    if (row_)
      row_->Settle();
  }

  bool DismissFocused() {
    if (!row_ || !row_->expanded || !row_->Focused())
      return false;
    row_->Expand(false);
    return true;
  }

  void Collapse() {
    if (!row_)
      return;
    row_->hovered = false;
    row_->Expand(false, false);
    row_->Settle();
  }

  void Update(const SidebarStyle& style,
              HWND owner,
              void* context,
              const UpdateReadyDisplay& display,
              UpdateReadyRequest request,
              std::function<bool()> available,
              const Button& fallback) {
    if (row_ && display.offer != row_->display.offer) {
      auto old = std::move(row_);
      old->retired = true;
      Offer::Stop(old->dwell);
      Offer::Stop(old->motion);
      if (old->Focused() && old->available())
        fallback.Focus(FocusState::Programmatic);
      root_.Visibility(Visibility::Collapsed);
      root_.Child(nullptr);
    }
    if (!display.offer)
      return;
    if (!row_) {
      row_ = std::make_shared<Offer>();
      row_->available = std::move(available);
      row_->send = [=](UpdateReadyAction action, bool enabled) {
        return request(context, owner, display.offer, action, enabled);
      };
      row_->Build(style, last_announced_ != display.offer);
      last_announced_ = display.offer;
      root_.Child(row_->card);
      root_.Visibility(Visibility::Visible);
    }
    const bool cancelled = row_->display.restarting && !display.restarting;
    const bool changed = row_->display.automatic != display.automatic;
    if (display.restarting && !row_->display.restarting)
      row_->ReturnToHeader();
    row_->display = display;
    row_->UpdateControls();
    if (cancelled)
      row_->Status(L"Restart cancelled. You can try again.");
    else if (changed || display.restarting)
      row_->Status(L"");
  }

 private:
  Border root_;
  std::shared_ptr<Offer> row_;
  uint64_t last_announced_ = 0;
};

}  // namespace aven::winui

#endif  // AVEN_WINDOWS_WINUI_UPDATE_READY_BADGE_H_

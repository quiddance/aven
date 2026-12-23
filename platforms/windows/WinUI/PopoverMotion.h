#ifndef AVEN_WINDOWS_WINUI_POPOVER_MOTION_H_
#define AVEN_WINDOWS_WINUI_POPOVER_MOTION_H_

#include <memory>
#include <optional>
#include <vector>

#include "SidebarStyle.h"

namespace aven::winui {

// The owner decides when a popup may linger. Never leave its controls in
// keyboard or automation navigation while it is only a visual remnant.
class PopoverMotion {
 public:
  ~PopoverMotion() { Stop(); }

  void Prepare(const UIElement& panel, const TranslateTransform& offset) {
    Stop();
    RestoreAccessibility();
    panel.IsHitTestVisible(true);
    const bool animate = SidebarAnimationsEnabled();
    panel.Opacity(0.4);
    offset.Y(animate ? kOffset : 0);
  }

  void Stop() {
    run_.reset();
    if (motion_) {
      motion_.Completed(completed_);
      motion_.Stop();
      motion_ = nullptr;
    }
  }

  template <typename OnHidden>
  void Play(const UIElement& panel,
            const TranslateTransform& offset,
            bool showing,
            OnHidden on_hidden) {
    using namespace Microsoft::UI::Xaml::Media::Animation;
    const double opacity = panel.Opacity();
    const double y = offset.Y();
    Stop();
    panel.Opacity(showing ? 1 : 0);
    // WinUI may shorten the fade when system animations are off.
    // Never introduce translation in that mode, even on reversal.
    const bool travel = SidebarAnimationsEnabled();
    offset.Y(showing || !travel ? 0 : kOffset);
    try {
      motion_ = Storyboard();
      motion_.FillBehavior(FillBehavior::Stop);
      const auto append = [&](const DependencyObject& target,
                              const wchar_t* property, double from, double to) {
        if (showing) {
          DoubleAnimationUsingKeyFrames animation;
          DiscreteDoubleKeyFrame start;
          start.Value(from);
          start.KeyTime(
              KeyTimeHelper::FromTimeSpan(std::chrono::milliseconds(0)));
          animation.KeyFrames().Append(start);
          SplineDoubleKeyFrame end;
          end.Value(to);
          end.KeyTime(
              KeyTimeHelper::FromTimeSpan(std::chrono::milliseconds(160)));
          KeySpline curve;
          curve.ControlPoint1({0.22, 1});
          curve.ControlPoint2({0.36, 1});
          end.KeySpline(curve);
          animation.KeyFrames().Append(end);
          Storyboard::SetTarget(animation, target);
          Storyboard::SetTargetProperty(animation, property);
          motion_.Children().Append(animation);
        } else {
          DoubleAnimation animation;
          animation.From(
              box_value(from).as<Windows::Foundation::IReference<double>>());
          animation.To(
              box_value(to).as<Windows::Foundation::IReference<double>>());
          animation.Duration(
              {std::chrono::milliseconds(120), DurationType::TimeSpan});
          CubicEase ease;
          ease.EasingMode(EasingMode::EaseOut);
          animation.EasingFunction(ease);
          Storyboard::SetTarget(animation, target);
          Storyboard::SetTargetProperty(animation, property);
          motion_.Children().Append(animation);
        }
      };
      append(panel, L"Opacity", opacity, showing ? 1 : 0);
      if (travel)
        append(offset, L"Y", y, showing ? 0 : kOffset);
      run_ = std::make_shared<int>(0);
      completed_ = motion_.Completed([this, run = std::weak_ptr<int>(run_),
                                      showing, on_hidden](auto&&, auto&&) {
        if (run.expired())
          return;
        Stop();
        if (!showing)
          on_hidden();
      });
      motion_.Begin();
    } catch (const hresult_error&) {
      Stop();
      if (!showing)
        on_hidden();
    }
  }

  struct Accessibility {
    weak_ref<UIElement> element;
    Automation::Peers::AccessibilityView view;
    std::optional<bool> tab_stop;
  };
  void HideAccessibility(const DependencyObject& element) {
    if (const auto ui = element.try_as<UIElement>()) {
      const auto control = ui.try_as<Control>();
      hidden_.push_back(
          {make_weak(ui),
           Automation::AutomationProperties::GetAccessibilityView(ui),
           control ? std::optional(control.IsTabStop()) : std::nullopt});
      Automation::AutomationProperties::SetAccessibilityView(
          ui, Automation::Peers::AccessibilityView::Raw);
      if (control)
        control.IsTabStop(false);
    }
    const int count = VisualTreeHelper::GetChildrenCount(element);
    for (int i = 0; i < count; ++i)
      HideAccessibility(VisualTreeHelper::GetChild(element, i));
  }
  void RestoreAccessibility() {
    for (const auto& original : hidden_) {
      if (const auto element = original.element.get()) {
        Automation::AutomationProperties::SetAccessibilityView(element,
                                                               original.view);
        if (original.tab_stop)
          if (const auto control = element.try_as<Control>())
            control.IsTabStop(*original.tab_stop);
      }
    }
    hidden_.clear();
  }

 private:
  static constexpr double kOffset = 5;
  std::vector<Accessibility> hidden_;
  std::shared_ptr<int> run_;
  Microsoft::UI::Xaml::Media::Animation::Storyboard motion_{nullptr};
  event_token completed_{};
};
}  // namespace aven::winui

#endif

#ifndef AVEN_WINDOWS_WINUI_SITE_TINT_CONTROL_H_
#define AVEN_WINDOWS_WINUI_SITE_TINT_CONTROL_H_

#include <functional>
#include <memory>
#include <optional>

#include "BrowserBackground.h"
#include "SettingsStyle.h"

namespace aven::winui {

// The site editor uses the Space wheel artwork, but has one independent tint.
// Radius controls strength. The second handle is a passive opposite swatch.
class SiteTintControl {
  friend struct SidebarSpacesTest;

 public:
  explicit SiteTintControl(std::function<void(double, double)> change)
      : change_(std::move(change)) {
    const auto life = std::weak_ptr<int>(lifetime_);
    root_.ColumnSpacing(12);
    ColumnDefinition art;
    art.Width({kSize, GridUnitType::Pixel});
    root_.ColumnDefinitions().Append(art);
    root_.ColumnDefinitions().Append(ColumnDefinition());
    wheel_.Width(kSize);
    wheel_.Height(kSize);
    wheel_.Background(Brush({0, 0, 0, 0}, 0));
    wheel_.ManipulationMode(Input::ManipulationModes::None);
    Automation::AutomationProperties::SetAccessibilityView(
        wheel_, Automation::Peers::AccessibilityView::Raw);
    try {
      Image ring;
      ring.Source(SpaceThemeWheel());
      ring.Width(kSize);
      ring.Height(kSize);
      ring.IsHitTestVisible(false);
      wheel_.Children().Append(ring);
    } catch (const hresult_error&) {
      // The sliders and handles still work without the decorative ring.
    }
    for (const auto& mark : {opposite_, primary_}) {
      mark.Width(mark == primary_ ? 21 : 13);
      mark.Height(mark.Width());
      mark.IsHitTestVisible(false);
      mark.BorderThickness({2, 2, 2, 2});
      mark.BorderBrush(Brush({255, 255, 255, 255}));
      mark.CornerRadius(Radius(12));
      wheel_.Children().Append(mark);
    }
    root_.Children().Append(wheel_);
    StackPanel fields;
    Grid::SetColumn(fields, 1);
    for (const auto& field : {hue_, strength_}) {
      const bool hue = field == hue_;
      Name(field, hue ? L"Page tint hue" : L"Page tint strength");
      field.Maximum(hue ? 360 : 100);
      field.StepFrequency(1);
      field.SmallChange(1);
      field.ValueChanged([this, life](auto&&, auto&&) {
        if (!life.expired() && !updating_)
          Set(hue_.Value() / 360, strength_.Value() / 100, true);
      });
      fields.Children().Append(field);
    }
    reset_.Content(box_value(L"Reset tint"));
    reset_.Click([this, life](auto&&, auto&&) {
      if (!life.expired())
        Set(0, 0, true);
    });
    fields.Children().Append(reset_);
    root_.Children().Append(fields);
    wheel_.PointerPressed(
        [this, life](auto&&, const Input::PointerRoutedEventArgs& e) {
          if (life.expired() || drag_)
            return;
          const auto point = e.GetCurrentPoint(wheel_);
          if (point.Properties().IsLeftButtonPressed() &&
              wheel_.CapturePointer(e.Pointer())) {
            drag_ = e.Pointer().PointerId();
            e.Handled(true);
            Drag(point.Position());
          }
        });
    wheel_.PointerMoved(
        [this, life](auto&&, const Input::PointerRoutedEventArgs& e) {
          if (!life.expired() && drag_ == e.Pointer().PointerId()) {
            e.Handled(true);
            Drag(e.GetCurrentPoint(wheel_).Position());
          }
        });
    wheel_.PointerReleased(
        [this, life](auto&&, const Input::PointerRoutedEventArgs& e) {
          if (!life.expired() && drag_ == e.Pointer().PointerId()) {
            const auto point = e.GetCurrentPoint(wheel_).Position();
            drag_.reset();
            wheel_.ReleasePointerCapture(e.Pointer());
            e.Handled(true);
            Drag(point);
          }
        });
    wheel_.PointerCaptureLost([this, life](auto&&, auto&&) {
      if (!life.expired())
        drag_.reset();
    });
  }
  Grid root() const { return root_; }

  void Set(double hue, double strength, bool publish = false) {
    updating_ = true;
    hue_.Value(hue * 360);
    strength_.Value(strength * 100);
    hue_.Header(
        box_value(L"Hue " + std::to_wstring(std::lround(hue * 360)) + L"°"));
    strength_.Header(box_value(
        L"Strength " + std::to_wstring(std::lround(strength * 100)) + L"%"));
    for (const auto& mark : {primary_, opposite_}) {
      const double value = std::fmod(hue + (mark == primary_ ? 0 : .5), 1.);
      const double angle = (value - .25) * kTurn;
      Canvas::SetLeft(mark, (kSize - mark.Width()) / 2 +
                                std::cos(angle) * strength * kRadius);
      Canvas::SetTop(mark, (kSize - mark.Height()) / 2 +
                               std::sin(angle) * strength * kRadius);
      mark.Background(Brush(SpaceHue(value, strength, .9)));
    }
    updating_ = false;
    if (publish)
      change_(hue, strength);
  }

 private:
  void Drag(Windows::Foundation::Point point) {
    const double x = point.X - kSize / 2, y = point.Y - kSize / 2;
    const double distance = std::hypot(x, y);
    const double hue = distance < 1
                           ? hue_.Value() / 360
                           : std::fmod(std::atan2(y, x) / kTurn + 1.25, 1.);
    Set(hue, std::min(1., distance / kRadius), true);
  }

  static constexpr double kTurn = 6.283185307179586;
  static constexpr double kSize = 148, kRadius = kSize * 143 / 324;
  Grid root_;
  Canvas wheel_;
  Border primary_, opposite_;
  Slider hue_, strength_;
  Button reset_;
  bool updating_ = false;
  std::optional<uint32_t> drag_;
  std::function<void(double, double)> change_;
  std::shared_ptr<int> lifetime_ = std::make_shared<int>(0);
};

}  // namespace aven::winui
#endif

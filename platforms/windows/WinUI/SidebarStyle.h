#ifndef AVEN_WINDOWS_WINUI_SIDEBAR_STYLE_H_
#define AVEN_WINDOWS_WINUI_SIDEBAR_STYLE_H_

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

#include <winrt/Microsoft.UI.Composition.h>
#include <winrt/Microsoft.UI.Xaml.Automation.h>
#include <winrt/Microsoft.UI.Xaml.Controls.h>
#include <winrt/Microsoft.UI.Xaml.Input.h>
#include <winrt/Microsoft.UI.Xaml.Markup.h>
#include <winrt/Windows.UI.Text.h>
#include <winrt/Microsoft.UI.Xaml.Media.h>
#include <winrt/Microsoft.UI.Xaml.Media.Animation.h>
#include <winrt/Windows.UI.ViewManagement.h>

#include "../../desktop/prototype/appearance.h"
#include "../../desktop/icons/aven_font_icons.h"

namespace aven::winui {

using namespace winrt;
using namespace Microsoft::UI::Xaml;
using namespace Microsoft::UI::Xaml::Controls;
using namespace Microsoft::UI::Xaml::Media;
namespace appearance = desktop::appearance;

inline uint8_t Byte(double fraction) {
  return static_cast<uint8_t>(std::lround(fraction * 255));
}

inline SolidColorBrush Brush(Windows::UI::Color color, double opacity = 1) {
  color.A = Byte(opacity);
  return SolidColorBrush(color);
}

inline Windows::UI::Color Color(appearance::RGB rgb) {
  return {255, Byte(rgb.red), Byte(rgb.green), Byte(rgb.blue)};
}

inline CornerRadius Radius(double radius) {
  return {radius, radius, radius, radius};
}

inline void Name(const DependencyObject& view, const hstring& name) {
  Automation::AutomationProperties::SetName(view, name);
}

inline FontFamily SharedIconFont() {
  return FontFamily(L"ms-appx:///AvenIcons.ttf#Aven Interface Icons");
}

inline FontIcon Glyph(const wchar_t* glyph, double size = 16) {
  FontIcon icon;
  icon.Glyph(glyph);
  icon.FontFamily(SharedIconFont());
  icon.FontSize(size);
  return icon;
}

inline FontIcon NamedGlyph(std::wstring_view name,
                           double size = 16,
                           bool bold = false) {
  const auto glyph = icons::FontGlyph(name, bold);
  return Glyph(glyph ? glyph : icons::FontGlyph(L"questionmark"), size);
}

// The page and the full-width sidebar share one edge. A docked pane
// reserves layout space. A temporary reveal only clips the existing page.
struct SidebarFrame {
  double inset = 0;
  double clip = 0;

  static SidebarFrame For(double width, bool shown, bool pinned) {
    if (!shown)
      return {};
    return pinned ? SidebarFrame{width, 0} : SidebarFrame{0, width};
  }

  double Offset(double width, bool left) const {
    const double hidden = width - (inset + clip);
    return left ? -hidden : hidden;
  }
};

struct SidebarSlide {
  using Clock = std::chrono::steady_clock;
  SidebarFrame from, to, current;
  std::optional<Clock::time_point> start;

  SidebarSlide(SidebarFrame initial, SidebarFrame target)
      : from(initial), to(target), current(initial) {}

  bool ExpandingPage() const {
    return from.inset > 0 && to.inset == 0 && to.clip == 0;
  }

  // Start at the first available frame, after the toggle has been saved.
  bool Advance(Clock::time_point now) {
    if (!start)
      start = now;
    const double t = std::chrono::duration<double>(now - *start).count() / 0.25;
    if (t >= 1) {
      current = to;
      return false;
    }
    const double progress = t * t * (3 - 2 * t);
    const auto interpolate = [progress](double a, double b) {
      return std::round(a + (b - a) * progress);
    };
    current = {interpolate(from.inset, to.inset),
               interpolate(from.clip, to.clip)};
    return true;
  }
};

inline bool SidebarAnimationsEnabled() {
  return Windows::UI::ViewManagement::UISettings().AnimationsEnabled();
}

inline Microsoft::UI::Composition::Vector3KeyFrameAnimation
SidebarSpringTranslation(const UIElement& element,
                         Windows::Foundation::Numerics::float3 target,
                         double response,
                         float damping,
                         int delay_ms = 0,
                         float layout_shift_y = 0) {
  element.TranslationTransition(nullptr);
  if (SidebarAnimationsEnabled()) {
    try {
      const auto compositor =
          CompositionTarget::GetCompositorForCurrentThread();
      auto spring = compositor.CreateVector3KeyFrameAnimation();
      const auto linear = compositor.CreateLinearEasingFunction();
      const double omega = 2 * 3.14159265358979323846 / response;
      const double root = std::sqrt(1 - damping * damping);
      const double duration = -std::log(0.001) / (damping * omega);
      spring.Target(L"Translation");
      spring.Duration(std::chrono::duration_cast<Windows::Foundation::TimeSpan>(
          std::chrono::duration<double>(duration)));
      spring.DelayTime(std::chrono::milliseconds(delay_ms));
      spring.SetVector3Parameter(L"endpoint", target);
      // A new layout slot moves immediately. Offset the current presentation
      // by the same distance so a reversal can start between endpoints.
      std::wstring origin = L"this.StartingValue";
      if (layout_shift_y != 0) {
        spring.SetVector3Parameter(L"layoutShift", {0, layout_shift_y, 0});
        origin = L"(this.StartingValue - layoutShift)";
      }
      // Match Aven's sampled size response while retaining signed translation.
      for (int index = 0; index < 30; ++index) {
        const double t = duration * index / 30;
        const double progress =
            1 - std::exp(-damping * omega * t) *
                    (std::cos(omega * root * t) +
                     damping / root * std::sin(omega * root * t));
        const auto parameter = L"progress" + std::to_wstring(index);
        spring.SetScalarParameter(parameter, static_cast<float>(progress));
        spring.InsertExpressionKeyFrame(
            static_cast<float>(index) / 30,
            origin + L" + (endpoint - " + origin + L") * " + parameter, linear);
      }
      spring.InsertKeyFrame(1, target, linear);
      element.StartAnimation(spring);
      return spring;
    } catch (const hresult_error&) {
      // The endpoint remains available when the compositor cannot animate it.
    }
  }
  element.Translation(target);
  return nullptr;
}

inline void SidebarRowTransitions(const Panel& panel,
                                  bool animate = true,
                                  bool enter = true) {
  using namespace Microsoft::UI::Xaml::Media::Animation;
  TransitionCollection transitions;
  if (animate && SidebarAnimationsEnabled()) {
    if (enter)
      transitions.Append(AddDeleteThemeTransition());
    RepositionThemeTransition reposition;
    reposition.IsStaggeringEnabled(false);
    transitions.Append(reposition);
  }
  panel.ChildrenTransitions(transitions);
}

inline void SidebarHoverTransition(const Panel& panel) {
  BrushTransition transition{nullptr};
  if (SidebarAnimationsEnabled()) {
    transition = BrushTransition();
    transition.Duration(std::chrono::milliseconds(140));
  }
  panel.BackgroundTransition(transition);
}

inline void SidebarOpacity(const UIElement& element,
                           double opacity,
                           int milliseconds = 140) {
  ScalarTransition transition{nullptr};
  if (SidebarAnimationsEnabled()) {
    transition = ScalarTransition();
    transition.Duration(std::chrono::milliseconds(milliseconds));
  }
  element.OpacityTransition(transition);
  element.Opacity(opacity);
}

namespace detail {

inline std::vector<bool> SidebarOrderedSubsequence(
    const std::vector<uint32_t>& positions,
    uint32_t absent,
    uint32_t focused) {
  const auto end = static_cast<uint32_t>(positions.size());
  if (focused < end && positions[focused] == absent)
    focused = end;
  std::vector<uint32_t> previous(end, end), tails;
  for (uint32_t i = 0; i < end; ++i) {
    if (positions[i] == absent)
      continue;
    // Constrain the order around focus, so no LIS tie can detach that child.
    if (focused < end && ((i < focused && positions[i] > positions[focused]) ||
                          (i > focused && positions[i] < positions[focused])))
      continue;
    const auto at = std::lower_bound(tails.begin(), tails.end(), positions[i],
                                     [&](uint32_t item, uint32_t position) {
                                       return positions[item] < position;
                                     });
    if (at != tails.begin())
      previous[i] = *(at - 1);
    if (at == tails.end())
      tails.push_back(i);
    else
      *at = i;
  }
  std::vector<bool> keep(end, false);
  for (auto i = tails.empty() ? end : tails.back(); i != end; i = previous[i])
    keep[i] = true;
  return keep;
}

}  // namespace detail

// Keep surviving controls mounted: focus, pointer capture and implicit layout
// transitions belong to the existing element, not a replacement with its label.
inline void ReconcileSidebarChildren(const Panel& panel,
                                     const std::vector<UIElement>& next) {
  const auto children = panel.Children();
  const auto end = static_cast<uint32_t>(next.size());
  // Callers supply this panel's retained children or fresh, unparented
  // elements. Preflight rejects nulls, duplicates and observable foreign
  // parents. shortcut: unrooted foreign ownership can be opaque; extend this
  // preflight before accepting arbitrary existing elements from other
  // collections.
  for (uint32_t i = 0; i < end; ++i) {
    if (!next[i] ||
        std::find(next.begin(), next.begin() + i, next[i]) != next.begin() + i)
      throw hresult_invalid_argument();
    const auto parent = VisualTreeHelper::GetParent(next[i]);
    const auto framework = next[i].try_as<FrameworkElement>();
    const auto logical = framework ? framework.Parent() : nullptr;
    if ((parent && parent != panel) || (logical && logical != panel))
      throw hresult_invalid_argument();
  }
  const auto absent = children.Size();
  std::vector<uint32_t> positions(end, absent);
  for (uint32_t i = 0; i < end; ++i) {
    uint32_t current = 0;
    if (children.IndexOf(next[i], current))
      positions[i] = current;
  }
  uint32_t focused = end;
  if (const auto root = panel.XamlRoot()) {
    auto element =
        Input::FocusManager::GetFocusedElement(root).try_as<DependencyObject>();
    while (element) {
      const auto parent = VisualTreeHelper::GetParent(element);
      if (parent == panel) {
        const auto child = std::ranges::find(next, element.try_as<UIElement>());
        if (child != next.end())
          focused = static_cast<uint32_t>(child - next.begin());
        break;
      }
      element = parent;
    }
  }
  const auto keep =
      detail::SidebarOrderedSubsequence(positions, absent, focused);
  for (uint32_t i = children.Size(); i > 0; --i) {
    const auto desired = std::ranges::find(next, children.GetAt(i - 1));
    if (desired == next.end() || !keep[desired - next.begin()])
      children.RemoveAt(i - 1);
  }
  for (uint32_t i = 0; i < end; ++i)
    if (!keep[i])
      children.InsertAt(i, next[i]);
}

class SidebarStyle {
 public:
  void Apply(Windows::UI::Color primary,
             bool high_contrast,
             std::optional<Windows::UI::Color> space_accent = {}) {
    high_contrast_ = high_contrast;
    primary_.Color(primary);
    secondary_.Color(Brush(primary, high_contrast ? 1 : 0.72).Color());
    tertiary_.Color(Brush(primary, high_contrast ? 1 : 0.45).Color());
    address_.Color(
        Brush(primary, appearance::kAddressBackgroundOpacity).Color());
    selected_.Color(Brush(primary, high_contrast
                                       ? 0.35
                                       : appearance::kTabRowSelectedOpacity)
                        .Color());
    essential_selected_.Color(
        Brush(primary, high_contrast ? 0.35 : 0.20).Color());
    hover_.Color(
        Brush(primary, appearance::kSidebarButtonHoverOpacity).Color());
    header_hover_.Color(Brush(primary, 0.12).Color());
    row_hover_.Color(Brush(primary, appearance::kTabRowHoverOpacity).Color());
    essential_hover_.Color(
        Brush(primary, high_contrast ? 0.35 : 0.172).Color());
    essential_pressed_.Color(
        Brush(primary, high_contrast ? 0.35 : 0.226).Color());
    empty_essentials_.Color(Brush(primary, high_contrast ? 0 : 0.035).Color());
    const auto accent =
        high_contrast ? primary
        : space_accent
            ? *space_accent
            : Windows::UI::ViewManagement::UISettings().GetColorValue(
                  Windows::UI::ViewManagement::UIColorType::Accent);
    accent_.Color(accent);
    drop_fill_.Color(Brush(accent, high_contrast ? 0 : 0.09).Color());
    drop_border_.Color(Brush(accent, high_contrast ? 1 : 0.8).Color());
    drop_dash_.Color(Brush(accent, high_contrast ? 1 : 0.65).Color());
    ghost_wash_.Color(Brush(primary, high_contrast ? 0 : 0.12).Color());
    pressed_.Color(
        Brush(primary, appearance::kSidebarButtonPressedOpacity).Color());
    result_.Color(Brush(primary, high_contrast ? 0.35 : 0.11).Color());
    divider_.Color(Brush(primary, 0.14).Color());
  }

  bool high_contrast() const { return high_contrast_; }

  Button MakeAddressButton(const hstring& label,
                           std::wstring_view symbol) const {
    auto button = MakeButton(label, true);
    button.Width(30);
    button.Content(NamedGlyph(symbol));
    return button;
  }

  Button MakeButton(const hstring& label, bool header = false) const {
    Button button;
    Name(button, label);
    ToolTipService::SetToolTip(button, box_value(label));
    button.Background(clear_);
    button.Foreground(header ? secondary_ : primary_);
    button.CornerRadius(Radius(appearance::kSidebarButtonCornerRadius));
    button.BorderThickness({0, 0, 0, 0});
    button.FontSize(13);
    button.Padding({10, 0, 10, 0});
    if (header) {
      button.Width(appearance::kSidebarHeaderButtonSize);
      button.Height(appearance::kSidebarHeaderButtonSize);
      button.Padding({0, 0, 0, 0});
    }
    auto resources = button.Resources();
    resources.Insert(box_value(L"ButtonBackgroundPointerOver"),
                     header ? header_hover_ : hover_);
    resources.Insert(box_value(L"ButtonBackgroundPressed"), pressed_);
    resources.Insert(box_value(L"ButtonBackgroundDisabled"), clear_);
    return button;
  }

  TextBox PlainInput(Windows::UI::Text::FontWeight weight) const {
    TextBox input;
    input.FontSize(13);
    input.FontWeight(weight);
    input.Foreground(primary_);
    input.MinWidth(0);
    input.MinHeight(0);
    input.Padding({0, 0, 0, 0});
    input.VerticalAlignment(VerticalAlignment::Center);
    input.UseSystemFocusVisuals(false);
    // The row owns the surface. Keep the native editing host, caret and
    // selection without the form field's focus underline or clear button.
    input.Template(
        Markup::XamlReader::Load(
            LR"(<ControlTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
              xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" TargetType="TextBox">
              <ScrollViewer x:Name="ContentElement" Background="Transparent"
                  IsTabStop="False" ZoomMode="Disabled"
                  HorizontalScrollBarVisibility="Hidden"
                  VerticalScrollBarVisibility="Disabled"/>
            </ControlTemplate>)")
            .as<ControlTemplate>());
    return input;
  }

  TextBox InlineTitle(const hstring& title,
                      Windows::UI::Text::FontWeight weight) const {
    auto input = PlainInput(weight);
    Name(input, hstring(L"Rename ") + title);
    input.Text(title);
    return input;
  }

  Grid RowLabel(const UIElement& icon, const hstring& title) const {
    Grid label;
    ColumnDefinition leading;
    leading.Width({27, GridUnitType::Pixel});
    label.ColumnDefinitions().Append(leading);
    label.ColumnDefinitions().Append(ColumnDefinition());
    if (icon)
      label.Children().Append(icon);
    TextBlock text;
    text.Text(title);
    text.FontSize(13);
    text.TextTrimming(TextTrimming::CharacterEllipsis);
    Grid::SetColumn(text, 1);
    label.Children().Append(text);
    return label;
  }

  Button NewTabButton() const {
    auto button = MakeButton(L"New Tab");
    button.Height(36);
    button.Foreground(secondary());
    button.HorizontalAlignment(HorizontalAlignment::Stretch);
    button.HorizontalContentAlignment(HorizontalAlignment::Left);
    auto icon = Glyph(L"\uE710", 15);
    icon.Foreground(secondary());
    icon.HorizontalAlignment(HorizontalAlignment::Left);
    button.Content(RowLabel(icon, L"New Tab"));
    return button;
  }

  SolidColorBrush primary() const { return primary_; }
  SolidColorBrush secondary() const { return secondary_; }
  SolidColorBrush tertiary() const { return tertiary_; }
  SolidColorBrush essential_hover() const { return essential_hover_; }
  SolidColorBrush essential_pressed() const { return essential_pressed_; }
  SolidColorBrush empty_essentials() const { return empty_essentials_; }
  SolidColorBrush accent() const { return accent_; }
  SolidColorBrush drop_fill() const { return drop_fill_; }
  SolidColorBrush drop_border() const { return drop_border_; }
  SolidColorBrush drop_dash() const { return drop_dash_; }
  SolidColorBrush ghost_wash() const { return ghost_wash_; }
  SolidColorBrush address() const { return address_; }
  SolidColorBrush selected() const { return selected_; }
  SolidColorBrush essential_selected() const { return essential_selected_; }
  SolidColorBrush row_hover() const { return row_hover_; }
  SolidColorBrush hover() const { return hover_; }
  SolidColorBrush pressed() const { return pressed_; }
  SolidColorBrush result() const { return result_; }
  SolidColorBrush divider() const { return divider_; }
  SolidColorBrush clear() const { return clear_; }

 private:
  SolidColorBrush primary_, secondary_, tertiary_, address_, selected_, hover_,
      header_hover_;
  bool high_contrast_ = false;
  SolidColorBrush essential_selected_, essential_hover_, essential_pressed_,
      empty_essentials_;
  SolidColorBrush row_hover_, pressed_, result_, divider_;
  SolidColorBrush accent_, drop_fill_, drop_border_, drop_dash_, ghost_wash_;
  SolidColorBrush clear_ = Brush({0, 0, 0, 0}, 0);
};

}  // namespace aven::winui

#endif

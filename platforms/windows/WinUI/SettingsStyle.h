#ifndef AVEN_WINDOWS_WINUI_SETTINGS_STYLE_H_
#define AVEN_WINDOWS_WINUI_SETTINGS_STYLE_H_

#include <winrt/Microsoft.UI.Xaml.Markup.h>

#include "SidebarStyle.h"

namespace aven::winui {

inline TextBlock SettingsText(const wchar_t* value,
                              double size = 14,
                              bool heading = false,
                              bool secondary = false) {
  auto text =
      Markup::XamlReader::Load(
          secondary
              ? LR"(<TextBlock xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Foreground="{ThemeResource TextFillColorSecondaryBrush}" TextWrapping="Wrap"/>)"
              : LR"(<TextBlock xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" TextWrapping="Wrap"/>)")
          .as<TextBlock>();
  text.Text(value);
  text.FontSize(size);
  if (heading) {
    text.FontWeight(Windows::UI::Text::FontWeights::SemiBold());
    Automation::AutomationProperties::SetHeadingLevel(
        text, Automation::Peers::AutomationHeadingLevel::Level2);
  }
  return text;
}

inline Grid SettingsIconHeading(const wchar_t* title, const wchar_t* symbol) {
  Grid row;
  row.ColumnSpacing(6);
  ColumnDefinition mark;
  mark.Width({0, GridUnitType::Auto});
  row.ColumnDefinitions().Append(mark);
  row.ColumnDefinitions().Append(ColumnDefinition());
  auto icon = NamedGlyph(symbol, 16);
  icon.VerticalAlignment(VerticalAlignment::Center);
  Automation::AutomationProperties::SetAccessibilityView(
      icon, Automation::Peers::AccessibilityView::Raw);
  row.Children().Append(icon);
  auto heading = SettingsText(title, 14, true);
  Grid::SetColumn(heading, 1);
  row.Children().Append(heading);
  return row;
}

inline Border SettingsCard(const UIElement& content,
                           Thickness padding = {0, 0, 0, 0}) {
  auto card =
      Markup::XamlReader::Load(
          LR"(<Border xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Background="{ThemeResource CardBackgroundFillColorDefaultBrush}" BorderBrush="{ThemeResource CardStrokeColorDefaultBrush}" BorderThickness="1" CornerRadius="8"/>)")
          .as<Border>();
  card.Padding(padding);
  card.Child(content);
  return card;
}

inline void SettingsDivider(const StackPanel& rows) {
  if (!rows.Children().Size())
    return;
  auto line =
      Markup::XamlReader::Load(
          LR"(<Border xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Background="{ThemeResource DividerStrokeColorDefaultBrush}" Height="1" Margin="16,0,16,0"/>)")
          .as<Border>();
  rows.Children().Append(line);
}

inline Grid SettingsRow(const TextBlock& label,
                        const FrameworkElement& control) {
  Grid row;
  row.Padding({16, 12, 16, 12});
  row.MinHeight(56);
  row.ColumnDefinitions().Append(ColumnDefinition());
  ColumnDefinition action;
  action.Width({0, GridUnitType::Auto});
  row.ColumnDefinitions().Append(action);
  for (int index = 0; index < 2; ++index) {
    RowDefinition line;
    line.Height({0, GridUnitType::Auto});
    row.RowDefinitions().Append(line);
  }
  label.VerticalAlignment(VerticalAlignment::Center);
  row.Children().Append(label);
  if (const auto toggle = control.try_as<ToggleSwitch>()) {
    toggle.Header(nullptr);
    toggle.OnContent(box_value(L""));
    toggle.OffContent(box_value(L""));
    toggle.MinWidth(0);
  }
  control.VerticalAlignment(VerticalAlignment::Center);
  row.Children().Append(control);
  // Narrow settings rows wrap their action below the label, never over it.
  row.SizeChanged([](const auto& sender, const SizeChangedEventArgs& event) {
    const auto children = sender.template as<Grid>().Children();
    const auto text = children.GetAt(0).as<FrameworkElement>();
    const auto action = children.GetAt(1).as<FrameworkElement>();
    const bool narrow = event.NewSize().Width < 420;
    Grid::SetColumnSpan(text, narrow ? 2 : 1);
    Grid::SetColumn(action, narrow ? 0 : 1);
    Grid::SetRow(action, narrow ? 1 : 0);
    Grid::SetColumnSpan(action, narrow ? 2 : 1);
    action.HorizontalAlignment(narrow ? HorizontalAlignment::Left
                                      : HorizontalAlignment::Right);
    action.Margin(narrow ? Thickness{0, 8, 0, 0} : Thickness{16, 0, 0, 0});
  });
  Grid::SetColumn(control, 1);
  control.Margin({16, 0, 0, 0});
  return row;
}

inline Grid SettingsRow(const wchar_t* title, const FrameworkElement& control) {
  return SettingsRow(SettingsText(title), control);
}

inline void AppendSettingsRow(const StackPanel& rows,
                              const wchar_t* title,
                              const FrameworkElement& control) {
  SettingsDivider(rows);
  rows.Children().Append(SettingsRow(title, control));
}

inline Grid SettingsBackground() {
  return Markup::XamlReader::
      Load(LR"(<Grid xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Background="{ThemeResource SolidBackgroundFillColorBaseBrush}"/>)")
          .as<Grid>();
}

inline void ApplySettingsCaption(const Window& window, const Grid& root) {
  using Windows::UI::Color;
  using Windows::UI::ViewManagement::AccessibilitySettings;
  using Windows::UI::ViewManagement::UIColorType;
  using Windows::UI::ViewManagement::UISettings;
  if (!window || !root ||
      !Microsoft::UI::Windowing::AppWindowTitleBar::IsCustomizationSupported())
    return;
  const bool contrast = AccessibilitySettings().HighContrast();
  const bool dark = root.ActualTheme() == ElementTheme::Dark;
  const auto background =
      contrast ? UISettings().GetColorValue(UIColorType::Background)
               : root.Background().as<SolidColorBrush>().Color();
  const Color foreground =
      contrast ? UISettings().GetColorValue(UIColorType::Foreground)
               : (dark ? Color{255, 255, 255, 255} : Color{255, 0, 0, 0});
  const Color subdued =
      contrast ? foreground
               : (dark ? Color{255, 170, 170, 170} : Color{255, 96, 96, 96});
  const auto boxed = [](Color value) {
    return box_value(value).as<Windows::Foundation::IReference<Color>>();
  };
  const auto caption = window.AppWindow().TitleBar();
  caption.BackgroundColor(boxed(background));
  caption.InactiveBackgroundColor(boxed(background));
  caption.ForegroundColor(boxed(foreground));
  caption.InactiveForegroundColor(boxed(subdued));
  caption.ButtonBackgroundColor(boxed(background));
  caption.ButtonInactiveBackgroundColor(boxed(background));
  caption.ButtonForegroundColor(boxed(foreground));
  caption.ButtonInactiveForegroundColor(boxed(subdued));
  caption.ButtonHoverForegroundColor(boxed(contrast ? background : foreground));
  caption.ButtonPressedForegroundColor(
      boxed(contrast ? background : foreground));
  caption.ButtonHoverBackgroundColor(boxed(
      contrast ? foreground
               : (dark ? Color{255, 56, 56, 56} : Color{255, 225, 225, 225})));
  caption.ButtonPressedBackgroundColor(boxed(
      contrast ? foreground
               : (dark ? Color{255, 48, 48, 48} : Color{255, 215, 215, 215})));
}

}  // namespace aven::winui
#endif

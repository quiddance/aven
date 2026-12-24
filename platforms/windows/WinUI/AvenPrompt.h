#ifndef AVEN_WINDOWS_WINUI_AVEN_PROMPT_H_
#define AVEN_WINDOWS_WINUI_AVEN_PROMPT_H_

#include <winrt/Microsoft.UI.Xaml.Automation.Peers.h>
#include <winrt/Microsoft.UI.Input.h>
#include <winrt/Microsoft.UI.Content.h>
#include <winrt/Microsoft.UI.Dispatching.h>
#include "SidebarStyle.h"
#include "AppIcon.h"
#include "../chromium/aven_prompt_bridge.h"
#include <winrt/Microsoft.UI.Xaml.Markup.h>
#include <winrt/Microsoft.UI.Xaml.Media.Imaging.h>

namespace aven::winui {

// One sheet skin and action policy. Native ContentDialog keeps the modal
// accessibility peer, keyboard traversal, composition and escape semantics.
struct AvenPrompt {
  static TextBlock Text(hstring const& text) {
    TextBlock label;
    label.Text(text);
    label.FontSize(13);
    label.TextWrapping(TextWrapping::Wrap);
    label.IsTextSelectionEnabled(true);
    if (!Windows::UI::ViewManagement::AccessibilitySettings().HighContrast())
      label.Opacity(0.78);
    return label;
  }

  static void Actions(ContentDialog const& sheet, PromptKind kind) {
    if (Windows::UI::ViewManagement::AccessibilitySettings().HighContrast())
      return;

    // ContentDialog normally accents the keyboard default. Here the tint
    // identifies the action, independently of which key confirms or cancels.
    // Overlay the role color so pointer states never swap to a system brush.
    auto face = Markup::XamlReader::Load(
                    LR"(
<ControlTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
                 xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
                 TargetType="Button">
  <Grid x:Name="Face" Background="{TemplateBinding Background}" CornerRadius="8">
    <VisualStateManager.VisualStateGroups>
      <VisualStateGroup x:Name="CommonStates">
        <VisualState x:Name="Normal"/>
        <VisualState x:Name="PointerOver">
          <VisualState.Setters>
            <Setter Target="Wash.Background" Value="#17FFFFFF"/>
          </VisualState.Setters>
        </VisualState>
        <VisualState x:Name="Pressed">
          <VisualState.Setters>
            <Setter Target="Wash.Background" Value="#24000000"/>
          </VisualState.Setters>
        </VisualState>
        <VisualState x:Name="Disabled">
          <VisualState.Setters>
            <Setter Target="Face.Opacity" Value="0.45"/>
          </VisualState.Setters>
        </VisualState>
      </VisualStateGroup>
    </VisualStateManager.VisualStateGroups>
    <Border x:Name="Wash" CornerRadius="8"/>
    <ContentPresenter Content="{TemplateBinding Content}"
                      ContentTemplate="{TemplateBinding ContentTemplate}"
                      Foreground="{TemplateBinding Foreground}"
                      Padding="{TemplateBinding Padding}"
                      HorizontalContentAlignment="Center"
                      VerticalContentAlignment="Center"/>
  </Grid>
</ControlTemplate>)")
                    .as<ControlTemplate>();
    const bool dark = sheet.RequestedTheme() == ElementTheme::Dark;
    const Windows::UI::Color white{255, 255, 255, 255};
    const Windows::UI::Color ink =
        dark ? white : Windows::UI::Color{255, 20, 23, 30};
    const auto make = [&](bool primary) {
      Style style(winrt::xaml_typename<Button>());
      auto set = [&](DependencyProperty const& prop, auto const& value) {
        Setter setter;
        setter.Property(prop);
        setter.Value(box_value(value));
        style.Setters().Append(setter);
      };
      const auto tint = kind == PromptKind::kDestructive
                            ? Windows::UI::Color{255, 196, 49, 46}
                            : Windows::UI::Color{255, 74, 87, 179};
      set(Control::TemplateProperty(), face);
      set(Control::BackgroundProperty(),
          primary ? Brush(tint, 1) : Brush(ink, 0.10));
      set(Control::ForegroundProperty(), Brush(primary ? white : ink, 1));
      set(Control::CornerRadiusProperty(), Radius(8));
      set(Control::PaddingProperty(), Thickness{8, 4, 8, 4});
      set(FrameworkElement::MinHeightProperty(), 32.0);
      return style;
    };
    sheet.PrimaryButtonStyle(make(true));
    const auto neutral = make(false);
    sheet.CloseButtonStyle(neutral);
    sheet.SecondaryButtonStyle(neutral);

    // WinUI styles the keyboard default separately. Apply the role colors
    // once the button template exists, before the first frame. Opened
    // fires after the entrance animation and would flash the system accent.
    if (sheet.IsLoaded())
      return;
    sheet.Loaded([](const Windows::Foundation::IInspectable& sender, auto&&) {
      const auto dialog = sender.as<ContentDialog>();
      const auto selected = dialog.DefaultButton();
      if (selected == ContentDialogButton::None)
        return;
      const bool primary = selected == ContentDialogButton::Primary;
      const bool cancel = selected == ContentDialogButton::Close;
      const auto label = primary  ? dialog.PrimaryButtonText()
                         : cancel ? dialog.CloseButtonText()
                                  : dialog.SecondaryButtonText();
      const auto style = primary  ? dialog.PrimaryButtonStyle()
                         : cancel ? dialog.CloseButtonStyle()
                                  : dialog.SecondaryButtonStyle();
      if (!style || label.empty())
        return;
      if (auto target = Action(dialog, label)) {
        for (const auto& item : style.Setters()) {
          const auto setter = item.as<Setter>();
          target.SetValue(setter.Property(), setter.Value());
        }
      }
    });
  }

  static Button Action(const DependencyObject& node, hstring const& label) {
    if (auto button = node.try_as<Button>();
        button && button.IsEnabled() &&
        button.Visibility() == Visibility::Visible &&
        unbox_value_or<hstring>(button.Content(), L"") == label)
      return button;
    for (int i = 0; i < VisualTreeHelper::GetChildrenCount(node); ++i) {
      if (auto match = Action(VisualTreeHelper::GetChild(node, i), label))
        return match;
    }
    return nullptr;
  }

  static void Shortcut(const Button& button,
                       const hstring& label,
                       const wchar_t* accelerator) {
    if (!button || label.empty())
      return;
    Name(button, label);
    Automation::AutomationProperties::SetAcceleratorKey(button, accelerator);
    StackPanel group;
    group.Orientation(Orientation::Horizontal);
    group.Spacing(6);
    TextBlock caption;
    caption.Text(label);
    caption.FontSize(13);
    caption.VerticalAlignment(VerticalAlignment::Center);
    group.Children().Append(caption);
    TextBlock hint;
    hint.FontSize(10);
    hint.Text(accelerator);
    Border chip;
    chip.Child(hint);
    chip.Padding({4, 1, 4, 1});
    chip.CornerRadius({4, 4, 4, 4});
    chip.VerticalAlignment(VerticalAlignment::Center);
    chip.Background(Brush({255, 127, 127, 127}, 0.21));
    group.Children().Append(chip);
    button.Content(group);
  }

  // Chromium owns a child HWND. Moving logical XAML focus alone can leave
  // the keyboard in the renderer even when the dialog appears focused.
  static void FocusOverlay(const ContentDialog& sheet,
                           TextBox field = nullptr,
                           HWND owner = nullptr) {
    sheet.Opened([weak = make_weak(sheet), owner,
                  input = field ? make_weak(field) : weak_ref<TextBox>{}](
                     auto&&, auto&&) {
      auto current = weak.get();
      if (!current)
        return;
      current.DispatcherQueue().TryEnqueue([weak, input, owner] {
        auto dialog = weak.get();
        if (!dialog || !dialog.IsLoaded() || !dialog.XamlRoot() ||
            (owner && GetForegroundWindow() != owner))
          return;
        auto primary = Action(dialog, dialog.PrimaryButtonText());
        auto cancel = Action(dialog, dialog.CloseButtonText());
        const auto target = dialog.DefaultButton() == ContentDialogButton::Close
                                ? cancel
                                : primary;
        if (!Windows::UI::ViewManagement::AccessibilitySettings()
                 .HighContrast() &&
            dialog.SecondaryButtonText().empty() &&
            dialog.PrimaryButtonText().size() < 14 &&
            dialog.CloseButtonText().size() < 14 &&
            dialog.XamlRoot().Size().Width > 440) {
          if (target == primary)
            Shortcut(primary, dialog.PrimaryButtonText(), L"Enter");
          Shortcut(cancel, dialog.CloseButtonText(), L"Esc");
        }
        const auto island = dialog.XamlRoot().ContentIsland();
        if (!island)
          return;
        auto focus =
            Microsoft::UI::Input::InputFocusController::GetForIsland(island);
        if (!focus || !focus.TrySetFocus())
          return;
        if (auto response = input.get()) {
          response.Focus(FocusState::Programmatic);
          response.SelectAll();
        } else if (target) {
          target.Focus(FocusState::Programmatic);
        }
      });
    });
  }

  // Existing native dialogs own their choice and lifetime. If decorative
  // resources are unavailable, keep the native dialog and its safe default.
  static void Decorate(ContentDialog const& sheet,
                       PromptKind kind = PromptKind::kNormal,
                       bool editor = false) {
    try {
      // A confirmation inside a live editor keeps its native title and
      // dimensions so that returning to the editor restores the same layout.
      if (!editor && sheet.IsLoaded())
        Actions(sheet, kind);
      else
        Apply(sheet, kind, editor);
    } catch (const hresult_error&) {
      // The dialog still has its original title and actions.
    }
  }

  static void Apply(ContentDialog const& sheet,
                    PromptKind kind = PromptKind::kNormal,
                    bool editor = false,
                    const wchar_t* origin = nullptr) {
    auto root = sheet.XamlRoot();
    if (root) {
      if (auto host = root.Content().try_as<FrameworkElement>())
        sheet.RequestedTheme(host.ActualTheme());
    }
    auto resources = sheet.Resources();
    resources.Insert(box_value(L"ContentDialogCornerRadius"),
                     box_value(CornerRadius{19, 19, 19, 19}));
    resources.Insert(box_value(L"ControlCornerRadius"),
                     box_value(CornerRadius{8, 8, 8, 8}));
    sheet.CornerRadius({19, 19, 19, 19});
    if (editor) {
      // An in-place confirmation can return to its original editor.
      sheet.PrimaryButtonStyle(nullptr);
      sheet.CloseButtonStyle(nullptr);
      sheet.SecondaryButtonStyle(nullptr);
      return;
    }
    const auto title = unbox_value_or<hstring>(sheet.Title(), L"");
    if (title.empty())
      return;
    Name(sheet, title);
    const bool contrast =
        Windows::UI::ViewManagement::AccessibilitySettings().HighContrast();
    if (!contrast) {
      const bool dark = sheet.RequestedTheme() == ElementTheme::Dark;
      const auto card = Brush(dark ? Windows::UI::Color{255, 23, 28, 38}
                                   : Windows::UI::Color{255, 250, 250, 252},
                              1);
      sheet.Background(card);
      resources.Insert(box_value(L"ContentDialogBackground"), card);
      resources.Insert(box_value(L"ContentDialogCommandSpaceBackground"), card);
      resources.Insert(box_value(L"ContentDialogSmokeFill"),
                       Brush({255, 0, 0, 0}, 0.42));
    }
    resources.Insert(box_value(L"ContentDialogMaxWidth"), box_value(408.0));
    resources.Insert(box_value(L"ContentDialogMinWidth"), box_value(280.0));
    resources.Insert(box_value(L"ContentDialogPadding"),
                     box_value(Thickness{24, 24, 24, 16}));
    Actions(sheet, kind);
    Grid header;
    ColumnDefinition icon, copy;
    icon.Width({1, GridUnitType::Auto});
    copy.Width({1, GridUnitType::Star});
    header.ColumnDefinitions().Append(icon);
    header.ColumnDefinitions().Append(copy);
    try {
      const auto path = ApplicationIconPath("ivory", true);
      if (!path.empty() && std::filesystem::is_regular_file(path)) {
        Image mark;
        mark.Width(34);
        mark.Height(34);
        mark.Margin({0, 0, 12, 0});
        mark.Source(Imaging::BitmapImage(Windows::Foundation::Uri(
            hstring(L"file:///") + path.generic_wstring().c_str())));
        header.Children().Append(mark);
      }
    } catch (...) {
      // Missing optional artwork must never prevent a decision.
    }
    StackPanel labels;
    labels.VerticalAlignment(VerticalAlignment::Center);
    if (origin && *origin) {
      auto site = Text(origin);
      if (kind != PromptKind::kFormSave) {
        site.TextWrapping(TextWrapping::NoWrap);
        site.TextTrimming(TextTrimming::CharacterEllipsis);
      }
      site.FlowDirection(FlowDirection::LeftToRight);
      ToolTipService::SetToolTip(site, box_value(hstring(origin)));
      labels.Children().Append(site);
    }
    TextBlock heading;
    heading.Text(title);
    heading.FontSize(18);
    heading.FontWeight({600});
    heading.TextWrapping(TextWrapping::Wrap);
    Automation::AutomationProperties::SetHeadingLevel(
        heading, Automation::Peers::AutomationHeadingLevel::Level1);
    labels.Children().Append(heading);
    Grid::SetColumn(labels, 1);
    header.Children().Append(labels);
    sheet.Title(header);
  }
};
}  // namespace aven::winui
#endif

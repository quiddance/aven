#ifndef AVEN_WINDOWS_WINUI_LIBRARY_SEARCH_FIELD_H_
#define AVEN_WINDOWS_WINUI_LIBRARY_SEARCH_FIELD_H_

#include <winrt/Microsoft.UI.Xaml.Automation.Peers.h>

#include "SidebarStyle.h"

namespace aven::winui {

// The host owns its query and composition policy. The field owns the native
// editor and its adornments, including when the query is set by the host.
class LibrarySearchField {
 public:
  explicit LibrarySearchField(const SidebarStyle& style)
      : clear(style.MakeButton(L"Clear Search", true)) {
    root.ColumnDefinitions().Append(ColumnDefinition());
    input.FontSize(14);
    input.FontWeight(Windows::UI::Text::FontWeight{500});
    input.MinWidth(0);
    input.MinHeight(42);
    input.CornerRadius(Radius(13));
    input.Padding({39, 10, 13, 10});
    input.Background(style.library_search());
    input.Foreground(style.primary());
    input.BorderBrush(style.clear());
    for (const auto* key :
         {L"TextControlBackgroundPointerOver", L"TextControlBackgroundFocused"})
      input.Resources().Insert(box_value(key), style.library_search());
    for (const auto* key : {L"TextControlPlaceholderForeground",
                            L"TextControlPlaceholderForegroundPointerOver",
                            L"TextControlPlaceholderForegroundFocused"})
      input.Resources().Insert(box_value(key), style.secondary());
    root.Children().Append(input);

    auto icon = NamedGlyph(L"magnifyingglass", 16);
    icon.Foreground(style.secondary());
    icon.HorizontalAlignment(HorizontalAlignment::Left);
    icon.VerticalAlignment(VerticalAlignment::Center);
    icon.Margin({13, 0, 0, 0});
    icon.IsHitTestVisible(false);
    Automation::AutomationProperties::SetAccessibilityView(
        icon, Automation::Peers::AccessibilityView::Raw);
    root.Children().Append(icon);

    clear.Content(NamedGlyph(L"xmark.circle.fill", 16));
    clear.Width(28);
    clear.Height(28);
    clear.CornerRadius(Radius(14));
    clear.Margin({0, 0, 7, 0});
    clear.HorizontalAlignment(HorizontalAlignment::Right);
    clear.VerticalAlignment(VerticalAlignment::Center);
    clear.Visibility(Visibility::Collapsed);
    root.Children().Append(clear);
    clear.Click([field = make_weak(input)](auto&&, auto&&) {
      const auto editor = field.get();
      if (editor && editor.IsLoaded() && editor.IsEnabled() &&
          !editor.Text().empty() && editor.Focus(FocusState::Programmatic))
        editor.Text(L"");
    });
    input.Loaded([field = make_weak(input)](auto&&, auto&&) {
      if (const auto editor = field.get())
        HideInputClearButton(editor);
    });
    input.TextChanged([action = make_weak(clear)](auto&& sender, auto&&) {
      const auto editor = sender.template as<TextBox>();
      if (const auto button = action.get()) {
        const bool empty = editor.Text().empty();
        const auto visibility =
            empty ? Visibility::Collapsed : Visibility::Visible;
        if (button.Visibility() != visibility) {
          editor.Padding({39, 10, empty ? 13. : 39., 10});
          button.Visibility(visibility);
        }
      }
    });
  }

  void Prompt(const hstring& label) const {
    Name(input, label);
    input.PlaceholderText(label + L"…");
  }

  Grid root;
  TextBox input;
  Button clear;
};

}  // namespace aven::winui

#endif  // AVEN_WINDOWS_WINUI_LIBRARY_SEARCH_FIELD_H_

#ifndef AVEN_WINDOWS_WINUI_PAGE_FIND_BAR_H_
#define AVEN_WINDOWS_WINUI_PAGE_FIND_BAR_H_

#include <algorithm>
#include <functional>

#include <winrt/Microsoft.UI.Xaml.Controls.Primitives.h>
#include <winrt/Microsoft.UI.Xaml.Input.h>
#include <winrt/Windows.System.h>

#include "SidebarStyle.h"
#include "TitleBar.h"

namespace aven::winui {

class PageFindBar {
 public:
  using Search = std::function<void(const wchar_t*, bool, bool)>;
  using Dismiss = std::function<void()>;

  PageFindBar(const SidebarStyle& style, Search search, Dismiss dismiss)
      : search_(std::move(search)), dismiss_(std::move(dismiss)) {
    using Microsoft::UI::Xaml::Input::KeyRoutedEventArgs;
    using Windows::System::VirtualKey;
    panel_.CornerRadius(Radius(12));
    panel_.BorderThickness({0.5, 0.5, 0.5, 0.5});
    panel_.BorderBrush(style.address());
    panel_.Shadow(ThemeShadow());
    panel_.Translation({0, 0, 16});
    Name(panel_, L"Find in page controls");

    row_.Padding({12, 8, 12, 8});
    row_.ColumnSpacing(9);
    for (int index = 0; index < 6; ++index) {
      ColumnDefinition column;
      if (index != 1)
        column.Width({0, GridUnitType::Auto});
      row_.ColumnDefinitions().Append(column);
    }
    auto icon = Glyph(L"\uE721", 14);
    icon.Foreground(style.secondary());
    Automation::AutomationProperties::SetAccessibilityView(
        icon, Automation::Peers::AccessibilityView::Raw);
    row_.Children().Append(icon);
    input_.PlaceholderText(L"Find in page");
    Name(input_, L"Find in page");
    input_.FontSize(13);
    input_.Padding({8, 4, 8, 4});
    input_.MinHeight(28);
    input_.MinWidth(24);
    input_.BorderThickness({0, 0, 0, 0});
    input_.Background(style.clear());
    input_.Foreground(style.primary());
    input_.UseSystemFocusVisuals(false);
    for (const auto* resource :
         {L"TextControlBackgroundPointerOver", L"TextControlBackgroundFocused",
          L"TextControlBorderBrush", L"TextControlBorderBrushPointerOver",
          L"TextControlBorderBrushFocused", L"TextControlElevationBorderBrush",
          L"TextControlElevationBorderFocusedBrush"}) {
      input_.Resources().Insert(box_value(resource), style.clear());
    }
    for (const auto* resource : {L"TextControlPlaceholderForeground",
                                 L"TextControlPlaceholderForegroundPointerOver",
                                 L"TextControlPlaceholderForegroundFocused"}) {
      input_.Resources().Insert(box_value(resource), style.secondary());
    }
    input_frame_.CornerRadius(Radius(6));
    input_frame_.BorderThickness({1, 1, 1, 1});
    input_frame_.BorderBrush(style.clear());
    input_frame_.Background(style.address());
    input_.GotFocus([frame = make_weak(input_frame_),
                     focus = style.secondary()](auto&&, auto&&) {
      if (const auto border = frame.get())
        border.BorderBrush(focus);
    });
    input_.LostFocus([frame = make_weak(input_frame_), clear = style.clear()](
                         auto&&, auto&&) {
      if (const auto border = frame.get())
        border.BorderBrush(clear);
    });
    input_.VerticalAlignment(VerticalAlignment::Center);
    input_.TextChanged([this](auto&&, auto&&) {
      ResetCount();
      Submit(true, false);
    });
    input_.TextCompositionStarted(
        [this](auto&&, auto&&) { composing_ = true; });
    input_.TextCompositionEnded([this](auto&&, auto&&) { composing_ = false; });
    input_.PreviewKeyDown([this](auto&&, const KeyRoutedEventArgs& args) {
      if (composing_)
        return;
      if (args.Key() == VirtualKey::Escape) {
        dismiss_();
      } else if ((GetKeyState(VK_CONTROL) & 0x8000) != 0 &&
                 args.Key() == VirtualKey::F) {
        input_.SelectAll();
      } else if (args.Key() == VirtualKey::Enter) {
        Submit(!(GetKeyState(VK_SHIFT) & 0x8000), true);
      } else if ((GetKeyState(VK_CONTROL) & 0x8000) != 0 &&
                 args.Key() == VirtualKey::G) {
        Submit(!(GetKeyState(VK_SHIFT) & 0x8000), true);
      } else {
        return;
      }
      args.Handled(true);
    });
    input_frame_.Child(input_);
    Grid::SetColumn(input_frame_, 1);
    row_.Children().Append(input_frame_);
    count_.FontFamily(FontFamily(L"Consolas"));
    count_.FontSize(11);
    count_.Foreground(style.secondary());
    count_.VerticalAlignment(VerticalAlignment::Center);
    Grid::SetColumn(count_, 2);
    row_.Children().Append(count_);
    previous_ = ButtonFor(style, L"Find Previous", L"\uE70E");
    previous_.Click([this](auto&&, auto&&) { Submit(false, true); });
    Grid::SetColumn(previous_, 3);
    row_.Children().Append(previous_);
    next_ = ButtonFor(style, L"Find Next", L"\uE70D");
    next_.Click([this](auto&&, auto&&) { Submit(true, true); });
    Grid::SetColumn(next_, 4);
    row_.Children().Append(next_);
    auto close = ButtonFor(style, L"Close Find", L"\uE711");
    close.Click([this](auto&&, auto&&) { dismiss_(); });
    Grid::SetColumn(close, 5);
    row_.Children().Append(close);
    panel_.Child(row_);
    popup_.ShouldConstrainToRootBounds(false);
    popup_.IsLightDismissEnabled(false);
    popup_.Child(panel_);
    ResetCount();
  }

  ~PageFindBar() { Hide(); }

  void SetShortcutHints(const BrowserTitleBar& shortcuts) {
    Automation::AutomationProperties::SetAcceleratorKey(
        input_, shortcuts.ShortcutLabel("find"));
    shortcuts.SetButtonHint(previous_, L"Find Previous", "findPrevious");
    shortcuts.SetButtonHint(next_, L"Find Next", "findNext");
  }

  bool composing() const { return composing_; }

  bool OwnsPopup(const UIElement& child) const {
    return popup_.IsOpen() && child == panel_;
  }
  bool RestoreRecentFocus() {
    if (!popup_.IsOpen() || composing_ || !input_.IsLoaded())
      return false;
    return input_.Focus(FocusState::Programmatic);
  }
  void BlockForRecentTabs(bool blocked) {
    panel_.IsHitTestVisible(!blocked);
    Automation::AutomationProperties::SetAccessibilityView(
        panel_, blocked ? Automation::Peers::AccessibilityView::Raw
                        : Automation::Peers::AccessibilityView::Content);
  }

  void ApplyTheme(Windows::UI::Color color) { panel_.Background(Brush(color)); }

  void Layout(double page_left, double page_right, double window_height) {
    const double width = std::clamp(page_right - page_left - 24, 144.0, 360.0);
    panel_.Width(width);
    row_.ColumnSpacing(width < 250 ? 4 : 9);
    row_.Padding(width < 250 ? Thickness{6, 8, 6, 8} : Thickness{12, 8, 12, 8});
    count_.MaxWidth(width < 250 ? 40 : 96);
    count_.TextTrimming(TextTrimming::CharacterEllipsis);
    popup_.HorizontalOffset(std::max(page_left, page_right - width - 12));
    popup_.VerticalOffset(std::min(52.0, window_height));
  }

  bool Show(const XamlRoot& xaml_root, bool focus) {
    if (!xaml_root)
      return false;
    if (!popup_.IsOpen()) {
      popup_.XamlRoot(xaml_root);
      popup_.IsOpen(true);
      if (popup_.IsConstrainedToRootBounds()) {
        popup_.IsOpen(false);
        return false;
      }
      ResetCount();
    }
    if (focus) {
      input_.Focus(FocusState::Programmatic);
      input_.SelectAll();
    }
    return true;
  }

  void Hide() {
    composing_ = false;
    if (popup_.IsOpen())
      popup_.IsOpen(false);
  }

  void UpdateCount(int total, int active) {
    const bool has_query = !input_.Text().empty();
    count_.Visibility(has_query ? Visibility::Visible : Visibility::Collapsed);
    previous_.IsEnabled(has_query);
    next_.IsEnabled(has_query);
    count_.Text(std::to_wstring(active) + L" of " + std::to_wstring(total));
  }

 private:
  static Button ButtonFor(const SidebarStyle& style,
                          const wchar_t* name,
                          const wchar_t* glyph) {
    auto button = style.MakeButton(name, true);
    button.Width(24);
    button.Height(24);
    button.Content(Glyph(glyph, 12));
    return button;
  }

  void ResetCount() { UpdateCount(0, 0); }

  void Submit(bool forward, bool next) {
    if (popup_.IsOpen())
      search_(input_.Text().c_str(), forward, next);
  }

  Search search_;
  Dismiss dismiss_;
  Microsoft::UI::Xaml::Controls::Primitives::Popup popup_;
  Border panel_;
  Grid row_;
  Border input_frame_;
  TextBox input_;
  TextBlock count_;
  Button previous_{nullptr}, next_{nullptr};
  bool composing_ = false;
};

}  // namespace aven::winui

#endif  // AVEN_WINDOWS_WINUI_PAGE_FIND_BAR_H_

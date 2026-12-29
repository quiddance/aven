#ifndef AVEN_WINDOWS_WINUI_COMMAND_BAR_H_
#define AVEN_WINDOWS_WINUI_COMMAND_BAR_H_

#include <chrono>
#include <cmath>
#include <cstdint>
#include <functional>
#include <map>
#include <memory>
#include <optional>
#include <string>
#include <utility>
#include <vector>

#include <winrt/Microsoft.UI.Input.h>
#include <winrt/Microsoft.UI.Xaml.Controls.Primitives.h>
#include <winrt/Microsoft.UI.Xaml.Input.h>
#include <winrt/Microsoft.UI.Xaml.Media.Animation.h>
#include <winrt/Microsoft.UI.Xaml.Media.h>
#include <winrt/Windows.System.h>
#include <winrt/Windows.UI.Text.h>

#include "../chromium/ui_bridge.h"
#include "../../desktop/chromium/prepared_close.h"
#include "../chromium/command_presentation_bridge.h"
#include "CommandScrim.h"
#include "EmptySearch.h"
#include "SidebarIcons.h"
#include "SidebarMotion.h"
#include "SidebarStyle.h"

namespace aven::winui {

class CommandBar {
 public:
  CommandBar(const UiCallbacks& callbacks,
             const SidebarStyle& style,
             std::function<void(bool, bool)> visibility_changed,
             HWND owner,
             bool private_mode = false)
      : callbacks_(callbacks),
        private_mode_(private_mode),
        visibility_changed_(std::move(visibility_changed)),
        style_(style),
        native_scrim_(owner, this, [](void* context) {
          static_cast<CommandBar*>(context)->Dismiss();
        }) {
    using namespace Microsoft::UI::Xaml::Input;
    using Windows::System::VirtualKey;

    root_.Visibility(Visibility::Collapsed);
    root_.TabFocusNavigation(KeyboardNavigationMode::Cycle);
    const auto pointer_lifetime = std::weak_ptr<int>(lifetime_);
    const auto remember_mouse_position =
        [this, pointer_lifetime](auto&&, const PointerRoutedEventArgs& args) {
          if (pointer_lifetime.expired() ||
              args.Pointer().PointerDeviceType() !=
                  Microsoft::UI::Input::PointerDeviceType::Mouse)
            return;
          mouse_position_ = ReadMouseEventPosition(args);
          opening_mouse_position_.reset();
        };
    // This observer runs after child handlers and only remembers coordinates,
    // including movements consumed by the native text field.
    root_.AddHandler(UIElement::PointerMovedEvent(),
                     box_value(PointerEventHandler(remember_mouse_position)),
                     true);
    root_.AddHandler(
        UIElement::PointerExitedEvent(),
        box_value(PointerEventHandler(
            [this, pointer_lifetime, remember_mouse_position](
                auto&& sender, const PointerRoutedEventArgs& args) {
              if (pointer_lifetime.expired() ||
                  args.Pointer().PointerDeviceType() !=
                      Microsoft::UI::Input::PointerDeviceType::Mouse)
                return;
              const auto point = ReadMouseEventPosition(args, root_);
              if (!point)
                return;
              // Ignore child exits inside the root: recording them before the
              // next row's move would consume a genuine incoming delta.
              if (point->X < 0 || point->Y < 0 ||
                  point->X >= root_.ActualWidth() ||
                  point->Y >= root_.ActualHeight())
                remember_mouse_position(sender, args);
            })),
        true);
    host_.Children().Append(root_);
    if (owner) {
      try {
        using Microsoft::UI::Xaml::Controls::Primitives::Popup;
        popup_ = Popup();
        popup_.ShouldConstrainToRootBounds(false);
        popup_.IsLightDismissEnabled(false);
      } catch (const hresult_error&) {
        popup_ = nullptr;
      }
    }
    scrim_.Background(
        Brush({255, 0, 0, 0}, appearance::kCommandBarScrimOpacity));
    scrim_.PointerPressed(
        [](auto&&, const PointerRoutedEventArgs& args) { args.Handled(true); });
    scrim_.PointerReleased([this](auto&&, const PointerRoutedEventArgs& args) {
      args.Handled(true);
      Dismiss();
    });
    root_.Children().Append(scrim_);
    split_preview_layer_.IsHitTestVisible(false);
    Automation::AutomationProperties::SetAccessibilityView(
        split_preview_layer_, Automation::Peers::AccessibilityView::Raw);
    split_preview_.Background(style.row_hover());
    split_preview_.BorderBrush(style.divider());
    split_preview_.BorderThickness({1, 1, 1, 1});
    split_preview_.CornerRadius(Radius(10));
    TextBlock split_label;
    split_label.Text(L"Add a Tab");
    split_label.Foreground(style.secondary());
    split_label.HorizontalAlignment(HorizontalAlignment::Center);
    split_label.VerticalAlignment(VerticalAlignment::Center);
    split_preview_.Child(split_label);
    split_preview_.Visibility(Visibility::Collapsed);
    split_preview_layer_.Children().Append(split_preview_);
    root_.Children().Append(split_preview_layer_);
    panel_.HorizontalAlignment(HorizontalAlignment::Center);
    panel_.VerticalAlignment(VerticalAlignment::Top);
    panel_.CornerRadius(Radius(appearance::kCommandBarCornerRadius));
    panel_.BorderBrush(panel_border_);
    panel_.BorderThickness({0.5, 0.5, 0.5, 0.5});
    panel_.Shadow(ThemeShadow());
    panel_.Translation({0, 0, 28});
    panel_.RenderTransform(offset_);
    Name(panel_, L"Command bar");
    root_.Children().Append(panel_);

    StackPanel fields;
    panel_.Child(fields);
    auto& entry = entry_;
    entry.Height(appearance::kCommandBarInputHeight);
    entry.Padding({10, 0, 10, 0});
    entry.ColumnSpacing(10);
    ColumnDefinition icon_column;
    icon_column.Width({0, GridUnitType::Auto});
    entry.ColumnDefinitions().Append(icon_column);
    entry.ColumnDefinitions().Append(ColumnDefinition());
    search_ = Glyph(L"\uE721", 17);
    search_.Foreground(style.secondary());
    search_.Margin({6, 0, 0, 0});
    search_.HorizontalAlignment(HorizontalAlignment::Left);
    leading_.Children().Append(search_);
    entry.Children().Append(leading_);
    input_.PlaceholderText(L"Search or Enter URL…");
    Name(input_, L"Search or Enter URL");
    input_.FontSize(19);
    // Placeholder and entered text can differ by a pixel in intrinsic height.
    // Keep the edit box anchored to the fixed entry row through both states.
    input_.MinHeight(appearance::kCommandBarRowHeight);
    input_.VerticalAlignment(VerticalAlignment::Center);
    input_.Padding({0, 8, 4, 8});
    input_.CornerRadius(Radius(0));
    input_.BorderThickness({0, 0, 0, 0});
    input_.Background(style.clear());
    input_.Foreground(style.primary());
    input_.UseSystemFocusVisuals(false);
    for (const auto* resource : {L"TextControlBackgroundPointerOver",
                                 L"TextControlBackgroundFocused"}) {
      input_.Resources().Insert(box_value(resource), style.clear());
    }
    for (const auto* resource :
         {L"TextControlBorderBrush", L"TextControlBorderBrushPointerOver",
          L"TextControlBorderBrushFocused", L"TextControlElevationBorderBrush",
          L"TextControlElevationBorderFocusedBrush"}) {
      input_.Resources().Insert(box_value(resource), style.clear());
    }
    for (const auto* resource : {L"TextControlPlaceholderForeground",
                                 L"TextControlPlaceholderForegroundPointerOver",
                                 L"TextControlPlaceholderForegroundFocused"}) {
      input_.Resources().Insert(box_value(resource), style.secondary());
    }
    input_.TextChanging([this, pointer_lifetime](auto&&, auto&&) {
      if (!pointer_lifetime.expired() && presented_ && !Query().empty())
        ClearFrequent();
    });
    // A final programmatic edit may post TextChanged after the window closes.
    input_.TextChanged([this, pointer_lifetime](auto&&, auto&&) {
      if (pointer_lifetime.expired() || !presented_)
        return;
      EditorChanged();
    });
    input_.Loaded([field = make_weak(input_)](auto&&, auto&&) {
      if (const auto input = field.get())
        HideInputClearButton(input);
    });
    input_.TextCompositionStarted([this, pointer_lifetime](auto&&, auto&&) {
      if (pointer_lifetime.expired() || !presented_)
        return;
      composing_ = true;
      ClearFrequent();
    });
    input_.TextCompositionEnded([this, pointer_lifetime](auto&&, auto&&) {
      if (pointer_lifetime.expired() || !presented_)
        return;
      FinishComposition();
    });
    input_.PreviewKeyUp([this](auto&&, const KeyRoutedEventArgs& args) {
      // XAML may route Alt-up before an already queued pointer press.
      // Remember the release, not a delay during which Alt stays active.
      const bool alt = std::exchange(alt_down_, false);
      released_alt_.reset();
      if (alt && !composing_ && args.OriginalKey() == VirtualKey::Menu)
        released_alt_ = AltRelease{GetMessageTime(), CounterMicros()};
    });
    input_.PreviewKeyDown([this](auto&&, const KeyRoutedEventArgs& args) {
      released_alt_.reset();
      alt_down_ = !composing_ && args.OriginalKey() == VirtualKey::Menu &&
                  SplitModifier();
      if (composing_)
        return;
      if ((GetKeyState(VK_CONTROL) & 0x8000) &&
          !((GetKeyState(VK_MENU) | GetKeyState(VK_SHIFT) |
             GetKeyState(VK_LWIN) | GetKeyState(VK_RWIN)) &
            0x8000) &&
          FrequentKey(args.Key(), args.KeyStatus().WasKeyDown)) {
        args.Handled(true);
        return;
      }
      if (covers_page() && (GetKeyState(VK_CONTROL) & 0x8000) != 0 &&
          (GetKeyState(VK_MENU) & 0x8000) == 0 &&
          (GetKeyState(VK_SHIFT) & 0x8000) == 0) {
        switch (args.Key()) {
          case VirtualKey::W:
            Dismiss();
            args.Handled(true);
            return;
          case VirtualKey::T:
          case VirtualKey::L:
            callbacks_.action(callbacks_.context,
                              args.Key() == VirtualKey::T ? Action::kNewTab
                                                          : Action::kLocation,
                              0);
            args.Handled(true);
            return;
          case VirtualKey::F:
            if (callbacks_.find) {
              callbacks_.action(callbacks_.context, Action::kFind, 0);
              args.Handled(true);
              return;
            }
            break;
          default:
            break;
        }
      }
      // Leave modified caret and selection movement to the native editor.
      const bool modified = ((GetKeyState(VK_SHIFT) | GetKeyState(VK_CONTROL) |
                              GetKeyState(VK_MENU) | GetKeyState(VK_LWIN) |
                              GetKeyState(VK_RWIN)) &
                             0x8000) != 0;
      switch (args.Key()) {
        case VirtualKey::Escape:
          Dismiss();
          break;
        case VirtualKey::Enter:
          if (args.KeyStatus().WasKeyDown)
            break;
          Submit({}, false, {}, {}, SplitModifier());
          break;
        case VirtualKey::Up:
        case VirtualKey::Down:
          if (modified)
            return;
          Resolve(args.Key() == VirtualKey::Up ? -1 : 1);
          break;
        case VirtualKey::Right:
        case VirtualKey::Tab: {
          const bool tab = args.Key() == VirtualKey::Tab;
          if (modified)
            return;
          if (!AcceptCompletion(tab) && (!tab || !Submit({}, true)))
            return;
          break;
        }
        case VirtualKey::Back:
          if (!input_.Text().empty() || provider_.Text().empty())
            return;
          Resolve(0, true);
          break;
        default:
          return;
      }
      args.Handled(true);
    });
    provider_badge_.CornerRadius(Radius(8));
    provider_badge_.Padding({10, 8, 10, 8});
    provider_badge_.Background(provider_fill_);
    provider_badge_.VerticalAlignment(VerticalAlignment::Center);
    provider_badge_.Visibility(Visibility::Collapsed);
    Grid provider_contents;
    ColumnDefinition provider_icon_column;
    provider_icon_column.Width({0, GridUnitType::Auto});
    provider_contents.ColumnDefinitions().Append(provider_icon_column);
    provider_contents.ColumnDefinitions().Append(ColumnDefinition());
    ColumnDefinition provider_remove_column;
    provider_remove_column.Width({0, GridUnitType::Auto});
    provider_contents.ColumnDefinitions().Append(provider_remove_column);
    provider_icon_slot_.Width(16);
    provider_icon_slot_.Height(16);
    provider_icon_slot_.Visibility(Visibility::Collapsed);
    provider_contents.Children().Append(provider_icon_slot_);
    provider_.VerticalAlignment(VerticalAlignment::Center);
    provider_.FontSize(13);
    provider_.FontWeight(Windows::UI::Text::FontWeights::SemiBold());
    provider_.Foreground(provider_foreground_);
    provider_.TextTrimming(TextTrimming::CharacterEllipsis);
    Grid::SetColumn(provider_, 1);
    provider_contents.Children().Append(provider_);
    provider_remove_ = style.MakeButton(L"Remove provider", true);
    provider_remove_.Width(24);
    provider_remove_.Height(24);
    provider_remove_.Margin({6, 0, 0, 0});
    auto remove_mark = Glyph(L"\uE711", 9);
    remove_mark.Foreground(provider_foreground_);
    provider_remove_.Content(remove_mark);
    Grid::SetColumn(provider_remove_, 2);
    provider_remove_.Click([this](auto&&, auto&&) {
      if (!presented_ || composing_)
        return;
      const auto lifetime = std::weak_ptr<int>(lifetime_);
      const auto generation = presentation_generation_;
      const auto binding = binding_generation_;
      const auto query = input_.Text();
      const auto start = input_.SelectionStart();
      const auto length = input_.SelectionLength();
      Resolve(0, true);
      if (!lifetime.expired() && presentation_generation_ == generation &&
          binding_generation_ == binding && presented_ && !composing_ &&
          input_.Text() == query) {
        input_.Focus(FocusState::Programmatic);
        if (!lifetime.expired() && presentation_generation_ == generation &&
            binding_generation_ == binding && presented_ &&
            input_.Text() == query)
          input_.Select(start, length);
      }
    });
    provider_contents.Children().Append(provider_remove_);
    provider_badge_.Child(provider_contents);
    leading_.Children().Append(provider_badge_);
    Grid::SetColumn(input_, 1);
    entry.Children().Append(input_);
    ColumnDefinition shortcut_column;
    shortcut_column.Width({0, GridUnitType::Auto});
    entry.ColumnDefinitions().Append(shortcut_column);
    split_hint_.Text(L"Alt+Enter  Add to Split");
    Name(split_hint_, L"Alt Enter: Add to Split View");
    split_hint_.FontSize(12);
    split_hint_.Margin({0, 0, 6, 0});
    split_hint_.VerticalAlignment(VerticalAlignment::Center);
    split_hint_.Foreground(style.secondary());
    split_hint_.Visibility(Visibility::Collapsed);
    Grid::SetColumn(split_hint_, 2);
    entry.Children().Append(split_hint_);
    split_warning_.FontSize(12);
    split_warning_.Foreground(style.secondary());
    split_warning_.VerticalAlignment(VerticalAlignment::Center);
    Automation::AutomationProperties::SetLiveSetting(
        split_warning_, Automation::Peers::AutomationLiveSetting::Polite);
    split_notice_.Height(appearance::kCommandBarRowHeight);
    split_notice_.Orientation(Orientation::Horizontal);
    split_notice_.Spacing(8);
    split_notice_.Margin({12, 0, 12, 0});
    const auto warning = NamedGlyph(L"exclamationmark.triangle", 15);
    warning.Foreground(style.secondary());
    split_notice_.Children().Append(warning);
    split_notice_.Children().Append(split_warning_);
    fields.Children().Append(entry);

    auto& divider = divider_;
    divider.Height(0.5);
    divider.Background(style.divider());
    fields.Children().Append(divider);
    frequent_.ColumnSpacing(6);
    frequent_.Margin({8, 8, 8, 0});
    frequent_.Height(52);
    frequent_.Visibility(Visibility::Collapsed);
    fields.Children().Append(frequent_);

    auto& results = results_;
    const double padding = appearance::kCommandBarResultsPadding;
    results.Padding({padding, padding, padding, padding});
    hint_.Text(L"Enter a web address or search.");
    hint_.FontSize(12);
    hint_.Height(appearance::kCommandBarRowHeight);
    hint_.Margin({14, 0, 14, 0});
    hint_.VerticalAlignment(VerticalAlignment::Center);
    hint_.Foreground(style.secondary());
    results.Children().Append(hint_);
    empty_ranked_hint_.FontSize(12);
    empty_ranked_hint_.Height(appearance::kCommandBarRowHeight);
    empty_ranked_hint_.Margin({14, 0, 14, 0});
    empty_ranked_hint_.Foreground(style.secondary());
    empty_ranked_hint_.VerticalAlignment(VerticalAlignment::Center);
    history_hint_.Text(L"Browsing history is temporarily unavailable.");
    history_hint_.FontSize(11);
    history_hint_.Height(appearance::kCommandBarRowHeight);
    history_hint_.Margin({8, 0, 8, 0});
    history_hint_.Foreground(style.secondary());
    history_hint_.VerticalAlignment(VerticalAlignment::Center);

    result_ = style.MakeButton(L"Open URL");
    result_.Height(appearance::kCommandBarRowHeight);
    result_.HorizontalAlignment(HorizontalAlignment::Stretch);
    result_.HorizontalContentAlignment(HorizontalAlignment::Stretch);
    result_.Padding({12, 0, 12, 0});
    result_.CornerRadius(Radius(8));
    ToolTipService::SetToolTip(result_, nullptr);
    result_.Background(style.result());
    result_.Click([this](auto&&, auto&&) {
      Submit({}, false, {}, {}, SplitModifier());
    });
    Grid row;
    ColumnDefinition mark;
    mark.Width({32, GridUnitType::Pixel});
    row.ColumnDefinitions().Append(mark);
    row.ColumnDefinitions().Append(ColumnDefinition());
    for (int i = 0; i < 2; ++i) {
      ColumnDefinition trailing;
      trailing.Width({0, GridUnitType::Auto});
      row.ColumnDefinitions().Append(trailing);
    }
    result_glyph_ = Glyph(L"\uE774");
    result_glyph_.Foreground(style.secondary());
    result_glyph_.HorizontalAlignment(HorizontalAlignment::Left);
    result_glyph_.VerticalAlignment(VerticalAlignment::Center);
    row.Children().Append(result_glyph_);
    query_.TextTrimming(TextTrimming::CharacterEllipsis);
    query_.FontSize(13);
    query_.VerticalAlignment(VerticalAlignment::Center);
    Grid::SetColumn(query_, 1);
    row.Children().Append(query_);
    action_.FontSize(11);
    action_.VerticalAlignment(VerticalAlignment::Center);
    action_.Margin({12, 0, 12, 0});
    action_.Foreground(style.secondary());
    Grid::SetColumn(action_, 2);
    row.Children().Append(action_);
    auto enter = Glyph(L"\uE751", 10);
    enter.Foreground(style.secondary());
    Grid::SetColumn(enter, 3);
    row.Children().Append(enter);
    result_.Content(row);
    results.Children().Append(result_);
    ranked_.Spacing(appearance::kCommandBarRowSpacing);
    ranked_scroll_.Content(ranked_);
    ranked_scroll_.HorizontalScrollBarVisibility(ScrollBarVisibility::Disabled);
    ranked_scroll_.VerticalScrollBarVisibility(ScrollBarVisibility::Auto);
    ranked_scroll_.Visibility(Visibility::Collapsed);
    results.Children().Append(ranked_scroll_);
    fields.Children().Append(results);
  }

  ~CommandBar() {
    lifetime_.reset();
    Close();
  }

  bool SetApplicationQuit(PreparedCloseKey key, bool pending) {
    if (!key || (quit_key_ && quit_key_ != key) || (pending && composing_))
      return false;
    if (pending) {
      if (quit_key_)
        return true;
      if (presented_)
        SettleOpening();
      else
        StopTransition();
      quit_key_ = key;
      quit_root_visibility_ = root_.Visibility();
      quit_popup_visible_ = popup_ && popup_.IsOpen();
      input_.IsReadOnly(true);
      CancelPopupFocus();
      if (quit_popup_visible_)
        popup_.IsOpen(false);
      native_scrim_.CloseAfterInput();
      root_.Visibility(Visibility::Collapsed);
    } else if (quit_key_) {
      quit_key_ = {};
      input_.IsReadOnly(false);
      root_.Visibility(quit_root_visibility_);
      if (presented_ && quit_popup_visible_)
        ShowPopup();
      quit_popup_visible_ = false;
    }
    return true;
  }

  void Close() {
    ++presentation_generation_;
    ++binding_generation_;
    presentation_callbacks_ = {};
    presentation_ticket_ = 0;
    ClearFrequent();
    icons_.Clear();
    controls_.clear();
    CancelPendingInlineFocus();
    CancelPopupFocus();
    StopTransition();
    if (popup_ && popup_.IsOpen())
      popup_.IsOpen(false);
    native_scrim_.Close();
  }

  Grid Root() const { return host_; }
  bool presented() const { return presented_; }
  bool composing() const { return composing_; }
  bool empty_search() const { return presented_ && empty_search_; }
  bool from_empty_page() const { return empty_search_; }

  void StyleEmptySearch(const Button& button) const {
    button.Background(panel_.Background());
    button.BorderBrush(panel_border_);
    button.Resources().Insert(box_value(L"ButtonBackgroundPointerOver"),
                              panel_.Background());
    button.Resources().Insert(box_value(L"ButtonBorderBrushPointerOver"),
                              panel_border_);
  }

  void PlaceEmptySearch(EmptySearchLayout field) {
    empty_field_ = field;
    if (empty_search())
      Resize(window_width_, window_height_);
  }

  bool covers_page() const {
    return popup_ && popup_.IsOpen() && !popup_.IsConstrainedToRootBounds();
  }

  bool OwnsPopup(const UIElement& child) const {
    return covers_page() && child == root_;
  }

  bool BindPresentation(const CommandPresentationCallbacks& callbacks) {
    const bool empty =
        !callbacks.query && !callbacks.hover && !callbacks.submit;
    if (!empty && (!callbacks.query || !callbacks.hover || !callbacks.submit))
      return false;
    ++binding_generation_;
    presentation_callbacks_ = callbacks;
    if (preview_draft_)
      WriteEditor(*preview_draft_, false);
    ClearCompletion();
    presentation_ticket_ = 0;
    ClearFrequent();
    icons_.Clear();
    controls_.clear();
    ranked_.Children().Clear();
    provider_image_ = {};
    provider_icon_slot_.Children().Clear();
    provider_color_.reset();
    provider_.Text(L"");
    UpdateInputPlaceholder();
    if (presented_)
      Resolve();
    return true;
  }

  bool TryFrequentShortcut(uint64_t ticket, uint32_t key, bool repeat) {
    return ticket == presentation_ticket_ &&
           FrequentKey(static_cast<Windows::System::VirtualKey>(key), repeat);
  }

  void RepositionScrim() { native_scrim_.Place(); }

  void RefreshResults() {
    if (presented_ && !composing_)
      Resolve(0, false, presentation_ticket_);
  }

  void FinishClosingForMenu() {
    if (!presented_ && native_scrim_.visible()) {
      StopTransition();
      native_scrim_.CloseAfterInput();
    }
  }

  void PreviewSplit(double x, double y, double width, double height) {
    const bool visible = adding_split_ && std::isfinite(x) &&
                         std::isfinite(y) && std::isfinite(width) &&
                         std::isfinite(height) && x >= 0 && y >= 0 &&
                         width > 0 && height > 0;
    split_preview_.Visibility(visible ? Visibility::Visible
                                      : Visibility::Collapsed);
    if (!visible)
      return;
    Canvas::SetLeft(split_preview_, x);
    Canvas::SetTop(split_preview_, y);
    split_preview_.Width(width);
    split_preview_.Height(height);
  }

  void SetAddingSplit(bool adding) {
    if (adding_split_ == adding)
      return;
    adding_split_ = adding;
    if (adding)
      split_hint_.Visibility(Visibility::Collapsed);
    if (!adding)
      split_preview_.Visibility(Visibility::Collapsed);
    UpdateInputPlaceholder();
  }

  void ApplyTheme(Windows::UI::Color surface) {
    const bool high_contrast =
        Windows::UI::ViewManagement::AccessibilitySettings().HighContrast();
    const auto primary = style_.primary().Color();
    const bool dark = primary.R > surface.R;
    root_.RequestedTheme(high_contrast ? ElementTheme::Default
                         : dark        ? ElementTheme::Dark
                                       : ElementTheme::Light);
    // Use the native solid window palette for this independent panel.
    panel_.Background(Brush(high_contrast ? surface
                            : dark ? Windows::UI::Color{255, 32, 32, 32}
                                   : Windows::UI::Color{255, 243, 243, 243}));
    panel_border_.Color(Brush(primary, high_contrast ? 1 : 0.12).Color());
    ApplyProviderColors();
    input_.ApplyTemplate();
    HideInputClearButton(input_);
  }

  void Resize(double width, double height, int scrim_top_inset = 0) {
    native_scrim_.SetTopInset(scrim_top_inset);
    const bool resized = width != window_width_ || height != window_height_;
    window_width_ = width;
    const bool anchored = empty_search_ && empty_field_.anchored();
    panel_.Width(anchored ? empty_field_.width
                          : appearance::CommandBarWidth(width));
    entry_.Height(anchored ? EmptySearchLayout::kHeight - 1
                           : appearance::kCommandBarInputHeight);
    provider_badge_.MaxWidth(
        std::max(0.0, panel_.Width() - 30 - input_.MinWidth()));
    for (const auto& entry : controls_)
      ConstrainRow(entry.second);
    window_height_ = height;
    if (resized || empty_search_)
      LayoutOverlay();
    ResizeResults();
  }

  void Open(const wchar_t* text,
            bool inline_overlay = false,
            HWND island_owner = nullptr,
            bool empty_search = false) {
    if (quit_key_)
      return;
    const auto lifetime = std::weak_ptr<int>(lifetime_);
    const auto generation = ++presentation_generation_;
    const auto current = [&] {
      return !lifetime.expired() && generation == presentation_generation_ &&
             presented_;
    };
    released_alt_.reset();
    alt_down_ = false;
    mouse_position_.reset();
    opening_mouse_position_ = ReadMousePosition();
    CancelPendingInlineFocus();
    CancelPopupFocus();
    const bool was_empty = empty_search_;
    const bool child_focus = inline_overlay && island_owner;
    empty_search_ = empty_search;
    empty_lookup_ = EmptyLookup::kBlank;
    inline_overlay = inline_overlay || empty_search_;
    if (empty_search_) {
      StopTransition();
      native_scrim_.CloseAfterInput();
      scrim_opacity_ = 0;
      root_.Opacity(1);
      offset_.Y(0);
    } else if (!presented_ || was_empty) {
      PrepareOpening();
    }
    if (inline_overlay && popup_ && popup_.Child())
      UseInlineOverlay(true);
    presented_ = true;
    ClearCompletion();
    if (was_empty || empty_search_) {
      scrim_.Opacity(empty_search_ ? 0 : 1);
      Resize(window_width_, window_height_);
      LayoutOverlay();
      ResetEmptyRows();
      SetResultsVisible(!empty_search_);
      if (!current())
        return;
    }
    rendered_query_.reset();
    split_warning_.Text(L"");
    input_.ApplyTemplate();
    HideInputClearButton(input_);
    input_.Text(text);
    if (!current())
      return;
    Resolve();
    if (!current())
      return;
    root_.Visibility(Visibility::Visible);
    if (!inline_overlay)
      ShowPopup();
    if (!current())
      return;
    root_.IsHitTestVisible(true);
    visibility_changed_(true, false);
    if (!current())
      return;
    if (inline_overlay) {
      input_.UpdateLayout();
      if (!current())
        return;
    }
    // The pinned child enters its own Island after this field is laid out.
    if (empty_search_ && !child_focus) {
      FocusInlineInput([island_owner] {
        return !island_owner ||
               (GetForegroundWindow() == island_owner &&
                IsWindowEnabled(island_owner) &&
                IsWindowVisible(island_owner) && !IsIconic(island_owner));
      });
    } else if (island_owner && !inline_overlay && covers_page()) {
      RequestPopupFocus(island_owner);
    } else if (!(inline_overlay && island_owner) &&
               (!island_owner || GetForegroundWindow() == island_owner)) {
      FocusInput();
    }
    if (!current())
      return;
    // Re-seeding a visible editor must not restart its entrance. A nested
    // Open can also supersede the first call before it starts the storyboard.
    if (!transition_ && root_.Opacity() == 0) {
      try {
        AnimateOpening();
      } catch (const hresult_error&) {
        if (current())
          SettleOpening();
      }
    }
  }

  void FocusInlineInput(std::function<bool()> can_focus) {
    if (!presented_ || covers_page() || !can_focus())
      return;
    if (input_.IsLoaded()) {
      FocusInput();
      return;
    }
    using Microsoft::UI::Xaml::Input::FocusManager;
    const auto root = input_.XamlRoot();
    if (!root)
      return;
    const auto focused = FocusManager::GetFocusedElement(root);
    const auto previous = focused
                              ? make_weak(focused)
                              : weak_ref<Windows::Foundation::IInspectable>{};
    inline_focus_ticket_ = std::make_shared<int>(0);
    const auto ticket = std::weak_ptr<int>(inline_focus_ticket_);
    inline_loaded_ = input_.Loaded(
        auto_revoke,
        [this, ticket, had_focus = static_cast<bool>(focused), previous,
         can_focus = std::move(can_focus)](auto&&, auto&&) {
          if (ticket.expired())
            return;
          CancelPendingInlineFocus();
          try {
            if (!presented_ || covers_page() || !can_focus() ||
                !input_.IsLoaded()) {
              return;
            }
            const auto root = input_.XamlRoot();
            if (!root)
              return;
            const auto current = FocusManager::GetFocusedElement(root);
            if (static_cast<bool>(current) == had_focus &&
                current == previous.get()) {
              FocusInput();
            }
          } catch (const hresult_error& error) {
            OutputDebugStringW(error.message().c_str());
          }
        });
  }

  void Dismiss(bool animate = true, bool restore_focus = true) {
    EndSession(animate, restore_focus, nullptr);
  }

 private:
  friend struct SidebarSpacesTest;

  bool EndSession(bool animate,
                  bool restore_focus,
                  const hstring* legacy_query) {
    if (!presented_ || quit_key_)
      return false;
    const auto lifetime = std::weak_ptr<int>(lifetime_);
    const auto generation = ++presentation_generation_;
    const auto binding = binding_generation_;
    const auto current = [&] {
      return !lifetime.expired() && generation == presentation_generation_;
    };
    CancelPendingInlineFocus();
    CancelPopupFocus();
    StopTransition();
    presented_ = false;
    ClearFrequent();
    ClearCompletion();
    composing_ = false;
    // Chromium records the original focus site while the popup still exists.
    callbacks_.action(callbacks_.context, Action::kEndCommandSession, 0);
    if (!current())
      return false;
    root_.IsHitTestVisible(false);
    if (!current())
      return false;
    root_.Visibility(Visibility::Collapsed);
    if (!current())
      return false;
    if (popup_ && popup_.IsOpen())
      popup_.IsOpen(false);
    if (!current())
      return false;
    // Only a passive dimmer may outlive the command session. Never defer
    // renderer focus, command dispatch or accessibility to a rendering tick.
    if (empty_search_ || !animate || !FadeScrim())
      native_scrim_.CloseAfterInput();
    if (!current())
      return false;
    // The legacy private adapter retires its navigation target on focus
    // return. Submit against the ended session before releasing that target.
    const bool submit = legacy_query && binding == binding_generation_ &&
                        input_.Text() == *legacy_query;
    if (submit)
      callbacks_.submit(callbacks_.context);
    if (current() && empty_search_) {
      ResetEmptyRows();
      if (current())
        input_.Text(L"");
    }
    if (current())
      visibility_changed_(false, restore_focus);
    return submit;
  }

  struct RowData {
    std::string id, icon_id;
    CommandPresentationKind kind;
    hstring title, detail, action, custom;
    bool selected = false;
    bool enabled = false;
    uintptr_t icon_token = 0;
    uint64_t icon_ticket = 0;
    bool has_image = false;
  };

  struct AltRelease {
    LONG message_time;
    uint64_t counter_micros;
  };

  // PointerPoint timestamps in the Windows island are in microseconds.
  static uint64_t CounterMicros() {
    LARGE_INTEGER now{}, frequency{};
    if (!QueryPerformanceFrequency(&frequency) ||
        !QueryPerformanceCounter(&now))
      return 0;
    const auto hz = frequency.QuadPart;
    return now.QuadPart / hz * 1000000 + now.QuadPart % hz * 1000000 / hz;
  }

  struct RowPress {
    uint64_t generation, binding, ticket;
    size_t index;
    bool split;
  };

  struct RowControl {
    std::shared_ptr<RowPress> press;
    std::string id;
    size_t index = 0;
    uint64_t generation = 0, binding = 0, ticket = 0;
    hstring query;
    bool selected = false;
    bool provider = false;
    bool local = false;
    bool folio = false;
    Button button{nullptr};
    Grid row, icon_slot;
    TextBlock title, detail, action;
    FontIcon enter{nullptr}, glyph{nullptr};
    ColumnDefinition return_column;
    SidebarIcons::Visual image;
  };

  void ApplyProviderColors() {
    const bool high_contrast =
        Windows::UI::ViewManagement::AccessibilitySettings().HighContrast();
    const auto primary = style_.primary().Color();
    provider_fill_.Color(Brush(primary, high_contrast ? 0.35 : 0.1).Color());
    provider_foreground_.Color(primary);
    if (!provider_color_ || high_contrast)
      return;
    provider_fill_.Color(*provider_color_);
    const auto linear = [](uint8_t byte) {
      const double value = byte / 255.0;
      return value <= 0.04045 ? value / 12.92
                              : std::pow((value + 0.055) / 1.055, 2.4);
    };
    const auto color = *provider_color_;
    const double luminance = 0.2126 * linear(color.R) +
                             0.7152 * linear(color.G) +
                             0.0722 * linear(color.B);
    provider_foreground_.Color(luminance > 0.179
                                   ? Windows::UI::Color{255, 0, 0, 0}
                                   : Windows::UI::Color{255, 255, 255, 255});
  }

  void UpdateInputPlaceholder() {
    const auto provider = provider_.Text();
    if (empty_search_ && provider.empty()) {
      input_.PlaceholderText(L"Search or enter a URL");
      Name(input_, L"Search or enter a URL");
      hint_.Text(L"Enter a web address or search.");
      return;
    }
    const auto placeholder =
        provider.empty() ? hstring(adding_split_ ? L"Add a Tab to Split View…"
                                                 : L"Search or Enter URL…")
                         : hstring(L"Search " + std::wstring(provider) + L"…");
    input_.PlaceholderText(placeholder);
    Name(input_, provider.empty()
                     ? hstring(adding_split_ ? L"Add a Tab to Split View"
                                             : L"Search or Enter URL")
                     : placeholder);
    hint_.Text(provider.empty() ? hstring(L"Enter a web address or search.")
                                : hstring(L"Enter a search for " +
                                          std::wstring(provider) + L"."));
  }

  void CancelPopupFocus() {
    popup_focus_generation_.reset();
    popup_opened_.revoke();
    popup_loaded_.revoke();
  }

  void RequestPopupFocus(HWND owner) {
    // A rapid reopen can reuse an already loaded editor or report Opened
    // before Loaded. Claim focus once, as soon as both are ready.
    const auto generation = presentation_generation_;
    popup_focus_generation_ = generation;
    const auto focus = [this, owner, generation,
                        lifetime = std::weak_ptr<int>(lifetime_),
                        opening_popup = make_weak(popup_)] {
      const auto current = [&] {
        return !lifetime.expired() && popup_focus_generation_ == generation &&
               presentation_generation_ == generation && presented_ &&
               !quit_key_ && !composing_ && popup_ &&
               popup_ == opening_popup.get() && covers_page() &&
               GetForegroundWindow() == owner && IsWindowVisible(owner) &&
               IsWindowEnabled(owner) && !IsIconic(owner) &&
               GetWindowThreadProcessId(owner, nullptr) ==
                   GetCurrentThreadId() &&
               !GetCapture();
      };
      try {
        if (!current()) {
          if (!lifetime.expired() && popup_focus_generation_ == generation)
            CancelPopupFocus();
          return;
        }
        if (!input_.IsLoaded())
          return;
        input_.UpdateLayout();
        if (!current() || !input_.IsLoaded())
          return;
        const auto root = input_.XamlRoot();
        const auto island = root ? root.ContentIsland() : nullptr;
        if (!island)
          return;
        const auto controller =
            Microsoft::UI::Input::InputFocusController::GetForIsland(island);
        // Logical TextBox focus alone does not enter the XAML Island.
        if (!controller || !current() || !controller.TrySetFocus() ||
            !current() || input_.XamlRoot() != root ||
            !input_.Focus(FocusState::Programmatic) || !current())
          return;
        CancelPopupFocus();
        input_.SelectAll();
      } catch (const hresult_error& error) {
        OutputDebugStringW(error.message().c_str());
      }
    };
    popup_opened_ =
        popup_.Opened(auto_revoke, [focus](auto&&, auto&&) { focus(); });
    popup_loaded_ =
        input_.Loaded(auto_revoke, [focus](auto&&, auto&&) { focus(); });
    focus();
  }

  void CancelPendingInlineFocus() {
    inline_focus_ticket_.reset();
    inline_loaded_.revoke();
  }

  void FocusInput() {
    input_.Focus(FocusState::Programmatic);
    input_.SelectAll();
  }

  void ShowPopup() {
    if (quit_key_)
      return;
    if (!popup_ || popup_.IsOpen() || !host_.XamlRoot())
      return;
    try {
      if (!popup_.Child()) {
        host_.Children().Clear();
        popup_.XamlRoot(host_.XamlRoot());
        popup_.Child(root_);
      }
      native_scrim_.Open(true, scrim_opacity_);
      LayoutOverlay();
      popup_.IsOpen(true);
      if (popup_.IsConstrainedToRootBounds())
        UseInlineOverlay();
    } catch (const hresult_error&) {
      UseInlineOverlay();
    }
  }

  void UseInlineOverlay(bool retain_popup = false) {
    CancelPopupFocus();
    native_scrim_.CloseAfterInput();
    if (popup_.IsOpen())
      popup_.IsOpen(false);
    popup_.Child(nullptr);
    if (!retain_popup)
      popup_ = nullptr;
    root_.ClearValue(FrameworkElement::WidthProperty());
    root_.ClearValue(FrameworkElement::HeightProperty());
    if (host_.Children().Size() == 0)
      host_.Children().Append(root_);
    LayoutOverlay();
  }

  void LayoutOverlay() {
    const double top = appearance::CommandBarTopInset(window_height_);
    const bool anchored = empty_search_ && empty_field_.anchored();
    panel_.HorizontalAlignment(anchored ? HorizontalAlignment::Left
                                        : HorizontalAlignment::Center);
    if (anchored) {
      scrim_.Visibility(Visibility::Visible);
      panel_.Margin({empty_field_.x, empty_field_.y, 0, 0});
    } else if (native_scrim_.visible()) {
      constexpr double kShadowSpace = 20;
      const double width =
          appearance::CommandBarWidth(window_width_) + 2 * kShadowSpace;
      root_.Width(width);
      root_.ClearValue(FrameworkElement::HeightProperty());
      panel_.Margin({kShadowSpace, kShadowSpace, kShadowSpace, kShadowSpace});
      scrim_.Visibility(Visibility::Collapsed);
      popup_.HorizontalOffset((window_width_ - width) * 0.5);
      popup_.VerticalOffset(top - kShadowSpace);
      native_scrim_.Place();
    } else {
      scrim_.Visibility(Visibility::Visible);
      panel_.Margin({0, top, 0, 0});
      if (popup_ && popup_.Child()) {
        popup_.HorizontalOffset(0);
        popup_.VerticalOffset(0);
        root_.Width(window_width_);
        root_.Height(window_height_);
      }
    }
    root_.InvalidateMeasure();
  }

  // Core owns the result and its draft. The editor can display another
  // value, but selection, tickets, pointer actions and Return use the draft.
  static constexpr int kResetSelection = INT32_MIN;
  hstring Query() const {
    const auto text = input_.Text();
    return preview_draft_ && text == completion_ ? *preview_draft_ : text;
  }

  void ClearCompletion() {
    suspended_preview_.clear();
    completion_.clear();
    preview_draft_.reset();
    editor_write_.reset();
  }

  void FinishComposition() {
    if (!composing_)
      return;
    composing_ = false;
    EditorChanged(true);
  }

  void EditorChanged(bool composition_ended = false) {
    // Intermediate IME text is neither a new lookup nor a rejected preview.
    // If it erases the empty-page field, cancel the old request immediately
    // without accepting, rewriting or reranking the in-progress edit.
    if (composing_) {
      if (empty_search_ && EmptySearchBlank(input_.Text()))
        Resolve();
      return;
    }
    const auto text = input_.Text();
    if (editor_write_ && text == *editor_write_) {
      if (composition_ended)
        RefreshResults();
      return;
    }
    const bool restored = preview_draft_ && *preview_draft_ == text;
    ClearCompletion();
    // TextChanged can be queued after the final composition event.
    if (composition_ended)
      editor_write_ = text;
    split_warning_.Text(L"");
    Resolve(restored ? kResetSelection : 0);
  }

  void WriteEditor(hstring text, bool preview) {
    auto start = text.size();
    if (preview) {
      const auto& draft = *preview_draft_;
      start = std::wstring_view(text).starts_with(std::wstring_view(draft))
                  ? draft.size()
                  : 0;
    }
    const auto lifetime = std::weak_ptr<int>(lifetime_);
    const auto generation = presentation_generation_;
    editor_write_ = text;
    if (input_.Text() != text)
      input_.Text(text);
    if (!lifetime.expired() && presentation_generation_ == generation &&
        presented_ && !composing_ && editor_write_ && *editor_write_ == text &&
        input_.Text() == text)
      input_.Select(static_cast<int32_t>(start),
                    static_cast<int32_t>(text.size() - start));
  }

  void ShowCompletion(const hstring& query, const wchar_t* text, bool preview) {
    if (composing_ || !presented_ || Query() != query)
      return;
    const hstring next(text ? text : L"");
    preview = preview && !next.empty();
    if (preview == preview_draft_.has_value() && next == completion_)
      return;  // Metadata refreshes must not move the user's caret.
    const bool restore = preview_draft_.has_value();
    completion_ = next;
    if (preview) {
      preview_draft_ = query;
      WriteEditor(next, true);
    } else {
      preview_draft_.reset();
      if (restore)
        WriteEditor(query, false);
    }
  }

  bool AcceptCompletion(bool tab) {
    if (composing_ || !presented_ || completion_.empty())
      return false;
    const auto text = input_.Text();
    const auto query = Query();
    if (!tab) {
      // Right is ordinary native cursor movement away from the offered range.
      const auto start = input_.SelectionStart();
      const auto length = input_.SelectionLength();
      const auto expected =
          preview_draft_ && !std::wstring_view(text).starts_with(query)
              ? 0u
              : query.size();
      if (static_cast<uint32_t>(start) != expected ||
          static_cast<uint32_t>(start + length) != text.size())
        return false;
    }
    const auto lifetime = std::weak_ptr<int>(lifetime_);
    const auto generation = presentation_generation_;
    const auto binding = binding_generation_;
    const auto offered = completion_;
    const bool preview = preview_draft_.has_value();
    // A retired owner or a removed row must not supply an old edit.
    Resolve();
    if (lifetime.expired() || presentation_generation_ != generation ||
        binding_generation_ != binding || !presented_ || composing_ ||
        !presentation_ticket_ || offered != completion_ ||
        preview != preview_draft_.has_value() || input_.Text() != text)
      return true;
    ClearCompletion();
    WriteEditor(offered, false);
    if (!lifetime.expired() && generation == presentation_generation_ &&
        binding == binding_generation_ && presented_ && !composing_ &&
        input_.Text() == offered) {
      // Programmatic fills skip TextChanged but start a new editable query.
      split_warning_.Text(L"");
      Resolve(query == offered ? kResetSelection : 0);
    }
    return true;
  }

  void SetResultsVisible(bool visible) {
    const auto value = visible ? Visibility::Visible : Visibility::Collapsed;
    divider_.Visibility(value);
    results_.Visibility(value);
  }

  void ResetEmptyRows(const hstring& provider = {}) {
    if (!composing_)
      ClearCompletion();
    ClearFrequent();
    presentation_ticket_ = 0;
    rendered_query_.reset();
    icons_.Clear();
    controls_.clear();
    ranked_.Children().Clear();
    provider_image_ = {};
    provider_icon_slot_.Children().Clear();
    provider_icon_slot_.Visibility(Visibility::Collapsed);
    provider_color_.reset();
    provider_.Text(provider);
    provider_.Margin({0, 0, 0, 0});
    ApplyProviderColors();
    UpdateProviderHeader();
    split_hint_.Visibility(Visibility::Collapsed);
    split_warning_.Text(L"");
    ranked_scroll_.Visibility(Visibility::Collapsed);
    hint_.Visibility(Visibility::Collapsed);
    result_.Visibility(Visibility::Collapsed);
  }

  void Resolve(int move = 0,
               bool clear_provider = false,
               uint64_t refresh_ticket = 0) {
    if (!result_ || !lifetime_)
      return;
    const auto lifetime = std::weak_ptr<int>(lifetime_);
    const auto generation = presentation_generation_;
    if (presentation_callbacks_.query || callbacks_.command_results) {
      if (!presented_)
        return;
      struct Projection {
        CommandBar* bar;
        std::weak_ptr<int> lifetime;
        uint64_t generation, binding;
        hstring text;
        bool reveal_selection;
        bool received = false;

        bool Current() const {
          return !lifetime.expired() &&
                 bar->presentation_generation_ == generation &&
                 bar->binding_generation_ == binding && bar->presented_ &&
                 bar->Query() == text;
        }
      } projection{this,       lifetime,
                   generation, binding_generation_,
                   Query(),    move != 0 && move != kResetSelection};
      if (empty_search_) {
        const bool blank = EmptySearchBlank(projection.text);
        SetResultsVisible(!blank);
        if (!projection.Current())
          return;
        if (blank) {
          const auto next =
              composing_ ? EmptyLookup::kPaused : EmptyLookup::kBlank;
          if (!clear_provider &&
              (empty_lookup_ == EmptyLookup::kBlank || empty_lookup_ == next))
            return;
          // A blank preedit hides rows and stops pending work. Only a
          // committed blank may discard the original draft and selection.
          empty_lookup_ = next;
          hstring provider;
          callbacks_.command_results(
              callbacks_.context, nullptr, composing_ ? kPauseEmptySearch : 0,
              clear_provider, &provider,
              [](void* context, const CommandRowDisplay*, size_t,
                 const wchar_t* name) {
                *static_cast<hstring*>(context) = name ? name : L"";
              });
          if (projection.Current())
            ResetEmptyRows(provider);
          return;
        }
        empty_lookup_ = EmptyLookup::kActive;
      }
      if (presentation_callbacks_.query) {
        // An invalidated owner may refuse the query without invoking its sink.
        ClearFrequent();
        presentation_ticket_ = 0;
        presentation_callbacks_.query(
            presentation_callbacks_.context, projection.text.c_str(), move,
            clear_provider, &projection,
            [](void* context, const CommandPresentation& presentation) {
              auto& current = *static_cast<Projection*>(context);
              if (current.Current()) {
                current.received = true;
                current.bar->ShowPresentation(presentation, current.text,
                                              current.reveal_selection);
              }
            });
        if (projection.Current() && !presentation_ticket_) {
          // An inactive owner may decline a passive refresh. Keep only the
          // mounted rows for native revalidation on hover or click. Never
          // reuse an edit offer or a ticket after a malformed response.
          if (!projection.received && rendered_query_ == projection.text)
            presentation_ticket_ = refresh_ticket;
          // A later Return must still validate the explicit selection, even
          // though the field reverts to the draft while the owner is away.
          if (preview_draft_)
            suspended_preview_ = completion_;
          ShowCompletion(projection.text, nullptr, false);
        }
      } else {
        callbacks_.command_results(
            callbacks_.context, projection.text.c_str(), move, clear_provider,
            &projection,
            [](void* context, const CommandRowDisplay* rows, size_t count,
               const wchar_t* provider) {
              const auto& current = *static_cast<Projection*>(context);
              if (current.Current())
                current.bar->ShowRanked(rows, count, provider, current.text,
                                        current.reveal_selection);
            });
      }
      return;
    }
    bool valid = false;
    const auto text = input_.Text();
    const auto* raw_label =
        callbacks_.resolve(callbacks_.context, text.c_str(), &valid);
    if (lifetime.expired() || presentation_generation_ != generation ||
        input_.Text() != text)
      return;
    const hstring label(raw_label);
    const bool blank = std::wstring_view(text).find_first_not_of(L" \r\n\t") ==
                       std::wstring_view::npos;
    const hstring action(blank   ? L""
                         : valid ? label.c_str()
                                 : L"Cannot Open Address");
    hint_.Visibility(blank ? Visibility::Visible : Visibility::Collapsed);
    result_.Visibility(blank ? Visibility::Collapsed : Visibility::Visible);
    result_.IsEnabled(valid);
    result_glyph_.Glyph(!valid                  ? L"\uE783"
                        : action == L"Open URL" ? L"\uE774"
                                                : L"\uE721");
    query_.Text(text);
    action_.Text(action);
    Name(result_, action);
  }

  bool SplitModifier() const {
    // Read the queue state for this event, not a later physical key state.
    return (GetKeyState(VK_MENU) & 0x8000) &&
           !(GetKeyState(VK_CONTROL) & 0x8000) &&
           !(GetKeyState(VK_SHIFT) & 0x8000) &&
           !(GetKeyState(VK_LWIN) & 0x8000) && !(GetKeyState(VK_RWIN) & 0x8000);
  }

  bool Submit(std::optional<size_t> index = {},
              bool provider_only = false,
              std::optional<hstring> shown_query = {},
              std::optional<uint64_t> shown_ticket = {},
              bool split = false) {
    if (!presented_ || composing_ || !lifetime_ ||
        (empty_search_ && EmptySearchBlank(Query())) ||
        (split && (!presentation_callbacks_.submit ||
                   !presentation_callbacks_.split_state)))
      return false;
    const auto lifetime = std::weak_ptr<int>(lifetime_);
    const auto generation = presentation_generation_;
    const auto text = Query();
    const auto binding = binding_generation_;
    const auto current = [this, lifetime, generation,
                          binding](const hstring& query) {
      return !lifetime.expired() && presentation_generation_ == generation &&
             binding_generation_ == binding && presented_ && !composing_ &&
             Query() == query;
    };
    // Resolve keyboard text while keeping pointer indices on their shown query.
    if (!index || !shown_query || *shown_query != text) {
      // A document may be renamed, trashed or restored while the bar is
      // open. Return must not switch to another document or a web search.
      const auto selected_folio = [this] {
        for (const auto& [id, row] : controls_) {
          if (row->selected && row->folio && CurrentRow(row))
            return id;
        }
        return std::string();
      };
      const auto document = selected_folio();
      const auto preview = preview_draft_ ? completion_ : suspended_preview_;
      Resolve();
      if (!current(text) || index || selected_folio() != document ||
          (!preview.empty() && (!preview_draft_ || preview != completion_)))
        return false;
    }
    if (presentation_callbacks_.submit || callbacks_.command_submit) {
      if (presentation_callbacks_.submit &&
          (!presentation_ticket_ ||
           (index && (!shown_ticket || *shown_ticket != presentation_ticket_))))
        return false;
      if (split) {
        if (controls_.empty() &&
            (!index || *index < frequent_first_ ||
             *index - frequent_first_ >= frequent_.Children().Size() ||
             !FrequentAvailable(
                 static_cast<uint32_t>(*index - frequent_first_))))
          return false;
        // Choosing a provider scopes the next query without adding a pane.
        for (const auto& [id, row] : controls_) {
          if (!(index ? row->index == *index : row->selected) ||
              !CurrentRow(row))
            continue;
          if (row->local)
            return false;
          if (row->provider)
            split = false;
          break;
        }
      }
      if (split) {
        const auto state = SplitStatus();
        if (!current(text))
          return false;
        if (state == CommandSplitState::kNoPage ||
            state == CommandSplitState::kFull) {
          split_warning_.Text(state == CommandSplitState::kFull
                                  ? L"Split View is full (4 pages). Remove a "
                                    L"pane to add another."
                                  : L"Open a page before creating a split.");
          Resolve();
          if (current(text)) {
            BringIntoViewOptions options;
            options.AnimationDesired(false);
            split_notice_.StartBringIntoView(options);
          }
          return true;
        }
        if (state == CommandSplitState::kUnavailable)
          return false;
        split = state != CommandSplitState::kAdding;
      }
      const auto result =
          presentation_callbacks_.submit
              ? presentation_callbacks_.submit(
                    presentation_callbacks_.context, presentation_ticket_,
                    index.value_or(0), index.has_value(), provider_only, split)
              : callbacks_.command_submit(callbacks_.context, index.value_or(0),
                                          index.has_value(), provider_only);
      if (!current(text))
        return false;
      if (result == CommandResult::kDismiss) {
        Dismiss();
        return true;
      }
      if (result == CommandResult::kBrowse) {
        // The same editor keeps focus and the user's draft.
        const hstring command(std::wstring(L">") + std::wstring(text));
        ClearCompletion();
        input_.Text(command);
        if (!current(command))
          return false;
        input_.Focus(FocusState::Programmatic);
        if (!current(command))
          return false;
        input_.Select(static_cast<int32_t>(command.size()), 0);
        if (current(command))
          Resolve();
        return true;
      }
      if (result == CommandResult::kProvider) {
        const hstring blank;
        ClearCompletion();
        input_.Text(blank);
        if (!current(blank))
          return false;
        input_.Focus(FocusState::Programmatic);
        if (!current(blank))
          return false;
        Resolve();
        return !lifetime.expired() && presentation_generation_ == generation &&
               presented_;
      }
      Resolve();
      return !lifetime.expired() && presentation_generation_ == generation &&
             !provider_only;
    }
    if (provider_only || !result_.IsEnabled())
      return false;
    return EndSession(true, true, &text);
  }

  static std::optional<POINT> ReadMousePosition() {
    POINT point{};
    return GetCursorPos(&point) ? std::optional(point) : std::nullopt;
  }

  std::optional<Windows::Foundation::Point> ReadMouseEventPosition(
      const Microsoft::UI::Xaml::Input::PointerRoutedEventArgs& args,
      const UIElement& relative = nullptr) const {
    if (!presented_ || !root_.IsLoaded())
      return std::nullopt;
    try {
      return args.GetCurrentPoint(relative).Position();
    } catch (const hresult_error&) {
      return std::nullopt;
    }
  }

  bool MousePositionChanged(
      const Microsoft::UI::Xaml::Input::PointerRoutedEventArgs& args) {
    const auto previous = mouse_position_;
    mouse_position_ = ReadMouseEventPosition(args);
    if (!mouse_position_) {
      opening_mouse_position_.reset();
      return false;
    }
    if (previous)
      return previous->X != mouse_position_->X ||
             previous->Y != mouse_position_->Y;
    // Only the first event needs an opening-screen comparison. From then on,
    // compare THIS event's window point so queued A→B still selects B even if
    // the live cursor has already reached B while handling A.
    const auto opening = opening_mouse_position_;
    opening_mouse_position_.reset();
    const auto current = ReadMousePosition();
    return opening && current &&
           (opening->x != current->x || opening->y != current->y);
  }

  bool CurrentRow(const std::shared_ptr<RowControl>& row) const {
    const auto found = controls_.find(row->id);
    return presented_ && !composing_ && !rendering_ &&
           row->generation == presentation_generation_ &&
           row->binding == binding_generation_ && row->query == Query() &&
           found != controls_.end() && found->second == row &&
           (!presentation_callbacks_.query ||
            row->ticket == presentation_ticket_);
  }

  std::shared_ptr<RowControl> MakeRow(const std::string& id) {
    auto control = std::make_shared<RowControl>();
    control->id = id;
    control->button = style_.MakeButton(L"");
    // Keep the query focused while a split is pending or refused.
    control->button.AllowFocusOnInteraction(false);
    control->button.Height(appearance::kCommandBarRowHeight);
    control->button.Padding({12, 0, 12, 0});
    control->button.CornerRadius(Radius(8));
    control->button.FontWeight(Windows::UI::Text::FontWeights::Normal());
    control->button.HorizontalAlignment(HorizontalAlignment::Stretch);
    control->button.HorizontalContentAlignment(HorizontalAlignment::Stretch);
    ToolTipService::SetToolTip(control->button, nullptr);
    control->button.Resources().Insert(
        box_value(L"ButtonBackgroundPointerOver"), style_.result());
    control->button.Resources().Insert(box_value(L"ButtonBackgroundPressed"),
                                       style_.result());
    ColumnDefinition leading;
    leading.Width({32, GridUnitType::Pixel});
    control->row.ColumnDefinitions().Append(leading);
    control->row.ColumnDefinitions().Append(ColumnDefinition());
    ColumnDefinition action_column;
    action_column.Width({0, GridUnitType::Auto});
    control->row.ColumnDefinitions().Append(action_column);
    control->row.ColumnDefinitions().Append(control->return_column);
    control->icon_slot.Width(20);
    control->icon_slot.Height(20);
    control->icon_slot.HorizontalAlignment(HorizontalAlignment::Left);
    control->icon_slot.VerticalAlignment(VerticalAlignment::Center);
    control->row.Children().Append(control->icon_slot);
    control->glyph = Glyph(L"\uE774", 14);
    control->glyph.Foreground(style_.secondary());
    control->glyph.HorizontalAlignment(HorizontalAlignment::Center);
    control->glyph.VerticalAlignment(VerticalAlignment::Center);
    control->glyph.IsHitTestVisible(false);
    Automation::AutomationProperties::SetAccessibilityView(
        control->glyph, Automation::Peers::AccessibilityView::Raw);
    StackPanel text;
    text.Spacing(2);
    text.VerticalAlignment(VerticalAlignment::Center);
    control->title.FontSize(13);
    control->title.TextTrimming(TextTrimming::CharacterEllipsis);
    control->detail.FontSize(11);
    control->detail.Foreground(style_.secondary());
    control->detail.TextTrimming(TextTrimming::CharacterEllipsis);
    text.Children().Append(control->title);
    text.Children().Append(control->detail);
    Grid::SetColumn(text, 1);
    control->row.Children().Append(text);
    control->action.FontSize(11);
    control->action.TextTrimming(TextTrimming::CharacterEllipsis);
    control->action.Foreground(style_.secondary());
    control->action.Margin({28, 0, 0, 0});
    control->action.VerticalAlignment(VerticalAlignment::Center);
    Grid::SetColumn(control->action, 2);
    control->row.Children().Append(control->action);
    control->enter = Glyph(L"\uE751", 10);
    control->enter.Foreground(style_.secondary());
    control->enter.HorizontalAlignment(HorizontalAlignment::Right);
    control->enter.VerticalAlignment(VerticalAlignment::Center);
    control->enter.IsHitTestVisible(false);
    Automation::AutomationProperties::SetAccessibilityView(
        control->enter, Automation::Peers::AccessibilityView::Raw);
    Grid::SetColumn(control->enter, 3);
    control->row.Children().Append(control->enter);
    control->button.Content(control->row);
    const auto weak = std::weak_ptr<RowControl>(control);
    const auto lifetime = std::weak_ptr<int>(lifetime_);
    // Button consumes pointer events and can raise Click after Alt is up.
    // Keep its release/cancel semantics, but bind the gesture at press time.
    using namespace Microsoft::UI::Xaml::Input;
    control->button.AddHandler(
        UIElement::PointerPressedEvent(),
        box_value(PointerEventHandler([this, weak, lifetime](
                                          auto&&,
                                          const PointerRoutedEventArgs& args) {
          const auto row = weak.lock();
          if (lifetime.expired() || !row || !CurrentRow(row) ||
              !args.GetCurrentPoint(nullptr).Properties().IsLeftButtonPressed())
            return;
          using Windows::System::VirtualKeyModifiers;
          const auto modifiers = args.KeyModifiers();
          const auto release = std::exchange(released_alt_, std::nullopt);
          alt_down_ = false;
          const auto stamp = args.GetCurrentPoint(nullptr).Timestamp();
          const bool same_batch =
              release && (release->message_time == GetMessageTime() ||
                          (stamp && stamp <= release->counter_micros));
          const bool split = modifiers == VirtualKeyModifiers::Menu ||
                             (modifiers == VirtualKeyModifiers::None &&
                              (SplitModifier() || same_batch));
          row->press = std::make_shared<RowPress>(RowPress{
              row->generation, row->binding, row->ticket, row->index, split});
        })),
        true);
    // Capture can end before Click within the same release dispatch.
    const auto clear_press =
        box_value(PointerEventHandler([weak](auto&&, auto&&) {
          if (const auto row = weak.lock(); row && row->press) {
            if (!row->button.DispatcherQueue().TryEnqueue(
                    [weak, press = row->press] {
                      if (const auto current = weak.lock();
                          current && current->press == press)
                        current->press.reset();
                    }))
              row->press.reset();
          }
        }));
    control->button.AddHandler(UIElement::PointerCaptureLostEvent(),
                               clear_press, true);
    control->button.AddHandler(UIElement::PointerCanceledEvent(), clear_press,
                               true);
    control->button.Click([this, weak, lifetime](auto&&, auto&&) {
      if (lifetime.expired())
        return;
      const auto current = weak.lock();
      if (!current)
        return;
      const auto press = std::exchange(current->press, nullptr);
      if (!CurrentRow(current) ||
          (press && (press->generation != current->generation ||
                     press->binding != current->binding ||
                     press->ticket != current->ticket ||
                     press->index != current->index)))
        return;
      Submit(current->index, false, current->query, current->ticket,
             press ? press->split : SplitModifier());
    });
    const auto hover = [this, weak, lifetime](auto&&, auto&&) {
      if (lifetime.expired())
        return;
      const auto current = weak.lock();
      if (!current || current->selected || !CurrentRow(current) ||
          !presentation_callbacks_.hover || !current->button.IsEnabled())
        return;
      const auto generation = current->generation;
      const auto binding = current->binding;
      const auto ticket = current->ticket;
      const auto query = current->query;
      const bool changed = presentation_callbacks_.hover(
          presentation_callbacks_.context, ticket, current->index);
      if (!lifetime.expired() && changed && presented_ && !composing_ &&
          presentation_generation_ == generation &&
          binding_generation_ == binding && presentation_ticket_ == ticket &&
          Query() == query)
        Resolve();
    };
    // Preserve keyboard/default selection on repeated event positions. Use
    // event coordinates, not the live cursor, which can run ahead of the queue.
    control->button.PointerMoved(
        [this, hover, lifetime](
            auto&& sender,
            const Microsoft::UI::Xaml::Input::PointerRoutedEventArgs& args) {
          if (lifetime.expired())
            return;
          const auto pointer = args.Pointer();
          if (!pointer.IsInContact() &&
              (pointer.PointerDeviceType() !=
                   Microsoft::UI::Input::PointerDeviceType::Mouse ||
               MousePositionChanged(args)))
            hover(sender, args);
        });
    return control;
  }

  CommandSplitState SplitStatus() const {
    return presentation_callbacks_.split_state
               ? presentation_callbacks_.split_state(
                     presentation_callbacks_.context)
               : CommandSplitState::kUnavailable;
  }

  static bool IsCatalogRow(CommandPresentationKind kind) {
    return kind == CommandPresentationKind::kAction ||
           kind == CommandPresentationKind::kBrowse;
  }

  void RenderRows(const std::vector<RowData>& rows,
                  const hstring& query,
                  bool history_unavailable,
                  bool reveal_selection) {
    rendering_ = true;
    struct Rendering {
      bool& value;
      ~Rendering() { value = false; }
    } rendering{rendering_};
    const auto state = SplitStatus();
    if (presentation_callbacks_.split_state)
      SetAddingSplit(state == CommandSplitState::kAdding);
    if (state != split_state_)
      split_warning_.Text(L"");
    split_state_ = state;
    bool local_selection = false;
    for (const auto& row : rows) {
      if (row.selected) {
        local_selection = IsCatalogRow(row.kind);
        break;
      }
    }
    if (local_selection)
      split_warning_.Text(L"");
    if (rows.empty() && !history_unavailable && !adding_split_ &&
        provider_.Text().empty() && !query.empty())
      hint_.Text(L"No matches.");
    split_hint_.Visibility(!adding_split_ && !local_selection &&
                                   !rows.empty() &&
                                   (state == CommandSplitState::kReady ||
                                    state == CommandSplitState::kFull)
                               ? Visibility::Visible
                               : Visibility::Collapsed);
    const bool warning = !split_warning_.Text().empty();
    hint_.Visibility(rows.empty() && !history_unavailable && !warning
                         ? Visibility::Visible
                         : Visibility::Collapsed);
    result_.Visibility(Visibility::Collapsed);
    ranked_scroll_.Visibility(rows.empty() && !history_unavailable && !warning
                                  ? Visibility::Collapsed
                                  : Visibility::Visible);
    row_count_ =
        std::max<size_t>(1, rows.size() + warning) + history_unavailable;
    ResizeResults();
    std::map<std::string, std::shared_ptr<RowControl>> next;
    std::vector<UIElement> children;
    if (warning)
      children.push_back(split_notice_);
    std::shared_ptr<RowControl> selected;
    for (size_t index = 0; index < rows.size(); ++index) {
      const auto& row = rows[index];
      const auto found = controls_.find(row.id);
      auto control = found == controls_.end() ? MakeRow(row.id) : found->second;
      control->index = index;
      control->generation = presentation_generation_;
      control->binding = binding_generation_;
      control->ticket = presentation_ticket_;
      control->query = query;
      control->selected = row.selected;
      control->provider = row.kind == CommandPresentationKind::kProvider;
      control->local = IsCatalogRow(row.kind);
      control->folio = row.kind == CommandPresentationKind::kFolio;
      const bool details = row.kind == CommandPresentationKind::kAction ||
                           row.kind == CommandPresentationKind::kHistory ||
                           row.kind == CommandPresentationKind::kClosedTab;
      const auto detail = details ? row.detail : hstring();
      const auto label =
          row.kind == CommandPresentationKind::kNavigation
              ? row.action
              : hstring(std::wstring(row.title) +
                        (detail.empty() ? L"" : L", " + std::wstring(detail)) +
                        L", " + std::wstring(row.action));
      Name(control->button, label);
      Automation::AutomationProperties::SetHelpText(control->button, row.title);
      Automation::AutomationProperties::SetItemStatus(
          control->button, row.selected ? L"Selected" : L"");
      control->button.IsEnabled(row.enabled);
      control->button.Background(row.selected ? style_.result()
                                              : style_.clear());
      control->title.Text(row.title);
      control->detail.Text(detail);
      control->detail.Visibility(detail.empty() ? Visibility::Collapsed
                                                : Visibility::Visible);
      control->action.Text(row.action);
      control->enter.Visibility(row.selected ? Visibility::Visible
                                             : Visibility::Collapsed);
      control->return_column.Width(
          {row.selected ? 22.0 : 0.0, GridUnitType::Pixel});
      ConstrainRow(control);
      const bool search =
          row.kind == CommandPresentationKind::kProvider ||
          row.kind == CommandPresentationKind::kSuggestion ||
          (row.kind == CommandPresentationKind::kNavigation &&
           std::wstring_view(row.action).starts_with(L"Search "));
      const bool invalid_address =
          row.kind == CommandPresentationKind::kNavigation &&
          row.action == L"Cannot Open Address";
      if (row.kind == CommandPresentationKind::kFolio) {
        control->glyph.Glyph(aven::icons::FontGlyph(L"doc.text"));
        ReconcileSidebarChildren(control->icon_slot, {control->glyph});
      } else if (control->local) {
        const std::string_view id(row.id);
        const auto glyph =
            id.ends_with(":downloads")
                ? aven::icons::FontGlyph(L"arrow.down.circle")
            : id.ends_with(":media") ? L"\uEB9F"
            : id.ends_with(":spaces")
                ? aven::icons::FontGlyph(L"rectangle.on.rectangle")
            : id.ends_with(":archive") ? L"\uE7B8"
            : id.ends_with(":settings") || id.ends_with(":siteSettings") ||
                    id.find(":settings/") != std::string_view::npos ||
                    id.find(":chrome://settings/") != std::string_view::npos
                ? aven::icons::FontGlyph(L"gearshape")
                : aven::icons::FontGlyph(L"keyboard");
        control->glyph.Glyph(glyph);
        ReconcileSidebarChildren(control->icon_slot, {control->glyph});
      } else if (invalid_address || row.icon_id.empty() ||
                 (search && !row.has_image)) {
        control->glyph.Glyph(invalid_address ? L"\uE783"
                             : search       ? L"\uE721"
                                            : L"\uE774");
        ReconcileSidebarChildren(control->icon_slot, {control->glyph});
      } else {
        const auto icon = icons_.Refresh(
            control->image, row.icon_id, row.icon_token, row.icon_ticket,
            std::wstring(row.custom), 16, style_.secondary());
        icon.HorizontalAlignment(HorizontalAlignment::Center);
        icon.VerticalAlignment(VerticalAlignment::Center);
        if (search && icon.Children().Size()) {
          if (const auto fallback = icon.Children().GetAt(0).try_as<FontIcon>())
            fallback.Glyph(L"\uE721");
        }
        ReconcileSidebarChildren(control->icon_slot, {icon});
      }
      next.emplace(row.id, control);
      children.push_back(control->button);
      if (row.selected)
        selected = control;
    }
    if (rows.empty() && history_unavailable) {
      empty_ranked_hint_.Text(hint_.Text());
      children.push_back(empty_ranked_hint_);
    }
    if (history_unavailable)
      children.push_back(history_hint_);
    ReconcileSidebarChildren(ranked_, children);
    controls_ = std::move(next);
    // Keep partial rows in place on hover and late updates.
    if (rendered_query_ != query) {
      ranked_scroll_.ChangeView(nullptr, 0.0, nullptr, true);
    } else if (selected && reveal_selection) {
      BringIntoViewOptions options;
      options.AnimationDesired(false);
      selected->button.StartBringIntoView(options);
    }
    rendered_query_ = query;
  }

  void ShowPresentation(const CommandPresentation& presentation,
                        const hstring& query,
                        bool reveal_selection) {
    if (!presentation.ticket || (presentation.count && !presentation.rows))
      return;
    std::vector<RowData> rows;
    std::vector<SidebarFaviconDisplay> images;
    std::map<std::string, bool> identities;
    bool has_selection = false;
    size_t frequent = 0;
    for (size_t index = 0; index < presentation.count; ++index) {
      const auto& row = presentation.rows[index];
      if (!row.id || !*row.id || !row.title || !row.detail || !row.action ||
          !row.icon.id || !*row.icon.id ||
          std::string_view(row.icon.id) != row.id ||
          static_cast<unsigned>(row.kind) >
              static_cast<unsigned>(CommandPresentationKind::kFolio) ||
          (row.kind == CommandPresentationKind::kFolio &&
           (private_mode_ || presentation.provider)) ||
          (row.selected && std::exchange(has_selection, true)) ||
          !identities.emplace(row.id, true).second)
        return;
      if (row.kind == CommandPresentationKind::kFrequent) {
        if (row.selected || ++frequent > 5 || private_mode_ || !query.empty() ||
            presentation.provider || presentation.history_unavailable)
          return;
      } else if (frequent) {
        return;
      }
      rows.push_back(
          {row.id, row.icon.id, row.kind, row.title, row.detail, row.action,
           row.icon.custom_icon ? row.icon.custom_icon : L"", row.selected,
           row.enabled, row.icon.tab_token, row.icon.ticket,
           row.icon.live_size || row.icon.saved_size});
      images.push_back(row.icon);
    }
    const auto* provider = presentation.provider;
    if (provider) {
      if (!provider->id || !*provider->id || !provider->name ||
          !provider->icon.id || !*provider->icon.id)
        return;
      images.push_back(provider->icon);
    }
    if (!icons_.Replace(images, [&](const auto& icon) {
          return icon.ticket == presentation.ticket;
        }))
      return;
    presentation_ticket_ = presentation.ticket;
    provider_.Text(provider ? provider->name : L"");
    provider_color_.reset();
    const bool provider_image =
        provider && (provider->icon.live_size || provider->icon.saved_size);
    provider_icon_slot_.Visibility(provider_image ? Visibility::Visible
                                                  : Visibility::Collapsed);
    provider_.Margin({provider_image ? 6.0 : 0.0, 0, 0, 0});
    if (provider_image) {
      const auto& icon = provider->icon;
      const auto image = icons_.Refresh(
          provider_image_, icon.id, icon.tab_token, icon.ticket,
          icon.custom_icon ? icon.custom_icon : L"", 16, provider_foreground_);
      ReconcileSidebarChildren(provider_icon_slot_, {image});
      if (provider->has_color)
        provider_color_ = Windows::UI::Color{255, provider->red,
                                             provider->green, provider->blue};
    } else {
      provider_icon_slot_.Children().Clear();
      provider_image_ = {};
    }
    ApplyProviderColors();
    UpdateProviderHeader();
    frequent_first_ = rows.size() - frequent;
    if (!composing_) {
      for (uint32_t i = 0; i < frequent; ++i)
        AddFrequent(rows[frequent_first_ + i], i);
    }
    rows.resize(frequent_first_);
    RenderRows(rows, query, presentation.history_unavailable, reveal_selection);
    suspended_preview_.clear();
    ShowCompletion(query, has_selection ? presentation.completion : nullptr,
                   presentation.preview);
  }

  void UpdateProviderHeader() {
    const auto provider = provider_.Text();
    provider_badge_.Visibility(provider.empty() ? Visibility::Collapsed
                                                : Visibility::Visible);
    search_.Visibility(provider.empty() ? Visibility::Visible
                                        : Visibility::Collapsed);
    Name(provider_remove_,
         hstring(L"Stop searching with " + std::wstring(provider)));
    UpdateInputPlaceholder();
  }

  void ConstrainRow(const std::shared_ptr<RowControl>& control) {
    const double reserve =
        32 + 28 + control->title.FontSize() + (control->selected ? 22 : 0);
    control->action.MaxWidth(std::max(
        0.0, panel_.Width() - 2 * (appearance::kCommandBarResultsPadding + 12) -
                 reserve));
  }

  void ShowRanked(const CommandRowDisplay* rows,
                  size_t count,
                  const wchar_t* provider,
                  const hstring& query,
                  bool reveal_selection) {
    if (rendered_query_ != query)
      controls_.clear();
    std::vector<RowData> copied;
    for (size_t index = 0; index < count; ++index) {
      const auto& row = rows[index];
      copied.push_back({"legacy:" + std::to_string(index),
                        {},
                        static_cast<CommandPresentationKind>(row.kind),
                        row.title,
                        row.detail,
                        row.action,
                        {},
                        row.selected,
                        row.enabled});
    }
    provider_.Text(provider);
    provider_color_.reset();
    provider_icon_slot_.Visibility(Visibility::Collapsed);
    provider_.Margin({0, 0, 0, 0});
    ApplyProviderColors();
    UpdateProviderHeader();
    RenderRows(copied, query, false, reveal_selection);
  }

  void ClearFrequent() {
    frequent_first_ = 0;
    if (!frequent_.Children().Size())
      return;
    frequent_.Visibility(Visibility::Collapsed);
    frequent_.Children().Clear();
    frequent_.ColumnDefinitions().Clear();
    ResizeResults();
  }

  bool FrequentKey(Windows::System::VirtualKey key, bool repeat) {
    using Windows::System::VirtualKey;
    if (key < VirtualKey::Number1 || key > VirtualKey::Number5 ||
        input_.FocusState() == FocusState::Unfocused)
      return false;
    const auto slot =
        static_cast<uint32_t>(key) - static_cast<uint32_t>(VirtualKey::Number1);
    if (!FrequentAvailable(slot))
      return false;
    if (!repeat)
      Submit(frequent_first_ + slot, false, hstring(), presentation_ticket_);
    return true;
  }

  bool FrequentAvailable(uint32_t slot) const {
    return presented_ && !private_mode_ && !composing_ && !rendering_ &&
           !quit_key_ && presentation_callbacks_.submit &&
           presentation_ticket_ && provider_.Text().empty() &&
           Query().empty() && frequent_.Visibility() == Visibility::Visible &&
           slot < frequent_.Children().Size() &&
           frequent_.Children().GetAt(slot).as<Button>().IsEnabled();
  }

  void AddFrequent(const RowData& row, uint32_t slot) {
    const auto number = std::to_wstring(slot + 1);
    const auto shortcut = L"Ctrl+" + number;
    const hstring name(std::wstring(row.title) + L" · " +
                       std::wstring(row.detail) + L" · " + shortcut);
    auto button = style_.MakeButton(name);
    button.IsEnabled(row.enabled);
    button.AllowFocusOnInteraction(false);
    button.IsTabStop(false);
    button.MinWidth(0);
    button.Height(52);
    button.HorizontalAlignment(HorizontalAlignment::Stretch);
    button.HorizontalContentAlignment(HorizontalAlignment::Stretch);
    button.VerticalContentAlignment(VerticalAlignment::Stretch);
    button.CornerRadius(Radius(10));
    button.Padding({0, 0, 0, 0});
    button.Background(style_.result());
    button.Resources().Insert(box_value(L"ButtonBackgroundPointerOver"),
                              style_.essential_hover());
    button.Resources().Insert(box_value(L"ButtonBackgroundPressed"),
                              style_.essential_pressed());
    Automation::AutomationProperties::SetAcceleratorKey(button, shortcut);
    Grid content;
    auto icon = icons_.Make(row.icon_id, row.icon_token, row.icon_ticket, L"",
                            22, style_.secondary());
    icon.HorizontalAlignment(HorizontalAlignment::Center);
    icon.VerticalAlignment(VerticalAlignment::Top);
    icon.Margin({0, 5, 0, 0});
    content.Children().Append(icon);
    // Two sites may share a favicon or both use the same fallback.
    TextBlock title;
    title.Text(row.title.empty() ? row.detail : row.title);
    title.FontSize(12);
    title.Foreground(style_.primary());
    title.TextAlignment(TextAlignment::Center);
    title.TextTrimming(TextTrimming::CharacterEllipsis);
    title.MaxLines(1);
    title.Margin({6, 0, 6, 4});
    title.VerticalAlignment(VerticalAlignment::Bottom);
    content.Children().Append(title);
    TextBlock hint;
    hint.Text(number);
    hint.FontSize(10);
    hint.Margin({0, 3, 6, 0});
    hint.Foreground(style_.secondary());
    hint.HorizontalAlignment(HorizontalAlignment::Right);
    hint.VerticalAlignment(VerticalAlignment::Top);
    content.Children().Append(hint);
    button.Content(content);
    button.Click([this, life = std::weak_ptr<int>(lifetime_), slot,
                  ticket = presentation_ticket_](const auto& sender, auto&&) {
      if (life.expired() || ticket != presentation_ticket_ ||
          !FrequentAvailable(slot) ||
          frequent_.Children().GetAt(slot) != sender.template as<Button>())
        return;
      Submit(frequent_first_ + slot, false, hstring(), ticket, SplitModifier());
    });
    frequent_.ColumnDefinitions().Append(ColumnDefinition());
    Grid::SetColumn(button, slot);
    frequent_.Children().Append(button);
  }

  void ResizeResults() {
    const auto count = frequent_.Children().Size();
    const double strip = frequent_.Height() + frequent_.Margin().Top;
    const double padding = 2 * appearance::kCommandBarResultsPadding;
    if (empty_search_) {
      frequent_.Visibility(Visibility::Collapsed);
      ranked_scroll_.MaxHeight(std::max(
          0.0,
          empty_field_.ResultsHeight(window_height_, row_count_) - padding));
      return;
    }
    const double available = std::min(
        window_height_ * 0.54,
        window_height_ - appearance::CommandBarTopInset(window_height_) -
            appearance::kCommandBarInputHeight - 2);
    // Retain the field position and at least one list row on short windows.
    const bool show =
        count && panel_.Width() >= 16 + count * 58 &&
        available >= strip + padding + appearance::kCommandBarRowHeight;
    frequent_.Visibility(show ? Visibility::Visible : Visibility::Collapsed);
    ranked_scroll_.MaxHeight(
        std::max(0.0, std::min(appearance::CommandBarResultsHeight(
                                   window_height_, row_count_),
                               available - (show ? strip : 0)) -
                          padding));
  }

  void StopTransition() {
    ++transition_generation_;
    transition_rendering_.revoke();
    if (transition_) {
      transition_.Completed(completed_);
      transition_.Stop();
      transition_ = nullptr;
    }
  }

  void PrepareOpening() {
    StopTransition();
    // Reverse a closing dimmer at its last painted alpha. If the native
    // window cannot resume taking hits, reopen through the normal fallback.
    if (!native_scrim_.visible() || !native_scrim_.SetPassive(false)) {
      if (native_scrim_.visible())
        native_scrim_.CloseAfterInput();
      scrim_opacity_ = 0;
    }
    root_.Opacity(0);
    offset_.Y(SidebarAnimationsEnabled() ? -6 : 0);
  }

  bool FadeScrim() {
    if (scrim_opacity_ <= 0 || !native_scrim_.SetPassive(true))
      return false;
    using Clock = std::chrono::steady_clock;
    const auto generation = ++transition_generation_;
    try {
      transition_rendering_ = CompositionTarget::Rendering(
          auto_revoke,
          [this, lifetime = std::weak_ptr<int>(lifetime_), generation,
           start = Clock::now(), from = scrim_opacity_](auto&&, auto&&) {
            if (lifetime.expired() || generation != transition_generation_)
              return;
            const auto elapsed =
                std::chrono::duration<double, std::milli>(Clock::now() - start);
            const double t =
                elapsed.count() / appearance::kCommandBarCloseMilliseconds;
            if (t >= 1) {
              StopTransition();
              native_scrim_.CloseAfterInput();
              return;
            }
            scrim_opacity_ = from * (1 - SidebarSlide::Ease(t, 0.22, 1, 0.36));
            native_scrim_.SetOpacity(scrim_opacity_);
          });
      return true;
    } catch (const hresult_error&) {
      return false;
    }
  }

  void SettleOpening() {
    StopTransition();
    root_.Opacity(1);
    offset_.Y(0);
    scrim_opacity_ = 1;
    native_scrim_.SetOpacity(1);
  }

  void AnimateOpening() {
    using namespace Microsoft::UI::Xaml::Media::Animation;
    const auto lifetime = std::weak_ptr<int>(lifetime_);
    const auto generation = ++transition_generation_;
    transition_ = Storyboard();
    const auto duration =
        std::chrono::milliseconds(appearance::kCommandBarOpenMilliseconds);
    auto append = [&](const DependencyObject& target, const wchar_t* property,
                      double from, double to) {
      DoubleAnimationUsingKeyFrames animation;
      LinearDoubleKeyFrame start;
      start.Value(from);
      start.KeyTime(KeyTimeHelper::FromTimeSpan(std::chrono::milliseconds(0)));
      SplineDoubleKeyFrame end;
      end.Value(to);
      end.KeyTime(KeyTimeHelper::FromTimeSpan(duration));
      KeySpline curve;
      curve.ControlPoint1({0.22, 1});
      curve.ControlPoint2({0.36, 1});
      end.KeySpline(curve);
      animation.KeyFrames().Append(start);
      animation.KeyFrames().Append(end);
      Storyboard::SetTarget(animation, target);
      Storyboard::SetTargetProperty(animation, property);
      transition_.Children().Append(animation);
    };
    append(root_, L"Opacity", 0, 1);
    const bool travel = SidebarAnimationsEnabled();
    if (travel)
      append(offset_, L"Y", offset_.Y(), 0);
    else
      offset_.Y(0);
    completed_ =
        transition_.Completed([this, lifetime, generation](auto&&, auto&&) {
          if (!lifetime.expired() && generation == transition_generation_)
            SettleOpening();
        });
    transition_rendering_ = CompositionTarget::Rendering(
        auto_revoke, [this, lifetime, generation, travel,
                      from = scrim_opacity_](auto&&, auto&&) {
          if (lifetime.expired() || generation != transition_generation_)
            return;
          if (travel && !SidebarAnimationsEnabled()) {
            SettleOpening();
            return;
          }
          const auto opacity =
              unbox_value<double>(root_.GetValue(UIElement::OpacityProperty()));
          scrim_opacity_ = std::lerp(from, 1.0, opacity);
          native_scrim_.SetOpacity(scrim_opacity_);
        });
    transition_.Begin();
  }

  const UiCallbacks& callbacks_;
  const bool private_mode_;
  std::function<void(bool, bool)> visibility_changed_;
  PreparedCloseKey quit_key_;
  Visibility quit_root_visibility_ = Visibility::Collapsed;
  bool quit_popup_visible_ = false;
  const SidebarStyle& style_;
  CommandScrim native_scrim_;
  double scrim_opacity_ = 0;
  Grid host_, root_, leading_, provider_icon_slot_;
  Grid entry_, results_;
  Border divider_;
  EmptySearchLayout empty_field_;
  bool empty_search_ = false;
  enum class EmptyLookup { kBlank, kActive, kPaused };
  EmptyLookup empty_lookup_ = EmptyLookup::kBlank;
  Microsoft::UI::Xaml::Controls::Primitives::Popup popup_{nullptr};
  Microsoft::UI::Xaml::Controls::Primitives::Popup::Opened_revoker
      popup_opened_;
  FrameworkElement::Loaded_revoker popup_loaded_;
  std::optional<uint64_t> popup_focus_generation_;
  Border scrim_, panel_, provider_badge_;
  SolidColorBrush panel_border_ = Brush({255, 0, 0, 0}, 0.12);
  SolidColorBrush provider_fill_ = Brush({255, 0, 0, 0}, 0.1);
  SolidColorBrush provider_foreground_ = Brush({255, 0, 0, 0});
  FontIcon search_{nullptr};
  Button provider_remove_{nullptr};
  SidebarIcons icons_;
  SidebarIcons::Visual provider_image_;
  std::optional<Windows::UI::Color> provider_color_;
  CommandPresentationCallbacks presentation_callbacks_;
  uint64_t binding_generation_ = 0;
  uint64_t presentation_ticket_ = 0;
  std::map<std::string, std::shared_ptr<RowControl>> controls_;
  std::optional<Windows::Foundation::Point> mouse_position_;
  std::optional<POINT> opening_mouse_position_;
  std::optional<hstring> rendered_query_;
  std::optional<hstring> preview_draft_, editor_write_;
  hstring completion_, suspended_preview_;
  TextBox input_;
  FrameworkElement::Loaded_revoker inline_loaded_;
  std::shared_ptr<int> inline_focus_ticket_;
  TextBlock hint_, query_, action_, provider_;
  TextBlock empty_ranked_hint_, history_hint_;
  TextBlock split_hint_, split_warning_;
  StackPanel split_notice_;
  CommandSplitState split_state_ = CommandSplitState::kUnavailable;
  Grid frequent_;
  size_t frequent_first_ = 0;
  StackPanel ranked_;
  ScrollViewer ranked_scroll_;
  Button result_{nullptr};
  FontIcon result_glyph_{nullptr};
  TranslateTransform offset_;
  Microsoft::UI::Xaml::Media::Animation::Storyboard transition_{nullptr};
  event_token completed_{};
  CompositionTarget::Rendering_revoker transition_rendering_;
  uint64_t transition_generation_ = 0;
  std::shared_ptr<int> lifetime_ = std::make_shared<int>(0);
  uint64_t presentation_generation_ = 0;
  bool presented_ = false;
  std::optional<AltRelease> released_alt_;
  bool alt_down_ = false;
  bool composing_ = false;
  bool rendering_ = false;
  Canvas split_preview_layer_;
  Border split_preview_;
  bool adding_split_ = false;
  double window_height_ = 0;
  double window_width_ = 0;
  size_t row_count_ = 0;
};

}  // namespace aven::winui

#endif

#ifndef AVEN_WINDOWS_WINUI_COMMAND_BAR_H_
#define AVEN_WINDOWS_WINUI_COMMAND_BAR_H_

#include <chrono>
#include <functional>
#include <memory>
#include <optional>

#include <winrt/Microsoft.UI.Xaml.Controls.Primitives.h>
#include <winrt/Microsoft.UI.Xaml.Input.h>
#include <winrt/Microsoft.UI.Xaml.Media.Animation.h>
#include <winrt/Windows.System.h>

#include "../chromium/ui_bridge.h"
#include "CommandScrim.h"
#include "SidebarStyle.h"

namespace aven::winui {

class CommandBar {
 public:
  CommandBar(const UiCallbacks& callbacks,
             const SidebarStyle& style,
             std::function<void(bool, bool)> visibility_changed,
             HWND owner)
      : callbacks_(callbacks),
        visibility_changed_(std::move(visibility_changed)),
        style_(style),
        native_scrim_(owner, this, [](void* context) {
          static_cast<CommandBar*>(context)->Dismiss();
        }) {
    using namespace Microsoft::UI::Xaml::Input;
    using Windows::System::VirtualKey;

    root_.Visibility(Visibility::Collapsed);
    root_.TabFocusNavigation(KeyboardNavigationMode::Cycle);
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
    panel_.HorizontalAlignment(HorizontalAlignment::Center);
    panel_.VerticalAlignment(VerticalAlignment::Top);
    panel_.CornerRadius(Radius(appearance::kCommandBarCornerRadius));
    panel_.BorderBrush(style.address());
    panel_.BorderThickness({0.5, 0.5, 0.5, 0.5});
    panel_.Shadow(ThemeShadow());
    panel_.Translation({0, 0, 28});
    panel_.RenderTransform(offset_);
    Name(panel_, L"Command bar");
    root_.Children().Append(panel_);

    StackPanel fields;
    panel_.Child(fields);
    Grid entry;
    entry.Height(appearance::kCommandBarInputHeight);
    entry.Padding({16, 0, 10, 0});
    ColumnDefinition icon_column;
    icon_column.Width({26, GridUnitType::Pixel});
    entry.ColumnDefinitions().Append(icon_column);
    entry.ColumnDefinitions().Append(ColumnDefinition());
    auto search = Glyph(L"\uE721", 17);
    search.Foreground(style.secondary());
    search.HorizontalAlignment(HorizontalAlignment::Left);
    entry.Children().Append(search);
    input_.PlaceholderText(L"Search or Enter URL…");
    Name(input_, L"Search or Enter URL");
    input_.FontSize(19);
    input_.VerticalAlignment(VerticalAlignment::Center);
    input_.Padding({0, 8, 4, 8});
    input_.CornerRadius(Radius(8));
    input_.BorderThickness({0, 0, 0, 0});
    input_.Background(style.clear());
    input_.Foreground(style.primary());
    for (const auto* resource : {L"TextControlBackgroundPointerOver",
                                 L"TextControlBackgroundFocused"}) {
      input_.Resources().Insert(box_value(resource), style.clear());
    }
    input_.TextChanged([this](auto&&, auto&&) { Resolve(); });
    input_.TextCompositionStarted(
        [this](auto&&, auto&&) { composing_ = true; });
    input_.TextCompositionEnded([this](auto&&, auto&&) { composing_ = false; });
    input_.PreviewKeyDown([this](auto&&, const KeyRoutedEventArgs& args) {
      if (composing_)
        return;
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
      switch (args.Key()) {
        case VirtualKey::Escape:
          Dismiss();
          break;
        case VirtualKey::Enter:
          Submit();
          break;
        case VirtualKey::Up:
          Resolve(-1);
          break;
        case VirtualKey::Down:
          Resolve(1);
          break;
        case VirtualKey::Tab:
          if (!Submit({}, true))
            return;
          break;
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
    Grid text_field;
    ColumnDefinition provider_column;
    provider_column.Width({0, GridUnitType::Auto});
    text_field.ColumnDefinitions().Append(provider_column);
    text_field.ColumnDefinitions().Append(ColumnDefinition());
    provider_.VerticalAlignment(VerticalAlignment::Center);
    provider_.FontSize(12);
    provider_.Margin({0, 0, 10, 0});
    provider_.Foreground(style_.secondary());
    provider_.Visibility(Visibility::Collapsed);
    text_field.Children().Append(provider_);
    Grid::SetColumn(input_, 1);
    text_field.Children().Append(input_);
    Grid::SetColumn(text_field, 1);
    entry.Children().Append(text_field);
    fields.Children().Append(entry);

    Border divider;
    divider.Height(0.5);
    divider.Background(style.divider());
    fields.Children().Append(divider);

    Grid results;
    const double padding = appearance::kCommandBarResultsPadding;
    results.Padding({padding, padding, padding, padding});
    hint_.Text(L"Enter a web address or search.");
    hint_.FontSize(12);
    hint_.Height(appearance::kCommandBarRowHeight);
    hint_.Margin({14, 0, 14, 0});
    hint_.VerticalAlignment(VerticalAlignment::Center);
    hint_.Foreground(style.secondary());
    results.Children().Append(hint_);

    result_ = style.MakeButton(L"Open URL");
    result_.Height(appearance::kCommandBarRowHeight);
    result_.HorizontalAlignment(HorizontalAlignment::Stretch);
    result_.HorizontalContentAlignment(HorizontalAlignment::Stretch);
    result_.Background(style.result());
    result_.Click([this](auto&&, auto&&) { Submit(); });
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
    row.Children().Append(result_glyph_);
    query_.TextTrimming(TextTrimming::CharacterEllipsis);
    query_.FontSize(13);
    Grid::SetColumn(query_, 1);
    row.Children().Append(query_);
    action_.FontSize(11);
    action_.Margin({12, 0, 12, 0});
    action_.Foreground(style.secondary());
    Grid::SetColumn(action_, 2);
    row.Children().Append(action_);
    auto enter = Glyph(L"\uE751", 11);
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

  ~CommandBar() { Close(); }

  void Close() {
    CancelPendingInlineFocus();
    popup_opened_.revoke();
    StopTransition();
    if (popup_ && popup_.IsOpen())
      popup_.IsOpen(false);
    native_scrim_.Close();
  }

  Grid Root() const { return host_; }
  bool presented() const { return presented_; }
  bool composing() const { return composing_; }

  bool covers_page() const {
    return popup_ && popup_.IsOpen() && !popup_.IsConstrainedToRootBounds();
  }

  void RepositionScrim() { native_scrim_.Place(); }

  void RefreshResults() {
    if (presented_ && !composing_)
      Resolve();
  }

  void FinishClosingForMenu() {
    if (!presented_ && covers_page()) {
      StopTransition();
      // Restoring Chromium focus here would dismiss the newly opened menu.
      HideOverlay(false);
    }
  }

  void SetAddingSplit(bool adding) {
    if (adding_split_ == adding)
      return;
    adding_split_ = adding;
    const auto placeholder =
        adding ? L"Add a Tab to Split View…" : L"Search or Enter URL…";
    input_.PlaceholderText(placeholder);
    Name(input_, adding ? L"Add a Tab to Split View" : L"Search or Enter URL");
  }

  void ApplyTheme(Windows::UI::Color surface) {
    panel_.Background(Brush(surface));
  }

  void Resize(double width, double height) {
    const bool resized = width != window_width_ || height != window_height_;
    window_width_ = width;
    panel_.Width(appearance::CommandBarWidth(width));
    window_height_ = height;
    if (resized)
      LayoutOverlay();
    ResizeResults();
  }

  void Open(const wchar_t* text,
            bool inline_overlay = false,
            HWND island_owner = nullptr) {
    CancelPendingInlineFocus();
    const bool was_presented = presented_;
    StopTransition();
    presented_ = true;
    input_.Text(text);
    Resolve();
    root_.Visibility(Visibility::Visible);
    const bool opening_island_popup =
        island_owner && !inline_overlay && popup_ && !popup_.IsOpen();
    if (opening_island_popup) {
      // The Island's popup TextBox cannot take focus until the popup is loaded.
      popup_opened_ =
          popup_.Opened(auto_revoke, [this, island_owner](auto&&, auto&&) {
            if (!presented_ || !popup_.IsOpen() ||
                GetForegroundWindow() != island_owner)
              return;
            input_.UpdateLayout();
            FocusInput();
          });
    }
    if (!inline_overlay)
      ShowPopup();
    root_.IsHitTestVisible(true);
    visibility_changed_(true, false);
    if (inline_overlay) {
      input_.UpdateLayout();
    }
    // The pinned child enters its own Island after this field is laid out.
    if (!(inline_overlay && island_owner) &&
        (!opening_island_popup || !covers_page()) &&
        (!island_owner || GetForegroundWindow() == island_owner)) {
      FocusInput();
    }
    if (!was_presented)
      Animate(true);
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

  void Dismiss(bool animate = true) {
    if (!presented_)
      return;
    CancelPendingInlineFocus();
    StopTransition();
    presented_ = false;
    composing_ = false;
    callbacks_.action(callbacks_.context, Action::kEndCommandSession, 0);
    root_.IsHitTestVisible(covers_page());
    if (!covers_page())
      visibility_changed_(false, true);
    if (animate)
      Animate(false);
    else
      HideOverlay();
  }

 private:
  void CancelPendingInlineFocus() {
    inline_focus_ticket_.reset();
    inline_loaded_.revoke();
  }

  void FocusInput() {
    input_.Focus(FocusState::Programmatic);
    input_.SelectAll();
  }

  void ShowPopup() {
    if (!popup_ || popup_.IsOpen() || !host_.XamlRoot())
      return;
    try {
      if (!popup_.Child()) {
        host_.Children().Clear();
        popup_.XamlRoot(host_.XamlRoot());
        popup_.Child(root_);
      }
      native_scrim_.Open();
      LayoutOverlay();
      popup_.IsOpen(true);
      if (popup_.IsConstrainedToRootBounds())
        UseInlineOverlay();
    } catch (const hresult_error&) {
      UseInlineOverlay();
    }
  }

  void UseInlineOverlay() {
    popup_opened_.revoke();
    native_scrim_.Close();
    if (popup_.IsOpen())
      popup_.IsOpen(false);
    popup_.Child(nullptr);
    popup_ = nullptr;
    root_.ClearValue(FrameworkElement::WidthProperty());
    root_.ClearValue(FrameworkElement::HeightProperty());
    if (host_.Children().Size() == 0)
      host_.Children().Append(root_);
    LayoutOverlay();
  }

  void HideOverlay(bool restore_focus = true) {
    popup_opened_.revoke();
    const bool was_popup = covers_page();
    root_.Visibility(Visibility::Collapsed);
    if (popup_ && popup_.IsOpen())
      popup_.IsOpen(false);
    native_scrim_.Close();
    if (was_popup)
      visibility_changed_(false, restore_focus);
  }

  void LayoutOverlay() {
    const double top = appearance::CommandBarTopInset(window_height_);
    if (native_scrim_.visible()) {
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

  void Resolve(int move = 0, bool clear_provider = false) {
    if (!result_)
      return;
    if (callbacks_.command_results) {
      if (presented_) {
        const auto text = input_.Text();
        callbacks_.command_results(
            callbacks_.context, text.c_str(), move, clear_provider, this,
            [](void* context, const CommandRowDisplay* rows, size_t count,
               const wchar_t* provider) {
              static_cast<CommandBar*>(context)->ShowRanked(rows, count,
                                                            provider);
            });
      }
      return;
    }
    bool valid = false;
    const auto text = input_.Text();
    const hstring label(
        callbacks_.resolve(callbacks_.context, text.c_str(), &valid));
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

  bool Submit(std::optional<size_t> index = {}, bool provider_only = false) {
    if (!presented_)
      return false;
    if (callbacks_.command_submit) {
      const auto result =
          callbacks_.command_submit(callbacks_.context, index.value_or(0),
                                    index.has_value(), provider_only);
      if (result == CommandResult::kDismiss) {
        Dismiss();
        return true;
      }
      if (result == CommandResult::kProvider) {
        input_.Text(L"");
        input_.Focus(FocusState::Programmatic);
        Resolve();
        return true;
      }
      Resolve();
      return !provider_only;
    }
    if (provider_only || !result_.IsEnabled())
      return false;
    Dismiss();
    callbacks_.submit(callbacks_.context);
    return true;
  }

  void ShowRanked(const CommandRowDisplay* rows,
                  size_t count,
                  const wchar_t* provider) {
    provider_.Text(provider);
    provider_.Visibility(*provider ? Visibility::Visible
                                   : Visibility::Collapsed);
    hint_.Visibility(count ? Visibility::Collapsed : Visibility::Visible);
    result_.Visibility(Visibility::Collapsed);
    ranked_scroll_.Visibility(count ? Visibility::Visible
                                    : Visibility::Collapsed);
    row_count_ = count;
    ResizeResults();
    ranked_.Children().Clear();
    for (size_t index = 0; index < count; ++index) {
      const auto& result = rows[index];
      const hstring action(result.action);
      const hstring title(result.title);
      const auto label =
          result.kind == CommandRowKind::kNavigation
              ? action
              : hstring(std::wstring(title) + L", " + std::wstring(action));
      auto button = style_.MakeButton(label);
      button.Height(appearance::kCommandBarRowHeight);
      button.HorizontalAlignment(HorizontalAlignment::Stretch);
      button.HorizontalContentAlignment(HorizontalAlignment::Stretch);
      button.Background(result.selected ? style_.result() : style_.clear());
      button.IsEnabled(result.enabled);
      Automation::AutomationProperties::SetItemStatus(
          button, result.selected ? L"Selected" : L"");
      Grid row;
      ColumnDefinition leading;
      leading.Width({32, GridUnitType::Pixel});
      row.ColumnDefinitions().Append(leading);
      row.ColumnDefinitions().Append(ColumnDefinition());
      ColumnDefinition trailing;
      trailing.Width({0, GridUnitType::Auto});
      row.ColumnDefinitions().Append(trailing);
      const wchar_t* glyph = L"\uE774";
      if (result.kind == CommandRowKind::kProvider ||
          (result.kind == CommandRowKind::kNavigation &&
           action != L"Open URL" && result.enabled))
        glyph = L"\uE721";
      else if (result.kind == CommandRowKind::kOpenTab)
        glyph = L"\uE8A7";
      else if (result.kind == CommandRowKind::kClosedTab ||
               result.kind == CommandRowKind::kHistory)
        glyph = L"\uE81C";
      auto icon = Glyph(glyph, 14);
      icon.Foreground(style_.secondary());
      icon.HorizontalAlignment(HorizontalAlignment::Left);
      row.Children().Append(icon);
      StackPanel text;
      text.VerticalAlignment(VerticalAlignment::Center);
      TextBlock heading;
      heading.Text(title);
      heading.FontSize(13);
      heading.TextTrimming(TextTrimming::CharacterEllipsis);
      text.Children().Append(heading);
      if (*result.detail) {
        TextBlock detail;
        detail.Text(result.detail);
        detail.FontSize(11);
        detail.TextTrimming(TextTrimming::CharacterEllipsis);
        detail.Foreground(style_.secondary());
        text.Children().Append(detail);
      }
      Grid::SetColumn(text, 1);
      row.Children().Append(text);
      TextBlock trailing_label;
      trailing_label.Text(action);
      trailing_label.FontSize(11);
      trailing_label.Margin({12, 0, 8, 0});
      trailing_label.VerticalAlignment(VerticalAlignment::Center);
      trailing_label.Foreground(style_.secondary());
      Grid::SetColumn(trailing_label, 2);
      row.Children().Append(trailing_label);
      button.Content(row);
      button.Click([this, index](auto&&, auto&&) { Submit(index); });
      ranked_.Children().Append(button);
      if (result.selected)
        button.StartBringIntoView();
    }
  }

  void ResizeResults() {
    ranked_scroll_.MaxHeight(std::max(
        0.0, appearance::CommandBarResultsHeight(window_height_, row_count_) -
                 2 * appearance::kCommandBarResultsPadding));
  }

  void StopTransition() {
    if (transition_) {
      transition_.Completed(completed_);
      transition_.Stop();
      transition_ = nullptr;
    }
    root_.Opacity(1);
    offset_.Y(0);
  }

  void Animate(bool showing) {
    using namespace Microsoft::UI::Xaml::Media::Animation;
    using Windows::UI::ViewManagement::UISettings;
    if (!showing && !UISettings().AnimationsEnabled()) {
      HideOverlay();
      return;
    }
    transition_ = Storyboard();
    const auto duration = std::chrono::milliseconds(
        showing ? appearance::kCommandBarOpenMilliseconds
                : appearance::kCommandBarCloseMilliseconds);
    auto append = [&](const DependencyObject& target, const wchar_t* property,
                      double from, double to) {
      DoubleAnimation animation;
      animation.From(
          box_value(from).as<Windows::Foundation::IReference<double>>());
      animation.To(box_value(to).as<Windows::Foundation::IReference<double>>());
      animation.Duration({duration, DurationType::TimeSpan});
      CubicEase ease;
      ease.EasingMode(EasingMode::EaseOut);
      animation.EasingFunction(ease);
      Storyboard::SetTarget(animation, target);
      Storyboard::SetTargetProperty(animation, property);
      transition_.Children().Append(animation);
    };
    append(root_, L"Opacity", showing ? 0 : 1, showing ? 1 : 0);
    if (showing && UISettings().AnimationsEnabled())
      append(offset_, L"Y", -6, 0);
    completed_ = transition_.Completed([this, showing](auto&&, auto&&) {
      if (!showing)
        HideOverlay();
    });
    transition_.Begin();
  }

  const UiCallbacks& callbacks_;
  std::function<void(bool, bool)> visibility_changed_;
  const SidebarStyle& style_;
  CommandScrim native_scrim_;
  Grid host_, root_;
  Microsoft::UI::Xaml::Controls::Primitives::Popup popup_{nullptr};
  Microsoft::UI::Xaml::Controls::Primitives::Popup::Opened_revoker
      popup_opened_;
  Border scrim_, panel_;
  TextBox input_;
  FrameworkElement::Loaded_revoker inline_loaded_;
  std::shared_ptr<int> inline_focus_ticket_;
  TextBlock hint_, query_, action_, provider_;
  StackPanel ranked_;
  ScrollViewer ranked_scroll_;
  Button result_{nullptr};
  FontIcon result_glyph_{nullptr};
  TranslateTransform offset_;
  Microsoft::UI::Xaml::Media::Animation::Storyboard transition_{nullptr};
  event_token completed_{};
  bool presented_ = false;
  bool composing_ = false;
  bool adding_split_ = false;
  double window_height_ = 0;
  double window_width_ = 0;
  size_t row_count_ = 0;
};

}  // namespace aven::winui

#endif

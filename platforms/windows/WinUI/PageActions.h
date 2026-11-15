#ifndef AVEN_WINDOWS_WINUI_PAGE_ACTIONS_H_
#define AVEN_WINDOWS_WINUI_PAGE_ACTIONS_H_

#include <algorithm>
#include <array>
#include <memory>
#include <string>

#include "../chromium/page_actions_bridge.h"
#include "CommandScrim.h"
#include "SidebarStyle.h"

namespace aven::winui {

class PageActions {
 public:
  PageActions(const SidebarStyle& style, HWND owner)
      : owner_(owner),
        anchor_(style.MakeButton(L"Page Actions", true)),
        scrim_(
            owner,
            this,
            [](void* context) {
              static_cast<PageActions*>(context)->Dismiss();
            },
            0.01) {
    anchor_.Content(Glyph(L"\uE9E9", 15));
    anchor_.Width(30);
    anchor_.Height(appearance::kSidebarHeaderButtonSize);
    anchor_.IsEnabled(false);
    ToolTipService::SetToolTip(anchor_, box_value(L"Page Actions"));
    anchor_.Click([this](auto&&, auto&&) {
      if (open_)
        Dismiss();
      else if (action_)
        action_(context_, PageAction::kOpen);
    });

    panel_.Padding({14, 12, 14, 12});
    panel_.CornerRadius(Radius(12));
    panel_.TabFocusNavigation(Input::KeyboardNavigationMode::Cycle);
    Name(panel_, L"Page Actions panel");
    panel_.KeyDown([this](auto&&, const Input::KeyRoutedEventArgs& event) {
      if (event.Key() == Windows::System::VirtualKey::Escape) {
        event.Handled(true);
        Dismiss();
      }
    });
    StackPanel body;
    body.Spacing(10);
    origin_.FontWeight(Windows::UI::Text::FontWeight{600});
    origin_.TextTrimming(TextTrimming::CharacterEllipsis);
    Grid header;
    header.ColumnDefinitions().Append(ColumnDefinition());
    ColumnDefinition close_column;
    close_column.Width({1, GridUnitType::Auto});
    header.ColumnDefinitions().Append(close_column);
    origin_.VerticalAlignment(VerticalAlignment::Center);
    header.Children().Append(origin_);
    auto close = style.MakeButton(L"Close Page Actions", true);
    close.Content(Glyph(L"\uE711", 12));
    close.Width(26);
    close.Height(24);
    close.Click([this](auto&&, auto&&) { Dismiss(); });
    Grid::SetColumn(close, 1);
    header.Children().Append(close);
    body.Children().Append(header);

    devtools_ = style.MakeButton(L"Developer Tools");
    devtools_.Background(style.address());
    devtools_.Height(34);
    devtools_.HorizontalAlignment(HorizontalAlignment::Stretch);
    devtools_.Content(box_value(L"Developer Tools"));
    devtools_.Visibility(Visibility::Collapsed);
    devtools_.Click([this](auto&&, auto&&) {
      if (open_ && action_)
        action_(context_, PageAction::kDevTools);
    });
    body.Children().Append(devtools_);

    Grid zoom;
    zoom.ColumnSpacing(6);
    for (int i = 0; i < 3; ++i)
      zoom.ColumnDefinitions().Append(ColumnDefinition());
    static constexpr std::array labels{L"Zoom Out", L"Reset Zoom", L"Zoom In"};
    static constexpr std::array glyphs{L"−", L"100%", L"+"};
    static constexpr std::array actions{
        PageAction::kZoomOut, PageAction::kResetZoom, PageAction::kZoomIn};
    for (int i = 0; i < 3; ++i) {
      auto button = style.MakeButton(labels[i]);
      button.Background(style.address());
      button.Height(32);
      button.HorizontalAlignment(HorizontalAlignment::Stretch);
      button.Content(box_value(glyphs[i]));
      ToolTipService::SetToolTip(button, box_value(labels[i]));
      const auto action = actions[i];
      button.Click([this, action](auto&&, auto&&) {
        if (open_ && action_)
          action_(context_, action);
      });
      zoom_[i] = button;
      Grid::SetColumn(button, i);
      zoom.Children().Append(button);
    }
    body.Children().Append(zoom);
    security_.TextWrapping(TextWrapping::Wrap);
    body.Children().Append(security_);
    panel_.Child(body);
  }

  ~PageActions() { Close(); }

  Button Anchor() const { return anchor_; }
  bool open() const { return static_cast<bool>(open_); }

  void Bind(void* context, PageActionCallback action) {
    context_ = context;
    action_ = action;
  }

  void Theme(Windows::UI::Color surface, ElementTheme theme, bool contrast) {
    panel_.RequestedTheme(contrast ? ElementTheme::Default : theme);
    using Windows::UI::ViewManagement::UIColorType;
    using Windows::UI::ViewManagement::UISettings;
    panel_.Background(
        Brush(contrast ? UISettings().GetColorValue(UIColorType::Background)
                       : surface));
    high_contrast_ = contrast;
    dark_ = theme == ElementTheme::Dark;
  }

  void Update(const PageActionDisplay* page) {
    anchor_.IsEnabled(page != nullptr);
    if (!page) {
      Close();
      return;
    }
    origin_.Text(page->origin);
    ToolTipService::SetToolTip(origin_, box_value(hstring(page->origin)));
    security_.Text(page->security);
    if (page->insecure && !high_contrast_) {
      security_.Foreground(dark_ ? Brush({255, 255, 179, 170})
                                 : Brush({255, 137, 36, 27}));
    } else {
      security_.ClearValue(TextBlock::ForegroundProperty());
    }
    const auto percent = std::to_wstring(page->zoom_percent) + L"%";
    if (open_ && ((!page->can_zoom_out &&
                   zoom_[0].FocusState() != FocusState::Unfocused) ||
                  (!page->can_zoom_in &&
                   zoom_[2].FocusState() != FocusState::Unfocused))) {
      zoom_[1].Focus(FocusState::Programmatic);
    }
    zoom_[0].IsEnabled(page->can_zoom_out);
    zoom_[2].IsEnabled(page->can_zoom_in);
    zoom_[1].Content(box_value(hstring(percent)));
    Name(zoom_[1], hstring(L"Reset Zoom, " + percent));
  }

  void SetDevTools(bool available) {
    if (open_ && !available &&
        devtools_.FocusState() != FocusState::Unfocused) {
      zoom_[1].Focus(FocusState::Programmatic);
    }
    devtools_.Visibility(available ? Visibility::Visible
                                   : Visibility::Collapsed);
  }

  bool Open() {
    if (!owner_ || !anchor_.IsEnabled() || !anchor_.XamlRoot() || open_)
      return false;
    try {
      using Microsoft::UI::Xaml::Controls::Primitives::Popup;
      popup_ = Popup();
      popup_.ShouldConstrainToRootBounds(false);
      popup_.IsLightDismissEnabled(false);
      popup_.XamlRoot(anchor_.XamlRoot());
      popup_.Child(panel_);
      if (!scrim_.Open() || !Place()) {
        Close();
        return false;
      }
      popup_.IsOpen(true);
      if (popup_.IsConstrainedToRootBounds()) {
        Close();
        return false;
      }
      open_ = std::make_shared<int>(0);
      panel_.UpdateLayout();
      if (zoom_[2].IsEnabled())
        zoom_[2].Focus(FocusState::Programmatic);
      else if (zoom_[0].IsEnabled())
        zoom_[0].Focus(FocusState::Programmatic);
      return true;
    } catch (const hresult_error&) {
      Close();
      return false;
    }
  }

  void Close() {
    open_.reset();
    foreground_check_pending_ = false;
    if (popup_) {
      popup_.IsOpen(false);
      popup_.Child(nullptr);
      popup_ = nullptr;
    }
    scrim_.Close();
  }

  void OnOwnerDeactivated() {
    if (!open_ || foreground_check_pending_)
      return;
    const auto check = [this, presentation = std::weak_ptr<int>(open_)] {
      if (presentation.expired())
        return;
      foreground_check_pending_ = false;
      const auto foreground = GetForegroundWindow();
      if (!popup_.IsOpen() ||
          (foreground != owner_ &&
           GetAncestor(foreground, GA_ROOTOWNER) != owner_)) {
        Close();
      }
    };
    // WinUI can notify before Windows has updated the foreground HWND.
    foreground_check_pending_ = true;
    if (!anchor_.DispatcherQueue().TryEnqueue(check))
      check();
  }

  void Reposition() {
    if (open_ && (!Place() || !scrim_.Place()))
      Dismiss();
  }

 private:
  void Dismiss() {
    if (open_ && action_)
      action_(context_, PageAction::kDismiss);
  }

  bool Place() const {
    const auto root = anchor_.XamlRoot();
    if (!root || !root.Content())
      return false;
    const auto transform = anchor_.TransformToVisual(root.Content());
    const auto point = transform.TransformPoint({0, 0});
    const double width = root.Size().Width;
    if (width < 20 || anchor_.ActualWidth() <= 0)
      return false;
    const double panel_width = std::min(304.0, width - 16);
    panel_.Width(panel_width);
    popup_.HorizontalOffset(
        std::clamp(point.X + anchor_.ActualWidth() - panel_width, 8.0,
                   width - panel_width - 8.0));
    popup_.VerticalOffset(point.Y + anchor_.ActualHeight() + 4);
    return true;
  }

  HWND owner_;
  Button anchor_;
  Border panel_;
  TextBlock origin_, security_;
  Button devtools_{nullptr};
  std::array<Button, 3> zoom_{{nullptr, nullptr, nullptr}};
  Microsoft::UI::Xaml::Controls::Primitives::Popup popup_{nullptr};
  CommandScrim scrim_;
  PageActionCallback action_ = nullptr;
  void* context_ = nullptr;
  std::shared_ptr<int> open_;
  bool foreground_check_pending_ = false;
  bool high_contrast_ = false;
  bool dark_ = false;
};

}  // namespace aven::winui

#endif

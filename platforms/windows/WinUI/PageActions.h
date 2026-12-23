#ifndef AVEN_WINDOWS_WINUI_PAGE_ACTIONS_H_
#define AVEN_WINDOWS_WINUI_PAGE_ACTIONS_H_

#include <algorithm>
#include <array>
#include <limits>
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
        copy_(style.MakeButton(L"Copy Link", true)),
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

    copy_.Content(NamedGlyph(L"doc.on.doc", 15));
    copy_.Width(30);
    copy_.Height(appearance::kSidebarHeaderButtonSize);
    copy_.IsEnabled(false);
    copy_.Visibility(Visibility::Collapsed);
    ToolTipService::SetToolTip(copy_, box_value(L"Copy Link"));
    copy_.Click([this](auto&&, auto&&) {
      if (copy_supported_ && copy_.IsEnabled() && !open_ && action_)
        action_(context_, PageAction::kCopyLink);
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
    origin_size_ =
        origin_.SizeChanged([this](auto&&, const SizeChangedEventArgs& event) {
          FitOrigin(event.NewSize().Width);
        });
    Grid header;
    header.ColumnDefinitions().Append(ColumnDefinition());
    ColumnDefinition connection_column;
    connection_column.Width({1, GridUnitType::Auto});
    header.ColumnDefinitions().Append(connection_column);
    ColumnDefinition close_column;
    close_column.Width({1, GridUnitType::Auto});
    header.ColumnDefinitions().Append(close_column);
    origin_.VerticalAlignment(VerticalAlignment::Center);
    header.Children().Append(origin_);
    connection_.Width(28);
    connection_.Height(28);
    Grid::SetColumn(connection_, 1);
    security_.FontFamily(SharedIconFont());
    security_.FontSize(17);
    security_.IsTextScaleFactorEnabled(false);
    security_.TextAlignment(TextAlignment::Center);
    security_.VerticalAlignment(VerticalAlignment::Center);
    connection_.Children().Append(security_);
    certificate_ = style.MakeButton(L"View Certificate", true);
    certificate_.Width(28);
    certificate_.Height(28);
    certificate_icon_ = NamedGlyph(L"info.circle", 17);
    Automation::AutomationProperties::SetAccessibilityView(
        certificate_icon_, Automation::Peers::AccessibilityView::Raw);
    certificate_.Content(certificate_icon_);
    certificate_.Visibility(Visibility::Collapsed);
    certificate_.Click([this](auto&&, auto&&) {
      if (open_ && action_ && can_inspect_ && !permission_token_ &&
          !password_token_ && !read_only_)
        action_(context_, PageAction::kCertificate);
    });
    connection_.Children().Append(certificate_);
    header.Children().Append(connection_);
    auto close = style.MakeButton(L"Close Page Actions", true);
    close_ = close;
    close.Content(Glyph(L"\uE711", 12));
    close.Width(26);
    close.Height(24);
    close.Click([this](auto&&, auto&&) { Dismiss(); });
    Grid::SetColumn(close, 2);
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
    normal_.Spacing(10);
    normal_.Children().Append(devtools_);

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
    normal_.Children().Append(zoom);
    body.Children().Append(normal_);
    permission_.Spacing(10);
    permission_.Visibility(Visibility::Collapsed);
    permission_origin_.TextWrapping(TextWrapping::Wrap);
    permission_embedding_.TextWrapping(TextWrapping::Wrap);
    permission_message_.TextWrapping(TextWrapping::Wrap);
    permission_.Children().Append(permission_origin_);
    permission_.Children().Append(permission_embedding_);
    permission_.Children().Append(permission_message_);
    static constexpr std::array permission_labels{L"Allow", L"Allow This Time",
                                                  L"Don't Allow"};
    for (int i = 0; i < 3; ++i) {
      auto button = style.MakeButton(permission_labels[i]);
      button.Background(style.address());
      button.Height(34);
      button.HorizontalAlignment(HorizontalAlignment::Stretch);
      button.Content(box_value(permission_labels[i]));
      button.Click([this, i](auto&&, auto&&) {
        if (open_ && password_token_ && password_action_) {
          password_action_(context_, password_token_, i == 0);
          return;
        }
        if (open_ && permission_token_ && permission_action_)
          permission_action_(context_, permission_token_,
                             static_cast<SitePermissionDecision>(i + 1));
      });
      permission_buttons_[i] = button;
      permission_.Children().Append(button);
    }
    permission_accent_ = style.accent();
    body.Children().Append(permission_);
    panel_.Child(body);
  }

  ~PageActions() {
    origin_.SizeChanged(origin_size_);
    Close();
  }

  Button Anchor() const { return anchor_; }
  Button CopyAnchor() const { return copy_; }
  bool open() const { return static_cast<bool>(open_); }
  bool OwnsPopup(const UIElement& child) const {
    return open_ && child == panel_;
  }

  void Bind(void* context, PageActionCallback action) {
    context_ = context;
    action_ = action;
    if (!action) {
      copy_supported_ = false;
      copy_.IsEnabled(false);
      copy_.Visibility(Visibility::Collapsed);
    }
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
    ApplyConnectionColor();
  }

  void Update(const PageActionDisplay* page,
              const PageConnectionDisplay* connection = nullptr) {
    anchor_.IsEnabled(page != nullptr);
    read_only_ = connection && connection->read_only;
    if (!page || read_only_) {
      SetPassword(nullptr, nullptr);
      SetPermission(nullptr, nullptr);
      SetDevTools(false);
    }
    if (!page) {
      Close();
      page_origin_ = hstring();
      SetOrigin({});
      SetCertificate(false);
      return;
    }
    page_origin_ = page->origin;
    if (!permission_token_ && !password_token_)
      SetOrigin(page_origin_);
    const std::wstring_view symbol =
        connection ? connection->symbol : L"info.circle";
    const auto glyph = icons::FontGlyph(symbol);
    security_.Text(glyph ? glyph : icons::FontGlyph(L"info.circle"));
    certificate_icon_.Glyph(security_.Text());
    insecure_ = page->insecure;
    warning_ = connection && connection->warning;
    secure_ = symbol == L"connection.secure";
    ApplyConnectionColor();
    const hstring title(page->security);
    const hstring detail(connection ? connection->detail : L"");
    const auto summary = detail.empty() ? title : title + L"\n" + detail;
    Name(security_, title);
    Automation::AutomationProperties::SetHelpText(security_, detail);
    ToolTipService::SetToolTip(security_, box_value(summary));
    Name(certificate_, title);
    Automation::AutomationProperties::SetHelpText(
        certificate_, detail.empty() ? hstring(L"View Certificate")
                                     : detail + L" View Certificate");
    ToolTipService::SetToolTip(certificate_,
                               box_value(summary + L"\nView Certificate"));
    SetCertificate(connection && connection->can_inspect);
    RefreshHeader();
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

  void SetCopy(bool available) {
    copy_supported_ = true;
    copy_.Visibility(Visibility::Visible);
    copy_.IsEnabled(available);
  }

  void SetCertificate(bool available) {
    can_inspect_ = available && !read_only_ && anchor_.IsEnabled();
    if (open_ && !can_inspect_ &&
        certificate_.FocusState() != FocusState::Unfocused)
      close_.Focus(FocusState::Programmatic);
    certificate_.Visibility(can_inspect_ ? Visibility::Visible
                                         : Visibility::Collapsed);
    security_.Visibility(can_inspect_ ? Visibility::Collapsed
                                      : Visibility::Visible);
  }

  void SetPermission(const SitePermissionDisplay* request,
                     SitePermissionCallback action) {
    if (!request && password_token_)
      return;
    if (request) {
      password_token_ = 0;
      password_action_ = nullptr;
    }
    const auto token = request ? request->token : 0;
    if (token != permission_token_)
      Close();
    permission_token_ = token;
    permission_action_ = action;
    RefreshHeader();
    const auto label = token ? L"Site Permission Request" : L"Page Actions";
    Name(anchor_, label);
    ToolTipService::SetToolTip(anchor_, box_value(label));
    if (token && !high_contrast_)
      anchor_.Foreground(permission_accent_);
    else
      anchor_.ClearValue(Control::ForegroundProperty());
    SetOrigin(request ? hstring(label) : page_origin_);
    if (!request)
      return;
    permission_origin_.Text(request->origin);
    permission_embedding_.Text(request->embedding);
    permission_embedding_.Visibility(
        *request->embedding ? Visibility::Visible : Visibility::Collapsed);
    permission_message_.Text(request->message);
    permission_buttons_[0].Content(box_value(hstring(request->allow)));
    Name(permission_buttons_[0], request->allow);
    permission_buttons_[2].Content(box_value(hstring(request->block)));
    Name(permission_buttons_[2], request->block);
    permission_buttons_[1].Visibility(
        request->allows_once ? Visibility::Visible : Visibility::Collapsed);
    for (auto& button : permission_buttons_)
      button.IsEnabled(request->can_decide);
    if (open_)
      Place();
  }

  void SetPassword(const PasswordPromptDisplay* request,
                   PasswordPromptCallback action) {
    const auto token = request ? request->token : 0;
    if (token != password_token_)
      Close();
    const bool was_password = password_token_ != 0;
    password_token_ = token;
    password_action_ = action;
    if (!token) {
      if (was_password && !permission_token_)
        SetPermission(nullptr, nullptr);
      return;
    }
    RefreshHeader();
    const auto title =
        request->update ? L"Update password?" : L"Save password?";
    Name(anchor_, title);
    ToolTipService::SetToolTip(anchor_, box_value(title));
    if (!high_contrast_)
      anchor_.Foreground(permission_accent_);
    SetOrigin(title);
    permission_origin_.Text(request->origin);
    permission_embedding_.Visibility(Visibility::Collapsed);
    permission_message_.Text(
        L"This login will be saved in the current Aven profile.");
    const auto save = request->update ? L"Update Password" : L"Save Password";
    permission_buttons_[0].Content(box_value(save));
    Name(permission_buttons_[0], save);
    permission_buttons_[0].IsEnabled(request->can_save);
    permission_buttons_[1].Visibility(Visibility::Collapsed);
    permission_buttons_[2].Content(box_value(L"Cancel"));
    Name(permission_buttons_[2], L"Cancel");
    permission_buttons_[2].IsEnabled(true);
    if (open_)
      Place();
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
      if (permission_token_ || password_token_ || read_only_)
        close_.Focus(FocusState::Programmatic);
      else if (zoom_[2].IsEnabled())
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
          (foreground != owner_ && GetWindow(foreground, GW_OWNER) != owner_)) {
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
  friend struct SidebarSpacesTest;

  void RefreshHeader() {
    const bool prompt = permission_token_ || password_token_;
    connection_.Visibility(prompt ? Visibility::Collapsed
                                  : Visibility::Visible);
    normal_.Visibility(prompt || read_only_ ? Visibility::Collapsed
                                            : Visibility::Visible);
    permission_.Visibility(prompt ? Visibility::Visible
                                  : Visibility::Collapsed);
  }

  void SetOrigin(const hstring& origin) {
    if (full_origin_ == origin)
      return;
    full_origin_ = origin;
    Name(origin_, origin);
    ToolTipService::SetToolTip(origin_, box_value(origin));
    FitOrigin(origin_.ActualWidth());
  }

  void FitOrigin(double width) {
    if (width <= 0 || full_origin_.empty() || permission_token_ ||
        password_token_) {
      origin_.Text(full_origin_);
      return;
    }
    // Chromium serializes origins as ASCII, including punycode. Preserve the
    // trailing domain and port as well as the scheme at narrow widths.
    TextBlock measure;
    measure.FontFamily(origin_.FontFamily());
    measure.FontSize(origin_.FontSize());
    measure.FontWeight(origin_.FontWeight());
    const auto fits = [&](const hstring& text) {
      measure.Text(text);
      constexpr auto infinite = std::numeric_limits<float>::infinity();
      measure.Measure({infinite, infinite});
      return measure.DesiredSize().Width <= width;
    };
    if (fits(full_origin_)) {
      origin_.Text(full_origin_);
      return;
    }
    const std::wstring_view source(full_origin_);
    const auto truncate = [&](size_t count) {
      const auto suffix = (count + 1) / 2;
      return hstring(std::wstring(source.substr(0, count - suffix)) + L"…" +
                     std::wstring(source.substr(source.size() - suffix)));
    };
    size_t low = 0, high = source.size();
    while (low + 1 < high) {
      const auto mid = (low + high) / 2;
      if (fits(truncate(mid)))
        low = mid;
      else
        high = mid;
    }
    origin_.Text(truncate(low));
  }

  void ApplyConnectionColor() {
    if (high_contrast_ || (!secure_ && !insecure_)) {
      security_.ClearValue(TextBlock::ForegroundProperty());
      certificate_icon_.ClearValue(IconElement::ForegroundProperty());
      return;
    }
    const auto color =
        secure_
            ? (dark_ ? Brush({255, 102, 223, 154}) : Brush({255, 0, 105, 58}))
        : warning_
            ? (dark_ ? Brush({255, 255, 190, 92}) : Brush({255, 147, 75, 0}))
            : (dark_ ? Brush({255, 255, 179, 170}) : Brush({255, 150, 35, 28}));
    security_.Foreground(color);
    certificate_icon_.Foreground(color);
  }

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
  Button copy_;
  bool copy_supported_ = false;
  Border panel_;
  TextBlock origin_, security_;
  winrt::event_token origin_size_{};
  Grid connection_;
  FontIcon certificate_icon_{nullptr};
  hstring page_origin_, full_origin_;
  bool can_inspect_ = false;
  bool read_only_ = false;
  bool insecure_ = false;
  bool warning_ = false;
  bool secure_ = false;
  Button devtools_{nullptr};
  Button certificate_{nullptr}, close_{nullptr};
  StackPanel normal_, permission_;
  TextBlock permission_origin_, permission_embedding_, permission_message_;
  std::array<Button, 3> permission_buttons_{{nullptr, nullptr, nullptr}};
  SolidColorBrush permission_accent_{nullptr};
  uint64_t permission_token_ = 0;
  uint64_t password_token_ = 0;
  PasswordPromptCallback password_action_ = nullptr;
  SitePermissionCallback permission_action_ = nullptr;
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

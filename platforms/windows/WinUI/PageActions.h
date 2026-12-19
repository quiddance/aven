#ifndef AVEN_WINDOWS_WINUI_PAGE_ACTIONS_H_
#define AVEN_WINDOWS_WINUI_PAGE_ACTIONS_H_

#include <algorithm>
#include <array>
#include <memory>
#include <string>
#include <vector>
#include <objidl.h>
#include <shcore.h>
#include <winrt/Microsoft.UI.Xaml.Media.Imaging.h>
#include <winrt/Windows.Storage.Streams.h>

#include "../chromium/page_actions_bridge.h"
#include "CommandScrim.h"
#include "PopoverMotion.h"
#include "ReaderView.h"
#include "SidebarStyle.h"

namespace aven::winui {

class PageActions {
 public:
  static UIElement MediaArtwork(const std::vector<uint8_t>& png) {
    return Artwork(png, L"globe");
  }
  PageActions(const SidebarStyle& style, HWND owner)
      : owner_(owner),
        anchor_(
            style.MakeAddressButton(L"Page Actions", L"slider.horizontal.3")),
        copy_(style.MakeAddressButton(L"Copy Link", L"link")),
        reader_anchor_(style.MakeAddressButton(L"Enter Reader Mode", L"book")),
        reader_secondary_(style.secondary()),
        scrim_(
            owner,
            this,
            [](void* context) {
              static_cast<PageActions*>(context)->Dismiss();
            },
            0.01),
        style_(style) {
    anchor_.IsEnabled(false);
    ToolTipService::SetToolTip(anchor_, box_value(L"Page Actions"));
    anchor_.Click([this](auto&&, auto&&) {
      if (retiring_)
        Resume();
      else if (open_)
        Dismiss();
      else if (action_)
        action_(context_, PageAction::kOpen);
    });

    // Both book glyphs sit one DIP low. Preserve the hit area.
    reader_anchor_.Padding({0, 0, 0, 2});
    reader_anchor_.Visibility(Visibility::Collapsed);
    reader_anchor_.Click([this](auto&&, auto&&) {
      if (action_ && !open_ &&
          reader_anchor_.Visibility() == Visibility::Visible)
        action_(context_, PageAction::kToolbarReader);
    });

    copy_.IsEnabled(false);
    copy_.Visibility(Visibility::Collapsed);
    ToolTipService::SetToolTip(copy_, box_value(L"Copy Link"));
    copy_.Click([this](auto&&, auto&&) {
      if (copy_supported_ && copy_.IsEnabled() && !open_ && action_)
        action_(context_, PageAction::kCopyLink);
    });

    panel_.RenderTransform(offset_);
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
    auto& body = body_;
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
    close_ = close;
    close.Content(Glyph(L"\uE711", 12));
    close.Width(26);
    close.Height(24);
    close.Click([this](auto&&, auto&&) { Dismiss(); });
    Grid::SetColumn(close, 1);
    header.Children().Append(close);
    body.Children().Append(header);

    prompt_header_ = header;
    Visible(header, false);
    body.Children().Append(normal_);
    BuildTools();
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
    accent_ = style.accent();
    body.Children().Append(permission_);
  }

  ~PageActions() { Close(); }

  void SetTools(const PageToolBinding& tools) {
    if (tools.toolbar) {
      toolbar_tools_ = tools;
      ToolModel snapshot;
      tools.perform(tools.owner, tools.generation, PageTool::kReadPins, L"",
                    false, &snapshot, ToolModel::Read);
      RenderPins(snapshot);
    } else
      tools_ = tools;
  }
  const std::array<Button, 3>& ExtensionPins() const { return extension_pins_; }
  Button Anchor() const { return anchor_; }
  Button CopyAnchor() const { return copy_; }
  Button ReaderAnchor() const { return reader_anchor_; }
  bool open() const { return static_cast<bool>(open_); }
  bool OwnsReader(const UIElement& child) const {
    return reader_.OwnsPopup(child);
  }

  bool OwnsPopup(const UIElement& child) const {
    return open_ && child == panel_;
  }

  void Bind(void* context, PageActionCallback action) {
    context_ = context;
    action_ = action;
    if (!action) {
      Close();
      reader_.Close();
      reader_button_.Visibility(Visibility::Collapsed);
      reader_anchor_.Visibility(Visibility::Collapsed);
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
    reader_.Theme(theme, contrast);
    high_contrast_ = contrast;
    dark_ = theme == ElementTheme::Dark;
  }

  void Update(const PageActionDisplay* page) {
    anchor_.IsEnabled(page != nullptr);
    if (!page) {
      toolbar_tools_ = {};
      RenderPins(ToolModel{});
      SetPassword(nullptr, nullptr);
      SetPermission(nullptr, nullptr);
      SetCertificate(false);
      Close();
      return;
    }
    if (retiring_ && origin_.Text() != page->origin)
      Close();
    origin_.Text(page->origin);
    ToolTipService::SetToolTip(origin_, box_value(hstring(page->origin)));
    security_.Text(page->security);
    insecure_ = page->insecure;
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

  bool SetReader(const ReaderDisplay& data, const ReaderBlockDisplay* blocks) {
    if (data.event == ReaderEvent::kLayout)
      return reader_.Layout(data);
    const bool show = data.event == ReaderEvent::kShow;
    if (show) {
      if (!reader_.Show(data, blocks, anchor_, context_, action_,
                        high_contrast_))
        return false;
    } else {
      reader_.Close();
    }
    const bool available = data.event != ReaderEvent::kUnavailable;
    if (available) {
      const hstring title(show ? L"Exit Reader Mode" : L"Enter Reader Mode");
      Name(reader_anchor_, title);
      ToolTipService::SetToolTip(reader_anchor_, box_value(title));
      reader_anchor_.Content(NamedGlyph(show ? L"book.fill" : L"book"));
      reader_anchor_.Foreground(show ? accent_ : reader_secondary_);
    }
    reader_anchor_.Visibility(available ? Visibility::Visible
                                        : Visibility::Collapsed);
    const hstring label(show ? L"Exit Reader Mode" : L"Reader Mode");
    Name(reader_button_, label);
    reader_label_.Text(label);
    reader_button_.Visibility(Visibility::Visible);
    reader_button_.IsEnabled(available);
    return true;
  }

  void SetDevTools(bool available) {
    if (open_ && !available &&
        devtools_.FocusState() != FocusState::Unfocused) {
      zoom_[1].Focus(FocusState::Programmatic);
    }
    devtools_.IsEnabled(available);
  }

  void SetCopy(bool available) {
    copy_supported_ = true;
    copy_.Visibility(Visibility::Visible);
    copy_.IsEnabled(available);
  }

  void SetCertificate(bool available) {
    if (open_ && !available &&
        certificate_.FocusState() != FocusState::Unfocused)
      zoom_[1].Focus(FocusState::Programmatic);
    certificate_.IsHitTestVisible(available);
    certificate_.IsTabStop(available);
    Name(certificate_,
         available ? hstring(L"View Certificate") : security_.Text());
    ToolTipService::SetToolTip(
        certificate_, available ? box_value(L"View Certificate") : nullptr);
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
    Visible(prompt_header_, token != 0);
    normal_.Visibility(token ? Visibility::Collapsed : Visibility::Visible);
    permission_.Visibility(token ? Visibility::Visible : Visibility::Collapsed);
    const auto label = token ? L"Site Permission Request" : L"Page Actions";
    Name(anchor_, label);
    ToolTipService::SetToolTip(anchor_, box_value(label));
    if (token && !high_contrast_)
      anchor_.Foreground(accent_);
    else
      anchor_.ClearValue(Control::ForegroundProperty());
    if (!request)
      return;
    origin_.Text(L"Site Permission Request");
    ToolTipService::SetToolTip(origin_, box_value(L"Site Permission Request"));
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
    Visible(prompt_header_, true);
    normal_.Visibility(Visibility::Collapsed);
    permission_.Visibility(Visibility::Visible);
    const auto title =
        request->update ? L"Update password?" : L"Save password?";
    Name(anchor_, title);
    ToolTipService::SetToolTip(anchor_, box_value(title));
    if (!high_contrast_)
      anchor_.Foreground(accent_);
    origin_.Text(title);
    ToolTipService::SetToolTip(origin_, box_value(title));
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
      if (!permission_token_ && !password_token_)
        motion_.Prepare(panel_, offset_);
      else {
        panel_.IsHitTestVisible(true);
        panel_.Opacity(1);
        offset_.Y(0);
      }
      if (!permission_token_ && !password_token_)
        PresentTools();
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
      if (!permission_token_ && !password_token_)
        motion_.Play(panel_, offset_, true, [] {});
      FocusPanel();
      if (!permission_token_ && !password_token_)
        BeginCounts();
      return true;
    } catch (const hresult_error&) {
      Close();
      return false;
    }
  }

  void Dismiss() {
    if (!open_ || !action_ || retiring_)
      return;
    if (!permission_token_ && !password_token_ && BackFromTools()) {
      return;
    }
    if (permission_token_ || password_token_ || !SidebarAnimationsEnabled()) {
      action_(context_, PageAction::kDismiss);
      return;
    }
    // Keep the native owner until the popup can release focus. It validates
    // the original document again before restoring the page's caret.
    retiring_ = true;
    panel_.IsHitTestVisible(false);
    motion_.HideAccessibility(panel_);
    motion_.Play(panel_, offset_, false, [this] {
      if (retiring_ && action_)
        action_(context_, PageAction::kDismiss);
    });
  }

  void Close() {
    retiring_ = false;
    open_.reset();
    ClearTools();
    foreground_check_pending_ = false;
    motion_.Stop();
    if (popup_) {
      popup_.IsOpen(false);
      popup_.Child(nullptr);
      popup_ = nullptr;
    }
    motion_.RestoreAccessibility();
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
  void FocusPanel() {
    if (permission_token_ || password_token_)
      close_.Focus(FocusState::Programmatic);
    else if (zoom_[2].IsEnabled())
      zoom_[2].Focus(FocusState::Programmatic);
    else if (zoom_[0].IsEnabled())
      zoom_[0].Focus(FocusState::Programmatic);
  }

  void Resume() {
    retiring_ = false;
    motion_.RestoreAccessibility();
    panel_.IsHitTestVisible(true);
    motion_.Play(panel_, offset_, true, [] {});
    FocusPanel();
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
    scroll_.MaxHeight(std::max(
        72.0, root.Size().Height - point.Y - anchor_.ActualHeight() - 44.0));
    popup_.HorizontalOffset(
        std::clamp(point.X + anchor_.ActualWidth() - panel_width, 8.0,
                   width - panel_width - 8.0));
    popup_.VerticalOffset(point.Y + anchor_.ActualHeight() + 4);
    return true;
  }

  HWND owner_;
  Button anchor_;
  Button copy_;
  Button reader_anchor_;
  SolidColorBrush reader_secondary_;
  bool copy_supported_ = false;
  Border panel_;
  TranslateTransform offset_;
  PopoverMotion motion_;
  TextBlock origin_, security_;
  Button devtools_{nullptr};
  Button reader_button_{nullptr};
  ReaderView reader_;
  Button certificate_{nullptr}, close_{nullptr};
  StackPanel normal_, permission_;
  TextBlock permission_origin_, permission_embedding_, permission_message_;
  std::array<Button, 3> permission_buttons_{{nullptr, nullptr, nullptr}};
  SolidColorBrush accent_{nullptr};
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
  bool retiring_ = false;
  bool foreground_check_pending_ = false;
  bool high_contrast_ = false;
  bool dark_ = false;
  Grid prompt_header_{nullptr};
#include "PageTools.h"
};

}  // namespace aven::winui

#endif

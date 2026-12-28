#ifndef AVEN_WINDOWS_WINUI_PAGE_ACTIONS_H_
#define AVEN_WINDOWS_WINUI_PAGE_ACTIONS_H_

#include <algorithm>
#include <array>
#include <limits>
#include <memory>
#include <string>
#include <utility>
#include <vector>
#include <objidl.h>
#include <shcore.h>
#include <winrt/Microsoft.UI.Xaml.Media.Imaging.h>
#include <winrt/Windows.Storage.Streams.h>

#include "../chromium/page_actions_bridge.h"
#include "CommandScrim.h"
#include "ExtensionToolbarLayout.h"
#include "PopoverMotion.h"
#include "PopoverPolicy.h"
#include "ReaderView.h"
#include "SidebarIcons.h"
#include "SidebarStyle.h"
#include "TitleBar.h"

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
        copy_(style.MakeCopyLinkButton()),
        reader_anchor_(style.MakeAddressButton(L"Enter Reader Mode", L"book")),
        reader_secondary_(style.secondary()),
        scrim_(
            owner,
            this,
            [](void* context) {
              static_cast<PageActions*>(context)->Dismiss();
            },
            0.01,
            [](void* context, bool released) {
              static_cast<PageActions*>(context)->FinishOutsideInput(released);
            }),
        style_(style) {
    anchor_unloaded_ = anchor_.Unloaded(auto_revoke, [this](auto&&, auto&&) {
      if (open_)
        Retire();
    });
    anchor_.IsEnabled(false);
    ToolTipService::SetToolTip(anchor_, box_value(L"Page Actions"));
    anchor_.Click([this](auto&&, auto&&) {
      if (retiring_ && !scrim_.input_pending() && !permission_token_ && !password_token_)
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
    panel_.PreviewKeyDown(
        [this](auto&&, const Input::KeyRoutedEventArgs& event) {
          if (retiring_)
            event.Handled(true);
        });
    panel_.KeyDown([this](auto&&, const Input::KeyRoutedEventArgs& event) {
      if (event.Key() == Windows::System::VirtualKey::Escape && !composing()) {
        event.Handled(true);
        Escape();
      }
    });
    auto& body = overview_;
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
    Grid identity;
    ColumnDefinition icon;
    icon.Width({1, GridUnitType::Auto});
    identity.ColumnDefinitions().Append(icon);
    identity.ColumnDefinitions().Append(ColumnDefinition());
    icon_.Margin({0, 0, 8, 0});
    icon_.VerticalAlignment(VerticalAlignment::Center);
    icon_.Visibility(Visibility::Collapsed);
    icon_foreground_ = style.secondary();
    identity.Children().Append(icon_);
    Grid::SetColumn(origin_, 1);
    identity.Children().Append(origin_);
    header.Children().Append(identity);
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
      if (open_ && !retiring_ && action_ && can_inspect_ &&
          !permission_token_ && !password_token_ && !read_only_)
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
        if (retiring_)
          return;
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
    UpdateTools(nullptr);
  }

  ~PageActions() {
    tool_life_.reset();
    if (popup_timer_)
      popup_timer_.Stop();
    extension_menu_.Hide();
    origin_.SizeChanged(origin_size_);
    Close();
  }

  void SetTools(const PageToolBinding* binding) {
    if (!binding) {
      toolbar_tools_ = {};
      RenderPins(ToolModel{});
      return;
    }
    if (!binding->toolbar) {
      notify_closed_ = true;
      tools_ = *binding;
      return;
    }
    toolbar_tools_ = *binding;
    RefreshPins();
  }

  const std::array<Button, 3>& ExtensionPins() const { return extension_pins_; }
  StackPanel ExtensionStrip() const { return extension_strip_; }
  void FitExtensions(double width) {
    extension_capacity_ =
        ExtensionToolbarLayout::PinCapacity(width, launcher_.Width());
    FitPins();
  }
  std::function<bool()> can_use_extensions;
  Button Anchor() const { return anchor_; }
  Button CopyAnchor() const { return copy_; }
  Button ReaderAnchor() const { return reader_anchor_; }
  bool open() const { return static_cast<bool>(open_); }
  bool composing() const {
    return open_ && section_ == Section::kCSS &&
           !ResolvePopover(PopoverKind::kClick, PopoverKind::kNone,
                           css_composing_)
                .handles_escape;
  }
  bool OwnsReader(const UIElement& child) const {
    return reader_.OwnsPopup(child);
  }
  bool DismissReader() {
    if (!reader_showing_ || open_ || !action_)
      return false;
    action_(context_, PageAction::kExitReader);
    return true;
  }

  bool OwnsPopup(const UIElement& child) const {
    return open_ && child == panel_;
  }

  void Bind(void* context, PageActionCallback action) {
    context_ = context;
    action_ = action;
    if (!action) {
      SetTools(nullptr);
      Close();
      reader_.Close();
      reader_showing_ = false;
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
    if (contrast)
      failure_.ClearValue(TextBlock::ForegroundProperty());
    else
      failure_.Foreground(dark_ ? Brush({255, 255, 179, 170})
                                : Brush({255, 150, 35, 28}));
    ApplyConnectionColor();
  }

  void Update(const PageActionDisplay* page,
              const PageConnectionDisplay* connection = nullptr,
              const PageToolsDisplay* tools = nullptr) {
    if (retiring_ && page && page_origin_ != page->origin)
      Retire();
    anchor_.IsEnabled(page != nullptr);
    read_only_ = connection && connection->read_only;
    UpdateTools(page && !read_only_ ? tools : nullptr);
    if (!page || read_only_) {
      SetTools(nullptr);
      SetReader(ReaderDisplay{}, nullptr);
      SetPassword(nullptr, nullptr);
      SetPermission(nullptr, nullptr);
      SetDevTools(false);
    }
    if (!page) {
      Close();
      page_origin_ = hstring();
      detail_host_.Text(L"");
      SetOrigin({});
      SetCertificate(false);
      return;
    }
    page_origin_ = page->origin;
    detail_host_.Text(page_origin_);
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
    if (open_ && section_ == Section::kOverview &&
        ((!page->can_zoom_out &&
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

  void SetReaderShortcut(const hstring& label) {
    reader_shortcut_ = label;
    const auto title =
        reader_showing_ ? L"Exit Reader Mode" : L"Enter Reader Mode";
    SetButtonShortcutHint(reader_anchor_, title, label);
    Automation::AutomationProperties::SetAcceleratorKey(reader_button_, label);
  }

  bool SetReader(const ReaderDisplay& data, const ReaderBlockDisplay* blocks) {
    if (data.event != ReaderEvent::kUnavailable && (!action_ || read_only_))
      return false;
    if (data.event == ReaderEvent::kLayout)
      return reader_.Layout(data);
    const bool show = data.event == ReaderEvent::kShow;
    if (show) {
      if (!reader_.Show(data, blocks, anchor_, context_, action_,
                        high_contrast_)) {
        reader_.Close();
        return false;
      }
    } else {
      reader_.Close();
    }
    reader_showing_ = show;
    if (show)
      HidePlayback();
    const bool available = data.event != ReaderEvent::kUnavailable;
    if (available) {
      const hstring title(show ? L"Exit Reader Mode" : L"Enter Reader Mode");
      Name(reader_anchor_, title);
      SetButtonShortcutHint(reader_anchor_, title.c_str(), reader_shortcut_);
      reader_anchor_.Content(NamedGlyph(show ? L"book.fill" : L"book"));
      reader_anchor_.Foreground(show ? permission_accent_ : reader_secondary_);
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
    if (open_ && section_ == Section::kOverview && !available &&
        devtools_.FocusState() != FocusState::Unfocused) {
      zoom_[1].Focus(FocusState::Programmatic);
    }
    devtools_.IsEnabled(available);
    devtools_.Visibility((available || has_tools_) ? Visibility::Visible
                                                   : Visibility::Collapsed);
  }

  void SetCopy(bool available) {
    copy_supported_ = true;
    copy_.Visibility(Visibility::Visible);
    copy_.IsEnabled(available);
  }

  void SetCertificate(bool available) {
    can_inspect_ = available && !read_only_ && anchor_.IsEnabled();
    if (open_ && section_ == Section::kOverview && !can_inspect_ &&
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
      Retire();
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
    if (open_ && !Place())
      Retire();
  }

  void SetPassword(const PasswordPromptDisplay* request,
                   PasswordPromptCallback action) {
    const auto token = request ? request->token : 0;
    if (token != password_token_)
      Retire();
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
    if (open_ && !Place())
      Retire();
  }

  bool Open() {
    if (!owner_ || !anchor_.IsEnabled() || !anchor_.XamlRoot() || open_)
      return false;
    const auto policy = ResolvePopover(permission_token_ || password_token_
                                           ? PopoverKind::kPriority
                                           : PopoverKind::kClick);
    if (!policy.takes_precedence || !policy.consumes_outside)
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
      const auto opening = std::weak_ptr<int>(open_);
      panel_.UpdateLayout();
      if (opening.expired())
        return false;
      if (!permission_token_ && !password_token_)
        motion_.Play(panel_, offset_, true, [] {});
      FocusPanel();
      if (opening.expired())
        return false;
      if (!permission_token_ && !password_token_)
        BeginCounts();
      return true;
    } catch (const hresult_error&) {
      Close();
      return false;
    }
  }

  void Escape() {
    if (!open_ || retiring_ || composing())
      return;
    if (!permission_token_ && !password_token_ && BackFromTools())
      return;
    Dismiss();
  }

  void Dismiss() {
    if (!open_ || !action_ || retiring_)
      return;
    FinishSlide();
    if (permission_token_ || password_token_) {
      // Decisions skip motion. Hide immediately but wait for the shield
      // to release capture before Chromium checks the return-focus owner.
      if (!scrim_.input_pending()) {
        action_(context_, PageAction::kDismiss);
        return;
      }
      retiring_ = faded_ = true;
      panel_.IsHitTestVisible(false);
      motion_.HideAccessibility(panel_);
      panel_.Opacity(0);
      return;
    }
    // Keep the native owner until the popup can release focus. It validates
    // the original document again before restoring the page's caret.
    retiring_ = true;
    panel_.IsHitTestVisible(false);
    motion_.HideAccessibility(panel_);
    motion_.Play(panel_, offset_, false, [this] {
      if (retiring_) {
        faded_ = true;
        FinishDismissal();
      }
    });
  }

  void FinishOutsideInput(bool released) {
    if (!open_)
      return;
    if (!released) {
      Retire();
      return;
    }
    FinishDismissal();
  }

  void FinishDismissal() {
    // A held press outlives the fade. Native focus restoration rejects a
    // captured pointer, so let the last of the two completions notify it.
    if (retiring_ && faded_ && !scrim_.input_pending() && action_) {
      faded_ = false;
      action_(context_, PageAction::kDismiss);
    }
  }

  // WinUI can retire a popup independently when its window loses activation
  // or another surface opens. Only v2 tool owners know this notification.
  // Tell them before detaching XAML can run focus and activation handlers.
  void Retire() {
    if (open_ && notify_closed_ && action_)
      action_(context_, PageAction::kPanelClosed);
    Close();
  }

  void Close() {
    notify_closed_ = false;
    retiring_ = false;
    faded_ = false;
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
    scrim_.CloseAfterInput();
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
        Retire();
      }
    };
    // WinUI can notify before Windows has updated the foreground HWND.
    foreground_check_pending_ = true;
    if (!anchor_.DispatcherQueue().TryEnqueue(check))
      check();
  }

  void Reposition() {
    if (open_ && (!Place() || !scrim_.Place()))
      Retire();
  }

 private:
  friend struct SidebarSpacesTest;

  static void Label(const Button& button, const hstring& label) {
    Name(button, label);
    ToolTipService::SetToolTip(button, box_value(label));
  }

  void Invoke(PageAction action) {
    if (open_ && !retiring_ && action_ && section_ == Section::kOverview &&
        !read_only_ && !permission_token_ && !password_token_)
      action_(context_, action);
  }

  void HidePlayback() {
    playback_.Visibility(Visibility::Collapsed);
    playback_.IsExpanded(false);
    playback_detail_.Text(L"");
    model_.playback.clear();
  }

  void UpdateTools(const PageToolsDisplay* tools) {
    has_tools_ = tools != nullptr;
    private_page_ = tools && tools->is_private;
    if (!tools || private_page_)
      HidePlayback();
    const auto visible = tools ? Visibility::Visible : Visibility::Collapsed;
    share_.Visibility(visible);
    save_.Visibility(visible);
    print_.Visibility(visible);
    media_.Visibility(visible);
    private_note_.Visibility(tools && tools->is_private
                                 ? Visibility::Visible
                                 : Visibility::Collapsed);
    Grid::SetColumn(devtools_, tools ? 3 : 0);
    Grid::SetColumnSpan(devtools_, tools ? 1 : 4);
    if (!tools) {
      icons_.Clear();
      icon_.Child(nullptr);
      icon_visual_ = {};
      icon_.Visibility(Visibility::Collapsed);
      Fail(L"");
      return;
    }
    const SidebarFaviconDisplay icon{
        "page", 0, 1, L"", tools->favicon, tools->favicon_size, nullptr, 0};
    if (icons_.Replace(std::span(&icon, 1), [](const auto&) { return true; })) {
      const auto image =
          icons_.Refresh(icon_visual_, "page", 0, 1, L"", 20, icon_foreground_);
      if (icon_.Child() != image)
        icon_.Child(image);
    } else {
      icons_.Clear();
      icon_visual_ = {};
      icon_.Child(NamedGlyph(L"globe", 20));
    }
    const auto output = [](const Button& button, bool enabled,
                           const wchar_t* label, const wchar_t* reason) {
      button.IsEnabled(enabled);
      Automation::AutomationProperties::SetHelpText(button,
                                                    enabled ? L"" : reason);
      ToolTipService::SetToolTip(button,
                                 box_value(hstring(enabled ? label : reason)));
    };
    output(share_, tools->can_share, L"Share Page",
           tools->is_private ? L"Sharing is unavailable in private windows"
                             : L"Windows cannot share this page");
    output(save_, tools->can_save, L"Save Page",
           L"This document or its policy does not allow saving");
    output(print_, tools->can_print, L"Print",
           L"Printing is unavailable for this document or its policy");
    media_.IsEnabled(tools->can_mute);
    muted_ = tools->muted;
    const auto label = muted_ ? L"Unmute Tab" : L"Mute Tab";
    media_label_.Text(label);
    Label(media_, label);
    settings_.IsEnabled(!private_page_ && tools->site_settings);
    const auto was_reflecting = std::exchange(reflecting_, true);
    model_.ads = tools->allow_ads;
    model_.trackers = tools->allow_trackers;
    ads_switch_.IsOn(model_.ads);
    trackers_switch_.IsOn(model_.trackers);
    reflecting_ = was_reflecting;
    ads_switch_.IsEnabled(tools->blocking && tools->block_ads);
    trackers_switch_.IsEnabled(tools->blocking && tools->block_trackers);
    const wchar_t* reason =
        !tools->block_ads && !tools->block_trackers
            ? L"Ad and tracker blocking are off in Settings → Privacy."
        : !tools->block_ads ? L"Ad blocking is off in Settings → Privacy."
        : !tools->block_trackers
            ? L"Tracker blocking is off in Settings → Privacy."
            : L"";
    blocking_reason_.Text(reason);
    Visible(blocking_reason_, tools->blocking && *reason);
    Automation::AutomationProperties::SetHelpText(
        ads_switch_, tools->block_ads ? L"" : reason);
    Automation::AutomationProperties::SetHelpText(
        trackers_switch_, tools->block_trackers ? L"" : reason);
    if (*tools->error)
      Fail(tools->error);
  }

  void RefreshHeader() {
    const bool prompt = permission_token_ || password_token_;
    // Focus can move to Close as soon as a request replaces a tools page.
    // Give it the right action before that first focus announcement.
    const auto describe = [this](const hstring& title, const hstring& action) {
      Name(panel_, title);
      Name(close_, action);
      ToolTipService::SetToolTip(close_, box_value(action));
    };
    if (password_token_)
      describe(L"Password Prompt", L"Dismiss Password Prompt");
    else if (permission_token_)
      describe(L"Site Permission Request", L"Dismiss Site Permission Request");
    else
      describe(L"Page Actions panel", L"Close Page Actions");
    icon_.Visibility(!prompt && has_tools_ ? Visibility::Visible
                                           : Visibility::Collapsed);
    if (section_ != Section::kOverview && (prompt || !has_tools_)) {
      ShowSection(Section::kOverview, false);
      if (open_)
        close_.Focus(FocusState::Programmatic);
    }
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

  void FocusPanel() {
    if (permission_token_ || password_token_ || read_only_)
      close_.Focus(FocusState::Programmatic);
    else if (section_ == Section::kCSS)
      css_.Focus(FocusState::Programmatic);
    else if (section_ != Section::kOverview)
      back_.Focus(FocusState::Programmatic);
    else if (zoom_[2].IsEnabled())
      zoom_[2].Focus(FocusState::Programmatic);
    else if (zoom_[0].IsEnabled())
      zoom_[0].Focus(FocusState::Programmatic);
    else
      zoom_[1].Focus(FocusState::Programmatic);
  }

  void Resume() {
    retiring_ = false;
    faded_ = false;
    motion_.RestoreAccessibility();
    panel_.IsHitTestVisible(true);
    motion_.Play(panel_, offset_, true, [] {});
    FocusPanel();
  }

  bool Place() const {
    try {
      const auto root = anchor_.XamlRoot();
      if (!root || !popup_ || popup_.XamlRoot() != root)
        return false;
      const auto fit = [&](double height) {
        return FitPopover(PopoverEdge::kBottom, anchor_, root,
                          root.Size().Width, root.Size().Height, 304, height);
      };
      const auto limit = fit(root.Size().Height);
      if (!limit || limit->height < 60)
        return false;
      panel_.MaxHeight(limit->height);
      panel_.Width(limit->width);
      panel_.Measure({static_cast<float>(limit->width),
                      static_cast<float>(limit->height)});
      const auto frame = fit(panel_.DesiredSize().Height);
      if (!frame)
        return false;
      // An asynchronous tool result can grow the content before the next
      // placement. Keep the bottom edge inside the same root inset.
      panel_.MaxHeight(limit->y + limit->height - frame->y);
      popup_.HorizontalOffset(frame->x);
      popup_.VerticalOffset(frame->y);
      return true;
    } catch (const hresult_error&) {
      return false;
    }
  }

  FrameworkElement::Unloaded_revoker anchor_unloaded_;
  HWND owner_;
  Button anchor_;
  Button copy_;
  Button reader_anchor_;
  hstring reader_shortcut_;
  bool reader_showing_ = false;
  SolidColorBrush reader_secondary_;
  bool copy_supported_ = false;
  Border panel_;
  TranslateTransform offset_;
  PopoverMotion motion_;
  TextBlock origin_, security_;
  winrt::event_token origin_size_{};
  Grid connection_;
  bool has_tools_ = false, muted_ = false, private_page_ = false;
  Border icon_;
  SidebarIcons icons_;
  SidebarIcons::Visual icon_visual_;
  SolidColorBrush icon_foreground_{nullptr};
  Button share_{nullptr}, save_{nullptr}, print_{nullptr};
  Button media_{nullptr}, reader_button_{nullptr};
  ReaderView reader_;
  TextBlock private_note_, media_label_;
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
  bool notify_closed_ = false;
  bool retiring_ = false;
  bool faded_ = false;
  bool foreground_check_pending_ = false;
  bool high_contrast_ = false;
  bool dark_ = false;
#include "PageTools.h"
};

}  // namespace aven::winui

#endif

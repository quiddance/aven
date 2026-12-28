#ifndef AVEN_WINDOWS_WINUI_SETTINGS_WINDOW_H_
#define AVEN_WINDOWS_WINUI_SETTINGS_WINDOW_H_

#include "AvenPrompt.h"
#include "../../desktop/chromium/prepared_close.h"

#include <algorithm>
#include <functional>
#include <map>
#include <memory>
#include <set>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

#include <microsoft.ui.xaml.window.h>
#include <winrt/Microsoft.UI.Windowing.h>
#include <winrt/Microsoft.UI.Xaml.Input.h>
#include <winrt/Windows.System.h>

#include "../chromium/ui_bridge.h"
#include "AppIcon.h"
#include "IntegrationSettings.h"
#include "ProfileSearchSettings.h"
#include "ProfileDownloadSettings.h"
#include "ProfileSettings.h"
#include "AutofillSettings.h"
#include "ChromiumSettings.h"
#include "BrowserImport.h"
#include "WorkspaceExport.h"
#include "DebuggingSettings.h"
#include "DiagnosticsSettings.h"
#include "GeneralSettings.h"
#include "ApplicationIconSettings.h"
#include "ShortcutSettings.h"
#include "ShortcutUi.h"
#include "SiteTransparencySettings.h"
#include "ContentBlockingSettings.h"
#include "TrafficControl.h"
#include "LinksSettings.h"
#include "../chromium/link_hover_bridge.h"
#include "SidebarStyle.h"
#include "GlanceArchiveChoices.h"
#include "SettingsParity.h"
#include "SettingsHeader.h"
#include "../chromium/settings_websites_bridge.h"
#include "../chromium/settings_pinned_links_bridge.h"
#include "../chromium/settings_glance_launcher_bridge.h"

namespace aven::winui {

class SettingsWindow {
 public:
  bool open() const { return window_ != nullptr && !hidden_for_management_; }
  bool CanSelectCommandSection(HWND owner, void* context) const {
    return open() && sections_ && settings_header_ && pinned_owner_ == owner &&
           context_ == context && CanRoutePinnedInput(pinned_hwnd_) &&
           !website_dialog_ && !search_remove_dialog_ && !traffic_ &&
           (!profile_settings_ || !profile_settings_->has_draft()) &&
           (!site_styles_ || !site_styles_->dialog_open()) &&
           (!integrations_ || !integrations_->dialog_open()) &&
           (!shortcuts_settings_ || !shortcuts_settings_->dialog_open()) &&
           (!profile_downloads_ || !profile_downloads_->pending()) &&
           (!workspace_export_ || !workspace_export_->Picking()) &&
           (!browser_import_ || !browser_import_->busy());
  }
  bool EditCurrentAppearance() {
    return site_styles_ && SelectCommandSection("General") &&
           active_section_ == Section::kGeneral && site_styles_ &&
           site_styles_->EditCurrent();
  }
  bool StartSetupImport() {
    if (!browser_import_ || !SelectCommandSection("Advanced") ||
        active_section_ != Section::kAdvanced || !browser_import_)
      return false;
    const auto editor = browser_import_;
    return editor->Begin();
  }
  bool SelectCommandSection(std::string_view title) {
    if (!CanSelectCommandSection(pinned_owner_, context_))
      return false;
    const auto items = sections_.Items();
    for (uint32_t index = 0; index < items.Size(); ++index) {
      const auto item = items.GetAt(index).try_as<ListViewItem>();
      if (!item || !item.Tag() || !item.IsEnabled())
        continue;
      const auto section =
          static_cast<SettingsSection>(unbox_value<int32_t>(item.Tag()));
      if (winrt::to_string(SettingsSectionTitle(section)) == title) {
        settings_header_->Select(section);
        return true;
      }
    }
    return false;
  }
  XamlRoot ApplicationQuitRoot(HWND target, void* context) const {
    return target == pinned_hwnd_ && context == context_ && open() && root_ &&
                   !search_remove_dialog_ && !website_dialog_ && !traffic_
               ? root_.XamlRoot()
               : nullptr;
  }
  bool SetApplicationQuit(PreparedCloseKey key, bool pending) {
    if (!key || (application_quit_key_ && application_quit_key_ != key))
      return false;
    application_quit_key_ = pending ? key : PreparedCloseKey{};
    if (root_)
      root_.IsHitTestVisible(!pending);
    return true;
  }
  void ActivateApplicationQuit() {
    if (window_)
      window_.Activate();
  }

  bool BindDiagnostics(HWND owner, void* context, DiagnosticsControl control) {
    if (!pinned_hwnd_ || owner != pinned_owner_ || context != context_ ||
        !OwnsPinnedInput(pinned_hwnd_) || !pane_ || !control)
      return false;
    if (!diagnostics_) {
      diagnostics_ = std::make_unique<DiagnosticsSettings>(
          context, pinned_hwnd_, control, pinned_apply_lifetime_);
      pane_.Children().Append(diagnostics_->root());
    }
    diagnostics_->Show(active_section_ == Section::kPrivacy);
    return true;
  }

  bool AdmitDiagnostics(HWND owner, void* context, HWND settings,
                        bool write) const {
    return diagnostics_ && settings == pinned_hwnd_ &&
           active_section_ == Section::kPrivacy && !application_quit_key_ &&
           CanSelectCommandSection(owner, context) && OwnsPinnedInput(settings) &&
           (!write || !site_styles_ || !site_styles_->dialog_open());
  }

  bool BindContentBlocking(HWND owner, void* context, ContentBlockingSettingsCallbacks callbacks) {
    if (!pinned_hwnd_ || owner != pinned_owner_ || context != context_ ||
        !OwnsPinnedInput(pinned_hwnd_) || !pane_ || !callbacks.read || !callbacks.change)
      return false;
    if (blocking_settings_)
      return callbacks == blocking_callbacks_ && blocking_settings_->Refresh();
    blocking_callbacks_ = callbacks;
    const auto life = std::weak_ptr<int>(pinned_apply_lifetime_);
    blocking_settings_ = std::make_unique<ContentBlockingSettings>(
        context_, pinned_hwnd_, callbacks, life, [this, life] {
          return !life.expired() && AdmitContentBlocking(pinned_owner_, context_, pinned_hwnd_, true);
        });
    blocking_settings_->root().Visibility(blocking_section_ ? Visibility::Visible : Visibility::Collapsed);
    pane_.Children().Append(blocking_settings_->root());
    return blocking_settings_->Refresh();
  }
  bool AdmitContentBlocking(HWND owner, void* context, HWND settings, bool write) const {
    return owner == pinned_owner_ && context == context_ && settings == pinned_hwnd_ &&
        window_ && !hidden_for_management_ && blocking_settings_ &&
        OwnsPinnedInput(settings) && IsWindowVisible(settings) && IsWindowEnabled(settings) &&
        (!write || (blocking_section_ && CanRoutePinnedInput(settings) &&
                    !search_remove_dialog_ && !website_dialog_ &&
                    (!site_styles_ || !site_styles_->dialog_open())));
  }

  void BindIntegrations(integrations::Query query) {
    integration_query_ = std::move(query);
  }

  bool BindShortcutIcon(HWND owner,
                        void* context,
                        SettingsShortcutIconCallbacks callbacks) {
    if (!pinned_hwnd_ || owner != pinned_owner_ || context != context_ ||
        !OwnsPinnedInput(pinned_hwnd_) || !callbacks.read_shortcuts ||
        !callbacks.set_shortcut || !callbacks.record_shortcut ||
        !callbacks.cancel_recording || !pane_)
      return false;
    if (shortcuts_settings_)
      return shortcut_icon_callbacks_ == callbacks;
    shortcut_icon_callbacks_ = callbacks;
    const auto life = std::weak_ptr<int>(pinned_apply_lifetime_);
    if (callbacks.read_icon && callbacks.set_icon) {
      icon_settings_ = std::make_unique<ApplicationIconSettings>(
          context_, pinned_hwnd_, callbacks, life, [this, life] {
            return !life.expired() && AdmitShortcutIcon(pinned_owner_, context_,
                                                        pinned_hwnd_, true);
          });
      icon_settings_->root().Visibility(Visibility::Collapsed);
      pane_.Children().Append(icon_settings_->root());
    }
    if (integration_query_) {
      integrations_ = std::make_unique<integrations::Panel>(
          [this, life](const integrations::Object& input) {
            if (!life.expired() && OwnsPinnedInput(pinned_hwnd_) &&
                !application_quit_key_ && integration_query_ &&
                (active_section_ == Section::kPrivacy ||
                 active_section_ == Section::kLiveFolders ||
                 active_section_ == Section::kEssentials))
              return integration_query_(input);
            return integrations::Call(nullptr, nullptr, input);
          });
      pane_.Children().InsertAt(0, integrations_->root());
      UpdatePlaceholders(active_section_);
    }
    shortcuts_settings_ = std::make_unique<ShortcutSettings>(
        context_, pinned_hwnd_, callbacks, life, [this, life] {
          return !life.expired() && active_section_ == Section::kShortcuts &&
                 CanRoutePinnedInput(pinned_hwnd_) && !search_remove_dialog_ &&
                 !website_dialog_;
        });
    shortcuts_settings_->Show(false);
    pane_.Children().Append(shortcuts_settings_->root());
    shortcuts_settings_->Refresh();
    if (life.expired())
      return false;
    DisableLegacyBrowserAccelerators(window_.Content().as<FrameworkElement>());
    return !life.expired();
  }
  bool AdmitShortcutIcon(HWND owner,
                         void* context,
                         HWND settings,
                         bool write) const {
    return owner == pinned_owner_ && context == context_ &&
           settings == pinned_hwnd_ && window_ && !hidden_for_management_ &&
           icon_settings_ && IsWindowVisible(settings) &&
           IsWindowEnabled(settings) && OwnsPinnedInput(settings) &&
           active_section_ == Section::kIcon &&
           (!write ||
            (CanRoutePinnedInput(settings) && !search_remove_dialog_ &&
             !website_dialog_ && !traffic_));
  }

  bool BindLinks(HWND owner, void* context, LinksSettingsCallbacks callbacks) {
    if (!pinned_hwnd_ || owner != pinned_owner_ || context != context_ ||
        !OwnsPinnedInput(pinned_hwnd_) || !LinksSettings::Available(callbacks))
      return false;
    if (links_settings_)
      return links_callbacks_ == callbacks;
    links_callbacks_ = callbacks;
    EnsureLinksSection();
    const auto life = std::weak_ptr<int>(pinned_apply_lifetime_);
    links_settings_ = std::make_unique<LinksSettings>(
        context_, pinned_hwnd_, callbacks, life, [this, life] {
          return !life.expired() &&
                 AdmitLinks(pinned_owner_, context_, pinned_hwnd_,
                            LinksSettingsAction::kEdit);
        });
    traffic_section_.Children().InsertAt(1, links_settings_->glance());
    uint32_t after_hover = 0;
    if (hover_error_ &&
        traffic_section_.Children().IndexOf(hover_error_, after_hover))
      traffic_section_.Children().InsertAt(after_hover + 1,
                                           links_settings_->pinned());
    else {
      traffic_section_.Children().Append(Label(L"Quick View", 15, true));
      traffic_section_.Children().Append(links_settings_->pinned());
    }
    website_launcher_ = Button();
    website_launcher_.Content(box_value(L"Website Profiles…"));
    Name(website_launcher_, L"Website Profiles");
    website_launcher_.Click([this, life](auto&&, auto&&) {
      if (!life.expired())
        OpenWebsiteProfiles();
    });
    traffic_section_.Children().Append(
        Label(L"Choose which profile opens each website.", 13, false));
    traffic_section_.Children().Append(website_launcher_);
    traffic_section_.Children().Append(Label(
        L"Traffic Control rules take priority over the default external-link "
        L"behavior. Aven receives external web links when it is your default "
        L"browser, or another app explicitly opens them in Aven.",
        13, false));
    links_settings_->Refresh();
    return !life.expired();
  }
  bool AdmitLinks(HWND owner,
                  void* context,
                  HWND settings,
                  LinksSettingsAction action) const {
    if (!window_ || owner != pinned_owner_ || context != context_ ||
        settings != pinned_hwnd_ || hidden_for_management_ ||
        !links_settings_ || !IsWindowVisible(settings) ||
        !IsWindowEnabled(settings) || !OwnsPinnedInput(settings))
      return false;
    if (action == LinksSettingsAction::kRead)
      return true;
    if (action != LinksSettingsAction::kEdit &&
        action != LinksSettingsAction::kWebsite)
      return false;
    return active_section_ == Section::kLinks &&
           CanRoutePinnedInput(settings) && !search_remove_dialog_ &&
           !traffic_ &&
           (!profile_settings_ || !profile_settings_->dialog_open()) &&
           (!site_styles_ || !site_styles_->dialog_open()) &&
           (action == LinksSettingsAction::kWebsite ? !!website_dialog_
                                                    : !website_dialog_);
  }
  bool RefreshLinks(HWND owner, void* context) {
    if (owner != pinned_owner_ || context != context_ || !links_settings_)
      return false;
    links_settings_->Refresh();
    RefreshOpenWebsiteProfiles();
    return true;
  }
  bool HideForGlance(HWND owner, void* context, HWND settings) {
    if (!AdmitLinks(owner, context, settings, LinksSettingsAction::kEdit))
      return false;
    hidden_for_management_ = true;
    ShowWindow(settings, SW_HIDE);
    if (IsWindowVisible(settings)) {
      hidden_for_management_ = false;
      return false;
    }
    return true;
  }

  bool AdmitShortcuts(HWND owner,
                      void* context,
                      HWND settings,
                      bool write) const {
    return owner == pinned_owner_ && context == context_ &&
           settings == pinned_hwnd_ && window_ && !hidden_for_management_ &&
           shortcuts_settings_ && IsWindowVisible(settings) &&
           IsWindowEnabled(settings) && OwnsPinnedInput(settings) &&
           (!write ||
            (active_section_ == Section::kShortcuts &&
             CanRoutePinnedInput(settings) && !search_remove_dialog_ &&
             !website_dialog_ && !shortcuts_settings_->dialog_open()));
  }
  bool ShortcutRecordState(HWND owner,
                           void* context,
                           HWND settings,
                           const char* command,
                           bool recording,
                           const wchar_t* error) {
    return AdmitShortcuts(owner, context, settings, false) &&
           shortcuts_settings_->RecordState(command, recording, error);
  }
  bool RefreshShortcuts(HWND owner, void* context) {
    return AdmitShortcuts(owner, context, pinned_hwnd_, false) &&
           shortcuts_settings_->RefreshFromPeer();
  }
  bool CanShortcutInput(HWND settings,
                        void* context,
                        std::string_view command) const {
    return context == context_ && settings == pinned_hwnd_ && window_ &&
           OwnsPinnedInput(settings) && CanRoutePinnedInput(settings) &&
           shortcuts_settings_ && !shortcuts_settings_->dialog_open() &&
           !search_remove_dialog_ && !website_dialog_ &&
           (IsShortcutEditing(command) || command == "closeTab" ||
            command == "closeWindow" || command == "dismissFeature");
  }
  bool PerformShortcutInput(HWND settings,
                            void* context,
                            std::string_view command) {
    if (!CanShortcutInput(settings, context, command))
      return false;
    if (IsShortcutEditing(command)) {
      // ContentDialog lives in a separate popup tree. Check focus against
      // that tree instead of letting the underlying page receive the edit.
      if (profile_settings_ && profile_settings_->dialog_open())
        return PerformShortcutEditing(profile_settings_->editing_root(),
                                      command);
      return PerformShortcutEditing(window_.Content().as<FrameworkElement>(),
                                    command);
    }
    if (DismissTraffic())
      return true;
    if (command == "dismissFeature" && settings_header_ &&
        settings_header_->DismissSearch())
      return true;
    if (search_profile_ && search_profile_.IsDropDownOpen()) {
      search_profile_.IsDropDownOpen(false);
      return true;
    }
    if (profile_settings_ && profile_settings_->dialog_open()) {
      if (!profile_settings_->composing())
        profile_settings_->Dismiss();
      return true;
    }
    if (site_styles_ && site_styles_->dialog_open()) {
      site_styles_->Dismiss();
      return true;
    }
    if (integrations_ && integrations_->Dismiss())
      return true;
    if (workspace_export_ && workspace_export_->DismissRestore())
      return true;
    if (browser_import_ && browser_import_->Dismiss())
      return true;
    CloseFromControl()();
    return true;
  }

  bool BindGlanceLauncher(HWND owner,
                          void* context,
                          GlanceLauncherCallbacks callbacks) {
    if (!WebsiteSettingsOwner(owner, context, pinned_hwnd_) ||
        !callbacks.complete() || !glance_launcher_section_)
      return false;
    if (glance_launcher_callbacks_.complete())
      return glance_launcher_callbacks_ == callbacks &&
             RefreshGlanceLauncher(owner, context);
    glance_launcher_callbacks_ = callbacks;
    glance_launcher_ = Button();
    glance_launcher_.Content(box_value(L"Open Glance"));
    Name(glance_launcher_, L"Open Glance");
    glance_launcher_error_ = SettingsText(L"", 12, false, true);
    Automation::AutomationProperties::SetLiveSetting(
        glance_launcher_error_,
        Automation::Peers::AutomationLiveSetting::Polite);
    StackPanel rows;
    glance_launcher_rows_ = rows;
    AppendSettingsRow(rows, L"Open a small window for a quick lookup",
                      glance_launcher_);
    glance_launcher_section_.Children().Append(
        SettingsText(L"Glance", 14, true));
    glance_launcher_section_.Children().Append(SettingsCard(rows));
    glance_launcher_section_.Children().Append(glance_launcher_error_);
    const auto life = std::weak_ptr<int>(pinned_apply_lifetime_);
    glance_launcher_.Click([this, life](auto&&, auto&&) {
      if (life.expired() || glance_launcher_calling_ ||
          !AdmitGlanceLauncher(pinned_owner_, context_, pinned_hwnd_, true))
        return;
      glance_launcher_calling_ = true;
      std::wstring error;
      const bool opened = glance_launcher_callbacks_.open(
          context_, pinned_hwnd_, &error, [](void* sink, const wchar_t* text) {
            if (text)
              *static_cast<std::wstring*>(sink) = text;
          });
      if (life.expired())
        return;
      glance_launcher_calling_ = false;
      if (!opened) {
        RefreshGlanceLauncher(pinned_owner_, context_);
        glance_launcher_error_.Text(
            error.empty() ? L"Could not open Glance. Try again." : error);
      }
    });
    UpdatePlaceholders(active_section_);
    return RefreshGlanceLauncher(owner, context);
  }
  bool BindGlanceArchiveSettings(HWND owner,
                                 void* context,
                                 GlanceArchiveCallbacks callbacks) {
    if (!AdmitGlanceLauncher(owner, context, pinned_hwnd_, false) ||
        !glance_launcher_rows_ || !callbacks.complete())
      return false;
    if (glance_archive_callbacks_.complete())
      return glance_archive_callbacks_ == callbacks && RefreshGlanceArchive();
    glance_archive_callbacks_ = callbacks;
    constexpr auto label = L"Archive inactive Glance windows after";
    glance_archive_ = ComboBox();
    Name(glance_archive_, label);
    for (const auto& choice : kGlanceArchiveChoices)
      glance_archive_.Items().Append(box_value(choice.label));
    AppendSettingsRow(glance_launcher_rows_, label, glance_archive_);
    glance_archive_status_ = SettingsText(L"", 12, false, true);
    Automation::AutomationProperties::SetLiveSetting(
        glance_archive_status_,
        Automation::Peers::AutomationLiveSetting::Polite);
    glance_launcher_section_.Children().Append(glance_archive_status_);
    const auto life = std::weak_ptr<int>(pinned_apply_lifetime_);
    glance_archive_.SelectionChanged([this, life](auto&&, auto&&) {
      if (life.expired() || glance_archive_updating_)
        return;
      const auto index = glance_archive_.SelectedIndex();
      if (index < 0 ||
          static_cast<size_t>(index) >= std::size(kGlanceArchiveChoices))
        return;
      const auto hours = kGlanceArchiveChoices[index].hours;
      if (hours == glance_archive_hours_)
        return;
      const bool saved =
          AdmitGlanceLauncher(pinned_owner_, context_, pinned_hwnd_, true) &&
          glance_archive_callbacks_.change(context_, pinned_hwnd_,
                                           glance_archive_hours_, hours);
      if (life.expired())
        return;
      if (RefreshGlanceArchive() && !saved && !life.expired()) {
        glance_archive_status_.Text(
            L"Could not save the Glance archive interval. Try again.");
        glance_archive_status_.Visibility(Visibility::Visible);
      }
    });
    UpdatePlaceholders(active_section_);
    return RefreshGlanceArchive();
  }
  bool RefreshGlanceArchive() {
    int32_t hours = -1;
    const auto life = std::weak_ptr<int>(pinned_apply_lifetime_);
    const bool read =
        glance_archive_callbacks_.read(context_, pinned_hwnd_, &hours);
    if (life.expired())
      return false;
    const auto index = GlanceArchiveIndex(hours);
    const bool valid = read && index >= 0;
    glance_archive_updating_ = true;
    glance_archive_hours_ = valid ? hours : -1;
    glance_archive_.SelectedIndex(valid ? index : -1);
    glance_archive_.IsEnabled(valid);
    glance_archive_status_.Text(
        valid ? L"" : L"Could not read the Glance archive interval.");
    glance_archive_status_.Visibility(valid ? Visibility::Collapsed
                                            : Visibility::Visible);
    glance_archive_updating_ = false;
    return valid;
  }
  bool BindGlanceModifierSettings(HWND owner,
                                  void* context,
                                  PinnedLinksSettingsCallbacks callbacks) {
    if (!AdmitGlanceLauncher(owner, context, pinned_hwnd_, false) ||
        !glance_launcher_rows_ || !callbacks.complete())
      return false;
    if (glance_modifier_callbacks_.complete())
      return glance_modifier_callbacks_ == callbacks && RefreshGlanceModifier();
    glance_modifier_callbacks_ = callbacks;
    constexpr auto label = L"Open Glance with Ctrl+Alt-click";
    glance_modifier_ = ToggleSwitch();
    glance_modifier_.OnContent(box_value(L""));
    glance_modifier_.OffContent(box_value(L""));
    Name(glance_modifier_, label);
    AppendSettingsRow(glance_launcher_rows_, label, glance_modifier_);
    glance_modifier_status_ = SettingsText(L"", 12, false, true);
    Automation::AutomationProperties::SetLiveSetting(
        glance_modifier_status_,
        Automation::Peers::AutomationLiveSetting::Polite);
    glance_launcher_section_.Children().Append(glance_modifier_status_);
    const auto life = std::weak_ptr<int>(pinned_apply_lifetime_);
    glance_modifier_.Toggled([this, life](auto&&, auto&&) {
      if (life.expired() || glance_modifier_updating_)
        return;
      const bool saved =
          AdmitGlanceLauncher(pinned_owner_, context_, pinned_hwnd_, true) &&
          glance_modifier_callbacks_.change(context_, pinned_hwnd_,
                                            glance_modifier_value_,
                                            glance_modifier_.IsOn());
      if (life.expired())
        return;
      RefreshGlanceModifier();
      if (!saved && !life.expired()) {
        glance_modifier_status_.Text(
            L"Could not save Ctrl+Alt-click. Try again.");
        glance_modifier_status_.Visibility(Visibility::Visible);
      }
    });
    UpdatePlaceholders(active_section_);
    return RefreshGlanceModifier();
  }
  bool RefreshGlanceModifier() {
    bool value = false;
    const auto life = std::weak_ptr<int>(pinned_apply_lifetime_);
    const bool read =
        glance_modifier_callbacks_.read(context_, pinned_hwnd_, &value);
    if (life.expired())
      return false;
    glance_modifier_updating_ = true;
    glance_modifier_value_ = read && value;
    glance_modifier_.IsOn(glance_modifier_value_);
    glance_modifier_.IsEnabled(read);
    glance_modifier_status_.Text(
        read ? L"" : L"Could not read the Ctrl+Alt-click preference.");
    glance_modifier_status_.Visibility(read ? Visibility::Collapsed
                                            : Visibility::Visible);
    glance_modifier_updating_ = false;
    return read;
  }
  bool BindGlanceShortcutSettings(HWND owner,
                                  void* context,
                                  GlanceShortcutCallbacks callbacks) {
    if (!AdmitGlanceLauncher(owner, context, pinned_hwnd_, false) ||
        !glance_launcher_rows_ || !callbacks.complete())
      return false;
    if (glance_shortcut_callbacks_.complete())
      return glance_shortcut_callbacks_ == callbacks && RefreshGlanceShortcut();
    glance_shortcut_callbacks_ = callbacks;
    constexpr auto label = L"Use the Glance shortcut in any app";
    glance_shortcut_ = ToggleSwitch();
    glance_shortcut_.OnContent(box_value(L""));
    glance_shortcut_.OffContent(box_value(L""));
    Name(glance_shortcut_, label);
    glance_shortcut_key_ = SettingsText(L"", 12, false, true);
    glance_shortcut_key_.VerticalAlignment(VerticalAlignment::Center);
    StackPanel controls;
    controls.Orientation(Orientation::Horizontal);
    controls.Spacing(12);
    controls.Children().Append(glance_shortcut_key_);
    controls.Children().Append(glance_shortcut_);
    AppendSettingsRow(glance_launcher_rows_, label, controls);
    glance_shortcut_status_ = SettingsText(L"", 12, false, true);
    Automation::AutomationProperties::SetLiveSetting(
        glance_shortcut_status_,
        Automation::Peers::AutomationLiveSetting::Polite);
    glance_launcher_section_.Children().Append(glance_shortcut_status_);
    const auto life = std::weak_ptr<int>(pinned_apply_lifetime_);
    glance_shortcut_.Toggled([this, life](auto&&, auto&&) {
      if (life.expired() || glance_shortcut_updating_)
        return;
      std::wstring error;
      const bool saved =
          AdmitGlanceLauncher(pinned_owner_, context_, pinned_hwnd_, true) &&
          glance_shortcut_callbacks_.change(
              context_, pinned_hwnd_, glance_shortcut_value_,
              glance_shortcut_.IsOn(), &error,
              [](void* sink, const wchar_t* message) {
                if (message)
                  *static_cast<std::wstring*>(sink) = message;
              });
      if (life.expired())
        return;
      RefreshGlanceShortcut();
      if (!saved && !life.expired()) {
        glance_shortcut_status_.Text(
            error.empty() ? L"Could not update the Glance shortcut. Try again."
                          : error);
        glance_shortcut_status_.Visibility(Visibility::Visible);
      }
    });
    UpdatePlaceholders(active_section_);
    return RefreshGlanceShortcut();
  }
  bool RefreshGlanceShortcut() {
    struct Snapshot {
      bool enabled = false;
      bool available = false;
      std::wstring key;
      std::wstring status;
    } current;
    const auto life = std::weak_ptr<int>(pinned_apply_lifetime_);
    const bool read = glance_shortcut_callbacks_.read(
        context_, pinned_hwnd_, &current,
        [](void* sink, bool enabled, bool available, const wchar_t* key,
           const wchar_t* status) {
          *static_cast<Snapshot*>(sink) = {enabled, available, key ? key : L"",
                                           status ? status : L""};
        });
    if (life.expired())
      return false;
    if (!read)
      current.status =
          L"Could not read the Glance shortcut. Reopen Settings and try again.";
    glance_shortcut_updating_ = true;
    glance_shortcut_value_ = read && current.enabled;
    glance_shortcut_.IsOn(glance_shortcut_value_);
    glance_shortcut_.IsEnabled(read && (current.enabled || current.available));
    glance_shortcut_key_.Text(current.key);
    Automation::AutomationProperties::SetHelpText(glance_shortcut_,
                                                  current.key);
    glance_shortcut_status_.Text(current.status);
    glance_shortcut_status_.Visibility(
        current.status.empty() ? Visibility::Collapsed : Visibility::Visible);
    glance_shortcut_updating_ = false;
    return read;
  }
  bool AdmitGlanceLauncher(HWND owner,
                           void* context,
                           HWND settings,
                           bool editing) const {
    return WebsiteSettingsOwner(owner, context, settings) &&
           glance_launcher_callbacks_.complete() &&
           (!editing ||
            (active_section_ == Section::kLinks &&
             CanRoutePinnedInput(settings) && !website_dialog_ &&
             !search_remove_dialog_ &&
             (!profile_settings_ || !profile_settings_->dialog_open()) &&
             (!site_styles_ || !site_styles_->dialog_open()) &&
             (!shortcuts_settings_ || !shortcuts_settings_->dialog_open())));
  }
  bool RefreshGlanceLauncher(HWND owner, void* context) {
    if (glance_launcher_calling_ || !glance_launcher_ ||
        !AdmitGlanceLauncher(owner, context, pinned_hwnd_, false))
      return false;
    bool available = false;
    const auto life = std::weak_ptr<int>(pinned_apply_lifetime_);
    const bool read =
        glance_launcher_callbacks_.read(context_, pinned_hwnd_, &available);
    if (life.expired())
      return false;
    glance_launcher_.IsEnabled(read && available);
    glance_launcher_error_.Text(
        read ? (available
                    ? L""
                    : L"Glance is unavailable in the current browsing context.")
             : L"Could not read Glance availability. Reopen Settings and try "
               L"again.");
    if (glance_archive_callbacks_.complete())
      RefreshGlanceArchive();
    if (!life.expired() && glance_modifier_callbacks_.complete())
      RefreshGlanceModifier();
    if (!life.expired() && glance_shortcut_callbacks_.complete())
      RefreshGlanceShortcut();
    return read;
  }
  bool HideForGlanceLauncher(HWND owner, void* context, HWND settings) {
    if (!AdmitGlanceLauncher(owner, context, settings, true))
      return false;
    const auto life = std::weak_ptr<int>(pinned_apply_lifetime_);
    hidden_for_management_ = true;
    ShowWindow(settings, SW_HIDE);
    if (life.expired())
      return false;
    if (IsWindowVisible(settings)) {
      hidden_for_management_ = false;
      return false;
    }
    return true;
  }

  bool BindPinnedLinksSettings(HWND owner,
                               void* context,
                               PinnedLinksSettingsCallbacks callbacks) {
    if (!WebsiteSettingsOwner(owner, context, pinned_hwnd_) ||
        !callbacks.complete() || !pinned_links_section_)
      return false;
    if (pinned_links_callbacks_.complete())
      return pinned_links_callbacks_ == callbacks;
    pinned_links_callbacks_ = callbacks;
    pinned_links_toggle_ = ToggleSwitch();
    pinned_links_toggle_.OnContent(box_value(L""));
    pinned_links_toggle_.OffContent(box_value(L""));
    Name(pinned_links_toggle_,
         L"Preview links that open a new tab or window from pinned tabs");
    pinned_links_error_ = SettingsText(L"", 12, false, true);
    Automation::AutomationProperties::SetLiveSetting(
        pinned_links_error_, Automation::Peers::AutomationLiveSetting::Polite);
    StackPanel rows;
    AppendSettingsRow(
        rows, L"Preview links that open a new tab or window from pinned tabs",
        pinned_links_toggle_);
    pinned_links_section_.Children().Append(
        SettingsText(L"Pinned links", 15, true));
    pinned_links_section_.Children().Append(SettingsCard(rows));
    pinned_links_section_.Children().Append(pinned_links_error_);
    const auto life = std::weak_ptr<int>(pinned_apply_lifetime_);
    pinned_links_toggle_.Toggled([this, life](auto&&, auto&&) {
      if (life.expired() || pinned_links_updating_)
        return;
      const bool saved = AdmitPinnedLinksSettings(pinned_owner_, context_,
                                                  pinned_hwnd_, true) &&
                         pinned_links_callbacks_.change(
                             context_, pinned_hwnd_, pinned_links_value_,
                             pinned_links_toggle_.IsOn());
      if (life.expired())
        return;
      RefreshPinnedLinksSettings(pinned_owner_, context_);
      if (!saved)
        pinned_links_error_.Text(
            L"Could not save this preference. Its current value has been "
            L"refreshed. Try again.");
    });
    RefreshPinnedLinksSettings(owner, context);
    UpdatePlaceholders(active_section_);
    return true;
  }
  bool AdmitPinnedLinksSettings(HWND owner,
                                void* context,
                                HWND settings,
                                bool editing) const {
    return WebsiteSettingsOwner(owner, context, settings) &&
           pinned_links_callbacks_.complete() &&
           (!editing ||
            (active_section_ == Section::kLinks &&
             CanRoutePinnedInput(settings) && !website_dialog_ &&
             !search_remove_dialog_ &&
             (!profile_settings_ || !profile_settings_->dialog_open()) &&
             (!site_styles_ || !site_styles_->dialog_open())));
  }
  bool RefreshPinnedLinksSettings(HWND owner, void* context) {
    if (!AdmitPinnedLinksSettings(owner, context, pinned_hwnd_, false) ||
        !pinned_links_toggle_)
      return false;
    bool value = false;
    const auto life = std::weak_ptr<int>(pinned_apply_lifetime_);
    const bool readable =
        pinned_links_callbacks_.read(context_, pinned_hwnd_, &value);
    if (life.expired())
      return false;
    pinned_links_updating_ = true;
    pinned_links_value_ = value;
    pinned_links_toggle_.IsOn(readable && value);
    pinned_links_toggle_.IsEnabled(readable);
    pinned_links_error_.Text(readable ? L""
                                      : L"Could not read this preference. "
                                        L"Reopen Settings and try again.");
    pinned_links_updating_ = false;
    return readable;
  }

  bool WebsiteSettingsOwner(HWND owner, void* context, HWND settings) const {
    return window_ && owner == pinned_owner_ && context == context_ &&
           settings == pinned_hwnd_ && !hidden_for_management_ &&
           OwnsPinnedInput(settings) && IsWindowVisible(settings) &&
           IsWindowEnabled(settings);
  }
  bool BindWebsiteSettings(HWND owner,
                           void* context,
                           WebsiteSettingsCallbacks callbacks) {
    if (!WebsiteSettingsOwner(owner, context, pinned_hwnd_) ||
        !callbacks.complete())
      return false;
    if (website_callbacks_.complete())
      return website_callbacks_ == callbacks;
    if (website_launcher_)
      return false;
    website_callbacks_ = callbacks;
    website_launcher_ = Button();
    website_launcher_.Content(box_value(L"Manage"));
    Name(website_launcher_, L"Website Profiles");
    const auto life = std::weak_ptr<int>(pinned_apply_lifetime_);
    website_launcher_.Click([this, life](auto&&, auto&&) {
      if (!life.expired())
        OpenWebsiteProfiles();
    });
    website_section_.Children().Append(
        SettingsText(L"Website Profiles", 14, true));
    StackPanel rows;
    AppendSettingsRow(rows, L"Open websites with a specific browsing profile",
                      website_launcher_);
    website_section_.Children().Append(
        SettingsText(L"Rules match the exact website host and apply in every "
                     L"Space. Private browsing keeps its own profile.",
                     12, false, true));
    website_section_.Children().Append(SettingsCard(rows));
    UpdatePlaceholders(active_section_);
    return true;
  }
  bool AdmitWebsiteSettings(HWND owner,
                            void* context,
                            HWND settings,
                            bool editing) const {
    return WebsiteSettingsOwner(owner, context, settings) &&
           website_callbacks_.complete() &&
           active_section_ == Section::kLinks && website_dialog_ &&
           !search_remove_dialog_ &&
           (!editing || CanRoutePinnedInput(settings));
  }
  bool RefreshWebsiteSettings(HWND owner, void* context) {
    if (!WebsiteSettingsOwner(owner, context, pinned_hwnd_) ||
        !website_callbacks_.complete())
      return false;
    RefreshOpenWebsiteProfiles();
    return true;
  }

  void BindWebsiteProfiles(WebsiteProfileSettingsCallbacks callbacks) {
    website_profiles_ = callbacks;
  }

  bool BindProfiles(HWND owner,
                    void* context,
                    ProfilesSettingsCallbacks callbacks) {
    if (!pinned_hwnd_ || owner != pinned_owner_ || context != context_ ||
        !OwnsPinnedInput(pinned_hwnd_) || !SearchProvidersAvailable() ||
        !profiles_controls_ || !profile_header_ ||
        !CompleteProfileManagement(callbacks))
      return false;
    if (CompleteProfileManagement(profiles_callbacks_))
      return profiles_callbacks_ == callbacks;
    profiles_callbacks_ = callbacks;
    const auto life = std::weak_ptr<int>(pinned_apply_lifetime_);
    profile_header_.Children().Clear();
    profile_settings_ = std::make_unique<ProfileSettings>(
        context_, pinned_hwnd_, callbacks, search_profile_, life,
        [this, life](const std::string& id) {
          return !life.expired() && active_section_ == Section::kProfiles &&
                 id == search_profile_id_ && !search_remove_dialog_ &&
                 !website_dialog_ && CanRoutePinnedInput(pinned_hwnd_);
        },
        [this, life](const std::string& id, int32_t kind) {
          if (life.expired())
            return;
          RefreshSearchProviders(
              kind == AVEN_PROFILE_REMOVE ? nullptr : id.c_str(),
              kind == AVEN_PROFILE_CREATE || kind == AVEN_PROFILE_REMOVE);
        });
    profile_header_.Children().Append(profile_settings_->header());
    if (callbacks.open_page)
      profiles_controls_.Children().Append(profile_settings_->data());
    profiles_container_.Children().Append(profile_settings_->locked());
    profile_settings_->locked().Visibility(Visibility::Collapsed);
    if (callbacks.open_page) {
      chromium_settings_ = std::make_shared<ChromiumSettings>(
          context_, pinned_hwnd_, callbacks, life);
      chromium_settings_->Mount(chromium_section_);
    }
    if (callbacks.bookmarks) {
      browser_import_ = std::make_shared<BrowserImport>(
          pinned_hwnd_, context_, callbacks.bookmarks, life);
      browser_import_->Mount(import_section_);
    }
    if (!browser_import_ &&
        (callbacks.workspace_export || callbacks.recovery_folder)) {
      import_section_.Spacing(10);
      import_section_.Children().Append(
          SettingsText(L"Workspace data", 15, true));
    }
    if (callbacks.workspace_export) {
      workspace_export_ = std::make_shared<WorkspaceExport>(
          pinned_hwnd_, context_, callbacks.workspace_export, life);
      workspace_export_->Mount(import_section_);
    }
    if (callbacks.recovery_folder) {
      Button reveal;
      reveal.Content(box_value(L"Show in Explorer"));
      Name(reveal, L"Show Recovery Backups in Explorer");
      recovery_row_ = SettingsCard(SettingsRow(L"Recovery backups", reveal));
      recovery_row_.Visibility(Visibility::Collapsed);
      import_section_.Children().Append(recovery_row_);
      recovery_message_ = SettingsText(L"", 13, false, true);
      Automation::AutomationProperties::SetLiveSetting(
          recovery_message_, Automation::Peers::AutomationLiveSetting::Polite);
      recovery_message_.Visibility(Visibility::Collapsed);
      import_section_.Children().Append(recovery_message_);
      reveal.Click([this, life](auto&&, auto&&) {
        if (life.expired() || !profiles_callbacks_.recovery_folder ||
            active_section_ != Section::kAdvanced ||
            !CanRoutePinnedInput(pinned_hwnd_))
          return;
        const auto status =
            profiles_callbacks_.recovery_folder(context_, pinned_hwnd_, true);
        if (life.expired() || active_section_ != Section::kAdvanced)
          return;
        if (status == RecoveryFolderStatus::kOpened) {
          recovery_message_.Visibility(Visibility::Collapsed);
          return;
        }
        if (status == RecoveryFolderStatus::kUnavailable) {
          recovery_row_.Visibility(Visibility::Collapsed);
          recovery_message_.Text(
              L"The recovery folder is no longer available.");
        } else {
          recovery_message_.Text(
              L"Could not open the recovery folder in File Explorer. Try "
              L"again.");
        }
        recovery_message_.Visibility(Visibility::Visible);
      });
    }
    if (CompleteAutofillSettings(callbacks)) {
      autofill_settings_ = std::make_unique<AutofillSettings>(
          context_, pinned_hwnd_, callbacks, life,
          [this, life](const std::string& id) {
            return !life.expired() && active_section_ == Section::kAutofill &&
                   autofill_settings_ && id == autofill_settings_->selected() &&
                   CanRoutePinnedInput(pinned_hwnd_);
          });
      autofill_settings_->root().Visibility(Visibility::Collapsed);
      pane_.Children().Append(autofill_settings_->root());
      autofill_settings_->header().Visibility(Visibility::Collapsed);
      profile_header_.Children().Append(autofill_settings_->header());
    }
    RefreshFullProfiles();
    if (!life.expired() && autofill_settings_)
      autofill_settings_->Refresh();
    return !life.expired();
  }

  bool AdmitProfiles(HWND owner,
                     void* context,
                     HWND settings,
                     ProfileSettingsArea area,
                     const char* profile,
                     bool editing,
                     bool editing_draft) const {
    if (!window_ || pinned_hwnd_ != settings || pinned_owner_ != owner ||
        context_ != context || hidden_for_management_ ||
        !CompleteProfileManagement(profiles_callbacks_) ||
        !IsWindowVisible(settings) || !IsWindowEnabled(settings) ||
        !OwnsPinnedInput(settings) ||
        (area != ProfileSettingsArea::kProfiles &&
         area != ProfileSettingsArea::kAutofill &&
         area != ProfileSettingsArea::kAdvanced &&
         area != ProfileSettingsArea::kImport &&
         area != ProfileSettingsArea::kExport &&
         area != ProfileSettingsArea::kRecovery))
      return false;
    // Foreground consent is required for the initial workspace save.
    // An already admitted history job may finish after switching apps,
    // only while this exact draft and its current destination are still live.
    if (!editing && editing_draft && area == ProfileSettingsArea::kImport) {
      return !application_quit_key_ && active_section_ == Section::kAdvanced &&
             browser_import_ && browser_import_->SavingHistory(profile) &&
             !search_remove_dialog_ && !website_dialog_ &&
             (!site_styles_ || !site_styles_->dialog_open()) &&
             (!profile_settings_ || !profile_settings_->has_draft());
    }
    if (!editing)
      return true;
    if (area == ProfileSettingsArea::kRecovery) {
      return !editing_draft && active_section_ == Section::kAdvanced &&
             recovery_row_ &&
             recovery_row_.Visibility() == Visibility::Visible &&
             CanRoutePinnedInput(settings) && !search_remove_dialog_ &&
             !website_dialog_ &&
             (!site_styles_ || !site_styles_->dialog_open()) &&
             (!profile_settings_ || !profile_settings_->has_draft());
    }
    if (area == ProfileSettingsArea::kExport) {
      return !editing_draft && active_section_ == Section::kAdvanced &&
             workspace_export_ && workspace_export_->Picking() &&
             (!workspace_export_->Restoring() || !browser_import_ ||
              !browser_import_->Open()) &&
             CanRoutePinnedInput(settings) && !search_remove_dialog_ &&
             !website_dialog_ &&
             (!site_styles_ || !site_styles_->dialog_open()) &&
             (!profile_settings_ || !profile_settings_->has_draft());
    }
    if (!profile || !CanRoutePinnedInput(settings) || search_remove_dialog_ ||
        website_dialog_ || (site_styles_ && site_styles_->dialog_open()))
      return false;
    if (area == ProfileSettingsArea::kImport) {
      return (!workspace_export_ || !workspace_export_->Restoring()) &&
             !editing_draft && active_section_ == Section::kAdvanced &&
             browser_import_ && browser_import_->Reviewing(profile) &&
             (!profile_settings_ || !profile_settings_->has_draft());
    }
    if (area == ProfileSettingsArea::kAdvanced) {
      return !editing_draft && active_section_ == Section::kAdvanced &&
             chromium_settings_ && chromium_settings_->Matches(profile) &&
             (!profile_settings_ || !profile_settings_->has_draft());
    }
    if (area == ProfileSettingsArea::kProfiles) {
      return active_section_ == Section::kProfiles && profile_settings_ &&
             profile_settings_->readable() && search_profile_id_ == profile &&
             profile_settings_->selected() == profile &&
             profile_settings_->has_draft() == editing_draft;
    }
    return !editing_draft && active_section_ == Section::kAutofill &&
           autofill_settings_ && autofill_settings_->readable() &&
           autofill_settings_->selected() == profile &&
           (!profile_settings_ || !profile_settings_->has_draft());
  }

  bool RefreshProfiles(HWND owner, void* context) {
    if (!window_ || owner != pinned_owner_ || context != context_ ||
        !CompleteProfileManagement(profiles_callbacks_))
      return false;
    const auto life = std::weak_ptr<int>(pinned_apply_lifetime_);
    RefreshFullProfiles(/*from_peer=*/true);
    if (life.expired())
      return false;
    RefreshOpenWebsiteProfiles();
    if (life.expired())
      return false;
    if (autofill_settings_ && IsWindowVisible(pinned_hwnd_))
      autofill_settings_->Refresh();
    if (life.expired())
      return false;
    if (active_section_ == Section::kAdvanced && chromium_settings_ &&
        IsWindowVisible(pinned_hwnd_))
      chromium_settings_->Refresh();
    return true;
  }
  bool HideForProfileManagement(HWND owner,
                                void* context,
                                HWND settings,
                                ProfileSettingsArea area,
                                const char* profile) {
    if (!AdmitProfiles(owner, context, settings, area, profile, true, false) ||
        (profile_downloads_ && profile_downloads_->pending()))
      return false;
    hidden_for_management_ = true;
    ShowWindow(settings, SW_HIDE);
    if (IsWindowVisible(settings)) {
      hidden_for_management_ = false;
      return false;
    }
    return true;
  }

  HWND DebuggingOwner() const { return open() ? pinned_hwnd_ : nullptr; }

  bool BindDebugging(HWND owner, void* context, DebuggingControl control) {
    if (!pinned_hwnd_ || owner != pinned_owner_ || context != context_ ||
        !control || !debugging_section_ || !OwnsPinnedInput(pinned_hwnd_))
      return false;
    if (!debugging_) {
      debugging_ =
          std::make_shared<DebuggingSettings>(pinned_hwnd_, context, control);
      debugging_->Mount(debugging_section_);
      UpdatePlaceholders(active_section_);
    }
    ShowAdvanced(active_section_);
    return true;
  }

  bool AdmitDebugging(HWND owner, void* context, HWND settings,
                      bool editing) const {
    return debugging_ && open() && pinned_hwnd_ == settings &&
           pinned_owner_ == owner && context_ == context &&
           active_section_ == Section::kAdvanced && !application_quit_key_ &&
           IsWindowVisible(settings) && IsWindowEnabled(settings) &&
           OwnsPinnedInput(settings) &&
           (!editing || CanRoutePinnedInput(GetForegroundWindow()));
  }

  bool BindTraffic(HWND owner,
                   void* context,
                   TrafficControlCallbacks callbacks) {
    if (!pinned_hwnd_ || owner != pinned_owner_ || context != context_ ||
        !OwnsPinnedInput(pinned_hwnd_) || !TrafficControl::Available(callbacks))
      return false;
    if (TrafficControl::Available(traffic_callbacks_))
      return traffic_callbacks_ == callbacks;
    traffic_callbacks_ = callbacks;
    EnsureLinksSection();
    traffic_section_.Children().Append(
        SettingsText(L"Traffic Control", 14, true));
    traffic_launcher_ = Button();
    traffic_launcher_.Content(box_value(L"Manage"));
    Name(traffic_launcher_, L"Manage Traffic Control");
    traffic_launcher_.Click(
        [this, weak = std::weak_ptr<int>(pinned_apply_lifetime_)](auto&&,
                                                                  auto&&) {
          if (!weak.expired())
            OpenTraffic();
        });
    StackPanel rows;
    AppendSettingsRow(rows, L"Route links from other apps to Spaces",
                      traffic_launcher_);
    traffic_section_.Children().Append(SettingsCard(rows));
    UpdatePlaceholders(active_section_);
    return true;
  }

  bool BindHover(HWND owner,
                 void* context,
                 LinkHoverSettingsCallbacks callbacks) {
    if (!WebsiteSettingsOwner(owner, context, pinned_hwnd_) ||
        !callbacks.read || !callbacks.set_modifier ||
        !callbacks.set_shift_click)
      return false;
    if (hover_callbacks_.read)
      return hover_callbacks_ == callbacks;
    int32_t modifier = -1;
    bool shift = false;
    if (!callbacks.read(context, pinned_hwnd_, &modifier, &shift) ||
        modifier < 0 || modifier > 4)
      return false;
    hover_callbacks_ = callbacks;
    EnsureLinksSection();
    hover_modifier_ = ComboBox();
    Name(hover_modifier_, L"Preview links on hover");
    for (const auto* name : {L"Shift", L"Alt", L"Control", L"Windows", L"Off"})
      hover_modifier_.Items().Append(box_value(name));
    hover_modifier_.SelectedIndex(modifier);
    hover_error_ = SettingsText(L"", 12, false, true);
    Automation::AutomationProperties::SetLiveSetting(
        hover_error_, Automation::Peers::AutomationLiveSetting::Polite);
    StackPanel rows;
    AppendSettingsRow(rows, L"Preview links on hover", hover_modifier_);
    traffic_section_.Children().Append(
        SettingsText(L"Hover previews", 15, true));
    traffic_section_.Children().Append(SettingsCard(rows));
    traffic_section_.Children().Append(hover_error_);
    const auto life = std::weak_ptr<int>(pinned_apply_lifetime_);
    hover_modifier_.SelectionChanged([this, life](auto&&, auto&&) {
      if (life.expired() || updating_hover_)
        return;
      const bool saved =
          AdmitHover(pinned_owner_, context_, pinned_hwnd_, true) &&
          hover_callbacks_.set_modifier(context_, pinned_hwnd_,
                                        hover_modifier_.SelectedIndex());
      if (life.expired())
        return;
      const bool read = RefreshHover();
      if (!saved && read)
        hover_error_.Text(
            L"Could not save this preference. Its current value has been "
            L"refreshed. Try again.");
    });
    UpdatePlaceholders(active_section_);
    return true;
  }
  bool AdmitHover(HWND owner,
                  void* context,
                  HWND settings,
                  bool editing) const {
    return WebsiteSettingsOwner(owner, context, settings) &&
           (!editing ||
            (active_section_ == Section::kLinks &&
             CanRoutePinnedInput(settings) && !traffic_ && !website_dialog_ &&
             !search_remove_dialog_ &&
             (!profile_settings_ || !profile_settings_->dialog_open()) &&
             (!site_styles_ || !site_styles_->dialog_open())));
  }
  bool RefreshHover() {
    if (!hover_callbacks_.read || !hover_modifier_ || !pinned_apply_lifetime_)
      return false;
    const auto life = std::weak_ptr<int>(pinned_apply_lifetime_);
    int32_t modifier = -1;
    bool shift = false;
    const bool read =
        hover_callbacks_.read(context_, pinned_hwnd_, &modifier, &shift) &&
        modifier >= 0 && modifier <= 4;
    if (life.expired())
      return false;
    updating_hover_ = true;
    hover_modifier_.IsEnabled(read);
    if (read)
      hover_modifier_.SelectedIndex(modifier);
    updating_hover_ = false;
    hover_error_.Text(read ? L""
                           : L"Could not read this preference. Reopen Settings "
                             L"and try again.");
    return read;
  }

  bool AdmitTraffic(HWND owner,
                    void* context,
                    HWND settings,
                    bool editing) const {
    return window_ && pinned_hwnd_ == settings && pinned_owner_ == owner &&
           context_ == context && !hidden_for_management_ &&
           TrafficControl::Available(traffic_callbacks_) &&
           IsWindowVisible(settings) && IsWindowEnabled(settings) &&
           OwnsPinnedInput(settings) &&
           (!editing ||
            (active_section_ == Section::kLinks && !website_dialog_ &&
             !search_remove_dialog_ &&
             (!profile_settings_ || !profile_settings_->dialog_open()) &&
             CanRoutePinnedInput(GetForegroundWindow())));
  }

  bool RefreshTraffic(HWND owner, void* context) {
    if (!window_ || !pinned_hwnd_ || owner != pinned_owner_ ||
        context != context_ || !TrafficControl::Available(traffic_callbacks_))
      return false;
    if (traffic_)
      traffic_->Refresh();
    return true;
  }

  bool Open(HWND owner,
            SettingsValues values,
            void* context,
            bool (*apply)(void*, Setting, bool),
            std::function<void()> closed,
            bool pinned_browser = false,
            uint32_t supported = kPinnedSettingsSidebar,
            SearchProviderSettingsCallbacks search_providers = {},
            NativeSearchSettingsCallbacks native_search = {},
            NativeDownloadSettingsCallbacks native_downloads = {},
            GeneralSettingsCallbacks general = {}) {
    if (pinned_browser && (!supported || (supported & ~kPinnedSettingsKnown)))
      return false;
    if (general.read &&
        (!pinned_browser || !GeneralSettings::Available(general)))
      return false;
    if (native_search.read &&
        (!pinned_browser || !search_providers.read ||
         !search_providers.validate || !search_providers.add ||
         !search_providers.remove ||
         !ProfileSearchSettings::Available(native_search)))
      return false;
    if (native_downloads.read &&
        (!pinned_browser || !search_providers.read ||
         !search_providers.validate || !search_providers.add ||
         !search_providers.remove ||
         !ProfileDownloadSettings::Available(native_downloads)))
      return false;
    if (window_) {
      if (pinned_browser &&
          (owner != pinned_owner_ || context != context_ ||
           supported != pinned_supported_ ||
           search_providers.read != search_providers_.read ||
           search_providers.validate != search_providers_.validate ||
           search_providers.add != search_providers_.add ||
           search_providers.remove != search_providers_.remove ||
           native_search.read != native_search_.read ||
           native_search.set_engine != native_search_.set_engine ||
           native_search.set_suggestions != native_search_.set_suggestions ||
           native_search.retry_mirror != native_search_.retry_mirror ||
           native_search.open_manage != native_search_.open_manage ||
           native_downloads.read != native_downloads_.read ||
           native_downloads.set_ask != native_downloads_.set_ask ||
           native_downloads.choose_folder != native_downloads_.choose_folder ||
           general.read != general_callbacks_.read ||
           general.set_restore_session !=
               general_callbacks_.set_restore_session ||
           general.set_warn_before_quitting !=
               general_callbacks_.set_warn_before_quitting ||
           general.set_automatic_updates !=
               general_callbacks_.set_automatic_updates ||
           general.check_updates != general_callbacks_.check_updates ||
           general.restart_update != general_callbacks_.restart_update ||
           general.open_default_apps != general_callbacks_.open_default_apps ||
           general.styles.read != general_callbacks_.styles.read ||
           general.styles.set != general_callbacks_.styles.set ||
           general.styles.update != general_callbacks_.styles.update ||
           general.styles.can_edit_current !=
               general_callbacks_.styles.can_edit_current ||
           general.styles.open_draft != general_callbacks_.styles.open_draft ||
           general.styles.read_draft != general_callbacks_.styles.read_draft ||
           general.styles.edit_draft != general_callbacks_.styles.edit_draft ||
           general.styles.save_draft != general_callbacks_.styles.save_draft ||
           general.styles.appearance != general_callbacks_.styles.appearance ||
           general.styles.restore != general_callbacks_.styles.restore ||
           general.styles.preview != general_callbacks_.styles.preview ||
           general.styles.preview_active !=
               general_callbacks_.styles.preview_active ||
           general.styles.editor != general_callbacks_.styles.editor ||
           general.styles.set_tint != general_callbacks_.styles.set_tint ||
           general.styles.script != general_callbacks_.styles.script ||
           general.styles.close_draft != general_callbacks_.styles.close_draft))
        return false;
      const auto lifetime = std::weak_ptr<int>(pinned_apply_lifetime_);
      if (hidden_for_management_) {
        ShowWindow(pinned_hwnd_, SW_SHOWNOACTIVATE);
        if (lifetime.expired())
          return false;
        hidden_for_management_ = false;
      }
      Update(values);
      if (pinned_hwnd_ && IsIconic(pinned_hwnd_))
        ShowWindow(pinned_hwnd_, SW_RESTORE);
      window_.Activate();
      if (general_settings_) {
        const auto lifetime = std::weak_ptr<int>(pinned_apply_lifetime_);
        general_settings_->Refresh();
        if (lifetime.expired())
          return false;
      }
      if (native_search.read && lifetime.expired())
        return false;
      if (SearchProvidersAvailable()) {
        const auto lifetime = std::weak_ptr<int>(pinned_apply_lifetime_);
        RefreshSearchProviders(
            search_profile_id_.empty() ? nullptr : search_profile_id_.c_str());
        return !lifetime.expired();
      }
      return true;
    }
    try {
      window_ = Window();
      window_.Title(L"Aven Settings");
      SetAppIcon(window_.AppWindow());
      HWND handle = nullptr;
      check_hresult(window_.as<::IWindowNative>()->get_WindowHandle(&handle));
      SetWindowLongPtrW(handle, GWLP_HWNDPARENT,
                        reinterpret_cast<LONG_PTR>(owner));
      if (GetWindow(handle, GW_OWNER) != owner) {
        Close();
        return false;
      }
      auto app_window = window_.AppWindow();
      app_window.IsShownInSwitchers(false);
      if (pinned_browser) {
        pinned_supported_ = supported;
        pinned_owner_ = owner;
        pinned_hwnd_ = handle;
        pinned_apply_lifetime_ = std::make_shared<int>(0);
      }
      context_ = context;
      apply_ = apply;
      search_providers_ = search_providers;
      native_search_ = native_search;
      native_downloads_ = native_downloads;
      general_callbacks_ = general;
      Build();
      Update(values);
      window_.Content(root_);
      {
        const auto life = std::weak_ptr<int>(pinned_apply_lifetime_);
        window_.Activated([this, life](auto&&, const auto& args) {
          if (life.expired())
            return;
          const bool active = args.WindowActivationState() !=
                              WindowActivationState::Deactivated;
          if (site_styles_)
            site_styles_->WindowActivationChanged(active);
          if (!active || life.expired())
            return;
          if (general_settings_)
            general_settings_->RefreshDefaultBrowser();
          if (!life.expired())
            RefreshOpenWebsiteProfiles();
          if (!life.expired() && diagnostics_ &&
              active_section_ == Section::kPrivacy)
            diagnostics_->Refresh();
          // Another Settings window may have changed the pending restore.
          if (!life.expired() && active_section_ == Section::kAdvanced &&
              workspace_export_ && workspace_export_->HasRestore() &&
              (!browser_import_ || !browser_import_->Open()) &&
              (!profile_settings_ || !profile_settings_->dialog_open()) &&
              CanSelectCommandSection(pinned_owner_, context_))
            workspace_export_->ShowRestore(true);
        });
      }
      settings_header_->Attach(window_, root_);
      const auto theme_root = make_weak(root_);
      const auto theme_window = make_weak(window_);
      const auto apply_theme = [theme_root, theme_window](auto&&, auto&&) {
        if (const auto root = theme_root.get())
          if (const auto window = theme_window.get())
            ApplySettingsCaption(window, root);
      };
      root_.ActualThemeChanged(apply_theme);
      root_.Loaded(apply_theme);
      ApplySettingsCaption(window_, root_);
      closed_token_ = window_.Closed(
          [this, owner, closed = std::move(closed), handle](auto&&, auto&&) {
            const HWND foreground = GetForegroundWindow();
            const bool restore_focus =
                foreground == owner ||
                (pinned_hwnd_
                     ? OwnsPinnedInput(foreground)
                     : foreground == handle ||
                           (foreground &&
                            GetAncestor(foreground, GA_ROOTOWNER) == owner));
            CloseSearchProviderConfirmation();
            CloseWebsiteProfiles();
            CloseTraffic();
            closed_token_ = {};
            window_ = nullptr;
            Reset();
            if (restore_focus)
              closed();
            // WinUI may activate an unrelated app when this owned window
            // is destroyed. Hand back only our own still-foreground HWND.
            if (restore_focus && foreground == handle &&
                GetForegroundWindow() == handle &&
                GetWindow(handle, GW_OWNER) == owner &&
                GetWindowThreadProcessId(owner, nullptr) ==
                    GetCurrentThreadId() &&
                IsWindowVisible(owner) && IsWindowEnabled(owner) &&
                !IsIconic(owner))
              SetForegroundWindow(owner);
          });
      RECT work{};
      MONITORINFO monitor{sizeof(monitor)};
      if (GetMonitorInfoW(MonitorFromWindow(owner, MONITOR_DEFAULTTONEAREST),
                          &monitor)) {
        work = monitor.rcWork;
      } else {
        GetWindowRect(owner, &work);
      }
      const UINT dpi = std::max(96u, GetDpiForWindow(owner));
      const int width = std::min(MulDiv(880, dpi, 96),
                                 static_cast<int>(work.right - work.left));
      const int height = std::min(MulDiv(670, dpi, 96),
                                  static_cast<int>(work.bottom - work.top));
      app_window.MoveAndResize(
          {work.left + (work.right - work.left - width) / 2,
           work.top + (work.bottom - work.top - height) / 2, width, height});
      window_.Activate();
      if (SearchProvidersAvailable()) {
        const auto lifetime = std::weak_ptr<int>(pinned_apply_lifetime_);
        RefreshSearchProviders(nullptr);
        return !lifetime.expired();
      }
      return true;
    } catch (const hresult_error&) {
      Close();
      return false;
    }
  }

  bool CanRoutePinnedInput(HWND target) const {
    return !application_quit_key_ && pinned_hwnd_ &&
           IsWindowVisible(pinned_hwnd_) && IsWindowEnabled(pinned_hwnd_) &&
           OwnsPinnedInput(target) && OwnsPinnedInput(GetForegroundWindow());
  }

  void Update(SettingsValues values) {
    values_ = values;
    if (!window_)
      return;
    updating_ = true;
    if (dock_)
      dock_.SelectedIndex(values.sidebar_right ? 1 : 0);
    if (full_url_)
      full_url_.IsOn(values.show_full_url);
    if (quick_view_)
      quick_view_.IsOn(values.quick_view_shift_click);
    updating_ = false;
    if (general_settings_)
      general_settings_->Refresh();
    if (site_styles_)
      site_styles_->Refresh();
    if (blocking_settings_)
      blocking_settings_->Refresh();
  }

  bool UpdatePinned(HWND owner, void* context, SettingsValues values) {
    if (!pinned_hwnd_ || owner != pinned_owner_ || context != context_ ||
        !OwnsPinnedInput(pinned_hwnd_))
      return false;
    Update(values);
    if (integrations_)
      integrations_->RefreshStatus();
    if (pinned_links_callbacks_.complete())
      RefreshPinnedLinksSettings(owner, context);
    return true;
  }

  bool RefreshPinnedGeneral(HWND owner, void* context) {
    if (!pinned_hwnd_ || owner != pinned_owner_ || context != context_ ||
        !OwnsPinnedInput(pinned_hwnd_) || !general_settings_)
      return false;
    const bool refreshed = general_settings_->Refresh();
    if (site_styles_)
      site_styles_->Refresh();
    if (blocking_settings_)
      blocking_settings_->Refresh();
    return refreshed;
  }

  bool RefreshPinnedSearchProviders(HWND owner, void* context) {
    return pinned_hwnd_ && owner == pinned_owner_ && context == context_ &&
           OwnsPinnedInput(pinned_hwnd_) && SearchProvidersAvailable() &&
           RefreshSearchProviders(search_profile_id_.empty()
                                      ? nullptr
                                      : search_profile_id_.c_str());
  }

  bool HideForSearchManagement(HWND owner, void* context) {
    if (!window_ || !profile_search_ || hidden_for_management_ ||
        owner != pinned_owner_ || context != context_ ||
        !CanRoutePinnedInput(pinned_hwnd_) ||
        GetForegroundWindow() != pinned_hwnd_ || search_remove_dialog_ ||
        website_dialog_ ||
        (profile_downloads_ && profile_downloads_->pending()))
      return false;
    const auto lifetime = std::weak_ptr<int>(pinned_apply_lifetime_);
    // Retain this owned window and its drafts while the browser shows the page.
    hidden_for_management_ = true;
    ShowWindow(pinned_hwnd_, SW_HIDE);
    if (lifetime.expired())
      return false;
    if (IsWindowVisible(pinned_hwnd_)) {
      hidden_for_management_ = false;
      return false;
    }
    return true;
  }

  void Close() {
    if (!window_)
      return;
    CloseSearchProviderConfirmation();
    CloseWebsiteProfiles();
    if (site_styles_)
      site_styles_->Close();
    if (profile_settings_)
      profile_settings_->Close();
    CloseTraffic();
    RevokeClosed();
    const auto window = std::exchange(window_, Window{nullptr});
    window.Close();
    Reset();
  }

 private:
  using Section = SettingsSection;

  bool OwnsPinnedInput(HWND target) const {
    if (!target || !pinned_hwnd_ ||
        GetWindow(pinned_hwnd_, GW_OWNER) != pinned_owner_ ||
        GetWindowThreadProcessId(target, nullptr) != GetCurrentThreadId()) {
      return false;
    }
    for (HWND root = GetAncestor(target, GA_ROOT);
         root && root != pinned_owner_; root = GetWindow(root, GW_OWNER)) {
      if (root == pinned_hwnd_)
        return true;
    }
    return false;
  }

  static TextBlock Label(const wchar_t* text, double size, bool heading) {
    TextBlock label;
    label.Text(text);
    label.FontSize(size);
    label.TextWrapping(TextWrapping::Wrap);
    if (heading) {
      label.FontWeight(Windows::UI::Text::FontWeight{600});
      Automation::AutomationProperties::SetHeadingLevel(
          label, Automation::Peers::AutomationHeadingLevel::Level2);
    }
    return label;
  }

  void EnsureLinksSection() {
    if (traffic_section_)
      return;
    traffic_section_ = StackPanel();
    traffic_section_.Spacing(13);
    traffic_section_.Visibility(Visibility::Collapsed);
    pane_.Children().Append(traffic_section_);
  }

  void OpenTraffic() {
    if (!root_ || !root_.XamlRoot() || traffic_ ||
        !AdmitTraffic(pinned_owner_, context_, pinned_hwnd_, true))
      return;
    auto next = std::make_unique<TrafficControl>();
    const auto weak = std::weak_ptr<int>(pinned_apply_lifetime_);
    const bool opened =
        next->Open(root_.XamlRoot(), pinned_hwnd_, context_, traffic_callbacks_,
                   weak, [this, weak](bool saved) {
                     if (weak.expired())
                       return;
                     // Closed is delivered on this XAML dispatcher. Keep the
                     // component alive until its handler has returned.
                     root_.DispatcherQueue().TryEnqueue([this, weak, saved] {
                       if (weak.expired())
                         return;
                       traffic_.reset();
                       if (saved) {
                         RefreshLinks(pinned_owner_, context_);
                         if (weak.expired())
                           return;
                       }
                       if (traffic_launcher_) {
                         traffic_launcher_.IsEnabled(true);
                         traffic_launcher_.Focus(FocusState::Programmatic);
                       }
                     });
                   });
    if (weak.expired())
      return;
    if (!opened) {
      error_.Text(L"Could not open Traffic Control. Try again.");
      error_.Visibility(Visibility::Visible);
      return;
    }
    traffic_ = std::move(next);
    traffic_launcher_.IsEnabled(false);
  }

  bool DismissTraffic() {
    if (!traffic_)
      return false;
    // Keep the shortcut in the dialog during composition and while its
    // Closed handler is waiting to restore focus to the launcher.
    traffic_->Dismiss();
    return true;
  }

  void CloseTraffic() {
    if (auto traffic = std::move(traffic_))
      traffic->Close();
  }

  struct ProfileOption {
    std::string id;
    hstring name;
    bool operator==(const ProfileOption&) const = default;
  };

  struct ProfileSnapshot {
    std::vector<ProfileOption> profiles;
    std::vector<std::pair<std::wstring, std::string>> rules;
    std::string active_profile;
  };

  struct RuleRow {
    Grid root;
    ComboBox profile;
    Button remove;
    std::string profile_id;
  };

  WebsiteSettingsCallbacks WebsiteCallbacks() const {
    if (website_callbacks_.complete())
      return website_callbacks_;
    return {links_callbacks_.read_websites, links_callbacks_.can_assign_website,
            links_callbacks_.assign_website};
  }
  bool AdmitWebsiteEntry() const {
    if (website_callbacks_.complete())
      return WebsiteSettingsOwner(pinned_owner_, context_, pinned_hwnd_) &&
             active_section_ == Section::kLinks &&
             CanRoutePinnedInput(pinned_hwnd_) && !website_dialog_ &&
             !search_remove_dialog_ &&
             (!profile_settings_ || !profile_settings_->dialog_open()) &&
             (!site_styles_ || !site_styles_->dialog_open());
    return AdmitLinks(pinned_owner_, context_, pinned_hwnd_,
                      LinksSettingsAction::kEdit);
  }
  ProfileSnapshot ReadWebsiteProfiles() const {
    ProfileSnapshot snapshot;
    const auto visitor =
        +[](void* sink, const WebsiteProfileOption* profiles,
            size_t profile_count, const WebsiteProfileRuleDisplay* rules,
            size_t rule_count, const char* active) {
          auto& data = *static_cast<ProfileSnapshot*>(sink);
          for (size_t index = 0; index < profile_count; ++index)
            data.profiles.push_back({profiles[index].id, profiles[index].name});
          for (size_t index = 0; index < rule_count; ++index)
            data.rules.emplace_back(rules[index].host, rules[index].profile_id);
          if (active)
            data.active_profile = active;
        };
    if (WebsiteCallbacks().read_websites) {
      if (!WebsiteCallbacks().read_websites(context_, pinned_hwnd_, &snapshot,
                                            visitor))
        return {};
    } else if (website_profiles_.read)
      website_profiles_.read(website_profiles_.context, &snapshot, visitor);
    return snapshot;
  }

  const char* SelectedProfile(
      const ComboBox& picker,
      const std::vector<ProfileOption>* options = nullptr) const {
    const auto& rows = options ? *options : profiles_;
    const int index = picker.SelectedIndex();
    return index >= 0 && static_cast<size_t>(index) < rows.size()
               ? rows[index].id.c_str()
               : nullptr;
  }

  int ProfileIndex(std::string_view id,
                   const std::vector<ProfileOption>* options = nullptr) const {
    const auto& rows = options ? *options : profiles_;
    const auto found = std::ranges::find(rows, id, &ProfileOption::id);
    return found == rows.end() ? -1 : static_cast<int>(found - rows.begin());
  }

  std::vector<SettingsProfileRow> ProfileRows(
      const std::vector<ProfileOption>& options) const {
    std::vector<SettingsProfileRow> rows;
    for (const auto& option : options) {
      // Keep the caller's own order and visibility. Only decorate a matching
      // public row from the richer, redacted profile snapshot.
      auto& row = rows.emplace_back();
      row.id = option.id;
      row.name = option.name;
      if (!profile_settings_ || !profile_settings_->readable())
        continue;
      const auto& profiles = profile_settings_->profiles();
      const auto found =
          std::ranges::find(profiles, option.id, &SettingsProfileRow::id);
      if (found != profiles.end() && !found->accessible)
        row.name = found->name;
      if (found != profiles.end() && found->accessible &&
          found->name == row.name) {
        row.icon = found->icon;
        row.accessible = true;
      }
    }
    return rows;
  }

  ComboBox MakeProfilePicker(
      const hstring& name,
      const std::vector<SettingsProfileRow>& rows) const {
    ComboBox picker;
    picker.Width(160);
    Name(picker, name);
    UpdateSettingsProfileOptions(picker, rows);
    return picker;
  }

  void ShowWebsiteProfileError(const hstring& message) {
    if (!website_error_ || website_error_.Text() == message)
      return;
    website_error_.Text(message);
    website_error_.Visibility(message.empty() ? Visibility::Collapsed
                                              : Visibility::Visible);
  }

  void ValidateWebsiteProfile() {
    if (updating_rules_ || !website_add_)
      return;
    const auto host = website_host_.Text();
    const auto id =
        SelectedProfile(website_profile_, &website_profile_options_);
    const bool valid =
        id && !host.empty() &&
        std::wstring_view(host).find(L'\0') == std::wstring_view::npos &&
        (WebsiteCallbacks().can_assign_website
             ? WebsiteCallbacks().can_assign_website(context_, pinned_hwnd_,
                                                     host.c_str(), id)
             : website_profiles_.can_assign &&
                   website_profiles_.can_assign(website_profiles_.context,
                                                host.c_str(), id));
    website_add_.IsEnabled(valid && !composing_host_);
    ShowWebsiteProfileError(!composing_host_ && !host.empty() && !valid
                                ? hstring(L"Enter a valid website host.")
                                : hstring());
  }

  bool SaveWebsiteProfile(const wchar_t* host, const char* id) {
    hstring message;
    const auto report = +[](void* sink, const wchar_t* error) {
      if (error)
        *static_cast<hstring*>(sink) = error;
    };
    const auto existing = website_rows_.find(host);
    const std::string prior = existing == website_rows_.end()
                                  ? std::string()
                                  : existing->second.profile_id;
    const bool saved =
        WebsiteCallbacks().assign_website
            ? WebsiteCallbacks().assign_website(
                  context_, pinned_hwnd_, host,
                  prior.empty() ? nullptr : prior.c_str(), id, &message, report)
            : website_profiles_.set &&
                  website_profiles_.set(website_profiles_.context, host, id,
                                        &message, report);
    if (!saved && message.empty())
      message = L"Could not save this website profile.";
    ShowWebsiteProfileError(message);
    return saved;
  }

  void AddWebsiteProfile() {
    if (!website_dialog_ || composing_host_ || !website_add_ ||
        !website_add_.IsEnabled())
      return;
    const auto host = website_host_.Text();
    const auto id =
        SelectedProfile(website_profile_, &website_profile_options_);
    if (id && SaveWebsiteProfile(host.c_str(), id)) {
      website_host_.Text(L"");
      RefreshWebsiteRules(ReadWebsiteProfiles());
    }
    website_host_.Focus(FocusState::Programmatic);
  }

  RuleRow MakeWebsiteRule(const std::wstring& host) {
    RuleRow row;
    row.root.Margin({10, 3, 10, 3});
    row.root.ColumnSpacing(10);
    row.root.ColumnDefinitions().Append(ColumnDefinition());
    for (int index = 0; index < 2; ++index) {
      ColumnDefinition column;
      column.Width({0, GridUnitType::Auto});
      row.root.ColumnDefinitions().Append(column);
    }
    auto label = Label(host.c_str(), 14, false);
    label.TextWrapping(TextWrapping::NoWrap);
    label.TextTrimming(TextTrimming::CharacterEllipsis);
    label.VerticalAlignment(VerticalAlignment::Center);
    Name(label, hstring(host));
    ToolTipService::SetToolTip(label, box_value(hstring(host)));
    row.root.Children().Append(label);
    row.profile = MakeProfilePicker(hstring(L"Profile for " + host),
                                    website_profile_rows_);
    Grid::SetColumn(row.profile, 1);
    row.root.Children().Append(row.profile);
    row.profile.SelectionChanged([this, host](const auto& sender, auto&&) {
      if (!website_dialog_ || updating_rules_)
        return;
      const auto current = website_rows_.find(host);
      const auto picker = sender.template as<ComboBox>();
      if (current == website_rows_.end() || current->second.profile != picker)
        return;
      const char* id = SelectedProfile(picker, &website_profile_options_);
      if (!id || current->second.profile_id == id)
        return;
      if (SaveWebsiteProfile(host.c_str(), id)) {
        RefreshWebsiteRules(ReadWebsiteProfiles());
      } else {
        updating_rules_ = true;
        picker.SelectedIndex(ProfileIndex(current->second.profile_id,
                                          &website_profile_options_));
        updating_rules_ = false;
      }
    });
    const hstring remove_name(L"Remove rule for " + host);
    Name(row.remove, remove_name);
    row.remove.Content(Glyph(L"\uE738", 12));
    ToolTipService::SetToolTip(row.remove, box_value(remove_name));
    Grid::SetColumn(row.remove, 2);
    row.root.Children().Append(row.remove);
    row.remove.Click([this, host](const auto& sender, auto&&) {
      const auto current = website_rows_.find(host);
      if (!website_dialog_ || current == website_rows_.end() ||
          current->second.remove != sender.template as<Button>() ||
          !SaveWebsiteProfile(host.c_str(), nullptr))
        return;
      RefreshWebsiteRules(ReadWebsiteProfiles());
      const auto next = website_rows_.lower_bound(host);
      if (next != website_rows_.end()) {
        next->second.remove.Focus(FocusState::Programmatic);
      } else if (!website_rows_.empty()) {
        website_rows_.rbegin()->second.remove.Focus(FocusState::Programmatic);
      } else {
        website_host_.Focus(FocusState::Programmatic);
      }
    });
    return row;
  }

  void RefreshOpenWebsiteProfiles() {
    // The Links bridge accepts website reads only from foreground Settings.
    // Retry on activation so a background notification cannot erase the form.
    if (!website_dialog_)
      return;
    if (pinned_hwnd_ && (GetForegroundWindow() != pinned_hwnd_ ||
                         !CanRoutePinnedInput(pinned_hwnd_))) {
      // A protected profile can lock in another window. Drop the old
      // labels immediately, even before this dialog can read rules again.
      if (profile_settings_ && !website_profile_options_.empty() &&
          (!profile_settings_->readable() ||
           std::ranges::any_of(
               website_profile_options_, [&](const auto& option) {
                 const auto& current = profile_settings_->profiles();
                 const auto row = std::ranges::find(current, option.id,
                                                    &SettingsProfileRow::id);
                 return row == current.end() || !row->accessible;
               })))
        RefreshWebsiteRules({});
      return;
    }
    RefreshWebsiteRules(ReadWebsiteProfiles());
  }

  void RefreshWebsiteRules(const ProfileSnapshot& snapshot) {
    const auto selection =
        SelectedProfile(website_profile_, &website_profile_options_);
    const std::string selected = selection ? selection
                                 : website_selected_profile_.empty()
                                     ? snapshot.active_profile
                                     : website_selected_profile_;
    website_selected_profile_ = selected;
    updating_rules_ = true;
    // Icons come from the profile snapshot, outside the website ID/name
    // list. The keyed updater preserves unchanged controls and focus.
    auto rows = ProfileRows(snapshot.profiles);
    const bool profiles_changed = website_profile_rows_ != rows;
    website_profile_options_ = snapshot.profiles;
    if (profiles_changed) {
      website_profile_rows_ = std::move(rows);
      UpdateSettingsProfileOptions(website_profile_, website_profile_rows_);
    }
    const auto index_of_selected =
        ProfileIndex(selected, &website_profile_options_);
    website_profile_.SelectedIndex(index_of_selected);
    auto children = website_rule_list_.Children();
    std::set<std::wstring_view> present;
    for (const auto& rule : snapshot.rules)
      present.insert(rule.first);
    for (auto it = website_rows_.begin(); it != website_rows_.end();) {
      if (present.contains(it->first)) {
        ++it;
      } else {
        uint32_t position = 0;
        if (children.IndexOf(it->second.root, position))
          children.RemoveAt(position);
        it = website_rows_.erase(it);
      }
    }
    uint32_t index = 0;
    for (const auto& [host, profile] : snapshot.rules) {
      auto found = website_rows_.find(host);
      if (found == website_rows_.end()) {
        found = website_rows_.emplace(host, MakeWebsiteRule(host)).first;
        children.InsertAt(index, found->second.root);
      } else if (profiles_changed) {
        UpdateSettingsProfileOptions(found->second.profile,
                                     website_profile_rows_);
      }
      found->second.profile_id = profile;
      found->second.profile.SelectedIndex(
          ProfileIndex(profile, &website_profile_options_));
      ++index;
    }
    website_empty_.Visibility(snapshot.rules.empty() ? Visibility::Visible
                                                     : Visibility::Collapsed);
    updating_rules_ = false;
    ValidateWebsiteProfile();
  }

  void OpenWebsiteProfiles() {
    if (!root_ || !root_.XamlRoot() || website_dialog_ ||
        (!WebsiteCallbacks().read_websites &&
         (!website_profiles_.read || !website_profiles_.can_assign ||
          !website_profiles_.set)) ||
        (pinned_hwnd_ && !AdmitWebsiteEntry()))
      return;
    ContentDialog dialog;
    dialog.XamlRoot(root_.XamlRoot());
    dialog.Title(box_value(L"Website Profiles"));
    winui::AvenPrompt::Decorate(dialog, PromptKind::kNormal, true);
    dialog.CloseButtonText(L"Done");
    StackPanel content;
    content.Spacing(12);
    content.MaxWidth(520);
    content.Children().Append(
        Label(L"Open a website with a specific profile in any Space. Rules "
              L"match the exact host.",
              14, false));
    Grid entry;
    entry.ColumnSpacing(10);
    entry.ColumnDefinitions().Append(ColumnDefinition());
    for (int index = 0; index < 2; ++index) {
      ColumnDefinition column;
      column.Width({0, GridUnitType::Auto});
      entry.ColumnDefinitions().Append(column);
    }
    website_host_ = TextBox();
    website_host_.PlaceholderText(L"example.com");
    Name(website_host_, L"Website host");
    website_profile_ = MakeProfilePicker(L"Profile", website_profile_rows_);
    Grid::SetColumn(website_profile_, 1);
    website_add_ = Button();
    website_add_.Content(box_value(L"Add"));
    Grid::SetColumn(website_add_, 2);
    entry.Children().Append(website_host_);
    entry.Children().Append(website_profile_);
    entry.Children().Append(website_add_);
    content.Children().Append(entry);

    website_error_ = Label(L"", 13, false);
    website_error_.Visibility(Visibility::Collapsed);
    Automation::AutomationProperties::SetLiveSetting(
        website_error_, Automation::Peers::AutomationLiveSetting::Polite);
    content.Children().Append(website_error_);
    website_empty_ = Label(L"No website profiles assigned", 14, false);
    website_empty_.HorizontalAlignment(HorizontalAlignment::Center);
    website_empty_.Margin({0, 24, 0, 24});
    StackPanel list;
    list.Children().Append(website_empty_);
    website_rule_list_ = StackPanel();
    list.Children().Append(website_rule_list_);
    ScrollViewer scroll;
    scroll.MaxHeight(240);
    scroll.HorizontalScrollBarVisibility(ScrollBarVisibility::Disabled);
    scroll.Content(list);
    content.Children().Append(scroll);
    dialog.Content(content);

    website_host_.TextChanged([this](const auto& sender, auto&&) {
      if (website_host_ == sender.template as<TextBox>())
        ValidateWebsiteProfile();
    });
    website_host_.TextCompositionStarted([this](const auto& sender, auto&&) {
      if (website_host_ != sender.template as<TextBox>())
        return;
      composing_host_ = true;
      ValidateWebsiteProfile();
    });
    website_host_.TextCompositionEnded([this](const auto& sender, auto&&) {
      if (website_host_ != sender.template as<TextBox>())
        return;
      composing_host_ = false;
      ValidateWebsiteProfile();
    });
    website_host_.PreviewKeyDown(
        [this](const auto& sender, const Input::KeyRoutedEventArgs& event) {
          if (website_host_ == sender.template as<TextBox>() &&
              event.Key() == Windows::System::VirtualKey::Enter &&
              !composing_host_) {
            event.Handled(true);
            AddWebsiteProfile();
          }
        });
    website_profile_.SelectionChanged([this](const auto& sender, auto&&) {
      if (website_profile_ == sender.template as<ComboBox>()) {
        if (!updating_rules_)
          if (const auto id =
                  SelectedProfile(website_profile_, &website_profile_options_))
            website_selected_profile_ = id;
        ValidateWebsiteProfile();
      }
    });
    website_add_.Click([this](const auto& sender, auto&&) {
      if (website_add_ == sender.template as<Button>())
        AddWebsiteProfile();
    });
    dialog.Opened([weak = make_weak(website_host_)](auto&&, auto&&) {
      if (const auto host = weak.get())
        host.Focus(FocusState::Programmatic);
    });
    website_dialog_ = dialog;
    RefreshWebsiteRules(ReadWebsiteProfiles());
    website_closed_ = dialog.Closed([this](const auto& sender, auto&&) {
      sender.template as<ContentDialog>().Closed(website_closed_);
      website_dialog_ = nullptr;
      website_closed_ = {};
      ResetWebsiteProfiles();
      if (website_launcher_) {
        website_launcher_.IsEnabled(true);
        website_launcher_.Focus(FocusState::Programmatic);
      }
    });
    website_launcher_.IsEnabled(false);
    try {
      dialog.ShowAsync();
    } catch (const hresult_error&) {
      dialog.Closed(website_closed_);
      website_dialog_ = nullptr;
      website_closed_ = {};
      ResetWebsiteProfiles();
      website_launcher_.IsEnabled(true);
      error_.Text(L"Could not open Website Profiles.");
      error_.Visibility(Visibility::Visible);
    }
  }

  void CloseWebsiteProfiles() {
    if (auto dialog = std::exchange(website_dialog_, ContentDialog{nullptr})) {
      dialog.Closed(website_closed_);
      website_closed_ = {};
      ResetWebsiteProfiles();
      dialog.Hide();
    }
  }

  void ResetWebsiteProfiles() {
    website_rows_.clear();
    website_profile_options_.clear();
    website_profile_rows_.clear();
    website_selected_profile_.clear();
    website_host_ = nullptr;
    website_profile_ = nullptr;
    website_add_ = nullptr;
    website_empty_ = nullptr;
    website_error_ = nullptr;
    website_rule_list_ = nullptr;
    composing_host_ = false;
    updating_rules_ = false;
  }

  struct SearchProviderOption {
    std::string id;
    std::wstring name;
    std::wstring query_url;
    bool operator==(const SearchProviderOption&) const = default;
  };

  struct SearchSnapshot {
    std::vector<ProfileOption> profiles;
    std::vector<SearchProviderOption> providers;
    std::string selected;
    bool received = false;
    bool valid = true;
  };

  struct SearchRow {
    Grid root;
    TextBlock name;
    TextBlock url;
    Button remove;
    SearchProviderOption provider;
  };

  bool SearchProvidersAvailable() const {
    return pinned_hwnd_ && search_providers_.read &&
           search_providers_.validate && search_providers_.add &&
           search_providers_.remove;
  }

  void ShowSearchProviderError(const hstring& message,
                               bool save_error = false) {
    search_save_error_ = save_error;
    if (!search_error_ || search_error_.Text() == message)
      return;
    search_error_.Text(message);
    search_error_.Visibility(message.empty() ? Visibility::Collapsed
                                             : Visibility::Visible);
  }

  void ValidateSearchProvider() {
    if (updating_search_ || search_calling_ || !search_add_)
      return;
    search_add_.IsEnabled(false);
    if (composing_search_name_ || composing_search_url_)
      return;
    const auto name = search_name_.Text();
    const auto url = search_url_.Text();
    if (search_profile_id_.empty() ||
        std::wstring_view(name).find(L'\0') != std::wstring_view::npos ||
        std::wstring_view(url).find(L'\0') != std::wstring_view::npos) {
      ShowSearchProviderError(
          L"Enter a name and an HTTP or HTTPS query URL with "
          L"{query} in its path or query.");
      return;
    }
    SearchProviderValidation validation{};
    const auto lifetime = std::weak_ptr<int>(pinned_apply_lifetime_);
    search_calling_ = true;
    const bool read =
        search_providers_.validate(context_, search_profile_id_.c_str(),
                                   name.c_str(), url.c_str(), &validation);
    if (lifetime.expired())
      return;
    search_calling_ = false;
    search_add_.IsEnabled(read && validation.can_add && !validation.duplicate);
    ShowSearchProviderError(
        !read ? L"Could not validate this provider. Select its profile again."
        : validation.duplicate ? L"A provider with this name already exists."
        : !url.empty() && !validation.can_add
            ? L"Enter a name and an HTTP or HTTPS query URL with {query} in "
              L"its "
              L"path or query."
            : L"");
  }

  SearchRow MakeSearchProviderRow(const std::string& id) {
    SearchRow row;
    row.root.ColumnSpacing(12);
    row.root.Margin({0, 4, 0, 4});
    row.root.ColumnDefinitions().Append(ColumnDefinition());
    ColumnDefinition action;
    action.Width({0, GridUnitType::Auto});
    row.root.ColumnDefinitions().Append(action);
    StackPanel labels;
    labels.Spacing(3);
    row.name = Label(L"", 14, false);
    row.url = Label(L"", 12, false);
    row.url.TextWrapping(TextWrapping::NoWrap);
    row.url.TextTrimming(TextTrimming::CharacterEllipsis);
    labels.Children().Append(row.name);
    labels.Children().Append(row.url);
    row.root.Children().Append(labels);
    row.remove.Content(Glyph(L"\uE738", 12));
    row.remove.VerticalAlignment(VerticalAlignment::Center);
    Grid::SetColumn(row.remove, 1);
    row.root.Children().Append(row.remove);
    row.remove.Click(
        [this, id, lifetime = std::weak_ptr<int>(pinned_apply_lifetime_)](
            const auto& sender, auto&&) {
          if (lifetime.expired())
            return;
          const auto found = search_rows_.find(id);
          if (found != search_rows_.end() &&
              found->second.remove == sender.template as<Button>())
            ConfirmSearchProviderRemoval(found->second);
        });
    return row;
  }

  void RefreshFullProfiles(bool from_peer = false) {
    if (hidden_for_management_ || !profile_settings_ ||
        profile_settings_->calling() || search_profile_id_.empty())
      return;
    const auto life = std::weak_ptr<int>(pinned_apply_lifetime_);
    profile_settings_->Refresh(search_profile_id_);
    if (life.expired())
      return;
    const bool readable = profile_settings_->readable();
    const bool accessible = profile_settings_->accessible();
    // Refresh native values and the list of authorized IDs when a peer
    // changes the roster. Ordinary preference notifications should leave
    // pending folder choices, focus and provider drafts alone.
    if (from_peer && readable && !search_calling_ && !updating_search_ &&
        !std::ranges::equal(
            profiles_, profile_settings_->profiles(),
            [](const ProfileOption& option, const SettingsProfileRow& row) {
              return option.id == row.id &&
                     std::wstring_view(option.name) == row.name;
            })) {
      RefreshSearchProviders(search_profile_id_.c_str());
      return;
    }
    profiles_controls_.Visibility(
        readable && accessible ? Visibility::Visible : Visibility::Collapsed);
    search_profile_.Visibility(readable ? Visibility::Visible
                                        : Visibility::Collapsed);
    profile_settings_->locked().Visibility(
        readable && !accessible ? Visibility::Visible : Visibility::Collapsed);
    updating_search_ = true;
    if (readable) {
      UpdateSettingsProfileOptions(search_profile_, ProfileRows(profiles_));
      search_profile_.SelectedIndex(ProfileIndex(search_profile_id_));
    } else {
      search_profile_.Items().Clear();
    }
    updating_search_ = false;
  }

  bool CanEditProfileControls(const std::string& profile) const {
    return active_section_ == Section::kProfiles && !profile.empty() &&
           search_profile_id_ == profile && !search_remove_dialog_ &&
           !website_dialog_ && CanRoutePinnedInput(pinned_hwnd_) &&
           (!profile_settings_ || (profile_settings_->accessible() &&
                                   profile_settings_->selected() == profile &&
                                   !profile_settings_->has_draft()));
  }

  bool RefreshSearchProviders(const char* requested,
                              bool reset_drafts = false) {
    const auto lifetime = std::weak_ptr<int>(pinned_apply_lifetime_);
    const bool read = ReadSearchProviders(requested, reset_drafts);
    if (lifetime.expired())
      return false;
    if (profile_search_) {
      // Native reads never borrow a previous profile after a refused selection.
      const std::string profile = read ? search_profile_id_ : std::string{};
      profile_search_->Refresh(profile);
      if (lifetime.expired())
        return false;
      if (search_profile_id_ != profile)
        profile_search_->Refresh(std::string{});
    }
    if (profile_downloads_) {
      const std::string profile = read ? search_profile_id_ : std::string{};
      profile_downloads_->Refresh(profile);
      if (lifetime.expired())
        return false;
      if (search_profile_id_ != profile)
        profile_downloads_->Refresh(std::string{});
    }
    RefreshFullProfiles();
    return read;
  }

  bool ReadSearchProviders(const char* requested, bool reset_drafts) {
    if (!SearchProvidersAvailable() || !search_profile_ || search_calling_)
      return false;
    const std::string profile = requested ? requested : "";
    SearchSnapshot snapshot;
    const auto lifetime = std::weak_ptr<int>(pinned_apply_lifetime_);
    search_calling_ = true;
    const bool read = search_providers_.read(
        context_, requested, &snapshot,
        [](void* sink, const WebsiteProfileOption* profiles,
           size_t profile_count, const char* selected,
           const SearchProviderDisplay* providers, size_t provider_count) {
          auto& data = *static_cast<SearchSnapshot*>(sink);
          if (data.received || !selected || (profile_count && !profiles) ||
              (provider_count && !providers)) {
            data.valid = false;
            return;
          }
          data.received = true;
          data.selected = selected;
          std::set<std::string> profile_ids;
          for (size_t i = 0; i < profile_count; ++i) {
            if (!profiles[i].id || !*profiles[i].id || !profiles[i].name ||
                !profile_ids.insert(profiles[i].id).second) {
              data.valid = false;
              return;
            }
            data.profiles.push_back({profiles[i].id, profiles[i].name});
          }
          std::set<std::string> ids;
          for (size_t i = 0; i < provider_count; ++i) {
            const auto& row = providers[i];
            if (!row.id || !*row.id || !row.name || !row.query_url ||
                !ids.insert(row.id).second) {
              data.valid = false;
              return;
            }
            data.providers.push_back({row.id, row.name, row.query_url});
          }
        });
    if (lifetime.expired())
      return false;
    search_calling_ = false;
    if (!read || !snapshot.received || !snapshot.valid ||
        (!profile.empty() && snapshot.selected != profile) ||
        snapshot.selected.empty() ||
        std::ranges::count(snapshot.profiles, snapshot.selected,
                           &ProfileOption::id) != 1) {
      search_add_.IsEnabled(false);
      ShowSearchProviderError(
          L"Could not read this profile's search providers. Select a profile "
          L"again.");
      return false;
    }
    auto children = search_list_.Children();
    uint32_t row_index = 0;
    const bool unchanged =
        search_profile_id_ == snapshot.selected &&
        profiles_ == snapshot.profiles &&
        children.Size() == snapshot.providers.size() &&
        search_rows_.size() == snapshot.providers.size() &&
        std::ranges::all_of(snapshot.providers, [&](const auto& provider) {
          const auto found = search_rows_.find(provider.id);
          return found != search_rows_.end() &&
                 found->second.provider == provider &&
                 children.GetAt(row_index++) == found->second.root;
        });
    if (profile_search_ && unchanged && !reset_drafts) {
      if (!search_save_error_)
        ValidateSearchProvider();
      return true;
    }
    updating_search_ = true;
    if (profiles_ != snapshot.profiles) {
      profiles_ = std::move(snapshot.profiles);
      UpdateSettingsProfileOptions(search_profile_, ProfileRows(profiles_));
    }
    search_profile_id_ = snapshot.selected;
    search_profile_.SelectedIndex(ProfileIndex(search_profile_id_));
    if (reset_drafts) {
      search_name_.Text(L"");
      search_url_.Text(L"");
    }
    if (!unchanged)
      ++search_generation_;
    std::set<std::string_view> present;
    for (const auto& row : snapshot.providers)
      present.insert(row.id);
    for (auto it = search_rows_.begin(); it != search_rows_.end();) {
      if (present.contains(it->first)) {
        ++it;
      } else {
        uint32_t position = 0;
        if (children.IndexOf(it->second.root, position))
          children.RemoveAt(position);
        it = search_rows_.erase(it);
      }
    }
    uint32_t index = 0;
    for (const auto& provider : snapshot.providers) {
      auto found = search_rows_.find(provider.id);
      if (found == search_rows_.end())
        found = search_rows_
                    .emplace(provider.id, MakeSearchProviderRow(provider.id))
                    .first;
      auto& row = found->second;
      row.provider = provider;
      row.name.Text(hstring(provider.name));
      row.url.Text(hstring(provider.query_url));
      ToolTipService::SetToolTip(row.url,
                                 box_value(hstring(provider.query_url)));
      const hstring remove_name(L"Remove " + provider.name);
      Name(row.remove, remove_name);
      ToolTipService::SetToolTip(row.remove, box_value(remove_name));
      uint32_t position = 0;
      if (!children.IndexOf(row.root, position)) {
        children.InsertAt(index, row.root);
      } else if (position != index) {
        children.RemoveAt(position);
        children.InsertAt(index, row.root);
      }
      ++index;
    }
    updating_search_ = false;
    if (!unchanged || reset_drafts || !search_save_error_)
      ValidateSearchProvider();
    return true;
  }

  void AddSearchProvider() {
    if (search_calling_ || !CanEditProfileControls(search_profile_id_) ||
        composing_search_name_ || composing_search_url_)
      return;
    const auto lifetime = std::weak_ptr<int>(pinned_apply_lifetime_);
    const std::string profile = search_profile_id_;
    ValidateSearchProvider();
    if (lifetime.expired() || !CanEditProfileControls(profile) ||
        !search_add_.IsEnabled())
      return;
    const auto name = search_name_.Text();
    const auto url = search_url_.Text();
    hstring error;
    search_calling_ = true;
    const bool saved = search_providers_.add(
        context_, profile.c_str(), name.c_str(), url.c_str(), &error,
        [](void* sink, const wchar_t* text) {
          if (text)
            *static_cast<hstring*>(sink) = text;
        });
    if (lifetime.expired())
      return;
    search_calling_ = false;
    if (!saved) {
      ShowSearchProviderError(
          error.empty() ? L"Could not save this search provider." : error,
          true);
      return;
    }
    updating_search_ = true;
    search_name_.Text(L"");
    search_url_.Text(L"");
    updating_search_ = false;
    RefreshSearchProviders(profile.c_str());
    if (!lifetime.expired() && CanRoutePinnedInput(pinned_hwnd_))
      search_name_.Focus(FocusState::Programmatic);
  }

  void ConfirmSearchProviderRemoval(const SearchRow& row) {
    if (search_calling_ || !CanEditProfileControls(search_profile_id_) ||
        !root_.XamlRoot())
      return;
    const auto provider = row.provider;
    const auto profile = search_profile_id_;
    const auto generation = search_generation_;
    const auto lifetime = std::weak_ptr<int>(pinned_apply_lifetime_);
    ContentDialog dialog;
    dialog.XamlRoot(root_.XamlRoot());
    dialog.Title(
        box_value(hstring(L"Remove \u201c" + provider.name + L"\u201d?")));
    winui::AvenPrompt::Decorate(dialog, PromptKind::kDestructive);
    dialog.Content(
        box_value(L"Its saved search address will be removed from "
                  L"this profile's command bar."));
    dialog.PrimaryButtonText(L"Remove Provider");
    dialog.CloseButtonText(L"Cancel");
    dialog.DefaultButton(ContentDialogButton::Close);
    search_remove_dialog_ = dialog;
    search_remove_closed_ = dialog.Closed(
        [this, lifetime, provider, profile, generation](
            const auto& sender, const ContentDialogClosedEventArgs& args) {
          if (lifetime.expired() ||
              search_remove_dialog_ != sender.template as<ContentDialog>())
            return;
          search_remove_dialog_.Closed(search_remove_closed_);
          search_remove_closed_ = {};
          search_remove_dialog_ = nullptr;
          if (args.Result() != ContentDialogResult::Primary)
            return;
          const auto current = search_rows_.find(provider.id);
          if (search_calling_ || generation != search_generation_ ||
              current == search_rows_.end() ||
              current->second.provider != provider ||
              !CanEditProfileControls(profile))
            return;
          hstring error;
          search_calling_ = true;
          const bool saved = search_providers_.remove(
              context_, profile.c_str(), provider.id.c_str(), &error,
              [](void* sink, const wchar_t* text) {
                if (text)
                  *static_cast<hstring*>(sink) = text;
              });
          if (lifetime.expired())
            return;
          search_calling_ = false;
          if (!saved) {
            ShowSearchProviderError(
                error.empty() ? L"Could not remove this search provider."
                              : error,
                true);
            return;
          }
          RefreshSearchProviders(profile.c_str());
          if (!lifetime.expired() && CanRoutePinnedInput(pinned_hwnd_))
            search_name_.Focus(FocusState::Programmatic);
        });
    try {
      dialog.ShowAsync();
    } catch (const hresult_error&) {
      CloseSearchProviderConfirmation();
      ShowSearchProviderError(L"Could not open the removal confirmation.");
    }
  }

  void CloseSearchProviderConfirmation() {
    if (auto dialog =
            std::exchange(search_remove_dialog_, ContentDialog{nullptr})) {
      dialog.Closed(search_remove_closed_);
      search_remove_closed_ = {};
      dialog.Hide();
    }
  }

  void ShowAdvanced(Section section) {
    const bool show = section == Section::kAdvanced;
    if (recovery_row_) {
      if (!show) {
        recovery_message_.Visibility(Visibility::Collapsed);
      } else {
        const auto status =
            profiles_callbacks_.recovery_folder(context_, pinned_hwnd_, false);
        recovery_row_.Visibility(status == RecoveryFolderStatus::kReady
                                     ? Visibility::Visible
                                     : Visibility::Collapsed);
      }
    }
    if (workspace_export_)
      workspace_export_->ShowRestore(show);
    if (browser_import_ || workspace_export_ || recovery_row_) {
      if (!show && browser_import_)
        browser_import_->Dismiss(false);
      import_section_.Visibility(show ? Visibility::Visible
                                      : Visibility::Collapsed);
    }
    if (chromium_settings_) {
      chromium_section_.Visibility(show ? Visibility::Visible
                                        : Visibility::Collapsed);
      if (show)
        chromium_settings_->Refresh();
    }
    if (debugging_) {
      debugging_section_.Visibility(show ? Visibility::Visible
                                         : Visibility::Collapsed);
      debugging_->Show(show);
    }
  }

  SettingsCapabilities Capabilities() const {
    SettingsCapabilities capabilities;
    capabilities.debugging = debugging_ != nullptr;
    capabilities.chromium_settings = chromium_settings_ != nullptr;
    capabilities.browser_import = browser_import_ != nullptr;
    capabilities.workspace_export = workspace_export_ != nullptr;
    capabilities.workspace_restore =
        workspace_export_ && workspace_export_->HasRestore();
    capabilities.providers = SearchProvidersAvailable();
    capabilities.search = profile_search_ != nullptr;
    capabilities.downloads = profile_downloads_ != nullptr;
    capabilities.shortcuts = shortcuts_settings_ != nullptr;
    capabilities.general = general_settings_ != nullptr;
    capabilities.default_apps = general_settings_ && general_settings_->HasDefaultApps();
    capabilities.updates = general_settings_ && general_settings_->HasUpdates();
    capabilities.styles = site_styles_ != nullptr;
    capabilities.blocking = blocking_settings_ != nullptr;
    capabilities.profiles = profile_settings_ != nullptr;
    capabilities.profile_pages =
        profile_settings_ && profiles_callbacks_.open_page;

    capabilities.autofill = autofill_settings_ != nullptr;
    capabilities.links = links_settings_ != nullptr;
    capabilities.hover = !pinned_hwnd_ || hover_callbacks_.read;
    capabilities.traffic = traffic_launcher_ != nullptr;
    capabilities.glance_open = glance_launcher_callbacks_.complete();
    capabilities.glance_shortcut = glance_shortcut_callbacks_.complete();
    capabilities.glance_modifier = glance_modifier_callbacks_.complete();
    capabilities.glance_archive = glance_archive_callbacks_.complete();
    capabilities.pinned_links = pinned_links_callbacks_.complete();
    capabilities.shift_click = quick_view_ != nullptr;
    capabilities.websites = website_launcher_ != nullptr;
    capabilities.icon = icon_settings_ != nullptr;
    capabilities.integrations = integrations_ != nullptr;
    return capabilities;
  }

  void UpdatePlaceholders(Section section) {
    const auto content = section == Section::kGeneral
                             ? StackPanel{nullptr}
                             : SettingsPlaceholders(section, Capabilities());
    placeholders_.Child(content);
    placeholders_.Visibility(content && content.Children().Size()
                                 ? Visibility::Visible
                                 : Visibility::Collapsed);
  }

  void Build() {
    root_ = SettingsBackground();
    root_.KeyboardAcceleratorPlacementMode(
        Input::KeyboardAcceleratorPlacementMode::Hidden);
    RowDefinition title_row;
    title_row.Height({0, GridUnitType::Auto});
    root_.RowDefinitions().Append(title_row);
    root_.RowDefinitions().Append(RowDefinition());
    ColumnDefinition sidebar;
    sidebar.Width({256, GridUnitType::Pixel});
    root_.ColumnDefinitions().Append(sidebar);
    root_.ColumnDefinitions().Append(ColumnDefinition());

    ListView sections;
    sections.Margin({12, 12, 4, 12});
    sections.Background(Brush({0, 0, 0, 0}, 0));
    sections.SelectionMode(ListViewSelectionMode::Single);
    sections_ = sections;
    sections.BorderThickness({0, 0, 0, 0});
    sections.Padding({0, 0, 0, 0});
    Name(sections, L"Settings sections");
    const auto general = AppendSettingsSections(sections);
    const bool search_providers = SearchProvidersAvailable();
    Grid::SetRow(sections, 1);
    root_.Children().Append(sections);

    Grid content;
    Grid::SetColumn(content, 1);
    Grid::SetRow(content, 1);
    RowDefinition profile_row;
    profile_row.Height({0, GridUnitType::Auto});
    content.RowDefinitions().Append(profile_row);
    content.RowDefinitions().Append(RowDefinition());
    root_.Children().Append(content);
    StackPanel header;
    header.Margin({24, 10, 26, 20});
    header.Spacing(20);
    const auto section_title = Label(L"General", 28, true);
    Automation::AutomationProperties::SetAutomationId(
        section_title, L"SettingsSectionTitle");
    Automation::AutomationProperties::SetHeadingLevel(
        section_title, Automation::Peers::AutomationHeadingLevel::Level1);
    header.Children().Append(section_title);
    content.Children().Append(header);
    StackPanel profile_header;
    profile_header_ = profile_header;
    profile_header.Spacing(12);
    profile_header.Visibility(Visibility::Collapsed);
    if (search_providers) {
      search_profile_ =
          MakeProfilePicker(L"Settings profile", ProfileRows(profiles_));
      search_profile_.Header(box_value(L"Profile"));
      search_profile_.HorizontalAlignment(HorizontalAlignment::Left);
      profile_header.Children().Append(search_profile_);
      header.Children().Append(profile_header);
    }
    ScrollViewer scroll;
    scroll.HorizontalScrollBarVisibility(ScrollBarVisibility::Disabled);
    if (search_providers)
      search_scroll_ = scroll;
    Grid::SetRow(scroll, 1);
    StackPanel pane;
    pane_ = pane;
    pane.Margin({24, 0, 26, 24});
    pane.Spacing(24);
    scroll.Content(pane);
    content.Children().Append(scroll);
    settings_header_ = std::make_unique<SettingsHeader>(
        root_, sections, scroll,
        [this] {
          if (site_styles_)
            site_styles_->BackToGeneral();
        },
        [this] { return Capabilities(); });

    StackPanel general_controls;
    general_controls.Spacing(13);
    StackPanel sidebar_rows;
    if (GeneralSettings::Available(general_callbacks_)) {
      const auto lifetime = std::weak_ptr<int>(pinned_apply_lifetime_);
      general_settings_ = std::make_unique<GeneralSettings>(
          context_, pinned_hwnd_, general_callbacks_, lifetime,
          [this, lifetime] {
            return !lifetime.expired() && !search_remove_dialog_ &&
                   !website_dialog_ && CanRoutePinnedInput(pinned_hwnd_);
          });
      general_controls.Children().Append(general_settings_->root());
    }
    const bool supports_sidebar =
        !pinned_hwnd_ || (pinned_supported_ & kPinnedSettingsSidebar);
    const bool full_url =
        !pinned_hwnd_ || (pinned_supported_ & kPinnedSettingsFullURL);
    general_controls.Children().Append(Label(
        supports_sidebar ? (full_url ? L"Sidebar and address bar" : L"Sidebar")
                         : L"Address bar",
        15, true));
    if (supports_sidebar) {
      dock_ = ComboBox();
      dock_.MinWidth(100);
      Name(dock_, L"Sidebar position");
      dock_.Items().Append(box_value(L"Left"));
      dock_.Items().Append(box_value(L"Right"));
      dock_.SelectionChanged([this](auto&&, auto&&) {
        if (dock_.SelectedIndex() >= 0)
          Apply(Setting::kSidebarRight, dock_.SelectedIndex() == 1);
      });
      AppendSettingsRow(sidebar_rows, L"Sidebar position", dock_);
    }
    if (full_url) {
      full_url_ = ToggleSwitch();
      full_url_.Header(box_value(L"Show full URL in the address bar"));
      Name(full_url_, L"Show full URL in the address bar");
      full_url_.Toggled([this](auto&&, auto&&) {
        Apply(Setting::kShowFullURL, full_url_.IsOn());
      });
      AppendSettingsRow(sidebar_rows, L"Show full URL in the address bar",
                        full_url_);
    }
    general_controls.Children().Append(SettingsCard(sidebar_rows));
    StackPanel general_summary;
    StackPanel general_container;
    general_container.Children().Append(general_summary);
    if (SiteTransparencySettings::Available(general_callbacks_.styles)) {
      const auto lifetime = std::weak_ptr<int>(pinned_apply_lifetime_);
      site_styles_ = std::make_unique<SiteTransparencySettings>(
          context_, pinned_hwnd_, general_callbacks_.styles, lifetime,
          [this, lifetime] {
            return !lifetime.expired() && !search_remove_dialog_ &&
                   !website_dialog_ && CanRoutePinnedInput(pinned_hwnd_);
          },
          [this, general_summary, section_title, scroll](bool nested) {
            if (settings_header_)
              settings_header_->Detail(nested);
            general_summary.Visibility(nested ? Visibility::Collapsed
                                              : Visibility::Visible);
            section_title.Text(nested ? L"Site Transparency" : L"General");
            scroll.ChangeView(nullptr, 0.0, nullptr, true);
          });
      general_controls.Children().Append(site_styles_->summary());
      general_container.Children().Append(site_styles_->root());
    }
    if (general_settings_ && general_settings_->HasUpdates())
      general_controls.Children().Append(general_settings_->updates());
    general_summary.Children().Append(SettingsPlaceholders(
        Section::kGeneral, Capabilities(), general_controls));
    pane.Children().Append(general_container);

    StackPanel search_controls;
    profiles_controls_ = search_controls;
    StackPanel profiles_container;
    profiles_container_ = profiles_container;
    profiles_container.Visibility(Visibility::Collapsed);
    profiles_container.Children().Append(search_controls);
    if (search_providers) {
      search_controls.Spacing(12);
      if (ProfileSearchSettings::Available(native_search_)) {
        const auto lifetime = std::weak_ptr<int>(pinned_apply_lifetime_);
        profile_search_ = std::make_unique<ProfileSearchSettings>(
            context_, native_search_, lifetime,
            [this, lifetime](const std::string& profile) {
              return !lifetime.expired() && CanEditProfileControls(profile);
            },
            [this, lifetime] {
              if (!lifetime.expired())
                RefreshSearchProviders(search_profile_id_.c_str());
            });
        search_controls.Children().Append(profile_search_->root());
      }
      if (ProfileDownloadSettings::Available(native_downloads_)) {
        const auto lifetime = std::weak_ptr<int>(pinned_apply_lifetime_);
        profile_downloads_ = std::make_unique<ProfileDownloadSettings>(
            context_, pinned_hwnd_, native_downloads_, lifetime,
            [this, lifetime](const std::string& profile) {
              return !lifetime.expired() && CanEditProfileControls(profile);
            },
            [this, lifetime] {
              if (!lifetime.expired())
                RefreshSearchProviders(search_profile_id_.c_str());
            });
      }
      search_controls.Children().Append(
          Label(L"Command bar search providers", 15, true));
      StackPanel provider_controls;
      provider_controls.Spacing(12);
      provider_controls.Children().Append(
          Label(L"Type a provider's name in the command bar, then press Tab to "
                L"search "
                L"with it.",
                13, false));
      search_list_ = StackPanel();
      search_list_.Spacing(8);
      provider_controls.Children().Append(search_list_);
      search_name_ = TextBox();
      search_name_.PlaceholderText(L"Provider name (for example, YouTube)");
      Name(search_name_, L"Provider name");
      search_url_ = TextBox();
      search_url_.PlaceholderText(L"Query URL");
      Name(search_url_, L"Provider query URL");
      provider_controls.Children().Append(search_name_);
      provider_controls.Children().Append(search_url_);
      auto guidance = Label(
          L"Use {query} or %s where the search text goes, for example "
          L"https://www.youtube.com/results?search_query={query}.",
          13, false);
      guidance.IsTextSelectionEnabled(true);
      provider_controls.Children().Append(guidance);
      search_error_ = Label(L"", 13, false);
      search_error_.Visibility(Visibility::Collapsed);
      Automation::AutomationProperties::SetLiveSetting(
          search_error_, Automation::Peers::AutomationLiveSetting::Polite);
      provider_controls.Children().Append(search_error_);
      search_add_ = Button();
      search_add_.Content(box_value(L"Add Provider"));
      search_add_.IsEnabled(false);
      provider_controls.Children().Append(search_add_);
      search_controls.Children().Append(
          SettingsCard(provider_controls, {16, 16, 16, 16}));
      if (profile_downloads_)
        search_controls.Children().Append(profile_downloads_->root());
      const auto lifetime = std::weak_ptr<int>(pinned_apply_lifetime_);
      for (const auto& field : {search_name_, search_url_}) {
        field.TextChanged([this, lifetime](const auto& sender, auto&&) {
          if (!lifetime.expired() &&
              (sender.template as<TextBox>() == search_name_ ||
               sender.template as<TextBox>() == search_url_))
            ValidateSearchProvider();
        });
        field.TextCompositionStarted(
            [this, lifetime](const auto& sender, auto&&) {
              if (lifetime.expired())
                return;
              const auto field = sender.template as<TextBox>();
              if (field == search_name_)
                composing_search_name_ = true;
              else if (field == search_url_)
                composing_search_url_ = true;
              ValidateSearchProvider();
            });
        field.TextCompositionEnded(
            [this, lifetime](const auto& sender, auto&&) {
              if (lifetime.expired())
                return;
              const auto field = sender.template as<TextBox>();
              if (field == search_name_)
                composing_search_name_ = false;
              else if (field == search_url_)
                composing_search_url_ = false;
              ValidateSearchProvider();
            });
        field.PreviewKeyDown(
            [this, lifetime](const auto&,
                             const Input::KeyRoutedEventArgs& event) {
              if (!lifetime.expired() &&
                  event.Key() == Windows::System::VirtualKey::Enter &&
                  !composing_search_name_ && !composing_search_url_) {
                event.Handled(true);
                AddSearchProvider();
              }
            });
      }
      search_profile_.SelectionChanged([this, lifetime](const auto&, auto&&) {
        if (lifetime.expired() || updating_search_)
          return;
        const char* selected = SelectedProfile(search_profile_);
        if (!selected || search_profile_id_ == selected)
          return;
        const std::string requested = selected;
        const bool refreshed =
            active_section_ == Section::kProfiles && !search_calling_ &&
            !composing_search_name_ && !composing_search_url_ &&
            CanSelectCommandSection(pinned_owner_, context_) &&
            RefreshSearchProviders(requested.c_str(), true);
        if (lifetime.expired())
          return;
        if (refreshed) {
          search_scroll_.ChangeView(nullptr, 0.0, nullptr, true);
        } else {
          updating_search_ = true;
          search_profile_.SelectedIndex(ProfileIndex(search_profile_id_));
          updating_search_ = false;
        }
      });
      search_add_.Click([this, lifetime](auto&&, auto&&) {
        if (!lifetime.expired())
          AddSearchProvider();
      });
      pane.Children().Append(profiles_container);
    }

    glance_launcher_section_ = StackPanel();
    glance_launcher_section_.Spacing(12);
    glance_launcher_section_.Visibility(Visibility::Collapsed);
    pane.Children().Append(glance_launcher_section_);

    StackPanel link_controls;
    const bool shift_click =
        !pinned_hwnd_ || (pinned_supported_ & kPinnedSettingsShiftClick);
    if (shift_click) {
      link_controls.Spacing(13);
      link_controls.Children().Append(Label(L"Quick View", 15, true));
      quick_view_ = ToggleSwitch();
      if (!pinned_hwnd_)
        quick_view_.Header(box_value(L"Shift-click opens Quick View"));
      Name(quick_view_, L"Shift-click opens Quick View");
      quick_view_.Toggled([this](auto&&, auto&&) {
        Apply(Setting::kQuickViewShiftClick, quick_view_.IsOn());
      });
      if (pinned_hwnd_) {
        quick_view_.OnContent(box_value(L""));
        quick_view_.OffContent(box_value(L""));
        StackPanel rows;
        AppendSettingsRow(rows, L"Shift-click opens Quick View", quick_view_);
        link_controls.Children().Append(SettingsCard(rows));
      } else {
        link_controls.Children().Append(quick_view_);
      }
      if (!pinned_hwnd_ && website_profiles_.read &&
          website_profiles_.can_assign && website_profiles_.set) {
        website_launcher_ = Button();
        website_launcher_.Content(box_value(L"Website Profiles\u2026"));
        website_launcher_.Click(
            [this](auto&&, auto&&) { OpenWebsiteProfiles(); });
        link_controls.Children().Append(website_launcher_);
      }
      pane.Children().Append(link_controls);
    }

    pinned_links_section_ = StackPanel();
    pinned_links_section_.Spacing(12);
    pinned_links_section_.Visibility(Visibility::Collapsed);
    pane.Children().Append(pinned_links_section_);
    website_section_ = StackPanel();
    website_section_.Spacing(12);
    website_section_.Visibility(Visibility::Collapsed);
    pane.Children().Append(website_section_);
    debugging_section_ = StackPanel();
    debugging_section_.Visibility(Visibility::Collapsed);
    pane.Children().Append(debugging_section_);
    chromium_section_ = StackPanel();
    chromium_section_.Visibility(Visibility::Collapsed);
    pane.Children().Append(chromium_section_);
    import_section_ = StackPanel();
    import_section_.Visibility(Visibility::Collapsed);
    pane.Children().Append(import_section_);
    placeholders_ = Border();
    pane.Children().Append(placeholders_);
    error_ = Label(L"", 13, false);
    Automation::AutomationProperties::SetLiveSetting(
        error_, Automation::Peers::AutomationLiveSetting::Polite);
    error_.Visibility(Visibility::Collapsed);
    pane.Children().Append(error_);
    sections.SelectionChanged(
        [this, general_container, link_controls, profiles_container,
         profile_header, search_providers, scroll, section_title,
         lifetime = std::weak_ptr<int>(pinned_apply_lifetime_)](
            const auto& sender, auto&&) {
          const auto item = sender.template as<ListView>()
                                .SelectedItem().template try_as<ListViewItem>();
          if (!item || !item.Tag())
            return;
          const auto section = static_cast<Section>(unbox_value<int32_t>(item.Tag()));
          if (profile_settings_ && section != Section::kProfiles)
            profile_settings_->Close();
          active_section_ = section;
          if (integrations_)
            integrations_->Show(section);
          ShowAdvanced(section);
          const bool profiles = search_providers && section == Section::kProfiles;
          const bool autofill =
              autofill_settings_ && section == Section::kAutofill;
          const bool links = section == Section::kLinks;
          const bool icon = icon_settings_ && section == Section::kIcon;
          if (shortcuts_settings_)
            shortcuts_settings_->Show(section == Section::kShortcuts);
          if (icon_settings_) {
            icon_settings_->root().Visibility(icon ? Visibility::Visible
                                                   : Visibility::Collapsed);
            if (icon)
              icon_settings_->Refresh();
          }
          if (site_styles_)
            site_styles_->Show(false);
          general_container.Visibility(section == Section::kGeneral
                                           ? Visibility::Visible
                                           : Visibility::Collapsed);
          if (autofill_settings_) {
            autofill_settings_->root().Visibility(
                autofill ? Visibility::Visible : Visibility::Collapsed);
            if (autofill)
              autofill_settings_->Refresh();
          }
          link_controls.Visibility(links ? Visibility::Visible
                                         : Visibility::Collapsed);
          if (traffic_section_)
            traffic_section_.Visibility(section == Section::kLinks
                                            ? Visibility::Visible
                                            : Visibility::Collapsed);
          profiles_container.Visibility(profiles ? Visibility::Visible
                                                 : Visibility::Collapsed);
          if (profile_settings_)
            profile_settings_->header().Visibility(
                profiles ? Visibility::Visible : Visibility::Collapsed);
          if (autofill_settings_)
            autofill_settings_->header().Visibility(
                autofill ? Visibility::Visible : Visibility::Collapsed);
          profile_header.Visibility(profiles || autofill
                                        ? Visibility::Visible
                                        : Visibility::Collapsed);
          blocking_section_ = section == Section::kPrivacy;
          if (diagnostics_)
            diagnostics_->Show(blocking_section_);
          if (blocking_settings_) {
            blocking_settings_->root().Visibility(blocking_section_ ? Visibility::Visible : Visibility::Collapsed);
            if (blocking_section_) blocking_settings_->Refresh();
          }
          glance_launcher_section_.Visibility(section == Section::kLinks
                                                  ? Visibility::Visible
                                                  : Visibility::Collapsed);
          if (section == Section::kLinks)
            RefreshGlanceLauncher(pinned_owner_, context_);
          pinned_links_section_.Visibility(section == Section::kLinks
                                               ? Visibility::Visible
                                               : Visibility::Collapsed);
          if (section == Section::kLinks && pinned_links_callbacks_.complete())
            RefreshPinnedLinksSettings(pinned_owner_, context_);
          website_section_.Visibility(section == Section::kLinks
                                          ? Visibility::Visible
                                          : Visibility::Collapsed);
          section_title.Text(SettingsSectionTitle(section));
          if (settings_header_)
            settings_header_->Selected(section);
          UpdatePlaceholders(section);
          scroll.ChangeView(nullptr, 0.0, nullptr, true);
          if (profiles && !lifetime.expired() && !search_profile_id_.empty())
            RefreshSearchProviders(search_profile_id_.c_str());
        });
    sections.SelectedIndex(0);

    Shortcut(Windows::System::VirtualKey::Escape,
             Windows::System::VirtualKeyModifiers::None);
    Shortcut(Windows::System::VirtualKey::W,
             Windows::System::VirtualKeyModifiers::Control);
    sections.Loaded([weak = make_weak(general)](auto&&, auto&&) {
      if (const auto first = weak.get(); first && first.IsSelected())
        first.Focus(FocusState::Programmatic);
    });
  }

  void Apply(Setting setting, bool value) {
    if (updating_ || !apply_ || applying_pinned_setting_)
      return;
    const bool pinned = pinned_hwnd_ != nullptr;
    const auto lifetime = std::weak_ptr<int>(pinned_apply_lifetime_);
    applying_pinned_setting_ = pinned;
    const uint32_t control =
        setting == Setting::kSidebarRight          ? kPinnedSettingsSidebar
        : setting == Setting::kShowFullURL         ? kPinnedSettingsFullURL
        : setting == Setting::kQuickViewShiftClick ? kPinnedSettingsShiftClick
                                                   : 0;
    const bool saved =
        (!pinned ||
         ((pinned_supported_ & control) && CanRoutePinnedInput(pinned_hwnd_) &&
          (setting != Setting::kQuickViewShiftClick ||
           (active_section_ == Section::kLinks && !website_dialog_ &&
            !search_remove_dialog_ &&
            (!profile_settings_ || !profile_settings_->dialog_open()) &&
            (!site_styles_ || !site_styles_->dialog_open()))))) &&
        apply_(context_, setting, value);
    if (pinned) {
      if (lifetime.expired())
        return;
      applying_pinned_setting_ = false;
      if (saved) {
        if (setting == Setting::kSidebarRight)
          values_.sidebar_right = value;
        else if (setting == Setting::kShowFullURL)
          values_.show_full_url = value;
        else if (setting == Setting::kQuickViewShiftClick)
          values_.quick_view_shift_click = value;
      }
    }
    if (pinned && !saved) {
      // RadioButtons blocks selection changes while raising SelectionChanged.
      if (const auto queue = root_.DispatcherQueue()) {
        queue.TryEnqueue([this, lifetime] {
          if (lifetime.lock())
            Update(values_);
        });
      }
    } else if (!saved || pinned) {
      Update(values_);
    }
    if (pinned && lifetime.expired())
      return;
    error_.Text(saved ? L"" : L"Could not save this setting.");
    error_.Visibility(saved ? Visibility::Collapsed : Visibility::Visible);
  }

  std::function<void()> CloseFromControl() {
    if (!pinned_hwnd_) {
      return [weak = make_weak(window_)] {
        if (const auto window = weak.get())
          window.Close();
      };
    }
    return [this, hwnd = pinned_hwnd_, weak = make_weak(window_),
            lifetime = std::weak_ptr<int>(pinned_apply_lifetime_)] {
      if (!lifetime.lock() || hwnd != pinned_hwnd_ ||
          !CanRoutePinnedInput(hwnd))
        return;
      // Leave the XAML input callback before closing its Window.
      if (const auto queue = window_.DispatcherQueue()) {
        queue.TryEnqueue([this, hwnd, weak, lifetime] {
          if (!lifetime.lock() || hwnd != pinned_hwnd_ ||
              GetWindow(hwnd, GW_OWNER) != pinned_owner_ ||
              GetWindowThreadProcessId(hwnd, nullptr) != GetCurrentThreadId()) {
            return;
          }
          if (const auto window = weak.get())
            window.Close();
        });
      }
    };
  }

  void Shortcut(Windows::System::VirtualKey key,
                Windows::System::VirtualKeyModifiers modifiers) {
    Microsoft::UI::Xaml::Input::KeyboardAccelerator shortcut;
    shortcut.Key(key);
    shortcut.Modifiers(modifiers);
    shortcut.Invoked(
        [this, request = CloseFromControl()](auto&&, const auto& args) {
          args.Handled(true);
          if (DismissTraffic())
            return;
          if (args.KeyboardAccelerator().Key() == Windows::System::VirtualKey::Escape &&
              settings_header_ && settings_header_->DismissSearch())
            return;
          if (search_profile_ && search_profile_.IsDropDownOpen()) {
            search_profile_.IsDropDownOpen(false);
            return;
          }
          if (integrations_ && integrations_->Dismiss())
            return;
          if (workspace_export_ && workspace_export_->DismissRestore())
            return;
          if (browser_import_ && browser_import_->Dismiss())
            return;
          if (search_remove_dialog_) {
            search_remove_dialog_.Hide();
            return;
          }
          if (website_dialog_) {
            website_dialog_.Hide();
            return;
          }
          if (profile_settings_ && profile_settings_->dialog_open()) {
            if (!profile_settings_->composing())
              profile_settings_->Dismiss();
            return;
          }
          if (site_styles_ && site_styles_->dialog_open()) {
            site_styles_->Dismiss();
            return;
          }
          request();
        });
    root_.KeyboardAccelerators().Append(shortcut);
  }

  void RevokeClosed() {
    if (closed_token_) {
      window_.Closed(closed_token_);
      closed_token_ = {};
    }
  }

  void Reset() {
    debugging_.reset();
    debugging_section_ = nullptr;
    chromium_settings_.reset();
    chromium_section_ = nullptr;
    browser_import_.reset();
    workspace_export_.reset();
    recovery_row_ = nullptr;
    recovery_message_ = nullptr;
    import_section_ = nullptr;
    CloseTraffic();
    traffic_callbacks_ = {};
    traffic_section_ = nullptr;
    traffic_launcher_ = nullptr;
    settings_header_.reset();
    sections_ = nullptr;
    placeholders_ = nullptr;
    pane_ = nullptr;
    pinned_apply_lifetime_.reset();
    general_settings_.reset();
    site_styles_.reset();
    diagnostics_.reset();
    blocking_settings_.reset();
    blocking_callbacks_ = {};
    blocking_section_ = false;
    links_settings_.reset();
    links_callbacks_ = {};
    profile_settings_.reset();
    autofill_settings_.reset();
    profiles_callbacks_ = {};
    glance_launcher_callbacks_ = {};
    glance_launcher_rows_ = nullptr;
    glance_archive_callbacks_ = {};
    glance_archive_ = nullptr;
    glance_archive_status_ = nullptr;
    glance_archive_hours_ = -1;
    glance_archive_updating_ = false;
    glance_modifier_callbacks_ = {};
    glance_modifier_ = nullptr;
    glance_modifier_status_ = nullptr;
    glance_modifier_value_ = false;
    glance_modifier_updating_ = false;
    glance_shortcut_callbacks_ = {};
    glance_shortcut_ = nullptr;
    glance_shortcut_key_ = nullptr;
    glance_shortcut_status_ = nullptr;
    glance_shortcut_value_ = false;
    glance_shortcut_updating_ = false;
    glance_launcher_section_ = nullptr;
    glance_launcher_ = nullptr;
    glance_launcher_error_ = nullptr;
    glance_launcher_calling_ = false;
    pinned_links_callbacks_ = {};
    pinned_links_section_ = nullptr;
    pinned_links_toggle_ = nullptr;
    pinned_links_error_ = nullptr;
    pinned_links_value_ = false;
    pinned_links_updating_ = false;
    website_callbacks_ = {};
    website_section_ = nullptr;
    active_section_ = Section::kGeneral;
    profile_header_ = nullptr;
    profiles_controls_ = nullptr;
    profiles_container_ = nullptr;
    shortcuts_settings_.reset();
    icon_settings_.reset();
    integrations_.reset();
    shortcut_icon_callbacks_ = {};
    active_section_ = Section::kGeneral;
    general_callbacks_ = {};
    profile_search_.reset();
    native_search_ = {};
    profile_downloads_.reset();
    native_downloads_ = {};
    hidden_for_management_ = false;
    applying_pinned_setting_ = false;
    pinned_supported_ = 0;
    pinned_owner_ = nullptr;
    pinned_hwnd_ = nullptr;
    context_ = nullptr;
    apply_ = nullptr;
    root_ = nullptr;
    dock_ = nullptr;
    full_url_ = nullptr;
    quick_view_ = nullptr;
    hover_callbacks_ = {};
    hover_modifier_ = nullptr;
    hover_error_ = nullptr;
    updating_hover_ = false;
    website_launcher_ = nullptr;
    error_ = nullptr;
    search_providers_ = {};
    search_profile_ = nullptr;
    search_name_ = nullptr;
    search_url_ = nullptr;
    search_add_ = nullptr;
    search_error_ = nullptr;
    search_list_ = nullptr;
    search_scroll_ = nullptr;
    search_rows_.clear();
    profiles_.clear();
    search_profile_id_.clear();
    ++search_generation_;
    search_calling_ = false;
    updating_search_ = false;
    search_save_error_ = false;
    composing_search_name_ = false;
    composing_search_url_ = false;
  }

  std::shared_ptr<int> pinned_apply_lifetime_;
  bool applying_pinned_setting_ = false;
  PreparedCloseKey application_quit_key_;
  Window window_{nullptr};
  Grid root_{nullptr};
  ComboBox dock_{nullptr};
  ToggleSwitch full_url_{nullptr};
  ToggleSwitch quick_view_{nullptr};
  LinkHoverSettingsCallbacks hover_callbacks_{};
  ComboBox hover_modifier_{nullptr};
  TextBlock hover_error_{nullptr};
  bool updating_hover_ = false;
  TextBlock error_{nullptr};
  event_token closed_token_{};
  SettingsValues values_{};
  TrafficControlCallbacks traffic_callbacks_{};
  std::unique_ptr<TrafficControl> traffic_;
  StackPanel traffic_section_{nullptr}, pane_{nullptr};
  ListView sections_{nullptr};
  std::unique_ptr<SettingsHeader> settings_header_;
  std::shared_ptr<DebuggingSettings> debugging_;
  StackPanel debugging_section_{nullptr};
  std::shared_ptr<ChromiumSettings> chromium_settings_;
  StackPanel chromium_section_{nullptr};
  std::shared_ptr<BrowserImport> browser_import_;
  std::shared_ptr<WorkspaceExport> workspace_export_;
  Border recovery_row_{nullptr};
  TextBlock recovery_message_{nullptr};
  StackPanel import_section_{nullptr};
  Border placeholders_{nullptr};
  Button traffic_launcher_{nullptr};
  SettingsShortcutIconCallbacks shortcut_icon_callbacks_{};
  std::unique_ptr<ApplicationIconSettings> icon_settings_;
  integrations::Query integration_query_;
  std::unique_ptr<integrations::Panel> integrations_;
  std::unique_ptr<ShortcutSettings> shortcuts_settings_;
  GeneralSettingsCallbacks general_callbacks_{};
  std::unique_ptr<GeneralSettings> general_settings_;
  std::unique_ptr<SiteTransparencySettings> site_styles_;
  std::unique_ptr<ContentBlockingSettings> blocking_settings_;
  ContentBlockingSettingsCallbacks blocking_callbacks_{};
  std::unique_ptr<DiagnosticsSettings> diagnostics_;
  bool blocking_section_ = false;
  ProfilesSettingsCallbacks profiles_callbacks_{};
  LinksSettingsCallbacks links_callbacks_{};
  std::unique_ptr<LinksSettings> links_settings_;
  std::vector<ProfileOption> website_profile_options_;
  std::vector<SettingsProfileRow> website_profile_rows_;
  std::string website_selected_profile_;
  std::unique_ptr<ProfileSettings> profile_settings_;
  std::unique_ptr<AutofillSettings> autofill_settings_;
  StackPanel profile_header_{nullptr}, profiles_controls_{nullptr},
      profiles_container_{nullptr};
  Section active_section_ = Section::kGeneral;
  uint32_t pinned_supported_ = 0;
  HWND pinned_owner_ = nullptr;
  HWND pinned_hwnd_ = nullptr;
  void* context_ = nullptr;
  bool (*apply_)(void*, Setting, bool) = nullptr;
  bool updating_ = false;
  WebsiteSettingsCallbacks website_callbacks_{};
  GlanceLauncherCallbacks glance_launcher_callbacks_{};
  StackPanel glance_launcher_rows_{nullptr};
  GlanceArchiveCallbacks glance_archive_callbacks_{};
  ComboBox glance_archive_{nullptr};
  TextBlock glance_archive_status_{nullptr};
  int32_t glance_archive_hours_ = -1;
  bool glance_archive_updating_ = false;
  PinnedLinksSettingsCallbacks glance_modifier_callbacks_{};
  ToggleSwitch glance_modifier_{nullptr};
  TextBlock glance_modifier_status_{nullptr};
  bool glance_modifier_value_ = false;
  bool glance_modifier_updating_ = false;
  GlanceShortcutCallbacks glance_shortcut_callbacks_{};
  ToggleSwitch glance_shortcut_{nullptr};
  TextBlock glance_shortcut_key_{nullptr};
  TextBlock glance_shortcut_status_{nullptr};
  bool glance_shortcut_value_ = false;
  bool glance_shortcut_updating_ = false;
  StackPanel glance_launcher_section_{nullptr};
  Button glance_launcher_{nullptr};
  TextBlock glance_launcher_error_{nullptr};
  bool glance_launcher_calling_ = false;
  PinnedLinksSettingsCallbacks pinned_links_callbacks_{};
  StackPanel pinned_links_section_{nullptr};
  ToggleSwitch pinned_links_toggle_{nullptr};
  TextBlock pinned_links_error_{nullptr};
  bool pinned_links_value_ = false, pinned_links_updating_ = false;
  StackPanel website_section_{nullptr};
  WebsiteProfileSettingsCallbacks website_profiles_{};
  ContentDialog website_dialog_{nullptr};
  event_token website_closed_{};
  Button website_launcher_{nullptr}, website_add_{nullptr};
  TextBox website_host_{nullptr};
  ComboBox website_profile_{nullptr};
  TextBlock website_empty_{nullptr}, website_error_{nullptr};
  StackPanel website_rule_list_{nullptr};
  std::vector<ProfileOption> profiles_;
  std::map<std::wstring, RuleRow> website_rows_;
  bool composing_host_ = false;
  bool updating_rules_ = false;
  SearchProviderSettingsCallbacks search_providers_{};
  NativeSearchSettingsCallbacks native_search_{};
  std::unique_ptr<ProfileSearchSettings> profile_search_;
  NativeDownloadSettingsCallbacks native_downloads_{};
  std::unique_ptr<ProfileDownloadSettings> profile_downloads_;
  bool hidden_for_management_ = false;
  ComboBox search_profile_{nullptr};
  TextBox search_name_{nullptr}, search_url_{nullptr};
  Button search_add_{nullptr};
  TextBlock search_error_{nullptr};
  StackPanel search_list_{nullptr};
  ScrollViewer search_scroll_{nullptr};
  ContentDialog search_remove_dialog_{nullptr};
  event_token search_remove_closed_{};
  std::map<std::string, SearchRow> search_rows_;
  std::string search_profile_id_;
  uint64_t search_generation_ = 0;
  bool search_calling_ = false;
  bool updating_search_ = false;
  bool search_save_error_ = false;
  bool composing_search_name_ = false;
  bool composing_search_url_ = false;
};

}  // namespace aven::winui

#endif

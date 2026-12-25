#ifndef AVEN_WINDOWS_WINUI_GENERAL_SETTINGS_H_
#define AVEN_WINDOWS_WINUI_GENERAL_SETTINGS_H_

#include <functional>
#include <memory>
#include <string>
#include <utility>

#include "../chromium/settings_general_bridge.h"
#include "DefaultBrowserStatus.h"
#include "SettingsStyle.h"

namespace aven::winui {

class GeneralSettings {
 public:
  GeneralSettings(void* context,
                  HWND settings,
                  GeneralSettingsCallbacks callbacks,
                  std::weak_ptr<int> owner,
                  std::function<bool()> can_edit)
      : context_(context),
        settings_(settings),
        callbacks_(callbacks),
        owner_(std::move(owner)),
        can_edit_(std::move(can_edit)) {
    root_.Spacing(12);
    root_.Children().Append(SettingsText(L"Startup", 14, true));
    StackPanel startup;
    for (const auto& toggle : {restore_, quit_warning_}) {
      toggle.OnContent(box_value(L""));
      toggle.OffContent(box_value(L""));
      toggle.MinWidth(44);
    }
    Name(restore_, L"Restore browsing windows when Aven opens");
    Name(quit_warning_, L"Warn before quitting");
    startup.Children().Append(
        SettingsRow(L"Restore browsing windows when Aven opens", restore_));
    SettingsDivider(startup);
    startup.Children().Append(
        SettingsRow(L"Warn before quitting", quit_warning_));
    root_.Children().Append(SettingsCard(startup));
    if (callbacks_.open_default_apps) {
      root_.Children().Append(SettingsText(L"Default browser", 14, true));
      default_.Content(box_value(L"Make Default\u2026"));
      Name(default_, L"Make Aven the default browser");
      root_.Children().Append(SettingsCard(
          SettingsRow(L"Open web links in Aven by default.", default_)));
      default_status_ =
          SettingsText(L"Checking the default browser\u2026", 13, false, true);
      Automation::AutomationProperties::SetLiveSetting(
          default_status_, Automation::Peers::AutomationLiveSetting::Polite);
      root_.Children().Append(default_status_);
    }
    if (HasUpdates()) {
      updates_.Spacing(12);
      updates_.Children().Append(SettingsText(L"Updates", 14, true));
      StackPanel rows;
      Name(automatic_, L"Download updates automatically");
      AppendSettingsRow(rows, L"Download updates automatically", automatic_);
      check_.Content(box_value(L"Check for Updates"));
      Name(check_, L"Check for updates");
      restart_.Content(box_value(L"Restart to Update"));
      Name(restart_, L"Restart to update Aven");
      Grid action;
      action.Children().Append(check_);
      action.Children().Append(restart_);
      update_status_ = SettingsText(L"", 13, false, true);
      Automation::AutomationProperties::SetLiveSetting(
          update_status_, Automation::Peers::AutomationLiveSetting::Polite);
      SettingsDivider(rows);
      rows.Children().Append(SettingsRow(update_status_, action));
      updates_.Children().Append(SettingsCard(rows));
    }
    status_ = Label(L"");
    error_ = Label(L"");
    for (const auto& label : {status_, error_}) {
      Automation::AutomationProperties::SetLiveSetting(
          label, Automation::Peers::AutomationLiveSetting::Polite);
      root_.Children().Append(label);
    }
    const auto life = std::weak_ptr<int>(lifetime_);
    restore_.Toggled([this, life](auto&&, auto&&) {
      if (!life.expired() && !updating_)
        Invoke(Action::kRestore);
    });
    quit_warning_.Toggled([this, life](auto&&, auto&&) {
      if (!life.expired() && !updating_)
        Invoke(Action::kQuitWarning);
    });
    automatic_.Toggled([this, life](auto&&, auto&&) {
      if (!life.expired() && !updating_)
        Invoke(Action::kAutomaticUpdates);
    });
    check_.Click([this, life](auto&&, auto&&) {
      if (!life.expired())
        Invoke(Action::kCheckUpdates);
    });
    restart_.Click([this, life](auto&&, auto&&) {
      if (!life.expired())
        Invoke(Action::kRestartUpdate);
    });
    default_.Click([this, life](auto&&, auto&&) {
      if (!life.expired())
        Invoke(Action::kDefaultApps);
    });
    Render();
  }

  ~GeneralSettings() { lifetime_.reset(); }
  StackPanel root() const { return root_; }
  StackPanel updates() const { return updates_; }

  static bool Available(GeneralSettingsCallbacks callbacks) {
    return callbacks.read && callbacks.set_restore_session &&
           callbacks.set_warn_before_quitting;
  }
  bool HasDefaultApps() const {
    return callbacks_.open_default_apps != nullptr;
  }
  bool HasUpdates() const {
    return callbacks_.set_automatic_updates && callbacks_.check_updates &&
           callbacks_.restart_update;
  }

  void RefreshDefaultBrowser() {
    if (!default_status_ || owner_.expired())
      return;
    default_check_ = std::make_shared<int>(0);
    CheckDefaultBrowser(default_check_, default_status_.DispatcherQueue(),
                        make_weak(default_status_));
  }

  bool Refresh() {
    if (calling_ || owner_.expired())
      return false;
    const auto life = std::weak_ptr<int>(lifetime_);
    struct Snapshot {
      GeneralSettingsDisplay values{};
      std::wstring status, update_status;
      unsigned calls = 0;
    } next;
    calling_ = true;
    const bool read =
        callbacks_.read(context_, settings_, &next,
                        [](void* sink, const GeneralSettingsDisplay& values) {
                          auto& next = *static_cast<Snapshot*>(sink);
                          ++next.calls;
                          next.values = values;
                          if (values.status)
                            next.status = values.status;
                          if (values.update_status)
                            next.update_status = values.update_status;
                        });
    if (life.expired() || owner_.expired())
      return false;
    calling_ = false;
    readable_ = read && next.calls == 1;
    values_ = readable_ ? next.values : GeneralSettingsDisplay{};
    values_.status = nullptr;
    values_.update_status = nullptr;
    update_status_text_ = readable_ ? std::move(next.update_status) : L"";
    status_text_ =
        readable_ ? std::move(next.status)
                  : L"Could not read startup preferences. Reopen Settings.";
    Render();
    return readable_;
  }

  static fire_and_forget CheckDefaultBrowser(
      std::weak_ptr<int> check,
      Microsoft::UI::Dispatching::DispatcherQueue queue,
      weak_ref<TextBlock> label,
      std::function<void(bool)> updated = {}) {
    try {
      co_await resume_background();
      bool active = false;
      const auto status = DefaultBrowserStatus(&active);
      queue.TryEnqueue([check, label, status, active, updated] {
        if (check.expired())
          return;
        if (const auto text = label.get()) {
          text.Text(status);
          if (updated)
            updated(active);
          if (auto peer = Automation::Peers::FrameworkElementAutomationPeer::
                  FromElement(text))
            peer.RaiseAutomationEvent(
                Automation::Peers::AutomationEvents::LiveRegionChanged);
        }
      });
    } catch (...) {
      // The Settings dispatcher may have shut down while querying the shell.
    }
  }

 private:
  friend struct SidebarSpacesTest;

  static TextBlock Label(const wchar_t* text, bool heading = false) {
    TextBlock label;
    label.Text(text);
    label.FontSize(heading ? 15 : 13);
    label.TextWrapping(TextWrapping::Wrap);
    if (heading) {
      label.FontWeight(Windows::UI::Text::FontWeight{600});
      Automation::AutomationProperties::SetHeadingLevel(
          label, Automation::Peers::AutomationHeadingLevel::Level2);
    }
    return label;
  }

  enum class Action {
    kRestore,
    kQuitWarning,
    kDefaultApps,
    kAutomaticUpdates,
    kCheckUpdates,
    kRestartUpdate
  };

  void Invoke(Action action) {
    const bool available =
        action == Action::kDefaultApps
            ? HasDefaultApps() && values_.can_open_default_apps
        : action == Action::kQuitWarning ? values_.can_warn_before_quitting
        : action == Action::kAutomaticUpdates
            ? HasUpdates() && values_.can_automatic_updates
        : action == Action::kCheckUpdates
            ? HasUpdates() && !values_.update_ready && values_.can_check_updates
        : action == Action::kRestartUpdate
            ? HasUpdates() && values_.update_ready && values_.can_restart_update
            : values_.can_restore_session;
    if (calling_ || updating_ || owner_.expired() || !readable_ || !available)
      return;
    const auto life = std::weak_ptr<int>(lifetime_);
    const bool admitted = can_edit_();
    if (life.expired() || owner_.expired())
      return;
    if (!admitted) {
      Render();
      return;
    }
    std::wstring error;
    const auto report = [](void* sink, const wchar_t* message) {
      if (message)
        *static_cast<std::wstring*>(sink) = message;
    };
    calling_ = true;
    const bool accepted =
        action == Action::kAutomaticUpdates
            ? callbacks_.set_automatic_updates(
                  context_, settings_, automatic_.IsOn(), &error, report)
        : action == Action::kCheckUpdates
            ? callbacks_.check_updates(context_, settings_, &error, report)
        : action == Action::kRestartUpdate
            ? callbacks_.restart_update(context_, settings_, &error, report)
        : action == Action::kDefaultApps
            ? callbacks_.open_default_apps(context_, settings_, &error, report)
        : action == Action::kQuitWarning
            ? callbacks_.set_warn_before_quitting(
                  context_, settings_, quit_warning_.IsOn(), &error, report)
            : callbacks_.set_restore_session(context_, settings_,
                                             restore_.IsOn(), &error, report);
    if (life.expired() || owner_.expired())
      return;
    calling_ = false;
    error_text_ = accepted        ? L""
                  : error.empty() ? L"Could not change this setting. Try again."
                                  : std::move(error);
    Refresh();
  }

  void Render() {
    updating_ = true;
    if (restore_.IsOn() != (readable_ && values_.restore_session))
      restore_.IsOn(readable_ && values_.restore_session);
    if (quit_warning_.IsOn() != (readable_ && values_.warn_before_quitting))
      quit_warning_.IsOn(readable_ && values_.warn_before_quitting);
    restore_.IsEnabled(readable_ && values_.can_restore_session);
    quit_warning_.IsEnabled(readable_ && values_.can_warn_before_quitting);
    default_.IsEnabled(readable_ && values_.can_open_default_apps);
    if (automatic_.IsOn() != (readable_ && values_.automatic_updates))
      automatic_.IsOn(readable_ && values_.automatic_updates);
    automatic_.IsEnabled(readable_ && values_.can_automatic_updates);
    const bool ready = readable_ && values_.update_ready;
    check_.Visibility(ready ? Visibility::Collapsed : Visibility::Visible);
    check_.IsEnabled(!ready && readable_ && values_.can_check_updates);
    restart_.Visibility(ready ? Visibility::Visible : Visibility::Collapsed);
    restart_.IsEnabled(ready && values_.can_restart_update);
    if (update_status_) {
      if (!update_status_text_.empty())
        update_status_.Text(update_status_text_);
      else if (!readable_ || !values_.can_check_updates)
        update_status_.Text(L"Waiting for update status\u2026");
      else
        update_status_.Text(L"Check for a new version of Aven.");
    }
    status_.Text(status_text_);
    status_.Visibility(status_text_.empty() ? Visibility::Collapsed
                                            : Visibility::Visible);
    error_.Text(error_text_);
    error_.Visibility(error_text_.empty() ? Visibility::Collapsed
                                          : Visibility::Visible);
    updating_ = false;
  }

  void* context_;
  HWND settings_;
  GeneralSettingsCallbacks callbacks_;
  std::weak_ptr<int> owner_;
  std::function<bool()> can_edit_;
  GeneralSettingsDisplay values_{};
  StackPanel root_, updates_;
  ToggleSwitch restore_, quit_warning_, automatic_;
  Button default_, check_, restart_;
  std::shared_ptr<int> default_check_;
  TextBlock default_status_{nullptr};
  TextBlock status_{nullptr}, error_{nullptr}, update_status_{nullptr};
  std::wstring status_text_, error_text_, update_status_text_;
  bool calling_ = false, updating_ = false, readable_ = false;
  std::shared_ptr<int> lifetime_ = std::make_shared<int>(0);
};

}  // namespace aven::winui

#endif  // AVEN_WINDOWS_WINUI_GENERAL_SETTINGS_H_

#ifndef AVEN_WINDOWS_WINUI_PROFILE_DOWNLOAD_SETTINGS_H_
#define AVEN_WINDOWS_WINUI_PROFILE_DOWNLOAD_SETTINGS_H_

#include <functional>
#include <memory>
#include <string>
#include <string_view>
#include <utility>

#include "../chromium/ui_bridge.h"
#include "SidebarStyle.h"
#include "SettingsStyle.h"

namespace aven::winui {

// The existing Settings parent owns profile selection and presentation
// lifetime.
class ProfileDownloadSettings {
 public:
  ProfileDownloadSettings(void* context,
                          HWND settings,
                          NativeDownloadSettingsCallbacks callbacks,
                          std::weak_ptr<int> owner,
                          std::function<bool(const std::string&)> can_edit,
                          std::function<void()> changed)
      : context_(context),
        settings_(settings),
        callbacks_(callbacks),
        owner_(std::move(owner)),
        can_edit_(std::move(can_edit)),
        changed_(std::move(changed)) {
    Build();
  }

  ~ProfileDownloadSettings() { lifetime_.reset(); }

  StackPanel root() const { return root_; }
  bool pending() const { return readable_ && snapshot_.operation_pending; }

  static bool Available(NativeDownloadSettingsCallbacks callbacks) {
    return callbacks.read && callbacks.set_ask && callbacks.choose_folder;
  }

  bool Refresh(const std::string& profile) {
    if (calling_ || owner_.expired())
      return false;
    const auto lifetime = std::weak_ptr<int>(lifetime_);
    const auto owner = owner_;
    Snapshot next;
    calling_ = true;
    const bool read = callbacks_.read(context_, settings_, profile.c_str(),
                                      &next, &CopySnapshot);
    if (lifetime.expired() || owner.expired())
      return false;
    calling_ = false;
    const bool valid =
        read && next.calls == 1 && next.valid && next.profile == profile;
    if (valid) {
      if (!readable_ || snapshot_.profile != profile)
        local_error_.clear();
      const bool unchanged = readable_ && snapshot_ == next;
      snapshot_ = std::move(next);
      readable_ = true;
      if (!unchanged)
        Render();
    } else {
      readable_ = false;
      snapshot_ = {};
      local_error_ =
          L"Could not read these download settings. Select this "
          L"profile again.";
      Render();
    }
    return valid;
  }

 private:
  struct Snapshot {
    std::string profile;
    uint64_t revision = 0;
    NativeDownloadAvailability availability =
        NativeDownloadAvailability::kLoading;
    bool location_controlled = false;
    bool prompt_controlled = false;
    bool can_choose_folder = false;
    bool can_set_ask = false;
    bool operation_pending = false;
    bool ask = false;
    std::wstring folder_name;
    std::wstring path;
    std::wstring status;
    std::wstring error;
    unsigned calls = 0;
    bool valid = true;
    bool operator==(const Snapshot&) const = default;
  };

  static void CopySnapshot(void* sink,
                           const char* profile,
                           const NativeDownloadSettingsDisplay& settings) {
    auto& data = *static_cast<Snapshot*>(sink);
    ++data.calls;
    if (data.calls != 1 || !profile || !*profile || !settings.folder_name ||
        !settings.path || !settings.status || !settings.error ||
        (settings.availability != NativeDownloadAvailability::kLoading &&
         settings.availability != NativeDownloadAvailability::kReady &&
         settings.availability != NativeDownloadAvailability::kUnavailable)) {
      data.valid = false;
      return;
    }
    data.profile = profile;
    data.revision = settings.revision;
    data.availability = settings.availability;
    data.location_controlled = settings.location_controlled;
    data.prompt_controlled = settings.prompt_controlled;
    data.can_choose_folder = settings.can_choose_folder;
    data.can_set_ask = settings.can_set_ask;
    data.operation_pending = settings.operation_pending;
    data.ask = settings.ask_download_location;
    data.folder_name = settings.folder_name;
    data.path = settings.path;
    data.status = settings.status;
    data.error = settings.error;
  }

  void Invoke(bool choose_folder, bool ask = false) {
    if (updating_ || calling_ || !readable_ || owner_.expired() ||
        snapshot_.availability != NativeDownloadAvailability::kReady ||
        snapshot_.operation_pending ||
        (choose_folder
             ? !snapshot_.can_choose_folder || snapshot_.location_controlled
             : !snapshot_.can_set_ask || snapshot_.prompt_controlled ||
                   snapshot_.location_controlled)) {
      Render();
      return;
    }
    const auto lifetime = std::weak_ptr<int>(lifetime_);
    const auto owner = owner_;
    const auto profile = snapshot_.profile;
    const auto revision = snapshot_.revision;
    const auto can_edit = can_edit_;
    const bool admitted = can_edit(profile);
    if (lifetime.expired() || owner.expired())
      return;
    if (!admitted || !readable_ || snapshot_.profile != profile ||
        snapshot_.revision != revision) {
      Render();
      return;
    }
    std::wstring error;
    const auto receive_error = [](void* sink, const wchar_t* message) {
      if (message)
        *static_cast<std::wstring*>(sink) = message;
    };
    calling_ = true;
    const bool accepted =
        choose_folder
            ? callbacks_.choose_folder(context_, settings_, profile.c_str(),
                                       revision, &error, receive_error)
            : callbacks_.set_ask(context_, settings_, profile.c_str(), revision,
                                 ask, &error, receive_error);
    if (lifetime.expired() || owner.expired())
      return;
    calling_ = false;
    local_error_ = accepted ? L""
                   : error.empty()
                       ? L"Could not change these download settings. "
                         L"Try again."
                       : std::move(error);
    Render();
    // Even refusal rereads effective native values; never fake a rollback.
    const auto changed = changed_;
    changed();
  }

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

  void Build() {
    root_.Spacing(12);
    root_.Children().Append(Label(L"Downloads", true));
    StackPanel rows;
    folder_.MaxWidth(240);
    Name(folder_, L"Choose download location");
    folder_text_ = Label(L"Choose\u2026");
    folder_text_.TextWrapping(TextWrapping::NoWrap);
    folder_text_.TextTrimming(TextTrimming::CharacterEllipsis);
    folder_.Content(folder_text_);
    AppendSettingsRow(rows, L"Download location", folder_);
    ask_.Header(box_value(L"Ask where to save each download"));
    Name(ask_, L"Ask where to save each download");
    AppendSettingsRow(rows, L"Ask where to save each download", ask_);
    root_.Children().Append(SettingsCard(rows));
    status_ = Label(L"Loading download settings\u2026");
    error_ = Label(L"");
    for (const auto& label : {status_, error_}) {
      Automation::AutomationProperties::SetLiveSetting(
          label, Automation::Peers::AutomationLiveSetting::Polite);
      root_.Children().Append(label);
    }
    const auto lifetime = std::weak_ptr<int>(lifetime_);
    const auto owner = owner_;
    folder_.Click([this, lifetime, owner](auto&&, auto&&) {
      if (!lifetime.expired() && !owner.expired())
        Invoke(true);
    });
    ask_.Toggled([this, lifetime, owner](auto&&, auto&&) {
      if (!lifetime.expired() && !owner.expired() && !updating_)
        Invoke(false, ask_.IsOn());
    });
    Render();
  }

  void Render() {
    updating_ = true;
    const std::wstring folder = readable_ && !snapshot_.folder_name.empty()
                                    ? snapshot_.folder_name
                                    : L"Choose\u2026";
    if (std::wstring_view(folder_text_.Text()) != folder)
      folder_text_.Text(hstring(folder));
    const auto path = readable_ ? snapshot_.path : std::wstring{};
    ToolTipService::SetToolTip(folder_, box_value(hstring(path)));
    Automation::AutomationProperties::SetHelpText(folder_, hstring(path));
    if (ask_.IsOn() != (readable_ && snapshot_.ask))
      ask_.IsOn(readable_ && snapshot_.ask);
    const bool ready = readable_ && snapshot_.availability ==
                                        NativeDownloadAvailability::kReady;
    const bool editable = ready && !snapshot_.operation_pending;
    folder_.IsEnabled(editable && snapshot_.can_choose_folder &&
                      !snapshot_.location_controlled);
    ask_.IsEnabled(editable && snapshot_.can_set_ask &&
                   !snapshot_.location_controlled &&
                   !snapshot_.prompt_controlled);
    std::wstring status = readable_ ? snapshot_.status : std::wstring{};
    if (status.empty() && readable_) {
      if (snapshot_.availability == NativeDownloadAvailability::kLoading)
        status = L"Loading download settings\u2026";
      else if (snapshot_.availability ==
               NativeDownloadAvailability::kUnavailable)
        status = L"Download settings are unavailable for this profile.";
      else if (snapshot_.operation_pending)
        status = L"Choosing a download location\u2026";
    }
    const auto error = !local_error_.empty() ? local_error_ : snapshot_.error;
    if (std::wstring_view(status_.Text()) != status)
      status_.Text(hstring(status));
    status_.Visibility(status.empty() ? Visibility::Collapsed
                                      : Visibility::Visible);
    if (std::wstring_view(error_.Text()) != error)
      error_.Text(hstring(error));
    error_.Visibility(error.empty() ? Visibility::Collapsed
                                    : Visibility::Visible);
    Automation::AutomationProperties::SetHelpText(ask_, hstring(status));
    updating_ = false;
  }

  void* context_;
  HWND settings_;
  NativeDownloadSettingsCallbacks callbacks_;
  std::weak_ptr<int> owner_;
  std::function<bool(const std::string&)> can_edit_;
  std::function<void()> changed_;
  std::shared_ptr<int> lifetime_ = std::make_shared<int>(0);
  Snapshot snapshot_;
  StackPanel root_;
  Button folder_;
  TextBlock folder_text_{nullptr};
  ToggleSwitch ask_;
  TextBlock status_{nullptr}, error_{nullptr};
  std::wstring local_error_;
  bool readable_ = false;
  bool calling_ = false;
  bool updating_ = false;
};

}  // namespace aven::winui

#endif  // AVEN_WINDOWS_WINUI_PROFILE_DOWNLOAD_SETTINGS_H_

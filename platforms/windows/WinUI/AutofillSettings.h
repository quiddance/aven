#ifndef AVEN_WINDOWS_WINUI_AUTOFILL_SETTINGS_H_
#define AVEN_WINDOWS_WINUI_AUTOFILL_SETTINGS_H_

#include <array>
#include <functional>
#include <memory>
#include <utility>
#include "ProfileSettingsSnapshot.h"
#include "SettingsStyle.h"

namespace aven::winui {
class AutofillSettings {
 public:
  AutofillSettings(void* context,
                   HWND settings,
                   ProfilesSettingsCallbacks callbacks,
                   std::weak_ptr<int> owner,
                   std::function<bool(const std::string&)> can_edit)
      : context_(context),
        settings_(settings),
        callbacks_(callbacks),
        owner_(std::move(owner)),
        can_edit_(std::move(can_edit)) {
    root_.Spacing(12);
    picker_.Header(box_value(L"Browsing profile"));
    Name(picker_, L"Autofill browsing profile");
    header_.Spacing(8);
    header_.Children().Append(picker_);
    header_.Children().Append(
        ProfileSettingsLabel(L"Spaces that share a profile share its saved "
                             L"logins and autofill data."));
    controls_.Spacing(12);
    const auto names = Names();
    StackPanel rows;
    controls_.Children().Append(SettingsText(L"Passwords", 15, true));
    controls_.Children().Append(SettingsCard(rows));
    for (const size_t index : {4u, 0u, 1u, 2u, 3u}) {
      if (index == 2) {
        rows = StackPanel();
        controls_.Children().Append(SettingsText(L"Form autofill", 15, true));
        controls_.Children().Append(SettingsCard(rows));
      }
      Name(toggles_[index], names[index]);
      AppendSettingsRow(rows, names[index], toggles_[index]);
      const auto life = std::weak_ptr<int>(lifetime_);
      toggles_[index].Toggled([this, life, index](auto&&, auto&&) {
        if (!life.expired() && !updating_)
          Set(static_cast<AutofillPreference>(index), toggles_[index].IsOn());
      });
      if (index == 1)
        AppendManager(rows, L"Manage Saved Passwords",
                      AVEN_PROFILE_PAGE_PASSWORDS);
      else if (index == 2)
        AppendManager(rows, L"Manage Addresses", AVEN_PROFILE_PAGE_ADDRESSES);
      else if (index == 3)
        AppendManager(rows, L"Manage Payment Methods",
                      AVEN_PROFILE_PAGE_PAYMENTS);
    }
    controls_.Children().Append(
        SettingsText(L"Password saving and filling are available on secure "
                     L"sites in regular windows.",
                     12, false, true));
    root_.Children().Append(controls_);
    locked_ = ProfileSettingsLabel(
        L"Unlock its private Space to view or change this profile's settings.");
    root_.Children().Append(locked_);
    open_space_.Content(box_value(L"Open This Profile's Space"));
    root_.Children().Append(open_space_);
    status_ = ProfileSettingsLabel(L"");
    error_ = ProfileSettingsLabel(L"");
    for (const auto& label : {status_, error_}) {
      Automation::AutomationProperties::SetLiveSetting(
          label, Automation::Peers::AutomationLiveSetting::Polite);
      root_.Children().Append(label);
    }
    const auto life = std::weak_ptr<int>(lifetime_);
    picker_.SelectionChanged([this, life](auto&&, auto&&) {
      const auto index = picker_.SelectedIndex();
      if (life.expired() || updating_ || index < 0 ||
          size_t(index) >= snapshot_.profiles.size())
        return;
      const auto id = snapshot_.profiles[index].id;
      if (id != snapshot_.selected && !Refresh(id.c_str()))
        Render();
    });
    open_space_.Click([this, life](auto&&, auto&&) {
      if (life.expired() || !CanAct() || !callbacks_.open_locked_space)
        return;
      calling_ = true;
      const bool opened = callbacks_.open_locked_space(
          context_, settings_, ProfileSettingsArea::kAutofill,
          snapshot_.selected.c_str());
      if (life.expired())
        return;
      calling_ = false;
      if (!opened)
        error_.Text(L"The profile's Space changed. Select the profile again.");
    });
  }
  ~AutofillSettings() { lifetime_.reset(); }
  StackPanel root() const { return root_; }
  StackPanel header() const { return header_; }
  const std::string& selected() const { return snapshot_.selected; }
  bool readable() const { return readable_; }
  bool Refresh(const char* requested = nullptr) {
    if (calling_ || owner_.expired())
      return false;
    const auto life = std::weak_ptr<int>(lifetime_);
    const std::string id = requested ? requested : snapshot_.selected;
    ProfileSettingsSnapshot next;
    calling_ = true;
    const bool read =
        callbacks_.read(context_, settings_, ProfileSettingsArea::kAutofill,
                        id.empty() ? nullptr : id.c_str(), &next,
                        ProfileSettingsSnapshot::Copy);
    if (life.expired() || owner_.expired())
      return false;
    calling_ = false;
    const bool valid = read && next.calls == 1 && next.valid &&
                       (id.empty() || next.selected == id);
    if (valid) {
      if (snapshot_.selected != next.selected)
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
          L"Could not read this profile's settings. Reopen Settings and try "
          L"again.";
      Render();
    }
    return valid;
  }

 private:
  friend struct SidebarSpacesTest;
  static std::array<const wchar_t*, 5> Names() {
    return {L"Offer to save passwords", L"Sign in automatically",
            L"Fill addresses and contact details", L"Fill payment methods",
            L"Show built-in password suggestions"};
  }
  bool CanAct() {
    return !calling_ && readable_ && !owner_.expired() &&
           can_edit_(snapshot_.selected);
  }
  void Set(AutofillPreference key, bool value) {
    const auto index = static_cast<uint32_t>(key);
    if (index >= toggles_.size() || !CanAct() || !snapshot_.accessible ||
        snapshot_.pending || !(snapshot_.available & (1u << index)) ||
        (snapshot_.controlled & (1u << index))) {
      Render();
      return;
    }
    const auto life = std::weak_ptr<int>(lifetime_);
    const auto id = snapshot_.selected;
    const auto revision = snapshot_.revision;
    std::wstring error;
    calling_ = true;
    const bool saved =
        callbacks_.set_autofill(context_, settings_, id.c_str(), revision, key,
                                value, &error, CopyProfileSettingsError);
    if (life.expired() || owner_.expired())
      return;
    calling_ = false;
    local_error_ = saved           ? L""
                   : error.empty() ? L"Could not change this setting. Its "
                                     L"current value has been refreshed."
                                   : error;
    Refresh(id.c_str());
    Render();
  }
  void AppendManager(const StackPanel& rows,
                     const wchar_t* label,
                     int32_t destination) {
    Button button;
    button.Content(box_value(L"Open"));
    Name(button, label);
    const auto life = std::weak_ptr<int>(lifetime_);
    button.Click([this, life, destination](auto&&, auto&&) {
      if (life.expired() || !CanAct() || !snapshot_.can_open_pages ||
          snapshot_.pending)
        return;
      const auto id = snapshot_.selected;
      std::wstring error;
      calling_ = true;
      const bool accepted = callbacks_.open_page(
          context_, settings_, ProfileSettingsArea::kAutofill, id.c_str(),
          destination, &error, CopyProfileSettingsError);
      if (life.expired() || owner_.expired())
        return;
      calling_ = false;
      local_error_ = accepted ? L""
                     : error.empty()
                         ? L"Could not open this profile's settings. Try again."
                         : error;
      if (IsWindowVisible(settings_)) {
        Refresh(id.c_str());
        Render();
      }
    });
    managers_.push_back(button);
    AppendSettingsRow(rows, label, button);
  }
  void Render() {
    updating_ = true;
    bool labels_changed = picker_.Items().Size() != snapshot_.profiles.size();
    if (!labels_changed)
      for (size_t index = 0; index < snapshot_.profiles.size(); ++index)
        labels_changed |=
            unbox_value<hstring>(picker_.Items().GetAt(uint32_t(index))) !=
            hstring(snapshot_.profiles[index].label());
    if (labels_changed) {
      picker_.Items().Clear();
      for (const auto& row : snapshot_.profiles)
        picker_.Items().Append(box_value(hstring(row.label())));
    }
    const auto selected = std::ranges::find(
        snapshot_.profiles, snapshot_.selected, &SettingsProfileRow::id);
    picker_.SelectedIndex(selected == snapshot_.profiles.end()
                              ? -1
                              : int32_t(selected - snapshot_.profiles.begin()));
    picker_.IsEnabled(readable_ && !owner_.expired() && !snapshot_.pending);
    const bool unlocked = readable_ && snapshot_.accessible;
    controls_.Visibility(unlocked ? Visibility::Visible
                                  : Visibility::Collapsed);
    locked_.Visibility(readable_ && !unlocked ? Visibility::Visible
                                              : Visibility::Collapsed);
    open_space_.Visibility(callbacks_.open_locked_space && readable_ &&
                                   !unlocked &&
                                   !snapshot_.locked_space_name.empty()
                               ? Visibility::Visible
                               : Visibility::Collapsed);
    if (!snapshot_.locked_space_name.empty())
      open_space_.Content(box_value(
          hstring(L"Open \u201c" + snapshot_.locked_space_name + L"\u201d")));
    for (size_t index = 0; index < toggles_.size(); ++index) {
      const auto bit = 1u << index;
      toggles_[index].IsOn(unlocked && (snapshot_.values & bit));
      toggles_[index].IsEnabled(unlocked && !snapshot_.pending &&
                                (snapshot_.available & bit) &&
                                !(snapshot_.controlled & bit));
      ToolTipService::SetToolTip(
          toggles_[index],
          box_value(!(snapshot_.available & bit)
                        ? L"Unavailable for this profile"
                    : snapshot_.controlled & bit
                        ? L"Controlled by your administrator or an extension"
                        : Names()[index]));
    }
    for (const auto& manager : managers_)
      manager.IsEnabled(unlocked && snapshot_.can_open_pages &&
                        !snapshot_.pending);
    status_.Text(readable_ ? snapshot_.status : L"");
    error_.Text(local_error_);
    status_.Visibility(status_.Text().empty() ? Visibility::Collapsed
                                              : Visibility::Visible);
    error_.Visibility(local_error_.empty() ? Visibility::Collapsed
                                           : Visibility::Visible);
    updating_ = false;
  }
  void* context_;
  HWND settings_;
  ProfilesSettingsCallbacks callbacks_;
  std::weak_ptr<int> owner_;
  std::function<bool(const std::string&)> can_edit_;
  std::shared_ptr<int> lifetime_ = std::make_shared<int>(0);
  ProfileSettingsSnapshot snapshot_;
  bool readable_ = false, calling_ = false, updating_ = false;
  std::wstring local_error_;
  StackPanel root_, header_, controls_;
  ComboBox picker_;
  std::array<ToggleSwitch, 5> toggles_;
  std::vector<Button> managers_;
  Button open_space_;
  TextBlock locked_{nullptr}, status_{nullptr}, error_{nullptr};
};
}  // namespace aven::winui
#endif

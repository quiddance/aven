#ifndef AVEN_WINDOWS_WINUI_CHROMIUM_SETTINGS_H_
#define AVEN_WINDOWS_WINUI_CHROMIUM_SETTINGS_H_

#include <memory>
#include <utility>

#include "ProfileSettingsSnapshot.h"
#include "SettingsStyle.h"

namespace aven::winui {

// Advanced owns its selection. A refresh must never substitute the profile
// selected on the Profiles or Autofill page for the one shown here.
class ChromiumSettings : public std::enable_shared_from_this<ChromiumSettings> {
 public:
  ChromiumSettings(void* context,
                   HWND settings,
                   ProfilesSettingsCallbacks callbacks,
                   std::weak_ptr<int> owner)
      : context_(context),
        settings_(settings),
        callbacks_(callbacks),
        owner_(std::move(owner)) {}

  void Mount(const StackPanel& section) {
    section.Spacing(10);
    section.Children().Append(SettingsText(L"Chromium settings", 15, true));
    StackPanel body;
    body.Spacing(10);
    body.Children().Append(
        SettingsText(L"Manage site permissions, languages and accessibility "
                     L"for a browsing profile.",
                     13, false, true));
    Grid row;
    row.ColumnSpacing(12);
    row.ColumnDefinitions().Append(ColumnDefinition());
    ColumnDefinition action;
    action.Width({0, GridUnitType::Auto});
    row.ColumnDefinitions().Append(action);
    picker_.HorizontalAlignment(HorizontalAlignment::Stretch);
    picker_.MinWidth(0);
    Name(picker_, L"Chromium settings profile");
    row.Children().Append(picker_);
    open_.Content(box_value(L"More Settings\u2026"));
    Name(open_, L"More Settings");
    Grid::SetColumn(open_, 1);
    row.Children().Append(open_);
    body.Children().Append(row);
    Automation::AutomationProperties::SetLiveSetting(
        status_, Automation::Peers::AutomationLiveSetting::Polite);
    body.Children().Append(status_);
    section.Children().Append(SettingsCard(body, {16, 12, 16, 12}));
    picker_.SelectionChanged([weak = weak_from_this()](auto&&, auto&&) {
      auto self = weak.lock();
      if (!self || self->updating_ || self->snapshot_.pending)
        return;
      const auto index = self->picker_.SelectedIndex();
      if (index >= 0 && size_t(index) < self->snapshot_.profiles.size()) {
        const auto id = self->snapshot_.profiles[index].id;
        if (id != self->snapshot_.selected)
          self->Refresh(id);
      }
    });
    open_.Click([weak = weak_from_this()](auto&&, auto&&) {
      if (auto self = weak.lock())
        self->Open();
    });
  }

  bool Matches(const char* profile) const {
    return !owner_.expired() && profile && snapshot_.selected == profile &&
           !snapshot_.selected.empty();
  }

  void Refresh(std::string id = {}) {
    if (updating_ || owner_.expired())
      return;
    if (id.empty())
      id = requested_;
    ProfileSettingsSnapshot next;
    updating_ = true;
    const bool read =
        callbacks_.read(context_, settings_, ProfileSettingsArea::kAdvanced,
                        id.empty() ? nullptr : id.c_str(), &next,
                        ProfileSettingsSnapshot::Copy);
    if (owner_.expired())
      return;
    if (!read || next.calls != 1 || !next.valid ||
        (!id.empty() && next.selected != id)) {
      requested_ = id;
      next = {};
      next.status =
          L"Could not load this profile. Reopen Settings and try again.";
    }
    if (!next.selected.empty())
      requested_ = next.selected;
    if (next.profiles != snapshot_.profiles) {
      picker_.Items().Clear();
      for (const auto& profile : next.profiles)
        picker_.Items().Append(box_value(hstring(profile.label())));
    }
    snapshot_ = std::move(next);
    const auto selected = std::ranges::find(
        snapshot_.profiles, snapshot_.selected, &SettingsProfileRow::id);
    picker_.SelectedIndex(selected == snapshot_.profiles.end()
                              ? -1
                              : int32_t(selected - snapshot_.profiles.begin()));
    picker_.IsEnabled(!snapshot_.profiles.empty() && !snapshot_.pending);
    open_.IsEnabled(snapshot_.accessible && snapshot_.can_open_pages &&
                    !snapshot_.pending);
    Status(snapshot_.status);
    updating_ = false;
  }

 private:
  void Status(const std::wstring& text) {
    status_.Text(text);
    status_.Visibility(text.empty() ? Visibility::Collapsed
                                    : Visibility::Visible);
  }

  void Open() {
    if (updating_ || owner_.expired() || !open_.IsEnabled())
      return;
    const auto id = snapshot_.selected;
    std::wstring error;
    updating_ = true;
    const bool accepted = callbacks_.open_page(
        context_, settings_, ProfileSettingsArea::kAdvanced, id.c_str(),
        AVEN_PROFILE_PAGE_SETTINGS, &error, CopyProfileSettingsError);
    updating_ = false;
    if (owner_.expired() || !IsWindowVisible(settings_))
      return;
    Refresh(id);
    if (!accepted)
      Status(error.empty()
                 ? L"Could not open this profile's settings. Try again."
                 : error);
  }

  void* context_;
  HWND settings_;
  ProfilesSettingsCallbacks callbacks_;
  std::weak_ptr<int> owner_;
  std::string requested_;
  ProfileSettingsSnapshot snapshot_;
  bool updating_ = false;
  ComboBox picker_;
  Button open_;
  TextBlock status_ = SettingsText(L"", 13, false, true);
};

}  // namespace aven::winui
#endif

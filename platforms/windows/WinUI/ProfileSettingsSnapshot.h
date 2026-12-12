#ifndef AVEN_WINDOWS_WINUI_PROFILE_SETTINGS_SNAPSHOT_H_
#define AVEN_WINDOWS_WINUI_PROFILE_SETTINGS_SNAPSHOT_H_

#include <algorithm>
#include <set>
#include <string>
#include <vector>
#include "../chromium/settings_profiles_bridge.h"
#include "SidebarStyle.h"

namespace aven::winui {
struct SettingsProfileRow {
  std::string id;
  std::wstring name, icon;
  int64_t spaces = 0;
  bool accessible = false;
  std::wstring label() const {
    return icon.empty() ? name : icon + L" " + name;
  }
  bool operator==(const SettingsProfileRow&) const = default;
};
struct ProfileSettingsSnapshot {
  std::vector<SettingsProfileRow> profiles;
  std::string selected, document;
  int32_t archive_hours = 12;
  int64_t archived_count = 0;
  bool accessible = false, can_remove = false, can_open_pages = false,
       pending = false;
  ProfileSettingsAvailability availability =
      ProfileSettingsAvailability::kUnavailable;
  std::wstring status, locked_space_name;
  uint64_t revision = 0;
  uint32_t available = 0, controlled = 0, values = 0;
  unsigned calls = 0;
  bool valid = true;
  bool operator==(const ProfileSettingsSnapshot&) const = default;
  static void Copy(void* sink,
                   const SettingsProfileDisplay* rows,
                   size_t count,
                   const char* selected,
                   const ProfileSettingsDisplay& state,
                   const AutofillSettingsDisplay& native) {
    auto& next = *static_cast<ProfileSettingsSnapshot*>(sink);
    if (++next.calls != 1 || (count && !rows) || !selected || !*selected ||
        !state.new_document || state.archived_count < 0 ||
        (native.available | native.controlled | native.values) > 31 ||
        (native.controlled & ~native.available) ||
        (native.values & ~native.available) ||
        (state.availability != ProfileSettingsAvailability::kLoading &&
         state.availability != ProfileSettingsAvailability::kReady &&
         state.availability != ProfileSettingsAvailability::kUnavailable &&
         state.availability != ProfileSettingsAvailability::kLocked)) {
      next.valid = false;
      return;
    }
    std::set<std::string> ids;
    for (size_t index = 0; index < count; ++index) {
      const auto& row = rows[index];
      if (!row.id || !*row.id || !row.name || !row.icon || row.spaces < 0 ||
          !ids.insert(row.id).second) {
        next.valid = false;
        return;
      }
      next.profiles.push_back(
          {row.id, row.name, row.icon, row.spaces, row.accessible});
    }
    if (!ids.contains(selected)) {
      next.valid = false;
      return;
    }
    next.selected = selected;
    next.document = state.new_document;
    next.archive_hours = state.archive_hours;
    next.archived_count = state.archived_count;
    next.accessible = state.accessible;
    next.can_remove = state.can_remove;
    next.can_open_pages = state.can_open_pages;
    next.pending = state.operation_pending;
    next.availability = state.availability;
    next.status = state.status ? state.status : L"";
    next.locked_space_name =
        state.locked_space_name ? state.locked_space_name : L"";
    next.revision = native.revision;
    next.available = native.available;
    next.controlled = native.controlled;
    next.values = native.values;
  }
};
inline bool CompleteProfileManagement(const ProfilesSettingsCallbacks& c) {
  return c.read && c.open_draft && c.read_draft && c.edit_draft &&
         c.save_draft && c.close_draft;
}
inline bool CompleteAutofillSettings(const ProfilesSettingsCallbacks& c) {
  return c.read && c.set_autofill && c.open_page;
}
inline bool CompleteProfilesSettings(const ProfilesSettingsCallbacks& c) {
  return c.read && c.set_archive_hours && c.set_document && c.set_autofill &&
         c.open_page && c.open_locked_space && c.open_draft && c.read_draft &&
         c.edit_draft && c.save_draft && c.close_draft;
}
inline TextBlock ProfileSettingsLabel(const wchar_t* text,
                                      double size = 13,
                                      bool heading = false) {
  TextBlock label;
  label.Text(text);
  label.FontSize(size);
  label.TextWrapping(TextWrapping::Wrap);
  if (heading) {
    label.FontWeight(Windows::UI::Text::FontWeight{600});
    Automation::AutomationProperties::SetHeadingLevel(
        label, size > 20 ? Automation::Peers::AutomationHeadingLevel::Level1
                         : Automation::Peers::AutomationHeadingLevel::Level2);
  }
  return label;
}
inline void CopyProfileSettingsError(void* sink, const wchar_t* text) {
  if (text)
    *static_cast<std::wstring*>(sink) = text;
}
}  // namespace aven::winui
#endif

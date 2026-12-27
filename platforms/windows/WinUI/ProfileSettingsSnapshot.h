#ifndef AVEN_WINDOWS_WINUI_PROFILE_SETTINGS_SNAPSHOT_H_
#define AVEN_WINDOWS_WINUI_PROFILE_SETTINGS_SNAPSHOT_H_

#include <algorithm>
#include <set>
#include <string>
#include <vector>
#include "../chromium/settings_profiles_bridge.h"
#include "IconPicker.h"

namespace aven::winui {
struct SettingsProfileRow {
  std::string id;
  std::wstring name, icon;
  int64_t spaces = 0;
  bool accessible = false;
  bool operator==(const SettingsProfileRow&) const = default;
};

// Keep stable IDs in the selection model. A visible name, even with its icon,
// need not be unique. Reuse unchanged containers so native focus survives
// preference and Space-count refreshes.
inline void UpdateSettingsProfileOptions(
    const ComboBox& picker,
    const std::vector<SettingsProfileRow>& profiles) {
  using OptionKey = Windows::Foundation::Collections::IVectorView<hstring>;
  const auto items = picker.Items();
  // Removing the selected tail item can fail on a mounted WinUI picker.
  // Clear the selection before shrinking past it. Each caller restores
  // selection from the new snapshot while change handlers are suppressed.
  const auto selected = picker.SelectedIndex();
  if (selected >= 0 && static_cast<size_t>(selected) >= profiles.size())
    picker.SelectedIndex(-1);
  if (profiles.empty()) {
    items.Clear();
    return;
  }
  while (items.Size() > profiles.size())
    items.RemoveAtEnd();
  for (uint32_t index = 0; index < profiles.size(); ++index) {
    const auto& row = profiles[index];
    const hstring id = to_hstring(row.id), name(row.name);
    const hstring icon = !row.accessible ? hstring{}
                         : row.icon.empty()
                             ? hstring(L"person.crop.circle.fill")
                             : hstring(row.icon);
    if (index < items.Size()) {
      const auto item = items.GetAt(index).try_as<ComboBoxItem>();
      if (item && item.Tag()) {
        const auto key = item.Tag().try_as<OptionKey>();
        if (key && key.Size() == 3 && key.GetAt(0) == id &&
            key.GetAt(1) == name && key.GetAt(2) == icon)
          continue;
      }
    }
    ComboBoxItem item;
    item.Tag(single_threaded_vector<hstring>({id, name, icon}).GetView());
    Name(item, name);
    ToolTipService::SetToolTip(item, box_value(name));
    if (icon.empty()) {
      item.Content(box_value(name));
    } else {
      Grid face;
      face.ColumnSpacing(8);
      ColumnDefinition leading;
      leading.Width({0, GridUnitType::Auto});
      face.ColumnDefinitions().Append(leading);
      face.ColumnDefinitions().Append(ColumnDefinition());
      const auto preset = IconPreset(icon);
      const auto glyph = SpaceIcon(icon, nullptr, 15);
      glyph.VerticalAlignment(VerticalAlignment::Center);
      Automation::AutomationProperties::SetAccessibilityView(
          glyph, Automation::Peers::AccessibilityView::Raw);
      Automation::AutomationProperties::SetHelpText(
          item, preset ? hstring(preset->name) : icon);
      face.Children().Append(glyph);
      TextBlock label;
      label.Text(name);
      label.TextTrimming(TextTrimming::CharacterEllipsis);
      Grid::SetColumn(label, 1);
      face.Children().Append(label);
      item.Content(face);
    }
    if (index < items.Size())
      items.SetAt(index, item);
    else
      items.Append(item);
  }
}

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

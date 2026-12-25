#ifndef AVEN_DESKTOP_PROFILE_SETTINGS_CORE_H_
#define AVEN_DESKTOP_PROFILE_SETTINGS_CORE_H_

#include <optional>
#include <string>
#include <vector>
#include "aven_desktop/aven_core_bridge.h"
#include "aven_desktop/profile_settings_core_bridge.h"
#include "base/memory/raw_ptr.h"

namespace aven {
// Dedicated UI-sequence Core entry points; no new persistence format or public
// Settings table. The existing house Core module stays process-loaded.
struct ProfileSettingsCore {
  raw_ptr<void> workspace = nullptr;
  decltype(&aven_core_history_import_query) history_import_query = nullptr;
  decltype(&aven_core_history_import_visit) history_import_visit = nullptr;
  decltype(&aven_core_read_browser_favicons) read_browser_favicons = nullptr;
  decltype(&aven_core_browser_import_source) browser_import_source = nullptr;
  decltype(&aven_core_browser_import_icon) browser_import_icon = nullptr;
  decltype(&aven_core_gecko_bookmark_import) gecko_bookmark_import = nullptr;
  decltype(&aven_core_browser_import_history) browser_import_history = nullptr;
  decltype(&aven_core_browser_import_setup) browser_import_setup = nullptr;
  decltype(&aven_core_browser_import_candidate) browser_import_candidate =
      nullptr;
  decltype(&aven_core_browser_import_add) browser_import_add = nullptr;
  decltype(&aven_core_browser_import_apply) browser_import_apply = nullptr;
  decltype(&aven_core_browser_import_close) browser_import_close = nullptr;
  decltype(&aven_core_workspace_onboarding) onboarding = nullptr;
  decltype(&aven_core_bookmark_targets) bookmark_targets = nullptr;
  decltype(&aven_core_bookmark_parse) bookmark_parse = nullptr;
  decltype(&aven_core_bookmark_close) bookmark_close = nullptr;
  decltype(&aven_core_bookmark_apply) bookmark_apply = nullptr;
  decltype(&aven_core_workspace_recovery_directory) recovery_directory =
      nullptr;
  decltype(&aven_core_workspace_export_capture) export_capture = nullptr;
  decltype(&aven_core_workspace_export_write) export_write = nullptr;
  decltype(&aven_core_workspace_export_close) export_close = nullptr;
  decltype(&aven_core_profile_settings_visit) visit = nullptr;
  decltype(&aven_core_profile_settings_set_archive_hours) set_archive_hours =
      nullptr;
  decltype(&aven_core_profile_settings_set_document) set_document = nullptr;
  decltype(&aven_core_profile_settings_draft_open) draft_open = nullptr;
  decltype(&aven_core_profile_settings_draft_visit) draft_visit = nullptr;
  decltype(&aven_core_profile_settings_draft_edit) draft_edit = nullptr;
  decltype(&aven_core_profile_settings_draft_save) draft_save = nullptr;
  decltype(&aven_core_profile_settings_draft_close) draft_close = nullptr;
  decltype(&aven_core_profile_settings_page_url) page_url = nullptr;
  decltype(&aven_core_profile_settings_locked_space) locked_space = nullptr;
  decltype(&aven_core_profile_settings_open_page) open_page = nullptr;
  decltype(&aven_core_profile_settings_visit_archive_candidates)
      archive_candidates = nullptr;
  decltype(&aven_core_profile_settings_archive_candidate) archive_candidate =
      nullptr;
  decltype(&aven_core_command_enable_new_document) enable_new_document =
      nullptr;
  decltype(&aven_core_dispose_string) dispose = nullptr;
  bool management_complete() const {
    return workspace && visit && draft_open && draft_visit && draft_edit &&
           draft_save && draft_close && dispose;
  }
  bool pages_complete() const {
    return management_complete() && page_url && open_page;
  }
  bool archive_complete() const {
    return management_complete() && set_archive_hours && archive_candidates &&
           archive_candidate;
  }
  bool complete() const {
    return workspace && visit && set_archive_hours && set_document &&
           draft_open && draft_visit && draft_edit && draft_save &&
           draft_close && page_url && locked_space && open_page &&
           archive_candidates && archive_candidate && enable_new_document &&
           dispose;
  }
};
struct CoreSettingsProfile {
  std::string id, name, icon;
  int64_t spaces = 0;
  bool accessible = false;
};
struct CoreProfileSettings {
  std::vector<CoreSettingsProfile> profiles;
  std::string selected, document;
  int32_t archive_hours = 12;
  int64_t archived_count = 0;
  bool can_remove = false;
};
inline std::optional<CoreProfileSettings> ReadCoreProfileSettings(
    const ProfileSettingsCore& core,
    const std::string& profile) {
  struct Read {
    CoreProfileSettings value;
    unsigned calls = 0;
  } read;
  if (!core.management_complete() ||
      !core.visit(
          core.workspace, profile.c_str(), &read,
          [](void* sink, const char* id, const char* name, const char* icon,
             int64_t spaces, int32_t accessible) {
            if (id && name && icon)
              static_cast<Read*>(sink)->value.profiles.push_back(
                  {id, name, icon, spaces, !!accessible});
          },
          [](void* sink, const char* id, int32_t hours, const char* document,
             int64_t count, int32_t can_remove) {
            auto& read = *static_cast<Read*>(sink);
            ++read.calls;
            if (id)
              read.value.selected = id;
            if (document)
              read.value.document = document;
            read.value.archive_hours = hours;
            read.value.archived_count = count;
            read.value.can_remove = can_remove;
          }) ||
      read.calls != 1 || read.value.selected != profile)
    return std::nullopt;
  return std::move(read.value);
}
}  // namespace aven
#endif

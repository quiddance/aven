#ifndef AVEN_DESKTOP_LINKS_SETTINGS_CORE_H_
#define AVEN_DESKTOP_LINKS_SETTINGS_CORE_H_
#include <algorithm>
#include <array>
#include <optional>
#include "aven_desktop/aven_core_bridge.h"
#include "aven_desktop/settings_links_core_bridge.h"
#include "base/memory/raw_ptr.h"
namespace aven {
struct LinksSettingsValues {
  std::array<bool, 4> flags{};
  int32_t archive_hours = 6;
};
struct LinksSettingsCore {
  raw_ptr<void> workspace = nullptr;
  decltype(&aven_core_links_settings_visit) visit = nullptr;
  decltype(&aven_core_links_settings_set) set = nullptr;
  decltype(&aven_core_links_settings_set_archive) set_archive = nullptr;
  decltype(&aven_core_links_glance_request) link = nullptr;
  decltype(&aven_core_links_auxiliary_revision) auxiliary_revision = nullptr;
  decltype(&aven_core_links_auxiliary_child) auxiliary_child = nullptr;
  decltype(&aven_core_links_auxiliary_plan) auxiliary_plan = nullptr;
  decltype(&aven_core_links_auxiliary_plan_visit) auxiliary_plan_visit =
      nullptr;
  decltype(&aven_core_links_auxiliary_plan_begin) auxiliary_plan_begin =
      nullptr;
  decltype(&aven_core_links_auxiliary_plan_destroy) auxiliary_plan_destroy =
      nullptr;
  decltype(&aven_core_links_reload_plan) reload_plan = nullptr;
  decltype(&aven_core_links_reload_visit) reload_visit = nullptr;
  decltype(&aven_core_links_reload_save) reload_save = nullptr;
  decltype(&aven_core_links_reload_rollback) reload_rollback = nullptr;
  decltype(&aven_core_links_reload_ready) reload_ready = nullptr;
  decltype(&aven_core_links_reload_destroy) reload_destroy = nullptr;
  decltype(&aven_core_links_glance_touch) touch = nullptr;
  decltype(&aven_core_links_glance_can_archive) can_archive = nullptr;
  decltype(&aven_core_links_glance_archive) archive = nullptr;
  decltype(&aven_core_workspace_visit_website_profiles) websites = nullptr;
  decltype(&aven_core_workspace_can_assign_website_profile) can_assign =
      nullptr;
  decltype(&aven_core_links_assign_website) assign = nullptr;
  decltype(&aven_core_dispose_string) dispose = nullptr;
  bool preferences_available() const {
    return workspace && visit && set && dispose;
  }
  bool complete() const {
    return preferences_available() && set_archive && link &&
           auxiliary_revision && auxiliary_child && auxiliary_plan &&
           auxiliary_plan_visit && auxiliary_plan_begin &&
           auxiliary_plan_destroy && reload_plan && reload_visit &&
           reload_save && reload_rollback && reload_ready && reload_destroy &&
           touch && can_archive && archive && websites && can_assign && assign;
  }
};
inline std::optional<LinksSettingsValues> ReadLinksSettings(
    const LinksSettingsCore& core) {
  struct Read {
    LinksSettingsValues values;
    unsigned calls = 0;
    bool valid = true;
  } read;
  if (!core.preferences_available() ||
      !core.visit(core.workspace, &read,
                  [](void* context, int32_t global, int32_t modifier,
                     int32_t external, int32_t pinned, int32_t hours) {
                    auto& read = *static_cast<Read*>(context);
                    ++read.calls;
                    const std::array flags{global, modifier, external, pinned};
                    for (size_t index = 0; index < flags.size(); ++index) {
                      read.valid &= flags[index] == 0 || flags[index] == 1;
                      read.values.flags[index] = flags[index] == 1;
                    }
                    const std::array allowed{0, 1, 6, 12, 24, 168, 720};
                    read.valid &=
                        std::ranges::find(allowed, hours) != allowed.end();
                    read.values.archive_hours = hours;
                  }) ||
      read.calls != 1 || !read.valid)
    return std::nullopt;
  return read.values;
}
}  // namespace aven
#endif

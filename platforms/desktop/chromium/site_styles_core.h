#ifndef AVEN_DESKTOP_SITE_STYLES_CORE_H_
#define AVEN_DESKTOP_SITE_STYLES_CORE_H_

#include <memory>
#include "base/memory/raw_ptr.h"
#include "aven_desktop/aven_core_bridge.h"
#include "aven_desktop/site_style_core_bridge.h"

namespace aven {
// Dedicated style service entry points. The house Core module remains loaded
// for process lifetime. Only the UI owner uses workspace; workers receive no
// workspace and prepare immutable catalog/request data.
struct SiteStylesCore {
  raw_ptr<void> workspace = nullptr;
  decltype(&aven_core_site_styles_open) open = nullptr;
  decltype(&aven_core_site_styles_attach) attach = nullptr;
  decltype(&aven_core_site_styles_close) close = nullptr;
  decltype(&aven_core_site_styles_visit) visit = nullptr;
  decltype(&aven_core_site_styles_resolve) resolve = nullptr;
  decltype(&aven_core_site_appearance) appearance = nullptr;
  decltype(&aven_core_site_element) element = nullptr;
  decltype(&aven_core_site_preview_allowed) preview_allowed = nullptr;
  decltype(&aven_core_site_preview) preview = nullptr;
  decltype(&aven_core_site_tint_get) tint_get = nullptr;
  decltype(&aven_core_site_tint_set) tint_set = nullptr;
  decltype(&aven_core_site_script_attach) script_attach = nullptr;
  decltype(&aven_core_site_script_bind) script_bind = nullptr;
  decltype(&aven_core_site_script_read) script_read = nullptr;
  decltype(&aven_core_site_script_change) script_change = nullptr;
  decltype(&aven_core_site_script_approved) script_approved = nullptr;
  decltype(&aven_core_site_style_draft_open) draft_open = nullptr;
  decltype(&aven_core_site_style_draft_close) draft_close = nullptr;
  decltype(&aven_core_site_style_draft_edit) draft_edit = nullptr;
  decltype(&aven_core_site_style_draft_visit) draft_visit = nullptr;
  decltype(&aven_core_site_style_draft_save) draft_save = nullptr;
  decltype(&aven_core_site_styles_update_begin) update_begin = nullptr;
  decltype(&aven_core_site_styles_update_cancel) update_cancel = nullptr;
  decltype(&aven_core_site_styles_update_close) update_close = nullptr;
  decltype(&aven_core_site_styles_update_prepare) update_prepare = nullptr;
  decltype(&aven_core_site_styles_update_commit) update_commit = nullptr;
  decltype(&aven_core_site_styles_prepared_close) prepared_close = nullptr;
  decltype(&aven_core_site_styles_redirect_allowed) redirect_allowed = nullptr;
  decltype(&aven_core_workspace_get_browser_preference) get_preference =
      nullptr;
  decltype(&aven_core_workspace_set_browser_preference) set_preference =
      nullptr;
  decltype(&aven_core_dispose_string) dispose = nullptr;
  bool complete() const {
    return workspace && open && attach && close && visit && resolve &&
           draft_open && draft_close && draft_edit && draft_visit &&
           draft_save && update_begin && update_cancel && update_close &&
           update_prepare && update_commit && prepared_close &&
           redirect_allowed && get_preference && set_preference && dispose;
  }
};
}  // namespace aven

#endif

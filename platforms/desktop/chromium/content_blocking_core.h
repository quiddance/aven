#ifndef AVEN_DESKTOP_CONTENT_BLOCKING_CORE_H_
#define AVEN_DESKTOP_CONTENT_BLOCKING_CORE_H_

#include "aven_desktop/aven_core_bridge.h"
#include "aven_desktop/content_blocking_core_bridge.h"
#include "base/memory/raw_ptr.h"

namespace aven {
struct ContentBlockingCore {
  raw_ptr<void> workspace = nullptr;
  decltype(&aven_core_workspace_visit_content_blocking) visit = nullptr;
  decltype(&aven_core_workspace_set_content_blocking_exception) set_exception =
      nullptr;
  decltype(&aven_core_workspace_set_browser_preference) set_preference =
      nullptr;
  decltype(&aven_core_dispose_string) dispose = nullptr;
  decltype(&aven_core_workspace_visit_page_site_controls) visit_page = nullptr;
  bool complete() const {
    return workspace && visit && set_exception && set_preference && dispose;
  }
};
}  // namespace aven
#endif

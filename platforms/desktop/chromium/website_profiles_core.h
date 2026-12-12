#ifndef AVEN_DESKTOP_WEBSITE_PROFILES_CORE_H_
#define AVEN_DESKTOP_WEBSITE_PROFILES_CORE_H_
#include "aven_desktop/aven_core_bridge.h"
#include "base/memory/raw_ptr.h"
extern "C" int32_t aven_core_links_assign_website(void*,
                                                  const char*,
                                                  const char*,
                                                  const char*,
                                                  char**);
extern "C" char* aven_core_workspace_external_page(void*,
                                                   void*,
                                                   const char*,
                                                   const char*,
                                                   const char*,
                                                   const char*,
                                                   int32_t,
                                                   int32_t*,
                                                   char**);
namespace aven {
struct WebsiteProfilesCore {
  raw_ptr<void> workspace = nullptr;
  decltype(&aven_core_workspace_visit_website_profiles) visit = nullptr;
  decltype(&aven_core_workspace_can_assign_website_profile) can_assign =
      nullptr;
  decltype(&aven_core_links_assign_website) assign = nullptr;
  decltype(&aven_core_workspace_external_page) page = nullptr;
  decltype(&aven_core_dispose_string) dispose = nullptr;
  bool complete() const {
    return workspace && visit && can_assign && assign && page && dispose;
  }
};
}  // namespace aven
#endif

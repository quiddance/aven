#ifndef AVEN_WINDOWS_CHROMIUM_PROTECTED_PROFILE_UI_H_
#define AVEN_WINDOWS_CHROMIUM_PROTECTED_PROFILE_UI_H_

#include <string>
#include <string_view>

#include "url/gurl.h"

namespace aven::windows {

// Chromium profile management must not bypass Aven's exclusive Space profiles.
inline bool IsChromiumProfileURL(const GURL& url) {
  if (!url.SchemeIs("chrome") && !url.SchemeIs("chrome-untrusted"))
    return false;
  if (url.host().starts_with("profile-"))
    return true;
  if (url.host() != "settings")
    return false;
  for (std::string_view path :
       {"/people", "/manageProfile", "/account", "/googleServices",
        "/syncSetup", "/signOut", "/importData"}) {
    if (url.path() == path || url.path().starts_with(std::string(path) + "/"))
      return true;
  }
  return false;
}

}  // namespace aven::windows
#endif  // AVEN_WINDOWS_CHROMIUM_PROTECTED_PROFILE_UI_H_

#ifndef AVEN_DESKTOP_CHROMIUM_SITE_PRIVACY_H_
#define AVEN_DESKTOP_CHROMIUM_SITE_PRIVACY_H_

#include <optional>
#include <string>

#include "base/functional/callback_helpers.h"

class GURL;
class Profile;

namespace aven::privacy {

struct Permissions {
  std::optional<bool> third_party_cookies;
  std::optional<bool> site_cookies;
  std::optional<bool> scripts;
  std::optional<bool> upgrade;
  std::optional<bool> forget;
  std::string domain;
  bool custom = false;
  bool failed = false;
};

// An empty URL selects profile defaults. Never pass an unvalidated page URL.
Permissions Read(Profile* profile, const GURL& url);
bool Change(Profile* profile,
            const GURL& url,
            const std::string& op,
            bool value);
bool Upgrade(Profile* profile, const GURL& url);

// A committed page holds a visit until it leaves. A provisional navigation
// reserves the site and waits for a previous removal before sending requests.
void Recover(Profile* profile);
base::ScopedClosureRunner Enter(Profile* profile,
                                const GURL& url,
                                bool committed);
// Stop counting this page as open, but retain the returned guard until its
// unload handlers finish and the WebContents has been destroyed.
base::ScopedClosureRunner Draining(Profile* profile, const GURL& url);
bool Wait(Profile* profile, const GURL& url, base::OnceClosure resume);

}  // namespace aven::privacy
#endif  // AVEN_DESKTOP_CHROMIUM_SITE_PRIVACY_H_

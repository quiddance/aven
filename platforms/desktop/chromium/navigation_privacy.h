#ifndef AVEN_DESKTOP_CHROMIUM_NAVIGATION_PRIVACY_H_
#define AVEN_DESKTOP_CHROMIUM_NAVIGATION_PRIVACY_H_

#include <cstdint>
#include <map>
#include <memory>
#include <optional>
#include <string>
#include <vector>

#include "url/gurl.h"

namespace blink {
class URLLoaderThrottle;
}

namespace content {
class NavigationHandle;
class WebContents;
}  // namespace content

namespace aven {

// Belongs to one tab. Only the most recent primary document may retry.
// Pending state is bound to the navigation ID, never just to a URL.
class NavigationPrivacy {
 public:
  using Allowed = bool (*)(const GURL&);

  NavigationPrivacy();
  ~NavigationPrivacy();

  void Start(content::NavigationHandle& handle);

  void Prepare(content::NavigationHandle& handle, Allowed allowed);

  std::unique_ptr<blink::URLLoaderThrottle> CreateThrottle(int64_t id,
                                                           const GURL& url);

  // Don't send the original URL to the host history service. An intervening
  // server hop must not hand the retry capability to another destination.
  std::vector<GURL> Finish(content::NavigationHandle& handle);

  bool Available(content::WebContents& contents) const;

  std::string Host() const;

  bool OpenOriginal(content::WebContents& contents);

 private:
  struct Link {
    GURL original;
    GURL target;
  };
  // A new navigation can start while the old one is still committing.
  std::map<int64_t, Link> pending_;
  int64_t latest_ = 0;
  std::optional<Link> retry_;
};

}  // namespace aven

#endif  // AVEN_DESKTOP_CHROMIUM_NAVIGATION_PRIVACY_H_

#ifndef AVEN_WINDOWS_CONTENT_BLOCKING_H_
#define AVEN_WINDOWS_CONTENT_BLOCKING_H_
#include <cstdint>
#include <map>
#include <string>
namespace content {
class WebContents;
class RenderFrameHost;
}  // namespace content
namespace network {
class URLLoaderFactoryBuilder;
}
namespace aven {
struct PageBlockCounts {
  uint64_t ads = 0;
  uint64_t trackers = 0;
  uint64_t requests = 0;
};
PageBlockCounts BlockCounts(content::WebContents* page);
bool ContentBlockingAvailable();
bool AutomaticListUpdatesAvailable();
void SetAutomaticListUpdates(bool enabled);
void ConfigureContentBlockingPage(content::WebContents*);
void ProxyContentBlockingFactory(content::RenderFrameHost*,
                                 network::URLLoaderFactoryBuilder&);
void SetContentBlocking(bool ads,
                        bool trackers,
                        std::map<std::string, int> exceptions);
}  // namespace aven
#endif

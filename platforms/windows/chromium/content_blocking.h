#ifndef AVEN_WINDOWS_CONTENT_BLOCKING_H_
#define AVEN_WINDOWS_CONTENT_BLOCKING_H_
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
bool ContentBlockingAvailable();
void ConfigureContentBlockingPage(content::WebContents*);
void ProxyContentBlockingFactory(content::RenderFrameHost*,
                                 network::URLLoaderFactoryBuilder&);
void SetContentBlocking(bool ads,
                        bool trackers,
                        std::map<std::string, int> exceptions);
}  // namespace aven
#endif

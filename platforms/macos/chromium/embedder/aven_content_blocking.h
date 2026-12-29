#ifndef AVEN_EMBEDDER_AVEN_CONTENT_BLOCKING_H_
#define AVEN_EMBEDDER_AVEN_CONTENT_BLOCKING_H_

#include <cstdint>

class GURL;

namespace content {
class RenderFrameHost;
class WebContents;
}  // namespace content

void AvenObserveCosmeticFiltering(content::WebContents* contents);

struct AvenBlockedCounts {
  uint64_t ads = 0;
  uint64_t trackers = 0;
  uint64_t requests = 0;
};

AvenBlockedCounts AvenGetBlockedCounts(content::WebContents* contents);
bool AvenShouldFilterYouTubePlayerAds(const GURL& url);
namespace network {
class URLLoaderFactoryBuilder;
}

void AvenProxyContentBlockingFactory(content::RenderFrameHost* frame,
                                     network::URLLoaderFactoryBuilder& builder);

#ifdef __OBJC__
#import <Foundation/Foundation.h>
NSDictionary<NSString*, NSNumber*>* AvenFilterListStatus();
bool AvenCheckFilterLists();
void AvenSetAutomaticHiding(bool enabled);
void AvenSetContentBlocking(BOOL ads,
                            BOOL trackers,
                            NSDictionary<NSString*, NSNumber*>* exceptions);
#endif

#endif

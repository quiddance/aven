#ifndef AVEN_EMBEDDER_AVEN_CONTENT_BLOCKING_H_
#define AVEN_EMBEDDER_AVEN_CONTENT_BLOCKING_H_

#include <cstdint>

class GURL;

namespace content {
class BrowserContext;
class NavigationHandle;
class RenderFrameHost;
class WebContents;
}  // namespace content

bool AvenDNSAliasesEnabled();
bool AvenHideWebGLDebugInfo();
bool AvenProtectNavigation(const GURL& url);
void AvenBeginPrivateProtection(content::BrowserContext* context);
void AvenEndPrivateProtection(content::BrowserContext* context);
void AvenProtectionSpaceChanged(content::WebContents* contents);
void AvenObserveProtection(content::WebContents* contents);

struct AvenBlockedCounts {
  uint64_t ads = 0;
  uint64_t trackers = 0;
  uint64_t requests = 0;
};

AvenBlockedCounts AvenGetBlockedCounts(content::WebContents* contents);
bool AvenShouldFilterYouTubePlayerAds(content::NavigationHandle* handle);
namespace network {
class URLLoaderFactoryBuilder;
}

void AvenProxyContentBlockingFactory(content::RenderFrameHost* frame,
                                     network::URLLoaderFactoryBuilder& builder);

#ifdef __OBJC__
#import <Foundation/Foundation.h>
NSDictionary<NSString*, NSNumber*>* AvenFilterListStatus();
bool AvenCheckFilterLists();
NSDictionary<NSString*, NSArray<NSNumber*>*>* AvenBlockedDestinations(
    content::WebContents* contents);
NSDictionary<NSString*, NSNumber*>* AvenSiteRepairState(
    content::WebContents* contents);
bool AvenReveal(content::WebContents* contents, bool show);
bool AvenReloadOnce(content::WebContents* contents);
void AvenCountHidden(content::WebContents* contents, void (^reply)(NSInteger));
void AvenSetAutomaticHiding(bool enabled);
void AvenSetContentBlocking(BOOL ads,
                            BOOL trackers,
                            NSDictionary<NSString*, NSNumber*>* exceptions,
                            uint8_t packs = 0);
#endif

#endif

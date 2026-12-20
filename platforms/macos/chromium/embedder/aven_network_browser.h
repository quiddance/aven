#ifndef AVEN_EMBEDDER_AVEN_NETWORK_BROWSER_H_
#define AVEN_EMBEDDER_AVEN_NETWORK_BROWSER_H_

#include <stdint.h>
#include <string>

#include "services/network/public/mojom/network_context.mojom-forward.h"

namespace content {
class BrowserContext;
class WebContents;
class RenderFrameHost;
}  // namespace content
void AvenConfigureNetworkContext(content::BrowserContext* context,
                                 network::mojom::NetworkContextParams* params);
int64_t AvenNetworkOwner(content::RenderFrameHost* frame);
int64_t AvenSpaceNetworkOwner(content::RenderFrameHost* frame);
int64_t AvenSpaceNetworkOwner(content::BrowserContext* context,
                              const std::string& space);
int64_t AvenNetworkOwner(content::WebContents* contents);
void AvenSetNetworkSpace(content::WebContents* contents,
                         const std::string& space);
void AvenInheritNetworkSpace(content::WebContents* target,
                             content::WebContents* source);

#ifdef __OBJC__
#import "AvenBridge.h"
@interface AVSpaceNetworks : NSObject
@property(nonatomic, copy) BOOL (^allowsProfile)(NSString*);
@property(nonatomic, copy) id<AVEngineEvents> (^events)(void);
- (void)registerRegularContext;
- (void)registerPrivateContext:(content::BrowserContext*)context;
- (void)configure:(NSDictionary<NSString*, id>*)snapshot
       completion:(void (^)(BOOL, NSString*))completion;
- (void)shutdown;
@end
#endif
#endif

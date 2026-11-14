#ifndef AVEN_EMBEDDER_AVEN_ENGINE_H_
#define AVEN_EMBEDDER_AVEN_ENGINE_H_

#include <memory>
#include "components/permissions/permission_prompt.h"
#include "content/public/browser/devtools_manager_delegate.h"

class ChromeBrowserMainExtraParts;
namespace content {
class BrowserContext;
class NavigationThrottleRegistry;
class WebContents;
}  // namespace content
namespace password_manager {
class PasswordFormManagerForUI;
}
namespace url {
class Origin;
}
bool AvenAllowsCredentialUse(content::WebContents* contents,
                             const url::Origin& origin);
bool AvenOfferPasswordSave(
    content::WebContents* contents,
    std::unique_ptr<password_manager::PasswordFormManagerForUI> form,
    bool update);
void AvenAddNavigationThrottle(content::NavigationThrottleRegistry& registry);
bool AvenOwnsWebContents(content::WebContents* contents);
bool AvenIsLinkPreview(content::WebContents* contents);
bool AvenUpdateDevTools(content::WebContents* contents);
bool AvenRequestDebuggingConnection(
    content::DevToolsManagerDelegate::AcceptCallback& callback);
content::WebContents* AvenFindExtensionTab(content::BrowserContext* context,
                                           int tab_id);
std::unique_ptr<permissions::PermissionPrompt> AvenCreatePermissionPrompt(
    content::WebContents* contents,
    permissions::PermissionPrompt::Delegate* delegate);
bool AvenAllowsContextMenuCommand(content::WebContents* contents, int command);
#ifdef __OBJC__
#import <AppKit/AppKit.h>
bool AvenHandleOpenURLs(NSArray<NSURL*>* urls);
#endif
std::unique_ptr<ChromeBrowserMainExtraParts> CreateAvenNativeExtraParts();
bool AvenRequestApplicationTermination();
bool AvenHandleApplicationReopen();

#endif

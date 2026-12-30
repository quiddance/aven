#ifndef AVEN_EMBEDDER_AVEN_ENGINE_H_
#define AVEN_EMBEDDER_AVEN_ENGINE_H_

#include <memory>
#include <optional>
#include <string>
#include <vector>
#include "base/functional/callback_helpers.h"
#include "components/permissions/permission_prompt.h"
#include "components/autofill/core/browser/foundations/autofill_client.h"
#include "device/fido/mac/icloud_keychain.h"
#include "extensions/browser/extension_install_prompt_client.h"
#include "ui/gfx/native_ui_types.h"
#include "content/public/browser/devtools_manager_delegate.h"
#include "content/public/browser/login_delegate.h"

inline constexpr char kAvenPasswordSuggestionsEnabled[] =
    "aven.password_suggestions_enabled";

class ChromeBrowserMainExtraParts;
class GURL;
class LoginHandler;
namespace net {
class AuthChallengeInfo;
}
class ExtensionInstallPromptShowParams;
namespace extensions {
class InstallPromptData;
}
namespace content {
class BrowserContext;
class NavigationThrottleRegistry;
class RenderFrameHost;
class WebContents;
class WeakDocumentPtr;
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
void AvenOfferAddressSave(
    content::WebContents* contents,
    const autofill::AutofillProfile& profile,
    const autofill::AutofillProfile* original_profile,
    autofill::AutofillClient::SaveAddressBubbleType bubble_type,
    autofill::AutofillClient::AddressProfileSavePromptCallback callback);
namespace blink {
class URLLoaderThrottle;
}
std::unique_ptr<blink::URLLoaderThrottle>
AvenLinkRequest(content::WebContents* contents, int64_t id, const GURL& url);
void AvenAddNavigationThrottle(content::NavigationThrottleRegistry& registry);
bool AvenOwnsWebContents(content::WebContents* contents);
// Discovery and dispatch must agree on the requesting AppKit window.
gfx::NativeWindow AvenWebAuthnWindow(content::WebContents* contents);
device::fido::icloud_keychain::RequestGuard AvenWatchPlatformPasskey(
    content::RenderFrameHost* initiator,
    gfx::NativeWindow owner,
    base::OnceClosure cancel);
// Keep the returned scope until immediately before destroying the Views widget.
base::ScopedClosureRunner AvenPresentWebAuthnSheet(
    content::WebContents* contents,
    gfx::NativeWindow dialog,
    base::OnceClosure cancel);
bool AvenIsLinkPreview(content::WebContents* contents);
bool AvenShowExternalProtocolDialog(
    const GURL& url,
    content::WebContents* contents,
    const std::optional<url::Origin>& origin,
    const content::WeakDocumentPtr& initiator,
    const std::u16string& application);
std::unique_ptr<LoginHandler> AvenCreateLoginHandler(
    const net::AuthChallengeInfo& auth_info,
    content::WebContents* contents,
    content::LoginDelegate::LoginAuthRequiredCallback callback);
bool AvenUpdateDevTools(content::WebContents* contents);
bool AvenRequestDebuggingConnection(
    content::DevToolsManagerDelegate::AcceptCallback& callback);
content::WebContents* AvenFindExtensionTab(content::BrowserContext* context,
                                           int tab_id);
std::vector<content::WebContents*> AvenExtensionTabs(
    content::BrowserContext* context);
bool AvenExtensionTabState(content::WebContents* contents,
                           int* window_id,
                           bool* active);
bool AvenRouteExtensionPanel(content::BrowserContext* context,
                             const std::string& extension_id,
                             std::optional<int> tab_id,
                             std::optional<int> window_id,
                             bool open);
int AvenExtensionWindowId(content::BrowserContext* context,
                          content::WebContents* sender);
gfx::NativeWindow AvenExtensionPermissionWindow(
    content::BrowserContext* context,
    content::WebContents* sender);
void AvenShowExtensionPermissionPrompt(
    std::unique_ptr<ExtensionInstallPromptShowParams> params,
    extensions::ExtensionInstallPromptClient::DoneCallback callback,
    std::unique_ptr<extensions::InstallPromptData> prompt);
bool AvenGetExtensionPopupSource(content::WebContents* popup,
                                 content::WebContents** source);
std::unique_ptr<permissions::PermissionPrompt> AvenCreatePermissionPrompt(
    content::WebContents* contents,
    permissions::PermissionPrompt::Delegate* delegate);
bool AvenAllowsContextMenuCommand(content::WebContents* contents, int command);
#ifdef __OBJC__
#import <AppKit/AppKit.h>
bool AvenHandleOpenURLs(NSArray<NSURL*>* urls);
#endif
std::unique_ptr<ChromeBrowserMainExtraParts> CreateAvenNativeExtraParts();
bool AvenUsesNativeUI();
bool AvenRequestApplicationTermination();
bool AvenHandleApplicationReopen();

#endif

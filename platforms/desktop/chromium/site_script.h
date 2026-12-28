#ifndef AVEN_DESKTOP_SITE_SCRIPT_H_
#define AVEN_DESKTOP_SITE_SCRIPT_H_

#include <string>

#include "base/functional/callback_helpers.h"
#include "chrome/browser/content_settings/host_content_settings_map_factory.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/ssl/chrome_security_state_util.h"
#include "chrome/common/chrome_isolated_world_ids.h"
#include "components/content_settings/core/browser/host_content_settings_map.h"
#include "content/public/browser/navigation_entry.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/web_contents.h"
#include "content/public/browser/weak_document_ptr.h"
#include "extensions/common/extensions_client.h"
#include "services/network/public/mojom/web_sandbox_flags.mojom-shared.h"
#include "third_party/blink/public/common/web_preferences/web_preferences.h"
#include "url/origin.h"

namespace aven::site_script {

// The first embedder world precedes Chrome's own worlds. Never share the
// browser's internal scripts, AppleScript, or extension execution contexts.
inline constexpr int kWorld = content::ISOLATED_WORLD_ID_CONTENT_END;
static_assert(kWorld > content::ISOLATED_WORLD_ID_GLOBAL &&
              kWorld < ISOLATED_WORLD_ID_TRANSLATE &&
              kWorld < ISOLATED_WORLD_ID_EXTENSIONS);

inline std::string Origin(content::WebContents& page) {
  if (page.IsBeingDestroyed() || page.IsCrashed() ||
      page.GetBrowserContext()->IsOffTheRecord() ||
      page.HasUncommittedNavigationInPrimaryMainFrame() ||
      page.GetController().GetPendingEntry() ||
      page.GetContentsMimeType() != "text/html")
    return {};
  auto* entry = page.GetController().GetLastCommittedEntry();
  auto* frame = page.GetPrimaryMainFrame();
  const auto& url = page.GetLastCommittedURL();
  if (!entry || entry->GetPageType() != content::PAGE_TYPE_NORMAL || !frame ||
      !frame->IsActive() || !frame->IsRenderFrameLive() ||
      frame->IsSandboxed(network::mojom::WebSandboxFlags::kScripts) ||
      !url.SchemeIs(url::kHttpsScheme) || url.has_username() ||
      url.has_password() || frame->GetLastCommittedOrigin().opaque() ||
      frame->GetLastCommittedOrigin() != url::Origin::Create(url) ||
      chrome_security_state::GetSecurityLevel(&page) !=
          security_state::SECURE ||
      !page.GetOrCreateWebPreferences().javascript_enabled)
    return {};
  auto* extensions = extensions::ExtensionsClient::Get();
  auto* settings = HostContentSettingsMapFactory::GetForProfile(
      Profile::FromBrowserContext(page.GetBrowserContext()));
  if (!extensions || !extensions->IsScriptableURL(url, nullptr) || !settings ||
      settings->GetContentSetting(url, url, ContentSettingsType::JAVASCRIPT) !=
          CONTENT_SETTING_ALLOW)
    return {};
  return frame->GetLastCommittedOrigin().Serialize();
}

inline bool Run(content::WebContents& page,
                content::WeakDocumentPtr document,
                const std::string& origin,
                const std::u16string& code,
                bool repeatable = false) {
  auto* frame = document.AsRenderFrameHostIfValid();
  if (!frame || frame != page.GetPrimaryMainFrame() || origin.empty() ||
      code.empty() || Origin(page) != origin)
    return false;
  // Repeated Run actions share this document's isolated world. Give each
  // invocation fresh lexical bindings without changing legacy load scripts.
  frame->ExecuteJavaScriptInIsolatedWorld(
      repeatable ? u"(() => {\n" + code + u"\n})();" : code,
      base::NullCallback(), kWorld);
  return true;
}

}  // namespace aven::site_script

#endif

#include "aven_embedder/navigation_privacy.h"

#include <array>
#include <string_view>
#include <utility>

#include "content/public/browser/navigation_controller.h"
#include "content/public/browser/navigation_handle.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/web_contents.h"
#include "services/network/public/cpp/resource_request.h"
#include "third_party/blink/public/common/loader/url_loader_throttle.h"
#include "ui/base/page_transition_types.h"

extern "C" size_t aven_adblock_navigation(const char*,
                                          const char*,
                                          const char*,
                                          bool,
                                          bool,
                                          bool,
                                          uint8_t*,
                                          size_t);

extern "C" bool aven_should_upgrade(const char*);

namespace aven {
namespace {

// Change the initial request through Chromium's own internal redirect path.
// The destination goes through normal redirect, referrer and profile checks.
class ProtectedLinkThrottle final : public blink::URLLoaderThrottle {
 public:
  ProtectedLinkThrottle(const GURL& original, const GURL& target)
      : original_(original), target_(target) {}

  void WillStartRequest(network::ResourceRequest* request, bool*) override;

 private:
  GURL original_;
  GURL target_;
};

void ProtectedLinkThrottle::WillStartRequest(network::ResourceRequest* request,
                                             bool*) {
  if (request->url == original_ && request->method == "GET" &&
      request->is_outermost_main_frame && !request->request_body) {
    request->url = target_;
  }
}

}  // namespace

NavigationPrivacy::NavigationPrivacy() = default;
NavigationPrivacy::~NavigationPrivacy() = default;

void NavigationPrivacy::Start(content::NavigationHandle& handle) {
  if (handle.IsInPrimaryMainFrame()) {
    latest_ = handle.GetNavigationId();
    retry_.reset();
  }
}

void NavigationPrivacy::Prepare(content::NavigationHandle& handle,
                                Allowed allowed) {
  if (!handle.IsInPrimaryMainFrame() || handle.IsSameDocument() ||
      !handle.IsRendererInitiated() || !handle.HasUserGesture() ||
      handle.IsFormSubmission() || handle.WasStartedFromContextMenu() ||
      handle.IsHistory() || handle.WasServerRedirect() ||
      handle.GetReloadType() != content::ReloadType::NONE ||
      !ui::PageTransitionCoreTypeIs(handle.GetPageTransition(),
                                    ui::PAGE_TRANSITION_LINK) ||
      !handle.GetInitiatorFrameToken() || !handle.GetInitiatorOrigin() ||
      !allowed(handle.GetURL())) {
    return;
  }
  auto* frame = content::RenderFrameHost::FromFrameToken(
      {handle.GetInitiatorProcessId(), *handle.GetInitiatorFrameToken()});
  if (!frame || !frame->IsInPrimaryMainFrame() ||
      !frame->GetLastCommittedOrigin().IsSameOriginWith(
          *handle.GetInitiatorOrigin()))
    return;
  const GURL& source = frame->GetLastCommittedURL();
  const GURL& original = handle.GetURL();
  if (!allowed(source))
    return;
  std::array<uint8_t, 8192> bytes;
  const size_t n =
      aven_adblock_navigation(source.spec().c_str(), original.spec().c_str(),
                              handle.GetRequestMethod().c_str(), true, true,
                              true, bytes.data(), bytes.size());
  if (n == 0 || n > bytes.size())
    return;
  const std::string_view text(reinterpret_cast<const char*>(bytes.data()), n);
  GURL target(text);
  if (!target.is_valid() || !target.SchemeIsHTTPOrHTTPS() ||
      target.spec() != text || target == original || !allowed(target))
    return;
  pending_.try_emplace(handle.GetNavigationId(), Link{original, target});
}

std::unique_ptr<blink::URLLoaderThrottle>
NavigationPrivacy::CreateThrottle(int64_t id, const GURL& url, bool upgrade) {
  const auto entry = pending_.find(id);
  const bool cleaned = entry != pending_.end() && entry->second.original == url;
  GURL target = cleaned ? entry->second.target : url;
  // A single internal redirect combines link cleaning and the scheme change.
  // Never transfer an exception to a different destination.
  if (upgrade && url.host() == target.host() && target.SchemeIs("http") &&
      aven_should_upgrade(target.spec().c_str())) {
    GURL::Replacements replacements;
    replacements.SetSchemeStr("https");
    target = target.ReplaceComponents(replacements);
    if (cleaned)
      entry->second.target = target;
  }
  if (target == url || !target.is_valid())
    return nullptr;
  return std::make_unique<ProtectedLinkThrottle>(url, target);
}

std::vector<GURL> NavigationPrivacy::Finish(content::NavigationHandle& handle) {
  if (!handle.IsInPrimaryMainFrame())
    return {};
  auto chain = handle.GetRedirectChain();
  if (handle.HasCommitted())
    retry_.reset();
  auto node = pending_.extract(handle.GetNavigationId());
  if (node.empty())
    return chain;
  auto& link = node.mapped();
  if (chain.size() < 2 || chain[0] != link.original || chain[1] != link.target)
    return chain;
  chain.erase(chain.begin());
  if (handle.GetNavigationId() == latest_ && handle.HasCommitted() &&
      !handle.IsErrorPage() && chain.size() == 1 &&
      handle.GetURL() == link.target) {
    retry_ = std::move(link);
  }
  return chain;
}

bool NavigationPrivacy::Available(content::WebContents& contents) const {
  return retry_ && !contents.IsLoading() &&
         !contents.GetController().GetPendingEntry() &&
         contents.GetLastCommittedURL() == retry_->target;
}

std::string NavigationPrivacy::Host() const {
  return retry_ ? std::string(retry_->original.host()) : std::string();
}

bool NavigationPrivacy::OpenOriginal(content::WebContents& contents) {
  if (!Available(contents))
    return false;
  auto link = std::exchange(retry_, std::nullopt);
  content::NavigationController::LoadURLParams params(link->original);
  // Use the same opaque initiator as a web link opened by the host. This
  // explicit action isn't a new renderer click and cannot arm itself again.
  params.initiator_origin = url::Origin();
  return !!contents.GetController().LoadURLWithParams(params);
}

}  // namespace aven

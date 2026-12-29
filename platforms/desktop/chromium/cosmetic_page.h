#ifndef AVEN_DESKTOP_COSMETIC_PAGE_H_
#define AVEN_DESKTOP_COSMETIC_PAGE_H_

#include <cstddef>
#include <cstdint>
#include <memory>
#include <string>

#include "base/callback_list.h"
#include "base/functional/bind.h"
#include "base/no_destructor.h"
#include "content/public/browser/navigation_handle.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/web_contents.h"
#include "content/public/browser/web_contents_observer.h"
#include "content/public/browser/web_contents_user_data.h"
#include "mojo/public/cpp/bindings/associated_remote.h"
#include "third_party/blink/public/common/associated_interfaces/associated_interface_provider.h"
#include "url/gurl.h"
#include "url/origin.h"

namespace aven::cosmetic {

using Stylesheet = void (*)(const char*,
                            const char*,
                            bool,
                            bool,
                            bool,
                            void*,
                            void (*)(void*, const uint8_t*, size_t));

struct Policy {
  Stylesheet stylesheet;
  bool ads;
  bool trackers;
};

// Owned by the same WebContents as the network policy. The platform supplies
// its associated interface and the effective policy for the top-level host.
template <typename Interface>
class Page final : public content::WebContentsObserver,
                   public content::WebContentsUserData<Page<Interface>> {
 public:
  static constexpr int kUserDataKey = 0;
  using Resolve = Policy (*)(const GURL&);

  Page(content::WebContents* contents, Resolve resolve)
      : WebContentsObserver(contents),
        content::WebContentsUserData<Page<Interface>>(*contents),
        resolve_(resolve),
        subscription_(Changes().Add(
            base::BindRepeating(&Page::Refresh, base::Unretained(this)))) {
    Refresh();
  }

  static void PolicyChanged() { Changes().Notify(); }

 private:
  static base::RepeatingClosureList& Changes() {
    static base::NoDestructor<base::RepeatingClosureList> changes;
    return *changes;
  }

  void Send(content::RenderFrameHost* frame,
            const GURL& url,
            const GURL& top,
            bool eligible,
            bool next) {
    if (!frame->IsRenderFrameLive())
      return;
    std::string css;
    if (eligible && url.SchemeIsHTTPOrHTTPS() && top.SchemeIsHTTPOrHTTPS()) {
      const Policy policy = resolve_(top);
      if (policy.stylesheet && (policy.ads || policy.trackers)) {
        policy.stylesheet(
            url.spec().c_str(), top.spec().c_str(),
            frame->GetParent() != nullptr, policy.ads, policy.trackers, &css,
            [](void* context, const uint8_t* bytes, size_t length) {
              static_cast<std::string*>(context)->assign(
                  reinterpret_cast<const char*>(bytes), length);
            });
      }
    }
    mojo::AssociatedRemote<Interface> remote;
    frame->GetRemoteAssociatedInterfaces()->GetInterface(&remote);
    remote->SetCosmeticStyle(
        next ? std::string() : frame->GetDocumentToken().ToString(), url.spec(),
        css);
  }

  void ReadyToCommitNavigation(content::NavigationHandle* handle) override {
    if (handle->IsSameDocument() || handle->IsPageActivation())
      return;
    auto* parent = handle->GetParentFrame();
    auto* main = web_contents()->GetPrimaryMainFrame();
    if (!handle->IsInPrimaryMainFrame() &&
        (!parent || parent->GetMainFrame() != main))
      return;
    const auto& url = handle->GetURL();
    // Failed navigations and sandboxed documents commit opaque origins.
    const auto origin = handle->GetOriginToCommit();
    const bool eligible =
        origin && !origin->opaque() &&
        (!parent || origin->IsSameOriginWith(main->GetLastCommittedOrigin()));
    // An associated message precedes commit on this frame. Never ask a
    // speculative RenderFrameHost for the previous document's token.
    Send(handle->GetRenderFrameHost(), url,
         parent ? main->GetLastCommittedURL() : url, eligible, true);
    handle->SetUserData(&kUserDataKey, std::make_unique<Staged>(generation_));
  }

  struct Staged final : base::SupportsUserData::Data {
    explicit Staged(uint64_t value) : generation(value) {}
    uint64_t generation;
  };

  void DidFinishNavigation(content::NavigationHandle* handle) override {
    if (!handle->HasCommitted())
      return;
    if (handle->IsPageActivation()) {
      Refresh();
      return;
    }
    const auto* staged =
        static_cast<Staged*>(handle->GetUserData(&kUserDataKey));
    if (!staged || staged->generation != generation_)
      Update(handle->GetRenderFrameHost());
  }

  void Update(content::RenderFrameHost* frame) {
    auto* main = web_contents()->GetPrimaryMainFrame();
    if (!frame->IsActive() || frame->GetMainFrame() != main)
      return;
    const auto& origin = frame->GetLastCommittedOrigin();
    Send(frame, frame->GetLastCommittedURL(), main->GetLastCommittedURL(),
         !frame->IsErrorDocument() && !origin.opaque() &&
             origin.IsSameOriginWith(main->GetLastCommittedOrigin()),
         false);
  }

  void Refresh() {
    ++generation_;
    if (web_contents()) {
      web_contents()->GetPrimaryMainFrame()->ForEachRenderFrameHost(
          [this](content::RenderFrameHost* frame) { Update(frame); });
    }
  }

  const Resolve resolve_;
  uint64_t generation_ = 0;
  base::CallbackListSubscription subscription_;
};

}  // namespace aven::cosmetic
#endif

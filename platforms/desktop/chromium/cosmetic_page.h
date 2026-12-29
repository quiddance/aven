#ifndef AVEN_DESKTOP_COSMETIC_PAGE_H_
#define AVEN_DESKTOP_COSMETIC_PAGE_H_

#include <cstddef>
#include <cstdint>
#include <memory>
#include <optional>
#include <string>
#include <utility>
#include <vector>

#include "base/callback_list.h"
#include "base/functional/bind.h"
#include "base/no_destructor.h"
#include "base/timer/timer.h"
#include "content/public/browser/navigation_controller.h"
#include "content/public/browser/navigation_entry.h"
#include "content/public/browser/navigation_handle.h"
#include "content/public/browser/page.h"
#include "content/public/browser/reload_type.h"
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
  bool can_pause_ads = true;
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

  bool revealed() const { return revealed_; }
  bool ads_paused() const { return ads_paused_; }

  bool CanReveal() const {
    const auto policy = resolve_(web_contents()->GetLastCommittedURL());
    return policy.stylesheet &&
           ((policy.ads && !ads_paused_) || policy.trackers);
  }

  bool Reveal(bool show) {
    if (show && !CanReveal())
      return false;
    revealed_ = show;
    Refresh();
    return true;
  }

  bool CanReloadOnce() const {
    auto* contents = web_contents();
    const auto& url = contents->GetLastCommittedURL();
    auto& controller = contents->GetController();
    auto* entry = controller.GetLastCommittedEntry();
    const auto policy = resolve_(url);
    return safe_get_ && !ads_paused_ && !contents->IsLoading() &&
           !controller.GetPendingEntry() && entry && !entry->GetHasPostData() &&
           entry->GetURL() == url && url.SchemeIsHTTPOrHTTPS() &&
           !url.has_username() && !url.has_password() && policy.ads &&
           policy.trackers && policy.can_pause_ads;
  }

  bool ReloadOnce() {
    if (!CanReloadOnce())
      return false;
    // Arm only the synchronous start of this exact browser reload. Never
    // carry an exception over to an unrelated navigation after cancellation.
    auto alive = weak_.GetWeakPtr();
    arming_ = true;
    web_contents()->GetController().Reload(content::ReloadType::NORMAL, true);
    if (!alive)
      return false;
    arming_ = false;
    return reload_id_.has_value();
  }

  bool AppliesTo(content::NavigationHandle* handle) const {
    if (!reload_id_ || *reload_id_ != handle->GetNavigationId() ||
        handle->GetRedirectChain().size() != 1 || handle->IsPost() ||
        handle->IsErrorPage())
      return false;
    const auto policy = resolve_(handle->GetURL());
    return policy.ads && policy.trackers && policy.can_pause_ads;
  }

  // Sample only on an explicit detail request. Keep the receivers here so
  // navigation, style changes and timeouts invalidate every outstanding reply.
  void Count(base::OnceCallback<void(int)> reply) {
    if (reply_) {
      std::move(reply).Run(-1);
      return;
    }
    reply_ = std::move(reply);
    total_ = 0;
    constexpr size_t kMaxFrames = 16;
    std::vector<content::RenderFrameHost*> frames;
    auto* main = web_contents()->GetPrimaryMainFrame();
    main->ForEachRenderFrameHost([&](content::RenderFrameHost* frame) {
      if (frames.size() > kMaxFrames || !frame->IsRenderFrameLive() ||
          !frame->IsActive() || frame->GetMainFrame() != main ||
          frame->IsErrorDocument() ||
          !frame->GetLastCommittedURL().SchemeIsHTTPOrHTTPS() ||
          !frame->GetLastCommittedOrigin().IsSameOriginWith(
              main->GetLastCommittedOrigin()))
        return;
      frames.push_back(frame);
    });
    if (frames.empty() || frames.size() > kMaxFrames) {
      FinishCount(-1);
      return;
    }
    pending_ = frames.size();
    for (auto* frame : frames) {
      auto& remote = remotes_.emplace_back();
      frame->GetRemoteAssociatedInterfaces()->GetInterface(&remote);
      remote->CountCosmeticMatches(
          frame->GetDocumentToken().ToString(),
          base::BindOnce(&Page::Counted, weak_.GetWeakPtr()));
    }
    timeout_.Start(FROM_HERE, base::Seconds(1),
                   base::BindOnce(&Page::FinishCount, weak_.GetWeakPtr(), -1));
  }

 private:
  void Counted(int count) {
    if (count < 0 || count > 50000) {
      FinishCount(-1);
      return;
    }
    total_ += count;
    if (--pending_ == 0)
      FinishCount(total_);
  }

  void FinishCount(int result) {
    timeout_.Stop();
    remotes_.clear();
    if (reply_)
      std::move(reply_).Run(result);
  }

  void DidStartNavigation(content::NavigationHandle* handle) override {
    if (!handle->IsInPrimaryMainFrame() || handle->IsSameDocument())
      return;
    reload_id_.reset();
    if (std::exchange(arming_, false) && !handle->IsRendererInitiated() &&
        handle->GetReloadType() == content::ReloadType::NORMAL &&
        handle->GetRequestMethod() == "GET" && !handle->IsFormSubmission() &&
        handle->GetURL() == web_contents()->GetLastCommittedURL())
      reload_id_ = handle->GetNavigationId();
  }

  static base::RepeatingClosureList& Changes() {
    static base::NoDestructor<base::RepeatingClosureList> changes;
    return *changes;
  }

  void Send(content::RenderFrameHost* frame,
            const GURL& url,
            const GURL& top,
            bool eligible,
            bool next,
            bool paused,
            bool reveal) {
    if (!frame->IsRenderFrameLive())
      return;
    std::string css;
    if (eligible && !reveal && url.SchemeIsHTTPOrHTTPS() &&
        top.SchemeIsHTTPOrHTTPS()) {
      Policy policy = resolve_(top);
      policy.ads &= !paused;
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
         parent ? main->GetLastCommittedURL() : url, eligible, true,
         parent ? ads_paused_ : AppliesTo(handle), parent && revealed_);
    handle->SetUserData(&kUserDataKey, std::make_unique<Staged>(generation_));
  }

  struct Staged final : base::SupportsUserData::Data {
    explicit Staged(uint64_t value) : generation(value) {}
    uint64_t generation;
  };

  void DidFinishNavigation(content::NavigationHandle* handle) override {
    if (handle->IsInPrimaryMainFrame() && !handle->IsSameDocument()) {
      if (handle->HasCommitted()) {
        revealed_ = false;
        ads_paused_ = AppliesTo(handle);
        safe_get_ = !handle->IsErrorPage() && !handle->IsFormSubmission() &&
                    !handle->IsPageActivation() &&
                    handle->GetRequestMethod() == "GET";
      }
      if (reload_id_ == handle->GetNavigationId())
        reload_id_.reset();
    }
    if (!handle->HasCommitted())
      return;
    FinishCount(-1);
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
         false, ads_paused_, revealed_);
  }

  void Refresh() {
    FinishCount(-1);
    ++generation_;
    if (web_contents()) {
      web_contents()->GetPrimaryMainFrame()->ForEachRenderFrameHost(
          [this](content::RenderFrameHost* frame) { Update(frame); });
    }
  }

  const Resolve resolve_;
  uint64_t generation_ = 0;
  base::CallbackListSubscription subscription_;
  bool revealed_ = false;
  bool ads_paused_ = false;
  bool safe_get_ = false;
  bool arming_ = false;
  std::optional<int64_t> reload_id_;
  std::vector<mojo::AssociatedRemote<Interface>> remotes_;
  base::OnceCallback<void(int)> reply_;
  base::OneShotTimer timeout_;
  int total_ = 0;
  size_t pending_ = 0;
  base::WeakPtrFactory<Page> weak_{this};
};

}  // namespace aven::cosmetic
#endif

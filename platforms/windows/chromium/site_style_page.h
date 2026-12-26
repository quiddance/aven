#ifndef AVEN_WINDOWS_SITE_STYLE_PAGE_H_
#define AVEN_WINDOWS_SITE_STYLE_PAGE_H_

#include "aven_desktop/site_style.mojom.h"
#include "aven_desktop/site_styles.h"
#include "base/functional/callback_helpers.h"
#include "chrome/browser/profiles/profile.h"
#include "content/public/browser/navigation_controller.h"
#include "content/public/browser/navigation_entry.h"
#include "content/public/browser/navigation_handle.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/render_widget_host_view.h"
#include "content/public/browser/web_contents.h"
#include "content/public/browser/web_contents_observer.h"
#include "content/public/browser/web_contents_user_data.h"
#include "mojo/public/cpp/bindings/associated_remote.h"
#include "third_party/blink/public/common/associated_interfaces/associated_interface_provider.h"
#include "third_party/skia/include/core/SkColor.h"

namespace aven {

// Attached only to ordinary regular tabs or a regular Glance. Auxiliary Quick
// View/hover pages get no observer until successful normal-tab promotion.
class SiteStylePage final : public content::WebContentsObserver,
                            public content::WebContentsUserData<SiteStylePage> {
 public:
  ~SiteStylePage() override;
  void Configure(base::WeakPtr<WindowsSiteStyles> styles,
                 base::RepeatingCallback<bool()> accessible,
                 base::RepeatingClosure backdrop_changed) {
    subscription_ = {};
    styles_ = std::move(styles);
    accessible_ = std::move(accessible);
    backdrop_changed_ = std::move(backdrop_changed);
    if (styles_)
      subscription_ = styles_->Subscribe(
          base::BindRepeating(&SiteStylePage::Refresh, weak_.GetWeakPtr()));
    Refresh();
    // TabState installs its navigation user data after construction. Retained
    // auxiliary-page promotion needs a second admission after that publication.
    base::SequencedTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, base::BindOnce(&SiteStylePage::Refresh, weak_.GetWeakPtr()));
  }
  bool transparent() const { return transparent_; }
  void SetBackdropChanged(base::RepeatingClosure changed) {
    backdrop_changed_ = std::move(changed);
    if (backdrop_changed_)
      backdrop_changed_.Run();
  }
  // Only the currently committed document gets the temporary sheet. The
  // pending navigation path always uses the saved rules, including redirects.
  base::ScopedClosureRunner Preview(WindowsSiteStyles::CSS css,
                                    base::RepeatingCallback<bool()> current) {
    if (!web_contents() || pending_ || !accessible_ || !accessible_.Run() ||
        web_contents()->GetController().GetPendingEntry())
      return {};
    auto* frame = web_contents()->GetPrimaryMainFrame();
    if (!frame || !frame->IsRenderFrameLive() || frame->IsErrorDocument())
      return {};
    const auto id = ++preview_id_;
    previewing_ = true;
    guard_.Start(FROM_HERE, base::Milliseconds(150),
                 base::BindRepeating(
                     [](base::WeakPtr<SiteStylePage> page,
                        base::RepeatingCallback<bool()> current) {
                       if (page && !current.Run() && page)
                         page->Refresh();
                     },
                     weak_.GetWeakPtr(), std::move(current)));
    auto stop = base::ScopedClosureRunner(base::BindOnce(
        [](base::WeakPtr<SiteStylePage> self, uint64_t id) {
          if (self && self->previewing_ && self->preview_id_ == id)
            self->Refresh();
        },
        weak_.GetWeakPtr(), id));
    mojo::AssociatedRemote<windows::mojom::SiteStyle> remote;
    frame->GetRemoteAssociatedInterfaces()->GetInterface(&remote);
    remote->SetStyle(css.text, false);
    Background(frame, css);
    return stop;
  }
  bool previewing() const { return previewing_; }
  uint64_t active_preview() const { return previewing_ ? preview_id_ : 0; }
  void Refresh() {
    previewing_ = false;
    guard_.Stop();
    if (!web_contents())
      return;
    Apply(web_contents()->GetPrimaryMainFrame(),
          web_contents()->GetLastCommittedURL(), false);
    if (pending_) {
      auto* frame = content::RenderFrameHost::FromID(pending_->frame);
      if (frame &&
          content::WebContents::FromRenderFrameHost(frame) == web_contents())
        Apply(frame, pending_->url, pending_->next_document,
              pending_->error_page);
    } else if (auto* entry =
                   web_contents()->GetController().GetPendingEntry()) {
      Background(web_contents()->GetPrimaryMainFrame(),
                 Resolve(entry->GetURL()));
    }
  }

 private:
  friend class content::WebContentsUserData<SiteStylePage>;
  explicit SiteStylePage(content::WebContents* page);
  WindowsSiteStyles::CSS Resolve(const GURL& url) const {
    auto* profile =
        Profile::FromBrowserContext(web_contents()->GetBrowserContext());
    if (!styles_ || !accessible_ || !accessible_.Run() || !profile ||
        !profile->IsRegularProfile() || profile->IsOffTheRecord())
      return {};
    return styles_->Resolve(url, false);
  }
  void Background(content::RenderFrameHost* frame,
                  const WindowsSiteStyles::CSS& css) {
    web_contents()->SetPageBaseBackgroundColor(
        css.transparent ? std::make_optional(SK_ColorTRANSPARENT)
                        : std::nullopt);
    if (frame && frame->GetView())
      frame->GetView()->SetBackgroundColor(css.transparent ? SK_ColorTRANSPARENT
                                                           : SK_ColorWHITE);
    if (transparent_ != css.transparent) {
      transparent_ = css.transparent;
      if (backdrop_changed_)
        backdrop_changed_.Run();
    }
  }
  void Apply(content::RenderFrameHost* frame,
             const GURL& url,
             bool next,
             bool error_page = false) {
    const auto css = error_page || (!next && frame && frame->IsErrorDocument())
                         ? WindowsSiteStyles::CSS{}
                         : Resolve(url);
    Background(frame, css);
    if (!frame || !frame->IsRenderFrameLive())
      return;
    // Associated ordering delivers the next-document CSS before commit. The
    // renderer clears its own sheet for every new unsupported document.
    mojo::AssociatedRemote<windows::mojom::SiteStyle> remote;
    frame->GetRemoteAssociatedInterfaces()->GetInterface(&remote);
    remote->SetStyle(css.text, next);
  }
  void DidStartNavigation(content::NavigationHandle* navigation) override;
  void DidRedirectNavigation(content::NavigationHandle* navigation) override;
  void ReadyToCommitNavigation(content::NavigationHandle* navigation) override;
  void DidFinishNavigation(content::NavigationHandle* navigation) override;
  void RenderViewReady() override;
  struct Pending {
    int64_t id;
    content::GlobalRenderFrameHostId frame;
    GURL url;
    bool next_document, error_page;
  };
  void OnVisibilityChanged(content::Visibility visibility) override;
  base::RepeatingTimer guard_;
  bool previewing_ = false;
  uint64_t preview_id_ = 0;
  bool transparent_ = false;
  std::optional<Pending> pending_;
  base::WeakPtr<WindowsSiteStyles> styles_;
  base::RepeatingCallback<bool()> accessible_;
  base::RepeatingClosure backdrop_changed_;
  base::CallbackListSubscription subscription_;
  base::WeakPtrFactory<SiteStylePage> weak_{this};
  WEB_CONTENTS_USER_DATA_KEY_DECL();
};

inline void SiteStylePage::OnVisibilityChanged(content::Visibility visibility) {
  if (visibility == content::Visibility::HIDDEN && previewing_)
    Refresh();
}

inline SiteStylePage::~SiteStylePage() = default;

inline SiteStylePage::SiteStylePage(content::WebContents* page)
      : WebContentsObserver(page),
        content::WebContentsUserData<SiteStylePage>(*page) {}

inline void SiteStylePage::DidStartNavigation(content::NavigationHandle* navigation) {
  if (navigation->IsInPrimaryMainFrame() && previewing_)
    Refresh();
  if (navigation->IsInPrimaryMainFrame() && !navigation->IsSameDocument()) {
    pending_.reset();
    Background(web_contents()->GetPrimaryMainFrame(),
               Resolve(navigation->GetURL()));
  }
}

inline void SiteStylePage::DidRedirectNavigation(content::NavigationHandle* navigation) {
    if (navigation->IsInPrimaryMainFrame())
      Background(web_contents()->GetPrimaryMainFrame(),
                 Resolve(navigation->GetURL()));
  }

inline void SiteStylePage::ReadyToCommitNavigation(content::NavigationHandle* navigation) {
    if (!navigation->IsInPrimaryMainFrame())
      return;
    auto* frame = navigation->GetRenderFrameHost();
    pending_ = Pending{navigation->GetNavigationId(), frame->GetGlobalId(),
                       navigation->GetURL(), !navigation->IsPageActivation(),
                       navigation->IsErrorPage()};
    Apply(frame, navigation->GetURL(), pending_->next_document,
          pending_->error_page);
  }

inline void SiteStylePage::DidFinishNavigation(content::NavigationHandle* navigation) {
    if (!navigation->IsInPrimaryMainFrame())
      return;
    if (pending_ && pending_->id == navigation->GetNavigationId())
      pending_.reset();
    Refresh();
  }

inline void SiteStylePage::RenderViewReady() { Refresh(); }

}  // namespace aven

#endif

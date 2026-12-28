#ifndef AVEN_DESKTOP_CHROMIUM_CONTENT_FULLSCREEN_H_
#define AVEN_DESKTOP_CHROMIUM_CONTENT_FULLSCREEN_H_

#include <string>
#include <utility>

#include "base/functional/callback.h"
#include "base/memory/raw_ptr.h"
#include "base/memory/weak_ptr.h"
#include "chrome/browser/picture_in_picture/picture_in_picture_window_manager.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/render_widget_host.h"
#include "content/public/browser/visibility.h"
#include "content/public/browser/weak_document_ptr.h"
#include "content/public/browser/web_contents.h"
#include "content/public/browser/web_contents_delegate.h"
#include "content/public/browser/web_contents_observer.h"

namespace aven {

// A delegate may own several tabs. Only one live primary document owns the
// content presentation. A browser window's own fullscreen mode is independent.
class ContentFullscreen final : private content::WebContentsObserver {
 public:
  ContentFullscreen();
  ~ContentFullscreen() override;

  using UpdateOrigin = base::RepeatingCallback<void(const std::string&)>;

  content::WebContents* page() const { return web_contents(); }
  bool active() const { return page() != nullptr; }
  const std::string& origin() const { return origin_; }

  // Invalidated before restoring native UI, even if the same page re-enters.
  base::WeakPtr<ContentFullscreen> session() { return weak_.GetWeakPtr(); }

  bool Owns(const content::WebContents* source) const {
    return source && source == page() && page()->GetDelegate() == delegate_ &&
           document_.AsRenderFrameHostIfValid() &&
           document_.AsRenderFrameHostIfValid() ==
               source->GetPrimaryMainFrame();
  }

  // Chromium checks transient activation and permissions policy. The native
  // host supplies its current selection, focus, visibility and access checks.
  bool CanEnter(content::RenderFrameHost* frame,
                content::WebContentsDelegate* delegate,
                bool eligible) const {
    if (!eligible || !delegate || !frame || !frame->IsActive() ||
        !frame->IsRenderFrameLive() || frame->IsErrorDocument())
      return false;
    auto* source = content::WebContents::FromRenderFrameHost(frame);
    return source && source->GetDelegate() == delegate &&
           !source->IsBeingDestroyed() && !source->IsCrashed() &&
           source->GetVisibility() == content::Visibility::VISIBLE &&
           source->ContainsOrIsFocusedWebContents() &&
           frame->GetMainFrame() == source->GetPrimaryMainFrame() &&
           (!active() || (restore_ && Owns(source)));
  }

  // Activation between Chromium's grant and the delegate callback can revoke
  // native eligibility. Complete this grant without presenting or disturbing
  // a session that took its place.
  void RejectGranted(const content::WeakDocumentPtr& request,
                     content::WebContentsDelegate* delegate) {
    auto* frame = request.AsRenderFrameHostIfValid();
    if (active() || !delegate || !frame || !frame->IsActive() ||
        !frame->IsRenderFrameLive())
      return;
    auto* source = content::WebContents::FromRenderFrameHost(frame);
    if (!source || source->GetDelegate() != delegate ||
        source->IsBeingDestroyed() || source->IsCrashed() ||
        frame->GetMainFrame() != source->GetPrimaryMainFrame())
      return;
    const auto weak = session();
    RecordGrant(source, delegate);
    if (weak)
      Exit();
  }

  // Called only after Chromium has granted a request. Recheck eligibility
  // after native callbacks, and settle any interrupted presentation here.
  bool Begin(content::RenderFrameHost* frame,
             content::WebContentsDelegate* delegate,
             bool eligible,
             UpdateOrigin update,
             base::OnceClosure restore) {
    if (!CanEnter(frame, delegate, eligible) || !update || !restore) {
      if (frame)
        RejectGranted(frame->GetWeakDocumentPtr(), delegate);
      return false;
    }
    if (active())
      return true;
    auto* source = content::WebContents::FromRenderFrameHost(frame);
    origin_ = frame->GetLastCommittedOrigin().Serialize();
    update_ = std::move(update);
    restore_ = std::move(restore);

    const auto weak = session();
    const auto request = frame->GetWeakDocumentPtr();
    RecordGrant(source, delegate);
    if (!weak)
      return false;
    if (!CanEnter(request.AsRenderFrameHostIfValid(), delegate, eligible)) {
      Exit();
      return false;
    }

    // PiP closure can synchronously change the document or retire the host.
    auto* manager = PictureInPictureWindowManager::GetInstance();
    if (manager->GetWebContents() == source) {
      manager->ExitPictureInPicture();
      if (!weak)
        return false;
      if (manager->GetWebContents() == source ||
          !CanEnter(request.AsRenderFrameHostIfValid(), delegate, eligible)) {
        Exit();
        return false;
      }
    }
    return true;
  }

  // Moving a live view between windows can synchronously report HIDDEN
  // while the view has no window. Restoring it inside that notification
  // reenters Chromium's visibility bookkeeping. Check the final attachment
  // instead. Explicit exit, lock and document loss can still end the session.
  template <typename Present>
  void MoveToFullscreen(Present present) {
    if (!active() || moving_)
      return;
    const auto weak = session();
    moving_ = true;
    const bool presented = present();
    if (!weak)
      return;
    moving_ = false;
    if (!presented || page()->GetVisibility() == content::Visibility::HIDDEN)
      Exit();
  }

  // The browser-owned exit uses Chromium's path to release pointer lock and
  // synchronize visual properties even when the window was already fullscreen.
  bool Exit() {
    auto* source = page();
    if (!source)
      return false;
    if (Owns(source) && !source->IsBeingDestroyed() && !source->IsCrashed())
      source->ExitFullscreen(false);
    else
      End(source);
    return true;
  }

  // Clear ownership before restoring native views. Restoration can
  // synchronously resize, focus or close a window and may even start a new
  // presentation.
  void End(content::WebContents* source) {
    if (!source || source != page())
      return;
    weak_.InvalidateWeakPtrs();
    moving_ = false;
    Observe(nullptr);
    delegate_ = nullptr;
    document_ = {};
    origin_.clear();
    update_.Reset();
    if (restore_) {
      auto restore = std::move(restore_);
      std::move(restore).Run();
    }
  }

 private:
  // Record Chromium's grant before PiP closure or native presentation can
  // synchronously exit. Even when a visual-properties ack is pending, Chromium
  // records the grant count so a coalesced exit rejects the DOM request.
  void RecordGrant(content::WebContents* source,
                   content::WebContentsDelegate* delegate) {
    Observe(source);
    delegate_ = delegate;
    auto* primary = source->GetPrimaryMainFrame();
    document_ = primary->GetWeakDocumentPtr();
    primary->GetRenderWidgetHost()->SynchronizeVisualProperties();
  }

  void DidAcquireFullscreen(content::RenderFrameHost* frame) override;

  void OnVisibilityChanged(content::Visibility visibility) override;

  void PrimaryPageChanged(content::Page&) override;

  void PrimaryMainFrameRenderProcessGone(base::TerminationStatus) override;

  void WebContentsDestroyed() override;

  raw_ptr<content::WebContentsDelegate> delegate_ = nullptr;
  content::WeakDocumentPtr document_;
  std::string origin_;
  bool moving_ = false;
  UpdateOrigin update_;
  base::OnceClosure restore_;
  base::WeakPtrFactory<ContentFullscreen> weak_{this};
};

inline ContentFullscreen::ContentFullscreen() = default;
inline ContentFullscreen::~ContentFullscreen() = default;

inline void ContentFullscreen::DidAcquireFullscreen(
    content::RenderFrameHost* frame) {
  // Chromium identifies the deepest requesting frame, including a return
  // from an inner iframe to a still-fullscreen parent document.
  if (!update_ || !Owns(page()) || !frame || !frame->IsActive() ||
      frame->GetMainFrame() != page()->GetPrimaryMainFrame())
    return;
  const auto origin = frame->GetLastCommittedOrigin().Serialize();
  if (origin == origin_)
    return;
  origin_ = origin;
  auto update = update_;
  update.Run(origin);
}

inline void ContentFullscreen::OnVisibilityChanged(
    content::Visibility visibility) {
  if (!moving_ && visibility == content::Visibility::HIDDEN)
    Exit();
}

inline void ContentFullscreen::PrimaryPageChanged(content::Page&) {
  if (!Owns(page()))
    End(page());
}

inline void ContentFullscreen::PrimaryMainFrameRenderProcessGone(
    base::TerminationStatus) {
  End(page());
}

inline void ContentFullscreen::WebContentsDestroyed() {
  End(page());
}

}  // namespace aven

#endif  // AVEN_DESKTOP_CHROMIUM_CONTENT_FULLSCREEN_H_

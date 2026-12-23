#ifndef AVEN_WINDOWS_CHROMIUM_PINNED_SAVE_PAGE_H_
#define AVEN_WINDOWS_CHROMIUM_PINNED_SAVE_PAGE_H_

#include <windows.h>

#include <memory>

#include "aven_desktop/pinned_private_download_origin.h"
#include "base/supports_user_data.h"
#include "chrome/browser/profiles/profile.h"
#include "content/public/browser/navigation_controller.h"
#include "content/public/browser/navigation_entry.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/weak_document_ptr.h"
#include "content/public/browser/web_contents.h"
#include "content/public/browser/web_contents_delegate.h"
#include "content/public/browser/web_contents_observer.h"
#include "ui/aura/window.h"
#include "ui/aura/window_tree_host.h"
#include "url/gurl.h"

namespace aven {

// OnSavePage prepares the filename off-thread. Keep its originating document
// and WinUI host through preparation and the native dialog, even in a split.
class PinnedSavePage final : public base::SupportsUserData::Data,
                             private content::WebContentsObserver {
 public:
  using Allowed = bool (*)(content::WebContents&);

  static bool Start(content::WebContents& page, Allowed allowed) {
    auto* entry = page.GetController().GetLastCommittedEntry();
    auto* view = page.GetNativeView();
    if (!entry || !view || !view->GetHost() || !page.GetPrimaryMainFrame())
      return false;
    const HWND viewport = view->GetHost()->GetAcceleratedWidget();
    if (!viewport)
      return false;
    const auto* pending =
        static_cast<const PinnedSavePage*>(page.GetUserData(&kKey));
    if (pending && pending->web_contents())
      return false;
    auto request = std::unique_ptr<PinnedSavePage>(new PinnedSavePage(
        page, *entry, viewport, ::GetParent(viewport), allowed));
    if (!request->Owner(/*returning=*/false))
      return false;
    page.SetUserData(&kKey, std::move(request));
    page.OnSavePage();
    return true;
  }

  static std::unique_ptr<PinnedSavePage> Take(content::WebContents& page) {
    auto data = page.TakeUserData(&kKey);
    return std::unique_ptr<PinnedSavePage>(
        static_cast<PinnedSavePage*>(data.release()));
  }

  ~PinnedSavePage() override;

  HWND Owner(bool returning) const {
    auto* page = web_contents();
    auto* frame = document_.AsRenderFrameHostIfValid();
    if (!page || !frame || page->IsBeingDestroyed() || page->IsCrashed() ||
        frame != page->GetPrimaryMainFrame() || !frame->IsRenderFrameLive() ||
        frame->GetLastCommittedURL() != url_ || !page->GetDelegate() ||
        page->GetVisibility() == content::Visibility::HIDDEN)
      return nullptr;
    auto& navigation = page->GetController();
    auto* entry = navigation.GetLastCommittedEntry();
    auto* profile = Profile::FromBrowserContext(page->GetBrowserContext());
    if (!entry || entry != navigation.GetVisibleEntry() ||
        entry->GetUniqueID() != entry_id_ || entry->GetURL() != url_ ||
        navigation.NeedsReload() || !profile || profile->ShutdownStarted() ||
        !allowed_(*page))
      return nullptr;

    // The native dialog can keep its owner disabled and occluded until
    // Chromium finishes delivering FileSelected and calls EndRun.
    auto* view = page->GetNativeView();
    if (!view || !view->IsVisible() || !view->GetHost() ||
        view->GetHost()->GetAcceleratedWidget() != viewport_ || !owner_ ||
        ::GetParent(viewport_) != owner_ ||
        ::GetAncestor(viewport_, GA_ROOT) != owner_ ||
        ::GetWindowThreadProcessId(viewport_, nullptr) !=
            ::GetCurrentThreadId() ||
        ::GetWindowThreadProcessId(owner_, nullptr) != ::GetCurrentThreadId() ||
        !::IsWindowVisible(viewport_) || !::IsWindowEnabled(viewport_) ||
        !::IsWindowVisible(owner_) || ::IsIconic(owner_) ||
        (!returning &&
         (!::IsWindowEnabled(owner_) || ::GetForegroundWindow() != owner_ ||
          page->GetVisibility() != content::Visibility::VISIBLE)))
      return nullptr;
    if (profile->IsOffTheRecord()) {
      if (PinnedPrivateDownloadOwner(page, url_, returning) != viewport_)
        return nullptr;
    } else if (!page->GetDelegate()->IsContentsActive(page)) {
      return nullptr;
    }
    return web_contents() ? owner_ : nullptr;
  }

 private:
  PinnedSavePage(content::WebContents& page,
                 content::NavigationEntry& entry,
                 HWND viewport,
                 HWND owner,
                 Allowed allowed);

  void PrimaryPageChanged(content::Page&) override;

  inline static constexpr int kKey = 0;
  const content::WeakDocumentPtr document_;
  const int entry_id_;
  const GURL url_;
  const HWND viewport_;
  const HWND owner_;
  const Allowed allowed_;
};

inline PinnedSavePage::PinnedSavePage(content::WebContents& page,
                                      content::NavigationEntry& entry,
                                      HWND viewport,
                                      HWND owner,
                                      Allowed allowed)
    : WebContentsObserver(&page),
      document_(page.GetPrimaryMainFrame()->GetWeakDocumentPtr()),
      entry_id_(entry.GetUniqueID()),
      url_(entry.GetURL()),
      viewport_(viewport),
      owner_(owner),
      allowed_(allowed) {}

inline PinnedSavePage::~PinnedSavePage() = default;

inline void PinnedSavePage::PrimaryPageChanged(content::Page&) {
  // SavePackage also clears its page here. Do not keep a request alive
  // across a round trip through the back-forward cache.
  Observe(nullptr);
}

}  // namespace aven

#endif  // AVEN_WINDOWS_CHROMIUM_PINNED_SAVE_PAGE_H_

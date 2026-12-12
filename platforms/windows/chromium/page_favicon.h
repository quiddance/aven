#ifndef AVEN_WINDOWS_CHROMIUM_PAGE_FAVICON_H_
#define AVEN_WINDOWS_CHROMIUM_PAGE_FAVICON_H_

#include <stddef.h>
#include <stdint.h>

#include <algorithm>
#include <array>
#include <memory>
#include <utility>
#include <vector>

#include "base/check.h"
#include "base/functional/bind.h"
#include "base/location.h"
#include "base/memory/raw_ptr.h"
#include "base/memory/weak_ptr.h"
#include "base/task/single_thread_task_runner.h"
#include "components/favicon/content/content_favicon_driver.h"
#include "components/favicon/content/favicon_url_util.h"
#include "components/favicon/core/favicon_driver_observer.h"
#include "components/favicon/core/favicon_handler.h"
#include "components/favicon/core/favicon_url.h"
#include "content/public/browser/favicon_status.h"
#include "content/public/browser/navigation_controller.h"
#include "content/public/browser/navigation_entry.h"
#include "content/public/browser/navigation_handle.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/weak_document_ptr.h"
#include "content/public/browser/web_contents.h"
#include "content/public/browser/web_contents_observer.h"
#include "content/public/browser/web_contents_user_data.h"
#include "ui/gfx/image/image.h"

namespace aven {

// Chromium's tab driver keeps a 16-DIP image. Its existing download delegate
// also supplies bounded larger icons; saved regular bytes stay in Aven Core.
class PageFavicon final : public content::WebContentsObserver,
                          public content::WebContentsUserData<PageFavicon>,
                          public favicon::FaviconDriverObserver {
 public:
  ~PageFavicon() override;

  static std::vector<uint8_t> Encode(const gfx::Image& image) {
    if (image.IsEmpty() || image.Width() > 256 || image.Height() > 256)
      return {};
    const auto encoded = image.As1xPNGBytes();
    if (!encoded || encoded->size() > (1 << 20))
      return {};
    return {encoded->begin(), encoded->end()};
  }

  std::vector<uint8_t> image() const {
    return Current() ? image_ : std::vector<uint8_t>{};
  }

 private:
  friend class content::WebContentsUserData<PageFavicon>;

  struct Icon {
    std::unique_ptr<favicon::FaviconHandler> handler;
    std::vector<favicon::FaviconURL> candidates;
    GURL manifest;
    std::vector<uint8_t> image;
    int pixels = 0;
  };

  explicit PageFavicon(content::WebContents* page);

  bool CurrentDocument() const {
    auto* page = web_contents();
    const auto* entry =
        page ? page->GetController().GetLastCommittedEntry() : nullptr;
    return driver_ && page && !page->IsBeingDestroyed() && entry &&
           url_.is_valid() && url_.SchemeIsHTTPOrHTTPS() && url_.has_host() &&
           !url_.has_username() && !url_.has_password() &&
           entry->GetURL() == url_ && page->GetLastCommittedURL() == url_ &&
           document_.AsRenderFrameHostIfValid() &&
           document_.AsRenderFrameHostIfValid() == page->GetPrimaryMainFrame();
  }

  bool Current() const {
    return CurrentDocument() &&
           !web_contents()->GetController().GetPendingEntry();
  }

  void Clear() {
    for (auto& icon : icons_)
      icon = {};
    image_.clear();
    document_ = {};
    url_ = {};
  }

  void Stop() {
    weak_.InvalidateWeakPtrs();
    Clear();
    if (driver_)
      driver_->RemoveObserver(this);
    driver_ = nullptr;
  }

  void Start(bool same_document) {
    auto* page = web_contents();
    if (!driver_ || !page || page->IsBeingDestroyed())
      return;
    auto* entry = page->GetController().GetLastCommittedEntry();
    auto* frame = page->GetPrimaryMainFrame();
    if (!entry || !frame || frame->IsErrorDocument()) {
      Clear();
      return;
    }
    const auto url = page->GetLastCommittedURL();
    if (!same_document && document_.AsRenderFrameHostIfValid() == frame &&
        url_ == url && icons_[0].handler) {
      UpdateCandidates(frame, frame->FaviconURLs());
      return;
    }
    if (!same_document)
      Clear();
    document_ = frame->GetWeakDocumentPtr();
    url_ = url;
    if (!url_.is_valid() || !url_.SchemeIsHTTPOrHTTPS() || !url_.has_host() ||
        url_.has_username() || url_.has_password() || entry->GetURL() != url_) {
      Clear();
      return;
    }
    for (size_t i = 0; i < icons_.size(); ++i) {
      auto& icon = icons_[i];
      if (!icon.handler) {
        // A fresh cached 16px icon otherwise suppresses the largest lookup.
        // Null also keeps the two icon sizes from replacing each other's DB.
        icon.handler = std::make_unique<favicon::FaviconHandler>(
            nullptr,
            static_cast<favicon::FaviconHandler::Delegate*>(driver_.get()),
            i == 0 ? NON_TOUCH_LARGEST : TOUCH_LARGEST);
      }
      icon.handler->FetchFavicon(url_, same_document);
    }
    UpdateCandidates(frame, frame->FaviconURLs());
  }

  void UpdateCandidates(
      content::RenderFrameHost* frame,
      const std::vector<blink::mojom::FaviconURLPtr>& candidates) {
    if (!CurrentDocument() || frame != web_contents()->GetPrimaryMainFrame() ||
        !frame->IsDocumentOnLoadCompletedInMainFrame())
      return;
    const auto converted =
        favicon::FaviconURLsFromContentFaviconURLs(candidates);
    for (size_t i = 0; i < icons_.size(); ++i) {
      auto& icon = icons_[i];
      if (!icon.handler)
        continue;
      auto filtered = converted;
      std::erase_if(filtered, [&](const auto& candidate) {
        return !icon.handler->icon_types().Has(candidate.icon_type);
      });
      const GURL manifest = i == 1 ? driver_->GetManifestURL(frame) : GURL();
      if (icon.manifest != manifest ||
          !std::ranges::equal(filtered, icon.candidates,
                              [](const auto& first, const auto& second) {
                                return first.icon_url == second.icon_url &&
                                       first.icon_type == second.icon_type &&
                                       first.icon_sizes == second.icon_sizes;
                              })) {
        icon.image.clear();
        icon.pixels = 0;
        icon.candidates = filtered;
        icon.manifest = manifest;
      }
      icon.handler->OnUpdateCandidates(url_, filtered, manifest);
    }
    Publish();
  }

  void Publish() {
    const auto best = std::ranges::max_element(icons_, {}, &Icon::pixels);
    if (best->image == image_)
      return;
    image_ = best->image;
    QueuePublish();
  }

  void QueuePublish() {
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, base::BindOnce(
                       [](base::WeakPtr<PageFavicon> owner,
                          content::WeakDocumentPtr document, GURL url) {
                         if (owner && owner->Current() && owner->url_ == url &&
                             owner->document_.AsRenderFrameHostIfValid() ==
                                 document.AsRenderFrameHostIfValid()) {
                           // Page retirement may synchronously destroy this
                           // helper.
                           owner->web_contents()->NotifyNavigationStateChanged(
                               content::INVALIDATE_TYPE_ICON);
                         }
                       },
                       weak_.GetWeakPtr(), document_, url_));
  }

  void OnFaviconUpdated(favicon::FaviconDriver* driver,
                        NotificationIconType type,
                        const GURL& icon_url,
                        bool,
                        const gfx::Image& image) override;

  void DidFinishNavigation(content::NavigationHandle* navigation) override;

  void PrimaryPageChanged(content::Page&) override;

  void DidUpdateFaviconURL(
      content::RenderFrameHost* frame,
      const std::vector<blink::mojom::FaviconURLPtr>& candidates,
      blink::mojom::FaviconUpdateReason) override;

  void DidUpdateWebManifestURL(content::RenderFrameHost* frame,
                               const GURL&) override;

  void WebContentsDestroyed() override;

  raw_ptr<favicon::ContentFaviconDriver> driver_;
  content::WeakDocumentPtr document_;
  GURL url_;
  std::array<Icon, 2> icons_;
  std::vector<uint8_t> image_;
  base::WeakPtrFactory<PageFavicon> weak_{this};

  WEB_CONTENTS_USER_DATA_KEY_DECL();
};

inline PageFavicon::~PageFavicon() {
  Stop();
}

inline PageFavicon::PageFavicon(content::WebContents* page)
    : content::WebContentsObserver(page),
      content::WebContentsUserData<PageFavicon>(*page),
      driver_(favicon::ContentFaviconDriver::FromWebContents(page)) {
  CHECK(driver_);
  driver_->AddObserver(this);
  base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
      FROM_HERE,
      base::BindOnce(&PageFavicon::Start, weak_.GetWeakPtr(), false));
}

inline void PageFavicon::OnFaviconUpdated(favicon::FaviconDriver* driver,
                                          NotificationIconType type,
                                          const GURL& icon_url,
                                          bool,
                                          const gfx::Image& image) {
  if (driver != driver_ || !CurrentDocument() || type == NON_TOUCH_16_DIP)
    return;
  auto& icon = icons_[type == NON_TOUCH_LARGEST ? 0 : 1];
  icon.image = icon_url.is_empty() ? std::vector<uint8_t>{} : Encode(image);
  icon.pixels = icon.image.empty() ? 0 : image.Width() * image.Height();
  Publish();
}

inline void PageFavicon::DidFinishNavigation(
    content::NavigationHandle* navigation) {
  if (!navigation->IsInPrimaryMainFrame())
    return;
  if (!navigation->HasCommitted()) {
    if (!image_.empty())
      QueuePublish();
    return;
  }
  Start(navigation->IsSameDocument());
  base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
      FROM_HERE,
      base::BindOnce(&PageFavicon::Start, weak_.GetWeakPtr(), false));
}

inline void PageFavicon::PrimaryPageChanged(content::Page&) {
  Clear();
}

inline void PageFavicon::DidUpdateFaviconURL(
    content::RenderFrameHost* frame,
    const std::vector<blink::mojom::FaviconURLPtr>& candidates,
    blink::mojom::FaviconUpdateReason) {
  UpdateCandidates(frame, candidates);
}

inline void PageFavicon::DidUpdateWebManifestURL(
    content::RenderFrameHost* frame,
    const GURL&) {
  UpdateCandidates(frame, frame->FaviconURLs());
}

inline void PageFavicon::WebContentsDestroyed() {
  Stop();
  Observe(nullptr);
}

}  // namespace aven

#endif  // AVEN_WINDOWS_CHROMIUM_PAGE_FAVICON_H_

#ifndef AVEN_DESKTOP_SITE_PERMISSION_DOCUMENTS_H_
#define AVEN_DESKTOP_SITE_PERMISSION_DOCUMENTS_H_

#include <cstdint>
#include <vector>

#include "base/memory/weak_ptr.h"
#include "components/permissions/permission_prompt.h"
#include "components/permissions/permission_request.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/weak_document_ptr.h"
#include "content/public/browser/web_contents.h"
#include "url/origin.h"

namespace aven {

// Chromium can delegate a permission to the embedding origin. Keep that
// permission principal separate from the document actually asking for it.
class SitePermissionDocuments {
 public:
  using Delegate = permissions::PermissionPrompt::Delegate;

  SitePermissionDocuments(content::WebContents* page, Delegate* delegate);
  ~SitePermissionDocuments();

  bool OwnsRequests(Delegate* delegate) const {
    const auto& current = delegate->Requests();
    if (current.empty() || current.size() != requests_.size())
      return false;
    for (size_t i = 0; i < current.size(); ++i) {
      if (!requests_[i] || requests_[i].get() != current[i].get())
        return false;
    }
    return true;
  }

  content::RenderFrameHost* Requester(uint64_t owner) const {
    return requests_.empty() || !requests_.front()
               ? nullptr
               : requests_.front()->AvenDocument(owner);
  }

  bool Current(content::WebContents* page,
               Delegate* delegate,
               uint64_t owner) const {
    auto* main = main_.AsRenderFrameHostIfValid();
    auto* source = Requester(owner);
    if (!OwnsRequests(delegate) || !Live(main) || !Live(source) ||
        main != page->GetPrimaryMainFrame() || source->GetMainFrame() != main ||
        main->GetLastCommittedOrigin() !=
            url::Origin::Create(delegate->GetEmbeddingOrigin()) ||
        (principal_ != main->GetLastCommittedOrigin() &&
         principal_ != source->GetLastCommittedOrigin()))
      return false;
    for (const auto& request : requests_) {
      if (request->AvenDocument(owner) != source ||
          request->get_requesting_frame_id() != source->GetGlobalId() ||
          url::Origin::Create(request->requesting_origin()) != principal_)
        return false;
    }
    return true;
  }

 private:
  static bool Live(content::RenderFrameHost* frame) {
    return frame && frame->IsActive() && frame->IsRenderFrameLive() &&
           !frame->IsErrorDocument() &&
           !frame->GetLastCommittedOrigin().opaque();
  }

  content::WeakDocumentPtr main_;
  url::Origin principal_;
  std::vector<base::WeakPtr<permissions::PermissionRequest>> requests_;
};

}  // namespace aven

#endif  // AVEN_DESKTOP_SITE_PERMISSION_DOCUMENTS_H_

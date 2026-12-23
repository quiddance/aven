#ifndef AVEN_DESKTOP_CHROMIUM_WEB_PROMPT_H_
#define AVEN_DESKTOP_CHROMIUM_WEB_PROMPT_H_

#include <cstdint>
#include <memory>
#include <optional>
#include <string>
#include <string_view>
#include <utility>

#include "web_prompt_kind.h"
#include "base/functional/callback.h"
#include "base/memory/weak_ptr.h"
#include "base/supports_user_data.h"
#include "content/public/browser/navigation_controller.h"
#include "content/public/browser/navigation_entry.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/weak_document_ptr.h"
#include "content/public/browser/web_contents.h"

namespace aven {

struct WebPrompt {
  WebPromptKind kind;
  std::u16string origin;
  std::u16string message;
  std::u16string initial;
};

using WebPromptAnswer =
    base::OnceCallback<void(bool, std::u16string_view, std::u16string_view)>;

// Engine hooks run outside the window delegate. A page keeps its current
// presenter's weak binding across moves, never a fallback to the front window.
struct WebPromptPage : base::SupportsUserData::Data {
  using Show =
      base::RepeatingCallback<base::OnceClosure(content::WebContents*,
                                                content::RenderFrameHost*,
                                                const WebPrompt&,
                                                WebPromptAnswer)>;

  explicit WebPromptPage(Show show);
  ~WebPromptPage() override;

  static WebPromptPage* Get(content::WebContents* page) {
    return page ? static_cast<WebPromptPage*>(page->GetUserData(&key))
                : nullptr;
  }

  static void Configure(content::WebContents* page, Show show) {
    page->SetUserData(&key, std::make_unique<WebPromptPage>(std::move(show)));
  }

  static inline constexpr char key = 0;
  Show present;
};

inline WebPromptPage::WebPromptPage(Show show) : present(std::move(show)) {}
inline WebPromptPage::~WebPromptPage() = default;

// One slot per native owner. The host supplies a non-reused request ID.
// Consume before invoking any UI or engine callback, including cancellation.
class WebPromptOwner {
 public:
  WebPromptOwner();
  ~WebPromptOwner();

  bool Begin(uint64_t id,
             content::WebContents* page,
             content::RenderFrameHost* frame,
             WebPromptKind kind,
             WebPromptAnswer answer) {
    if (pending_ || !id || !page || !frame || !answer)
      return false;
    auto* main = page->GetPrimaryMainFrame();
    if (!main)
      return false;
    const auto navigation = Navigation(page);
    // A challenge can belong to a pending navigation (including the first
    // navigation in a tab). A script or external launch cannot follow it.
    if (navigation && kind != WebPromptKind::kServer &&
        kind != WebPromptKind::kProxy)
      return false;
    pending_.emplace(Pending{id, page->GetWeakPtr(), main->GetWeakDocumentPtr(),
                             frame->GetWeakDocumentPtr(), navigation,
                             std::move(answer)});
    if (Current())
      return true;
    pending_.reset();
    return false;
  }

  uint64_t id() const { return pending_ ? pending_->id : 0; }
  content::WebContents* page() const {
    return pending_ ? pending_->page.get() : nullptr;
  }

  bool Current() const {
    auto* source = page();
    if (!source || source->IsBeingDestroyed() || source->IsCrashed())
      return false;
    auto* main = pending_->main.AsRenderFrameHostIfValid();
    auto* frame = pending_->initiator.AsRenderFrameHostIfValid();
    return main && main == source->GetPrimaryMainFrame() && main->IsActive() &&
           frame && frame->IsActive() && frame->IsRenderFrameLive() &&
           content::WebContents::FromRenderFrameHost(frame) == source &&
           pending_->navigation == Navigation(source);
  }

  WebPromptAnswer Take(uint64_t id) {
    if (!pending_ || pending_->id != id)
      return {};
    auto answer = std::move(pending_->answer);
    pending_.reset();
    return answer;
  }

 private:
  static std::optional<int> Navigation(content::WebContents* page) {
    if (auto* entry = page->GetController().GetPendingEntry())
      return entry->GetUniqueID();
    return std::nullopt;
  }

  struct Pending {
    uint64_t id;
    base::WeakPtr<content::WebContents> page;
    content::WeakDocumentPtr main;
    content::WeakDocumentPtr initiator;
    std::optional<int> navigation;
    WebPromptAnswer answer;
  };
  std::optional<Pending> pending_;
};

inline WebPromptOwner::WebPromptOwner() = default;
inline WebPromptOwner::~WebPromptOwner() = default;

}  // namespace aven

#endif  // AVEN_DESKTOP_CHROMIUM_WEB_PROMPT_H_

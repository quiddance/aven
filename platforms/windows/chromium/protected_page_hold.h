#ifndef AVEN_WINDOWS_CHROMIUM_PROTECTED_PAGE_HOLD_H_
#define AVEN_WINDOWS_CHROMIUM_PROTECTED_PAGE_HOLD_H_

#include <memory>
#include <optional>

#include "base/callback_list.h"
#include "base/functional/bind.h"
#include "base/functional/callback.h"
#include "base/memory/weak_ptr.h"
#include "content/public/browser/browser_context.h"
#include "content/public/browser/visibility.h"
#include "content/public/browser/web_contents.h"
#include "ui/views/controls/webview/webview.h"
#include "ui/views/view_tracker.h"

namespace aven::windows {

// Core owns access. This hold never grants access, shows a page or focuses it.
class ProtectedPageHold {
 public:
  static std::unique_ptr<ProtectedPageHold> Acquire(
      content::WebContents& page,
      views::WebView* view = nullptr);
  ~ProtectedPageHold();
  ProtectedPageHold(const ProtectedPageHold&) = delete;
  ProtectedPageHold& operator=(const ProtectedPageHold&) = delete;

  // The caller authenticates the current tab/profile/enrollment on this
  // sequence.
  bool Release(base::RepeatingCallback<bool()> exact_grant_current);

 private:
  explicit ProtectedPageHold(content::WebContents& page);
  content::WebContents* Current() const;
  bool Lock(views::WebView* view);
  void DetachView();

  base::WeakPtr<content::WebContents> page_;
  base::WeakPtr<content::BrowserContext> context_;
  const bool muted_before_lock_;
  bool released_ = false;
  bool releasing_ = false;
  std::optional<content::WebContents::ScopedIgnoreInputEvents> input_;
  std::unique_ptr<views::WebView::ScopedAxDisconnectLock> accessibility_;
  views::ViewTracker view_;
  base::CallbackListSubscription detached_;
  base::WeakPtrFactory<ProtectedPageHold> weak_{this};
};

inline ProtectedPageHold::ProtectedPageHold(content::WebContents& page)
    : page_(page.GetWeakPtr()),
      context_(page.GetBrowserContext()->GetWeakPtr()),
      muted_before_lock_(page.IsAudioMuted()) {}

inline ProtectedPageHold::~ProtectedPageHold() {
  weak_.InvalidateWeakPtrs();
  // Retirement does not authorize unmuting/unfreezing the retained contents.
  DetachView();
  input_.reset();
}

inline content::WebContents* ProtectedPageHold::Current() const {
  return page_ && context_ && !context_->ShutdownStarted() &&
                 !page_->IsBeingDestroyed() &&
                 page_->GetBrowserContext() == context_.get()
             ? page_.get()
             : nullptr;
}

inline std::unique_ptr<ProtectedPageHold> ProtectedPageHold::Acquire(
    content::WebContents& page,
    views::WebView* view) {
  if (page.IsBeingDestroyed() || !page.GetBrowserContext() ||
      page.GetBrowserContext()->ShutdownStarted() ||
      (view && view->web_contents() != &page))
    return nullptr;
  auto hold = std::unique_ptr<ProtectedPageHold>(new ProtectedPageHold(page));
  if (!hold->Lock(view))
    return nullptr;
  return hold;
}

inline void ProtectedPageHold::DetachView() {
  detached_ = {};
  view_.SetView(nullptr);
  // The view may now host another Space, so it must regain its own AX state.
  auto accessibility = std::move(accessibility_);
  accessibility.reset();
}

inline bool ProtectedPageHold::Lock(views::WebView* view) {
  const auto lifetime = weak_.GetWeakPtr();
  auto* page = Current();
  if (!page)
    return false;
  auto input = page->IgnoreInputEvents(std::nullopt);
  if (!lifetime)
    return false;
  input_.emplace(std::move(input));
  if (view) {
    view_.SetView(view);
    auto accessibility = view->DisconnectWebContentsAccessibility();
    if (!lifetime)
      return false;
    accessibility_ = std::move(accessibility);
    auto* current = static_cast<views::WebView*>(view_.view());
    if (current && current->web_contents() == page_.get()) {
      detached_ = current->AddWebContentsDetachedCallback(base::BindRepeating(
          [](base::WeakPtr<ProtectedPageHold> hold, views::WebView*) {
            if (hold)
              hold->DetachView();
          },
          lifetime));
      current->SetVisible(false);
    } else {
      DetachView();
    }
  }
  if (!lifetime || !(page = Current()))
    return false;
  page->SetAudioMuted(true);
  if (!lifetime || !(page = Current()))
    return false;
  page->WasHidden();
  if (!lifetime || !(page = Current()) ||
      page->GetVisibility() == content::Visibility::VISIBLE)
    return false;
  page->SetPageFrozen(true);
  return lifetime && Current();
}

inline bool ProtectedPageHold::Release(
    base::RepeatingCallback<bool()> exact_grant_current) {
  if (!exact_grant_current || releasing_ || !Current())
    return false;
  const auto lifetime = weak_.GetWeakPtr();
  const auto authorized = [&] {
    return lifetime && exact_grant_current.Run() && lifetime && Current();
  };
  if (!authorized())
    return false;
  if (released_)
    return true;
  releasing_ = true;
  views::ViewTracker release_view;
  release_view.SetView(view_.view());
  const auto relock = [&] {
    if (!lifetime)
      return false;
    auto* view = static_cast<views::WebView*>(release_view.view());
    if (view && view->web_contents() != page_.get())
      view = nullptr;
    // A callback may revoke the grant after mute/freeze/AX/input restoration.
    // Reacquire before allowing the owner to present or process input again.
    Lock(view);
    if (lifetime)
      releasing_ = false;
    return false;
  };
  // Grant scope is the retained page/context, never the old primary document.
  auto* page = Current();
  page->WasHidden();
  if (!authorized())
    return relock();
  if (!(page = Current()) ||
      page->GetVisibility() == content::Visibility::VISIBLE)
    return relock();
  // Chromium exposes no previous-freeze getter; normal layout owns visibility.
  page->SetPageFrozen(false);
  if (!authorized())
    return relock();
  page = Current();
  page->SetAudioMuted(muted_before_lock_);
  if (!authorized())
    return relock();
  DetachView();
  if (!authorized())
    return relock();
  input_.reset();
  if (!authorized())
    return relock();
  released_ = true;
  releasing_ = false;
  return true;
}

}  // namespace aven::windows
#endif  // AVEN_WINDOWS_CHROMIUM_PROTECTED_PAGE_HOLD_H_

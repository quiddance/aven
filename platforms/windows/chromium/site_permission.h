#ifndef AVEN_WINDOWS_CHROMIUM_SITE_PERMISSION_H_
#define AVEN_WINDOWS_CHROMIUM_SITE_PERMISSION_H_

#include "aven_desktop/site_permission_documents.h"
#include "base/check_op.h"
#include "base/functional/bind.h"
#include "base/task/single_thread_task_runner.h"
#include "base/memory/weak_ptr.h"
#include "base/supports_user_data.h"
#include "base/timer/timer.h"
#include "components/permissions/permission_prompt.h"
#include "components/permissions/permission_request.h"
#include "components/permissions/permission_request_manager.h"
#include "components/permissions/permission_util.h"
#include "components/permissions/request_type.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/web_contents.h"
#include "content/public/browser/weak_document_ptr.h"
#include "url/origin.h"

namespace aven {

uint64_t NextSitePermissionToken();
class SitePermissionPrompt;
inline constexpr char kSitePermissionPageKey = 0;

class SitePermissionPage : public base::SupportsUserData::Data {
 public:
  SitePermissionPage();
  ~SitePermissionPage() override;
  static SitePermissionPage* Get(content::WebContents* page) {
    return page ? static_cast<SitePermissionPage*>(
                      page->GetUserData(&kSitePermissionPageKey))
                : nullptr;
  }
  static void Configure(content::WebContents* page,
                        base::RepeatingClosure changed,
                        bool auxiliary = false) {
    if (!Get(page))
      page->SetUserData(&kSitePermissionPageKey,
                        std::make_unique<SitePermissionPage>());
    Get(page)->auxiliary = auxiliary;
    Get(page)->changed_ = std::move(changed);
    permissions::PermissionRequestManager::CreateForWebContents(page);
    Get(page)->RotateOwner(page);
  }
  // A pending request cannot follow a live document across a transfer,
  // Glance adoption or a protected access boundary.
  void RotateOwner(content::WebContents* page) {
    owner = NextSitePermissionToken();
    permissions::PermissionRequestManager::FromWebContents(page)
        ->SetAvenPermissionOwner(owner);
  }
  void Refresh() {
    if (changed_)
      changed_.Run();
  }
  base::WeakPtr<SitePermissionPage> GetWeakPtr() { return weak_.GetWeakPtr(); }
  bool auxiliary = false;
  uint64_t owner = 0;
  base::WeakPtr<SitePermissionPrompt> prompt;

 private:
  base::RepeatingClosure changed_;
  base::WeakPtrFactory<SitePermissionPage> weak_{this};
};

class SitePermissionPrompt : public permissions::PermissionPrompt {
 public:
  SitePermissionPrompt(content::WebContents* page, Delegate* delegate);
  ~SitePermissionPrompt() override;

  bool OwnsRequests() const {
    return !answered_ && page_ && !page_->IsBeingDestroyed() && state_ &&
           state_->prompt.get() == this && delegate_ &&
           delegate_->GetCurrentPrompt() == this &&
           delegate_->GetAssociatedWebContents() == page_.get() &&
           documents_.OwnsRequests(delegate_.get());
  }
  bool Current() const {
    return OwnsRequests() &&
           page_->GetVisibility() == content::Visibility::VISIBLE &&
           documents_.Current(page_.get(), delegate_.get(), state_->owner);
  }
  void Refresh() {
    // A child document can disappear without a top-level navigation. Retire
    // exactly that request group so it cannot stall the manager's queue.
    if (OwnsRequests() &&
        !documents_.Current(page_.get(), delegate_.get(), state_->owner)) {
      auto* manager =
          permissions::PermissionRequestManager::FromWebContents(page_.get());
      // A busy manager defers to the next tick. Successful cancellation can
      // synchronously destroy this prompt.
      if (manager && delegate_.get() == manager)
        manager->CancelStaleAvenPrompt(this);
      return;
    }
    if (state_)
      state_->Refresh();
  }
  GURL RequestingOrigin() const {
    return documents_.Requester(state_->owner)
        ->GetLastCommittedOrigin()
        .GetURL();
  }
  Delegate* delegate() const { return Current() ? delegate_.get() : nullptr; }
  base::WeakPtr<SitePermissionPrompt> GetWeakPtr() {
    return weak_.GetWeakPtr();
  }
  bool quiet() const {
    return !Current() || delegate_->ShouldCurrentRequestUseQuietUI() ||
           !delegate_->Requests().front()->ShouldBubbleStartOpen();
  }
  bool AllowsOnce() const {
    if (!Current())
      return false;
    for (const auto& request : delegate_->Requests()) {
      const auto type = permissions::RequestTypeToContentSettingsType(
          request->request_type());
      if (!type ||
          !permissions::PermissionUtil::DoesSupportTemporaryGrants(*type))
        return false;
    }
    return true;
  }
  bool CanDecide() const {
    return Current() && shown_ &&
           base::TimeTicks::Now() - shown_at_ >= base::Milliseconds(500);
  }
  bool shown() const { return shown_; }
  uint64_t token() const { return token_; }
  void Shown() {
    if (!Current())
      return;
    shown_ = true;
    shown_at_ = base::TimeTicks::Now();
    delegate_->SetPromptShown();
    delegate_->SetDismissOnTabClose();
  }
  // 0 dismisses; 1 allows; 2 allows once; 3 blocks.
  void Respond(int decision) {
    if (!Current() || !shown_ || decision < 0 || decision > 3 ||
        (decision == 2 && !AllowsOnce()) ||
        (decision != 0 &&
         base::TimeTicks::Now() - shown_at_ < base::Milliseconds(500)))
      return;
    auto delegate = delegate_;
    PromptOptions options = std::monostate{};
    if (delegate->Requests().front()->GetContentSettingsType() ==
        ContentSettingsType::GEOLOCATION_WITH_OPTIONS) {
      options = GeolocationPromptOptions{
          delegate->GetInitialGeolocationAccuracySelection()};
    }
    answered_ = true;
    delegate->SetDecisionTime();
    if (decision == 1)
      delegate->Accept(options);
    else if (decision == 2)
      delegate->AcceptThisTime(options);
    else if (decision == 3)
      delegate->Deny(options);
    else
      delegate->Dismiss(options);
  }

  bool UpdateAnchor() override;
  TabSwitchingBehavior GetTabSwitchingBehavior() override;
  permissions::PermissionPromptDisposition GetPromptDisposition()
      const override;
  bool IsAskPrompt() const override;
  std::optional<gfx::Rect> GetViewBoundsInScreen() const override;
  std::vector<permissions::ElementAnchoredBubbleVariant> GetPromptVariants()
      const override;
  std::optional<permissions::feature_params::PermissionElementPromptPosition>
  GetPromptPosition() const override;

 private:
  base::WeakPtr<content::WebContents> page_;
  SitePermissionDocuments documents_;
  base::WeakPtr<SitePermissionPage> state_;
  base::WeakPtr<Delegate> delegate_;
  uint64_t token_;
  bool shown_ = false, answered_ = false;
  base::TimeTicks shown_at_;
  base::RepeatingTimer refresh_;
  base::WeakPtrFactory<SitePermissionPrompt> weak_{this};
};

inline bool SitePermissionPrompt::UpdateAnchor() {
  return true;
}

inline permissions::PermissionPrompt::TabSwitchingBehavior
SitePermissionPrompt::GetTabSwitchingBehavior() {
  return kDestroyPromptButKeepRequestPending;
}

inline permissions::PermissionPromptDisposition
SitePermissionPrompt::GetPromptDisposition() const {
  return quiet() ? permissions::PermissionPromptDisposition::
                       LOCATION_BAR_LEFT_QUIET_CHIP
                 : permissions::PermissionPromptDisposition::ANCHORED_BUBBLE;
}

inline bool SitePermissionPrompt::IsAskPrompt() const {
  return true;
}

inline std::optional<gfx::Rect> SitePermissionPrompt::GetViewBoundsInScreen()
    const {
  return std::nullopt;
}

inline std::vector<permissions::ElementAnchoredBubbleVariant>
SitePermissionPrompt::GetPromptVariants() const {
  return {};
}

inline std::optional<
    permissions::feature_params::PermissionElementPromptPosition>
SitePermissionPrompt::GetPromptPosition() const {
  return std::nullopt;
}

inline SitePermissionPage::SitePermissionPage() = default;
inline SitePermissionPage::~SitePermissionPage() = default;
inline SitePermissionPrompt::SitePermissionPrompt(content::WebContents* page,
                                                  Delegate* delegate)
    : page_(page->GetWeakPtr()),
      documents_(page, delegate),
      state_(SitePermissionPage::Get(page)->GetWeakPtr()),
      delegate_(delegate->GetWeakPtr()) {
  token_ = NextSitePermissionToken();
  state_->prompt = weak_.GetWeakPtr();
  // A pending prompt retries after a competing surface yields focus.
  refresh_.Start(
      FROM_HERE, base::Milliseconds(100),
      base::BindRepeating(&SitePermissionPrompt::Refresh, weak_.GetWeakPtr()));
}
inline SitePermissionPrompt::~SitePermissionPrompt() {
  weak_.InvalidateWeakPtrs();
  base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
      FROM_HERE, base::BindOnce(&SitePermissionPage::Refresh, state_));
}

inline std::unique_ptr<permissions::PermissionPrompt>
CreateSitePermissionPrompt(content::WebContents* page,
                           permissions::PermissionPrompt::Delegate* delegate) {
  if (!SitePermissionPage::Get(page) || delegate->Requests().empty())
    return nullptr;
  return std::make_unique<SitePermissionPrompt>(page, delegate);
}

}  // namespace aven
#endif

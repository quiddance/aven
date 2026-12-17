#ifndef AVEN_WINDOWS_CHROMIUM_PASSWORD_PROMPT_H_
#define AVEN_WINDOWS_CHROMIUM_PASSWORD_PROMPT_H_

#include "base/functional/bind.h"
#include "base/memory/weak_ptr.h"
#include "base/supports_user_data.h"
#include "base/timer/timer.h"
#include "chrome/browser/password_manager/chrome_password_manager_client.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/ssl/chrome_security_state_util.h"
#include "components/password_manager/core/browser/password_form_manager_for_ui.h"
#include "components/security_state/core/security_state.h"
#include "content/public/browser/navigation_controller.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/web_contents.h"
#include "content/public/browser/weak_document_ptr.h"
#include "url/origin.h"

namespace aven {

uint64_t NextPasswordPromptToken();
inline constexpr char kPasswordPageKey = 0;

class PasswordPage : public base::SupportsUserData::Data {
 public:
  using Form = password_manager::PasswordFormManagerForUI;
  explicit PasswordPage(content::WebContents* page);
  ~PasswordPage() override;

  static PasswordPage* Get(content::WebContents* page) {
    return page ? static_cast<PasswordPage*>(
                      page->GetUserData(&kPasswordPageKey))
                : nullptr;
  }
  static void Configure(content::WebContents* page,
                        base::RepeatingClosure changed) {
    if (!Get(page))
      page->SetUserData(&kPasswordPageKey,
                        std::make_unique<PasswordPage>(page));
    Get(page)->Reset();
    Get(page)->changed_ = std::move(changed);
  }
  static bool AllowsCredentials(content::WebContents* page,
                                const url::Origin& origin) {
    const auto* profile =
        page ? Profile::FromBrowserContext(page->GetBrowserContext()) : nullptr;
    auto* frame = page ? page->GetPrimaryMainFrame() : nullptr;
    return Get(page) && profile && profile->IsRegularProfile() &&
           !profile->IsOffTheRecord() && !page->IsBeingDestroyed() &&
           !page->IsCrashed() && frame && frame->IsRenderFrameLive() &&
           !frame->IsErrorDocument() && !origin.opaque() &&
           origin.scheme() == "https" &&
           origin == frame->GetLastCommittedOrigin() &&
           chrome_security_state::GetSecurityLevel(page) ==
               security_state::SECURE;
  }
  bool Current() const {
    return page_ && form_ &&
           document_.AsRenderFrameHostIfValid() ==
               page_->GetPrimaryMainFrame() &&
           !page_->GetController().GetPendingEntry() &&
           AllowsCredentials(page_.get(), origin_) && !form_->IsBlocklisted() &&
           url::Origin::Create(form_->GetURL()) == origin_ &&
           form_->GetPendingCredentials().signon_realm ==
               origin_.GetURL().spec() &&
           form_->GetPasswordStoreForSaving(form_->GetPendingCredentials()) ==
               password_manager::PasswordForm::Store::kProfileStore;
  }
  bool Offer(std::unique_ptr<Form> form, bool update) {
    if (form_ || !form || !page_ ||
        !AllowsCredentials(page_.get(), url::Origin::Create(form->GetURL())))
      return false;
    origin_ = url::Origin::Create(form->GetURL());
    document_ = page_->GetPrimaryMainFrame()->GetWeakDocumentPtr();
    form_ = std::move(form);
    if (!Current()) {
      Reset();
      return false;
    }
    token_ = NextPasswordPromptToken();
    update_ = update;
    refresh_.Start(
        FROM_HERE, base::Milliseconds(100),
        base::BindRepeating(&PasswordPage::Refresh, weak_.GetWeakPtr()));
    return true;
  }
  void Refresh() {
    if (!Current())
      Reset();
    if (changed_)
      changed_.Run();
  }
  bool CanSave() const {
    return Current() && shown_ &&
           base::TimeTicks::Now() - shown_at_ >= base::Milliseconds(500);
  }
  void Shown() {
    shown_ = true;
    shown_at_ = base::TimeTicks::Now();
  }
  void Respond(bool save) {
    if (!Current() || !shown_ || (save && !CanSave()))
      return;
    auto* client = ChromePasswordManagerClient::FromWebContents(page_.get());
    const bool allowed =
        save && client && client->IsSavingAndFillingEnabled(origin_);
    auto form = std::move(form_);
    Reset();
    if (allowed)
      form->Save();
  }
  void Reset() {
    refresh_.Stop();
    form_.reset();
    token_ = 0;
    shown_ = false;
  }
  uint64_t token() const { return token_; }
  bool update() const { return update_; }
  std::u16string username() const {
    return form_ ? form_->GetPendingCredentials().username_value
                 : std::u16string();
  }
  bool shown() const { return shown_; }
  const url::Origin& origin() const { return origin_; }
  base::WeakPtr<PasswordPage> GetWeakPtr() { return weak_.GetWeakPtr(); }

 private:
  base::WeakPtr<content::WebContents> page_;
  content::WeakDocumentPtr document_;
  url::Origin origin_;
  std::unique_ptr<Form> form_;
  base::RepeatingClosure changed_;
  uint64_t token_ = 0;
  bool update_ = false, shown_ = false;
  base::TimeTicks shown_at_;
  base::RepeatingTimer refresh_;
  base::WeakPtrFactory<PasswordPage> weak_{this};
};

inline PasswordPage::PasswordPage(content::WebContents* page)
    : page_(page->GetWeakPtr()) {}
inline PasswordPage::~PasswordPage() = default;

}  // namespace aven
#endif

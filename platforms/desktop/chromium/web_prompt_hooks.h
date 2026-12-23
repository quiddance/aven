#ifndef AVEN_DESKTOP_CHROMIUM_WEB_PROMPT_HOOKS_H_
#define AVEN_DESKTOP_CHROMIUM_WEB_PROMPT_HOOKS_H_

#include "aven_desktop/web_prompt.h"
#include "base/functional/bind.h"
#include "base/memory/weak_ptr.h"
#include "base/strings/utf_string_conversions.h"
#include "chrome/browser/external_protocol/external_protocol_handler.h"
#include "chrome/browser/ui/login/login_handler.h"
#include "net/base/auth.h"
#include "ui/gfx/text_elider.h"
#include "url/origin.h"

namespace aven {

class WebLoginHandler final : public LoginHandler {
 public:
  WebLoginHandler(const net::AuthChallengeInfo& auth,
                  content::WebContents* contents,
                  content::LoginDelegate::LoginAuthRequiredCallback callback);
  ~WebLoginHandler() override;

 protected:
  // LoginHandler normally broadcasts accepted credentials to other open
  // challenges for the same realm. This sheet owns only its one request.
  void NotifyAuthSupplied(std::u16string_view, std::u16string_view) override {}

  bool BuildViewImpl(const std::u16string& authority,
                     const std::u16string& explanation,
                     LoginModelData*) override;
  void CloseDialog() override;

 private:
  void Respond(bool accepted,
               std::u16string_view username,
               std::u16string_view password) {
    dismiss_.Reset();
    if (!accepted) {
      CancelAuth(false);
      return;
    }
    SetAuth(username, password);
  }

  const bool proxy_;
  base::OnceClosure dismiss_;
  base::WeakPtrFactory<WebLoginHandler> weak_{this};
};

inline WebLoginHandler::WebLoginHandler(
    const net::AuthChallengeInfo& auth,
    content::WebContents* contents,
    content::LoginDelegate::LoginAuthRequiredCallback callback)
    : LoginHandler(auth, contents, std::move(callback)),
      proxy_(auth.is_proxy) {}

inline WebLoginHandler::~WebLoginHandler() {
  PrepareForDestruction();
  CloseDialog();
}

inline bool WebLoginHandler::BuildViewImpl(const std::u16string& authority,
                                           const std::u16string& explanation,
                                           LoginModelData*) {
  auto* page = web_contents();
  auto* source = WebPromptPage::Get(page);
  if (!source || authority.empty() || dismiss_)
    return false;
  const auto show = source->present;
  const WebPrompt prompt{
      proxy_ ? WebPromptKind::kProxy : WebPromptKind::kServer,
      authority,
      explanation,
      {}};
  auto weak = weak_.GetWeakPtr();
  auto dismiss = show.Run(page, page->GetPrimaryMainFrame(), prompt,
                          base::BindOnce(&WebLoginHandler::Respond, weak));
  if (!weak) {
    if (dismiss)
      std::move(dismiss).Run();
    return false;
  }
  dismiss_ = std::move(dismiss);
  return !!dismiss_;
}

inline void WebLoginHandler::CloseDialog() {
  weak_.InvalidateWeakPtrs();
  if (dismiss_)
    std::move(dismiss_).Run();
}

// Called only from Chromium's existing prompt branch after protocol policy,
// user activation and handler selection. Never grant persistent permission.
inline bool ShowExternalAppPrompt(const GURL& url,
                                  content::WebContents* page,
                                  const std::optional<url::Origin>& origin,
                                  const content::WeakDocumentPtr& initiator,
                                  const std::u16string& application,
                                  bool user_gesture,
                                  bool fenced_frame) {
  auto* source = WebPromptPage::Get(page);
  if (!source)
    return false;
  auto* frame = initiator.AsRenderFrameHostIfValid();
  if (!user_gesture || fenced_frame || !frame || !origin || origin->opaque() ||
      frame->GetLastCommittedOrigin() != *origin || application.empty())
    return true;
  std::u16string name;
  gfx::ElideString(application, 32, &name);
  const WebPrompt prompt{WebPromptKind::kExternal,
                         base::UTF8ToUTF16(origin->Serialize()),
                         name,
                         {}};
  const auto show = source->present;
  show.Run(
      page, frame, prompt,
      base::BindOnce(
          [](GURL target, base::WeakPtr<content::WebContents> owner,
             content::WeakDocumentPtr document, bool approved,
             std::u16string_view, std::u16string_view) {
            if (!approved || !owner || !document.AsRenderFrameHostIfValid())
              return;
            ExternalProtocolHandler::LaunchUrlWithoutSecurityCheck(
                target, owner.get(), document);
          },
          url, page->GetWeakPtr(), initiator));
  return true;
}

}  // namespace aven

#endif  // AVEN_DESKTOP_CHROMIUM_WEB_PROMPT_HOOKS_H_

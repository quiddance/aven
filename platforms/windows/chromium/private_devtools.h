#ifndef AVEN_WINDOWS_CHROMIUM_PRIVATE_DEVTOOLS_H_
#define AVEN_WINDOWS_CHROMIUM_PRIVATE_DEVTOOLS_H_

#include "base/functional/bind.h"
#include "base/supports_user_data.h"
#include "base/task/single_thread_task_runner.h"
#include "chrome/browser/devtools/devtools_toggle_action.h"
#include "chrome/browser/devtools/devtools_window.h"
#include "chrome/browser/profiles/keep_alive/profile_keep_alive_types.h"
#include "chrome/browser/profiles/keep_alive/scoped_profile_keep_alive.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/profiles/profile_destroyer.h"
#include "content/public/browser/devtools_agent_host.h"
#include "content/public/browser/web_contents.h"

namespace aven::windows {

inline constexpr int kPrivateDevToolsProfile = 0;

class PrivateDevToolsProfile final : public base::SupportsUserData::Data {
 public:
  PrivateDevToolsProfile(Profile& profile,
                         std::unique_ptr<ScopedProfileKeepAlive> parent);
  ~PrivateDevToolsProfile() override;

 private:
  base::WeakPtr<Profile> profile_;
  std::unique_ptr<ScopedProfileKeepAlive> parent_;
};

inline PrivateDevToolsProfile::PrivateDevToolsProfile(
    Profile& profile,
    std::unique_ptr<ScopedProfileKeepAlive> parent)
    : profile_(profile.GetWeakPtr()), parent_(std::move(parent)) {}

inline PrivateDevToolsProfile::~PrivateDevToolsProfile() {
  // Retire the frontend first; its renderer can still reference this context.
  base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
      FROM_HERE,
      base::BindOnce(
          [](base::WeakPtr<Profile> profile,
             std::unique_ptr<ScopedProfileKeepAlive> parent) {
            if (profile)
              ProfileDestroyer::DestroyOTRProfileWhenAppropriate(profile.get());
          },
          profile_, std::move(parent_)));
}

inline bool OpenPrivateDevTools(content::WebContents& page,
                                const DevToolsToggleAction& action) {
  auto* profile = Profile::FromBrowserContext(page.GetBrowserContext());
  if (!profile || !profile->IsOffTheRecord())
    return false;
  const auto inspected = page.GetWeakPtr();
  if (!DevToolsWindow::GetInstanceForInspectedWebContents(&page)) {
    auto* parent = profile->GetOriginalProfile();
    auto keep_alive = ScopedProfileKeepAlive::TryAcquire(
        parent, ProfileKeepAliveOrigin::kDevToolsWindow);
    if (!keep_alive)
      return false;
    // The frontend must not own or navigate in Aven's private browsing context.
    auto* frontend_profile = parent->GetOffTheRecordProfile(
        Profile::OTRProfileID::CreateUniqueForDevTools(), true);
    if (!frontend_profile)
      return false;
    auto lifetime = std::make_unique<PrivateDevToolsProfile>(
        *frontend_profile, std::move(keep_alive));
    auto agent = content::DevToolsAgentHost::GetOrCreateForTab(&page);
    DevToolsWindow::OpenDevToolsWindowWithBundledFrontend(
        agent, frontend_profile,
        DevToolsOpenedByAction::kMainMenuOrMainShortcut);
    auto* tools = DevToolsWindow::FindDevToolsWindow(agent.get());
    auto* frontend = tools ? tools->GetDevToolsWebContents().get() : nullptr;
    if (!frontend || frontend->GetBrowserContext() != frontend_profile)
      return false;
    frontend->SetUserData(&kPrivateDevToolsProfile, std::move(lifetime));
  }
  if (!inspected)
    return false;
  DevToolsWindow::OpenDevToolsWindow(
      inspected.get(), action, DevToolsOpenedByAction::kMainMenuOrMainShortcut);
  return true;
}

}  // namespace aven::windows
#endif

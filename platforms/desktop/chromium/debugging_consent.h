#ifndef AVEN_DESKTOP_CHROMIUM_DEBUGGING_CONSENT_H_
#define AVEN_DESKTOP_CHROMIUM_DEBUGGING_CONSENT_H_

#include <cstdint>
#include <utility>

#include "base/command_line.h"
#include "base/feature_list.h"
#include "base/time/time.h"
#include "chrome/browser/browser_process.h"
#include "chrome/browser/devtools/features.h"
#include "chrome/browser/policy/developer_tools_policy_handler.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/profiles/profile_manager.h"
#include "chrome/common/pref_names.h"
#include "components/prefs/pref_service.h"
#include "content/public/browser/devtools_manager_delegate.h"

namespace aven {

// Chromium owns the listener. Neither its preference nor a restored policy
// grants permission to show a prompt on behalf of a previous session.
class DebuggingConsent {
 public:
  using Delegate = content::DevToolsManagerDelegate;
  using Result = Delegate::AcceptConnectionResult;

  DebuggingConsent();
  ~DebuggingConsent();

  static bool Allowed(PrefService* state) {
    const auto* cmd = base::CommandLine::ForCurrentProcess();
    return state &&
           state->FindPreference(prefs::kDevToolsRemoteDebuggingEnabled) &&
           state->FindPreference(prefs::kDevToolsRemoteDebuggingAllowed) &&
           state->GetBoolean(prefs::kDevToolsRemoteDebuggingAllowed) &&
           !state->IsManagedPreference(
               prefs::kDevToolsRemoteDebuggingEnabled) &&
           base::FeatureList::IsEnabled(
               ::features::kDevToolsAcceptDebuggingConnections) &&
           !cmd->HasSwitch("remote-debugging-port") &&
           !cmd->HasSwitch("remote-debugging-pipe");
  }

  static bool ProfilesAllowed(bool& private_open) {
    auto* manager = g_browser_process->profile_manager();
    if (!manager)
      return false;
    bool regular = false;
    for (auto* profile : manager->GetLoadedProfiles()) {
      if (!profile->IsRegularProfile())
        continue;
      regular = true;
      if (profile->HasPrimaryOTRProfile()) {
        private_open = true;
        return false;
      }
      if (policy::DeveloperToolsPolicyHandler::GetEffectiveAvailability(
              profile) == policy::DeveloperToolsAvailability::kDisallowed)
        return false;
    }
    return regular;
  }

  bool enabled(PrefService* state) const {
    return opted_in_ && Allowed(state) &&
           state->GetBoolean(prefs::kDevToolsRemoteDebuggingEnabled);
  }

  void Enable(PrefService* state) {
    if (!Allowed(state))
      return;
    opted_in_ = true;
    state->SetBoolean(prefs::kDevToolsRemoteDebuggingEnabled, true);
  }

  void Stop(PrefService* state) {
    if (!std::exchange(opted_in_, false))
      return;
    // Preference observers and cancellation can synchronously reenter.
    auto deny = std::move(pending_);
    // ClearPref only removes the user value, even under managed policy.
    if (state && state->FindPreference(prefs::kDevToolsRemoteDebuggingEnabled))
      state->ClearPref(prefs::kDevToolsRemoteDebuggingEnabled);
    if (deny)
      std::move(deny).Run(Result::kDeny);
  }

  uint64_t Begin(Delegate::AcceptCallback callback,
                 bool eligible,
                 base::TimeDelta delay) {
    if (!opted_in_ || pending_ || !eligible) {
      std::move(callback).Run(Result::kDeny);
      return 0;
    }
    const auto now = base::TimeTicks::Now();
    ready_ = now + delay;
    expires_ = now + base::Seconds(45);
    pending_ = std::move(callback);
    return ++serial_;
  }

  uint64_t pending() const { return pending_ ? serial_ : 0; }
  bool expired() const {
    return pending_ && base::TimeTicks::Now() >= expires_;
  }

  void Answer(uint64_t id, bool allow) {
    if (!pending_ || serial_ != id)
      return;
    const auto now = base::TimeTicks::Now();
    const bool approved = allow && opted_in_ && now >= ready_ && now < expires_;
    std::move(pending_).Run(approved ? Result::kAllow : Result::kDeny);
  }

 private:
  bool opted_in_ = false;
  uint64_t serial_ = 0;
  base::TimeTicks ready_, expires_;
  Delegate::AcceptCallback pending_;
};

}  // namespace aven

#endif  // AVEN_DESKTOP_CHROMIUM_DEBUGGING_CONSENT_H_

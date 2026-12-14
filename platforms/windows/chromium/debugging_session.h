#ifndef AVEN_WINDOWS_CHROMIUM_DEBUGGING_SESSION_H_
#define AVEN_WINDOWS_CHROMIUM_DEBUGGING_SESSION_H_

#include <algorithm>
#include <iterator>
#include <string>
#include <utility>

#include "aven_desktop/debugging_connection.h"
#include "aven_desktop/debugging_settings_bridge.h"
#include "base/command_line.h"
#include "base/feature_list.h"
#include "base/functional/bind.h"
#include "base/no_destructor.h"
#include "base/strings/utf_string_conversions.h"
#include "base/time/time.h"
#include "chrome/browser/browser_process.h"
#include "chrome/browser/devtools/features.h"
#include "chrome/browser/policy/developer_tools_policy_handler.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/profiles/profile_manager.h"
#include "chrome/common/pref_names.h"
#include "components/prefs/pref_service.h"
#include "content/public/browser/devtools_agent_host.h"
#include "ui/base/clipboard/scoped_clipboard_writer.h"

namespace aven {

// Chromium owns the loopback listener and all its connections. The Windows
// session owns only the opt-in and at most one unanswered approval request.
// All entry points run on Chromium's browser UI thread.
class DebuggingSession {
 public:
  using Delegate = content::DevToolsManagerDelegate;
  using Result = Delegate::AcceptConnectionResult;
  using Present = base::RepeatingCallback<bool(DebuggingRequest)>;

  DebuggingSession();
  ~DebuggingSession();
  static DebuggingSession& Get();

  static bool Allowed(bool& private_open) {
    auto* state = LocalState();
    if (!state ||
        !state->FindPreference(prefs::kDevToolsRemoteDebuggingEnabled) ||
        !state->FindPreference(prefs::kDevToolsRemoteDebuggingAllowed) ||
        !state->GetBoolean(prefs::kDevToolsRemoteDebuggingAllowed) ||
        state->IsManagedPreference(prefs::kDevToolsRemoteDebuggingEnabled) ||
        !base::FeatureList::IsEnabled(
            ::features::kDevToolsAcceptDebuggingConnections))
      return false;
    const auto* cmd = base::CommandLine::ForCurrentProcess();
    if (cmd->HasSwitch("remote-debugging-port") ||
        cmd->HasSwitch("remote-debugging-pipe"))
      return false;
    auto* manager = g_browser_process->profile_manager();
    if (!manager)
      return false;
    for (auto* profile : manager->GetLoadedProfiles()) {
      if (!profile->IsRegularProfile())
        continue;
      if (profile->HasPrimaryOTRProfile()) {
        private_open = true;
        return false;
      }
      if (policy::DeveloperToolsPolicyHandler::GetEffectiveAvailability(
              profile) == policy::DeveloperToolsAvailability::kDisallowed)
        return false;
    }
    return true;
  }

  bool Control(HWND owner,
               Present present,
               DebuggingAction action,
               DebuggingState& state) {
    state = {};
    state.allowed = Allowed(state.private_open);
    auto* prefs = LocalState();
    if (owner_ && (!state.allowed || !Enabled()))
      Stop();
    if (action == DebuggingAction::kDisable)
      Stop();
    if (!state.allowed)
      return action == DebuggingAction::kRead;
    if (action == DebuggingAction::kEnable && !owner_) {
      owner_ = owner;
      present_ = std::move(present);
      prefs->SetBoolean(prefs::kDevToolsRemoteDebuggingEnabled, true);
    }
    state.enabled = owner_ && Enabled();
    state.connected = state.enabled && connected_;
    if (state.enabled) {
      const auto address =
          content::DevToolsAgentHost::GetRemoteDebuggingServerAddress();
      if (address.starts_with("127.0.0.1:") || address.starts_with("[::1]:")) {
        const auto endpoint =
            base::UTF8ToWide("ws://" + address + "/devtools/browser");
        if (endpoint.size() >= std::size(state.endpoint))
          return false;
        std::ranges::copy(endpoint, state.endpoint);
        if (action == DebuggingAction::kCopy)
          ui::ScopedClipboardWriter(ui::ClipboardBuffer::kCopyPaste)
              .WriteText(base::WideToUTF16(endpoint));
      }
    }
    if (action == DebuggingAction::kCopy)
      return state.endpoint[0] != 0;
    if (action == DebuggingAction::kEnable)
      return state.enabled;
    return true;
  }

  bool DenyForWindow(HWND foreground) {
    if (!pending_ || !foreground ||
        (owner_ != foreground && GetWindow(foreground, GW_OWNER) != owner_))
      return false;
    Answer(serial_, false);
    return true;
  }

  void OwnerClosed(HWND owner) {
    if (owner_ && owner_ == owner)
      Stop();
  }

  void Connected(bool connected) { connected_ = connected; }

  void Request(Delegate::AcceptCallback callback) {
    if (pending_ || !Active()) {
      std::move(callback).Run(Result::kDeny);
      return;
    }
    pending_ = std::move(callback);
    const uint64_t id = ++serial_;
    ready_ = base::TimeTicks::Now() + base::Milliseconds(600);
    auto present = present_;
    if (!present.Run({id, Pending, Answer}))
      Answer(id, false);
  }

 private:
  static PrefService* LocalState() {
    return g_browser_process && !g_browser_process->IsShuttingDown()
               ? g_browser_process->local_state()
               : nullptr;
  }

  static bool Enabled() {
    auto* state = LocalState();
    return state && state->GetBoolean(prefs::kDevToolsRemoteDebuggingEnabled);
  }

  bool Active() const {
    bool private_open = false;
    return owner_ && IsWindow(owner_) && IsWindowVisible(owner_) &&
           IsWindowEnabled(owner_) && !IsIconic(owner_) &&
           Allowed(private_open) && Enabled();
  }

  static bool Pending(uint64_t id) {
    auto& session = Get();
    return session.pending_ && session.serial_ == id && session.Active();
  }

  static void Answer(uint64_t id, bool allow) {
    auto& session = Get();
    if (!session.pending_ || session.serial_ != id)
      return;
    const bool approved =
        allow && base::TimeTicks::Now() >= session.ready_ && session.Active();
    std::move(session.pending_).Run(approved ? Result::kAllow : Result::kDeny);
  }

  void Stop() {
    if (!owner_)
      return;
    owner_ = nullptr;
    present_.Reset();
    connected_ = false;
    auto deny = std::move(pending_);
    auto* state = LocalState();
    if (state &&
        !state->IsManagedPreference(prefs::kDevToolsRemoteDebuggingEnabled))
      state->ClearPref(prefs::kDevToolsRemoteDebuggingEnabled);
    if (deny)
      std::move(deny).Run(Result::kDeny);
  }

  HWND owner_ = nullptr;
  Present present_;
  uint64_t serial_ = 0;
  base::TimeTicks ready_;
  Delegate::AcceptCallback pending_;
  bool connected_ = false;
};

}  // namespace aven

#endif  // AVEN_WINDOWS_CHROMIUM_DEBUGGING_SESSION_H_

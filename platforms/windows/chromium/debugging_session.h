#ifndef AVEN_WINDOWS_CHROMIUM_DEBUGGING_SESSION_H_
#define AVEN_WINDOWS_CHROMIUM_DEBUGGING_SESSION_H_

#include <algorithm>
#include <iterator>
#include <string>
#include <utility>

#include "aven_desktop/debugging_connection.h"
#include "aven_desktop/debugging_consent.h"
#include "aven_desktop/debugging_settings_bridge.h"
#include "aven_desktop/desktop.h"
#include "base/functional/bind.h"
#include "base/no_destructor.h"
#include "base/strings/utf_string_conversions.h"
#include "base/time/time.h"
#include "base/timer/timer.h"
#include "chrome/browser/browser_process.h"
#include "chrome/common/pref_names.h"
#include "components/prefs/pref_change_registrar.h"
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
    if (!DebuggingConsent::Allowed(LocalState()))
      return false;
    return DebuggingConsent::ProfilesAllowed(private_open);
  }

  bool Control(HWND owner,
               Present present,
               DebuggingAction action,
               DebuggingState& state) {
    state = {};
    state.allowed = owner && IsWindow(owner) &&
                    !Desktop::ApplicationQuitPending() &&
                    Allowed(state.private_open);
    auto* prefs = LocalState();
    if (owner_ && (!state.allowed || !consent_.enabled(prefs)))
      Stop();
    if (action == DebuggingAction::kDisable)
      Stop();
    if (!state.allowed)
      return action == DebuggingAction::kRead;
    if (action == DebuggingAction::kEnable && !owner_) {
      owner_ = owner;
      present_ = std::move(present);
      consent_.Enable(prefs);
      if (!consent_.enabled(prefs)) {
        Stop();
        return false;
      }
      // Keep watching even when the Settings window is gone. Profile policy
      // and private-window changes have no local-state notification.
      preferences_.Init(prefs);
      auto refresh = base::BindRepeating(&DebuggingSession::Refresh,
                                         base::Unretained(this));
      preferences_.Add(prefs::kDevToolsRemoteDebuggingAllowed, refresh);
      preferences_.Add(prefs::kDevToolsRemoteDebuggingEnabled, refresh);
      watch_.Start(FROM_HERE, base::Milliseconds(500), refresh);
    }
    state.enabled = owner_ && consent_.enabled(prefs);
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
    if (!consent_.pending() || !foreground ||
        (owner_ != foreground && GetWindow(foreground, GW_OWNER) != owner_))
      return false;
    Answer(consent_.pending(), false);
    return true;
  }

  void OwnerClosed(HWND owner) {
    if (owner_ && owner_ == owner)
      Stop();
  }

  void Connected(bool connected) { connected_ = owner_ && connected; }

  void Request(Delegate::AcceptCallback callback) {
    Refresh();
    const auto id =
        consent_.Begin(std::move(callback), Active(), base::Milliseconds(600));
    if (!id)
      return;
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

  void Refresh() {
    bool private_open = false;
    if (owner_ && (!IsWindow(owner_) || !Allowed(private_open) ||
                   !consent_.enabled(LocalState()))) {
      Stop();
      return;
    }
    if (consent_.pending() && (consent_.expired() || !Active()))
      consent_.Answer(consent_.pending(), false);
  }

  bool Active() const {
    bool private_open = false;
    return owner_ && IsWindow(owner_) && IsWindowVisible(owner_) &&
           IsWindowEnabled(owner_) && !IsIconic(owner_) &&
           !Desktop::ApplicationQuitPending() && Allowed(private_open) &&
           consent_.enabled(LocalState());
  }

  static bool Pending(uint64_t id) {
    auto& session = Get();
    if (!id || session.consent_.pending() != id)
      return false;
    session.Refresh();
    return session.consent_.pending() == id;
  }

  static void Answer(uint64_t id, bool allow) {
    auto& session = Get();
    session.consent_.Answer(id, allow && Pending(id));
  }

  void Stop() {
    if (!owner_)
      return;
    owner_ = nullptr;
    watch_.Stop();
    preferences_.Reset();
    present_.Reset();
    connected_ = false;
    consent_.Stop(LocalState());
  }

  HWND owner_ = nullptr;
  Present present_;
  DebuggingConsent consent_;
  PrefChangeRegistrar preferences_;
  base::RepeatingTimer watch_;
  bool connected_ = false;
};

}  // namespace aven

#endif  // AVEN_WINDOWS_CHROMIUM_DEBUGGING_SESSION_H_

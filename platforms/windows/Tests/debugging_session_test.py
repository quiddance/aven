"""Exercise Aven's Windows debugging session with controlled policy, clock and dialog peers."""

import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

WINDOWS = Path(__file__).resolve().parents[1]
NATIVE = WINDOWS / "chromium"


def body(name):
    return (NATIVE / name).read_text().split("namespace aven {", 1)[1].split("}  // namespace aven")[0]


class DebuggingSessionTests(unittest.TestCase):
    def test_session(self):
        compiler = os.environ.get("CXX") or shutil.which("clang++")
        self.assertIsNotNone(compiler)
        source = PEERS + body("debugging_settings_bridge.h") + body("debugging_session.h") + CASES
        with tempfile.TemporaryDirectory(prefix="aven-debugging-") as temp:
            exe = Path(temp) / "session"
            subprocess.run(
                [compiler, "-std=c++20", "-Wall", "-Wextra", "-Werror", "-x", "c++", "-", "-o", str(exe)],
                input=source,
                text=True,
                check=True,
            )
            subprocess.run([exe], check=True, timeout=10)


PEERS = r"""
#include <algorithm>
#include <cassert>
#include <cstdint>
#include <functional>
#include <string>
#include <utility>
#include <vector>
using HWND = void*;
constexpr int GW_OWNER = 4;
HWND GetWindow(HWND, int) { return nullptr; }
bool IsWindow(HWND h) { return h; }
bool IsWindowVisible(HWND) { return true; }
bool IsWindowEnabled(HWND) { return true; }
bool IsIconic(HWND) { return false; }
namespace prefs { enum Key { kDevToolsRemoteDebuggingAllowed, kDevToolsRemoteDebuggingEnabled }; }
struct PrefService {
  bool allowed = true, enabled = false, managed = false;
  bool FindPreference(prefs::Key) { return true; }
  bool GetBoolean(prefs::Key k) { return k == prefs::kDevToolsRemoteDebuggingAllowed ? allowed : enabled; }
  bool IsManagedPreference(prefs::Key) { return managed; }
  void SetBoolean(prefs::Key, bool value) { enabled = value; }
  void ClearPref(prefs::Key) { enabled = false; }
};
struct Profile {
  bool private_open = false;
  bool IsRegularProfile() { return true; }
  bool HasPrimaryOTRProfile() { return private_open; }
};
namespace policy {
enum class DeveloperToolsAvailability { kAllowed, kDisallowed };
struct DeveloperToolsPolicyHandler {
  static inline auto policy = DeveloperToolsAvailability::kAllowed;
  static auto GetEffectiveAvailability(Profile*) { return policy; }
};
}
struct Process {
  PrefService state;
  Profile profile;
  bool closing = false;
  bool IsShuttingDown() { return closing; }
  PrefService* local_state() { return &state; }
  Process* profile_manager() { return this; }
  std::vector<Profile*> GetLoadedProfiles() { return {&profile}; }
} process, *g_browser_process = &process;
namespace features { constexpr int kDevToolsAcceptDebuggingConnections = 1; }
namespace base {
struct FeatureList { static bool IsEnabled(int) { return true; } };
struct CommandLine {
  std::string option;
  static CommandLine* ForCurrentProcess() { static CommandLine command; return &command; }
  bool HasSwitch(const char* name) const { return option == name; }
};
struct TimeTicks {
  static inline int now = 0;
  int value = 0;
  static TimeTicks Now() { return {now}; }
  TimeTicks operator+(int delta) { return {value + delta}; }
  bool operator>=(TimeTicks other) { return value >= other.value; }
};
int Milliseconds(int ms) { return ms; }
template<class F> struct RepeatingCallback;
template<class T> struct RepeatingCallback<bool(T)> {
  std::function<bool(T)> call;
  void Reset() { call = nullptr; }
  bool Run(T request) { return call(request); }
};
std::wstring UTF8ToWide(const std::string& s) { return {s.begin(),s.end()}; }
std::wstring WideToUTF16(std::wstring s) { return s; }
}
namespace ui {
enum class ClipboardBuffer { kCopyPaste };
struct ScopedClipboardWriter {
  static inline std::wstring value;
  explicit ScopedClipboardWriter(ClipboardBuffer) {}
  void WriteText(std::wstring s) { value = s; }
};
}
namespace content {
struct DevToolsAgentHost {
  static inline std::string address;
  static std::string GetRemoteDebuggingServerAddress() { return address; }
};
struct DevToolsManagerDelegate {
  enum class AcceptConnectionResult { kAllow, kDeny };
  struct AcceptCallback {
    std::function<void(AcceptConnectionResult)> call;
    AcceptCallback() = default;
    AcceptCallback(std::function<void(AcceptConnectionResult)> f) : call(std::move(f)) {}
    AcceptCallback(AcceptCallback&& other) : call(std::exchange(other.call, nullptr)) {}
    AcceptCallback& operator=(AcceptCallback&& other) {
      call = std::exchange(other.call, nullptr);
      return *this;
    }
    explicit operator bool() const { return bool(call); }
    void Run(AcceptConnectionResult result) { std::exchange(call, nullptr)(result); }
  };
};
}
"""

CASES = r"""
DebuggingSession::DebuggingSession() = default;
DebuggingSession::~DebuggingSession() = default;
DebuggingSession& DebuggingSession::Get() { static DebuggingSession s; return s; }

int main() {
  using A = DebuggingAction;
  using R = DebuggingSession::Result;
  auto& session = DebuggingSession::Get();
  DebuggingRequest dialog{};
  DebuggingState state{};
  auto control = [&](A action) {
    return session.Control(&process, {[&](DebuggingRequest r) { dialog = r; return true; }}, action, state);
  };
  std::vector<R> results;
  auto request = [&] { session.Request({[&](R result) { results.push_back(result); }}); };
  request();
  assert(results == std::vector{R::kDeny});
  process.state.managed = true;
  assert(!control(A::kEnable));
  process.state.managed = false;
  for (const auto* flag : {"remote-debugging-port","remote-debugging-pipe"}) {
    base::CommandLine::ForCurrentProcess()->option = flag;
    assert(!control(A::kEnable));
  }
  base::CommandLine::ForCurrentProcess()->option.clear();
  process.profile.private_open = true;
  assert(!control(A::kEnable) && state.private_open);
  process.profile.private_open = false;
  assert(control(A::kEnable) && state.enabled && !state.endpoint[0]);
  assert(!control(A::kCopy));
  content::DevToolsAgentHost::address = "127.0.0.1:12345";
  assert(control(A::kCopy));
  assert(ui::ScopedClipboardWriter::value == L"ws://127.0.0.1:12345/devtools/browser");
  request();
  dialog.answer(dialog.token,true);
  assert(results.size() == 2 && results.back() == R::kDeny);
  request();
  auto stale = dialog;
  assert(!session.DenyForWindow(&state));
  session.OwnerClosed(&state);
  assert(dialog.pending(dialog.token));
  session.OwnerClosed(&process);
  assert(!process.state.enabled && !dialog.pending(dialog.token));
  assert(results.size() == 3 && results.back() == R::kDeny);
  assert(control(A::kEnable));
  request();
  base::TimeTicks::now += 650;
  stale.answer(stale.token,true);
  assert(results.size() == 3 && dialog.pending(dialog.token));
  process.state.allowed = false;
  dialog.answer(dialog.token,true);
  assert(results.size() == 4 && results.back() == R::kDeny);
  assert(control(A::kRead) && !state.allowed && !state.enabled);
  process.state.allowed = true;
  assert(control(A::kEnable));
  request();
  base::TimeTicks::now += 650;
  dialog.answer(dialog.token,true);
  dialog.answer(dialog.token,true);
  assert(results.size() == 5 && results.back() == R::kAllow);
  request();
  assert(session.DenyForWindow(&process));
  assert(!session.DenyForWindow(&process));
  assert(results.size() == 6 && results.back() == R::kDeny);
  assert(control(A::kDisable) && !state.enabled && !state.endpoint[0]);
}
"""

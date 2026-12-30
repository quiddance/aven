"""Exercise Aven's desktop consent adapters with controlled policy, clock and dialog peers."""

import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

WINDOWS = Path(__file__).resolve().parents[1]
NATIVE = WINDOWS / "chromium"
SHARED = WINDOWS.parent / "desktop/chromium"


def body(name, folder=NATIVE):
    return (folder / name).read_text().split("namespace aven {", 1)[1].split("}  // namespace aven")[0]


class DebuggingSessionTests(unittest.TestCase):
    def test_session(self):
        window = (NATIVE / "window.cc").read_text()
        constructors = window[
            window.index("DebuggingConsent::DebuggingConsent()") : window.index(
                "DebuggingSession& DebuggingSession::Get()"
            )
        ]
        source = (
            PEERS
            + body("debugging_settings_bridge.h")
            + body("debugging_consent.h", SHARED)
            + body("debugging_session.h")
            + constructors
            + CASES
        )
        self.run_fixture(source, "c++")

    def test_winui_owner_and_conflicting_modal(self):
        approval = (WINDOWS / "WinUI/DebuggingApproval.h").read_text()
        current = approval[
            approval.index("bool DebuggingPromptCurrent(") : approval.index("bool ShowDebuggingApproval(")
        ]
        self.run_fixture(PEERS + WINUI_PEERS + current + WINUI_CASES, "c++")

    @unittest.skipUnless(sys.platform == "darwin", "Foundation required")
    def test_macos_sheet(self):
        engine = (WINDOWS.parent / "macos/chromium/embedder/aven_engine.mm").read_text()

        # Only top-level methods close at column zero. Select each consent method
        # independently so unrelated engine methods can move between them.
        def definition(signature):
            start = engine.index("\n" + signature + "\n") + 1
            end = engine.index("\n}\n", start) + 3
            return engine[start:end]

        state = "".join(
            definition(signature)
            for signature in (
                "- (BOOL)remoteDebuggingAllowed {",
                "- (BOOL)debuggingListenerEnabled {",
                "- (BOOL)remoteDebuggingEnabled {",
                "- (void)setRemoteDebuggingEnabled:(BOOL)enabled {",
                "- (NSString*)remoteDebuggingAddress {",
                "- (void)reportDebuggingState {",
            )
        )
        constructors = engine[
            engine.index("aven::DebuggingConsent::DebuggingConsent()") : engine.index(
                "bool AvenRequestDebuggingConnection("
            )
        ]
        source = (
            PEERS
            + "namespace aven {"
            + body("debugging_consent.h", SHARED)
            + "}\n"
            + MAC_PEERS
            + state
            + "@end\n"
            + constructors
            + definition("bool AvenRequestDebuggingConnection(")
            + MAC_CASES
        )
        self.run_fixture(source, "objective-c++", "-fobjc-arc", "-framework", "Foundation")

    def run_fixture(self, source, language, *flags):
        compiler = os.environ.get("CXX") or shutil.which("clang++")
        self.assertIsNotNone(compiler)
        with tempfile.TemporaryDirectory(prefix="aven-debugging-") as temp:
            exe = Path(temp) / "session"
            subprocess.run(
                [compiler, "-std=c++20", "-Wall", "-Wextra", "-Werror", "-x", language, "-", *flags, "-o", str(exe)],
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
#define FROM_HERE 0
using HWND = void*;
struct Desktop {
  static inline bool quitting = false;
  static bool ApplicationQuitPending() { return quitting; }
};
struct PrefChangeRegistrar {
  static inline std::function<void()> updated;
  void Init(void*) {}
  void Add(int, std::function<void()> callback) { updated = callback; }
  void Reset() { updated = nullptr; }
};
enum { GW_OWNER = 4 };
HWND GetWindow(HWND, int) { return nullptr; }
bool IsWindow(HWND h) { return h; }
bool IsWindowVisible(HWND) { return true; }
bool IsWindowEnabled(HWND) { return true; }
bool minimized = false;
bool IsIconic(HWND) { return minimized; }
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
  bool regular = true;
  bool IsRegularProfile() { return regular; }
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
namespace features { enum { kDevToolsAcceptDebuggingConnections = 1 }; }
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
  TimeTicks operator+(int delta) const { return {value + delta}; }
  bool operator>=(TimeTicks other) const { return value >= other.value; }
  bool operator<(TimeTicks other) const { return value < other.value; }
};
using TimeDelta = int;
int Milliseconds(int ms) { return ms; }
int Seconds(int s) { return s * 1000; }
template<class T> T* Unretained(T* value) { return value; }
template<class T> auto BindRepeating(void (T::*method)(), T* object) {
  return [=] { (object->*method)(); };
}
struct RepeatingTimer {
  static inline std::function<void()> tick;
  void Start(int, int, std::function<void()> callback) { tick = callback; }
  void Stop() { tick = nullptr; }
};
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
DebuggingSession& DebuggingSession::Get() { static DebuggingSession s; return s; }

int main() {
  using A = DebuggingAction;
  using R = DebuggingSession::Result;
  auto& session = DebuggingSession::Get();
  DebuggingRequest dialog{};
  DebuggingState state{};
  bool can_present = true;
  auto control = [&](A action) {
    return session.Control(&process, {[&](DebuggingRequest r) { dialog = r; return can_present; }}, action, state);
  };
  std::vector<R> results;
  auto request = [&] { session.Request({[&](R result) { results.push_back(result); }}); };
  request();
  assert(results == std::vector{R::kDeny});
  process.profile.regular = false;
  assert(!control(A::kEnable) && !state.allowed);
  process.profile.regular = true;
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
  request();
  auto disabled = dialog;
  assert(control(A::kDisable) && !state.enabled && !state.endpoint[0]);
  assert(results.size() == 7 && results.back() == R::kDeny && !disabled.pending(disabled.token));
  assert(!base::RepeatingTimer::tick && !PrefChangeRegistrar::updated);
  can_present = false;
  assert(control(A::kEnable));
  request();
  assert(results.size() == 8 && results.back() == R::kDeny);
  can_present = true;
  request();
  auto first = dialog;
  request();
  assert(results.size() == 9 && results.back() == R::kDeny && first.pending(first.token));
  // Expiry is enforced on completion even when no timer has fired.
  base::TimeTicks::now += 45000;
  first.answer(first.token, true);
  assert(!first.pending(first.token));
  assert(results.size() == 10 && results.back() == R::kDeny);
  request();
  base::TimeTicks::now += 45001;
  base::RepeatingTimer::tick();
  assert(results.size() == 11 && results.back() == R::kDeny);
  request();
  Desktop::quitting = true;
  base::TimeTicks::now += 600;
  assert(!dialog.pending(dialog.token));
  dialog.answer(dialog.token, true);
  assert(results.size() == 12 && results.back() == R::kDeny);
  Desktop::quitting = false;
  request();
  minimized = true;
  base::RepeatingTimer::tick();
  minimized = false;
  assert(results.size() == 13 && results.back() == R::kDeny);
  // Revocation while Settings is closed must end this opt-in permanently.
  for (int mode = 0; mode < 5; ++mode) {
    assert(control(A::kEnable));
    request();
    const auto prior = results.size();
    if (mode == 0) process.state.allowed = false;
    if (mode == 1) process.state.managed = true;
    if (mode == 2) process.state.enabled = false;
    if (mode == 3) process.profile.private_open = true;
    if (mode == 4) policy::DeveloperToolsPolicyHandler::policy = policy::DeveloperToolsAvailability::kDisallowed;
    auto refresh = mode < 3 ? PrefChangeRegistrar::updated : base::RepeatingTimer::tick;
    refresh();
    assert(!process.state.enabled && !dialog.pending(dialog.token));
    process.state.allowed = true;
    process.state.managed = process.profile.private_open = false;
    policy::DeveloperToolsPolicyHandler::policy = policy::DeveloperToolsAvailability::kAllowed;
    base::TimeTicks::now += 650;
    dialog.answer(dialog.token, true);
    assert(results.size() == prior + 1 && results.back() == R::kDeny);
    request();
    assert(results.size() == prior + 2 && results.back() == R::kDeny);
    assert(control(A::kRead) && state.allowed && !state.enabled && !state.endpoint[0]);
  }
  assert(control(A::kEnable));
  request();
  process.closing = true;
  auto refresh = base::RepeatingTimer::tick;
  refresh();
  assert(!dialog.pending(dialog.token) && results.back() == R::kDeny);
  // A previous session's pref alone cannot opt in a new owner.
  process.closing = false;
  assert(control(A::kRead) && !state.enabled && !state.endpoint[0]);
  request();
  assert(results.back() == R::kDeny);
}
"""

WINUI_PEERS = r"""
struct ShortcutRouteKey { HWND window; };
struct Popup {
  int id;
  bool IsOpen() const { return id != 0; }
  bool operator==(const Popup&) const = default;
};
struct ApplicationQuitDialog { int root; Popup popup; };
int ApplicationQuitRoot(ShortcutRouteKey) { return 42; }
bool pinned_browser_application = true, regular_window_application_quitting = false;
std::vector<int> application_quit_dialogs;
struct VisualTreeHelper {
  static inline std::vector<Popup> open;
  static const auto& GetOpenPopupsForXamlRoot(int) { return open; }
};
"""

WINUI_CASES = r"""
int main() {
  ApplicationQuitDialog overlay{42, {1}};
  ShortcutRouteKey source{&process};
  VisualTreeHelper::open = {overlay.popup};
  assert(DebuggingPromptCurrent(source, overlay));
  VisualTreeHelper::open.push_back({2});
  assert(!DebuggingPromptCurrent(source, overlay));
  VisualTreeHelper::open.pop_back();
  regular_window_application_quitting = true;
  assert(!DebuggingPromptCurrent(source, overlay));
  regular_window_application_quitting = false;
  application_quit_dialogs.push_back(3);
  assert(!DebuggingPromptCurrent(source, overlay));
  application_quit_dialogs.clear();
  minimized = true;
  assert(!DebuggingPromptCurrent(source, overlay));
  minimized = false;
  ++overlay.root;
  assert(!DebuggingPromptCurrent(source, overlay));
}
"""

MAC_PEERS = r"""
#import <Foundation/Foundation.h>
namespace base {
NSString* SysUTF8ToNSString(std::string s) { return [NSString stringWithUTF8String:s.c_str()]; }
}
constexpr int NSModalResponseCancel = 0;
@interface NSWindow : NSObject
@property BOOL isVisible, isMiniaturized;
@property NSWindow* attachedSheet;
@property (weak) NSWindow* sheetParent;
- (void)makeKeyAndOrderFront:(id)sender;
- (void)endSheet:(NSWindow*)sheet returnCode:(int)code;
@end
@implementation NSWindow
- (void)makeKeyAndOrderFront:(id)sender {}
- (void)endSheet:(NSWindow*)sheet returnCode:(int)code {
  assert(sheet && sheet == self.attachedSheet && code == NSModalResponseCancel);
  self.attachedSheet = nil;
  sheet.sheetParent = nil;
}
@end
@interface Host : NSObject
@property NSWindow* mainWindow;
@property NSWindow* keyWindow;
- (void)activateIgnoringOtherApps:(BOOL)yes;
- (void)debuggingDidChange;
@end
@implementation Host
- (void)activateIgnoringOtherApps:(BOOL)yes {}
- (void)debuggingDidChange {}
@end
Host* NSApp;
void (^reply)(NSString*);
NSWindow* (*show_web_prompt_ui)(NSWindow*,NSString*,NSString*,NSString*,NSString*,NSString*,NSString*,BOOL,BOOL,
                                void (^)(NSString*)) =
  [](NSWindow* owner, NSString*, NSString*, NSString*, NSString*, NSString*, NSString*, BOOL, BOOL,
     void (^completion)(NSString*)) -> NSWindow* {
    reply = completion;
    NSWindow* sheet = [NSWindow new];
    sheet.sheetParent = owner;
    owner.attachedSheet = sheet;
    return sheet;
  };
@interface AVEngineImpl : NSObject {
 @public
  BOOL _privateProfile, _privateSession, _shuttingDown, _reportedDebugging, _reportedDebuggingAllowed;
  NSString* _reportedDebuggingAddress;
  NSTimer* _debuggingTimer;
  Host* _eventSink;
  aven::DebuggingConsent _debuggingConsent;
  __weak NSWindow* _debuggingSheet;
}
@property BOOL remoteDebuggingEnabled;
- (void)reportDebuggingState;
@end
AVEngineImpl* active_engine;
@implementation AVEngineImpl
"""

MAC_CASES = r"""
int main() {
  @autoreleasepool {
    using Delegate = content::DevToolsManagerDelegate;
    using Result = Delegate::AcceptConnectionResult;
    std::vector<Result> results;
    NSApp = [Host new];
    NSWindow* window = [NSWindow new];
    window.isVisible = YES;
    NSApp.mainWindow = window;
    auto request = [&] {
      Delegate::AcceptCallback callback{[&](Result r) { results.push_back(r); }};
      assert(AvenRequestDebuggingConnection(callback));
    };
    request();
    assert(results.size() == 1 && results.back() == Result::kDeny);
    active_engine = [AVEngineImpl new];
    auto* engine = active_engine;
    content::DevToolsAgentHost::address = "127.0.0.1:12345";
    engine.remoteDebuggingEnabled = YES;
    request();
    assert(window.attachedSheet && results.size() == 1);
    auto stale = reply;
    process.state.allowed = false;
    [engine reportDebuggingState];
    assert(!window.attachedSheet && !process.state.enabled && !engine.remoteDebuggingAddress.length);
    assert(results.size() == 2 && results.back() == Result::kDeny);
    process.state.allowed = true;
    [engine reportDebuggingState];
    request();
    assert(!window.attachedSheet && results.size() == 3 && results.back() == Result::kDeny);
    engine.remoteDebuggingEnabled = YES;
    request();
    base::TimeTicks::now += 600;
    stale(@"Allow");
    assert(results.size() == 3 && window.attachedSheet);
    window.attachedSheet = nil;
    reply(@"Allow");
    assert(results.size() == 4 && results.back() == Result::kAllow);
    request();
    base::TimeTicks::now += 45000;
    [engine reportDebuggingState];
    assert(!window.attachedSheet && results.size() == 5 && results.back() == Result::kDeny);
    engine->_privateSession = YES;
    request();
    assert(!window.attachedSheet && results.size() == 6 && results.back() == Result::kDeny);
    engine->_privateSession = NO;
    request();
    engine->_shuttingDown = YES;
    [engine reportDebuggingState];
    assert(!window.attachedSheet && results.size() == 7 && results.back() == Result::kDeny);
  }
}
"""

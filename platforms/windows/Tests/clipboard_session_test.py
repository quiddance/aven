"""Run the Windows clipboard history and owner callbacks against synthetic peers.

The classifier is AvenCore's actual Swift ABI. No browser, Win32 clipboard,
profile, file export or real-time delay is needed. Run on the macOS build host
with python3 -B -m platforms.windows.Tests.clipboard_session_test.
"""

import subprocess
import tempfile
from pathlib import Path

from platforms.windows.Tests.application_quit_test import body

ROOT = Path(__file__).resolve().parents[3]
WINDOWS = ROOT / "platforms/windows"


def main() -> None:
    service = (WINDOWS / "chromium/media_service.h").read_text()
    native = (WINDOWS / "chromium/media_panel_native.h").read_text()
    panel = (WINDOWS / "WinUI/MediaPanel.h").read_text()
    # Only a gesture can stage a protected image. Idle polling must not
    # materialize any image, even while Media is open.
    assert "PrepareNativePrivateMediaExport" not in body(native, "void PollNativeMedia()")
    assert "PrepareNativePrivateMediaExport" in body(native, "bool RunNativeMedia(")
    spaces = (WINDOWS / "chromium/spaces_manager_native.h").read_text()
    assert "SyncClipboardSpace(accessible);" in body(spaces, "void UpdateNativeSpaceAccess(")
    parts = {
        "SYNC_SPACE": body(spaces, "void SyncClipboardSpace("),
        "HISTORY": "\n".join(
            [
                body(service, "inline bool MediaForegroundIsPrivate("),
                service[
                    service.index("inline constexpr double kUnclassified") : service.index(
                        "inline std::wstring MediaKind"
                    )
                ],
                service[
                    service.index("using MediaClipboardPolicy") : service.index("inline MediaClipboardSnapshot Capture")
                ],
                body(service, "class MediaClipboardHistory {") + ";",
            ]
        ),
        "OWNER_CALLBACK": body(native, "void UpdateNativeClipboardOwner("),
        "READ_CLIP": body(service, "inline MediaClipboardSnapshot CaptureMediaClipboard("),
        "NOTIFY": body(native, "void NotifyNativeClipboardChanged("),
        "EXPIRE": body(native, "void ExpireNativeClipboard("),
        "REPLY": body(
            native,
            "[](base::WeakPtr<WindowsWindow> owner,\n                   std::weak_ptr<windows::MediaClipboardHistory>",
        ),
        "FINISH": body(panel, "void FinishClipboardUpdate("),
        "ANNOUNCE": body(panel, "void AnnounceClipboardCount("),
    }
    code = r"""
#include <algorithm>
#include <atomic>
#include <cassert>
#include <cstdint>
#include <filesystem>
#include <map>
#include <memory>
#include <optional>
#include <set>
#include <string>
#include <vector>
using HWND = const int*;
using UINT_PTR = uintptr_t;
using DWORD = uint32_t;
constexpr int GA_ROOTOWNER = 1, GW_OWNER = 2;
HWND active = nullptr;
std::map<HWND, HWND> parents;
HWND GetForegroundWindow() { return active; }
HWND GetWindow(HWND window, int) { return parents[window]; }
HWND GetAncestor(HWND window, int) {
  while (parents[window]) window = parents[window];
  return window;
}
extern "C" double aven_core_clipboard_temporary_lifetime(const char*, uint64_t);
namespace base { template<typename T> using WeakPtr = T*; }
namespace windows {
double now = 10;
double MediaNow() { return now; }
std::string MediaUTF8(const std::wstring& text) {
  return {text.begin(), text.end()};  // ASCII fixtures
}
HISTORY
// In-memory substitutes only. Simulate a change as the COM object is acquired.
DWORD synthetic_sequence = 1;
bool race = false;
int reads = 0;
DWORD GetClipboardSequenceNumber() { return synthetic_sequence; }
struct IDataObject {};
namespace Microsoft::WRL {
template<class T> struct ComPtr {
  T object;
  T* Get() { return &object; }
  explicit operator bool() const { return true; }
};
}
bool SUCCEEDED(bool value) { return value; }
bool OleGetClipboard(Microsoft::WRL::ComPtr<IDataObject>*) {
  if (race) ++synthetic_sequence;
  return true;
}
std::vector<MediaRecord> ReadMediaClipboard(IDataObject&) { ++reads; return {}; }
READ_CLIP
}
using namespace windows;
struct WindowsWindow {
  std::shared_ptr<MediaClipboardHistory> native_clipboard_;
  HWND host_;
  std::string profile;
  bool native_space_locked_ = false, primary_ready_ = false, regular_child_ready_ = false;
  struct { bool bound = true; uint64_t privacy_preview = 0; } native_media_{};
  struct { HWND window = nullptr; } private_key_{};
  DWORD sequence = 0;
  uint64_t pending = 0;
  double expiry = 0;
  size_t updates = 0;
  static std::map<int, WindowsWindow*>& LegacyCallbacks() {
    static std::map<int, WindowsWindow*> registry;
    return registry;
  }
  std::string PinnedLibraryProfileID() const { return profile; }
  DWORD NativeClipboardSequence() const { return sequence; }
  bool NativeMediaProfileAccessible(const std::string& value) const {
    return value == profile && !native_space_locked_;
  }
  bool FindNativeMedia(bool priv, uint64_t token) const {
    return !priv && std::ranges::any_of(native_clipboard_->entries,
      [token](const auto& item) { return item.token == token && (!item.expires || item.expires > now); });
  }
  void ScheduleNativeClipboardExpiry() { expiry = native_clipboard_->NextExpiry(); }
  void PruneNativeMediaExports(double) { if (!FindNativeMedia(false, pending)) pending = 0; }
  void CloseNativeMediaPreview(bool priv, bool immediate) {
    assert(!priv && immediate);
    native_media_.privacy_preview = 0;
  }
  void PublishNativeMedia(bool priv) { assert(!priv); ++updates; }
  OWNER_CALLBACK
  SYNC_SPACE
  NOTIFY
  EXPIRE
};

namespace Automation::Peers {
enum class AutomationNotificationKind { Other };
enum class AutomationNotificationProcessing { MostRecent };
std::vector<std::wstring> spoken;
struct FrameworkElementAutomationPeer {
  static auto FromElement(int) { return FrameworkElementAutomationPeer{}; }
  static auto CreatePeerForElement(int) { return FromElement(0); }
  explicit operator bool() const { return true; }
  void RaiseNotificationEvent(AutomationNotificationKind, AutomationNotificationProcessing,
                              std::wstring message, const wchar_t*) { spoken.push_back(message); }
};
}
enum class FocusState { Programmatic };
int focus = -1;
struct Button {
  int id;
  void Focus(FocusState) const { focus = id; }
  operator int() const { return id; }
};
struct UIElement {
  int id;
  template<class T> T as() const { return T{id}; }
};
struct Panel {
  struct { bool IsLoaded() const { return true; } } root_;
  HWND owner_ = nullptr;
  bool preview_open_ = false;
  std::shared_ptr<int> lifetime_ = std::make_shared<int>(1);
  Button options_{0};
  FINISH
  bool paused_ = false;
  std::wstring query_, last_clipboard_status_;
  ANNOUNCE
};
int main() {
  CaptureMediaClipboard(2);
  assert(reads == 0);
  race = true;
  CaptureMediaClipboard(1);
  assert(reads == 0);
  race = false;
  CaptureMediaClipboard(2);
  assert(reads == 1);
  int first, second, priv, popup, nested, external;
  auto h = std::make_shared<MediaClipboardHistory>();
  WindowsWindow a{h, &first, "one"}, b{h, &second, "two"};
  b.private_key_.window = &priv;
  WindowsWindow::LegacyCallbacks() = {{1,&a}, {2,&b}};
  parents = {{&nested,&popup}, {&popup,&priv}, {&priv,&second}};
  auto reply = REPLY;
  auto copy = [&](WindowsWindow& owner, DWORD seq, MediaRecord item, double at) {
    owner.sequence = seq;
    owner.UpdateNativeClipboardOwner(seq);
    if (!h->CanRead(owner.host_, seq)) return;
    MediaClipboardSnapshot snap{seq,{item},at};
    ClassifyMediaClipboard(snap, aven_core_clipboard_temporary_lifetime);
    reply(&owner,h,owner.profile,h->capture_generation,seq,std::move(snap));
  };
  MediaRecord paragraph, code, image, file;
  paragraph.text = L"ordinary fixture paragraph";
  code.text = L"123456";
  image.image = {1,2,3};
  file.path = "/synthetic/report.txt"; file.identity = "fixture"; file.title = L"report.txt";
  {
    auto state = std::make_shared<MediaClipboardHistory>();
    WindowsWindow foreground{state, &first, "one"}, other{state, &second, "two"};
    state->ActivateRegular(&first, "one", 51);
    const auto before = state->capture_generation;
    foreground.profile = "protected";
    foreground.sequence = 51;
    foreground.SyncClipboardSpace(true);
    foreground.sequence = 52; // copy in protected B between polls
    other.SyncClipboardSpace(true);
    assert(state->active_owner == &first && state->active_profile == "protected");
    foreground.profile = "one";
    foreground.SyncClipboardSpace(true);
    state->Prune({"one"}); // lock B before next poll
    assert(state->capture_generation != before && !state->CanRead(&first,52));
    assert(state->entries.empty() && state->CanRead(&first,53));
  }
  active = &first;
  copy(a,1,paragraph,10); // pre-session sequence
  assert(h->entries.empty());
  copy(a,2,paragraph,10);
  auto original = h->entries.front().token;
  copy(a,3,paragraph,10);
  assert(h->entries.size() == 1 && h->entries.front().token != original);
  active = &second;
  a.UpdateNativeClipboardOwner(3); // inactive owner polls first
  assert(!h->CanRead(&first,4) && h->CanRead(&second,4));
  copy(b,4,paragraph,10);
  assert(h->entries.size() == 2 && h->entries.front().profile == "two");
  b.sequence = 5;
  auto generation = h->capture_generation;
  active = &nested;
  reply(&b,h,b.profile,generation,5,{5,{paragraph},10});
  assert(h->private_active && h->entries.size() == 2);
  active = &external;
  copy(b,6,code,10);
  active = &first;
  copy(a,6,code,10);
  assert(h->entries.size() == 2);
  copy(a,7,code,10);
  assert(h->entries.front().title == L"Temporary text" && a.expiry == 130 && b.expiry == 130);
  now = 11; copy(a,8,image,11);
  now = 12; copy(a,9,file,12);
  assert(h->entries.size() == 5 && h->entries[1].expires == 131 && !h->entries[0].expires);
  b.pending = b.native_media_.privacy_preview = h->entries[1].token;
  now = 130;
  a.ExpireNativeClipboard();
  assert(h->entries.size() == 4 && a.expiry == 131 && b.pending);
  now = 131;
  a.ExpireNativeClipboard();
  assert(h->entries.size() == 3 && !b.pending && !b.native_media_.privacy_preview && !b.expiry);
  copy(a,10,code,10); // classifier finished after the deadline
  assert(h->entries.size() == 3);
  h->Prune({"two"});
  assert(h->entries.size() == 1 && h->active_profile.empty());
  a.native_space_locked_ = true;
  copy(a,11,paragraph,131);
  a.native_space_locked_ = false;
  copy(a,12,paragraph,131);
  assert(h->entries.size() == 1);
  h->Pause(true,12);
  copy(a,13,code,131);
  h->Pause(false,13);
  copy(a,13,code,131);
  assert(h->entries.size() == 1);
  copy(a,14,image,131);
  b.pending = b.native_media_.privacy_preview = h->entries.front().token;
  generation = h->capture_generation;
  h->Clear(14);
  a.NotifyNativeClipboardChanged();
  a.sequence = 15;
  reply(&a,h,a.profile,generation,15,{15,{paragraph},131});
  assert(h->entries.empty() && !b.pending && !b.native_media_.privacy_preview);
  copy(a,14,image,131);
  assert(h->entries.empty() && a.updates == b.updates);
  h->AddPrivateBarrier(&priv,15);
  copy(a,16,code,131);
  h->RemovePrivateBarrier(&priv,17);
  copy(a,17,code,131);
  assert(h->entries.empty());
  for (int i=0;i<54;++i) {
    paragraph.text = L"ordinary fixture " + std::to_wstring(i);
    copy(a,18+i,paragraph,131);
  }
  assert(h->entries.size() == 50);
  image.image.resize(16*1024*1024);
  for (int i=0;i<4;++i) {
    image.image.front() = i;
    copy(a,72+i,image,131);
  }
  assert(h->entries.size() == 3);
  std::weak_ptr<MediaClipboardHistory> old = h;
  a.native_clipboard_ = b.native_clipboard_ = h = std::make_shared<MediaClipboardHistory>();
  assert(old.expired());
  reply(&a,old,a.profile,generation,75,{75,{paragraph},140});
  copy(a,75,code,140);
  assert(h->entries.empty());
  h->Clear(0); // no available baseline during Clear
  copy(a,76,code,140);
  assert(h->entries.empty());
  Panel panel;
  panel.query_ = L"123456";
  panel.owner_ = &first;
  panel.FinishClipboardUpdate({{17}}, 1, true, false); // private
  active = &second;
  panel.FinishClipboardUpdate({{17}}, 1, false, false); // background
  assert(focus == -1 && Automation::Peers::spoken.empty());
  active = &first;
  panel.FinishClipboardUpdate({{17}}, std::nullopt, false, false);
  assert(focus == -1); // search retains focus
  panel.FinishClipboardUpdate({{17}}, 1, false, false);
  assert(focus == 17); // removed last, recover previous row
  panel.paused_ = true;
  panel.FinishClipboardUpdate({}, 0, false, false);
  assert(focus == 0); // options when no rows remain
  const auto& spoken = Automation::Peers::spoken;
  assert(spoken.size() == 2 && spoken.front() == L"1 clipboard item matching the search");
  assert(spoken.back() == L"0 clipboard items matching the search. Clipboard history is paused");
}
"""
    for key, value in parts.items():
        code = code.replace(key, value)
    with tempfile.TemporaryDirectory(prefix="aven-qui-114-") as tmp:
        stage = Path(tmp)
        source = stage / "fixture.cc"
        source.write_text(code)
        swift = ["swiftc", "-module-cache-path", stage / "cache", "-emit-library"]
        subprocess.run(
            [
                *swift,
                "-module-name",
                "AvenCore",
                "-emit-module",
                ROOT / "core/Sources/AvenCore/ClipboardPrivacy.swift",
                "-o",
                stage / "libAvenCore.dylib",
            ],
            cwd=stage,
            check=True,
        )
        subprocess.run(
            [
                *swift,
                "-I",
                stage,
                "-L",
                stage,
                "-lAvenCore",
                ROOT / "core/Sources/AvenCoreDesktopBridge/DesktopClipboardPrivacy.swift",
                "-o",
                stage / "libPolicy.dylib",
            ],
            cwd=stage,
            check=True,
        )
        subprocess.run(
            [
                "clang++",
                "-std=c++20",
                "-Wall",
                "-Wextra",
                "-Werror",
                "-fsanitize=address,undefined",
                source,
                "-L",
                stage,
                "-lPolicy",
                "-o",
                stage / "fixture",
            ],
            cwd=stage,
            check=True,
        )
        subprocess.run([stage / "fixture"], cwd=stage, check=True)


if __name__ == "__main__":
    main()

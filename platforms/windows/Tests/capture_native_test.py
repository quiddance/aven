"""Exercise the production capture decisions with isolated Chromium and Win32 peers."""

import unittest
from pathlib import Path

from platforms.windows.Tests import links_settings_test
from platforms.windows.Tests.glance_links_test import method

WINDOWS = Path(__file__).resolve().parents[1]
NATIVE = (WINDOWS / "chromium/developer_capture.h").read_text()
BRIDGE = (WINDOWS / "chromium/settings_shortcut_icon_bridge.h").read_text()
SHARED = (WINDOWS.parent / "desktop/chromium/page_screenshot.h").read_text()


class CaptureNativeTests(unittest.TestCase):
    def test_policy_and_bounded_readback(self):
        source = r"""
#include <algorithm>
#include <array>
#include <cassert>
#include <cmath>
namespace prefs { constexpr char kDisableScreenshots[] = "disabled"; }
struct PrefService {
  bool registered = true, disabled = false;
  bool FindPreference(const char*) const { return registered; }
  bool GetBoolean(const char*) const { assert(registered); return disabled; }
} local, user;
struct Profile {
  static Profile* FromBrowserContext(Profile* p) { return p; }
  PrefService* GetPrefs() { return &user; }
} profile;
struct Process {
  PrefService* local_state() { return &local; }
} process;
auto* g_browser_process = &process;
namespace content {
struct WebContents {
  bool IsBeingDestroyed() { return false; }
  bool IsCrashed() { return false; }
  Profile* GetBrowserContext() { return &profile; }
};
}
namespace gfx {
struct RectF {float x=0, y=0, w=0, h=0;};
struct Size {
  int w=0, h=0;
  int width() const {return w;}
  int height() const {return h;}
  bool IsEmpty() const {return w <= 0 || h <= 0;}
  void SetToMin(Size other) { w=std::min(w,other.w); h=std::min(h,other.h); }
  bool operator==(const Size&) const = default;
};
Size ScaleToCeiledSize(Size s, float scale) {
  return {int(std::ceil(s.w*scale)), int(std::ceil(s.h*scale))};
}
}
@POLICY@
@OUTPUT@
using Element = std::array<double, 4>;
@PROJECT@
int main() {
  auto crop = ProjectRegion({251.0/1000,251.0/1000,.125,.375},{1000,1000});
  assert(crop.x==251 && crop.y==251 && crop.w==125 && crop.h==375);
  assert(ProjectRegion({NAN,0,1,1},{100,100}).w==0);
  assert(ProjectRegion({0,.3,1,.8},{100,100}).h==0);
  content::WebContents page;
  assert(Allowed(page));
  local.disabled = true;
  assert(!Allowed(page));
  local.registered = false;
  assert(Allowed(page));
  user.disabled = true;
  assert(!Allowed(page));
  using gfx::Size;
  assert(OutputSize({801,401},1.5f,false)==Size(1202,602));
  assert(OutputSize({8192,4096},1.25f,false)==Size(4096,2048));
  assert(OutputSize({4096,8192},2,false)==Size(2048,4096));
  assert(OutputSize({1920,1080},2,true)==Size(480,270));
  assert(OutputSize({500,1000},1,true)==Size(160,320));
  assert(OutputSize({123,456},NAN,false).IsEmpty());
  assert(OutputSize({123,456},0,false).IsEmpty());
  assert(OutputSize({0,1},1,false).IsEmpty());
}
"""
        source = source.replace("@POLICY@", method(SHARED, "inline bool Allowed("))
        source = source.replace("@PROJECT@", method(SHARED, "inline gfx::RectF ProjectRegion("))
        source = source.replace("@OUTPUT@", method(SHARED, "inline gfx::Size OutputSize("))
        links_settings_test.LinksSettingsTests.compile_run(self, source)

    def test_frozen_crop_at_fractional_scale_and_retry(self):
        source = r"""
#include <algorithm>
#include <cassert>
#include <cmath>
#include <cstdint>
#include <memory>
#include <optional>
#include <utility>
@RECT@
@EVENT@
struct SkIRect {
  int l,t,r,b;
  static SkIRect MakeLTRB(int l,int t,int r,int b) { return {l,t,r,b}; }
  int width() const { return r-l; }
  int height() const { return b-t; }
  int x() const {return l;}
  int y() const {return t;}
};
struct Bitmap {
  int w=0,h=0,first=-1,last=-1;
  int width() const {return w;}
  int height() const {return h;}
  bool tryAllocN32Pixels(int a,int b) {w=a; h=b; return true;}
  void reset() {w=h=0;}
  Bitmap& pixmap(){return *this;}
  void setImmutable(){}
  bool readPixels(Bitmap& out,int x,int y) const {
    assert(x>=0 && y>=0 && x+out.w<=w && y+out.h<=h);
    out.first=y*w+x;
    out.last=(y+out.h-1)*w+x+out.w-1;
    return true;
  }
};
struct Fixture {
  struct State {
    Bitmap frame{1202,602}, output;
    CaptureRect viewport{7,35,801,401}, anchor{};
    int serial=7;
    bool selecting=true;
    std::optional<int> input=1;
    bool valid_rect(double x,double y,double w,double h){
      return x>=0 && y>=0 && w>0 && h>0 && x+w<=1 && y+h<=1;
    }
  };
  struct {bool GetWeakPtr(){return true;}} weak_factory_;
  std::unique_ptr<State> capture_=std::make_unique<State>();
  int errors=0, previews=0;
  void PresentCapture(CaptureEvent event, Bitmap, const wchar_t* = nullptr) {
    if(event==CaptureEvent::kError) ++errors;
    if(event==CaptureEvent::kPreview) ++previews;
  }
  @CROP@
};
int main() {
  Fixture owner;
  auto& state=*owner.capture_;
  owner.CropCapture({.5,.5,.001,.4});
  owner.CropCapture({.9,.9,.2,.2});
  assert(owner.errors==2 && owner.previews==0 && state.selecting && state.input);
  owner.CropCapture({.25,.25,.5,.5});
  assert(owner.previews==1 && !state.selecting && !state.input);
  assert(state.anchor.x==207.25 && state.anchor.y==135.25 && state.anchor.width==400.5 && state.anchor.height==200.5);
  assert(state.output.width()==601 && state.output.height()==301);
  assert(state.output.first==151*1202+301 && state.output.last==451*1202+901);
  assert(state.frame.width()==0);
}
"""
        source = source.replace("@RECT@", method(BRIDGE, "struct CaptureRect") + ";")
        source = source.replace("@EVENT@", method(BRIDGE, "enum class CaptureEvent") + ";")
        source = source.replace("@CROP@", method(NATIVE, "void CropCapture("))
        links_settings_test.LinksSettingsTests.compile_run(self, source)

    def test_encrypted_library_and_competing_clipboard_owner(self):
        source = r"""
#include <cassert>
#include <string>
using DWORD = unsigned;
using UINT = unsigned;
DWORD sequence = 2, writer = 9;
bool changed = false;
DWORD GetClipboardSequenceNumber() {return sequence;}
int GetClipboardOwner() {return writer ? 1 : 0;}
int GetWindowThreadProcessId(int, DWORD* id) {*id=writer;return 1;}
DWORD GetCurrentProcessId() {return 9;}
bool IsClipboardFormatAvailable(UINT type) {if(changed)++sequence;return type==3;}
struct Fixture {
  bool pinned_library_bound_=true, pinned_library_closing_=false;
  struct {bool bound=true;} native_media_;
  std::string profile="regular";
  std::string PinnedLibraryProfileID() const {return profile;}
  bool IsEncryptedPrivateProfile(const std::string& id) const {return id=="protected";}
  @LIBRARY@
  @COPIED@
};
int main() {
  Fixture owner;
  assert(owner.CaptureLibraryAvailable());
  owner.profile="protected";
  assert(!owner.CaptureLibraryAvailable());
  owner.profile="";
  assert(!owner.CaptureLibraryAvailable());
  assert(owner.CaptureCopied(1,3));
  assert(!owner.CaptureCopied(2,3) && !owner.CaptureCopied(1,0) && !owner.CaptureCopied(1,4));
  writer=10;
  assert(!owner.CaptureCopied(1,3));
  writer=0;
  assert(!owner.CaptureCopied(1,3));
  writer=9;
  changed=true;
  assert(!owner.CaptureCopied(1,3));
}
"""
        source = source.replace("@LIBRARY@", method(NATIVE, "bool CaptureLibraryAvailable("))
        source = source.replace("@COPIED@", method(NATIVE, "static bool CaptureCopied("))
        links_settings_test.LinksSettingsTests.compile_run(self, source)

    def test_library_export_never_falls_back_from_fixture(self):
        source = r"""
#include <atomic>
#include <cassert>
#include <memory>
#include <optional>
#include <string>
#include <vector>
struct SkBitmap {};
namespace gfx {
struct PNGCodec {
  static std::optional<std::string> EncodeBGRASkBitmap(SkBitmap, bool) {return "png";}
};
}
bool marked=true, safe=true, collision=false;
int known=0;
std::string written;
namespace base {
struct FilePath {
  std::string path;
  FilePath()=default;
  explicit FilePath(std::string p): path(std::move(p)) {}
  bool empty() const {return path.empty();}
  FilePath AppendASCII(std::string name) const {return FilePath(path+"/"+name);}
  std::string native() const {return path;}
  std::string value() const {return path;}
};
struct Uuid {
  static Uuid GenerateRandomV4(){return {};}
  std::string AsLowercaseString() const {return "fixture";}
};
bool CreateDirectory(FilePath p){return p.path=="test/Pictures/Aven Screenshots";}
std::string as_string_view(std::string bytes) {return bytes;}
struct ImportantFileWriter {
  static bool WriteFileAtomically(FilePath p,std::string png) {
    assert(png=="png"); written=p.path; return true;
  }
};
}
namespace windows {
enum class DownloadFileState {kPresent,kMissing,kUnsafe};
struct InspectedDownloadPath {DownloadFileState state;};
InspectedDownloadPath InspectDownloadPath(std::string, bool dir) {
  using enum DownloadFileState;
  return {safe ? (dir||collision ? kPresent : kMissing) : kUnsafe};
}
std::vector<std::pair<base::FilePath,int>> MediaKnownFolders(){++known; return {{base::FilePath("user"),0}};}
}
base::FilePath NativeMediaFixtureRoot() {return base::FilePath(marked ? "test" : "");}
@SAVE@
int main(){
  auto canceled=std::make_shared<std::atomic_bool>(false);
  marked=false;
  assert(!SaveCaptureImage({}, {}, true, canceled));
  marked=true; safe=false;
  assert(!SaveCaptureImage({}, {}, true, canceled));
  safe=true; collision=true;
  assert(!SaveCaptureImage({}, {}, true, canceled));
  collision=false; *canceled=true;
  assert(!SaveCaptureImage({}, {}, true, canceled));
  assert(written.empty() && known==0);
  *canceled=false;
  assert(SaveCaptureImage({}, {}, true, canceled));
  assert(written=="test/Pictures/Aven Screenshots/Screenshot-fixture.png" && known==0);
}
"""
        links_settings_test.LinksSettingsTests.compile_run(
            self, source.replace("@SAVE@", method(NATIVE, "static bool SaveCaptureImage("))
        )

    def test_late_action_cannot_export_or_dismiss_a_replacement(self):
        source = r"""
#include <cassert>
#include <cstdint>
@RECT@
@ACTION@
struct ShortcutRouteKey {
  int window,context;
  bool operator==(const ShortcutRouteKey&) const=default;
};
struct Fixture {
  struct State {ShortcutRouteKey route; uint64_t serial;};
  int host_=1,closed=0,writes=0;
  bool active=true, foreground=true;
  State state{{1,2},3};
  State* capture_=&state;
  static inline Fixture* owner=nullptr;
  static int FindPresentation(int context){return context;}
  static Fixture* PresentationWindow(int context){return context==2 ? owner : nullptr;}
  bool CurrentCapture(uint64_t serial){return active && state.serial==serial;}
  bool OwnsPinnedLibraryForeground(){return foreground;}
  static bool IsWindowEnabled(int host){return host==1;}
  void EndDeveloperCapture(const wchar_t* = nullptr,bool = false){++closed;}
  void HandleCaptureAction(CaptureAction action,CaptureRect){
    assert(action==CaptureAction::kLibrary);
    ++writes;
  }
  @REQUEST@
};
int main(){
  Fixture owner;
  Fixture::owner=&owner;
  using enum CaptureAction;
  Fixture::CaptureRequest({1,2},2,kCancel,{});
  Fixture::CaptureRequest({1,2},2,kLibrary,{});
  Fixture::CaptureRequest({1,9},3,kLibrary,{});
  Fixture::CaptureRequest({2,2},3,kLibrary,{});
  assert(!owner.closed && !owner.writes);
  owner.active=false;
  Fixture::CaptureRequest({1,2},3,kLibrary,{});
  owner.active=true;
  owner.foreground=false;
  Fixture::CaptureRequest({1,2},3,kLibrary,{});
  assert(owner.closed==2 && !owner.writes);
  owner.foreground=true;
  Fixture::CaptureRequest({1,2},3,kLibrary,{});
  Fixture::CaptureRequest({1,2},3,kCancel,{});
  assert(owner.closed==3 && owner.writes==1);
}
"""
        source = source.replace("@RECT@", method(BRIDGE, "struct CaptureRect") + ";")
        source = source.replace("@ACTION@", method(BRIDGE, "enum class CaptureAction") + ";")
        source = source.replace("@REQUEST@", method(NATIVE, "static void CaptureRequest("))
        links_settings_test.LinksSettingsTests.compile_run(self, source)

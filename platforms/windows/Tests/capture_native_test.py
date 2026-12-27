"""Exercise the production capture decisions with isolated Chromium and Win32 peers."""

import unittest
from pathlib import Path

from platforms.windows.Tests import links_settings_test
from platforms.windows.Tests.glance_links_test import method

WINDOWS = Path(__file__).resolve().parents[1]
NATIVE = (WINDOWS / "chromium/developer_capture.h").read_text()
BRIDGE = (WINDOWS / "chromium/settings_shortcut_icon_bridge.h").read_text()
TOOLBAR = (WINDOWS / "chromium/developer_toolbar.h").read_text()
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
  struct Page {
    bool private_window=false;
    Page* GetBrowserContext() {return this;}
    bool IsOffTheRecord() {return private_window;}
  } page;
  struct State {
    struct { int scope=0; } route;
    Page* page;
  } state{{}, &page};
  State* capture_=&state;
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
  owner.page.private_window=true;
  assert(!owner.CaptureLibraryAvailable());
  owner.page.private_window=false;
  owner.state.route.scope=1;
  assert(!owner.CaptureLibraryAvailable());
  owner.state.route.scope=0;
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
  static inline int encodes=0;
  static std::optional<std::vector<uint8_t>> EncodeBGRASkBitmap(SkBitmap, bool) {
    ++encodes;
    return std::vector<uint8_t>{'p','n','g'};
  }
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
std::string as_string_view(const std::vector<uint8_t>& bytes) {return {bytes.begin(),bytes.end()};}
std::string last_png;
struct ImportantFileWriter {
  static bool WriteFileAtomically(FilePath p,std::string png) {
    last_png=png; written=p.path; return true;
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
  assert(!SaveCaptureImage({}, {}, true, canceled, {}));
  marked=true; safe=false;
  assert(!SaveCaptureImage({}, {}, true, canceled, {}));
  safe=true; collision=true;
  assert(!SaveCaptureImage({}, {}, true, canceled, {}));
  collision=false; *canceled=true;
  assert(!SaveCaptureImage({}, {}, true, canceled, {}));
  assert(written.empty() && known==0);
  *canceled=false;
  assert(SaveCaptureImage({}, {}, true, canceled, {}));
  assert(written=="test/Pictures/Aven Screenshots/Screenshot-fixture.png" && known==0);
  assert(base::last_png=="png");
  const int before=gfx::PNGCodec::encodes;
  const auto original=std::make_shared<std::vector<uint8_t>>(std::initializer_list<uint8_t>{0x89,'P',0,'G'});
  const std::string expected(original->begin(), original->end());
  assert(SaveCaptureImage({}, {}, true, canceled, original));
  assert(base::last_png==expected && gfx::PNGCodec::encodes==before);
  assert(SaveCaptureImage({}, base::FilePath("chosen.png"), false, canceled, original));
  assert(written=="chosen.png" && base::last_png==expected && gfx::PNGCodec::encodes==before);
  *canceled=true;
  assert(!SaveCaptureImage({}, {}, true, canceled, original) && written=="chosen.png");
}
"""
        links_settings_test.LinksSettingsTests.compile_run(
            self, source.replace("@SAVE@", method(NATIVE, "static bool SaveCaptureImage("))
        )

    def test_busy_capture_keeps_cancel_on_its_own_button(self):
        source = r"""
#include <array>
#include <cassert>
#include <cstdint>
#include <functional>
#include <string_view>
#define FROM_HERE 0
namespace base {
template<class T> using WeakPtr=T*;
template<class F,class... Args> auto BindOnce(F fn,Args... args) {
  return std::bind_front(fn,args...);
}
struct SingleThreadTaskRunner {
  std::function<void()> task;
  static auto* GetCurrentDefault(){static SingleThreadTaskRunner runner;return &runner;}
  void PostTask(int,std::function<void()> t){task=t;}
};
}
enum class PinnedToastSymbol { kPage };
@ACTION@
struct WindowsWindow {
  struct State {
    bool picker=false;
    uint64_t serial=5,ticket=11;
    size_t index=0;
    bool full_page()const{return true;}
    struct {bool drawsNothing()const{return true;}} output;
  } state;
  State* capture_=&state;
  struct Pane {struct {uint64_t ticket=11;bool enabled=true;} developer;};
  std::array<Pane,2> panes_{};
  struct Factory {WindowsWindow* w;auto GetWeakPtr(){return w;}} weak_factory_{this};
  int host_=1, canceled=0, toasts=0, started=0;
  uint64_t pinned_split_input_=7;
  bool current=true;
  WindowsWindow* PresentationContext(){return this;}
  bool OwnsPinnedLibraryForeground()const{return true;}
  bool IsWindowEnabled(int h)const{return h==1;}
  bool CurrentCapture(uint64_t s)const{return s==5 && current;}
  void EndDeveloperCapture(){++canceled;capture_=nullptr;}
  void InvokeDeveloperAction(size_t index,uint64_t ticket,DeveloperAction action){
    if(!RejectCompetingCapture(index,ticket,action)) ++started;
  }
  void (*show_pinned_toast_)(int,WindowsWindow*,const wchar_t*,PinnedToastSymbol)=
    [](int,WindowsWindow* w,const wchar_t* text,PinnedToastSymbol) {
      assert(std::wstring_view(text)==L"A screenshot is already in progress");
      ++w->toasts;
    };
  @METHODS@
};
int main(){
  using enum DeveloperAction;
  WindowsWindow w;
  w.panes_[1].developer.ticket=12;
  w.QueueDeveloperAction(0,11,kVisible);
  w.QueueDeveloperAction(0,11,kRegion);
  w.QueueDeveloperAction(1,12,kFullPage);
  assert(w.toasts==3 && w.capture_ && !w.canceled);
  w.QueueDeveloperAction(0,9,kFullPage);
  assert(w.toasts==3 && w.capture_ && !w.canceled);
  assert(!w.RejectCompetingCapture(0,11,kConsole));
  w.QueueDeveloperAction(0,11,kFullPage);
  assert(!w.capture_ && w.canceled==1 && w.toasts==3);
  auto* runner=base::SingleThreadTaskRunner::GetCurrentDefault();
  assert(!runner->task);
  w.QueueDeveloperAction(0,11,kFullPage);
  w.capture_=&w.state;
  runner->task();
  assert(w.capture_ && w.canceled==1 && w.toasts==4 && !w.started);
}
"""
        actual = "\n".join(
            method(TOOLBAR, signature) for signature in ("bool RejectCompetingCapture(", "void QueueDeveloperAction(")
        )
        source = source.replace("@ACTION@", method(TOOLBAR, "enum class DeveloperAction") + ";")
        links_settings_test.LinksSettingsTests.compile_run(self, source.replace("@METHODS@", actual))

    def test_full_page_late_preview_layout_and_original_clipboard_bytes(self):
        source = r"""
#include <cassert>
#include <cstdint>
#include <memory>
#include <vector>
#include <utility>
using HWND=int;
using UINT=unsigned;
using Bytes=std::vector<uint8_t>;
namespace skia { Bytes* CreateHGlobalForByteArray(const Bytes& bytes) {return new Bytes(bytes);} }
std::unique_ptr<Bytes> clipboard;
bool open=true, write=true;
bool OpenClipboard(HWND h){return h && open;}
void CloseClipboard(){}
bool EmptyClipboard(){clipboard.reset();return true;}
bool SetClipboardData(UINT format, Bytes* b){
  assert(format==4);
  if(write) clipboard.reset(b);
  return write;
}
void GlobalFree(Bytes* b){delete b;}
namespace base {template<class T> using WeakPtr=std::shared_ptr<T>;}
namespace content {
struct WebContents {
  struct Bounds {
    int w;
    Bounds size() const{return *this;}
    bool IsEmpty() const{return w<=0;}
    bool operator==(const Bounds&)const=default;
  };
  int width=600, widget=1600;
  bool closed=false;
  bool IsBeingDestroyed() const{return closed;}
  Bounds GetContainerBounds() const{return {width};}
  Bounds GetViewBounds() const{return {widget};}
  auto GetRenderWidgetHostView(){return this;}
  void SetSize(Bounds size){widget=size.w;}
};
}
struct SkBitmap {bool empty=false;bool drawsNothing()const{return empty;}};
enum class CaptureEvent {kFullPagePreview};
enum class DeveloperAction {kFullPage};
struct CaptureRect {double x,y,width,height;};
struct POINT {int x,y;};
int GetDpiForWindow(HWND){return 192;}
HWND GetParent(HWND){return 1;}
bool ClientToScreen(HWND,POINT* p){p->x=20;p->y=12;return true;}
bool ScreenToClient(HWND,POINT*){return true;}
namespace views {
struct Widget {bool IsClosed()const{return false;}};
HWND HWNDForWidget(Widget*){return 2;}
struct View {
  struct Rect {
    int start=0,w=30;
    bool IsEmpty()const{return w==0;}
    int x()const{return start;}int y()const{return 36;}
    int width()const{return w;}int height()const{return 30;}
  } visible;
  Widget* widget=nullptr;
  bool IsDrawn()const{return true;}
  Widget* GetWidget()const{return widget;}
  Rect GetLocalBounds()const{return {};}
  Rect GetVisibleBounds()const{return visible;}
  Rect ConvertRectToWidget(Rect r)const{r.start+=20;return r;}
};
}
struct Owner {
  int host_=1;
  std::unique_ptr<views::Widget> renderer_=std::make_unique<views::Widget>();
  views::View button{{8,22},renderer_.get()};
  struct Pane {struct {views::View* buttons[1]{};} developer;} panes_[2]{};
  size_t CaptureButton(DeveloperAction)const{return 0;}
  struct State {
    uint64_t serial=9; bool busy=true; SkBitmap output{true}; int index=1;
    CaptureRect anchor{120,42,30,30};
  } state;
  State* capture_=&state;
  bool current=true, foreground=true;
  int previews=0, ends=0;
  struct {bool GetWeakPtr(){return true;}} weak_factory_;
  bool CurrentCapture(uint64_t)const{return current;}
  bool OwnsPinnedLibraryForeground()const{return foreground;}
  void SetFullPageBusy(int i,bool busy){assert(i==1 && !busy);}
  void EndDeveloperCapture(const wchar_t* = nullptr){++ends;}
  void PresentCapture(CaptureEvent,SkBitmap image){assert(!image.empty);++previews;}
  @METHODS@
};
int main(){
  Owner o;
  o.panes_[1].developer.buttons[0]=&o.button;
  o.FullPagePreviewReady(8,{});
  assert(o.state.busy && !o.ends && !o.previews);
  o.current=false;
  o.FullPagePreviewReady(9,{});
  o.current=true;
  o.FullPagePreviewReady(9,{true});
  assert(o.ends==2 && !o.previews);
  o.FullPagePreviewReady(9,{});
  assert(!o.state.busy && o.previews==1 && !o.state.output.empty);
  assert(o.state.anchor.x==38 && o.state.anchor.y==42 && o.state.anchor.width==22);
  Owner clipped;
  clipped.panes_[1].developer.buttons[0]=&clipped.button;
  clipped.button.visible.w=0;
  clipped.FullPagePreviewReady(9,{});
  assert(clipped.ends==1 && !clipped.previews);
  assert(clipped.CaptureBounds(&clipped.button).width==30);
  auto page=std::make_shared<content::WebContents>();
  page->width=350;
  Owner::RestoreFullPageLayout(page);
  assert(page->widget==350);
  page->closed=true;page->width=600;
  Owner::RestoreFullPageLayout(page);
  assert(page->widget==350);
  auto original=std::make_shared<Bytes>(Bytes{0x89,'P',0,'G'});
  open=false;assert(!Owner::CopyFullPage(1,4,original));
  open=true;write=false;assert(!Owner::CopyFullPage(1,4,original));
  write=true;assert(Owner::CopyFullPage(1,4,original) && clipboard && *clipboard==*original);
}
"""
        actual = "\n".join(
            method(NATIVE, signature)
            for signature in (
                "CaptureRect CaptureBounds(",
                "static bool CopyFullPage(",
                "static void RestoreFullPageLayout(",
                "void FullPagePreviewReady(",
            )
        )
        links_settings_test.LinksSettingsTests.compile_run(self, source.replace("@METHODS@", actual))

    def test_capture_enter_requires_native_and_views_focus(self):
        source = r"""
#include <array>
#include <cassert>
#include <memory>
using std::size_t;
enum {WM_KEYDOWN=1,VK_RETURN,VK_CONTROL,VK_MENU,VK_SHIFT,VK_LWIN,VK_RWIN};
struct MSG {int message=WM_KEYDOWN,wParam=VK_RETURN,hwnd=17;long lParam=0;};
int focus=17,modifier=0;
int GetFocus(){return focus;}
int GetKeyState(int key){return key==modifier ? 0x8000 : 0;}
namespace views {
struct View {
  bool enabled=true;
  bool IsDrawn(){return true;}
  bool GetEnabled(){return enabled;}
};
struct Widget {
  View* focused=nullptr;
  bool IsClosed(){return false;}
  Widget* GetFocusManager(){return this;}
  View* GetFocusedView(){return focused;}
};
int HWNDForWidget(Widget*){return 17;}
}
struct Owner {
  @ACTIONS@;
  @INDEX@
  std::unique_ptr<views::Widget> renderer_=std::make_unique<views::Widget>();
  struct Pane {
    struct {
      bool enabled=true;
      int ticket=13;
      std::array<std::unique_ptr<views::View>,10> buttons;
    } developer;
  };
  std::array<Pane,2> panes_;
  bool available=true;
  int calls=0;
  bool DeveloperActionsAvailable(){return available;}
  void QueueDeveloperAction(size_t index,int ticket,DeveloperAction action){
    assert(index==1 && ticket==13 && action==DeveloperAction::kFullPage);
    ++calls;
  }
  @ENTER@
};
int main(){
  Owner w;
  auto& strip=w.panes_[1].developer;
  auto& button=strip.buttons[3];
  button=std::make_unique<views::View>();
  MSG key;
  auto handle=[&]{return w.HandleCaptureButtonEnter(key);};
  assert(!handle());
  views::View unrelated;
  w.renderer_->focused=&unrelated;
  assert(!handle());
  w.renderer_->focused=button.get();
  for(int k : {VK_MENU,VK_CONTROL,VK_SHIFT,VK_LWIN,VK_RWIN}){
    modifier=k;
    assert(!handle());
  }
  modifier=0;
  focus=18;
  assert(!handle());
  focus=17;
  key.hwnd=18;
  assert(!handle());
  key.hwnd=17;
  key.wParam=0;
  assert(!handle());
  key.wParam=VK_RETURN;
  w.available=false;
  assert(!handle());
  w.available=true;
  button->enabled=false;
  assert(!handle());
  button->enabled=true;
  key.lParam=1L<<30;
  assert(handle() && !w.calls);
  key.lParam=0;
  assert(handle() && w.calls==1);
}
"""
        source = source.replace("@ACTIONS@", method(TOOLBAR, "enum class DeveloperAction"))
        source = source.replace("@INDEX@", method(TOOLBAR, "static constexpr size_t CaptureButton("))
        actual = method(NATIVE, "bool HandleCaptureButtonEnter(")
        links_settings_test.LinksSettingsTests.compile_run(self, source.replace("@ENTER@", actual))

    def test_native_focus_returns_before_requesting_capture_button(self):
        source = r"""
#include <cassert>
#include <cstdint>
#include <functional>
#include <memory>
namespace views {
struct View {
  bool drawn=true, tracked=true;
  int requests=0;
  bool IsDrawn()const{return drawn;}
  std::function<void()> on_request;
  void RequestFocus(){++requests;on_request();}
};
struct ViewTracker {
  View* target;
  explicit ViewTracker(View* v):target(v){}
  View* view()const{return target->tracked ? target : nullptr;}
};
}
namespace tools {
int moves=0;
bool allowed=true;
std::function<void()> on_focus;
bool FocusDockViewport(views::View& v){
  assert(!v.requests);
  ++moves;
  if(on_focus) on_focus();
  return allowed;
}
}
struct Page {
  Page* GetPrimaryMainFrame(){return this;}
  Page* web_contents(){return this;}
};
struct DeveloperCaptureState {
  std::shared_ptr<Page> page=std::make_shared<Page>();
  uint64_t ticket=12, serial=7;
  int index=0, action=3;
};
struct Dock {
  bool focusing_capture_=false,host_=false,closing_=false,contains=true;
  bool Contains(views::View*)const{return contains;}
  Dock* GetDock(){return this;}
  @DOCK@
};
struct Owner {
  Dock dock;
  Dock* extension_dock_=&dock;
  DeveloperCaptureState old;
  bool capture_=false, available=true;
  uint64_t next_capture_=7, pinned_split_input_=5;
  struct {bool GetWeakPtr(){return true;}} weak_factory_;
  struct Pane {
    Page* web=nullptr;
    struct Strip {
      struct Document {
        Page* frame=nullptr;
        Page* AsRenderFrameHostIfValid()const{return frame;}
      } document;
      uint64_t ticket=12;
      bool enabled=true;
      std::shared_ptr<views::View> buttons[4];
    } developer;
  } panes_[1];
  Owner(){
    panes_[0].web=panes_[0].developer.document.frame=old.page.get();
    panes_[0].developer.buttons[3]=std::make_shared<views::View>();
  }
  int CaptureButton(int action){return action;}
  Page* active(){return old.page.get();}
  bool IsWorkspacePageAccessible(Page*){return true;}
  bool DeveloperActionsAvailable(){return available;}
  @METHOD@
};
int main(){
  Owner w;
  auto& strip=w.panes_[0].developer;
  auto button=strip.buttons[3];
  auto restore=[&]{w.RestoreCaptureButtonFocus(w.old,5);};
  w.available=false;
  restore();
  w.available=true;
  w.RestoreCaptureButtonFocus(w.old,4);
  button->drawn=false;
  restore();
  button->drawn=true;
  assert(!tools::moves);
  tools::allowed=false;
  restore();
  tools::allowed=true;
  tools::on_focus=[&]{button->tracked=false;};
  restore();
  button->tracked=true;
  tools::on_focus=[&]{w.capture_=true;};
  restore();
  w.capture_=false;
  tools::on_focus=[&]{++w.pinned_split_input_;};
  restore();
  w.pinned_split_input_=5;
  tools::on_focus=[&]{strip.document.frame=nullptr;};
  restore();
  strip.document.frame=w.active();
  tools::on_focus=[&]{strip.buttons[3]=std::make_shared<views::View>();};
  restore();
  assert(!button->requests && !strip.buttons[3]->requests);
  tools::on_focus={};
  w.dock.contains=false;
  restore();
  assert(!strip.buttons[3]->requests && !w.dock.CanFocusControls());
  w.dock.contains=true;
  strip.buttons[3]->on_request=[&]{
    assert(w.dock.CanFocusControls());
    w.dock.FocusCaptureButton(*strip.buttons[3]);
  };
  restore();
  assert(tools::moves==8 && strip.buttons[3]->requests==1);
  assert(!w.dock.CanFocusControls());
  w.dock.host_=true;
  assert(w.dock.CanFocusControls());
  w.dock.closing_=true;
  assert(!w.dock.CanFocusControls());
}
"""
        dock = (WINDOWS / "chromium/extension_dock.h").read_text()
        methods = "\n".join(method(dock, sig) for sig in ("bool CanFocusControls(", "void FocusCaptureButton("))
        source = source.replace("@DOCK@", methods)
        actual = method(NATIVE, "void RestoreCaptureButtonFocus(")
        links_settings_test.LinksSettingsTests.compile_run(self, source.replace("@METHOD@", actual))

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

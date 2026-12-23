"""Execute Glance's real focus method against documented WinUI/Win32 peers.

Window.Activate alone does not foreground a background app. The explicit user
entry must use the OS grant on the new Glance, never its main browser window.
AVEN_GLANCE_UI_SOURCE selects the qualified Windows cross-build header.
"""

import importlib.util
import os
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
SPEC = importlib.util.spec_from_file_location("glance_peers", Path(__file__).with_name("glance_links_test.py"))
PEERS = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PEERS)


class GlanceForegroundTests(unittest.TestCase):
    def test_external_focus_consumes_grant_on_glance_only_and_preserves_admission(self):
        path = Path(os.environ.get("AVEN_GLANCE_UI_SOURCE", ROOT / "platforms/windows/WinUI/GlanceWindow.h"))
        focus = "\n".join(
            PEERS.method(path.read_text(), signature)
            for signature in (
                "  bool Show(bool request_focus) {",
                "  bool OpeningForeground() const {",
                "  void FocusOnLoad() {",
                "  bool Focus() {",
            )
        )
        edit = PEERS.method(path.read_text(), "  bool Edit() {")
        fixture = r"""
#include <cassert>
#include <functional>
#include <utility>
using HWND = void*;
const HWND glance = reinterpret_cast<HWND>(1);
const HWND main_window = reinterpret_cast<HWND>(2);
const HWND source_app = reinterpret_cast<HWND>(3);
HWND foreground = source_app, last_requested = nullptr;
bool grant = true, enabled = true, clear = true, captured = false;
int requests = 0, activations = 0, page_focus = 0, edit_focus = 0;
HWND GetForegroundWindow() { return foreground; }
HWND GetCapture() { return captured ? glance : nullptr; }
bool IsWindowEnabled(HWND) { return enabled; }
bool PinnedGlancePopupsClear(HWND) { return clear; }
bool IsIconic(HWND) { return false; }
constexpr int SW_RESTORE = 9;
void ShowWindow(HWND window, int) { assert(window == glance); }
bool SetForegroundWindow(HWND window) {
  ++requests; last_requested = window; assert(window == glance);
  if (grant) foreground = window;
  return grant;
}
enum class FocusState { Programmatic };
enum class Visibility { Visible, Collapsed };
bool editor_visible = false;
struct Frame { void Visibility(::Visibility value) { editor_visible = value == ::Visibility::Visible; } };
struct Address { struct Display { void Visibility(::Visibility) {} }; Display& Root() { static Display root; return root; } };
enum class PinnedGlanceAction { kFocusPage };
struct Key { HWND window = glance, owner = nullptr; };
struct State {
  bool alive = true, closing = false, prompting = false, busy = false, ready = true;
  Key binding; bool edit = true; int committed = 0;
  bool live() const { return alive; }
  bool retiring() const { return closing; }
  bool prompt() const { return prompting; }
  Key key() const { return binding; }
  void Send(PinnedGlanceAction) { assert(foreground == glance); ++page_focus; }
};
struct Window {
  std::function<void()> loaded;
  Window& AppWindow() { return *this; }
  void Show(bool active) { assert(!active); if(loaded)loaded(); }
  explicit operator bool() const { return true; }
  void Activate() {
    ++activations;
    // WinUI activates within an already foreground app, not from another app.
    if (foreground == main_window) foreground = glance;
  }
};
struct Root { bool loaded = true; bool IsLoaded() const { return loaded; } };
struct EditPeer {
  void Focus(FocusState) { assert(foreground == glance); ++edit_focus; }
  void Text(int) {}
  void Visibility(::Visibility) {}
  void SelectAll() {}
};
struct Subject {
  State state_; Window window_; Root root_; EditPeer edit_; Frame edit_frame_; Address address_;
  bool ownerless_ = true, ownerless_activation_pending_ = true;
  bool explicit_focus_pending_ = false;
  HWND opening_foreground_ = GetForegroundWindow();
  std::function<void()> layout;
  void Layout() {if(layout)layout();}
  bool editing_ = false, composing_ = false;
  std::function<bool()> can_activate_ = [] { return true; };
  bool CanInteract() { return foreground == glance && state_.alive; }
  FOCUS
  EDIT
};
void reset() {
  foreground = source_app; last_requested = nullptr;
  grant = enabled = clear = true; captured = false;
  requests = activations = page_focus = edit_focus = 0; editor_visible = false;
}
int main() {
  Subject fresh;
  assert(fresh.Focus());
  assert(foreground == glance && requests == 1 && last_requested == glance);
  assert(page_focus == 1 && !fresh.ownerless_activation_pending_);
  foreground = source_app;
  assert(!fresh.Focus() && requests == 1); // No later background focus stealing.
  reset(); Subject empty; empty.editing_ = true;
  assert(empty.Focus() && edit_focus == 1 && page_focus == 0);
  reset(); Subject loaded; loaded.root_.loaded=false;
  loaded.window_.loaded=[&] { loaded.root_.loaded=true;loaded.FocusOnLoad(); };
  assert(loaded.Show(true) && requests==1 && activations==1 && page_focus==1);
  loaded.FocusOnLoad();
  assert(activations==1);
  // Queuing Show or calling out to Layout must not grant foreground after
  // switching apps. An asynchronous Loaded handler cannot reclaim it either.
  for(bool loaded : {false,true}) {
    reset(); Subject queued; queued.root_.loaded=loaded;
    foreground=main_window;
    assert(queued.Show(true));
    foreground=source_app; queued.root_.loaded=true; queued.FocusOnLoad();
    assert(!requests && !activations && !queued.ownerless_activation_pending_);
    reset(); Subject reentrant; reentrant.root_.loaded=loaded;
    reentrant.layout=[] { foreground=main_window; };
    assert(reentrant.Show(true));
    foreground=source_app; reentrant.root_.loaded=true; reentrant.FocusOnLoad();
    assert(!requests && !activations && !reentrant.ownerless_activation_pending_);
  }
  reset(); Subject delayed; delayed.root_.loaded=false;
  assert(delayed.Show(true) && !requests);
  foreground=main_window; delayed.root_.loaded=true; delayed.FocusOnLoad();
  assert(!requests && !activations && !delayed.ownerless_activation_pending_);
  reset(); Subject denied; grant = false;
  assert(!denied.Focus() && requests == 1 && !denied.ownerless_activation_pending_);
  grant = true; assert(!denied.Focus() && requests == 1); // No retry loop.
  for (int guard = 0; guard < 9; ++guard) {
    reset(); Subject blocked;
    switch (guard) {
      case 0: blocked.state_.alive = false; break;
      case 1: blocked.state_.closing = true; break;
      case 2: blocked.state_.prompting = true; break;
      case 3: blocked.state_.busy = true; break;
      case 4: blocked.root_.loaded = false; break;
      case 5: captured = true; break;
      case 6: enabled = false; break;
      case 7: clear = false; break;
      case 8: blocked.can_activate_ = [] { return false; }; break;
    }
    assert(!blocked.Focus() && requests == 0 && page_focus == 0 && edit_focus == 0);
  }
  reset(); Subject address; foreground = glance;
  assert(address.Edit() && editor_visible && edit_focus == 1);
  reset(); Subject unavailable; unavailable.state_.edit = false; foreground = glance;
  assert(!unavailable.Edit() && !editor_visible && edit_focus == 0);
  reset(); Subject regular;
  regular.ownerless_ = false; regular.state_.binding.owner = main_window;
  assert(!regular.Focus() && requests == 0);
  foreground = main_window;
  assert(regular.Focus() && requests == 0 && page_focus == 1);
}
"""
        PEERS.BASE.LinksSettingsTests.compile_run(self, fixture.replace("FOCUS", focus).replace("EDIT", edit))

    def test_queued_promotion_refuses_changed_menu_or_page_and_allows_fresh_retry(self):
        path = Path(os.environ.get("AVEN_GLANCE_UI_SOURCE", ROOT / "platforms/windows/WinUI/GlanceWindow.h"))
        queue = PEERS.method(path.read_text(), "  void QueuePromotion(std::string space) {")
        update = PEERS.method(path.read_text(), "  bool Update(const PinnedGlanceDisplay* display) {")
        native = (ROOT / "platforms/windows/chromium/window.cc").read_text()
        present = PEERS.method(native, "void WindowsWindow::PinnedGlanceController::PresentGlance(")
        publish = PEERS.method(native, "bool WindowsWindow::PinnedGlanceController::PublishReady(")
        bridge = (ROOT / "platforms/windows/chromium/ui_bridge.h").read_text()
        display = bridge[bridge.index("struct PinnedGlanceTarget {") :]
        display = display[: display.index("\n};", display.index("struct PinnedGlanceDisplay {")) + 3]
        fixture = r"""
#include <algorithm>
#include <cassert>
#include <cstdint>
#include <functional>
#include <limits>
#include <memory>
#include <optional>
#include <string>
#include <utility>
#include <vector>
#define AVEN_UI_BORROWED
constexpr int kPinnedGlanceUiVersion = 1;
enum class PinnedGlanceAction { kOpenInSpace };
DISPLAY
struct State {
  bool held_ = true, retired_ = false, retiring_ = false;
  struct Target {
    std::string id; std::wstring name; bool enabled;
    bool operator==(const Target&) const = default;
  };
  std::wstring profile, address, committed, status, address_shortcut, promote_shortcut, reload_shortcut, close_shortcut;
  std::string selected_space;
  std::vector<Target> targets;
  uint64_t promotion_revision = 0;
  bool insecure=false,ready=false,back=false,forward=false,reload=false,edit=false,promote=false,busy=false;
  int actions = 0;
  void Send(PinnedGlanceAction, const std::string& id) { assert(id=="target"); ++actions; }
  UPDATE
};
struct Subject : std::enable_shared_from_this<Subject> {
  State state_;
  bool active=true;
  bool CanInteract() {return active;}
  struct Window {
    std::function<void()> callback;
    Window& DispatcherQueue() {return *this;}
    void TryEnqueue(std::function<void()> work) {callback=std::move(work);}
  } window_;
  QUEUE
};
struct WindowsWindow {
  struct PinnedGlanceController {
    State* state;
    enum class Phase{kLive} phase_=Phase::kLive;
    bool published_ready_=false, access_parked_=false, queued=false;
    uint64_t document_generation_=0,presented_generation_=0;
    struct Document {int url=1,title=2,identity=3;} actual;
    std::optional<Document> published_document_;
    struct Update {bool Run(int,int,bool){return true;}};
    struct Session {Update update;} session,*session_=&session;
    bool AccessAllowed() const {return true;}
    bool MatchesDocument(const Document& expected) const { return expected.identity==actual.identity; }
    std::optional<Document> ReadyDocument() const {return actual;}
    void QueueRefresh(){queued=true;}
    bool UpdateUi(const PinnedGlanceDisplay& display){return state->Update(&display);}
    bool PublishReady();
    void PresentGlance(PinnedGlanceDisplay);
  };
};
PUBLISH
PRESENT
int main() {
  auto subject=std::make_shared<Subject>();
  auto& state=subject->state_;
  PinnedGlanceTarget target{"target",L"Work",true};
  PinnedGlanceDisplay display{};
  display.version=kPinnedGlanceUiVersion;
  display.size=sizeof(display);
  display.targets=&target;
  display.target_count=1;
  display.can_promote=true;
  display.committed=L"https://example.test/form";
  assert(state.Update(&display));
  auto queue=[&] {subject->QueuePromotion("target");};
  auto dispatch=[&] {subject->window_.callback();};
  queue(); target.enabled=false; assert(state.Update(&display));
  target.enabled=true; assert(state.Update(&display)); dispatch();
  queue(); display.committed=L"https://example.test/redirect"; assert(state.Update(&display)); dispatch();
  queue(); display.can_promote=false; assert(state.Update(&display));
  display.can_promote=true; assert(state.Update(&display)); dispatch();
  queue(); subject->active=false; dispatch(); subject->active=true;
  assert(!state.actions);
  queue(); assert(state.Update(&display)); dispatch();
  assert(state.actions==1);
  // Two complete documents can share all fields if a refresh coalesces
  // a same-URL navigation and the menu never sees the loading state.
  WindowsWindow::PinnedGlanceController controller;
  controller.state=&state;
  assert(controller.PublishReady());
  controller.PresentGlance(display);
  queue();
  const auto menu_revision=state.promotion_revision;
  ++controller.actual.identity;
  assert(controller.PublishReady());
  assert(controller.presented_generation_!=controller.document_generation_);
  controller.PresentGlance(display);
  assert(controller.queued && !state.promote && state.promotion_revision!=menu_revision);
  controller.queued=false;
  assert(controller.PublishReady());
  controller.PresentGlance(display);
  assert(!controller.queued && state.promote && controller.presented_generation_==controller.document_generation_);
  dispatch(); assert(state.actions==1);
  queue(); dispatch(); assert(state.actions==2);
  queue(); auto late=subject->window_.callback; subject.reset(); late();
}
"""
        fixture = fixture.replace("PUBLISH", publish).replace("PRESENT", present)
        fixture = fixture.replace("DISPLAY", display).replace("UPDATE", update).replace("QUEUE", queue)
        PEERS.BASE.LinksSettingsTests.compile_run(self, fixture)

    def test_repeated_link_uses_only_the_same_live_page_on_this_desktop(self):
        source = (ROOT / "platforms/windows/chromium/window.cc").read_text()
        start = source.index("bool WindowsWindow::PinnedGlanceController::MatchesLink(")
        methods = source[start : source.index("bool WindowsWindow::PinnedGlanceController::Open(", start)]
        fixture = r"""
#include <cassert>
#include <functional>
#include <map>
#include <memory>
#include <string>
#include <vector>
namespace base { template <typename T> using FunctionRef = std::function<T>; }
using HWND = int;
using GURL = std::string;
using BOOL = bool;
constexpr int FALSE = 0, CLSCTX_ALL = 1, SW_SHOWNOACTIVATE = 4;
#define FAILED(v) ((v)<0)
#define __uuidof(x) 0
#define IID_PPV_ARGS(x) x
int foreground = 2, requests = 0, restores = 0, focuses = 0;
bool grant = true, iconic = false, here = true, failed = false;
void (*on_query)() = nullptr;
void (*on_restore)() = nullptr;
void (*on_activate)() = nullptr;
struct IVirtualDesktopManager {
  int IsWindowOnCurrentVirtualDesktop(HWND, BOOL* value) {
    if (on_query) on_query();
    *value = here;
    return failed ? -1 : 0;
  }
};
namespace Microsoft::WRL {
template<class T> using ComPtr = std::unique_ptr<T>;
}
int CoCreateInstance(int,void*,int,std::unique_ptr<IVirtualDesktopManager>* out) {
  *out = std::make_unique<IVirtualDesktopManager>();
  return 0;
}
int GetForegroundWindow() { return foreground; }
bool SetForegroundWindow(HWND w) { ++requests; if(grant)foreground=w; if(on_activate)on_activate(); return grant; }
void ShowWindow(HWND w,int mode) { assert(w==10&&mode==SW_SHOWNOACTIVATE); ++restores; iconic=false; if(on_restore)on_restore(); }
bool IsIconic(HWND) { return iconic; }
bool IsWindowEnabled(HWND) { return true; }
bool IsWindowVisible(HWND) { return true; }
bool GetCapture() { return false; }
bool PinnedGlancePopupsClear(HWND) { return true; }
bool ApplicationQuitPending() { return false; }
namespace javascript_dialogs {
struct AppModalDialogQueue {
  static AppModalDialogQueue* GetInstance() { static AppModalDialogQueue q; return &q; }
  bool HasActiveDialog() {return false;}
};
}
struct Page {
  GURL url="https://example.test/#one", original=url;
  std::vector<int> chain{1};
  bool IsCrashed() {return false;}
  auto& GetController() {return *this;}
  auto* GetVisibleEntry() {return this;}
  GURL GetVisibleURL() {return url;}
  GURL GetOriginalRequestURL() const {return original;}
  const auto& GetRedirectChain() const {return chain;}
};
struct WindowsWindow {
 struct PinnedGlanceController {
  using Self=PinnedGlanceController;
  bool preview=false,preview_child_=false,access_parked_=false,current=true,allowed=true;
  bool prepared_=false,prompt_=false,dialog_=false;
  enum class Phase {kLive,kClosing};
  Phase phase_=Phase::kLive;
  struct Key {int window=10;} key_;
  struct Session {std::string profile_id="one";} session, *session_=&session;
  struct UI {
    bool (*focus)(void*,Key)=+[](void*,Key k){assert(k.window==foreground);++focuses;return true;};
  } ui,*ui_=&ui;
  Page page,*page_=&page;
  bool Preview() const {return preview;}
  bool Current() const {return current;}
  bool AccessAllowed() const {return allowed;}
  bool CanInteract() const {return current&&allowed&&foreground==key_.window;}
  void* ContextToken() {return this;}
  static auto& Registry(){static std::map<int,std::shared_ptr<Self>> entries;return entries;}
  bool MatchesLink(const GURL&,const std::string&)const;
  static std::shared_ptr<Self> ReuseLink(const GURL&,const std::string&,base::FunctionRef<bool()>);
 };
};
METHODS
int main(){
 using Window=WindowsWindow::PinnedGlanceController;
 auto g=std::make_shared<Window>();
 Window::Registry()[1]=g;
 const GURL url=g->page.url;
 bool permitted=true;
 auto admitted=[&]{return permitted;};
 auto repeat=[&]{return Window::ReuseLink(url,"one",admitted);};
 assert(!Window::ReuseLink(url,"two",admitted));
 assert(!Window::ReuseLink("https://example.test/#two","one",admitted));
 here=false;assert(!repeat());here=true;
 failed=true;assert(!repeat());failed=false;
 g->preview=true;assert(!repeat());g->preview=false;
 permitted=false;assert(repeat()==g&&!requests);permitted=true;
 g->preview_child_=true;assert(repeat()==g&&!requests);g->preview_child_=false;
 g->allowed=false;assert(!repeat());g->allowed=true;
 g->page.url="https://example.test/other";assert(!repeat());
 g->page.chain.push_back(2);
 g->prepared_=true;assert(repeat()&&!requests);g->prepared_=false;
 grant=false;assert(repeat()&&requests==1&&!focuses);
 grant=true;iconic=true;
 assert(repeat()&&requests==2&&focuses==1&&restores==1&&foreground==10);
 foreground=2;
 iconic=true;
 on_restore=+[]{Window::Registry().at(1)->prompt_=true;};
 assert(repeat()==g&&requests==2&&focuses==1&&foreground==2);
 on_restore=nullptr;g->prompt_=false;
 on_activate=+[]{Window::Registry().at(1)->allowed=false;};
 assert(repeat()==g&&requests==3&&focuses==1);
 on_activate=nullptr;g->allowed=true;foreground=2;
 on_query=+[]{auto& entries=Window::Registry();entries.at(1)->current=false;entries.clear();};
 assert(!repeat()&&requests==3&&foreground==2);
}
"""
        PEERS.BASE.LinksSettingsTests.compile_run(self, fixture.replace("METHODS", methods))

    def test_renderer_click_leaves_the_winui_input_site_after_capture_ends(self):
        native = (ROOT / "platforms/windows/chromium/window.cc").read_text()
        methods = "\n".join(
            PEERS.method(native, signature)
            for signature in (
                "bool WindowsWindow::PinnedGlanceController::MatchesDocument(",
                "bool WindowsWindow::PinnedGlanceController::SameDocument(",
                "bool WindowsWindow::PinnedGlanceController::PreTranslate(",
                "void WindowsWindow::PinnedGlanceController::QueuePagePointerFocus(",
            )
        )
        fixture = r"""
#include <cassert>
#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <utility>
#include <vector>
#define FROM_HERE 0
using HWND=void*;
const HWND owner=(void*)1,site=(void*)2,viewport=(void*)3,endpoint=(void*)4,other=(void*)5;
HWND foreground,focus,hit,capture;
int transfers;
void TraceChildCancelFocus(HWND,int,int){}
struct POINT {int x=20,y=30;};
struct MSG {HWND hwnd;int message,wParam=0,lParam=0;POINT pt{};};
enum {WM_IME_STARTCOMPOSITION,WM_IME_ENDCOMPOSITION,WM_KEYDOWN,WM_SYSKEYDOWN,
      WM_LBUTTONDOWN,WM_RBUTTONDOWN,WM_MBUTTONDOWN,WM_ACTIVATE,WM_IME_COMPOSITION,
      WM_MOUSEWHEEL,WM_MOUSEHWHEEL,WM_POINTERDOWN,WM_LBUTTONUP,VK_CONTROL,VK_RMENU,WA_INACTIVE};
int LOWORD(int w){return w;}
int GetKeyState(int){return 0;}
bool MatchesDesktopShortcut(int,int,const MSG&){return false;}
HWND GetFocus(){return focus;}
HWND GetCapture(){return capture;}
HWND GetForegroundWindow(){return foreground;}
HWND WindowFromPoint(POINT point){assert(point.x==20&&point.y==30);return hit;}
HWND GetParent(HWND h){return h==viewport?owner:nullptr;}
bool IsChild(HWND h,HWND child){return h==owner?child!=other:h==viewport&&child==endpoint;}
bool IsWindowVisible(HWND h){return h==viewport;}
bool IsWindowEnabled(HWND h){return h==viewport;}
bool IsRendererFocusChild(HWND h,HWND v){return h==endpoint&&v==viewport;}
bool IsPrimarySiteFocus(HWND h,HWND f){return h==owner&&f==site;}
void SetFocus(HWND h){assert(h==endpoint&&!capture&&foreground==owner);focus=h;++transfers;}
namespace base{
template<class T> struct WeakPtr{
  T* v;
  T* get()const{return v;} T* operator->()const{return v;}
  explicit operator bool()const{return v;}
};
template<class... T>auto BindOnce(T... args){return std::bind_front(args...);}
struct SingleThreadTaskRunner {
  static auto GetCurrentDefault(){static SingleThreadTaskRunner runner;return &runner;}
  std::function<void()> task;
  void PostTask(int,std::function<void()> f){assert(!task);task=std::move(f);}
  void dispatch(){if(task)std::exchange(task,{})();}
};
}
namespace aura{
struct Window {
  base::WeakPtr<Window> GetWeakPtrAsWindow(){return {this};}
  Window* GetHost(){return nullptr;}
  bool has_input_method(){return false;}
  Window* GetInputMethod(){return nullptr;}
  Window* GetTextInputClient(){return nullptr;}
  bool HasCompositionText(){return false;}
  bool IsCandidatePopupOpen(){return false;}
};
}
namespace views{
struct Widget {
  bool closed=false;
  bool IsClosed(){return closed;}
  base::WeakPtr<Widget> GetWeakPtr(){return {this};}
  aura::Window* GetNativeWindow(){return nullptr;}
};
HWND HWNDForWidget(Widget*){return viewport;}
}
namespace content{
struct RenderWidgetHostViewBase {
  aura::Window native;
  HWND target=endpoint;
  HWND AccessibilityGetAcceleratedWidget(){return target;}
  aura::Window* GetNativeView(){return &native;}
};
struct WebContents {
  RenderWidgetHostViewBase view,replacement;
  bool changed=false;
  RenderWidgetHostViewBase* GetRenderWidgetHostView(){return changed?&replacement:&view;}
};
}
struct WindowsWindow{struct PinnedGlanceController;};
struct WindowsWindow::PinnedGlanceController:std::enable_shared_from_this<PinnedGlanceController>{
  enum class Phase{kLive,kCommitted};
  Phase phase_=Phase::kLive;
  bool access_parked_=false,published_ready_=true,composing_=false,preview=false,busy=false;
  unsigned revision=1; uint64_t input_epoch_=0;
  std::unique_ptr<views::Widget> widget_=std::make_unique<views::Widget>();
  std::unique_ptr<content::WebContents> page_=std::make_unique<content::WebContents>();
  struct Web{content::WebContents* p;auto web_contents(){return p;}} web{page_.get()},*web_=&web;
  struct Frame{unsigned identity;unsigned AsRenderFrameHostIfValid()const{return identity;}};
  struct Document {
    base::WeakPtr<content::WebContents> page;
    Frame document;
    int url,title,navigation;
  };
  bool presentable=true,failed=false;
  int title=1;
  std::optional<Document> PresentableDocument()const{
    if(!presentable||access_parked_)return std::nullopt;
    return Document{{page_.get()},{revision},1,title,1};
  }
  std::optional<Document> ErrorDocument()const{
    if(!failed||access_parked_)return std::nullopt;
    return Document{{page_.get()},{revision},1,title,1};
  }
  std::optional<Document> ReadyDocument()const{
    return published_ready_?PresentableDocument():std::nullopt;
  }
  bool MatchesDocument(const Document&)const;
  static bool SameDocument(const std::optional<Document>&,const Document&);
  struct Session {struct Touch{void Run(){}operator bool()const{return true;}}touch;} session,*session_=&session;
  struct Binding{int key,modifiers,action;};
  std::vector<Binding> bindings_;
  bool(*pretranslate_)(const MSG*)=nullptr;
  auto Pin(void*){return shared_from_this();}
  void* ContextToken(){return this;}
  bool AccessAllowed(){return !access_parked_;}
  bool ApplicationQuitPending(){return false;}
  HWND Window(){return owner;}
  bool Preview(){return preview;}
  bool CanInteract(){return !busy&&!capture&&foreground==owner&&AccessAllowed();}
  bool PreTranslatePreviewShortcut(const MSG&){return false;}
  bool PreTranslateBrowserShortcut(const MSG&){return false;}
  bool Shortcut(int){return false;}
  bool PreTranslate(const MSG&);
  void QueuePagePointerFocus(const MSG&,HWND);
};
METHODS
int main(){
  using Controller=WindowsWindow::PinnedGlanceController;
  auto* runner=base::SingleThreadTaskRunner::GetCurrentDefault();
  for(int mode=0;mode<29;++mode){
    auto self=std::make_shared<Controller>();
    self->preview=mode==1;
    // A committed page can receive clicks and request permissions while
    // subresources are still pending. It must remain ineligible to promote.
    if(mode>=18){
      self->published_ready_=false;
      const auto painted=self->PresentableDocument();
      assert(painted&&!self->MatchesDocument(*painted));
    }
    if(mode==21)self->presentable=false;
    if(mode>=25){
      self->presentable=false;
      self->failed=true;
      assert(!self->ReadyDocument()&&self->ErrorDocument());
    }
    foreground=owner;focus=site;hit=endpoint;capture=nullptr;transfers=0;
    assert(!self->PreTranslate({endpoint,WM_LBUTTONDOWN}));
    assert(!runner->task);
    capture=mode==2?nullptr:viewport;
    if(mode==13)capture=other;
    if(mode==14)focus=other;
    if(mode==15)hit=other;
    if(mode==16)self->composing_=true;
    // The DOM sees its click before the viewport releases native capture.
    assert(!self->PreTranslate({mode==2?endpoint:viewport,WM_LBUTTONUP}));
    assert(!transfers);
    capture=nullptr;
    switch(mode){
      case 3: foreground=other; break;
      case 4: ++self->revision; break;
      case 5: focus=other; break;
      case 6: self->PreTranslate({site,WM_KEYDOWN}); break;
      case 7: self->access_parked_=true; break;
      case 8: capture=other; break;
      case 9: hit=other; break;
      case 10:self->page_->changed=true;break;
      case 11:self->phase_=Controller::Phase::kCommitted;break;
      case 12:self.reset();break;
      case 17:self->busy=true;break;
      case 19:self->published_ready_=true;break;
      case 20:++self->revision;break;
      case 22:self->presentable=false;break;
      case 23:++self->title;break;
      case 24:self->PreTranslate({site,WM_LBUTTONDOWN});break;
      case 26:++self->revision;break;
      case 27:self->access_parked_=true;break;
      case 28:self->failed=false;self->presentable=true;break;
    }
    runner->dispatch();
    const bool accepted=mode<3||mode==18||mode==19||mode==25;
    assert(transfers==accepted);
    if(accepted)assert(focus==endpoint);
  }
}
"""
        PEERS.BASE.LinksSettingsTests.compile_run(self, fixture.replace("METHODS", methods))


if __name__ == "__main__":
    unittest.main()

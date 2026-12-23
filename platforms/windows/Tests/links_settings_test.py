"""Actual Links owning headers/method branches against explicit controlled peers.

These disposable host checks access no browser profile and are not a Windows
build, real HWND, compositor, OS registration, input or accessibility proof.
"""

import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]


def method(text, signature):
    start = text.index(signature)
    end = text.index("\n  }", start) + 4
    return text[start:end]


class LinksSettingsTests(unittest.TestCase):
    def compile_run(self, source, headers=None):
        compiler = os.environ.get("CXX") or shutil.which("clang++")
        self.assertIsNotNone(compiler)
        with tempfile.TemporaryDirectory(prefix="aven-links-check-") as temporary:
            stage = Path(temporary)
            for name, text in (headers or {}).items():
                target = stage / name
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_text(text)
            fixture = stage / "fixture.cc"
            fixture.write_text(source)
            executable = stage / "fixture"
            subprocess.run(
                [
                    compiler,
                    "-std=c++20",
                    "-Wall",
                    "-Wextra",
                    "-Werror",
                    "-fsanitize=address,undefined",
                    "-fno-omit-frame-pointer",
                    f"-I{stage}",
                    f"-I{ROOT}",
                    str(fixture),
                    "-o",
                    str(executable),
                ],
                check=True,
            )
            subprocess.run([executable], check=True)

    def test_glance_preference_does_not_require_the_full_links_editor(self):
        headers = {
            "aven_desktop/" + name: (ROOT / "platforms/desktop/prototype" / name).read_text()
            for name in ("aven_core_bridge.h", "settings_links_core_bridge.h")
        }
        headers["base/memory/raw_ptr.h"] = "template<class T> using raw_ptr = T*;\n"
        self.compile_run(
            r"""
#include "platforms/desktop/chromium/links_settings_core.h"
#include <cassert>
int main() {
  int32_t global = 0;
  aven::LinksSettingsCore core;
  core.workspace = &global;
  core.visit = [](void* source, void* sink, AvenCoreLinksSettingsVisitor visit) {
    visit(sink, *static_cast<int32_t*>(source), 0, 1, 0, 6);
    return int32_t{1};
  };
  core.dispose = [](char*) {};
  assert(!aven::ReadLinksSettings(core));
  core.set = [](void*, int32_t, int32_t, int32_t, char**) { return int32_t{0}; };
  assert(core.preferences_available() && !core.complete());
  auto saved = aven::ReadLinksSettings(core);
  assert(saved && !saved->flags[AVEN_LINKS_GLOBAL_GLANCE]);
  assert(saved->flags[AVEN_LINKS_EXTERNAL_GLANCE]);
  global = 1;
  assert(aven::ReadLinksSettings(core)->flags[AVEN_LINKS_GLOBAL_GLANCE]);
  global = 2;
  assert(!aven::ReadLinksSettings(core));
  core.workspace = nullptr;
  assert(!core.preferences_available() && !aven::ReadLinksSettings(core));
}
""",
            headers,
        )

    def test_actual_hotkey_registration_and_house_keepalive_boundaries(self):
        native = (ROOT / "platforms/windows/chromium/window.cc").read_text()
        desktop = (ROOT / "platforms/desktop/chromium/desktop.cc").read_text()
        lease = method(native, "  void SyncLinksKeepAlive(")
        closed = method(desktop, "  void WindowClosed() {")
        failure = method(native, "  void GlobalGlanceRegistrationFailed(")
        windows = r"""
#pragma once
#include <cstdint>
#include <cwchar>
using UINT=unsigned; using DWORD=unsigned long; using BOOL=int; using WORD=unsigned short;
using WPARAM=uintptr_t; using LPARAM=intptr_t; using LRESULT=intptr_t; using LONG_PTR=intptr_t;
using HINSTANCE=void*; using HMENU=void*;
struct Window { LONG_PTR data=0; }; using HWND=Window*;
#define CALLBACK
#define LOWORD(x) (static_cast<WORD>(static_cast<uintptr_t>(x)&65535))
#define HIWORD(x) (static_cast<WORD>((static_cast<uintptr_t>(x)>>16)&65535))
constexpr UINT MOD_NOREPEAT=0x4000, WM_NCCREATE=0x81, WM_NCDESTROY=0x82, WM_HOTKEY=0x312;
constexpr int GWLP_USERDATA=-21; inline HWND HWND_MESSAGE=reinterpret_cast<HWND>(-3);
constexpr DWORD ERROR_CLASS_ALREADY_EXISTS=1410, ERROR_HOTKEY_NOT_REGISTERED=1419;
using WNDPROC=LRESULT(*)(HWND,UINT,WPARAM,LPARAM);
struct WNDCLASSW { WNDPROC lpfnWndProc=nullptr; HINSTANCE hInstance=nullptr; const wchar_t* lpszClassName=nullptr; };
struct CREATESTRUCTW { void* lpCreateParams; };
inline WNDCLASSW registered_class; inline Window owned_window; inline DWORD error=0;
inline unsigned registers=0, unregisters=0; inline bool fail_register=false, fail_unregister=false, os_registered=false;
inline UINT current_modifiers=0,current_key=0;
inline LONG_PTR GetWindowLongPtrW(HWND w,int) { return w->data; }
inline LONG_PTR SetWindowLongPtrW(HWND w,int,LONG_PTR value) { w->data=value; return 0; }
inline LRESULT DefWindowProcW(HWND,UINT,WPARAM,LPARAM) { return 1; }
inline HINSTANCE GetModuleHandleW(const wchar_t*) { return reinterpret_cast<void*>(1); }
inline unsigned short RegisterClassW(const WNDCLASSW* type) { registered_class=*type; return 1; }
inline DWORD GetLastError() { return error; }
inline BOOL GetClassInfoW(HINSTANCE,const wchar_t*,WNDCLASSW* type) { *type=registered_class; return 1; }
inline HWND CreateWindowExW(DWORD,const wchar_t*,const wchar_t*,DWORD,int,int,int,int,HWND,HMENU,HINSTANCE,void* value) {
  CREATESTRUCTW create{value}; registered_class.lpfnWndProc(&owned_window,WM_NCCREATE,0,reinterpret_cast<LPARAM>(&create)); return &owned_window;
}
inline BOOL DestroyWindow(HWND window) { registered_class.lpfnWndProc(window,WM_NCDESTROY,0,0); return 1; }
inline BOOL RegisterHotKey(HWND,int,UINT modifiers,UINT key) { ++registers; if(fail_register)return 0; os_registered=true;current_modifiers=modifiers&~MOD_NOREPEAT;current_key=key;return 1; }
inline BOOL UnregisterHotKey(HWND,int) { ++unregisters; if(fail_unregister){error=5;return 0;} os_registered=false;return 1; }
inline void Press(UINT key,UINT modifiers) { registered_class.lpfnWndProc(&owned_window,WM_HOTKEY,0x4156,static_cast<LPARAM>((key<<16)|modifiers)); }
"""
        callback = r"""
#pragma once
#include <functional>
#include <utility>
namespace base {
template<class> class RepeatingCallback;
template<class R,class... A> class RepeatingCallback<R(A...)> {
 public: RepeatingCallback()=default; template<class F> RepeatingCallback(F f):f_(std::move(f)){}
 R Run(A... args) const { return f_(args...); }
 private: std::function<R(A...)> f_;
};
}
"""
        source = (
            r"""
#include "platforms/windows/chromium/global_glance_hotkey.h"
namespace aven {
"""
            + native[
                native.index("GlobalGlanceHotKey::GlobalGlanceHotKey(") : native.index(
                    "\n}", native.index("GlobalGlanceHotKey::~GlobalGlanceHotKey(")
                )
                + 2
            ]
            + r"""
}
#include <array>
#include <cassert>
#include <deque>
#include <memory>
#include <string>
#include <vector>
#define BUILDFLAG(x) 1
using aven::GlobalGlanceHotKey;
unsigned keepalives=0;
enum class KeepAliveOrigin { BROWSER }; enum class KeepAliveRestartOption { DISABLED };
struct ScopedKeepAlive { ScopedKeepAlive(KeepAliveOrigin,KeepAliveRestartOption){++keepalives;} ~ScopedKeepAlive(){--keepalives;} };
struct Values { std::array<bool,4> flags{}; };
struct Core { void* workspace; int(*set)(void*,int,int,int,char**); void(*dispose)(char*); };
constexpr int AVEN_LINKS_GLOBAL_GLANCE=0,AVEN_WORKSPACE_OK=0;
bool global_preference=true, refuse=false; unsigned writes=0;
std::optional<Values> ReadLinksSettings(const Core&) { Values v;v.flags[0]=global_preference;return v; }
struct WindowsWindow {
  std::unique_ptr<GlobalGlanceHotKey> links_hotkey_;
  std::unique_ptr<ScopedKeepAlive> links_keep_alive_;
  std::wstring links_status_; unsigned notifications=0,publications=0;
  std::optional<Core> GetLinksPreferencesCore() {
    return Core{nullptr,+[](void*,int,int expected,int value,char**){++writes;if(refuse||global_preference!=bool(expected))return 1;global_preference=value;return 0;},+[](char*){}};
  }
  void NotifyOtherWindowOfWorkspaceChange(){++notifications;}
  void PublishLinksSettings(){++publications;}
"""
            + lease
            + "\n"
            + failure
            + r"""
};
struct Parts {
  std::shared_ptr<WindowsWindow> window_;
  std::unique_ptr<ScopedKeepAlive> keep_alive_;
  std::unique_ptr<int> restore_close_primary_,windowless_external_;
  std::vector<int> regular_windows_; std::deque<int> external_links_; bool primary_closed_=false;
  unsigned wakes=0;void WakeExternal(){++wakes;}
"""
            + closed
            + r"""
};
int main() {
  auto owner=std::make_shared<WindowsWindow>(); unsigned pressed=0; uint64_t generation=0;
  owner->links_hotkey_=std::make_unique<GlobalGlanceHotKey>([&](uint64_t value){++pressed;generation=value;},[&](const wchar_t* text){owner->GlobalGlanceRegistrationFailed(text);});
  auto& hotkey=*owner->links_hotkey_;
  assert(hotkey.Sync(std::nullopt)&&registers==0);
  assert(hotkey.Sync(GlobalGlanceHotKey::Chord{78,3,1})&&registers==1);
  assert(hotkey.Matches(GlobalGlanceHotKey::Chord{78,3,1}));
  assert(!hotkey.Matches(GlobalGlanceHotKey::Chord{78,3,2}));
  assert(!hotkey.Matches(GlobalGlanceHotKey::Chord{79,3,1}));
  assert(!hotkey.Matches(std::nullopt));
  assert(hotkey.Sync(GlobalGlanceHotKey::Chord{78,3,1})&&registers==1);
  Press(78,3); assert(pressed==1&&generation==1); Press(79,3); assert(pressed==1);
  owner->SyncLinksKeepAlive(true,false,false); assert(keepalives==1);
  Parts parts;parts.window_=owner;parts.keep_alive_=std::make_unique<ScopedKeepAlive>(KeepAliveOrigin::BROWSER,KeepAliveRestartOption::DISABLED);
  assert(keepalives==2);parts.WindowClosed();assert(parts.window_==owner&&parts.primary_closed_&&keepalives==1&&parts.wakes==1);
  assert(hotkey.Sync(std::nullopt));owner->SyncLinksKeepAlive(true,true,false);assert(keepalives==1);
  Press(78,3);assert(pressed==1);
  owner->SyncLinksKeepAlive(true,false,true);assert(keepalives==0);
  assert(hotkey.Sync(GlobalGlanceHotKey::Chord{79,3,2}));owner->SyncLinksKeepAlive(true,false,false);assert(keepalives==1);
  Press(79,3);assert(pressed==2&&generation==2);
  assert(hotkey.Sync(std::nullopt));fail_register=true;
  assert(!hotkey.Sync(GlobalGlanceHotKey::Chord{80,3,3}));assert(!global_preference&&writes==1);
  owner->SyncLinksKeepAlive(false,false,false);assert(keepalives==0);
  fail_register=false;global_preference=true;refuse=true;
  owner->GlobalGlanceRegistrationFailed(L"Conflict");assert(global_preference&&writes==2&&owner->links_status_.find(L"could not save")!=std::wstring::npos);
  refuse=false;assert(hotkey.Sync(GlobalGlanceHotKey::Chord{80,3,4}));
  fail_unregister=true;assert(!hotkey.Sync(std::nullopt));assert(!hotkey.registered()&&!hotkey.released());
  Press(80,3);assert(pressed==2);fail_unregister=false;assert(hotkey.Sync(std::nullopt)&&hotkey.released());
  owner->links_hotkey_.reset();owner->SyncLinksKeepAlive(false,false,true);assert(keepalives==0);
}
"""
        )
        self.compile_run(source, {"windows.h": windows, "base/functional/callback.h": callback})

    def test_actual_owned_page_navigation_tail_loads_or_resumes_the_same_page_once(self):
        native = (ROOT / "platforms/windows/chromium/window.cc").read_text()
        start = native.index("content::WebContents* WindowsWindow::PinnedGlanceController::OpenLink(")
        end = native.index("\nbool WindowsWindow::PinnedGlanceController::OpenFromGlance(", start)
        owning = native[start:end]
        self.assertIn("Initialize(request.url, nullptr, std::move(created), false)", owning)
        self.assertIn("!origin->MatchesModifierGlance(request, true)", owning)
        tail = owning[owning.index("  const auto page = self->page_->GetWeakPtr();") : owning.rindex("\n}")]
        source = (
            r"""
#include <cassert>
#include <functional>
#include <memory>
#include <tuple>
#include <utility>
#include <vector>
#include <optional>
#include <string>
#define FROM_HERE 0
namespace base {
template<class T> struct WeakPtr { T* value=nullptr;std::weak_ptr<bool> alive;
  T* get()const{auto flag=alive.lock();return flag&&*flag?value:nullptr;}
  explicit operator bool()const{return get();}T* operator->()const{return get();}
};
inline std::vector<std::function<void()>> tasks;
struct SingleThreadTaskRunner {static SingleThreadTaskRunner* GetCurrentDefault(){static SingleThreadTaskRunner runner;return &runner;}
 template<class F>void PostTask(int,F f){tasks.emplace_back(std::move(f));}
};
template<class F,class...A>auto BindOnce(F f,A...a){return [f,arguments=std::make_tuple(std::move(a)...)]()mutable{std::apply(f,std::move(arguments));};}
}
namespace content {
struct NavigationHandle{};
struct OpenURLParams{int marker=1;};
struct NavigationController {
 struct LoadURLParams{int marker;int frame_tree_node_id=0;std::optional<int> initiator_origin;int source_site_instance=0;std::string extra_headers;
 explicit LoadURLParams(const OpenURLParams& p):marker(p.marker),source_site_instance(1),extra_headers("source headers"){}
 explicit LoadURLParams(int url):marker(url){}
 };
 unsigned loads=0;int marker=0;NavigationHandle navigation;
 NavigationHandle* LoadURLWithParams(const LoadURLParams& p){assert(p.frame_tree_node_id==0);
 if(p.marker==99)assert(p.initiator_origin&&p.source_site_instance==0&&p.extra_headers.empty());
 ++loads;marker=p.marker;return &navigation;}
};
struct WebContents {
 std::shared_ptr<bool> alive=std::make_shared<bool>(true);NavigationController controller;unsigned resumes=0;
 ~WebContents(){*alive=false;}base::WeakPtr<WebContents> GetWeakPtr(){return {this,alive};}
 NavigationController& GetController(){return controller;}void ResumeLoadingCreatedWebContents(){++resumes;}
};
}
struct Callback {std::function<void(content::NavigationHandle&)> f;explicit operator bool()const{return !!f;}
 void Run(content::NavigationHandle& navigation){std::exchange(f,{})(navigation);}
};
struct Controller:std::enable_shared_from_this<Controller>{
 using PinnedGlanceController=Controller;
 enum class Phase{kLive,kRetired};Phase phase_=Phase::kLive;bool current=true,accessible=true;
 std::unique_ptr<content::WebContents> page_=std::make_unique<content::WebContents>();
 static inline std::shared_ptr<Controller> registered;
 int ContextToken()const{return 1;}static std::shared_ptr<Controller> Pin(int){return registered;}
 bool Current()const{return current;}bool AccessAllowed()const{return accessible;}
 static content::WebContents* Transfer(std::shared_ptr<Controller> self,bool resume,const content::OpenURLParams* params,Callback callback,bool reassigned=false){
 struct Request{struct Source{std::string profile_id="same";}source;std::string profile="same";int url=99;}request;
 if(reassigned)request.source.profile_id="other";
"""
            + tail
            + r"""
 }
};
int main(){
 using Controller=Controller;content::OpenURLParams params{42};unsigned callbacks=0;
 auto fresh=std::make_shared<Controller>();Controller::registered=fresh;auto* original=fresh->page_.get();
 assert(Controller::Transfer(fresh,false,&params,Callback{[&](auto&){++callbacks;}})==original);
 assert(original->controller.loads==1&&original->controller.marker==42&&original->resumes==0&&callbacks==1&&base::tasks.empty());
 auto assigned=std::make_shared<Controller>();Controller::registered=assigned;original=assigned->page_.get();
 assert(Controller::Transfer(assigned,false,&params,{},true)==original);assert(original->controller.loads==1&&original->controller.marker==99);
 auto created=std::make_shared<Controller>();Controller::registered=created;original=created->page_.get();
 assert(Controller::Transfer(created,true,nullptr,{})==original);
 assert(original->controller.loads==0&&original->resumes==0&&base::tasks.size()==1);
 auto run=std::move(base::tasks.back());base::tasks.clear();run();assert(original->resumes==1&&original->controller.loads==0);
 Controller::Transfer(created,true,nullptr,{});created->accessible=false;
 run=std::move(base::tasks.back());base::tasks.clear();run();assert(original->resumes==1);
 created->accessible=true;Controller::Transfer(created,true,nullptr,{});Controller::registered.reset();created.reset();
 run=std::move(base::tasks.back());base::tasks.clear();run();
}
"""
        )
        self.compile_run(source)

    def test_glance_archive_picker_uses_supported_unique_intervals(self):
        self.compile_run(
            r"""
#include "platforms/windows/WinUI/GlanceArchiveChoices.h"
#include <cassert>
#include <string_view>
int main() {
  using namespace aven::winui;
  constexpr int hours[] = {0, 1, 6, 12, 24, 168, 720};
  constexpr std::wstring_view labels[] = {L"Never", L"1 hour", L"6 hours", L"12 hours", L"24 hours", L"7 days", L"30 days"};
  static_assert(std::size(kGlanceArchiveChoices) == std::size(hours));
  for (int index = 0; index < 7; ++index) {
    assert(GlanceArchiveIndex(hours[index]) == index);
    assert(kGlanceArchiveChoices[index].label == labels[index]);
  }
  assert(GlanceArchiveIndex(-1) == -1 && GlanceArchiveIndex(5) == -1);
}
"""
        )

    def test_glance_timer_renews_reading_time_and_only_closes_idle_background_pages(self):
        window = (ROOT / "platforms/windows/chromium/window.cc").read_text()
        begin = window.index("void WindowsWindow::PinnedGlanceController::ArchiveInactiveAll()")
        end = window.index("void WindowsWindow::PinnedGlanceController::RequestClose(", begin)
        self.compile_run(
            r"""
#include <cassert>
#include <map>
#include <memory>
#include <vector>
using HWND = int;
constexpr int GW_OWNER = 4;
HWND foreground = 0, popupOwner = 0;
HWND GetForegroundWindow() { return foreground; }
HWND GetWindow(HWND, int) { return popupOwner; }
bool quitting = false;
bool ApplicationQuitPending() { return quitting; }
struct Action {
  int calls = 0;
  bool value = true;
  bool Run() { ++calls; return value; }
  explicit operator bool() const { return true; }
};
struct Session { Action can_archive, archive, touch; };
class WindowsWindow {
 public:
  struct PinnedGlanceController {
    enum class Phase { kLive, kClosing };
    Phase phase_ = Phase::kLive;
    bool quiet = true, loaded = true, access_parked_ = false;
    int hwnd = 0, closes = 0;
    std::unique_ptr<Session> session_ = std::make_unique<Session>();
    static auto& Registry() {
      static std::map<int, std::shared_ptr<PinnedGlanceController>> entries;
      return entries;
    }
    static auto Pin(int id) { return Registry().at(id); }
    int ContextToken() { return hwnd; }
    HWND Window() { return hwnd; }
    bool Current() { return true; }
    bool AccessAllowed() { return true; }
    bool ArchiveDocumentSafe() { return quiet; }
    bool ReadyDocument() { return loaded; }
    void RequestClose(bool archive) { assert(archive); ++closes; phase_ = Phase::kClosing; }
    static void ArchiveInactiveAll();
  };
};
#include "archive_tick.inc"
int main() {
  using Glance = WindowsWindow::PinnedGlanceController;
  auto& pages = Glance::Registry();
  for (int id = 1; id <= 7; ++id) {
    pages[id] = std::make_shared<Glance>();
    pages[id]->hwnd = id;
  }
  foreground = 1;
  pages[2]->quiet = false;
  pages[3]->loaded = false;
  pages[4]->access_parked_ = true;
  pages[5]->session_->can_archive.value = false;
  pages[6]->phase_ = Glance::Phase::kClosing;
  quitting = true;
  Glance::ArchiveInactiveAll();
  assert(!pages[7]->closes);
  quitting = false;
  Glance::ArchiveInactiveAll();
  foreground = 8;
  popupOwner = 1;
  Glance::ArchiveInactiveAll();
  assert(pages[1]->session_->touch.calls == 2);
  assert(pages[1]->session_->can_archive.calls == 0);
  for (int id = 1; id <= 6; ++id) assert(!pages[id]->closes);
  assert(pages[7]->closes == 1);
}
""",
            {"archive_tick.inc": window[begin:end]},
        )

    def test_actual_media_observer_refuses_active_unknown_unload_and_capture_pages(self):
        common = r"""
#pragma once
#include <compare>
namespace content {
using GlobalRenderFrameHostId=int;
struct MediaPlayerId { int frame_routing_id=1,id=1; auto operator<=>(const MediaPlayerId&)const=default; };
struct WebContents;
struct RenderFrameHost { int id=1;WebContents* owner=nullptr;int GetGlobalId()const{return id;}static RenderFrameHost* FromID(int); };
inline RenderFrameHost frame;
inline RenderFrameHost* RenderFrameHost::FromID(int id){return id==frame.id?&frame:nullptr;}
// Chromium seeds a blank page with a history entry before the first load.
struct NavigationController { bool initial=true;bool IsInitialBlankNavigation()const{return initial;} };
struct WebContents {
 NavigationController controller;bool destroyed=false,audible=false,captured=false,video=false,document=false,unload=false;
 NavigationController& GetController(){return controller;}
 bool IsBeingDestroyed()const{return destroyed;} bool IsCurrentlyAudible()const{return audible;} bool IsBeingCaptured()const{return captured;}
 bool HasPictureInPictureVideo()const{return video;} bool HasPictureInPictureDocument()const{return document;} bool NeedToFireBeforeUnloadOrUnloadEvents()const{return unload;}
 static WebContents* FromRenderFrameHost(RenderFrameHost* host){return host->owner;}
};
class WebContentsObserver {
 public:struct MediaPlayerInfo{};enum class MediaStoppedReason{Stopped};
 explicit WebContentsObserver(WebContents* page):page_(page){} virtual ~WebContentsObserver()=default;
 WebContents* web_contents()const{return page_;}
 virtual void MediaStartedPlaying(const MediaPlayerInfo&,const MediaPlayerId&){}
 virtual void MediaStoppedPlaying(const MediaPlayerInfo&,const MediaPlayerId&,MediaStoppedReason){}
 virtual void MediaDestroyed(const MediaPlayerId&){}
 virtual void OnFrameIsCapturingMediaStreamChanged(RenderFrameHost*,bool){}
 virtual void RenderFrameDeleted(RenderFrameHost*){}
 private:WebContents* page_;
};
class PeerConnectionTrackerHostObserver {
 public:
 virtual ~PeerConnectionTrackerHostObserver()=default;
 virtual void OnPeerConnectionUpdated(int,int,const std::string&,const std::string&){}
 virtual void OnPeerConnectionRemoved(int,int){}
};
}
"""
        wrappers = {
            f"content/public/browser/{name}.h": '#include "common.h"\n'
            for name in [
                "media_player_id",
                "peer_connection_tracker_host_observer",
                "navigation_controller",
                "render_frame_host",
                "web_contents",
                "web_contents_observer",
            ]
        }
        wrappers["common.h"] = common
        window = (ROOT / "platforms/windows/chromium/window.cc").read_text()
        start = window.index("GlanceArchiveActivity::GlanceArchiveActivity(")
        end = window.index("GlobalGlanceHotKey::GlobalGlanceHotKey(", start)
        wrappers["activity.inc"] = window[start:end]
        self.compile_run(
            r"""
#include <string>
#include "platforms/windows/chromium/glance_archive_activity.h"
namespace aven {
#include "activity.inc"
}
#include <cassert>
int main(){
 content::WebContents page;content::frame.owner=&page;aven::GlanceArchiveActivity activity(&page);
 auto* events=static_cast<content::WebContentsObserver*>(&activity);
 assert(activity.Quiet());page.audible=true;assert(!activity.Quiet());page.audible=false;
 for(bool* flag:{&page.captured,&page.video,&page.document,&page.unload,&page.destroyed}){*flag=true;assert(!activity.Quiet());*flag=false;}
 events->MediaStartedPlaying({},{});assert(!activity.Quiet());events->MediaStoppedPlaying({},{},content::WebContentsObserver::MediaStoppedReason::Stopped);assert(activity.Quiet());
 auto* peers=static_cast<content::PeerConnectionTrackerHostObserver*>(&activity);
 peers->OnPeerConnectionUpdated(2,3,"connectionstatechange","connected");assert(activity.Quiet());
 peers->OnPeerConnectionUpdated(1,3,"connectionstatechange","connected");assert(!activity.Quiet());peers->OnPeerConnectionRemoved(1,3);assert(activity.Quiet());
 events->OnFrameIsCapturingMediaStreamChanged(&content::frame,true);assert(!activity.Quiet());events->RenderFrameDeleted(&content::frame);assert(activity.Quiet());
 content::WebContents adopted;adopted.controller.initial=false;aven::GlanceArchiveActivity unknown(&adopted);assert(!unknown.Quiet());
}
""",
            wrappers,
        )

    def test_actual_postclose_archive_branch_saves_before_close_and_keeps_refusals(self):
        text = (ROOT / "platforms/windows/chromium/window.cc").read_text()
        begin = text.index("void WindowsWindow::PinnedGlanceController::RequestClose(bool archive)")
        start = text.index("            if (!self || !self->Current()", begin)
        end = text.index("            self->page_->ClosePage();", start) + len("            self->page_->ClosePage();")
        branch = text[start:end]
        cancel_start = text.index("void WindowsWindow::PinnedGlanceController::CancelClose()")
        cancel_end = text.index("\nvoid WindowsWindow::PinnedGlanceController::FinishClose()", cancel_start)
        cancel = text[cancel_start:cancel_end]
        self.compile_run(
            r"""
#include <cassert>
#include <functional>
#include <memory>
#include <optional>
#include <string>
struct Frame{};struct WeakDocument{Frame* frame=nullptr;Frame* AsRenderFrameHostIfValid()const{return frame;}};
struct Page;
struct WeakPage{Page* value=nullptr;Page* get()const{return value;}};
struct Entry{int id=1;std::string url="https://owned.test/";int GetUniqueID()const{return id;}const std::string& GetURL()const{return url;}};
struct Navigation{Entry entry;bool pending=false,reload=false;Entry* GetLastCommittedEntry(){return &entry;}void* GetPendingEntry(){return pending?this:nullptr;}bool NeedsReload()const{return reload;}};
struct Page{Frame frame;Navigation navigation;std::string url="https://owned.test/",title="Owned",draft="kept draft";bool crashed=false,loading=false,completed=true;unsigned closed=0;
 Frame* GetPrimaryMainFrame(){return &frame;}Navigation& GetController(){return navigation;}
 const std::string& GetLastCommittedURL()const{return url;}const std::string& GetTitle()const{return title;}
 bool IsCrashed()const{return crashed;}bool IsLoading()const{return loading;}bool IsDocumentOnLoadCompletedInPrimaryMainFrame()const{return completed;}
 void ClosePage(){++closed;}
};
struct Session{
 bool refuse=false;unsigned commits=0,cancels=0;
 struct Archive{Session* owner;std::u16string Run(const std::string&,const std::string&,const std::string&){++owner->commits;return owner->refuse?u"Save refused":u"";}}archive{this};
 struct Finish{Session* owner;bool Run(const std::string&,bool closed){assert(!closed);++owner->cancels;return true;}}finish_close{this};
};
class WindowsWindow{public:class PinnedGlanceController{
 public:enum class Phase{kLive,kClosing};
 struct Document{WeakPage page;WeakDocument document;std::string url,title;int navigation;};
 std::unique_ptr<Page> page_=std::make_unique<Page>();std::unique_ptr<Session> session_=std::make_unique<Session>();
 std::optional<Document> close_document_;bool current=true,allowed=true,access_parked_=false,quiet=true,archive_requested_=true;
 Phase phase_=Phase::kClosing;std::string close_token_="token";std::u16string error_;unsigned refresh=0;
 PinnedGlanceController(){close_document_=Document{{page_.get()},{&page_->frame},page_->url,page_->title,1};}
 bool Current()const{return current;}bool AccessAllowed()const{return allowed;}bool ArchiveDocumentSafe()const{return quiet;}
 void Report(std::u16string error){error_=std::move(error);}void QueueRefresh(){++refresh;}
 void CancelClose();
};};
"""
            + cancel
            + r"""
using Controller=WindowsWindow::PinnedGlanceController;
void Pending(std::shared_ptr<Controller> self){using Phase=Controller::Phase;
"""
            + branch
            + r"""
}
int main(){
 auto good=std::make_shared<Controller>();Pending(good);assert(good->session_->commits==1&&good->page_->closed==1&&!good->archive_requested_);
 auto failed=std::make_shared<Controller>();failed->session_->refuse=true;Pending(failed);assert(failed->session_->commits==1&&failed->session_->cancels==1&&failed->page_->closed==0&&failed->page_->draft=="kept draft"&&failed->phase_==Controller::Phase::kLive);
 for(int scenario=0;scenario<8;++scenario){auto stale=std::make_shared<Controller>();Frame changed;
  if(scenario==0)stale->close_document_->document.frame=&changed;
  if(scenario==1)stale->page_->navigation.entry.id=2;
  if(scenario==2)stale->page_->url="https://changed.test/";
  if(scenario==3)stale->page_->title="Changed";
  if(scenario==4)stale->page_->loading=true;
  if(scenario==5)stale->page_->navigation.pending=true;
  if(scenario==6)stale->quiet=false;
  if(scenario==7)stale->allowed=false;
  Pending(stale);assert(stale->session_->commits==0&&stale->session_->cancels==1&&stale->page_->closed==0&&stale->page_->draft=="kept draft");
 }
 auto manual=std::make_shared<Controller>();manual->archive_requested_=false;Pending(manual);assert(manual->session_->commits==0&&manual->page_->closed==1);
 Pending(nullptr);
}
"""
        )


if __name__ == "__main__":
    unittest.main()

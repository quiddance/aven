"""Compile the Windows website fullscreen adapter with synchronous host peers.

The actual Blink document/observer policy is exercised by the shared tests.
These peers cover Windows routing, callbacks and lifetime, without operating
a real browser, compositor or HWND.
"""

import unittest

import links_settings_test as peer


class WebsiteFullscreenNativeTests(unittest.TestCase):
    def test_glance_bindings_and_failed_regular_layout(self):
        window = (peer.ROOT / "platforms/windows/chromium/window.cc").read_text()
        start = window.index("bool WindowsWindow::PinnedGlanceController::PreTranslateBrowserShortcut(")
        route = window[
            window.index("  for (const auto& binding", start) : window.index(
                '    if (binding.command == "quit")', start
            )
        ]
        route += (
            "    assert(false); }\n" + window[window.index("  const auto defaults", start) : window.index("\n}", start)]
        )
        fixture = r"""
#include <algorithm>
#include <cassert>
#include <string>
#include <optional>
#include <vector>
struct MSG{int wParam,lParam=0;};
struct Binding{std::string command;int key,modifiers=0;};
struct Page{
 bool focused=true;
 int edits=0;
 bool ContainsOrIsFocusedWebContents(){return focused;}
};
struct Key{int window=1;};
namespace base { int UTF8ToUTF16(int k){return k;} }
bool MatchesDesktopShortcut(int k,int,MSG m){return k==m.wParam;}
bool IsBrowserShortcutEditing(std::string command){return command=="paste";}
int foreground=1;
int GetForegroundWindow(){return foreground;}
bool IsWindowEnabled(int){return true;}
bool GetCapture(){return false;}
namespace javascript_dialogs {
struct AppModalDialogQueue{
 static AppModalDialogQueue* GetInstance(){static AppModalDialogQueue a;return &a;}
 bool HasActiveDialog(){return false;}
};
}
namespace windows {
void PerformShortcutPageAction(Page& p,std::string command){assert(command=="paste");++p.edits;}
}
bool owned=true;
struct WebsiteFullscreen{
 int id=2,exits=0;
 static bool IsCurrent(Key,Page*){return owned;}
 static bool ExitCommand(Key,std::string){return true;}
 int serial(){return id;}
 void Exit(){++exits;}
};
struct RECT{int right=1000,bottom=800;};
bool GetClientRect(int,RECT*){return true;}
struct Widget{bool IsClosed(){return false;}};
namespace views{int HWNDForWidget(Widget*){return 2;}}
struct Host{
 WebsiteFullscreen website_fullscreen_;
 struct {bool GetWeakPtr(){return true;}}weak_factory_;
 Page page;
 Page* WebsitePage(){return &page;}
 struct {
   std::optional<std::vector<Binding>> Run(int scope){
     assert(scope==6);return std::vector<Binding>{{"paste",'V'}};
   }
 }browser_shortcuts;
 Host* session_=this;
 std::vector<Binding> effective{{"paste",'V'},{"fullscreen",11}};
 bool Handle(MSG message){
   bool fullscreen=true;
   int serial=2;
   Key key;
   auto* bindings=&effective;
   DISPATCH
 }
 struct NativeLayout{
   int x=0,y=0,width=1000,height=800;
   bool visible=true;
   bool operator==(const NativeLayout&)const=default;
 }actual;
 int host_=1;
 struct Renderer:Widget{Widget* get(){return this;}}renderer;
 struct {Renderer* p; Widget* get(){return p;} Renderer* operator->(){return p;} operator bool(){return p;}}renderer_{&renderer};
 bool applied=true;
 bool ApplyLayout(NativeLayout){return applied;}
 NativeLayout ReadSettingsDockLayout(int){return actual;}
 LAYOUT
};
int main(){
 Host h;
 assert(h.Handle({'V'})&&h.page.edits==1);
 h.effective.front().key='K';
 assert(h.Handle({'V'})&&h.page.edits==1);
 assert(h.Handle({'K'})&&h.page.edits==2);
 owned=false;assert(h.Handle({'K'})&&h.page.edits==2);owned=true;
 h.page.focused=false;assert(h.Handle({'K'})&&h.page.edits==2);h.page.focused=true;
 foreground=3;assert(h.Handle({'K'})&&h.page.edits==2);
 h.ApplyWebsiteLayout({});assert(!h.website_fullscreen_.exits);
 h.applied=false;h.ApplyWebsiteLayout({});assert(h.website_fullscreen_.exits==1);
 h.applied=true;h.actual.x=20;h.ApplyWebsiteLayout({});assert(h.website_fullscreen_.exits==2);
}
"""
        code = fixture.replace("DISPATCH", route).replace("LAYOUT", peer.method(window, "void ApplyWebsiteLayout("))
        peer.LinksSettingsTests.compile_run(self, code)

    def test_owner_serial_exit_and_reentrant_presentation(self):
        native = peer.ROOT / "platforms/windows/chromium"

        def without_includes(name):
            return "\n".join(
                line for line in (native / name).read_text().splitlines() if not line.startswith("#include")
            )

        source = r"""
#include <cassert>
#include <cstdint>
#include <functional>
#include <string>
#include <string_view>
#include <utility>

using HWND = int;
enum { WM_KEYDOWN=10, VK_ESCAPE=27, GA_ROOT=1, GW_OWNER=2 };
struct MSG { HWND hwnd; int message, wParam; };
HWND foreground = 1;
bool capture = false, enabled = true;
HWND GetForegroundWindow(){return foreground;}
bool IsWindowVisible(HWND){return true;}
bool IsWindowEnabled(HWND){return enabled;}
bool IsIconic(HWND){return false;}
int GetWindowThreadProcessId(HWND,void*){return 1;}
int GetCurrentThreadId(){return 1;}
bool GetCapture(){return capture;}
bool IsChild(HWND host,HWND child){return host==1 && child==2;}
HWND GetAncestor(HWND child,int){return child;}
HWND GetWindow(HWND root,int){return root==3 ? 1 : 0;}
namespace blink {struct WebInputEvent {enum class Type {kRawKeyDown, kKeyUp};};}
namespace input {struct NativeWebKeyboardEvent {
  int windows_key_code;
  auto GetType()const{return blink::WebInputEvent::Type::kRawKeyDown;}
};}
namespace base {
std::wstring UTF8ToWide(const std::string& text){return {text.begin(),text.end()};}
template<class T> struct WeakPtr {
  T* p=nullptr;
  T* operator->()const{return p;}
  T& operator*()const{return *p;}
  explicit operator bool()const{return p;}
  void reset(){p=nullptr;}
  T* get()const{return p;}
};
template<class T>struct WeakPtrFactory{T* p; WeakPtr<T> GetWeakPtr(){return {p};}};
template<class T>struct NoDestructor{T obj;T&operator*(){return obj;}};
struct RepeatingClosure {
  std::function<void()> callback;
  explicit operator bool()const{return !!callback;}
  void Run(){callback();}
  void Reset(){callback=nullptr;}
};
template<class M,class T>auto BindOnce(M method,WeakPtr<T> obj){
  return [=]{(obj.p->*method)();};
}
template<class M,class T>auto BindRepeating(M method,WeakPtr<T> obj){
  return [=](const std::string& origin){(obj.p->*method)(origin);};
}
}
namespace content {
struct WebContentsDelegate {};
struct WebContents;
struct RenderFrameHost {
  WebContents* page;
  auto GetWeakDocumentPtr(){return *this;}
  RenderFrameHost* original=nullptr;
  auto AsRenderFrameHostIfValid()const{return original;}
};
struct WebContents {
  WebContentsDelegate* delegate;
  static WebContents* FromRenderFrameHost(RenderFrameHost* frame){return frame->page;}
  base::WeakPtr<WebContents> GetWeakPtr(){return {this};}
  auto GetDelegate(){return delegate;}
  int exits=0,syncs=0;
  void ExitFullscreen(bool){++exits;}
  auto GetRenderWidgetHostView(){return this;}
  auto GetRenderWidgetHost(){return this;}
  void SynchronizeVisualProperties(){++syncs;}
};
}
namespace aven {
struct ShortcutRouteKey {
  HWND window=0,parent=0;
  void* context=nullptr;
  uint64_t generation=0;
  int scope=0;
  bool operator==(const ShortcutRouteKey&)const=default;
};
struct ContentFullscreen {
  content::WebContents* owner=nullptr;
  std::function<void()> restore;
  auto page()const{return owner;}
  bool active()const{return !!owner;}
  bool Owns(const content::WebContents* p)const{return p && p==owner;}
  bool CanEnter(content::RenderFrameHost* frame,content::WebContentsDelegate* d,bool)const{
    return frame->page->delegate==d && (!owner || frame->page==owner);
  }
  std::string origin()const{return "https://example.test";}
  void RejectGranted(content::RenderFrameHost request,content::WebContentsDelegate* delegate){
    if(!owner&&request.original&&request.page->delegate==delegate) request.page->ExitFullscreen(false);
  }
  bool Begin(content::RenderFrameHost* frame,content::WebContentsDelegate*,bool,
          std::function<void(const std::string&)>,std::function<void()> callback){
    owner=frame->page;restore=std::move(callback);return true;
  }
  void End(content::WebContents* p){
    if(!Owns(p))return;
    owner=nullptr;
    auto callback=std::move(restore);
    callback();
  }
  bool Exit(){
    if(!active())return false;
    owner->ExitFullscreen(false);End(owner);return true;
  }
};
}
"""
        source += without_includes("website_fullscreen_bridge.h") + "\n" + without_includes("website_fullscreen.h")
        window = (native / "window.cc").read_text()
        methods = window[
            window.index("WebsiteFullscreen::WebsiteFullscreen()") : window.index("ExtensionRoutes extension_routes;")
        ]
        source += "\nnamespace aven {\n" + methods + "}\n"
        source += r"""
using namespace aven;
using Event=WebsiteFullscreenEvent;
int enters=0, restores=0, layouts=0;
bool refuse=false, immediate=false;
WebsiteFullscreenDisplay cue{};
bool Publish(ShortcutRouteKey key,const WebsiteFullscreenDisplay& data){
  if(data.event==Event::kCheck)
    return !data.serial && !data.origin && !data.exit;
  if(data.event==Event::kEnter){
    ++enters;
    assert(data.serial && data.exit && data.origin && std::wstring(data.origin)==L"https://example.test");
    cue=data;
    if(immediate)data.exit(key,data.serial);
    return !refuse;
  }
  assert(data.event==Event::kExit && data.serial==cue.serial && !data.origin && !data.exit);
  ++restores;
  return true;
}
int main() {
  content::WebContentsDelegate delegate;
  content::WebContents page{&delegate}, other{&delegate};
  content::RenderFrameHost frame{&page};
  frame.original=&frame;
  WebsiteFullscreen browser, rival;
  ShortcutRouteKey route{1,0,&delegate,17,1};
  auto stale=route;
  ++stale.generation;
  auto can=[&]{return browser.CanEnter(&frame,&delegate,&page,route);};
  auto enter=[&]{browser.Enter(&frame,&delegate,&page,route,{[]{++layouts;}});};
  assert(!can());
  WebsiteFullscreen::Bind(Publish);
  capture=true;assert(!can());capture=false;
  foreground=9;assert(!can());foreground=1;
  enabled=false;assert(!can());enabled=true;
  assert(!browser.CanEnter(&frame,&delegate,&other,route) && can());
  enter();enter();
  assert(browser.active() && enters==1 && layouts==1 && page.syncs==1);
  assert(WebsiteFullscreen::IsCurrent(route)&&!WebsiteFullscreen::IsCurrent(stale));
  assert(WebsiteFullscreen::IsCurrent(route,&page)&&!WebsiteFullscreen::IsCurrent(route,&other));
  assert(!rival.CanEnter(&frame,&delegate,&page,route));
  assert(!browser.HandleEscape(&other,{VK_ESCAPE}));
  assert(!WebsiteFullscreen::ExitCommand(stale,"fullscreen"));
  assert(!WebsiteFullscreen::ExitCommand(route,"close"));
  assert(!WebsiteFullscreen::Escape({4,WM_KEYDOWN,VK_ESCAPE}));
  const auto previous=cue;
  cue.exit(stale,cue.serial);
  browser.End(&other);
  assert(browser.active());
  assert(WebsiteFullscreen::Escape({2,WM_KEYDOWN,VK_ESCAPE}));
  assert(restores==1 && layouts==2 && !browser.active());
  enter();
  previous.exit(route,previous.serial);
  assert(browser.active() && previous.serial!=cue.serial);
  assert(WebsiteFullscreen::Escape({3,WM_KEYDOWN,VK_ESCAPE}));
  route.scope=2;
  enter();assert(browser.HandleEscape(&page,{VK_ESCAPE}));
  route.scope=0;
  enter();assert(WebsiteFullscreen::ExitCommand(route,"fullscreen"));
  assert(!WebsiteFullscreen::ExitCommand(route,"fullscreen"));
  immediate=true;
  enter();assert(!browser.active() && page.syncs==4 && layouts==9);
  immediate=false;refuse=true;
  enter();assert(!browser.active() && restores==6 && page.syncs==4);
  refuse=false;enter();
  const int before=layouts;
  browser.Retire();
  cue.exit(route,cue.serial);
  assert(layouts==before && restores==7 && page.exits==6 && !browser.active());
}
"""
        peer.LinksSettingsTests.compile_run(self, source)


if __name__ == "__main__":
    unittest.main()

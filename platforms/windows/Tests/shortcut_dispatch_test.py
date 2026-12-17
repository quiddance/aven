"""Compile the actual scoped dispatch loop against controlled admission peers.

This checks dispatch ordering, scope, IME, repeat and legacy-alias behavior. It
is not a Windows message-pump, Chromium page effect or WinUI admission test.
"""

import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

from platforms.windows.Tests.shortcut_keys_test import WINDOWS_PEER

ROOT = Path(__file__).resolve().parents[3]


class ShortcutDispatchTest(unittest.TestCase):
    def test_developer_bar_follows_the_current_document_and_live_tab(self):
        compiler = os.environ.get("CXX") or shutil.which("clang++")
        self.assertIsNotNone(compiler)
        source = (ROOT / "platforms/windows/chromium/shortcut_native.h").read_text()
        policy = source[source.index("struct DeveloperOverride") : source.index("uint64_t developer_ticket_")]
        eligibility = source[
            source.index("static bool DeveloperPageReady") : source.index("static void OpenDeveloperPanel")
        ]
        harness = r"""
#include <cassert>
#include <memory>
namespace base {struct SupportsUserData {struct Data { virtual ~Data()=default; };};}
struct URL {
  int id=1;
  bool local=true, web=true, user=false, password=false;
  bool SchemeIsHTTPOrHTTPS()const{return web;}
  bool has_username()const{return user;}
  bool has_password()const{return password;}
  bool operator==(const URL&)const=default;
};
namespace net {bool IsLocalhost(const URL& url){return url.local;}}
namespace content {
struct WebContents {
  URL committed, visible;
  bool live=true;
  std::unique_ptr<base::SupportsUserData::Data> setting;
  auto GetUserData(const void*){return setting.get();}
  auto GetLastCommittedURL(){return committed;}
  auto GetVisibleURL(){return visible;}
  auto GetPrimaryMainFrame(){return this;}
  bool IsRenderFrameLive(){return live;}
};
}
struct Window {
POLICY
ELIGIBILITY
};
int main(){
  content::WebContents a,b;
  assert(Window::DeveloperPageReady(a) && Window::DeveloperEnabled(a));
  a.setting=std::make_unique<Window::DeveloperOverride>(false);
  assert(!Window::DeveloperEnabled(a) && Window::DeveloperEnabled(b));
  b.visible.local=b.committed.local=false;
  assert(!Window::DeveloperEnabled(b));
  b.setting=std::make_unique<Window::DeveloperOverride>(true);
  assert(Window::DeveloperEnabled(b));
  b.visible.id++;
  assert(!Window::DeveloperPageReady(b));
  b.committed=b.visible;
  assert(Window::DeveloperPageReady(b) && Window::DeveloperEnabled(b));
  b.live=false;
  assert(!Window::DeveloperPageReady(b));
  for (auto url : {URL{.web=false},URL{.user=true},URL{.password=true}}){
    a.visible=a.committed=url;
    assert(!Window::DeveloperPageReady(a));
  }
}
""".replace("POLICY", policy).replace("ELIGIBILITY", eligibility)
        self.compile_and_run(compiler, harness)

    @staticmethod
    def compile_and_run(compiler, harness):
        with tempfile.TemporaryDirectory(prefix="aven-developer-mode-") as temporary:
            exe = str(Path(temporary) / "test")
            subprocess.run(
                [
                    compiler,
                    "-std=c++23",
                    "-Wall",
                    "-Werror",
                    "-fsanitize=address,undefined",
                    "-x",
                    "c++",
                    "-",
                    "-o",
                    exe,
                ],
                input=harness,
                text=True,
                check=True,
            )
            subprocess.run([exe], check=True)

    def test_reader_matches_only_the_original_visible_document(self):
        compiler = os.environ.get("CXX") or shutil.which("clang++")
        self.assertIsNotNone(compiler)
        native = ROOT / "platforms/windows/chromium"
        window = (native / "window.cc").read_text()
        reader = (native / "reader_native.h").read_text()
        identity = window[window.index("  static bool SamePinnedPageActionTarget(") :]
        admission = reader[reader.index("bool MatchesReader(") :]
        harness = r"""
#include <cassert>
#include <memory>
struct Document {
  int token;
  int AsRenderFrameHostIfValid() const { return token; }
};
struct PinnedPageActionTarget {
  std::shared_ptr<int> page;
  int viewport, entry_id, url;
  Document document;
};
struct Reader { PinnedPageActionTarget source; };
struct Window {
  Reader* reader_ = nullptr;
  bool pinned_library_ = false, pinned_quick_view_surface_ = false, capture_ = false;
  IDENTITY
  ADMISSION
};
int main() {
  Reader article{{std::make_shared<int>(1), 2, 3, 4, {5}}};
  Window window;
  const auto& source = article.source;
  assert(!window.MatchesReader(source));
  window.reader_ = &article;
  assert(window.MatchesReader(source));
  for (auto field : {&PinnedPageActionTarget::viewport, &PinnedPageActionTarget::entry_id,
                     &PinnedPageActionTarget::url}) {
    auto next = source;
    ++(next.*field);
    assert(!window.MatchesReader(next));
  }
  auto next = source;
  next.page = std::make_shared<int>(1);
  assert(!window.MatchesReader(next));
  next = source;
  ++next.document.token;
  assert(!window.MatchesReader(next));
  for (auto flag : {&window.pinned_library_, &window.pinned_quick_view_surface_, &window.capture_}) {
    *flag = true;
    assert(!window.MatchesReader(source));
    *flag = false;
  }
}
"""
        harness = harness.replace("IDENTITY", identity[: identity.index("\n  }") + 4])
        harness = harness.replace("ADMISSION", admission[: admission.index("\n}") + 2])
        with tempfile.TemporaryDirectory() as temp:
            exe = Path(temp) / "reader"
            subprocess.run(
                [compiler, "-std=c++23", "-Wall", "-Werror", "-fsanitize=address,undefined", "-x", "c++", "-", "-o", exe],
                input=harness,
                text=True,
                check=True,
            )
            subprocess.run([exe], check=True)

    def test_developer_capture_stays_with_its_page_and_viewport(self):
        compiler = os.environ.get("CXX") or shutil.which("clang++")
        self.assertIsNotNone(compiler)
        source = (ROOT / "platforms/windows/chromium/developer_capture.h").read_text()
        identity = source[source.index("bool CurrentCapture(") : source.index("static void CaptureRequest(")]
        harness = r"""
#include <cassert>
#include <cstdint>
#include <memory>
struct Viewport { double x, y, width, height; };
struct Shot { int route=1; uint64_t serial=7, ticket=8; Viewport viewport{10,40,600,320}; };
struct Page {
  int document=5, url=6;
  int GetPrimaryMainFrame() const {return document;}
  int GetLastCommittedURL() const {return url;}
  int AsRenderFrameHostIfValid() const {return document;}
};
struct Window {
  std::unique_ptr<Shot> capture_=std::make_unique<Shot>();
  std::shared_ptr<Page> page=std::make_shared<Page>();
  Page developer_document_;
  int developer_url_=6;
  uint64_t developer_ticket_=8;
  Viewport viewport=capture_->viewport;
  bool pinned_library_=false, pinned_quick_view_surface_=false, command_open_=false;
  bool closing=false, quitting=false, ready=true, enabled=true;
  auto ShortcutPage(int route)const {return route==1?page:nullptr;}
  bool WindowClosePending()const{return closing;}
  bool ApplicationQuitPending()const{return quitting;}
  bool DeveloperPageReady(const Page&)const{return ready;}
  bool DeveloperEnabled(const Page&)const{return enabled;}
  Viewport CaptureViewport(Page*)const{return viewport;}
  IDENTITY
};
int main() {
  Window w;
  assert(w.CurrentCapture(7) && !w.CurrentCapture(6));
  for(auto flag : {&w.pinned_library_,&w.pinned_quick_view_surface_,&w.command_open_,
                   &w.closing,&w.quitting,&w.ready,&w.enabled}){
    *flag=!*flag;assert(!w.CurrentCapture(7));*flag=!*flag;
  }
  for(auto field : {&w.viewport.x,&w.viewport.y,&w.viewport.width,&w.viewport.height}){
    ++*field;assert(!w.CurrentCapture(7));--*field;
  }
  for(auto field : {&w.page->document,&w.page->url,&w.capture_->route}){
    ++*field;assert(!w.CurrentCapture(7));--*field;
  }
  ++w.developer_ticket_;assert(!w.CurrentCapture(7));--w.developer_ticket_;
  assert(w.CurrentCapture(7));
  w.page.reset();assert(!w.CurrentCapture(7));
  w.capture_.reset();assert(!w.CurrentCapture(7));
}
""".replace("IDENTITY", identity)
        self.compile_and_run(compiler, harness)

    def test_selected_tab_shortcuts_preserve_scope_and_pin_eligibility(self):
        compiler = os.environ.get("CXX") or shutil.which("clang++")
        self.assertIsNotNone(compiler)
        source = (ROOT / "platforms/windows/chromium/shortcut_native.h").read_text()
        start = source.index("bool ToggleSelectedTabMute(")
        methods = source[start : source.index("// Clipboard reads", start)]
        harness = r"""
#include <algorithm>
#include <cassert>
#include <optional>
#include <string>
#include <vector>

using GURL = std::u16string;
enum { AVEN_WORKSPACE_SELECTED = 1, AVEN_WORKSPACE_REPLACE_PINNED_URL = 1024,
       AVEN_SPACES_REPLACE_PINNED_URL = 10 };
struct ShortcutRouteKey { int scope; };
enum class PinnedSidebarAction { kToggleMute };
namespace content {
struct WebContents {
  bool muted=false, audible=false;
  bool IsAudioMuted() const {return muted;}
  bool IsCurrentlyAudible() const {return audible;}
  void SetAudioMuted(bool value){muted=value;}
};
}
struct SpacesManagerSnapshot {
  struct Row {std::string id; unsigned flags; GURL url;};
  struct Column {std::string id; unsigned flags; std::vector<Row> rows;};
  std::vector<Column> columns;
};
struct Host {
  bool accessible=true;
  int toggles=0, saves=0, updates=0;
  std::string space_id="work";
  SpacesManagerSnapshot state;
  struct {bool GetWeakPtr(){return true;}} weak_factory_;
  Host& Sidebar(){return *this;}
  auto ReadSpacesManager(){return std::optional(state);}
  bool IsWorkspaceSpaceAccessible(const std::string&){return accessible;}
  void ShowRegularWindowWarning(const char16_t*,const std::u16string&){assert(false);}
  void Update(){++updates;}
  void RunPinnedTabCommand(PinnedSidebarAction,const std::string& space,const std::string& tab,bool muted){
    assert(space=="work" && tab=="selected" && !muted);
    ++toggles;
  }
  std::pair<std::string,std::u16string> ApplySpacesManager(const SpacesManagerSnapshot&,int op,
      const std::string& space,const std::string& tab,const std::string&,const std::u16string&){
    assert(space=="work" && tab=="selected" && op==AVEN_SPACES_REPLACE_PINNED_URL);
    ++saves;
    return {};
  }
METHODS
};
int main(){
  Host host;
  content::WebContents page;
  auto toggle=[&](int scope){return host.ToggleSelectedTabMute({scope},page,"selected");};
  assert(!toggle(0) && !toggle(1));
  page.audible=true;
  assert(!toggle(2) && toggle(1) && page.muted && !host.toggles);
  page.audible=false;
  assert(toggle(1) && !page.muted && !host.toggles);
  page.audible=true;
  assert(toggle(0) && host.toggles==1 && !page.muted);
  const GURL address=u"https://example.test/new?q=1#part";
  constexpr int allowed=AVEN_WORKSPACE_SELECTED|AVEN_WORKSPACE_REPLACE_PINNED_URL;
  host.state.columns.push_back({"work",0,{{"selected",allowed,address}}});
  auto& column=host.state.columns.front();
  auto replace=[&]{return host.ReplaceSelectedPin("selected",address);};
  assert(!host.ReplaceSelectedPin("selected",u"https://example.test/old"));
  column.flags=16;assert(!replace());
  column.flags=0;host.accessible=false;assert(!replace());
  host.accessible=true;
  column.rows.front().flags=AVEN_WORKSPACE_SELECTED;
  assert(!replace());
  column.rows.front().flags=AVEN_WORKSPACE_REPLACE_PINNED_URL;
  assert(!replace() && !host.saves);
  column.rows.front().flags=allowed;
  assert(replace() && host.saves==1 && host.updates==1);
}
""".replace("METHODS", methods)
        with tempfile.TemporaryDirectory(prefix="aven-tab-actions-") as temporary:
            exe = str(Path(temporary) / "test")
            subprocess.run(
                [
                    compiler,
                    "-std=c++23",
                    "-Wall",
                    "-Werror",
                    "-fsanitize=address,undefined",
                    "-x",
                    "c++",
                    "-",
                    "-o",
                    exe,
                ],
                input=harness,
                text=True,
                check=True,
            )
            subprocess.run([exe], check=True)

    def test_paste_as_tab_rechecks_owner_and_document_after_clipboard_read(self):
        compiler = os.environ.get("CXX") or shutil.which("clang++")
        self.assertIsNotNone(compiler)
        source = (ROOT / "platforms/windows/chromium/shortcut_native.h").read_text()
        method = source[source.index("void FinishPasteAsNewTab(") : source.index("bool RunBrowserShortcut(")]
        harness = r"""
#include <cassert>
#include <optional>
#include <string>
#include <string_view>
namespace base {
constexpr int TRIM_ALL=0;
std::u16string_view TrimWhitespace(std::u16string_view s,int) {
  const auto start=s.find_first_not_of(u" \t\r\n");
  return start==s.npos ? std::u16string_view{} : s.substr(start, s.find_last_not_of(u" \t\r\n")-start+1);
}
}
namespace ui {
using ClipboardSequenceNumberToken=int;
enum class ClipboardBuffer {kCopyPaste};
struct Clipboard {
  static Clipboard* GetForCurrentThread(){static Clipboard c;return &c;}
  int GetSequenceNumber(ClipboardBuffer){return 10;}
};
}
namespace content {struct WeakDocumentPtr {int AsRenderFrameHostIfValid() const{return 12;}};}
struct ShortcutRouteKey {int scope, generation; bool operator==(const ShortcutRouteKey&) const=default;};
struct Owner {
  ShortcutRouteKey route{0,1};
  int frame=12, regular=0, incognito=0;
  std::string selected="one", space_id="desk";
  bool command_open_=false, pinned_library_=false, open=false, allowed=true, change=false;
  Owner *private_page_=this, *private_media_=this, *pinned_settings_shortcut_icon_=this;
  struct Weak {bool GetWeakPtr(){return true;}} weak_factory_;
  bool ApplicationQuitPending(){return false;}
  ShortcutRouteKey CurrentShortcutRoute(){return route;}
  bool can_route(ShortcutRouteKey,const char*){return allowed;}
  std::string ShortcutSelected(ShortcutRouteKey){return selected;}
  Owner& Sidebar(){return *this;}
  bool ShortcutCommandOpen(){return command_open_;}
  Owner* ShortcutPage(ShortcutRouteKey){return selected.empty()?nullptr:this;}
  int GetPrimaryMainFrame(){return frame;}
  void PasteAsNewTab(std::u16string_view text){assert(text==u"query");++incognito;}
  struct URL {bool is_valid() const{return true;} bool SchemeIsHTTPOrHTTPS() const{return true;}};
  struct Result {URL url;};
  Result Resolve(std::u16string_view text,bool fresh){
    assert(fresh && text==u"query");if(change)++frame;return {};
  }
  void Submit(URL,bool fresh){assert(fresh);++regular;}
  METHOD
};
int main(){
  const auto run=[](Owner& o,int seq=10,std::u16string text=u" query "){
    o.FinishPasteAsNewTab({0,1},"one","desk",{},seq,text);
  };
  Owner o;
  run(o,9);run(o,10,u"   ");run(o,10,std::u16string(u"x\0y",3));
  o.route.generation=2;run(o);
  o.route={0,1};o.selected="two";run(o);
  o.selected="one";o.space_id="other";run(o);
  o.space_id="desk";o.command_open_=true;run(o);
  o.command_open_=false;o.pinned_library_=true;run(o);
  o.pinned_library_=false;o.allowed=false;run(o);
  o.allowed=true;o.frame=13;run(o);
  o.frame=12;o.change=true;run(o);
  assert(!o.regular && !o.incognito);
  o.change=false;o.frame=12;run(o);
  assert(o.regular==1 && !o.incognito);
  o.route={1,1};run(o);
  o.FinishPasteAsNewTab(o.route,"one","",{},10,u"query");
  assert(o.regular==1 && o.incognito==1);
}
""".replace("METHOD", method)
        with tempfile.TemporaryDirectory(prefix="aven-paste-tab-") as temporary:
            folder = Path(temporary)
            test = folder / "test.cc"
            test.write_text(harness)
            subprocess.run(
                [
                    compiler,
                    "-std=c++23",
                    "-Wall",
                    "-Werror",
                    "-fsanitize=address,undefined",
                    str(test),
                    "-o",
                    str(folder / "test"),
                ],
                check=True,
            )
            subprocess.run([str(folder / "test")], check=True)

    def test_scoped_effective_binding_ime_repeat_refusal_and_default_retirement(self):
        compiler = os.environ.get("CXX") or shutil.which("clang++")
        self.assertIsNotNone(compiler)
        source = (ROOT / "platforms/windows/chromium/shortcut_native.h").read_text()
        method = source[source.index("bool PreTranslateBrowserShortcut(const MSG& message)") :]
        quick_view = source[
            source.index("static bool IsQuickViewTabShortcut") : source.index("bool RunQuickViewTabShortcut")
        ]
        method = quick_view + method
        view = (ROOT / "platforms/windows/WinUI/AvenView.h").read_text()
        admission = view[view.index("bool CanBrowserShortcut(") : view.index("bool PerformBrowserShortcut(")]
        peer = (
            WINDOWS_PEER
            + r"""
using HWND=void*;
constexpr unsigned WM_KEYDOWN=256,WM_SYSKEYDOWN=260,WM_KILLFOCUS=8,WM_ACTIVATE=6,
WM_IME_STARTCOMPOSITION=269,WM_IME_ENDCOMPOSITION=270,WA_INACTIVE=0;
inline unsigned LOWORD(uintptr_t value){return value&65535;}
inline bool IsChild(HWND parent,HWND child){return parent&&child==reinterpret_cast<HWND>(3);}
"""
        )
        harness = r"""
#include <memory>
#include <ranges>
#include <optional>
#include <string>
#include <vector>
#include "ACTUAL_KEYS"
namespace windows=aven::windows;
namespace base {inline std::u16string UTF8ToUTF16(const std::string& text){return {text.begin(),text.end()};}}
struct SidebarHost {
  struct Controls {
    bool folder=false,tab=false;
    bool FolderEditing() const{return folder;}
    bool InlineTabRenameActive() const{return tab;}
    bool presented() const{return false;}
    bool composing() const{return false;}
    bool open() const{return false;}
    bool SpacesFormPresented() const{return false;}
    bool IsLoaded() const{return true;}
  } spaces_,root_,find_bar_,command_bar_,library_,recent_tabs_;
  bool browser_shortcut_routing_=true,application_quit_key_=false;
  bool unload_prompt_presented_=false,naming_presented_=false;
  int native_=1;
  static int GetForegroundWindow(){return 1;}
  static bool IsWindowVisible(int){return true;}
  static bool IsWindowEnabled(int){return true;}
  static bool GetCapture(){return false;}
  static bool ShortcutHasTextFocus(const Controls&){return false;}
  static bool ShortcutMenuOpen(const Controls&){return false;}
  static bool HasCompetingCommandSurface(){return false;}
  static bool IsShortcutEditing(std::string_view command){return command=="copy";}
ACTUAL_ADMISSION
};
struct Route {HWND window=reinterpret_cast<HWND>(1);int32_t scope=0;};
struct Binding {std::string command,key;uint64_t modifiers;};
class WindowsWindow {
 public:
  std::shared_ptr<int> life=std::make_shared<int>(0);
  struct Weak {std::weak_ptr<int> life;explicit operator bool()const{return !life.expired();}};
  struct Factory {WindowsWindow* owner;Weak GetWeakPtr(){return {owner->life};}} weak_factory_{this};
  bool pinned_recent_=false,shortcut_composing_=false,composition=false,admitted=true,retire=false;
  std::optional<Route> route=Route{};
  std::vector<Binding> effective{{"reload","k",aven::windows::kShortcutControl}},
      defaults{{"reload","r",aven::windows::kShortcutControl}};
  std::vector<int32_t> scopes;
  std::vector<std::string> effects;
  std::optional<Route> CurrentShortcutRoute(){return route;}
  bool RecentTabsComposition(bool)const{return composition;}
  std::optional<std::vector<Binding>> BrowserShortcuts(int32_t scope){
    scopes.push_back(scope);if(retire){life.reset();return std::nullopt;}
    return scope<4?effective:defaults;
  }
  static bool MatchesDesktopShortcut(const std::u16string& key,uint64_t modifiers,const MSG& message){
    return aven::windows::ShortcutVirtualKey(key,modifiers)==message.wParam&&
        aven::windows::ShortcutModifiers()==modifiers;
  }
  static bool IsBrowserShortcutEditing(const std::string& command){return command=="copy";}
  bool dock=false;
  int* FocusedDockedTools(){return dock?&closed:nullptr;}
  int closed=0;
  void CloseDockedTools(int* tools){++*tools;}
  bool RunBrowserShortcut(Route,const std::string& command){
    if(!admitted)return false;effects.push_back(command);return true;
  }
ACTUAL_METHOD
};
MSG key(unsigned code,unsigned message=WM_KEYDOWN,intptr_t flags=0){return {code,flags,message,reinterpret_cast<HWND>(1)};}
int main(){
  SidebarHost host;
  assert(host.CanBrowserShortcut("dismissFeature"));
  for(bool folder:{true,false}){
    host.spaces_={folder,!folder};
    assert(!host.CanBrowserShortcut("dismissFeature"));
    assert(!host.CanBrowserShortcut("closeTab"));
    assert(host.CanBrowserShortcut("copy"));
  }
  WindowsWindow owner;keyboard[VK_CONTROL]=0x80;
  assert(owner.PreTranslateBrowserShortcut(key('K'))&&owner.effects==std::vector<std::string>{"reload"});
  assert(owner.PreTranslateBrowserShortcut(key('R'))&&owner.effects.size()==1);
  assert(!owner.PreTranslateBrowserShortcut(key('Q'))&&owner.effects.size()==1);
  assert(owner.PreTranslateBrowserShortcut(key('K',WM_KEYDOWN,1L<<30))&&owner.effects.size()==1);
  owner.effective={{"copy","c",aven::windows::kShortcutControl}};
  assert(owner.PreTranslateBrowserShortcut(key('C',WM_KEYDOWN,1L<<30))&&owner.effects.back()=="copy");
  owner.dock=true;
  assert(!owner.PreTranslateBrowserShortcut(key('C')));
  owner.effective={{"closeTab","w",aven::windows::kShortcutControl}};
  const auto original=owner.effects;
  assert(owner.PreTranslateBrowserShortcut(key('W'))&&owner.closed==1);
  assert(owner.PreTranslateBrowserShortcut(key('W',WM_KEYDOWN,1L<<30))&&owner.closed==1);
  assert(owner.effects==original);
  owner.dock=false;
  assert(owner.PreTranslateBrowserShortcut(key('W'))&&owner.effects.back()=="closeTab");
  owner.effective={{"zoomIn","k",aven::windows::kShortcutControl}};
  assert(owner.PreTranslateBrowserShortcut(key('K',WM_KEYDOWN,1L<<30))&&owner.effects.back()=="zoomIn");
  owner.route->scope=1;owner.effective={{"reload","k",aven::windows::kShortcutControl}};
  assert(owner.PreTranslateBrowserShortcut(key('K'))&&owner.scopes.back()==1);
  owner.route->scope=4;assert(owner.PreTranslateBrowserShortcut(key('K'))&&owner.scopes.back()==0);
  const auto count=owner.effects.size();owner.admitted=false;
  assert(owner.PreTranslateBrowserShortcut(key('K'))&&owner.effects.size()==count);
  owner.admitted=true;owner.composition=true;
  assert(!owner.PreTranslateBrowserShortcut(key('K'))&&owner.effects.size()==count);owner.composition=false;
  assert(!owner.PreTranslateBrowserShortcut(key(0,WM_IME_STARTCOMPOSITION))&&owner.shortcut_composing_);
  assert(!owner.PreTranslateBrowserShortcut(key('K'))&&owner.effects.size()==count);
  assert(!owner.PreTranslateBrowserShortcut(key(0,WM_KILLFOCUS))&&!owner.shortcut_composing_);
  assert(owner.PreTranslateBrowserShortcut(key('K')));
  keyboard[VK_RMENU]=0x80;assert(!owner.PreTranslateBrowserShortcut(key('K')));keyboard[VK_RMENU]=0;
  owner.pinned_recent_=true;assert(!owner.PreTranslateBrowserShortcut(key('K')));owner.pinned_recent_=false;
  auto sibling=key('K');sibling.hwnd=reinterpret_cast<HWND>(9);
  assert(!owner.PreTranslateBrowserShortcut(sibling));
  owner.route->scope=7;owner.effective={{"quit","k",aven::windows::kShortcutControl},{"reload","r",aven::windows::kShortcutControl}};
  owner.defaults={{"quit","q",aven::windows::kShortcutControl},{"reload","r",aven::windows::kShortcutControl}};
  assert(owner.PreTranslateBrowserShortcut(key('K'))&&owner.effects.back()=="quit"&&owner.scopes.back()==0);
  assert(!owner.PreTranslateBrowserShortcut(key('R'))); // Other QV commands retain their existing controller route.
  assert(owner.PreTranslateBrowserShortcut(key('Q'))); // Retire only Quit's superseded default.
  owner.route->scope=6;assert(owner.PreTranslateBrowserShortcut(key('K'))&&owner.scopes.back()==1);
  owner.route->scope=0;keyboard[VK_CONTROL]=0;
  owner.effective={{"dismissFeature","\x1b",0}};
  owner.defaults=owner.effective;owner.admitted=false;
  assert(!owner.PreTranslateBrowserShortcut(key(VK_ESCAPE))); // Native menu/dialog owns cancellation.
  owner.admitted=true;assert(owner.PreTranslateBrowserShortcut(key(VK_ESCAPE)));
  owner.effective.clear();assert(!owner.PreTranslateBrowserShortcut(key(VK_ESCAPE)));
  keyboard[VK_CONTROL]=0x80;
  owner.route.reset();assert(!owner.PreTranslateBrowserShortcut(key('K')));
  WindowsWindow retired;retired.retire=true;
  assert(!retired.PreTranslateBrowserShortcut(key('K'))&&retired.effects.empty());
}
""".replace("ACTUAL_KEYS", str(ROOT / "platforms/windows/chromium/shortcut_keys.h")).replace("ACTUAL_METHOD", method)
        harness = harness.replace("ACTUAL_ADMISSION", admission)
        with tempfile.TemporaryDirectory(prefix="aven-shortcut-dispatch-") as temporary:
            folder = Path(temporary)
            (folder / "windows.h").write_text(peer)
            (folder / "test.cc").write_text(harness)
            subprocess.run(
                [
                    compiler,
                    "-std=c++20",
                    "-Wall",
                    "-Werror",
                    "-fsanitize=address,undefined",
                    "-I",
                    str(folder),
                    str(folder / "test.cc"),
                    "-o",
                    str(folder / "test"),
                ],
                check=True,
            )
            subprocess.run([str(folder / "test")], check=True)


if __name__ == "__main__":
    unittest.main()

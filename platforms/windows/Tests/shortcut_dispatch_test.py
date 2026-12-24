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
    def test_replace_pin_rechecks_selection_destination_and_eligibility(self):
        compiler = os.environ.get("CXX") or shutil.which("clang++")
        self.assertIsNotNone(compiler)
        source = (ROOT / "platforms/windows/chromium/shortcut_native.h").read_text()
        start = source.index("bool ReplaceSelectedPin(")
        methods = source[start : source.index("bool RunBrowserShortcut(", start)]
        harness = r"""
#include <algorithm>
#include <cassert>
#include <optional>
#include <string>
#include <vector>

using GURL = std::u16string;
enum { AVEN_WORKSPACE_SELECTED = 1, AVEN_WORKSPACE_REPLACE_PINNED_URL = 1024,
       AVEN_SPACES_REPLACE_PINNED_URL = 10 };
struct SpacesManagerSnapshot {
  struct Row {std::string id; unsigned flags; GURL url;};
  struct Column {std::string id; unsigned flags; std::vector<Row> rows;};
  std::vector<Column> columns;
};
struct Host {
  bool accessible=true, current=true;
  int saves=0, updates=0;
  std::string space_id="work";
  SpacesManagerSnapshot state;
  struct {bool GetWeakPtr(){return true;}} weak_factory_;
  Host& Sidebar(){return *this;}
  auto ReadSpacesManager(){return std::optional(state);}
  bool IsWorkspaceSpaceAccessible(const std::string&){return accessible;}
  bool CanUseManagerPage(const SpacesManagerSnapshot::Row&){return current;}
  void ShowRegularWindowWarning(const char16_t*,const std::u16string&){assert(false);}
  void Update(){++updates;}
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
  host.current=false;assert(!replace() && !host.saves);
  host.current=true;assert(replace() && host.saves==1 && host.updates==1);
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
        start = source.index("void FinishPasteAsNewTab(")
        method = source[start : source.index("\n}", start) + 2]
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
  bool pending=false;
  Owner& GetController(){return *this;}
  bool GetPendingEntry(){return pending;}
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
  run(o,10,std::u16string(32769,u'z'));run(o,9);run(o,10,u"   ");run(o,10,std::u16string(u"x\0y",3));
  o.route.generation=2;run(o);
  o.route={0,1};o.selected="two";run(o);
  o.selected="one";o.space_id="other";run(o);
  o.space_id="desk";o.command_open_=true;run(o);
  o.command_open_=false;o.pinned_library_=true;run(o);
  o.pinned_library_=false;o.allowed=false;run(o);
  o.allowed=true;o.pending=true;run(o);o.pending=false;
  o.frame=13;run(o);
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
        source = (ROOT / "platforms/windows/chromium/shortcut_native.h").read_text()
        start = source.index("static bool IsQuickViewTabShortcut(")
        helper = source[start : source.index("\n}", start) + 2]
        start = source.index("std::optional<ShortcutRouteKey> EditorPopupShortcutRoute(")
        popup = source[start : source.index("\n}", start) + 2]
        dispatch = source[source.index("std::optional<bool> DispatchDockShortcut(") :]
        native = (ROOT / "platforms/windows/chromium/devtools_native.h").read_text()
        start = native.index("std::optional<DevToolsWindow*> FocusedDockedTools(")
        focused = native[start : native.index("\n}", start) + 2]
        method = "\n".join((helper, popup, focused, dispatch))
        peer = (
            WINDOWS_PEER
            + r"""
using HWND=void*;
constexpr unsigned WM_KEYDOWN=256,WM_SYSKEYDOWN=260,WM_KILLFOCUS=8,WM_ACTIVATE=6,
WM_IME_STARTCOMPOSITION=269,WM_IME_ENDCOMPOSITION=270,WA_INACTIVE=0;
inline unsigned LOWORD(uintptr_t value){return value&65535;}
inline bool IsChild(HWND parent,HWND child){return parent&&child==reinterpret_cast<HWND>(3);}
struct CHROME_MSG {MSG input;};
inline MSG* ChromeToWindowsType(CHROME_MSG* native){return &native->input;}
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
struct Route {
  HWND window=reinterpret_cast<HWND>(1), parent=nullptr;
  void* context=nullptr;
  int generation=0;
  int32_t scope=0;
};
using ShortcutRouteKey = Route;
constexpr int GA_ROOTOWNER=3;
HWND focus = reinterpret_cast<HWND>(5), root_owner = reinterpret_cast<HWND>(1);
HWND GetFocus(){return focus;}
HWND GetAncestor(HWND, int mode){assert(mode==GA_ROOTOWNER);return root_owner;}
struct Binding {std::string command,key;uint64_t modifiers;};
namespace content {
struct RenderWidgetHostViewBase {
  HWND endpoint=reinterpret_cast<HWND>(5);
  HWND AccessibilityGetAcceleratedWidget(){return endpoint;}
};
}
struct DevToolsWindow;
struct Page : std::vector<std::string> {
  int profile=1;
  DevToolsWindow* inspector=nullptr;
  content::RenderWidgetHostViewBase view;
  auto* GetRenderWidgetHostView(){return &view;}
  int GetBrowserContext(){return profile;}
};
struct DevToolsWindow {
  Page* frontend;
  static DevToolsWindow* GetInstanceForInspectedWebContents(Page* page){return page->inspector;}
  bool IsDocked(){return true;}
  Page* GetDevToolsWebContents(){return frontend;}
};
struct WebView {
  Page* page;
  Page* web_contents(){return page;}
  bool IsDrawn(){return true;}
};
namespace views { HWND HWNDForWidget(int*){return reinterpret_cast<HWND>(1);} }
namespace aven::windows {
inline bool PerformShortcutPageAction(Page& frontend, const std::string& command) {
  frontend.push_back(command); return true;
}
}
class WindowsWindow {
 public:
  Page frontend,page,other;
  DevToolsWindow inspector{&frontend};
  WebView dock{nullptr},web{&page};
  struct Pane {WebView* tools;WebView* web;} panes_[1]{{&dock,&web}};
  std::unique_ptr<int> renderer_=std::make_unique<int>();
  bool available=true,accessible=true,inspectable=true,selected=true;
  bool DeveloperActionsAvailable()const{return available;}
  bool IsWorkspacePageAccessible(Page*)const{return accessible;}
  bool CanInspectPinnedPage(Page*)const{return inspectable;}
  bool IsRendererFocusChild(HWND child,HWND owner)const{return child==focus&&owner==host_;}
  const Page* active()const{return selected ? &page : &other;}
  void CloseDockedTools(DevToolsWindow* tools){assert(tools==&inspector);dock.page=nullptr;}
  std::shared_ptr<int> life=std::make_shared<int>(0);
  struct Weak {std::weak_ptr<int> life;explicit operator bool()const{return !life.expired();}};
  struct Factory {WindowsWindow* owner;Weak GetWeakPtr(){return {owner->life};}} weak_factory_{this};
  bool pinned_recent_=false,shortcut_composing_=false,composition=false,admitted=true,retire=false;
  std::optional<Route> route=Route{};
  HWND host_=reinterpret_cast<HWND>(1);
  bool shortcut_regular_bound_=true, pinned_space_editor_bound_=true;
  WindowsWindow* pinned_settings_shortcut_icon_=this;
  bool IsPinnedRegularOwner()const{return true;}
  void* PinnedSettingsContext(){return this;}
  bool can_route(Route input,std::string_view command)const{
    if (!input.parent && dock.page) return admitted;
    return input.window==host_ && input.parent==focus && input.context==this &&
           command=="nextSpace" && admitted;
  }
  std::vector<Binding> effective{{"reload","k",aven::windows::kShortcutControl}},
      defaults{{"reload","r",aven::windows::kShortcutControl}};
  std::vector<int32_t> scopes;
  std::vector<std::string> effects;
  uint64_t generation=1;
  bool rebind=false, native=false;
  uint64_t ShortcutGeneration()const{return generation;}
  std::optional<Route> CurrentShortcutRoute(){return route;}
  bool RecentTabsComposition(bool)const{return composition;}
  std::optional<std::vector<Binding>> BrowserShortcuts(int32_t scope){
    scopes.push_back(scope);if(retire){life.reset();return std::nullopt;}
    if(rebind)++generation;
    return scope<4?effective:defaults;
  }
  static bool MatchesDesktopShortcut(const std::u16string& key,uint64_t modifiers,const MSG& message){
    return aven::windows::ShortcutVirtualKey(key,modifiers)==message.wParam&&
        aven::windows::ShortcutModifiers()==modifiers;
  }
  static bool IsBrowserShortcutEditing(const std::string& command){return command=="copy" || command=="paste";}
  bool RunBrowserShortcut(Route,const std::string& command,uint64_t token,const MSG* input){
    assert(token==0);native=input!=nullptr;
    if(!admitted)return false;effects.push_back(command);return true;
  }
ACTUAL_METHOD
};
MSG key(unsigned code,unsigned message=WM_KEYDOWN,intptr_t flags=0){return {code,flags,message,reinterpret_cast<HWND>(1)};}
int main(){
  WindowsWindow owner;keyboard[VK_CONTROL]=0x80;
  WindowsWindow inspector;
  inspector.dock.page=&inspector.frontend;
  inspector.page.inspector=&inspector.inspector;
  inspector.effective={{"paste","k",aven::windows::kShortcutControl},{"closeTab","w",aven::windows::kShortcutControl}};
  const auto blocked = [&] {
    assert(inspector.PreTranslateBrowserShortcut(key('K')));
    assert(inspector.PreTranslateBrowserShortcut(key('W')));
    assert(inspector.dock.page && inspector.frontend.empty() && inspector.effects.empty());
  };
  for (bool* gate : {&inspector.available,&inspector.selected,&inspector.accessible,&inspector.inspectable}) {
    *gate=false;blocked();*gate=true;
  }
  inspector.frontend.profile=2;blocked();inspector.frontend.profile=1;
  inspector.page.inspector=nullptr;blocked();inspector.page.inspector=&inspector.inspector;
  inspector.inspector.frontend=&inspector.other;blocked();inspector.inspector.frontend=&inspector.frontend;
  inspector.effective={{"paste","k",aven::windows::kShortcutControl}};
  inspector.defaults={{"paste","v",aven::windows::kShortcutControl}};
  assert(inspector.PreTranslateBrowserShortcut(key('V')) && inspector.frontend.empty());
  assert(inspector.PreTranslateBrowserShortcut(key('K')));
  assert(inspector.PreTranslateBrowserShortcut(key('K',WM_KEYDOWN,1L<<30)));
  inspector.admitted=false;
  assert(inspector.PreTranslateBrowserShortcut(key('K')));
  assert(inspector.frontend==std::vector<std::string>{"paste"} && inspector.effects.empty());
  inspector.admitted=true;
  inspector.effective={{"find","f",aven::windows::kShortcutControl}};
  assert(!inspector.PreTranslateBrowserShortcut(key('F')));
  inspector.effective={{"closeTab","w",aven::windows::kShortcutControl}};
  assert(inspector.PreTranslateBrowserShortcut(key('W',WM_KEYDOWN,1L<<30)) && inspector.dock.page);
  assert(inspector.PreTranslateBrowserShortcut(key('W')) && !inspector.dock.page && inspector.effects.empty());
  inspector.effective={{"paste","k",aven::windows::kShortcutControl}};
  assert(inspector.PreTranslateBrowserShortcut(key('K')));
  assert(inspector.frontend.size()==1 && inspector.effects==std::vector<std::string>{"paste"});
  WindowsWindow renderer;
  assert(renderer.PreTranslateBrowserShortcut(CHROME_MSG{key('K')}) && !renderer.native);
  assert(renderer.effects==std::vector<std::string>{"reload"});
  renderer.rebind=true;
  assert(!renderer.PreTranslateBrowserShortcut(key('K')) && renderer.effects.size()==1);
  renderer.rebind=false;renderer.effective.clear();
  assert(renderer.PreTranslateBrowserShortcut(key('R')) && renderer.effects.size()==1);
  assert(owner.PreTranslateBrowserShortcut(key('K'))&&owner.effects==std::vector<std::string>{"reload"});
  assert(owner.native);
  assert(owner.PreTranslateBrowserShortcut(key('R'))&&owner.effects.size()==1);
  assert(!owner.PreTranslateBrowserShortcut(key('Q'))&&owner.effects.size()==1);
  assert(owner.PreTranslateBrowserShortcut(key('K',WM_KEYDOWN,1L<<30))&&owner.effects.size()==1);
  owner.effective={{"copy","c",aven::windows::kShortcutControl}};
  assert(owner.PreTranslateBrowserShortcut(key('C',WM_KEYDOWN,1L<<30))&&owner.effects.back()=="copy");
  owner.effective={{"zoomIn","k",aven::windows::kShortcutControl}};
  assert(owner.PreTranslateBrowserShortcut(key('K',WM_KEYDOWN,1L<<30))&&owner.effects.back()=="zoomIn");
  owner.route->scope=1;owner.effective={{"reload","k",aven::windows::kShortcutControl}};
  assert(owner.PreTranslateBrowserShortcut(key('K'))&&owner.scopes.back()==1);
  owner.route->scope=4;assert(owner.PreTranslateBrowserShortcut(key('K'))&&owner.scopes.back()==0);
  russian=true;
  for (int scope : {0,1}) {
    owner.route->scope=scope;
    owner.effective={{"find","k",aven::windows::kShortcutControl},{"addSplit","f",aven::windows::kShortcutControl}};
    assert(owner.PreTranslateBrowserShortcut(key('K'))&&owner.effects.back()=="find"&&owner.scopes.back()==scope);
    assert(owner.PreTranslateBrowserShortcut(key('F'))&&owner.effects.back()=="addSplit");
    owner.effective={{"copy","c",aven::windows::kShortcutControl},{"paste","v",aven::windows::kShortcutControl}};
    assert(owner.PreTranslateBrowserShortcut(key('C'))&&owner.effects.back()=="copy");
    assert(owner.PreTranslateBrowserShortcut(key('V'))&&owner.effects.back()=="paste");
  }
  russian=false;owner.effective={{"reload","k",aven::windows::kShortcutControl}};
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
  WindowsWindow popup;
  auto input=key('K');input.hwnd=focus;
  assert(!popup.PreTranslateBrowserShortcut(input));  // Reload stays with the popup.
  popup.effective={{"nextSpace","k",aven::windows::kShortcutControl}};
  assert(popup.PreTranslateBrowserShortcut(input) && popup.native && popup.effects.size()==1);
  assert(!popup.PreTranslateBrowserShortcut(CHROME_MSG{input}));
  popup.route.reset();
  assert(popup.PreTranslateBrowserShortcut(input) && popup.effects.size()==2);
  popup.admitted=false;
  assert(!popup.PreTranslateBrowserShortcut(input));
  popup.admitted=true;
  root_owner=reinterpret_cast<HWND>(9);
  assert(!popup.PreTranslateBrowserShortcut(input));
  root_owner=popup.host_;
  popup.pinned_space_editor_bound_=false;
  assert(!popup.PreTranslateBrowserShortcut(input) && popup.effects.size()==2);
  auto sibling=key('K');sibling.hwnd=reinterpret_cast<HWND>(9);
  assert(!owner.PreTranslateBrowserShortcut(sibling));
  owner.route->scope=7;owner.effective={{"quit","k",aven::windows::kShortcutControl},{"reload","r",aven::windows::kShortcutControl}};
  owner.defaults={{"quit","q",aven::windows::kShortcutControl},{"reload","r",aven::windows::kShortcutControl}};
  assert(owner.PreTranslateBrowserShortcut(key('K'))&&owner.effects.back()=="quit"&&owner.scopes.back()==0);
  assert(!owner.PreTranslateBrowserShortcut(key('R'))); // Other QV commands retain their existing controller route.
  assert(owner.PreTranslateBrowserShortcut(key('Q'))); // Retire only Quit's superseded default.
  owner.effective.push_back({"nextTab","t",aven::windows::kShortcutControl});
  assert(owner.PreTranslateBrowserShortcut(key('T'))&&owner.effects.back()=="nextTab");
  owner.route->scope=6;
  assert(!owner.PreTranslateBrowserShortcut(key('T')));
  assert(owner.PreTranslateBrowserShortcut(key('K'))&&owner.scopes.back()==1);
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
        self.compile_run(harness, peer)

    def test_regular_and_private_split_shortcut_mapping(self):
        native = (ROOT / "platforms/windows/chromium/shortcut_native.h").read_text()
        private = (ROOT / "platforms/windows/chromium/pinned_private_split.h").read_text()
        mapping = private[
            private.index("inline constexpr std::array<PinnedSplitAction") : private.index(
                "inline bool PinnedPrivatePage::ObserveSplit("
            )
        ]
        dispatch = native[
            native.index("bool RunBrowserSplitShortcut(") : native.index("static bool IsQuickViewTabShortcut(")
        ]
        harness = r"""
#include <algorithm>
#include <array>
#include <cassert>
#include <cstdint>
#include <optional>
#include <string>
#include <string_view>

enum class PinnedSplitAction { kAddPane, kMoveLeft, kMoveRight, kMoveUp, kMoveDown, kRotate, kDetach };
using Action = PinnedSplitAction;
struct PinnedPrivatePage {
  struct Tab { std::string AsLowercaseString() const { return "private"; } };
  PinnedPrivatePage* tabs_ = this;
  std::optional<Tab> selected_id() { return Tab{}; }
  bool SplitAvailable() { return true; }
  bool GetCapture() { return false; }
  bool RecentTabsComposition() { return composing; }
  bool composing = false;
  std::optional<Action> action;
  int PrepareSplitAction(const char*, int, Action value, const char*) { action = value; return 1; }
  bool CommitSplitAction(int token) { return token == 1; }
  bool RunSplitShortcut(int32_t);
};
ACTUAL_MAPPING
struct ShortcutRouteKey { int scope; };
struct Window {
  PinnedPrivatePage* private_page_;
  std::optional<Action> action;
  int host_ = 1;
  struct State { std::string selected_tab_id = "regular"; };
  State Sidebar() { return {}; }
  bool CanRunPinnedSplit() { return true; }
  bool OpenSplitCommand() { action = Action::kAddPane; return true; }
  int PreparePinnedSplit(int, const char*, int, Action value, const char*) { action = value; return 1; }
  bool CommitPinnedSplit(int, int token) { return token == 1; }
  ACTUAL_DISPATCH
};
int main() {
  PinnedPrivatePage page;
  Window owner{&page, {}};
  struct Case { const char* name; Action expected; };
  for (auto [name, expected] : {
      Case{"addSplit", Action::kAddPane}, Case{"moveSplitLeft", Action::kMoveLeft},
      Case{"moveSplitRight", Action::kMoveRight}, Case{"moveSplitUp", Action::kMoveUp},
      Case{"moveSplitDown", Action::kMoveDown}, Case{"rotateSplits", Action::kRotate},
      Case{"closeSplit", Action::kDetach}}) {
    assert(owner.RunBrowserSplitShortcut({0}, name));
    assert(owner.action == expected && !page.action);
    owner.action.reset();
    assert(owner.RunBrowserSplitShortcut({1}, name));
    assert(!owner.action && page.action == expected);
    page.action.reset();
  }
  assert(!page.RunSplitShortcut(-1) && !page.RunSplitShortcut(7));
  page.composing = true;
  assert(!owner.RunBrowserSplitShortcut({1}, "rotateSplits"));
  assert(!owner.RunBrowserSplitShortcut({0}, "unknown"));
  assert(!owner.RunBrowserSplitShortcut({7}, "closeSplit"));
  assert(!owner.action && !page.action);
}
""".replace("ACTUAL_MAPPING", mapping).replace("ACTUAL_DISPATCH", dispatch)
        self.compile_run(harness)

    def compile_run(self, harness: str, peer: str = "") -> None:
        compiler = os.environ.get("CXX") or shutil.which("clang++")
        self.assertIsNotNone(compiler)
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

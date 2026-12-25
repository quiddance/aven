"""Run the Windows sidebar Reload input and document checks with host peers.

The peers control WinUI state and Chromium document lifetimes. They do not
exercise a Windows message pump or send a navigation to a real page.
"""

import unittest
from pathlib import Path

from platforms.windows.Tests import links_settings_test
from platforms.windows.Tests.glance_links_test import method

WINDOWS = Path(__file__).resolve().parents[1]
UI = WINDOWS / "WinUI"
NATIVE = WINDOWS / "chromium"


class SidebarReloadTests(unittest.TestCase):
    def test_mounted_regular_tab_buttons_and_private_editors(self):
        sidebar = (UI / "SidebarSpaces.h").read_text()
        view = (UI / "AvenView.h").read_text()
        window = (UI / "window.cpp").read_text()
        private = (UI / "PrivateWindow.h").read_text()
        source = r"""
#include <cassert>
#include <string>
#include <string_view>
#include <vector>
using HWND=int;
int input=11;
int GetFocus(){return input;}
int GetForegroundWindow(){return 1;}
bool IsWindowVisible(HWND){return true;}
bool IsWindowEnabled(HWND){return true;}
bool GetCapture(){return false;}
HWND GetParent(HWND site){return site==10?1:2;}
namespace Microsoft::UI {int GetWindowFromWindowId(int site){return site;}}
struct ShortcutRouteKey {int window=1, scope=0;};
enum class FocusState {Unfocused,Keyboard};
struct Button {
  int id=0;
  bool focused=true;
  bool operator==(const Button& other)const{return id==other.id;}
  explicit operator bool()const{return id;}
  ::FocusState FocusState()const{return focused ? ::FocusState::Keyboard : ::FocusState::Unfocused;}
  template<typename T>T try_as()const{return *this;}
};
struct Root {
  Button focus{5};
  bool field=false,menu=false;
  bool IsLoaded()const{return true;}
};
Button ShortcutFocusedElement(const Root& root){return root.field?Button{}:root.focus;}
bool ShortcutMenuOpen(const Root& root){return root.menu;}
bool ShortcutHasTextFocus(const Root& root){return root.field;}
bool IsShortcutEditing(std::string_view){return false;}
enum class SidebarRowKind {kEssential,kRegular,kPin,kFolderTab,kFolder,kSplit};
using K=SidebarRowKind;
struct Pane {int ticket;};
struct Row {K kind;int ticket;std::vector<Pane> panes;};
struct Control {Button button;std::vector<Button> pane_buttons;};
struct Sidebar {
  std::vector<Row> last_{{K::kRegular,7,{}},{K::kSplit,0,{{8},{9}}}};
  std::vector<Control> controls_{{{5},{}},{{},{{6},{7}}}};
  bool active_=true,private_mode_=false,drag_=false,space_motion_hit_test_=false;
  std::string manager_space_;
  bool pinned()const{return true;}
  IS_RETURN
  PIN_ROW
  FOCUSED
};
struct View {
  Root root_;
  Sidebar spaces_;
  struct Store {
    bool visible=true,revealed=false;
    bool sidebar_visible()const{return visible;}
    bool sidebar_revealed()const{return revealed;}
  }store_;
  VIEW
};
struct Window {
  struct Site {
    int hwnd=10;
    explicit operator bool()const{return hwnd;}
    int WindowId()const{return hwnd;}
  } site_;
  View* view_;
  bool island_=true,admit=true,history=true,island_focus=true;
  bool CanShortcutRoute(ShortcutRouteKey,std::string_view what)const{return what=="reload"&&admit;}
  bool CanUsePageHistory(HWND)const{return history;}
  bool IsIslandTabFocused(HWND)const{return island_focus;}
  OWNER
};
struct Private {
  bool website_=false;
  struct Surface {
    bool active=false;
    bool open()const{return active;}
    bool composing()const{return active;}
    bool presented()const{return active;}
  } find_bar_, *library_=nullptr,*command_=nullptr,*page_actions_=nullptr,*quick_view_=nullptr;
  Root root_;
  ShortcutRouteKey key_;
  bool command_open_=false,find_open_=false,application_quit_key_=false,prompt_=false;
  bool pinned_=true,window_=true,ready_=true,close_queued_=false,browser_shortcut_routing_=true;
  bool CanUsePageActions(bool allow_find)const{return allow_find && !command_open_;}
  PRIVATE
};
int main(){
  View view;Window window{};window.view_=&view;
  auto reload=[&]{return window.CanReloadSidebar({},11);};
  auto& sidebar=view.spaces_;
  for(auto kind:{K::kRegular,K::kPin,K::kEssential,K::kFolderTab}){
    sidebar.last_[0].kind=kind;assert(reload());
  }
  sidebar.last_[0].kind=K::kFolder;assert(!reload());
  view.root_.focus.id=6;assert(reload());
  view.root_.focus.id=7;assert(reload());
  sidebar.last_[1].panes[1].ticket=0;assert(!reload());
  view.root_.focus.id=6;view.root_.focus.focused=false;assert(!reload());
  view.root_.focus={42};assert(!reload());
  view.root_.focus={6};view.root_.field=true;assert(!reload());view.root_.field=false;
  assert(!window.CanReloadSidebar({1,1},11) && !window.CanReloadSidebar({2,0},11));
  input=12;assert(!reload());input=11;
  window.island_focus=false;assert(!reload());window.island_focus=true;
  window.admit=false;assert(!reload());window.admit=true;
  window.history=false;assert(!reload());window.history=true;
  view.store_.visible=false;assert(!reload());view.store_.revealed=true;assert(reload());
  for(bool* blocked:{&sidebar.drag_,&sidebar.private_mode_,&sidebar.space_motion_hit_test_}){
    *blocked=true;assert(!reload());*blocked=false;
  }
  sidebar.controls_.pop_back();assert(!reload());
  Private priv;
  priv.find_open_=true;
  assert(priv.CanBrowserShortcut("reader"));
  priv.find_bar_.active=true;
  assert(!priv.CanBrowserShortcut("reader"));
  priv.find_bar_.active=false;
  priv.find_open_=false;
  assert(priv.CanBrowserShortcut("reload"));
  priv.website_=true;
  assert(!priv.CanBrowserShortcut("reload") && !priv.CanBrowserShortcut("closeTab"));
  assert(priv.CanBrowserShortcut("dismissFeature") && priv.CanBrowserShortcut("fullscreen"));
  priv.website_=false;
  for(bool* blocked:{&priv.command_open_,&priv.find_open_,&priv.root_.field,
                     &priv.root_.menu,&priv.prompt_,&priv.find_bar_.active}){
    *blocked=true;assert(!priv.CanBrowserShortcut("reload"));*blocked=false;
  }
  Private::Surface library{true};priv.library_=&library;assert(!priv.CanBrowserShortcut("reload"));
  assert(!priv.CanBrowserShortcut("dismissFeature") && !priv.CanBrowserShortcut("closeTab"));
  library.active=false;assert(priv.CanBrowserShortcut("dismissFeature"));
}
"""
        for token, content, marker in (
            ("IS_RETURN", sidebar, "static bool IsReturnPin("),
            ("PIN_ROW", sidebar, "static bool IsPinnedPinRow("),
            ("FOCUSED", sidebar, "bool IsFocusedTab("),
            ("VIEW", view, "bool SidebarTabFocused("),
            ("OWNER", window, "bool CanReloadSidebar("),
            ("PRIVATE", private, "bool CanBrowserShortcut("),
        ):
            source = source.replace(token, method(content, marker))
        links_settings_test.LinksSettingsTests.compile_run(self, source)

    def test_selected_document_and_key_source_survive_every_query(self):
        shortcut = (NATIVE / "shortcut_native.h").read_text()
        owner = (NATIVE / "window.cc").read_text()
        source = r"""
#include <algorithm>
#include <cassert>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <vector>
using HWND=void*;
HWND H(int index){return reinterpret_cast<HWND>(intptr_t(index));}
struct MSG { HWND hwnd; };
struct ShortcutRouteKey {
  HWND window=H(1); int scope=0; int context=1;
  bool operator==(const ShortcutRouteKey&) const=default;
};
HWND focus=H(11),foreground=H(1),capture=nullptr;
HWND GetFocus(){return focus;}
HWND GetCapture(){return capture;}
HWND GetForegroundWindow(){return foreground;}
HWND GetParent(HWND widget){return widget==H(20)?H(2):H(1);}
bool IsChild(HWND owner,HWND child){return owner==H(10)&&child==H(12);}
bool IsWindowEnabled(HWND){return true;}
namespace javascript_dialogs {
struct AppModalDialogQueue {
  bool active=false;
  static auto* GetInstance(){static AppModalDialogQueue dialog;return &dialog;}
  bool HasActiveDialog(){return active;}
};
}
namespace base {
template<typename T>struct WeakPtr {
  T* ptr=nullptr;
  explicit operator bool()const{return ptr;}
  T* get()const{return ptr;}
  T* operator->()const{return ptr;}
  T& operator*()const{return *ptr;}
};
}
namespace content {
enum class Visibility {VISIBLE,HIDDEN};
struct Frame;
struct WeakDocumentPtr {Frame* frame;int version;Frame* AsRenderFrameHostIfValid()const;};
struct Frame {
  int version=1;
  bool live=true;
  bool IsRenderFrameLive(){return live;}
  WeakDocumentPtr GetWeakDocumentPtr(){return {this,version};}
  bool IsDrawn()const{return true;}
};
Frame* WeakDocumentPtr::AsRenderFrameHostIfValid()const{return version==frame->version?frame:nullptr;}
struct WebContents {
  Frame frame;
  const void* owner=nullptr;
  std::string tab="one";
  int reloads=0;
  bool pending=false,crashed=false;
  int entry=77;
  WebContents* GetLastCommittedEntry(){return this;}
  int GetUniqueID(){return entry;}
  Frame* GetPrimaryMainFrame(){return &frame;}
  WebContents& GetController(){return *this;}
  bool GetPendingEntry(){return pending;}
  const void* GetDelegate()const{return owner;}
  bool IsCrashed()const{return crashed;}
  bool IsBeingDestroyed()const{return false;}
  Visibility GetVisibility()const{return Visibility::VISIBLE;}
  base::WeakPtr<WebContents> GetWeakPtr(){return {this};}
  WebContents* web_contents(){return this;}
  auto BrowserShortcutPage(){return GetWeakPtr();}
};
}
using Page=content::WebContents;
struct DevToolsWindow {
  static DevToolsWindow* GetInstanceForInspectedWebContents(Page*){assert(false);return nullptr;}
  bool IsDocked(){assert(false);return false;}
};
struct Pane {Page* web;content::Frame* frame;};
struct Renderer {HWND hwnd=H(10);bool IsClosed(){return false;}};
namespace views {HWND HWNDForWidget(Renderer* r){return r->hwnd;}}
namespace windows {
bool PerformShortcutPageAction(Page& page,const std::string& name){
  assert(name=="reload");++page.reloads;return true;
}
}
struct Plan {
  std::string action="pageAction",echo="reload";
  const std::string* FindString(std::string_view field){assert(field=="command");return &echo;}
};
struct Owner {
  struct Weak {bool* alive;explicit operator bool()const{return *alive;}};
  struct Factory {bool live=true;Weak GetWeakPtr(){return {&live};}} weak_factory_;
  Page first,second,private_tab;
  Page *selected=&first,*private_page_=&private_tab;
  std::vector<Pane> panes_{{&first,&first.frame},{&second,&second.frame}};
  std::unique_ptr<Renderer> renderer_=std::make_unique<Renderer>();
  ShortcutRouteKey route;
  HWND host_=H(1);
  uint64_t generation=1;
  bool accessible=true,regular=true,mounted=true,recording=false;
  bool command_open_=false,pinned_library_=false,pinned_recent_=false,shortcut_composing_=false;
  struct State {std::string space_id="desk",selected_tab_id="one";} state;
  Owner(){first.owner=second.owner=this;second.tab="two";}
  Page* active()const{return selected;}
  bool CanTraversePageFocus()const{return true;}
  bool IsWorkspacePageAccessible(Page*)const{return accessible;}
  bool InActiveSpace(Page*)const{return true;}
  bool IsPinnedRegularOwner()const{return regular;}
  bool RegularBrowsingContainerAvailable()const{return regular;}
  bool RegularViewportMounted(Page*)const{return mounted;}
  bool ApplicationQuitPending()const{return false;}
  bool RecentTabsComposition(bool)const{return false;}
  bool ShortcutRecording()const{return recording;}
  auto ShortcutGeneration()const{return generation;}
  auto CurrentShortcutRoute()const{return std::optional(route);}
  auto Sidebar()const{return state;}
  std::string ShortcutSelected(ShortcutRouteKey)const{return state.selected_tab_id;}
  std::string SidebarPageTabID(Page* page)const{return page->tab;}
  std::function<bool(ShortcutRouteKey,HWND)> can_reload_sidebar_=[this](auto key,auto input){
    return key==route && input==H(11) && input==focus;
  };
  std::function<bool(HWND)> can_use_page_history_=[](auto){return true;};
  enum class Command {kExplicitReload,kBack};
  void Run(Command action){assert(action==Command::kExplicitReload);++selected->reloads;}
  // Reload must never consult a pane's developer actions or close its inspector.
  bool split_layout_=true;
  bool DeveloperActionsAvailable(){assert(false);return false;}
  bool SelectedSplitPaneMounted(Page*){assert(false);return false;}
  bool CanInspectPinnedPage(Page*){assert(false);return false;}
  void CloseDockedTools(DevToolsWindow*){assert(false);}
  bool HandlePinnedInspectorShortcut(Page*,bool){assert(false);return false;}
  bool CanGoBack(Page*){assert(false);return false;}
  PAGE
  INPUT
  CAPTURE
  CURRENT
  RELOAD

  // Keep unrelated command handlers out of this peer. Exercise the actual
  // capture, intent validation and pageAction branch in dispatch order.
  Plan response;
  bool Dispatch(const MSG* native_input,int flags=16,int library=-1){
    auto key=route;
    std::string command="reload";
    const auto weak=weak_factory_.GetWeakPtr();
    START
    auto page=ShortcutPage(key);
    if(!page)return false;
    auto* frame=page->GetPrimaryMainFrame();
    auto document=frame->GetWeakDocumentPtr();
    auto* plan=&response;
    auto* kind=&plan->action;
    PLAN
    ACTION
    return false;
  }
};
int main(){
  MSG sidebar{H(11)},renderer{H(12)};
  Owner first;
  assert(first.Dispatch(&sidebar) && first.first.reloads==1 && focus==sidebar.hwnd);
  assert(!first.Dispatch(nullptr)); // renderer or catalog fallback cannot borrow sidebar focus
  assert(!first.Dispatch(&renderer));
  assert(first.ReloadPinnedSelectedPage() && first.first.reloads==2); // explicit toolbar action
  focus=renderer.hwnd;
  assert(first.Dispatch(&renderer) && first.Dispatch(nullptr));
  assert(!first.Dispatch(&sidebar) && first.first.reloads==4);
  focus=sidebar.hwnd;first.selected=&first.second;first.state.selected_tab_id="two";
  assert(first.Dispatch(&sidebar) && first.second.reloads==1 && first.first.reloads==4);
  first.response.echo="stop";assert(!first.Dispatch(&sidebar));
  first.response.echo="reload";first.response.action="dismissCommandBar";assert(!first.Dispatch(&sidebar));
  first.response.action="pageAction";assert(!first.Dispatch(&sidebar,17) && !first.Dispatch(&sidebar,16,1));
  first.can_reload_sidebar_=nullptr;assert(!first.Dispatch(&sidebar));
  first.route.scope=1;
  assert(first.Dispatch(&sidebar) && first.private_tab.reloads==1 && first.second.reloads==1);
  first.private_tab.pending=true;assert(!first.Dispatch(&sidebar));
  first.private_page_=nullptr;assert(!first.Dispatch(&sidebar));
  Owner other;other.host_=other.route.window=foreground=H(2);other.renderer_->hwnd=H(20);
  assert(other.Dispatch(&sidebar) && other.first.reloads==1);
  first.route.scope=0;assert(!first.Dispatch(&sidebar));foreground=H(1);
  for(int change=0;change<18;++change){
    Owner owner;
    auto& modal=javascript_dialogs::AppModalDialogQueue::GetInstance()->active;
    owner.can_use_page_history_=[&](HWND){
      switch(change){
        case 0: ++owner.first.frame.version;break; // same frame, new document
        case 1: owner.state.space_id="other";break;
        case 2: owner.state.selected_tab_id="other";break;
        case 3: owner.selected=&owner.second;break;
        case 4: owner.accessible=false;break;
        case 5: ++owner.route.context;break;
        case 6: owner.weak_factory_.live=false;break;
        case 7: owner.first.pending=true;break;
        case 8: owner.first.frame.live=false;break;
        case 9: ++owner.generation;break;
        case 10: owner.shortcut_composing_=true;break;
        case 11: owner.pinned_library_=true;break;
        case 12: focus=H(12);break;
        case 13: foreground=H(2);break;
        case 14: modal=true;break;
        case 15: owner.mounted=false;break;
        case 16: capture=H(12);break;
        case 17: owner.can_reload_sidebar_=nullptr;break;
      }
      return true;
    };
    assert(!owner.Dispatch(&sidebar) && !owner.first.reloads && !owner.second.reloads);
    focus=H(11);foreground=H(1);capture=nullptr;modal=false;
  }
  Owner replaced;
  replaced.can_reload_sidebar_=[&](auto,auto){++replaced.first.frame.version;return true;};
  assert(!replaced.Dispatch(&sidebar) && !replaced.first.reloads);
  Owner crashed;
  crashed.first.crashed=true;
  assert(!crashed.ReloadPinnedSelectedPage(&crashed.first)); // no renderer dispatch
  assert(crashed.ReloadPinnedSelectedPage()&&crashed.first.reloads==1);
  crashed.can_use_page_history_=[&](HWND){++crashed.first.entry;return true;};
  assert(!crashed.ReloadPinnedSelectedPage()&&crashed.first.reloads==1);
  crashed.can_use_page_history_=[&](HWND){crashed.first.crashed=false;return true;};
  assert(!crashed.ReloadPinnedSelectedPage()&&crashed.first.reloads==1);
}
"""
        start = shortcut.index("std::optional<SidebarReloadInput> sidebar_reload;")
        end = shortcut.index("const auto* ui =", start)
        for token, body in (
            ("PAGE", method(shortcut, "base::WeakPtr<content::WebContents> ShortcutPage(")),
            ("INPUT", method(shortcut, "struct SidebarReloadInput") + ";"),
            ("CAPTURE", method(shortcut, "bool CaptureReloadInput(")),
            ("CURRENT", method(shortcut, "bool SidebarReloadCurrent(")),
            ("RELOAD", method(owner, "bool ReloadPinnedSelectedPage(")),
            ("START", shortcut[start:end].replace("\n", "\n  ")),
            ("PLAN", method(shortcut, "if (sidebar_reload ||")),
            ("ACTION", method(shortcut, 'if (*kind == "pageAction")')),
        ):
            source = source.replace(f"  {token}\n", f"  {body}\n")
        links_settings_test.LinksSettingsTests.compile_run(self, source)

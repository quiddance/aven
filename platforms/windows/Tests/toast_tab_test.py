"""Exercise the real toast activation boundary with controlled window peers."""

import importlib.util
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
SPEC = importlib.util.spec_from_file_location("peers", Path(__file__).with_name("glance_links_test.py"))
PEERS = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PEERS)


def main():
    native = (ROOT / "platforms/windows/chromium/window.cc").read_text()
    desktop = (ROOT / "platforms/desktop/chromium/desktop.cc").read_text()
    publish = PEERS.method(native, "if (target.local && target.action == PinnedSidebarAction::kSelect)")
    action = PEERS.method(native, "bool HasToastTab(") + PEERS.method(native, "static void ActivateToastTab(")
    bridge = (ROOT / "platforms/windows/chromium/pinned_sidebar_bridge.h").read_text()
    key = PEERS.method(bridge, "inline std::string PinnedSidebarToastID(")
    view = (ROOT / "platforms/windows/WinUI/AvenView.h").read_text()
    gate = PEERS.method(view, "bool CanActivateToastTab(")
    selection = PEERS.method(desktop, "bool Desktop::SelectCreatedTab(").replace("Desktop::", "")
    ui = (ROOT / "platforms/windows/WinUI/Toast.h").read_text()
    target = PEERS.method(ui, "struct ToastTabAction")
    announce = PEERS.method(ui, "void Announce(")
    update = PEERS.method(ui, "void UpdateTargets(") + PEERS.method(ui, "void RetireLocked(")
    lifecycle = "\n".join(
        PEERS.method(ui.replace("ToastTabAction tab = {}", "ToastTabAction tab"), marker)
        for marker in (
            "bool Show(const XamlRoot&",
            "void RetirePressedButtons()",
            "void Close()",
            "void Hover(",
            "void StopExpiry(",
            "bool StartExpiry(",
            "void Dismiss(",
        )
    )
    source = r"""
#include <algorithm>
#include <cassert>
#include <chrono>
#include <memory>
#include <vector>
#include <map>
#include <optional>
#include <span>
#include <string_view>
#include <functional>
#include <string>
enum class SidebarRowKind { kSpace, kRegular };
struct SidebarRowDisplay { SidebarRowKind kind; const char* id; bool selected; };
struct PinnedSidebarTarget { const char* id; unsigned ticket; };
KEY
TARGET;
struct hresult_error {};
enum class PinnedToastSymbol { kLink, kProfileWarning };
struct Label {
  std::wstring Text() const {return L"Feedback";}
  void Text(const wchar_t*){}
};
void Name(Label,const wchar_t*){}
namespace Automation::Peers {
enum class AutomationNotificationKind { Other, ActionAborted };
enum class AutomationNotificationProcessing { CurrentThenMostRecent, ImportantAll };
struct FrameworkElementAutomationPeer {
  static inline int created=0,events=0;
  static inline bool present=false,failed=false;
  static inline AutomationNotificationProcessing last{};
  bool valid;
  explicit operator bool() const {return valid;}
  static FrameworkElementAutomationPeer FromElement(Label){return {present};}
  static FrameworkElementAutomationPeer CreatePeerForElement(Label){
    ++created; return {true};
  }
  void RaiseNotificationEvent(AutomationNotificationKind kind,
       AutomationNotificationProcessing processing, std::wstring message, std::wstring activity){
    if(failed)throw hresult_error{};
    assert(valid && message==L"Feedback" && !activity.empty());
    assert((kind==AutomationNotificationKind::ActionAborted)==
           (processing==AutomationNotificationProcessing::ImportantAll));
    ++events; last=processing;
  }
};
}
namespace Automation {
namespace Peers { enum class AccessibilityView { Content, Raw }; }
struct AutomationProperties { static void SetAccessibilityView(auto&,auto){} };
}
using Handler = std::function<void(int,int)>;
struct Event {
  Handler handler;
  std::shared_ptr<Handler> active;
  void revoke(){if(active)*active={};handler={};}
};
constexpr int auto_revoke=0;
using XamlRoot=bool;
struct Timer {
  bool active=false;
  explicit operator bool()const{return active;}
  void operator=(std::nullptr_t){active=false;}
  void Stop(){active=false;}
  void Start(){active=true;}
  Event Tick(int,auto callback){return {callback};}
  void IsRepeating(bool repeat){assert(!repeat);}
  void Interval(std::chrono::seconds delay){assert(delay.count()==3);}
};
struct Queue {
  explicit operator bool()const{return true;}
  Timer CreateTimer()const{return {};}
};
struct Control {
  bool enabled=false,tab=false;
  bool pressed=false,captured=false;
  std::shared_ptr<Handler> active=std::make_shared<Handler>();
  Event Click(int,auto callback){*active=callback;return {callback,active};}
  bool IsPressed()const{return pressed;}
  struct Captures {
    bool held;
    explicit operator bool()const{return true;}
    unsigned Size()const{return held;}
  };
  Captures PointerCaptures()const{return {captured};}
  void Content(std::nullptr_t){}
  void Release(){if(auto callback=*active)callback(0,0);}
  void IsTabStop(bool value){tab=value;}
  void IsHitTestVisible(bool value){enabled=value;}
  void Glyph(int){}
  Queue DispatcherQueue(){return {};}
};
struct Popup {
  bool open=false;
  explicit operator bool()const{return true;}
  void XamlRoot(bool){}
  void IsOpen(bool value){open=value;}
  bool IsOpen()const{return open;}
  bool IsConstrainedToRootBounds()const{return false;}
};
struct Presentation {
  std::shared_ptr<int> lifetime_=std::make_shared<int>(0);
  uint64_t identity_=0,next_identity_=0,expiry_generation_=0;
  bool hovered_=false,exiting_=false,focus=false;
  using Button=Control;
  struct Row {
    Row& Children(){return *this;}
    void SetAt(int,const Control&){}
  } row_;
  Button MakeAction()const{return {};}
  Button MakeDismiss()const{return {};}
  Control action_,dismiss_,icon_,panel_;
  Event action_click_,dismiss_click_,expiry_tick_;
  Timer expiry_;
  Label message_;
  ToastTabAction tab_;
  Popup popup_;
  int announcements=0;
  void Announce(PinnedToastSymbol){++announcements;}
  void StopTransition(){}
  bool Focused(){return focus;}
  void EnsurePopup(){}
  bool Place(){return true;}
  void Animate(bool,uint64_t){}
  int Symbol(PinnedToastSymbol){return 1;}
  LIFECYCLE
};
void CheckReplacement(){
  Presentation t;
  std::string activated;
  const auto show=[&](const char* tab){
    assert(t.Show(true,L"Opened",PinnedToastSymbol::kLink,
        {"space",tab,[&](auto,auto id){activated=id;}}));
  };
  // Release is delivered to the same Button instance that took the press.
  // Simulate both Space and a held pointer moved outside the hit area.
  for(bool action:{true,false})for(bool keyboard:{true,false}){
    show("old");
    auto& button=action?t.action_:t.dismiss_;
    button.pressed=keyboard;
    button.captured=!keyboard;
    auto held=button;
    show("replacement");
    held.Release();
    assert(!t.exiting_ && t.identity_ && activated.empty());
    button.Release();
    if(action)assert(!t.identity_ && activated=="replacement");
    else assert(t.exiting_ && activated.empty());
    activated.clear();
    t.Close();
  }
  t.announcements=0;
  show("one");
  auto first=t.action_click_.handler, dismiss=t.dismiss_click_.handler,
       expiry=t.expiry_tick_.handler;
  assert(t.expiry_.active);
  t.Hover(true);
  assert(!t.expiry_.active);
  show("two");
  first(0,0);dismiss(0,0);expiry(0,0);
  assert(!t.expiry_.active && t.hovered_ && !t.exiting_ && activated.empty());
  t.Hover(false);
  assert(t.expiry_.active && t.announcements==2);
  auto second=t.action_click_.handler;
  auto close=t.dismiss_click_.handler;
  close(0,0);second(0,0);
  assert(t.exiting_ && !t.panel_.enabled && !t.action_.tab && !t.dismiss_.tab && activated.empty());
  show("three");
  assert(!t.exiting_ && t.panel_.enabled && t.action_.tab && t.dismiss_.tab);
  second(0,0);close(0,0);
  assert(activated.empty() && !t.exiting_);
  auto third=t.action_click_.handler;
  third(0,0);
  assert(activated=="three" && !t.identity_ && !t.popup_.open);
  show("four");
  auto fourth=t.action_click_.handler;
  auto tick=t.expiry_tick_.handler;
  t.focus=true;tick(0,0);
  assert(!t.exiting_);
  t.focus=false;tick(0,0);fourth(0,0);
  assert(t.exiting_ && activated=="three");
}
struct Toast {
  Label message_;
  ToastTabAction tab_;
  int closed=0;
  void Close(){tab_={}; ++closed;}
  UPDATE
  ANNOUNCE
};
void CheckToast(){
  using namespace Automation::Peers;
  using Peer=FrameworkElementAutomationPeer;
  Toast toast;
  SidebarRowDisplay rows[]={{SidebarRowKind::kSpace,"work",true}};
  PinnedSidebarTarget targets[]={{"created",7},{"aven:toast-tab:created",9}};
  const ToastTabAction action{"work","created",[](auto,auto){assert(false);}};
  toast.UpdateTargets({},{});
  toast.tab_=action;
  toast.UpdateTargets(rows,targets);
  assert(!toast.closed);
  targets[1].ticket=0;
  toast.UpdateTargets(rows,targets);
  assert(toast.closed==1);
  toast.tab_=action;
  targets[1].ticket=10;
  rows[0].id="another";
  toast.UpdateTargets(rows,targets);
  assert(toast.closed==2);
  toast.tab_=action;
  toast.UpdateTargets({},{});
  assert(toast.closed==3);
  toast.tab_=action;
  const std::string locked[]={"elsewhere","work"};
  toast.RetireLocked({locked,1});
  assert(toast.closed==3);
  toast.RetireLocked(locked);
  assert(toast.closed==4);
  toast.Announce(PinnedToastSymbol::kLink);
  assert(Peer::created==1 && Peer::events==1 &&
         Peer::last==AutomationNotificationProcessing::CurrentThenMostRecent);
  Peer::present=true;
  toast.Announce(PinnedToastSymbol::kProfileWarning);
  assert(Peer::created==1 && Peer::events==2 &&
         Peer::last==AutomationNotificationProcessing::ImportantAll);
  Peer::failed=true;
  toast.Announce(PinnedToastSymbol::kLink);
  assert(Peer::events==2);
}
bool capture=false;
bool GetCapture(){return capture;}
struct View {
  struct Surface {
    bool opened=false,media=false,can_leave=true,editing=false;
    bool open() const{return opened;}
    bool media_open() const{return media;}
    bool CanSwipeBack() const{return can_leave;}
    bool composing() const{return editing;}
    bool InlineTabRenameActive() const{return editing;}
  } library_, command_bar_, spaces_;
  bool blocked=false;
  bool CanUsePageHistory() const{return !library_.open()&&!blocked;}
  bool BrowsingSurfaceAvailable(bool,bool,bool,bool,bool,bool,bool,bool,bool allow)const{
    return !blocked && allow;
  }
  GATE
};
enum class PinnedSidebarAction { kSelect, kClose };
struct WindowsWindow {
  bool alive=true, foreground=true, other=false, editable=true;
  bool pinned_library_=false, owner_current=true, locked=false, switching=false;
  bool retire_on_close=false, lock_on_close=false, lock_on_edit=false;
  bool profile_locked=false, elsewhere=false, pinned=false, reopen=false;
  struct Spaces {bool open=false;} native_spaces_;
  bool NativeSpacesCurrent()const{return native_spaces_.open && owner_current;}
  bool CanUsePinnedLibrary()const{return foreground;}
  void CloseNativeSpaces(bool focus){
    assert(!focus && native_spaces_.open);
    ++closed;
    native_spaces_.open=reopen;
    if(retire_on_close)alive=false;
    if(lock_on_close)locked=true;
  }
  int closed=0;
  struct Saved {std::string profile="profile";};
  struct Page {
    int* get() const {static int identity;return &identity;}
    bool live=true;
    explicit operator bool() const{return live;}
  };
  struct Target {
    bool local=true;
    PinnedSidebarAction action=PinnedSidebarAction::kSelect;
    std::string split_tab;
    Page page;
    std::optional<Saved> saved_tab;
    unsigned ticket=7;
  };
  struct Projection {
    std::string space="space";
    std::map<std::string, Target> targets={{"created",Target{}}};
  } pinned_sidebar_;
  void Refresh(Toast& toast)const{
    std::vector<std::string> toast_ids;
    std::vector<PinnedSidebarTarget> targets;
    for(const auto& [id,target]:pinned_sidebar_.targets){
      PUBLISH
    }
    SidebarRowDisplay rows[]={{SidebarRowKind::kSpace,"space",true}};
    toast.UpdateTargets(rows,targets);
  }
  bool CanSwitchSpace()const{return !switching;}
  bool IsWorkspaceSpaceAccessible(const std::string&)const{return !locked;}
  bool IsWorkspacePageAccessible(int*)const{return !other;}
  bool IsWorkspaceProfileAccessible(const std::string& id)const{return id=="assigned" && !profile_locked;}
  std::string SidebarPageTabID(int*)const{return existing;}
  bool CanSelectSavedRegularTab(const std::string& id)const{return id==existing;}
  bool NativeMediaOpen()const{return false;}
  bool PinnedLibraryOwnerCurrent()const{return owner_current;}
  bool CanFocusAfterSpaceSwitch()const{return foreground;}
  bool FlushLocalFolios(){return editable;}
  void ClosePinnedLibrary(bool focus){
    assert(!focus);++closed;pinned_library_=false;
    if(retire_on_close)alive=false;
    if(lock_on_close)locked=true;
  }
  std::string active_space_id_="space", selected, existing="created";
  int host_=1;
  std::function<bool(int)>can_use_page_history_=[](int){return true;};
  template<class T>static T*CallbackWindow(void*p){
    auto*w=static_cast<T*>(p);return w&&w->alive?w:nullptr;
  }
  bool RegularWindowHasForeground(){return foreground&&!pinned_library_;}
  struct Row {std::string id,profile_id; bool in_other_window;};
  struct State {std::string space_id; std::vector<Row> entries,essentials;};
  State Sidebar()const{
    State state{active_space_id_};
    (pinned?state.essentials:state.entries).push_back({existing,"assigned",elsewhere});
    return state;
  }
  bool FinishPinnedSpaceEdit(){if(lock_on_edit)locked=true;return editable;}
  bool TabInOtherWindow(const std::string&){return other;}
  bool SelectRegularTab(const std::string&tab){
    if(tab!=existing)return false;selected=tab;return true;
  }
  SELECTION
  ACTION
};
int main(){
  CheckToast();
  CheckReplacement();
  WindowsWindow w;
  w.ActivateToastTab(&w,"space","created");assert(w.selected=="created");
  const auto refused=[](auto change){WindowsWindow x;change(x);
    x.ActivateToastTab(&x,"space","created");assert(x.selected.empty());};
  refused([](auto&x){x.alive=false;});
  refused([](auto&x){x.foreground=false;});
  refused([](auto&x){x.active_space_id_="another-space";});
  refused([](auto&x){x.other=true;});
  refused([](auto&x){x.existing="later-tab";});
  refused([](auto&x){x.editable=false;});
  refused([](auto&x){x.can_use_page_history_=nullptr;});
  refused([](auto&x){x.can_use_page_history_=[](int){return false;};});
  refused([](auto&x){x.pinned_sidebar_.targets.clear();});
  refused([](auto&x){x.pinned_sidebar_.targets.at("created").local=false;});
  refused([](auto&x){x.lock_on_edit=true;});
  refused([](auto&x){x.pinned_library_=x.retire_on_close=true;});
  refused([](auto&x){x.pinned_library_=x.lock_on_close=true;});
  refused([](auto&x){x.pinned_library_=true;x.owner_current=false;});
  for(bool pinned:{true,false}){
    WindowsWindow delayed;
    delayed.pinned=pinned;
    auto& target=delayed.pinned_sidebar_.targets.at("created");
    target.page.live=false;
    assert(!target.saved_tab);
    Toast toast;
    toast.tab_={"space","created",[](auto,auto){assert(false);}};
    delayed.Refresh(toast);
    ++target.ticket;
    delayed.Refresh(toast);
    assert(!toast.closed);
    delayed.profile_locked=true;
    delayed.ActivateToastTab(&delayed,"space","created");
    assert(delayed.selected.empty());
    delayed.profile_locked=false;
    delayed.elsewhere=true;
    delayed.ActivateToastTab(&delayed,"space","created");
    assert(delayed.selected.empty());
    delayed.elsewhere=false;
    delayed.ActivateToastTab(&delayed,"space","created");
    assert(delayed.selected=="created");
    target.local=false;
    delayed.Refresh(toast);
    assert(toast.closed==1);
  }
  WindowsWindow spaces;
  spaces.native_spaces_.open=true;
  spaces.owner_current=false;
  spaces.ActivateToastTab(&spaces,"space","created");
  assert(!spaces.closed && spaces.selected.empty());
  spaces.owner_current=true;
  capture=true;
  spaces.ActivateToastTab(&spaces,"space","created");
  assert(!spaces.closed && spaces.selected.empty());
  capture=false;
  spaces.ActivateToastTab(&spaces,"space","created");
  assert(spaces.closed==1 && !spaces.native_spaces_.open && spaces.selected=="created");
  refused([](auto&x){x.native_spaces_.open=x.retire_on_close=true;});
  refused([](auto&x){x.native_spaces_.open=x.lock_on_close=true;});
  refused([](auto&x){x.native_spaces_.open=x.reopen=true;});
  WindowsWindow library;
  library.pinned_library_=true;
  library.locked=true;
  library.ActivateToastTab(&library,"space","created");
  assert(!library.closed && library.selected.empty());
  library.locked=false;
  library.editable=false;
  library.ActivateToastTab(&library,"space","created");
  assert(!library.closed && library.pinned_library_ && library.selected.empty());
  library.editable=true;
  auto& targets=library.pinned_sidebar_.targets;
  targets.clear();
  targets["anchor:1"].split_tab="created";
  library.ActivateToastTab(&library,"space","created");
  assert(library.closed==1 && library.selected=="created");
  View view;
  view.library_.opened=true;
  assert(!view.CanUsePageHistory() && view.CanActivateToastTab());
  view.library_.can_leave=false;
  assert(!view.CanActivateToastTab());
  view.library_.can_leave=true;
  view.blocked=true;
  assert(!view.CanActivateToastTab());
  view.blocked=false;
  view.command_bar_.editing=true;
  assert(!view.CanActivateToastTab());
  WindowsWindow x;
  x.ActivateToastTab(nullptr,"space","created");
  x.ActivateToastTab(&x,nullptr,"created");
  x.ActivateToastTab(&x,"space",nullptr);
  x.ActivateToastTab(&x,"space","");assert(x.selected.empty());
}
""".replace("SELECTION", selection).replace("ACTION", action)
    source = source.replace("LIFECYCLE", lifecycle).replace("PUBLISH", publish)
    source = source.replace("KEY", key).replace("GATE", gate)
    source = source.replace("TARGET", target).replace("UPDATE", update).replace("ANNOUNCE", announce)
    with tempfile.TemporaryDirectory(prefix="aven-toast-tab-") as directory:
        path = Path(directory)
        (path / "test.cc").write_text(source)
        subprocess.run(
            ["clang++", "-std=c++20", "-fsanitize=address,undefined", str(path / "test.cc"), "-o", str(path / "test")],
            check=True,
        )
        subprocess.run([str(path / "test")], check=True)
    print("Toast tab: exact target, closed/moved tab, owner, Space and input refusals PASS")


if __name__ == "__main__":
    main()

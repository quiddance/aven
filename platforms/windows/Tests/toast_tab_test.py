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
    action = PEERS.method(native, "static void ActivateToastTab(")
    selection = PEERS.method(desktop, "bool Desktop::SelectCreatedTab(").replace("Desktop::", "")
    ui = (ROOT / "platforms/windows/WinUI/Toast.h").read_text()
    target = PEERS.method(ui, "struct ToastTabAction")
    announce = PEERS.method(ui, "void Announce(")
    update = PEERS.method(ui, "void UpdateTargets(")
    source = r"""
#include <algorithm>
#include <cassert>
#include <span>
#include <functional>
#include <string>
enum class SidebarRowKind { kSpace, kRegular };
struct SidebarRowDisplay { SidebarRowKind kind; const char* id; bool selected; };
struct PinnedSidebarTarget { const char* id; unsigned ticket; };
TARGET;
struct hresult_error {};
enum class PinnedToastSymbol { kLink, kProfileWarning };
struct Label { std::wstring Text() const {return L"Feedback";} };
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
  PinnedSidebarTarget targets[]={{"aven:tab-metadata:created",7},{"created",9}};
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
struct WindowsWindow {
  bool alive=true, foreground=true, other=false, editable=true;
  std::string active_space_id_="space", selected, existing="created";
  int host_=1;
  std::function<bool(int)>can_use_page_history_=[](int){return true;};
  template<class T>static T*CallbackWindow(void*p){
    auto*w=static_cast<T*>(p);return w&&w->alive?w:nullptr;
  }
  bool RegularWindowHasForeground(){return foreground;}
  struct State {std::string space_id;};
  State Sidebar(){return {active_space_id_};}
  bool FinishPinnedSpaceEdit(){return editable;}
  bool TabInOtherWindow(const std::string&){return other;}
  bool SelectRegularTab(const std::string&tab){
    if(tab!=existing)return false;selected=tab;return true;
  }
  SELECTION
  ACTION
};
int main(){
  CheckToast();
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
  WindowsWindow x;
  x.ActivateToastTab(nullptr,"space","created");
  x.ActivateToastTab(&x,nullptr,"created");
  x.ActivateToastTab(&x,"space",nullptr);
  x.ActivateToastTab(&x,"space","");assert(x.selected.empty());
}
""".replace("SELECTION", selection).replace("ACTION", action)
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

"""QUI-24 production pointer, target and unload branches with disposable peers.

No browser, native input, accessibility, Windows SDK or profiles are used.
"""

import importlib.util
import unittest
from pathlib import Path

WINDOWS = Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location("peers", Path(__file__).with_name("glance_links_test.py"))
PEER = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PEER)


class TabMiddleClickTests(unittest.TestCase):
    def test_mouse_release_same_live_ticket_only_once(self):
        PEER.BASE.LinksSettingsTests.compile_run(
            self,
            r"""
#include <array>
#include <cassert>
#include <functional>
#include <utility>
#include <vector>
namespace winrt {
template<class T> T box_value(T value) { return value; }
namespace Microsoft::UI::Input {
enum class PointerDeviceType {Mouse, Touch};
enum class Update {MiddleButtonPressed, MiddleButtonReleased, Other};
}
namespace Microsoft::UI::Xaml {
struct FrameworkElement;
namespace Input {
using namespace Microsoft::UI::Input;
struct Position {float X,Y;};
struct PointerRoutedEventArgs {
  Update update;
  unsigned id=9;
  bool left=false,right=false,x1=false,x2=false,touch=false;
  float x=0;
  mutable bool handled=false;
  auto Pointer() const {return *this;}
  auto PointerDeviceType() const {
    return touch ? PointerDeviceType::Touch : PointerDeviceType::Mouse;
  }
  auto PointerId() const {return id;}
  auto GetCurrentPoint(const FrameworkElement&) const {return *this;}
  auto Properties() const {return *this;}
  auto Position() const {return Input::Position{x,0};}
  auto PointerUpdateKind() const {return update;}
  bool IsLeftButtonPressed() const {return left;}
  bool IsRightButtonPressed() const {return right;}
  bool IsXButton1Pressed() const {return x1;}
  bool IsXButton2Pressed() const {return x2;}
  void Handled(bool b) const {handled=b;}
};
using PointerEventHandler = std::function<void(const FrameworkElement&,const PointerRoutedEventArgs&)>;
}
struct UIElement {
  static int PointerPressedEvent(){return 0;}
  static int PointerReleasedEvent(){return 1;}
  static int PointerCanceledEvent(){return 2;}
  static int PointerCaptureLostEvent(){return 3;}
};
struct FrameworkElement : UIElement {
  mutable std::array<Input::PointerEventHandler,5> send;
  template<class T> T as() const {return *this;}
  double ActualWidth() const {return 12;}
  double ActualHeight() const {return 20;}
  void AddHandler(int index,Input::PointerEventHandler f,bool handled) const {
    assert(handled);send[index]=f;
  }
  void PointerExited(Input::PointerEventHandler f) const {send[4]=f;}
};
}
}
#include "platforms/windows/WinUI/TabMiddleClick.h"
int main(){
  using namespace winrt::Microsoft::UI::Xaml;
  using enum winrt::Microsoft::UI::Input::Update;
  FrameworkElement face;
  std::vector<uint64_t> closed;
  uint64_t current=41;
  aven::winui::TabMiddleClick([&]{return current;},[&](auto id){
    closed.push_back(id);
    face.send[1](face,{MiddleButtonReleased});
  }).Attach(face);
  auto fire=[&](int index,Input::PointerRoutedEventArgs args){
    face.send[index](face,args);
    return args.handled;
  };
  for(int i=2;i<=4;++i){
    assert(fire(0,{MiddleButtonPressed}));
    fire(i,{Other});
    assert(!fire(1,{MiddleButtonReleased}));
  }
  assert(!fire(0,{Other}));
  assert(!fire(0,{.update=MiddleButtonPressed, .id=9, .touch=true}));
  assert(!fire(0,{.update=MiddleButtonPressed, .id=9, .right=true}));
  assert(!fire(0,{.update=MiddleButtonPressed, .id=9, .left=true}));
  assert(!fire(1,{MiddleButtonReleased}));
  assert(fire(0,{MiddleButtonPressed}));
  assert(!fire(1,{.update=MiddleButtonReleased, .id=9, .x=12}));
  assert(fire(0,{MiddleButtonPressed}));
  current=42;
  fire(1,{MiddleButtonReleased});
  current=0;
  assert(!fire(0,{MiddleButtonPressed}));
  assert(closed.empty());
  current=43;
  assert(fire(0,{MiddleButtonPressed}));
  assert(!fire(1,{MiddleButtonReleased,10}));
  assert(fire(1,{MiddleButtonReleased}));
  assert(!fire(1,{MiddleButtonReleased}));
  assert(closed==std::vector<uint64_t>{43});
}
""",
            {"winrt/Microsoft.UI.Input.h": "", "winrt/Microsoft.UI.Xaml.Input.h": ""},
        )

    def test_pointed_page_veto_and_approval_keep_siblings_and_shortcuts(self):
        window = (WINDOWS / "chromium/window.cc").read_text()
        desktop = (WINDOWS.parent / "desktop/chromium/desktop.cc").read_text()
        route = PEER.method(window, "if (action == PinnedSidebarAction::kCloseLive) {")
        consent = PEER.method(desktop, "void Desktop::BeforeUnloadFired(")
        source = r"""
#include <cassert>
#include <map>
#include <memory>
#include <optional>
#include <string>
#include <vector>
#define BUILDFLAG(x) 1
enum class PinnedSidebarAction {kCloseLive,kSelect};
enum class SidebarRowKind {kRegular,kPin,kFolderTab,kEssential,kSplit};
enum class SidebarPinAction {kReset,kCloseUnloaded};
enum class TabClosePhase {kChecking,kUnloading};
struct TabState {
  int id;
  bool live=true, workspace_close=false, cross_pin_close=false, back_close_requested=false;
  std::optional<int> selected_close_document{};
  static auto Get(TabState* p){return p;}
  auto GetPrimaryMainFrame(){return this;}
  int GetWeakDocumentPtr(){return id;}
};
using Page=std::shared_ptr<TabState>;
struct Row {
  unsigned ticket=9;
  PinnedSidebarAction action=PinnedSidebarAction::kSelect;
  SidebarRowKind kind=SidebarRowKind::kRegular;
  bool local=true;
  Page page=std::make_shared<TabState>(TabState{12});
  Page pin_page=page;
  SidebarPinAction pin_action=SidebarPinAction::kReset;
};
namespace DevToolsWindow {
void OnPageCloseCanceled(TabState*){}
}
struct Owner {
  bool swift_workspace_=true;
  std::map<TabState*,TabClosePhase> tab_closes_;
  std::vector<int> archived,reset,panes;
  bool FinishPinnedSpaceEdit(){return true;}
  bool IsLiveSidebarPage(TabState* page){return page&&page->live;}
  void CloseSidebarPage(Page page){tab_closes_.emplace(page.get(),TabClosePhase::kChecking);}
  void CloseSplitPane(Page page,int doc){assert(doc==page->id);panes.push_back(doc);}
  void RunSidebarPinAction(Page page,int,SidebarPinAction action){
    assert(action==SidebarPinAction::kReset);reset.push_back(page->id);
  }
  bool IsRegularChild(){return false;}
  void StopDeviceCapture(TabState*){}
  bool IsCurrentSelectedClose(TabState*){return true;}
  bool CommitTabClose(TabState* page){archived.push_back(page->id);return true;}
  bool FinishWorkspaceTabClose(TabState*,bool){assert(false);}
  bool FinishCrossOwnerPinClose(TabState*,bool){assert(false);}
  bool FinishChildTabClose(TabState*,bool){assert(false);}
  void Consent(TabState* page,bool proceed,bool* proceed_to_fire_unload){
    auto* state=page;
    auto tab=tab_closes_.find(page);
    assert(tab!=tab_closes_.end());
    CONSENT
  void Route(Row row,unsigned ticket=9){
    auto action=PinnedSidebarAction::kCloseLive;
    struct { Row second; int space; } previous{row,1};
    const auto* old=&previous;
    const auto* current=&previous;
    ROUTE
    assert(false);
  }
};
int main(){
  Owner owner;
  Row row;
  owner.Route(row,8);
  row.page->live=false;
  owner.Route(row);
  row.page->live=true;
  row.local=false;
  owner.Route(row);
  assert(owner.tab_closes_.empty());
  row.local=true;
  owner.Route(row);
  bool unload=false;
  owner.Consent(row.page.get(),false,&unload);
  assert(!unload&&owner.tab_closes_.empty()&&owner.archived.empty());
  owner.Route(row);
  owner.Consent(row.page.get(),true,&unload);
  assert(unload&&owner.archived==std::vector<int>{12});
  row.kind=SidebarRowKind::kSplit;
  row.page->id=19;
  owner.Route(row);
  row.page.reset();
  owner.Route(row);
  assert(owner.panes==std::vector<int>{19});
  for(auto kind:{SidebarRowKind::kPin,SidebarRowKind::kEssential,SidebarRowKind::kFolderTab}){
    row.kind=kind;
    row.pin_action=SidebarPinAction::kCloseUnloaded;
    owner.Route(row);
    row.pin_action=SidebarPinAction::kReset;
    owner.Route(row);
  }
  assert((owner.reset==std::vector<int>{19,19,19}));
}
"""
        PEER.BASE.LinksSettingsTests.compile_run(
            self, source.replace("ROUTE", route).replace("CONSENT", consent[consent.rindex("const bool close =") :])
        )

    def test_recent_tabs_do_not_substitute_the_highlight(self):
        window = (WINDOWS / "chromium/window.cc").read_text()
        close = PEER.method(window, "case aven::RecentTabsAction::kCloseLive:")
        source = r"""
#include <cassert>
#include <string>
namespace aven { enum class RecentTabsAction {kClose,kCloseLive}; }
struct Session { struct {bool window=false;} private_key; };
int main(){
  using enum aven::RecentTabsAction;
  Session state;
  auto* pinned_recent_=&state;
  std::string sent;
  auto RecentTabsChoice=[](std::string id=""){
    return id.empty()||id=="stale" ? "highlight" : id;
  };
  auto HasLiveTabInAnyWindow=[](const std::string& id){return id!="saved";};
  auto close=[&](aven::RecentTabsAction action,std::string id){
    TARGET
    sent=target;
  };
  for(const auto& id:{"","stale","saved"})close(kCloseLive,id);
  assert(sent.empty());
  close(kCloseLive,"draft");
  assert(sent=="draft");
  close(kClose,"draft");
  assert(sent=="highlight");
  state.private_key.window=true;
  close(kCloseLive,"private");
  assert(sent=="private");
}
"""
        PEER.BASE.LinksSettingsTests.compile_run(
            self, source.replace("TARGET", close[close.index("const bool pointed") : close.index("const auto serial")])
        )

"""Actual private resize validation/cancellation branches with controlled peers.

These checks do not establish Chromium Windows types, private WinUI
publication, physical capture/focus/AX or haptics.
"""

import importlib.util
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
SPEC = importlib.util.spec_from_file_location("private_resize_peers", Path(__file__).with_name("glance_links_test.py"))
PEER = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PEER)


class PrivateSplitResizeNativeTests(unittest.TestCase):
    def test_new_private_document_queues_divider_refresh_without_row_mutation(self):
        pages = (ROOT / "platforms/windows/chromium/pinned_private_tab_pages.h").read_text()
        actual = PEER.method(pages, "inline void PinnedPrivateTabPages::Tab::DidFinishNavigation(").replace(
            "inline void PinnedPrivateTabPages::Tab::", "void "
        )
        source = r"""
#include <cassert>
#include <functional>
#define FROM_HERE 1
namespace content{
struct NavigationHandle{
 bool main=true,committed=true,error=false,same_document=false;
 bool IsInPrimaryMainFrame(){return main;}bool HasCommitted(){return committed;}
 bool IsErrorPage(){return error;}bool IsSameDocument(){return same_document;}
};
}
namespace base{
struct SingleThreadTaskRunner{
 std::function<void()> pending;
 static SingleThreadTaskRunner*GetCurrentDefault(){static SingleThreadTaskRunner runner;return &runner;}
 void PostTask(int,std::function<void()> task){assert(!pending);pending=task;}
};
}
struct Tab{
 struct Owner{
  struct Callbacks{std::function<void()> split_document_changed;}callbacks_;
  void QueueCommit(Tab&){} // Same URL and title keep the row revision unchanged.
 }owner,*owner_=&owner;
 void DidChangeVisibleSecurityState(){} // An unselected pane cannot update the active page.
ACTUAL
};
int main(){
 auto* runner=base::SingleThreadTaskRunner::GetCurrentDefault();
 for(int scenario=0;scenario<6;++scenario){
  int refreshes=0;Tab tab;content::NavigationHandle navigation;
  if(scenario!=5)tab.owner.callbacks_.split_document_changed=[&]{++refreshes;};
  if(scenario==1)navigation.error=true;
  if(scenario==2)navigation.same_document=true;
  if(scenario==3)navigation.committed=false;
  if(scenario==4)navigation.main=false;
  tab.DidFinishNavigation(&navigation);
  assert(!refreshes);
  if(runner->pending)runner->pending();
  assert(refreshes==(scenario<2));runner->pending=nullptr;
 }
}
""".replace("ACTUAL", actual)
        PEER.BASE.LinksSettingsTests.compile_run(self, source)

    def test_actual_no_motion_cancel_republishes_idle_grips_without_save_or_newer_gesture_loss(self):
        native = (ROOT / "platforms/windows/chromium/pinned_private_split_resize.h").read_text()
        actual = PEER.method(native, "inline void PinnedPrivatePage::CancelSplitResize(").replace(
            "inline void PinnedPrivatePage::", "void "
        )
        source = r"""
#include <cassert>
#include <cstdint>
#include <functional>
#include <optional>
#include <utility>
struct Lease{bool*alive;explicit operator bool()const{return *alive;}};
struct Factory{bool alive=true;Lease GetWeakPtr(){return {&alive};}};
struct Resize{uint64_t ticket=7,serial=9;};
struct Tabs{int cancels=0,saves=0;uint64_t canceled=0;void CancelResizeSplit(uint64_t ticket){++cancels;canceled=ticket;}};
struct UI{int invalidates=0;bool visible=true;std::function<void()>reenter;
 void invalidate(int,void*,uint64_t serial){assert(serial==9);++invalidates;visible=false;if(reenter)reenter();}};
struct PinnedPrivatePage{
 Factory weak_;std::optional<Resize>split_resize_=Resize{};Tabs tabs;Tabs*tabs_=&tabs;UI ui;UI*split_resize_ui_=&ui;
 struct Key{int window=1;}key_;void*split_resize_context_=nullptr;double sizing=.5;int restores=0,publishes=0;std::function<void()>on_restore;
 void RestoreSplitResize(const Resize&saved){assert(saved.ticket==7);assert(!split_resize_);++restores; //SetSizing(.5) is a no-op: no layout callback.
  if(on_restore)on_restore();}
 void PublishSplitResize(){assert(!split_resize_);assert(weak_.alive);++publishes;ui.visible=true;}
ACTUAL
};
int main(){
 PinnedPrivatePage idle;idle.CancelSplitResize(9,true);assert(!idle.split_resize_&&idle.ui.visible&&idle.restores==1&&idle.publishes==1);
 assert(idle.sizing==.5&&idle.tabs.saves==0&&idle.tabs.cancels==1&&idle.tabs.canceled==7);
 idle.CancelSplitResize(9,true);assert(idle.publishes==1&&idle.ui.invalidates==1);
 PinnedPrivatePage wrong;wrong.CancelSplitResize(10,true);assert(wrong.split_resize_&&wrong.ui.invalidates==0&&wrong.publishes==0);
 PinnedPrivatePage retire;retire.ui.reenter=[&]{retire.weak_.alive=false;};retire.CancelSplitResize(9,true);assert(retire.restores==0&&retire.publishes==0);
 PinnedPrivatePage newer;newer.ui.reenter=[&]{newer.split_resize_=Resize{8,10};};newer.CancelSplitResize(9,true);
 assert(newer.split_resize_->ticket==8&&newer.split_resize_->serial==10&&newer.restores==0&&newer.publishes==0&&newer.tabs.canceled==7);
 PinnedPrivatePage restore_newer;restore_newer.on_restore=[&]{restore_newer.split_resize_=Resize{8,10};};restore_newer.CancelSplitResize(9,true);
 assert(restore_newer.restores==1&&restore_newer.publishes==0&&restore_newer.split_resize_->serial==10);
 PinnedPrivatePage restore_retire;restore_retire.on_restore=[&]{restore_retire.weak_.alive=false;};restore_retire.CancelSplitResize(9,true);assert(restore_retire.publishes==0);
 PinnedPrivatePage teardown;teardown.CancelSplitResize(9,false);assert(!teardown.split_resize_&&teardown.restores==0&&teardown.publishes==0&&teardown.tabs.saves==0);
}
""".replace("ACTUAL", actual)
        PEER.BASE.LinksSettingsTests.compile_run(self, source)

    def test_actual_pending_intent_keeps_revision_documents_and_exact_cancel(self):
        native = (ROOT / "platforms/windows/chromium/pinned_private_tab_pages.h").read_text()
        methods = "\n".join(
            PEER.method(native, marker)
            for marker in (
                "  bool PrepareResizeSplit(",
                "  bool ResizeSplit(",
                "  void CancelResizeSplit(",
            )
        )
        source = r"""
#include <algorithm>
#include <cassert>
#include <cstdint>
#include <optional>
#include <ranges>
#include <vector>
struct SplitSizing{double primary=.5;};
struct UUID{int value=1;bool operator==(const UUID&)const=default;};
namespace base{using Uuid=UUID;}
struct PrivateSplitRequest{std::optional<SplitSizing>sizing;UUID selected;uint64_t revision=3;};
struct Saved{uint64_t serial=7;PrivateSplitRequest request;std::vector<bool>pages{true,true};};
struct Lease{bool*alive;explicit operator bool()const{return *alive;}};
struct Factory{bool alive=true;Lease GetWeakPtr(){return {&alive};}};
struct SplitCallback{bool present=true,accepted=true;uint64_t revision=3;Factory*factory=nullptr;bool retire=false;int calls=0;
 explicit operator bool()const{return present;}
 bool Run(PrivateSplitRequest&request,bool commit){assert(!commit);++calls;request.revision=revision;if(retire)factory->alive=false;return accepted;}};
struct Owner{Factory weak_;struct Callbacks{mutable SplitCallback split;}callbacks_;
 std::optional<Saved>split_intent_=Saved{};std::optional<UUID>selected_=UUID{};bool eligible=true;
 Owner(){callbacks_.split.factory=&weak_;split_intent_->request.sizing=SplitSizing{};}
 bool CanInteractWithCommand()const{return eligible;}bool CloseTargetMatches(bool valid)const{return valid;}
ACTUAL
};
int main(){Owner o;PrivateSplitRequest read;read.sizing=SplitSizing{};assert(o.PrepareResizeSplit(read)&&read.revision==3&&o.callbacks_.split.calls==1);
 assert(o.ResizeSplit(7,{.6})&&o.split_intent_->request.sizing->primary==.6);
 o.CancelResizeSplit(8);assert(o.split_intent_);o.CancelResizeSplit(7);assert(!o.split_intent_);
 for(int reason=0;reason<8;++reason){Owner x;if(reason==0)x.eligible=false;if(reason==1)x.selected_=UUID{2};if(reason==2)x.split_intent_->pages[1]=false;if(reason==3)x.callbacks_.split.revision=4;if(reason==4)x.callbacks_.split.accepted=false;if(reason==5)x.callbacks_.split.retire=true;if(reason==6)x.split_intent_->request.sizing.reset();if(reason==7)x.split_intent_->serial=8;
 assert(!x.ResizeSplit(7,{.7}));if(x.split_intent_->request.sizing)assert(x.split_intent_->request.sizing->primary==.5);}
 Owner absent;absent.callbacks_.split.present=false;assert(!absent.PrepareResizeSplit(read));assert(absent.callbacks_.split.calls==0);
 Owner unchanged;unchanged.split_intent_->request.sizing.reset();unchanged.CancelResizeSplit(7);assert(unchanged.split_intent_); //Old nonsizing intent untouched.
}
""".replace("ACTUAL", methods)
        PEER.BASE.LinksSettingsTests.compile_run(self, source)

    def test_actual_owner_message_gate_cancels_and_retains_genuine_release(self):
        source = (ROOT / "platforms/windows/chromium/pinned_private_split_resize.h").read_text()
        actual = PEER.method(source, "inline bool PinnedPrivatePage::ObserveSplitResize(").replace(
            "inline bool PinnedPrivatePage::", "bool "
        )
        peer = r"""
#include <cassert>
#include <cstdint>
#include <optional>
using HWND=int;constexpr int GA_ROOTOWNER=3,VK_ESCAPE=27,WA_INACTIVE=0;
constexpr int WM_KEYDOWN=1,WM_ACTIVATE=2,WM_CANCELMODE=3,WM_SIZE=4,WM_DPICHANGED=5,WM_CAPTURECHANGED=6;
int LOWORD(int value){return value&65535;}bool IsChild(HWND owner,HWND child){return owner==1&&child==2;}HWND GetAncestor(HWND h,int){return h==3?1:h;}HWND GetCapture(){return 0;}
struct MSG{HWND hwnd=1;int message=0,wParam=0;};
struct Lease{bool*alive;explicit operator bool()const{return *alive;}};struct Factory{bool alive=true;Lease GetWeakPtr(){return {&alive};}};
struct PinnedPrivatePage{Factory weak_;struct Key{HWND window=1;}key_;struct Resize{uint64_t serial=9;};std::optional<Resize>split_resize_=Resize{};
 bool current=true,held=true,released=false,retire=false;int cancels=0;bool CurrentSplitResize(){return current;}
 void CancelSplitResize(uint64_t serial=0){assert(!serial||serial==9);split_resize_.reset();++cancels;}
 bool OwnsSplitResizeCapture(uint64_t,HWND,bool release){if(retire)weak_.alive=false;return release?released:held;}
ACTUAL
};
int main(){PinnedPrivatePage live;assert(!live.ObserveSplitResize({1,WM_CAPTURECHANGED,0})&&live.cancels==0);
 PinnedPrivatePage release;release.held=false;release.released=true;assert(!release.ObserveSplitResize({3,WM_CAPTURECHANGED,0})&&release.cancels==0);
 PinnedPrivatePage lost;lost.held=false;lost.ObserveSplitResize({2,WM_CAPTURECHANGED,0});assert(lost.cancels==1);
 PinnedPrivatePage escape;assert(escape.ObserveSplitResize({1,WM_KEYDOWN,VK_ESCAPE})&&escape.cancels==1);assert(!escape.ObserveSplitResize({1,WM_KEYDOWN,VK_ESCAPE}));
 for(int event:{WM_ACTIVATE,WM_CANCELMODE,WM_SIZE,WM_DPICHANGED}){PinnedPrivatePage p;p.ObserveSplitResize({1,event,0});assert(p.cancels==1);}
 PinnedPrivatePage stale;stale.current=false;stale.ObserveSplitResize({1,0,0});assert(stale.cancels==1);
 PinnedPrivatePage foreign;foreign.ObserveSplitResize({8,WM_KEYDOWN,VK_ESCAPE});assert(foreign.cancels==0);
 PinnedPrivatePage retired;retired.retire=true;retired.held=false;retired.ObserveSplitResize({1,WM_CAPTURECHANGED,0});assert(retired.cancels==0);
}
""".replace("ACTUAL", actual)
        PEER.BASE.LinksSettingsTests.compile_run(self, peer)


if __name__ == "__main__":
    unittest.main()

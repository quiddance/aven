"""Actual ticket/current-preview methods with controlled release-proof callbacks.

No routed WinUI event, real capture, compositor, final point or Native commit is
created. The old-method control reproduces the narrow source counterexample.
"""

import importlib.util
import json
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
SPEC = importlib.util.spec_from_file_location("handoff_peers", Path(__file__).with_name("glance_links_test.py"))
PEER = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PEER)


class SplitReleaseHandoffTests(unittest.TestCase):
    def test_actual_ui_release_proof_revalidates_ticket_and_owner(self):
        source = (ROOT / "platforms/windows/chromium/window.cc").read_text()
        packet = json.loads(
            (ROOT / ".local/windows-split-resize/release-handoff/source-operations-final.json").read_text()
        )
        ticket = PEER.method(source, "bool PinnedSplitDragTicketCurrent(")
        current = PEER.method(source, "bool CurrentPinnedSplitDragPreview(")
        actual = "\n".join(
            PEER.method(source, marker)
            for marker in (
                "bool OwnsPinnedSplitDragPreview(",
                "bool PinnedSplitDragPageCurrent(",
            )
        )
        old = packet["operations"][0]["before"].replace(
            "PinnedSplitDragTicketCurrent(", "OldPinnedSplitDragTicketCurrent(", 1
        )
        cpp = (
            r"""
#include <cassert>
#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <utility>
#include <vector>
using HWND=void*;HWND H(int value){return reinterpret_cast<HWND>(intptr_t(value));}
HWND capture=H(23);HWND GetCapture(){return capture;}
bool ui_released=false;uint64_t ui_serial=7;int ui_calls=0;std::function<void()>on_ui;
bool UiCaptured(HWND owner,void*context,uint64_t serial,HWND value,bool released){
 ++ui_calls;assert(owner==H(1)&&context&&value==nullptr&&released);bool result=ui_released&&serial==ui_serial;auto call=on_ui;if(call)call();return result;
}
void Reset(){capture=H(23);ui_released=false;ui_serial=7;ui_calls=0;on_ui={};}
namespace base{
template<class T>struct WeakPtr{T*p=nullptr;std::weak_ptr<int>token;WeakPtr()=default;WeakPtr(T*v):p(v),token(v?v->life:std::shared_ptr<int>{}){}T*get()const{return token.expired()?nullptr:p;}T*operator->()const{return get();}explicit operator bool()const{return get();}};
template<class T>struct Factory{T*p;WeakPtr<T>GetWeakPtr(){return {p};}};
}
struct NativeView{std::shared_ptr<int>life=std::make_shared<int>(0);};
struct Frame{int document=1;};struct Document{Frame*frame;int serial;Frame*AsRenderFrameHostIfValid()const{return frame&&frame->document==serial?frame:nullptr;}};
struct HostView{NativeView native;NativeView*GetNativeView(){return &native;}};
struct Page{std::shared_ptr<int>life=std::make_shared<int>(0);Frame frame;HostView view;void*owner=nullptr;std::string profile="personal";bool destroyed=false,crashed=false,accessible=true;
 HostView*GetRenderWidgetHostView(){return &view;}void*GetDelegate(){return owner;}bool IsBeingDestroyed(){return destroyed;}bool IsCrashed(){return crashed;}Frame*GetPrimaryMainFrame(){return &frame;}};
struct Web{Page*page=nullptr;Page*web_contents(){return page;}};
struct Widget{std::shared_ptr<int>life=std::make_shared<int>(0);bool closed=false;bool IsClosed(){return closed;}};
struct Rect{int value=1;bool operator==(const Rect&)const=default;};struct Board{Rect GetLocalBounds(){return {};}};
struct PinnedSplitDragPreview{uint64_t serial=7,row_ticket=17;std::string ui_id="row",tab="tab",profile="personal";HWND capture=H(23);std::optional<size_t>pane=0;Web*source=nullptr;Web*web=nullptr;base::WeakPtr<Widget>renderer;base::WeakPtr<Page>page;Document document{nullptr,0};base::WeakPtr<NativeView>native_view;bool source_detached=true,busy=false,restoring=false;std::unique_ptr<Widget>widget=std::make_unique<Widget>();};
struct Intent{std::string target="tab";bool revision_valid=true;};struct Drop{uint64_t serial=7,ticket=11,row_ticket=17;std::string ui_id="row";Rect bounds;Intent intent;bool released=false;};
struct WindowsWindow{
 std::shared_ptr<int>life=std::make_shared<int>(0);base::Factory<WindowsWindow>weak_factory_{this};HWND host_=H(1);
 struct Api{bool(*captured)(HWND,void*,uint64_t,HWND,bool)=UiCaptured;}api;Api*pinned_split_drop_api_=&api;bool pinned_split_drop_bound_=true;
 Board board;Board*board_=&board;std::unique_ptr<Widget>renderer_=std::make_unique<Widget>();Web source,preview,foreign;struct Pane{Web*web;};std::vector<Pane>panes_{{&source}};
 std::shared_ptr<PinnedSplitDragPreview>pinned_split_preview_;std::optional<Drop>pinned_split_drop_{std::in_place};bool present=true;
 void*PinnedSettingsContext(){return this;}const std::string*ProfileID(Page*p)const{return &p->profile;}
 bool IsWorkspacePageAccessible(Page*p)const{return p->accessible;}bool CanPresentPinnedSplit()const{return present;}
 bool ValidateRegularSplitDrop(const Intent&i)const{return i.revision_valid;}
 std::shared_ptr<PinnedSplitDragPreview>Make(Page&page){page.owner=this;preview.page=&page;auto saved=std::make_shared<PinnedSplitDragPreview>();saved->source=&source;saved->web=&preview;saved->renderer=renderer_.get();saved->page=&page;saved->document={&page.frame,1};saved->native_view=&page.view.native;pinned_split_preview_=saved;return saved;}
ACTUAL
TICKET
CURRENT
OLD
};
int main(){
 // RED old/GREEN new: routed UI release, final Native release still pending.
 {Reset();Page page;WindowsWindow owner;auto saved=owner.Make(page);capture=nullptr;ui_released=true;
  assert(!owner.OldPinnedSplitDragTicketCurrent(saved,11));assert(owner.PinnedSplitDragTicketCurrent(saved,11)&&ui_calls==1);assert(!owner.pinned_split_drop_->released);assert(owner.CurrentPinnedSplitDragPreview());}
 // Zero capture alone and genuine capture loss are never authoritative.
 {Reset();Page page;WindowsWindow owner;auto saved=owner.Make(page);capture=nullptr;assert(!owner.PinnedSplitDragTicketCurrent(saved,11)&&ui_calls==1);}
 {Reset();Page page;WindowsWindow owner;auto saved=owner.Make(page);capture=H(99);ui_released=true;assert(!owner.PinnedSplitDragTicketCurrent(saved,11)&&ui_calls==0);}
 // Preserve original held, Native-released and logical-zero paths without querying UI.
 for(int path=0;path<3;++path){Reset();Page page;WindowsWindow owner;auto saved=owner.Make(page);if(path==1){capture=nullptr;owner.pinned_split_drop_->released=true;}if(path==2){capture=nullptr;saved->capture=nullptr;}assert(owner.OldPinnedSplitDragTicketCurrent(saved,11)&&owner.PinnedSplitDragTicketCurrent(saved,11)&&ui_calls==0);}
 {Reset();Page page;WindowsWindow owner;auto saved=owner.Make(page);capture=nullptr;ui_released=true;ui_serial=8;assert(!owner.PinnedSplitDragTicketCurrent(saved,11));}
 {Reset();Page page;WindowsWindow owner;auto saved=owner.Make(page);capture=nullptr;ui_released=true;++saved->serial;assert(!owner.PinnedSplitDragTicketCurrent(saved,11)&&ui_calls==0);}
 // Every original predicate is evaluated against state after the reentrant callback.
 for(int changed=0;changed<13;++changed){Reset();Page page,other;WindowsWindow owner;auto saved=owner.Make(page);capture=nullptr;ui_released=true;
  on_ui=[&]{switch(changed){
   case 0:++owner.pinned_split_drop_->ticket;break;
   case 1:++owner.pinned_split_drop_->serial;break;
   case 2:++owner.pinned_split_drop_->row_ticket;break;
   case 3:owner.pinned_split_drop_->ui_id="replacement";break;
   case 4:owner.pinned_split_drop_->intent.target="replacement";break;
   case 5:owner.pinned_split_drop_->bounds.value=2;break;
   case 6:owner.source.page=&other;break;
   case 7:++page.frame.document;break;
   case 8:page.profile="work";break;
   case 9:page.accessible=false;break;
   case 10:owner.present=false;break;
   case 11:owner.pinned_split_drop_->intent.revision_valid=false;break;
   case 12:capture=H(99);break;
  }};assert(!owner.PinnedSplitDragTicketCurrent(saved,11)&&ui_calls==1);
 }
 {Reset();Page page;WindowsWindow owner;auto saved=owner.Make(page);capture=nullptr;ui_released=true;on_ui=[&]{owner.pinned_split_preview_=std::make_shared<PinnedSplitDragPreview>();};assert(!owner.PinnedSplitDragTicketCurrent(saved,11));}
 {Reset();Page page;WindowsWindow owner;auto saved=owner.Make(page);capture=nullptr;ui_released=true;on_ui=[&]{saved->source=&owner.foreign;};assert(!owner.PinnedSplitDragTicketCurrent(saved,11));}
 {Reset();Page page;auto owner=std::make_unique<WindowsWindow>();auto saved=owner->Make(page);capture=nullptr;ui_released=true;on_ui=[&]{owner.reset();};assert(!owner->PinnedSplitDragTicketCurrent(saved,11)&&!owner);}
 {Reset();Page page;auto owner=std::make_unique<WindowsWindow>();auto saved=owner->Make(page);capture=nullptr;ui_released=true;on_ui=[&]{owner.reset();};assert(!owner->CurrentPinnedSplitDragPreview()&&!owner);}
}
""".replace("ACTUAL", actual)
            .replace("TICKET", ticket)
            .replace("CURRENT", current)
            .replace("OLD", old)
        )
        PEER.BASE.LinksSettingsTests.compile_run(self, cpp)


if __name__ == "__main__":
    unittest.main()

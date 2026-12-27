"""Actual split button construction and grip Click handler against controlled peers."""

import importlib.util
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
SPEC = importlib.util.spec_from_file_location("grip_menu_peers", Path(__file__).with_name("glance_links_test.py"))
PEER = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PEER)


class SplitGripMenuTests(unittest.TestCase):
    def test_actual_captured_click_defers_same_menu_and_rejects_retired_subjects(self):
        source = (ROOT / "platforms/windows/WinUI/SplitBoard.h").read_text()
        start = source.index("    const auto button = ")
        construction = source[start : source.index("    strip_.Child(controls_);", start)]
        start = source.index("    grip_.Click(")
        binding = source[start : source.index("    strip_.KeyDown(", start)]
        self.assertEqual(binding.count("DeferCapturedGripMenu();"), 1)
        actual = PEER.method(source, "  void DeferCapturedGripMenu()")
        cancel = PEER.method(source, "  void CancelGrip()")
        pending_cancel = PEER.method(source, "  void QueueUnreleasedGripCancellation()")
        owns_capture = PEER.method(source, "  bool OwnsDropCapture(")
        has_capture = PEER.method(source, "  bool HasGripCapture()")
        capture_start = source.index("grip_.AddHandler(UIElement::PointerCaptureLostEvent()")
        first, last = PEER.braces(source, capture_start)
        lost = source[first:last]
        canceled_start = source.index("UIElement::PointerCanceledEvent()")
        first, last = PEER.braces(source, canceled_start)
        canceled = source[first:last]
        release_start = source.index("UIElement::PointerReleasedEvent()")
        ordinary = PEER.method(source[release_start:], "          if (!grip_drag_->started)")
        harness = (
            r"""
#include <algorithm>
#include <cassert>
#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <utility>
#include <vector>
using HWND=int;HWND capture=7;HWND GetCapture(){return capture;}
enum class Visibility {Visible,Collapsed};
struct Button;
struct MenuState {int opens=0,available=0;};
struct Flyout {
 std::shared_ptr<MenuState> p;
 Flyout()=default;Flyout(std::nullptr_t){}explicit Flyout(std::shared_ptr<MenuState> v):p(v){}
 explicit operator bool()const{return bool(p);}bool operator==(const Flyout&)const=default;
 void ShowAt(const Button&)const{++p->opens;if(!GetCapture())++p->available;}
};
struct Pointer {unsigned id;unsigned PointerId()const{return id;}};
struct Captures {
 const std::vector<Pointer>& items;
 bool present;
 explicit operator bool()const{return present;}
 auto begin()const{assert(present);return items.begin();}
 auto end()const{assert(present);return items.end();}
};
struct ButtonState {
 ::Flyout menu{std::make_shared<MenuState>()};int root=3,releases=0;bool enabled=true;
 ::Visibility visibility=::Visibility::Visible;
 std::function<void(std::nullptr_t,std::nullptr_t)>click;
 std::function<void(bool)>assign;
 std::vector<Pointer> captures;bool list_present=true;
 bool interaction_focus=true;
 std::wstring label;
};
struct Button {
 std::shared_ptr<ButtonState>p=std::make_shared<ButtonState>();
 bool operator==(const Button&)const=default;
 auto Flyout()const{return p->menu;}
 void Flyout(::Flyout value)const{p->menu=value;auto hook=p->assign;if(hook)hook(bool(value));}
 bool IsEnabled()const{return p->enabled;}auto Visibility()const{return p->visibility;}int XamlRoot()const{return p->root;}
 template<class F>void Click(F f)const{p->click=f;}
 void AllowFocusOnInteraction(bool value)const{p->interaction_focus=value;}
 void MinWidth(double)const{} void MinHeight(double)const{}
 void Width(double)const{} void Height(double)const{} void Padding(std::initializer_list<int>)const{}
 void CornerRadius(int)const{} void Content(int)const{}
 Captures PointerCaptures()const{return {p->captures,p->list_present};}
 void ReleasePointerCaptures()const{++p->releases;p->captures.clear();}
 void Handler()const{auto callback=p->click;if(callback)callback(nullptr,nullptr);}
 // This ordering is a controlled public-source example, not the packaged runtime's implementation.
 void AutomaticClick()const{Handler();if(auto menu=Flyout())menu.ShowAt(*this);}
};
struct SidebarStyle {
 Button MakeButton(const wchar_t* label, bool header)const{assert(header);Button b;b.p->label=label;return b;}
};
struct Controls {Controls Children()const{return {};}void Append(const Button&)const{}};
int Radius(int value){return value;}
int NamedGlyph(const wchar_t*,int,bool){return 0;}
struct QueueState {bool accept=true;std::function<void()>hook;std::vector<std::function<void()>>work;};
struct Queue {
 std::shared_ptr<QueueState>p;explicit operator bool()const{return bool(p);}
 bool TryEnqueue(std::function<void()>f)const{auto hook=p->hook;if(hook)hook();if(!p->accept)return false;p->work.push_back(std::move(f));return true;}
};
struct Strip {Queue queue{std::make_shared<QueueState>()};bool visible=true;
 bool IsHitTestVisible()const{return visible;}Queue DispatcherQueue()const{return queue;}
};
struct Popup {bool open=true;explicit operator bool()const{return true;}bool IsOpen()const{return open;}};
struct Board {
 struct Pane {std::string id;};struct Drag {bool started=false,released=false,handoff=false,delegated=false;uint64_t serial=9;unsigned pointer=7;};
 Button grip_,detach_,close_;Controls controls_;Strip strip_;Popup popup_;int root_=3;HWND owner_=2;
 std::vector<Pane>panes_{{"page"}};std::string pane_="page";bool menu_open_=false;
 std::optional<Drag>grip_drag_{std::in_place};uint64_t grip_serial_=9;
 struct {std::function<bool()>can_commit=[] {return true;};}actions_;
 struct {std::function<void()>cancel;}grip_actions_;
 struct {std::function<void(uint64_t)>cancel;}drop_;
 int hides=0,drop_cancels=0,delegated_cancels=0;
 std::shared_ptr<int>lifetime_=std::make_shared<int>(0);
 Board(){grip_actions_.cancel=[this]{++delegated_cancels;};drop_.cancel=[this](uint64_t){++drop_cancels;};}
 bool Dragging()const{return grip_drag_&&grip_drag_->started;}bool GestureActive()const{return grip_drag_.has_value();}
 void Hide(){++hides;CancelGrip();pane_.clear();menu_open_=false;grip_.Flyout(nullptr);}
 void BuildButtons(const SidebarStyle& style){
"""
            + construction
            + "\n}\nvoid Canceled()"
            + canceled
            + "\nvoid Bind(){\n"
            + binding
            + "\n}\n"
            + actual
            + "\n"
            + cancel
            + "\n"
            + pending_cancel
            + "\n"
            + owns_capture
            + "\n"
            + has_capture
            + "\nvoid CaptureLost()"
            + lost
            + "\nvoid OrdinaryRelease(){if(!grip_drag_)return;"
            + ordinary
            + "}\n"
            + r"""
};
void Run(const std::shared_ptr<QueueState>&queue){auto work=std::exchange(queue->work,{});for(auto&f:work)f();}
struct Fixture {
 std::unique_ptr<Board> board=std::make_unique<Board>();Button button=board->grip_;
 std::shared_ptr<MenuState>menu=button.Flyout().p;std::shared_ptr<QueueState>queue=board->strip_.queue.p;
 Fixture(){capture=7;board->BuildButtons(SidebarStyle{});button=board->grip_;menu=button.Flyout().p;board->Bind();}
 void Released(){board->grip_drag_.reset();capture=0;}
};
int main(){
 {Fixture f;assert(f.board->grip_.p->label==L"Split layout and pane actions");
  assert(f.board->detach_.p->label==L"Unsplit Tile"&&f.board->close_.p->label==L"Close Tile");
  for(auto b:{f.board->grip_,f.board->detach_,f.board->close_})assert(!b.p->interaction_focus&&b.IsEnabled());}
 {Fixture f;capture=0;auto& board=*f.board;board.grip_drag_->started=true;
  assert(!board.OwnsDropCapture(9,0,false));
  f.button.p->list_present=false;assert(!board.OwnsDropCapture(9,0,false));
  f.button.p->list_present=true;
  f.button.p->captures={{8}};assert(!board.OwnsDropCapture(9,0,false));
  f.button.p->captures={{7}};assert(board.OwnsDropCapture(9,0,false));
  assert(!board.OwnsDropCapture(8,0,false)&&!board.OwnsDropCapture(9,0,true));
  capture=33;assert(!board.OwnsDropCapture(9,0,false)&&board.OwnsDropCapture(9,33,false));
  board.grip_drag_->released=true;assert(!board.OwnsDropCapture(9,33,false));}
 // The existing automatic path can query while capture is still held; no provider-version claim.
 {Button old;auto menu=old.Flyout().p;capture=7;old.AutomaticClick();assert(menu->opens==1&&menu->available==0);}
 {Fixture f;f.button.AutomaticClick();assert(!f.button.Flyout()&&f.menu->opens==0&&f.queue->work.size()==1);
  f.Released();Run(f.queue);assert(f.button.Flyout().p==f.menu&&f.menu->opens==1&&f.menu->available==1);}
 // The actual ordinary Click retires capture before OR after the instance Released handler.
 for(bool lost_first:{false,true}){Fixture f;f.button.Handler();assert(f.board->grip_drag_->released);
  if(lost_first)f.board->CaptureLost();f.board->OrdinaryRelease();if(!lost_first)f.board->CaptureLost();
  assert(f.board->pane_=="page"&&!f.board->GestureActive());capture=0;Run(f.queue);assert(f.menu->opens==1);}
 // Capture-free keyboard/Invoke keeps its native associated Flyout path and queues nothing.
 {Fixture f;capture=0;f.board->grip_drag_.reset();f.button.AutomaticClick();assert(f.menu->opens==1&&f.menu->available==1&&f.queue->work.empty());}
 // Observed own trace order: armed Click, Opening, CaptureLost before the instance Released handler.
 // Only actual Aven handler/cancel logic is tested; this does not model all packaged WinUI orders.
 {Fixture f;capture=0;f.button.AutomaticClick();f.board->menu_open_=true;
  assert(f.menu->opens==1&&f.menu->available==1&&f.board->GestureActive()&&!f.board->grip_drag_->started);
  f.board->CaptureLost();assert(!f.board->GestureActive()&&f.board->pane_=="page"&&f.board->menu_open_);
  assert(f.board->hides==0&&f.button.Flyout().p==f.menu&&f.button.p->releases==1);
  assert(f.board->drop_cancels==0&&f.board->delegated_cancels==0);f.board->OrdinaryRelease();
  assert(f.board->pane_=="page"&&f.board->menu_open_&&f.button.Flyout().p==f.menu);}
 // A started drag still hides and sends its existing cancellation; transferred/released authority is untouched.
 {Fixture f;f.board->grip_drag_->started=true;f.board->CaptureLost();
  assert(f.board->GestureActive()&&f.board->hides==0);Run(f.queue);
  assert(f.board->hides==1&&f.board->pane_.empty()&&!f.board->GestureActive());
  assert(f.board->drop_cancels==1&&f.button.p->releases==1&&!f.button.Flyout());}
 for(int retained=0;retained<3;++retained){Fixture f;f.board->grip_drag_->started=true;
  if(retained==0)f.board->grip_drag_->released=true;if(retained==1)f.board->grip_drag_->handoff=true;
  if(retained==2)f.board->grip_drag_->delegated=true;f.board->CaptureLost();
  assert(f.board->GestureActive()&&f.board->pane_=="page"&&f.board->hides==0);
  assert(f.button.p->releases==0&&f.board->drop_cancels==0&&f.board->delegated_cancels==0);}
 // Old-popup cancellation must not retire capture already transferred to the Sidebar.
 for(int retained=0;retained<3;++retained){Fixture f;f.board->grip_drag_->started=true;
  if(retained==0)f.board->grip_drag_->released=true;if(retained==1)f.board->grip_drag_->handoff=true;
  if(retained==2)f.board->grip_drag_->delegated=true;f.board->Canceled();
  assert(f.board->GestureActive()&&f.board->hides==0&&f.board->drop_cancels==0&&f.board->delegated_cancels==0);}
 {Fixture f;f.board->grip_drag_->started=true;f.board->Canceled();
  assert(!f.board->GestureActive()&&f.board->hides==1&&f.board->drop_cancels==1);}
 // WinUI can report CaptureLost before the matching physical PointerReleased.
 {Fixture f;f.board->grip_drag_->started=true;f.board->CaptureLost();
  assert(f.board->GestureActive());f.board->grip_drag_->released=true;
  Run(f.queue);assert(f.board->GestureActive()&&f.board->drop_cancels==0);}
 // A stale cancellation cannot cancel a replacement gesture or a new capture owner.
 for(int changed=0;changed<3;++changed){Fixture f;f.board->grip_drag_->started=true;f.board->CaptureLost();
  if(changed==0)++f.board->grip_drag_->serial;if(changed==1)f.board->grip_drag_->delegated=true;
  if(changed==2)f.button.p->captures={{7}};
  Run(f.queue);assert(f.board->GestureActive()&&f.board->hides==0);}
 {Fixture f;f.board->grip_drag_->started=true;f.button.Flyout(nullptr);f.button.AutomaticClick();assert(f.queue->work.empty()&&f.menu->opens==0);}
 // Invalid preflight must not detach an existing menu.
 for(int invalid=0;invalid<5;++invalid){Fixture f;
  if(invalid==0)f.board->menu_open_=true;if(invalid==1)f.button.p->root=4;
  if(invalid==2)f.board->popup_.open=false;if(invalid==3)f.button.p->enabled=false;
  if(invalid==4)f.board->panes_.clear();f.button.Handler();assert(f.button.Flyout().p==f.menu&&f.queue->work.empty());}
 // Changed identity refuses restoration; a stale serial alone refuses opening.
 for(int changed=0;changed<10;++changed){Fixture f;f.button.Handler();f.Released();
  if(changed==0)f.board->pane_="new";if(changed==1)++f.board->owner_;
  if(changed==2)++f.board->root_;if(changed==3)f.board->grip_=Button{};
  if(changed==4)++f.board->grip_serial_;if(changed==5)f.button.Flyout(Flyout{std::make_shared<MenuState>()});
  if(changed==6)f.board->popup_.open=false;if(changed==7)f.board->panes_.clear();
  if(changed==8)f.board->grip_drag_=Board::Drag{true};if(changed==9)f.board.reset();
  Run(f.queue);assert(f.menu->opens==0);if(changed==5)assert(f.button.Flyout().p!=f.menu);}
 // A queued callback never polls or opens while capture/gesture remains active.
 {Fixture f;int queries=0;f.board->actions_.can_commit=[&]{++queries;return true;};f.button.Handler();Run(f.queue);
  assert(f.button.Flyout().p==f.menu&&f.menu->opens==0&&queries==0);}
 {Fixture f;f.button.Handler();f.Released();capture=99;Run(f.queue);assert(f.menu->opens==0);}
 // Restoration belongs to the same menu subject; opening additionally belongs to the old serial.
 {Fixture f;f.button.Handler();++f.board->grip_serial_;f.board->grip_drag_=Board::Drag{};
  Run(f.queue);assert(f.button.Flyout().p==f.menu&&f.menu->opens==0);
  f.button.Handler();f.board->CaptureLost();f.board->OrdinaryRelease();capture=0;Run(f.queue);assert(f.menu->opens==1);}
 for(bool lost_first:{false,true}){Fixture f;f.button.Handler();++f.board->grip_serial_;f.board->grip_drag_=Board::Drag{};
  f.button.Handler();assert(f.board->grip_drag_->released);
  if(lost_first)f.board->CaptureLost();f.board->OrdinaryRelease();if(!lost_first)f.board->CaptureLost();
  capture=0;Run(f.queue);assert(f.board->pane_=="page"&&f.button.Flyout().p==f.menu&&f.menu->opens==0);
  f.button.AutomaticClick();assert(f.menu->opens==1);}
 {Fixture f;f.button.Flyout(nullptr);f.button.p->root=4;f.button.Handler();assert(!f.board->grip_drag_->released);
  f.board->CaptureLost();assert(!f.board->GestureActive()&&f.board->pane_=="page"&&f.menu->opens==0);}
 {Fixture f;f.button.Handler();++f.board->grip_serial_;f.board->grip_drag_=Board::Drag{true};
  Run(f.queue);assert(!f.button.Flyout()&&f.menu->opens==0);f.board->CaptureLost();Run(f.queue);assert(f.board->pane_.empty());}
 {Fixture f;f.button.Handler();f.Released();f.board->actions_.can_commit=[] {return false;};Run(f.queue);assert(f.menu->opens==0&&f.button.Flyout().p==f.menu);}
 // Both external callbacks may retire or replace the owner. ASan exercises the actual method tail.
 {Fixture f;f.button.Handler();f.Released();f.button.p->assign=[&](bool restored){if(restored)f.board.reset();};Run(f.queue);assert(!f.board&&f.menu->opens==0);}
 {Fixture f;f.button.Handler();f.Released();f.board->actions_.can_commit=[&]{f.board.reset();return true;};Run(f.queue);assert(!f.board&&f.menu->opens==0);}
 {Fixture f;f.button.Handler();f.Released();auto next=std::make_shared<MenuState>();
  f.board->actions_.can_commit=[&]{f.button.Flyout(Flyout{next});return true;};Run(f.queue);assert(f.button.Flyout().p==next&&f.menu->opens==0);}
 {Fixture f;f.button.p->assign=[&](bool restored){if(!restored)f.board.reset();};f.button.Handler();assert(!f.board&&f.queue->work.empty());}
 // Queue failure restores only the original subject; its guarded automatic fallback is unchanged.
 {Fixture f;f.queue->accept=false;f.button.AutomaticClick();assert(f.button.Flyout().p==f.menu&&f.menu->opens==1&&f.menu->available==0);}
 {Fixture f;f.queue->accept=false;auto next=std::make_shared<MenuState>();f.queue->hook=[&]{f.button.Flyout(Flyout{next});};
  f.button.Handler();assert(f.button.Flyout().p==next&&f.menu->opens==0);}
 {Fixture f;f.queue->accept=false;f.queue->hook=[&]{f.board.reset();};f.button.Handler();assert(!f.board&&f.menu->opens==0);}
}
"""
        )
        PEER.GlanceLinksTests.compile_run(self, harness)


if __name__ == "__main__":
    unittest.main()

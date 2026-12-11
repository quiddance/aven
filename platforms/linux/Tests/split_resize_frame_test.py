"""Exercise Linux's actual splitter event methods with bounded compositor peers."""

import importlib.util
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
SPEC = importlib.util.spec_from_file_location("peers", ROOT / "platforms/windows/Tests/glance_links_test.py")
PEER = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PEER)


class SplitResizeFrameTests(unittest.TestCase):
    def test_new_press_rearms_a_cancelled_pane_drag(self):
        source = (ROOT / "platforms/linux/chromium/window.cc").read_text()
        press = PEER.method(source, "bool SidebarTabButton::OnMousePressed(")
        fixture = r"""
#include <cassert>
#include <optional>
namespace ui {struct MouseEvent {bool left=true;bool IsOnlyLeftMouseButton()const{return left;}};}
namespace views {struct MdTextButton {bool OnMousePressed(const ui::MouseEvent&){return true;}};}
struct Owner {bool CanInteractWithReorder(){return true;}};
struct SidebarTabButton:views::MdTextButton {
 Owner owner;Owner*owner_=&owner;bool reorder_available_=true,dragging_=true;
 std::optional<int> pressed_=9;int PositionInSurface(const ui::MouseEvent&){return 42;}
 bool OnMousePressed(const ui::MouseEvent&);
};
ACTUAL
int main(){SidebarTabButton b;assert(b.OnMousePressed({}));assert(!b.dragging_&&b.pressed_==42);}
""".replace("ACTUAL", press)
        PEER.BASE.LinksSettingsTests.compile_run(self, fixture)

    def test_actual_frame_dispatch_release_and_cancellation(self):
        source = (ROOT / "platforms/linux/chromium/window.cc").read_text()
        handle = source[
            source.index("class SplitResizeHandle final") : source.index("BEGIN_METADATA(SplitResizeHandle)")
        ]
        signatures = (
            "void Reset()",
            "void OnAnimationStep(",
            "bool OnMousePressed(",
            "bool OnMouseDragged(",
            "void OnMouseReleased(",
            "void OnMouseCaptureLost()",
            "void ClearPending()",
            "void DispatchMove(",
            "int Position(",
        )
        methods = "\n".join(PEER.method(handle, signature).replace(" override", "") for signature in signatures)
        fixture = r"""
#include <cassert>
#include <functional>
#include <memory>
#include <optional>
#include <utility>
#include <vector>
namespace base { using TimeTicks=int; }
namespace ui {
struct Compositor {};
struct Point {int value; int x()const{return value;} int y()const{return value;}};
struct MouseEvent {int root; int moving_local=999; bool left=true;
 Point root_location()const{return {root};} bool IsOnlyLeftMouseButton()const{return left;}};
}
struct Observation {bool observing=false;void Reset(){observing=false;}bool IsObserving(){return observing;}
 void Observe(ui::Compositor*){observing=true;}};
struct Weak {std::shared_ptr<bool> alive;explicit operator bool()const{return *alive;}};
struct Factory {std::shared_ptr<bool> alive=std::make_shared<bool>(true);Weak GetWeakPtr(){return {alive};}};
struct Change {std::function<bool(int,int)> fn;bool Run(int phase,int value){return fn(phase,value);}};
struct Handle {
 ui::Compositor compositor;bool available=true;Handle*GetWidget(){return this;}
 ui::Compositor*GetCompositor(){return available?&compositor:nullptr;}
 void SchedulePaint(){} void RequestFocus(){}
 bool horizontal_=true;std::optional<int> origin_,pending_translation_,last_translation_;
 Observation compositor_observation_;Factory weak_factory_;std::vector<std::pair<int,int>> calls;
 Change change_{[this](int phase,int value){calls.emplace_back(phase,value);return true;}};
 ACTUAL
 void Begin(){assert(OnMousePressed({100}));calls.clear();}
};
int main(){
 {Handle h;h.Begin();h.OnMouseDragged({130,10});h.OnMouseDragged({160,-40});
  assert(h.calls.empty()&&h.compositor_observation_.observing);h.OnAnimationStep(0);
  assert((h.calls==std::vector<std::pair<int,int>>{{1,60}}));assert(!h.compositor_observation_.observing);
  h.OnMouseDragged({160,500});assert(!h.compositor_observation_.observing);h.OnAnimationStep(0);assert(h.calls.size()==1);
  h.OnMouseDragged({220});h.OnMouseReleased({180});
  assert((h.calls==std::vector<std::pair<int,int>>{{1,60},{1,80},{2,0}}));h.OnAnimationStep(0);assert(h.calls.size()==3);}
 {Handle h;h.Begin();h.OnMouseDragged({150});h.OnMouseCaptureLost();h.OnAnimationStep(0);
  assert((h.calls==std::vector<std::pair<int,int>>{{3,0}}));h.OnMouseReleased({170});assert(h.calls.size()==1);
  h.Begin();h.OnAnimationStep(0);assert(h.calls.empty());h.OnMouseDragged({120});h.OnAnimationStep(0);assert(h.calls.back().second==20);}
 {Handle h;h.Begin();h.OnMouseDragged({150});h.Reset();h.OnAnimationStep(0);h.OnMouseReleased({150});assert(h.calls.empty());}
 {Handle h;h.available=false;h.Begin();h.OnMouseDragged({140});assert(h.calls.back()==std::make_pair(1,40));}
 {Handle h;h.Begin();h.change_.fn=[&](int phase,int value){h.calls.emplace_back(phase,value);return false;};
  h.OnMouseReleased({170});assert(h.calls.size()==1&&!h.origin_&&!h.compositor_observation_.observing);}
 {Handle h;h.Begin();h.change_.fn=[&](int phase,int value){h.calls.emplace_back(phase,value);*h.weak_factory_.alive=false;return true;};
  h.OnMouseReleased({170});assert(h.calls.size()==1);}
 {Handle h;h.Begin();h.OnMouseDragged({150});h.OnMouseDragged({100});assert(!h.compositor_observation_.observing);
  h.OnAnimationStep(0);assert(h.calls.empty());}
}
""".replace("ACTUAL", methods)
        PEER.BASE.LinksSettingsTests.compile_run(self, fixture)


if __name__ == "__main__":
    unittest.main()

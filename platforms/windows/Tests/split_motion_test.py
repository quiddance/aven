"""Exercise actual split range updates and drag-handle callbacks with controlled peers."""

import importlib.util
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
SPEC = importlib.util.spec_from_file_location("motion_peers", Path(__file__).with_name("glance_links_test.py"))
PEER = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PEER)


class SplitMotionTests(unittest.TestCase):
    def test_actual_sync_preserves_ranges_without_resetting_unchanged_limits(self):
        source = (ROOT / "platforms/windows/WinUI/SplitResizeControls.h").read_text()
        method = PEER.method(source, "  void Sync(")
        fixture = r"""
#include <algorithm>
#include <cassert>
#include <memory>
struct Slider {
 double min=0,max=100,value=0; int limits=0,values=0;
 double Minimum(){return min;} double Maximum(){return max;} double Value(){return value;}
 void Minimum(double x){++limits;min=x;if(max<min)max=min;value=std::clamp(value,min,max);}
 void Maximum(double x){++limits;max=x;if(min>max)min=max;value=std::clamp(value,min,max);}
 void Value(double x){++values;value=std::clamp(x,min,max);}
 void Width(double){} void Height(double){}
};
struct Popup{void HorizontalOffset(double){}void VerticalOffset(double){}};
struct Display{double minimum=.2,maximum=.8,value=.5;struct{int left=0,top=0,right=6,bottom=100;}frame{};};
struct Handle{Display display;Slider input;Popup popup;bool setting=false;};
struct Controls{int dpi_=144;void Paint(const std::shared_ptr<Handle>&){}
ACTUAL
};
int main(){
 Controls c;auto h=std::make_shared<Handle>();c.Sync(h);
 assert(h->input.Minimum()==20&&h->input.Maximum()==80&&h->input.Value()==50&&!h->setting);
 const int limits=h->input.limits,values=h->input.values;
 for(int i=0;i<100;++i)c.Sync(h);
 assert(h->input.limits==limits&&h->input.values==values);
 h->display.value=.6;c.Sync(h);assert(h->input.limits==limits&&h->input.Value()==60);
 for(const auto d:{Display{.85,.95,.9},Display{.05,.15,.1},Display{.3,.7,.2},Display{.3,.7,.8}}){
  h->display=d;c.Sync(h);
  assert(h->input.Minimum()==std::min(d.minimum,d.value)*100);
  assert(h->input.Maximum()==std::max(d.maximum,d.value)*100);
  assert(h->input.Value()==d.value*100&&!h->setting);
 }
}
""".replace("ACTUAL", method)
        PEER.BASE.LinksSettingsTests.compile_run(self, fixture)

    def test_actual_drag_callbacks_hide_resize_handles_and_refresh_after_cancel(self):
        source = (ROOT / "platforms/windows/WinUI/AvenView.h").read_text()
        method = PEER.method(source, "  void BindPinnedSplitDrop(")
        callbacks = []
        for name in ("preview", "cancel"):
            start = method.index(f"      actions.{name} =")
            _, end = PEER.braces(method, start)
            callbacks.append(method[start : end + 1])
        fixture = r"""
#include <cassert>
#include <cstdint>
#include <functional>
#include <memory>
#include <string>
using HWND=int;struct POINT{int x=0,y=0;};HWND foreground=1;HWND GetForegroundWindow(){return foreground;}
struct Controls{int hidden=0,refreshed=0;std::function<void()>on_hide;void Hide(){++hidden;if(on_hide)on_hide();}void Refresh(){++refreshed;}};
struct Actions{std::function<uint64_t(const std::string&,uint64_t,uint64_t,POINT,bool)>preview;std::function<void(uint64_t)>cancel;};
struct Owner{
 std::shared_ptr<int>sidebar_motion_lifetime_=std::make_shared<int>(0);Controls split_resize_;bool available=true;std::function<bool()>pinned_split_owner_=[] {return true;};
 bool SplitDropSurfaceAvailable(){return available;}
 Actions Bind(std::function<uint64_t(void*,HWND,const char*,uint64_t,uint64_t,POINT,bool)>preview,std::function<void(void*,HWND,uint64_t)>cancel){
  HWND owner=1;void*context=this;Actions actions;
ACTUAL
  return actions;
 }
};
int main(){
 Owner owner;int previews=0,cancels=0;
 auto actions=owner.Bind([&](void*,HWND,const char*,uint64_t,uint64_t,POINT,bool){assert(owner.split_resize_.hidden);++previews;return 7;},[&](void*,HWND,uint64_t){assert(!owner.split_resize_.refreshed);++cancels;});
 assert(actions.preview("pane",0,9,{},false)==7&&previews==1);actions.cancel(9);assert(cancels==1&&owner.split_resize_.refreshed==1);
 owner.available=false;assert(!actions.preview("pane",0,9,{},false)&&previews==1);
 Owner retired;auto late=retired.Bind([](void*,HWND,const char*,uint64_t,uint64_t,POINT,bool){return 7;},[&](void*,HWND,uint64_t){retired.sidebar_motion_lifetime_.reset();});late.cancel(9);assert(!retired.split_resize_.refreshed);
 Owner hiding;hiding.split_resize_.on_hide=[&]{hiding.sidebar_motion_lifetime_.reset();};auto hidden=hiding.Bind([](void*,HWND,const char*,uint64_t,uint64_t,POINT,bool){assert(false);return 0;},[](void*,HWND,uint64_t){});assert(!hidden.preview("pane",0,9,{},false));
}
""".replace("ACTUAL", "\n".join(callbacks))
        PEER.BASE.LinksSettingsTests.compile_run(self, fixture)


if __name__ == "__main__":
    unittest.main()

"""Actual resize methods with small input/lifecycle peers, not WinUI."""

import importlib.util
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
SPEC = importlib.util.spec_from_file_location("resize_peers", Path(__file__).with_name("glance_links_test.py"))
PEER = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PEER)


class SplitResizeUiTests(unittest.TestCase):
    def test_actual_point_uses_connected_root_content_and_preserves_validation(self):
        text = (ROOT / "platforms/windows/WinUI/SplitResizeControls.h").read_text()
        actual = PEER.method(text, "std::optional<PointerSample> Point(")
        start = text.index("  struct PointerSample {")
        sample = text[start : text.index("\n  };", start) + len("\n  };")]
        source = (
            r"""
#include <cassert>
#include <cmath>
#include <cstdint>
#include <limits>
#include <optional>
using HWND=uintptr_t;
using UINT=unsigned;
using LONG=int32_t;
struct POINT {LONG x,y;};
namespace Microsoft::UI::Input {enum class PointerDeviceType {Mouse,Pen,Touch};}
using Device=Microsoft::UI::Input::PointerDeviceType;
namespace winrt {struct hresult_error{};}
int content_identity;
struct Root;
struct Element {
 const void* identity=&content_identity;
 unsigned tree=1;
 bool root_error=false;
 explicit operator bool()const{return identity;}
 Root XamlRoot()const;
};
struct Root {
 unsigned id=1,content_tree=1;
 bool missing_content=false,content_error=false,root_error=false;
 explicit operator bool()const{return id;}
 bool operator==(const Root&other)const{return id==other.id;}
 Element Content()const{
  if(content_error)throw winrt::hresult_error{};
  return {missing_content?nullptr:&content_identity,content_tree,root_error};
 }
};
Root Element::XamlRoot()const{
 if(root_error)throw winrt::hresult_error{};
 return {tree};
}
UINT window_dpi=192;
POINT origin{13,58};
bool convert_ok=true;
unsigned conversions=0,cursor_reads=0;
POINT cursor{0,0};bool cursor_ok=true;
bool GetCursorPos(POINT* point){
 ++cursor_reads;
 if(!cursor_ok)return false;
 *point=cursor;
 return true;
}
UINT GetDpiForWindow(HWND owner){return owner==1?window_dpi:0;}
bool ClientToScreen(HWND owner,POINT*point){
 ++conversions;
 if(owner!=1||!convert_ok)return false;
 point->x+=origin.x;point->y+=origin.y;return true;
}
namespace Input {
struct Position {float X,Y;};
struct Contact {Device device;Device PointerDeviceType()const{return device;}};
struct PointerPoint {
 Input::Position value;uint32_t frame=24;uint64_t time=640;unsigned metadata_error=0;
 Input::Position Position()const{return value;}
 uint32_t FrameId()const{if(metadata_error==1)throw winrt::hresult_error{};return frame;}
 uint64_t Timestamp()const{if(metadata_error==2)throw winrt::hresult_error{};return time;}
};
struct PointerRoutedEventArgs {
 Input::Position content;
 bool point_error=false;
 unsigned metadata_error=0;
 mutable unsigned content_requests=0,null_requests=0;
 Device device=Device::Touch;
 Contact Pointer()const{return {device};}
 PointerPoint GetCurrentPoint(const Element&relative)const{
  ++content_requests;assert(relative.identity==&content_identity&&relative.tree==1);
  if(point_error)throw winrt::hresult_error{};
  return {content,24,640,metadata_error};
 }
 PointerPoint GetCurrentPoint(std::nullptr_t)const{++null_requests;return {{-700,-400}};}
};
}
struct Controls {
 HWND owner_=1;
 UINT dpi_=192;
 Root root_;
"""
            + sample
            + actual
            + r"""
};
int main(){
 Controls controls;
 const auto check=[&](Input::Position content,LONG x,LONG y){
  Input::PointerRoutedEventArgs event{content};const auto point=controls.Point(event);
  assert(point&&point->screen.x==x&&point->screen.y==y&&event.content_requests==1&&event.null_requests==0);
  assert(point->frame_id==24&&point->timestamp==640);
 };
 // A live mouse sweep gets its position from the physical cursor, even when routed
 // positions from the moving popup imply backwards motion or movement while stationary.
 LONG last=-1;
 for(unsigned i=0;i<5;++i){
  const float stale[]={2025,2041,2073,2105,2087};
  const LONG screen[]={2031,2047,2063,2079,2095};
  cursor={screen[i],812};
  Input::PointerRoutedEventArgs mouse{{stale[i],450}};
  mouse.device=Device::Mouse;
  const auto before=conversions;
  const auto point=controls.Point(mouse);
  assert(point&&point->screen.x==cursor.x&&point->screen.y==812&&point->screen.x>last);
  assert(conversions==before&&mouse.content_requests==1&&mouse.null_requests==0);
  assert(point->frame_id==24&&point->timestamp==640);
  last=point->screen.x;
 }
 for(float stale:{-170.f,609.f,13.f}){
  Input::PointerRoutedEventArgs stationary{{stale,450}};stationary.device=Device::Mouse;
  const auto point=controls.Point(stationary);
  assert(point&&point->screen.x==last&&point->screen.y==812);
 }
 Input::PointerRoutedEventArgs mouse{{44,22}};mouse.device=Device::Mouse;
 cursor_ok=false;assert(!controls.Point(mouse));
 cursor_ok=true;
 const auto reads=cursor_reads;
 controls.dpi_=96;assert(!controls.Point(mouse)&&cursor_reads==reads);
 controls.dpi_=192;controls.root_.content_tree=2;assert(!controls.Point(mouse)&&cursor_reads==reads);
 controls.root_.content_tree=1;
 Input::PointerRoutedEventArgs pen{{3,4}};pen.device=Device::Pen;
 const auto pen_point=controls.Point(pen);
 assert(pen_point&&pen_point->screen.x==19&&pen_point->screen.y==66&&cursor_reads==reads);
 // Recorded numeric coordinates test conversion only, not WinUI's captured-event cache.
 check({757,184},1527,426);
 check({789,184},1591,426);
 // The element-relative35DIP sample and mutable786DIP popup offset are intentionally not inputs.
 origin={-2200,-400};check({-10.25f,32.5f},-2221,-335);
 window_dpi=controls.dpi_=144;origin={-30,11};check({10.5f,-2.5f},-14,7);
 window_dpi=controls.dpi_=168;origin={0,0};check({2,-2},4,-4);
 window_dpi=controls.dpi_=192;
 const float nan=std::numeric_limits<float>::quiet_NaN(),inf=std::numeric_limits<float>::infinity();
 for(const auto position:{Input::Position{nan,0},{0,nan},{inf,0},{-inf,0},{0,inf},{0,-inf},
      {std::numeric_limits<float>::max(),0},{std::numeric_limits<float>::lowest(),0}}){
  Input::PointerRoutedEventArgs event{position};const auto before=conversions;
  assert(!controls.Point(event)&&event.content_requests==1&&event.null_requests==0&&conversions==before);
 }
 window_dpi=controls.dpi_=96;
 check({-2147483648.0f,0},std::numeric_limits<LONG>::min(),0);
 Input::PointerRoutedEventArgs overflow{{2147483648.0f,0}};
 auto before=conversions;assert(!controls.Point(overflow)&&conversions==before);
 Input::PointerRoutedEventArgs event{{10,20}};
 controls.owner_=0;assert(!controls.Point(event)&&event.content_requests==0);
 controls.owner_=1;controls.dpi_=0;assert(!controls.Point(event)&&event.content_requests==0);
 controls.dpi_=192;window_dpi=144;assert(!controls.Point(event)&&event.content_requests==0);
 window_dpi=192;
 for(unsigned invalid=0;invalid<5;++invalid){
  controls.root_={};
  if(invalid==0)controls.root_.id=0;
  if(invalid==1)controls.root_.missing_content=true;
  if(invalid==2)controls.root_.content_tree=2;
  if(invalid==3)controls.root_.content_error=true;
  if(invalid==4)controls.root_.root_error=true;
  before=conversions;
  assert(!controls.Point(event)&&event.content_requests==0&&event.null_requests==0&&conversions==before);
 }
 controls.root_={};
 Input::PointerRoutedEventArgs transform_error{{10,20},true};
 before=conversions;
 assert(!controls.Point(transform_error)&&transform_error.content_requests==1&&conversions==before);
 for(unsigned failure=1;failure<=2;++failure){
  Input::PointerRoutedEventArgs invalid{{10,20}};invalid.metadata_error=failure;
  before=conversions;assert(!controls.Point(invalid)&&invalid.content_requests==1&&conversions==before+1);
 }
 window_dpi=192;convert_ok=false;before=conversions;
 assert(!controls.Point(event)&&event.content_requests==1&&event.null_requests==0&&conversions==before+1);
}
"""
        )
        PEER.BASE.LinksSettingsTests.compile_run(self, source)

    def test_stationary_capture_events_release_and_reentrant_lifetime(self):
        text = (ROOT / "platforms/windows/WinUI/SplitResizeControls.h").read_text()
        methods = "\n".join(
            PEER.method(text, name)
            for name in (
                "UIElement CaptureTarget(",
                "static bool ReleaseCapture(",
                "void RevokeCaptureHandlers(",
                "bool CaptureEvents(",
                "bool Captured(",
                "bool OwnsCaptureWindow(",
                "bool Invalidate(",
                "void Begin(",
                "void Move(",
                "void RenderMove(",
                "void RevokeMoveFrame(",
                "void Bind(",
                "void End(",
                "void Cancel(",
            )
            if name in text
        )
        start = text.index("  struct Gesture {")
        gesture = text[start : text.index("\n  };", start) + len("\n  };")]
        start = text.index("  struct PointerSample {")
        sample = text[start : text.index("\n  };", start) + len("\n  };")]
        destructor = PEER.method(text, "~SplitResizeControls()").replace("~SplitResizeControls()", "~Controls()")
        source = (
            r"""
#include <algorithm>
#include <array>
#include <cassert>
#include <cstdint>
#include <functional>
#include <limits>
#include <map>
#include <memory>
#include <optional>
#include <utility>
#include <vector>
using HWND=int;
constexpr int GA_ROOT=2,GW_OWNER=4,IDC_SIZEWE=1,IDC_SIZENS=2;
HWND os_capture=0;
HWND GetCapture(){return os_capture;}
HWND GetAncestor(HWND value,int){return value;}
HWND GetWindow(HWND value,int){return value==11?1:0;}
int cursor=0;
int LoadCursorW(std::nullptr_t,int id){return id;}
void SetCursor(int id){cursor=id;}
struct POINT{int x,y;};
namespace winrt{struct hresult_error{};}
struct AutoRevoke{};constexpr AutoRevoke auto_revoke{};
namespace Input{
struct Pointer{
 uint32_t id=0;bool down=true;
 Pointer(std::nullptr_t=nullptr){} Pointer(uint32_t value,bool contact=true):id(value),down(contact){}
 explicit operator bool()const{return id;}
 uint32_t PointerId()const{return id;}bool IsInContact()const{return down;}
};
struct Args;
}
struct Revoker{
 std::function<void()>stop;
 Revoker()=default;explicit Revoker(std::function<void()>f):stop(std::move(f)){}
 Revoker(const Revoker&)=delete;Revoker&operator=(const Revoker&)=delete;
 Revoker(Revoker&&other)noexcept:stop(std::exchange(other.stop,{})){}
 Revoker&operator=(Revoker&&other)noexcept{if(this!=&other){revoke();stop=std::exchange(other.stop,{});}return *this;}
 explicit operator bool()const{return bool(stop);}
 ~Revoker(){revoke();}void revoke()noexcept{auto f=std::exchange(stop,{});if(f)f();}
};
struct CompositionTarget{
 using Rendering_revoker=Revoker;
 using Handler=std::function<void(int,int)>;
 static inline std::map<unsigned,Handler> frames;
 static inline unsigned token=0;
 static inline bool fail=false;
 static inline std::function<void()> on_register;
 template<class F>static Revoker Rendering(AutoRevoke,F f){
  auto registered=std::exchange(on_register,{});if(registered)registered();
  if(fail)throw winrt::hresult_error{};
  auto id=++token;frames[id]=std::move(f);
  return Revoker([id]{frames.erase(id);});
 }
 static void Tick(){auto copy=frames;for(const auto&[id,callback]:copy){(void)id;callback(0,0);}}
};
struct State{
 using Handler=std::function<void(int,const Input::Args&)>;
 std::array<std::map<unsigned,Handler>,4>events;
 std::vector<Input::Pointer>pointers;
 std::function<void()>on_capture,on_release,on_revoke,on_register;
 unsigned tree=1,token=0,registrations=0,throw_registration=0,releases=0;
 bool capture_ok=true,read_error=false,capture_read_error=false,release_error=false;
 size_t listeners()const{size_t n=0;for(const auto&e:events)n+=e.size();return n;}
 bool has(unsigned id)const{return std::ranges::any_of(pointers,[&](auto p){return p.id==id;});}
};
struct Root;
struct UIElement{
 using PointerMoved_revoker=Revoker;using PointerReleased_revoker=Revoker;
 using PointerCanceled_revoker=Revoker;using PointerCaptureLost_revoker=Revoker;
 std::shared_ptr<State>state;
 UIElement(std::nullptr_t=nullptr){}explicit UIElement(std::shared_ptr<State>s):state(std::move(s)){}
 explicit operator bool()const{return bool(state);}bool operator==(const UIElement&other)const{return state==other.state;}
 Root XamlRoot()const;
 auto PointerCaptures()const{if(state->capture_read_error)throw winrt::hresult_error{};return state->pointers;}
 bool CapturePointer(Input::Pointer p)const{
  auto s=state;if(!s->capture_ok)return false;if(!s->has(p.id))s->pointers.push_back(p);
  auto f=std::exchange(s->on_capture,{});if(f)f();return true;
 }
 void ReleasePointerCapture(Input::Pointer p)const{
  auto s=state;++s->releases;if(s->release_error)throw winrt::hresult_error{};
  std::erase_if(s->pointers,[&](auto q){return q.id==p.id;});
  auto f=std::exchange(s->on_release,{});if(f)f();
 }
 template<class F>Revoker add(unsigned kind,F f)const{
  auto s=state;if(++s->registrations==s->throw_registration)throw winrt::hresult_error{};
  auto token=++s->token;s->events[kind][token]=std::move(f);
  auto registered=std::exchange(s->on_register,{});if(registered)registered();
  return Revoker([s,kind,token]{s->events[kind].erase(token);auto f=std::exchange(s->on_revoke,{});if(f)f();});
 }
 template<class F>Revoker PointerMoved(AutoRevoke,F f)const{return add(0,f);}
 template<class F>Revoker PointerReleased(AutoRevoke,F f)const{return add(1,f);}
 template<class F>Revoker PointerCanceled(AutoRevoke,F f)const{return add(2,f);}
 template<class F>Revoker PointerCaptureLost(AutoRevoke,F f)const{return add(3,f);}
 void emit(unsigned kind,const Input::Args&e)const{auto handlers=state->events[kind];for(auto&[id,f]:handlers){(void)id;f(0,e);}}
};
struct Root{
 unsigned id=1;UIElement content{std::make_shared<State>()};bool read_error=false;
 explicit operator bool()const{return id;}bool operator==(const Root&other)const{return id==other.id;}
 UIElement Content()const{if(read_error)throw winrt::hresult_error{};return content;}
};
Root UIElement::XamlRoot()const{if(state->read_error)throw winrt::hresult_error{};Root r;r.id=state->tree;r.content=*this;return r;}
namespace Input{
struct Properties{bool IsRightButtonPressed()const{return false;}};
struct Point{Input::Properties Properties()const{return {};}};
struct Args{
 Input::Pointer value{9};mutable bool handled=false;
 uint32_t frame=0;uint64_t time=0;POINT screen{50,30};bool point_unavailable=false;
 Input::Pointer Pointer()const{return value;}Point GetCurrentPoint(const UIElement&)const{return {};}
 void Handled(bool value)const{handled=value;}
};
using PointerRoutedEventArgs=Args;
}
enum class SplitResizeKind{Divider};
struct Display{SplitResizeKind kind{};bool horizontal=true;};
struct Handle{UIElement input{std::make_shared<State>()};Display display;uint64_t generation=1;};
struct Result{bool accepted=true,snapped=false;};
struct Callbacks{
 void*context=nullptr;
 std::function<uint64_t(void*,HWND,uint64_t,SplitResizeKind,uint64_t,POINT,HWND)>begin;
 std::function<Result(void*,HWND,uint64_t,uint64_t,POINT,HWND)>move;
 std::function<bool(void*,HWND,uint64_t,uint64_t,POINT,HWND)>end;
 std::function<void(void*,HWND,uint64_t,uint64_t)>cancel;
};
// Native lifetime and ticket state are independent of the retiring UI owner.
struct NativeLease{
 HWND owner=1;uint64_t ticket=0,serial=0,next_ticket=100;
 unsigned canceled=0,attempts=0;
 uint64_t Begin(uint64_t n){serial=n;ticket=next_ticket++;return ticket;}
 bool End(HWND seen,uint64_t t,uint64_t n){
  if(seen!=owner||t!=ticket||n!=serial)return false;
  ticket=serial=0;return true;
 }
 void Cancel(HWND seen,uint64_t t,uint64_t n){
  ++attempts;if(seen==owner&&t==ticket&&n==serial){ticket=serial=0;++canceled;}
 }
};
using SplitResizeCallbacks=Callbacks;
struct Controls{
"""
            + sample
            + gesture
            + r"""
 std::optional<Gesture>gesture_;Root root_;HWND owner_=1;
 uint64_t serial_=0,generation_=1;
 bool capture_cleanup_=false;
 CompositionTarget::Rendering_revoker move_rendering_;
 UIElement::PointerMoved_revoker capture_moved_;UIElement::PointerReleased_revoker capture_released_;
 UIElement::PointerCanceled_revoker capture_canceled_;UIElement::PointerCaptureLost_revoker capture_lost_;
 std::shared_ptr<int>lifetime_=std::make_shared<int>(0);
 std::shared_ptr<NativeLease>native=std::make_shared<NativeLease>();
 Callbacks callbacks_;std::function<bool()>available_=[] {return true;};
 std::function<void()>on_feedback,on_pulse;
 unsigned begins=0,moves=0,ends=0,paints=0,closes=0;
 Controls(){
  callbacks_.begin=[this](void*,HWND,uint64_t,SplitResizeKind,uint64_t n,POINT,HWND){++begins;return native->Begin(n);};
  callbacks_.move=[this](void*,HWND,uint64_t,uint64_t,POINT,HWND){++moves;return Result{};};
  callbacks_.end=[this](void*,HWND seen,uint64_t t,uint64_t n,POINT,HWND){++ends;return native->End(seen,t,n);};
  callbacks_.cancel=[weak=std::weak_ptr<NativeLease>(native)](void*,HWND owner,uint64_t t,uint64_t n){
   if(auto lease=weak.lock())lease->Cancel(owner,t,n);
  };
 }
 std::optional<PointerSample>Point(const Input::Args&e)const{
  if(e.point_unavailable)return std::nullopt;
  return PointerSample{e.screen,e.frame,e.time};
 }
 void Paint(const std::shared_ptr<Handle>&h){assert(h);++paints;}
 void Close(){++closes;}
 void ClearFeedback(){auto f=std::exchange(on_feedback,{});if(f)f();}
 void ArmFeedback(const Input::Args&){}void Pulse(){auto callback=on_pulse;if(callback)callback();}
"""
            + destructor
            + methods
            + r"""
};
int main(){
 Input::Args down{{9}},up{{9,false}},other{{10}};
 {
  Controls c;auto target=c.root_.content;c.Begin(std::make_shared<Handle>(),down);
  Input::Args move{{9}};move.frame=24;move.time=640;move.screen={2063,514};
  POINT seen{},final{};bool reentered=false;
  c.callbacks_.move=[&](void*,HWND,uint64_t,uint64_t,POINT point,HWND){
   ++c.moves;seen=point;
   if(!reentered){
    reentered=true;auto replay=move;replay.screen.x=2127;target.emit(0,replay);
    auto newer=move;++newer.frame;newer.screen.x=2200;target.emit(0,newer);
    CompositionTarget::Tick();assert(c.moves==1);
   }
   return Result{};
  };
  for(int x=2060;x<=2063;++x){move.screen.x=x;++move.frame;target.emit(0,move);}
  assert(c.moves==0&&move.handled&&CompositionTarget::frames.size()==1);
  CompositionTarget::Tick();assert(c.moves==1&&seen.x==2063&&CompositionTarget::frames.size()==1);
  CompositionTarget::Tick();assert(c.moves==2&&seen.x==2200&&CompositionTarget::frames.empty());
  auto replay=move;++replay.frame;replay.screen.x=2900;cursor=0;target.emit(0,replay);
  assert(c.moves==2&&cursor==IDC_SIZEWE&&CompositionTarget::frames.empty());
  auto same=move;same.frame+=2;same.screen.x=2200;cursor=0;target.emit(0,same);
  CompositionTarget::Tick();assert(c.moves==2&&CompositionTarget::frames.empty()&&cursor==IDC_SIZEWE);
  auto latest=same;++latest.frame;latest.screen.x=2063;target.emit(0,latest);
  same.frame+=2;target.emit(0,same);
  CompositionTarget::Tick();assert(c.moves==2&&CompositionTarget::frames.empty());
  move.frame=0;move.time=0;target.emit(0,move);target.emit(0,move);
  CompositionTarget::Tick();assert(c.moves==3&&seen.x==2063);
  target.emit(0,other);assert(CompositionTarget::frames.empty());
  c.callbacks_.end=[&](void*,HWND owner,uint64_t ticket,uint64_t serial,POINT point,HWND){
   assert(CompositionTarget::frames.empty());final=point;++c.ends;
   return c.native->End(owner,ticket,serial);
  };
  target.emit(0,move);auto stale_frame=CompositionTarget::frames.begin()->second;
  auto release=move;release.value.down=false;release.screen.x=2500;target.emit(1,release);
  assert(c.ends==1&&!c.gesture_&&c.moves==3&&final.x==2500);
  c.Begin(std::make_shared<Handle>(),down);target.emit(0,move);
  stale_frame(0,0);assert(c.moves==3&&CompositionTarget::frames.size()==1);
  target.emit(0,up);assert(!c.gesture_&&c.native->canceled==1&&CompositionTarget::frames.empty());
 }
 {
  Controls c;auto target=c.root_.content;auto s=target.state;s->pointers={{42}};
  // Release is dispatched by the actual root handler, without any external strong Handle.
  c.Begin(std::make_shared<Handle>(),down);
  assert(c.gesture_&&c.gesture_->capture==target&&c.gesture_->contact.PointerId()==9);
  assert(s->has(9)&&s->has(42)&&s->listeners()==4&&c.begins==1&&down.handled);
  auto serial=c.gesture_->serial;assert(c.Captured(serial,0,false));
  assert(!c.Captured(serial+1,0,false)&&!c.Captured(serial,0,true));
  auto stale_move=s->events[0].begin()->second;
  s->read_error=true;assert(!c.Captured(serial,0,false));s->read_error=false;
  s->capture_read_error=true;assert(!c.Captured(serial,0,false));s->capture_read_error=false;
  c.root_.read_error=true;assert(!c.Captured(serial,0,false));c.root_.read_error=false;
  c.root_.id=2;assert(!c.Captured(serial,0,false));c.root_.id=1;
  os_capture=1;assert(c.Captured(serial,1,false));os_capture=22;assert(!c.Captured(serial,22,false));os_capture=0;
  target.emit(0,other);assert(c.moves==0);
  target.emit(0,down);CompositionTarget::Tick();assert(c.moves==1&&cursor==IDC_SIZEWE);
  c.callbacks_.end=[&](void*,HWND seen,uint64_t t,uint64_t n,POINT,HWND){assert(c.Captured(n,0,true));++c.ends;return c.native->End(seen,t,n);};
  target.emit(1,up);
  assert(!c.gesture_&&!s->has(9)&&s->has(42)&&s->listeners()==0&&c.ends==1);
  c.Begin(std::make_shared<Handle>(),down);auto next=c.gesture_->serial;
  stale_move(0,down);assert(c.gesture_->serial==next&&c.moves==1);
  target.emit(2,other);assert(c.gesture_);
  target.emit(2,down);assert(!c.gesture_&&s->listeners()==0&&!s->has(9)&&s->has(42));
 }
 {
  Controls c;auto s=c.root_.content.state;s->capture_ok=false;
  c.Begin(std::make_shared<Handle>(),down);assert(!c.gesture_&&s->listeners()==0&&c.begins==0);
  s->capture_ok=true;s->throw_registration=3;s->registrations=0;
  c.Begin(std::make_shared<Handle>(),down);assert(!c.gesture_&&s->listeners()==0&&!s->has(9)&&c.begins==0);
 }
 {
  Controls c;auto target=c.root_.content;auto s=target.state;
  c.Begin(std::make_shared<Handle>(),down);auto serial=c.gesture_->serial;
  assert(!c.Invalidate(serial+1)&&c.gesture_);
  s->on_revoke=[&]{c.Begin(std::make_shared<Handle>(),other);assert(!c.gesture_);};
  s->on_release=[&]{c.Begin(std::make_shared<Handle>(),other);assert(!c.gesture_);};
  c.Cancel();assert(!c.gesture_&&!c.capture_cleanup_&&s->listeners()==0&&!s->has(9));
  c.Begin(std::make_shared<Handle>(),other);assert(c.gesture_&&c.gesture_->pointer==10);
  target.emit(3,down);assert(c.gesture_);target.emit(3,other);assert(!c.gesture_&&s->listeners()==0);
 }
 for(int phase:{0,1}){
  Controls c;auto target=c.root_.content;auto s=target.state;
  c.Begin(std::make_shared<Handle>(),down);assert(c.gesture_);
  auto unavailable=down;unavailable.point_unavailable=true;target.emit(phase,unavailable);
  assert(!c.gesture_&&c.native->canceled==1&&c.moves==0&&c.ends==0&&s->listeners()==0&&!s->has(9));
 }
 {
  Controls c;auto target=c.root_.content;auto s=target.state;
  c.Begin(std::make_shared<Handle>(),down);c.callbacks_.end=[](void*,HWND,uint64_t,uint64_t,POINT,HWND){return false;};
  target.emit(1,up);assert(!c.gesture_&&c.native->canceled==1&&s->listeners()==0&&!s->has(9));
  assert(s->releases==1);
 }
 for(int reason:{0,1,2}){
  Controls c;auto target=c.root_.content;auto s=target.state;
  bool foreground=true;
  c.available_=[&]{return foreground;};
  c.Begin(std::make_shared<Handle>(),down);
  s->on_release=[&]{
   // Dispatching ReleasePointerCapture can show an unrelated owned popup,
   // move capture to another control, or replace the split.
   if(reason==0)foreground=false;
   if(reason==1)os_capture=7;
   if(reason==2)++c.generation_;
  };
  target.emit(1,up);
  assert(!c.gesture_&&c.native->canceled==1&&!c.ends&&!s->has(9)&&s->releases==1);
  os_capture=0;
 }
 for(bool during_release:{false,true}){
  Controls c;auto target=c.root_.content;auto s=target.state;
  c.Begin(std::make_shared<Handle>(),down);
  s->on_release=[&]{
   // The capture target is shared. A later gesture may already own this ID.
   assert(target.CapturePointer(down.Pointer()));
   if(during_release)c.Cancel();
  };
  c.available_=[] {return false;};
  target.emit(1,up);
  assert(!c.gesture_&&c.native->canceled==1&&!c.ends&&s->has(9)&&s->releases==1);
 }
 {
  Controls c;auto target=c.root_.content;
  c.Begin(std::make_shared<Handle>(),down);target.emit(0,down);
  c.Bind(2,c.callbacks_,[] {return true;});
  assert(!c.gesture_&&CompositionTarget::frames.empty());
 }
 for(auto fail:{0,1,2}){
  Controls c;auto target=c.root_.content;
  c.Begin(std::make_shared<Handle>(),down);
  CompositionTarget::fail=fail==0;
  if(fail==1)c.callbacks_.move=[](void*,HWND,uint64_t,uint64_t,POINT,HWND){return Result{false};};
  target.emit(0,down);
  if(fail==2)c.available_=[] {return false;};
  CompositionTarget::Tick();CompositionTarget::fail=false;
  assert(!c.gesture_&&CompositionTarget::frames.empty()&&c.native->canceled==1);
 }
 {
  auto*c=new Controls;auto target=c->root_.content;
  c->Begin(std::make_shared<Handle>(),down);target.emit(0,down);
  auto stale=CompositionTarget::frames.begin()->second;
  c->callbacks_.move=[&](void*,HWND,uint64_t,uint64_t,POINT,HWND){
   delete std::exchange(c,nullptr);return Result{};
  };
  CompositionTarget::Tick();
  assert(!c&&CompositionTarget::frames.empty());stale(0,0);
 }
 for(int failure:{1,2}){
  Controls c;auto target=c.root_.content;
  c.Begin(std::make_shared<Handle>(),down);target.emit(0,down);
  c.callbacks_.move=[failure](void*,HWND,uint64_t,uint64_t,POINT,HWND){
   if(failure==1)throw 42;
   return Result{true,true};
  };
  c.on_pulse=[] {throw 42;};
  try{CompositionTarget::Tick();assert(false);}catch(int error){assert(error==42);}
  assert(!c.gesture_&&CompositionTarget::frames.empty()&&c.native->canceled==1);
 }
 {
  Controls c;auto target=c.root_.content;
  c.Begin(std::make_shared<Handle>(),down);const auto previous=c.gesture_->serial;
  target.emit(0,down);
  c.callbacks_.move=[&](void*,HWND,uint64_t,uint64_t,POINT,HWND)->Result{
   c.Cancel();c.Begin(std::make_shared<Handle>(),down);throw 42;
  };
  try{CompositionTarget::Tick();assert(false);}catch(int error){assert(error==42);}
  assert(c.gesture_&&c.gesture_->serial!=previous&&c.native->canceled==1);
 }
 for(bool fail:{false,true}){
  auto*c=new Controls;auto target=c->root_.content;
  c->Begin(std::make_shared<Handle>(),down);
  CompositionTarget::on_register=[&]{delete std::exchange(c,nullptr);};
  CompositionTarget::fail=fail;
  target.emit(0,down);CompositionTarget::fail=false;
  assert(!c&&CompositionTarget::frames.empty()&&target.state->listeners()==0);
 }
 for(unsigned phase=0;phase<5;++phase){
  auto*c=new Controls;auto native=c->native;auto target=c->root_.content;auto s=target.state;s->pointers={{42}};
  if(phase==0)s->on_capture=[&]{delete c;c=nullptr;};
  if(phase==3)s->on_register=[&]{delete c;c=nullptr;};
  if(phase==0||phase==3)c->Begin(std::make_shared<Handle>(),down);
  else{
   c->Begin(std::make_shared<Handle>(),down);
   if(phase==1)c->on_feedback=[&]{delete c;c=nullptr;};
   if(phase==2)s->on_release=[&]{delete c;c=nullptr;};
   if(phase==4)s->on_revoke=[&]{delete c;c=nullptr;};
   c->Cancel();
  }
  assert(!c&&s->listeners()==0&&!s->has(9)&&s->has(42));
  const unsigned expected=(phase==0||phase==3)?0:1;
  assert(native->canceled==expected&&native->attempts==expected&&!native->ticket);
 }
 {
  Controls c;auto target=c.root_.content;
  c.Begin(std::make_shared<Handle>(),down);
  const auto old_ticket=c.gesture_->ticket,old_serial=c.gesture_->serial;
  const auto old_cancel=c.callbacks_.cancel;
  c.Cancel();assert(c.native->canceled==1);
  c.Begin(std::make_shared<Handle>(),other);const auto newer=c.native->ticket;
  old_cancel(nullptr,1,old_ticket,old_serial);
  assert(c.native->ticket==newer&&c.native->canceled==1&&c.gesture_);
  old_cancel(nullptr,2,newer,c.gesture_->serial);
  assert(c.native->ticket==newer&&c.native->canceled==1);
  c.Cancel();assert(!c.native->ticket&&c.native->canceled==2);
 }
 {
  auto*c=new Controls;auto target=c->root_.content;auto s=target.state;
  c->Begin(std::make_shared<Handle>(),down);delete c;
  assert(s->listeners()==0&&!s->has(9));target.emit(0,down);
 }
}
"""
        )
        PEER.BASE.LinksSettingsTests.compile_run(self, source)

    def test_actual_hover_recovers_resize_handles_after_renderer_capture(self):
        ui = (ROOT / "platforms/windows/WinUI/AvenView.h").read_text()
        resize = (ROOT / "platforms/windows/WinUI/SplitResizeControls.h").read_text()
        refresh = PEER.method(resize, "void Refresh()")
        hover = PEER.method(ui, "bool HoverPinnedSplit(")
        available = PEER.method(ui, "bool CanUsePinnedSplitResize()")
        source = (
            r"""
#include <cassert>
#include <functional>
#include <memory>
#include <vector>
using HWND=int;
HWND foreground=1,capture=0;
HWND GetForegroundWindow(){return foreground;}
HWND GetCapture(){return capture;}
struct Handle {
 struct Input {
  bool enabled=false,hit=false,tab=false,accessible=false;
  void IsEnabled(bool v){enabled=v;}void IsHitTestVisible(bool v){hit=v;}void IsTabStop(bool v){tab=v;}
 } input;
 struct Popup {bool open=false;void IsOpen(bool v){open=v;}void XamlRoot(int){};} popup;
};
namespace Automation {
 namespace Peers {enum class AccessibilityView{Content,Raw};}
 struct AutomationProperties {
  static void SetAccessibilityView(Handle::Input& input,Peers::AccessibilityView view){
   input.accessible=(view==Peers::AccessibilityView::Content);
  }
 };
}
struct Resize {
 std::shared_ptr<int> lifetime_=std::make_shared<int>(0);
 std::vector<std::shared_ptr<Handle>> handles_{std::make_shared<Handle>()};
 std::function<bool()> available_;
 std::function<void()> on_cancel;
 int root_=1;
 bool Active()const{return false;}
 bool OwnsFocusedPopup(HWND)const{return false;}
 void Cancel(){auto callback=on_cancel;if(callback)callback();}
"""
            + refresh
            + r"""
};
struct Board {
 bool menu=false;unsigned hover_calls=0;
 bool MenuOpen()const{return menu;}bool GestureActive()const{return false;}
 void Hide(){}bool Hover(const char*){++hover_calls;return true;}
};
struct View {
 Resize split_resize_;Board split_board_;
 std::shared_ptr<int> sidebar_motion_lifetime_=std::make_shared<int>(0);
 HWND native_=1;
 bool application_quit_key_=false,browsing=true;
 std::function<bool()> resize_owner_=[] {return true;},pinned_split_owner_=[] {return true;};
 struct {bool DragActive()const{return false;}} spaces_;
 bool SplitDropSurfaceAvailable()const{return true;}
 bool SplitSurfaceAvailable()const{return true;}
 bool BrowsingSurfaceAvailable(bool,bool)const{return browsing;}
 bool CanUsePinnedSplit()const{return true;}
 View(){split_resize_.available_=[this]{return CanUsePinnedSplitResize();};}
"""
            + available
            + hover
            + r"""
};
int main(){
 auto view=std::make_unique<View>();auto handle=view->split_resize_.handles_[0];
 auto expect=[&](bool open){assert(handle->popup.open==open&&handle->input.enabled==open&&
   handle->input.hit==open&&handle->input.tab==open&&handle->input.accessible==open);};
 view->split_resize_.Refresh();expect(true);
 capture=8;view->split_resize_.Refresh();expect(false);
 capture=0;assert(view->HoverPinnedSplit("a"));expect(true);
 view->split_board_.menu=true;view->HoverPinnedSplit("a");expect(false);
 view->split_board_.menu=false;view->browsing=false;view->HoverPinnedSplit("a");expect(false);
 view->browsing=true;foreground=9;capture=8;view->HoverPinnedSplit("a");expect(false);
 foreground=1;capture=0;assert(view->HoverPinnedSplit("a"));expect(true);
 view->resize_owner_={};view->HoverPinnedSplit("a");expect(false);
 view->split_resize_.on_cancel=[&]{view.reset();};
 auto* retiring=view.get();
 assert(!retiring->HoverPinnedSplit("a")&&!view);
}
"""
        )
        PEER.BASE.LinksSettingsTests.compile_run(self, source)

    def test_actual_private_key_context_and_partial_callback_refusal(self):
        text = (ROOT / "platforms/windows/WinUI/PrivateWindow.h").read_text()
        actual = "\n".join(
            PEER.method(text, name)
            for name in (
                "bool BindSplitResize(",
                "bool UpdateSplitResize(",
                "bool CaptureSplitResize(",
                "bool InvalidateSplitResize(",
            )
        )
        source = (
            r"""
#include <cassert>
#include <cstdint>
#include <memory>
#include <span>
using HWND=int;
struct PrivateWindowKey {HWND window;uint64_t generation;bool operator==(const PrivateWindowKey&)const=default;};
struct SplitResizeDisplay{};
struct SplitResizeCallbacks {void*context=nullptr;void(*begin)()=nullptr;void(*move)()=nullptr;void(*end)()=nullptr;void(*cancel)()=nullptr;void(*adjust)()=nullptr;};
struct Surface {
 unsigned bound=0,updated=0,captured=0,invalidated=0;
 void BindResize(SplitResizeCallbacks){++bound;}
 bool UpdateResize(uint64_t,std::span<const SplitResizeDisplay>){++updated;return true;}
 bool CaptureResize(uint64_t,HWND,bool){++captured;return true;}
 bool InvalidateResize(uint64_t){++invalidated;return true;}
};
struct Private {
 PrivateWindowKey key_{1,7};void*context_=this;
 std::unique_ptr<Surface>split_surface_=std::make_unique<Surface>();
 bool OwnsRecentOwner(HWND owner,void*context)const{return owner==key_.window&&context==context_;}
"""
            + actual
            + r"""
};
int main(){
 Private p;auto key=p.key_;SplitResizeCallbacks callbacks;callbacks.context=&p;
 callbacks.begin=[]{};
 assert(!p.BindSplitResize(key,&p,callbacks)&&!p.split_surface_->bound);
 callbacks.move=callbacks.end=callbacks.cancel=callbacks.adjust=callbacks.begin;
 assert(!p.BindSplitResize({1,8},&p,callbacks));
 assert(!p.BindSplitResize(key,nullptr,callbacks));
 assert(p.BindSplitResize(key,&p,callbacks)&&p.split_surface_->bound==1);
 assert(!p.UpdateSplitResize({1,8},&p,1,{}));
 assert(!p.UpdateSplitResize(key,nullptr,1,{}));
 assert(p.UpdateSplitResize(key,&p,1,{})&&p.split_surface_->updated==1);
 assert(!p.CaptureSplitResize({2,7},&p,4,0,false));
 assert(p.CaptureSplitResize(key,&p,4,0,false)&&p.split_surface_->captured==1);
 assert(!p.InvalidateSplitResize({1,8},&p,4));
 assert(p.InvalidateSplitResize(key,&p,4)&&p.split_surface_->invalidated==1);
 p.split_surface_.reset();assert(!p.BindSplitResize(key,&p,callbacks));
 assert(!p.UpdateSplitResize(key,&p,1,{}));
}
"""
        )
        PEER.BASE.LinksSettingsTests.compile_run(self, source)


if __name__ == "__main__":
    unittest.main()

"""Actual page-press/restore bodies against disposable host ownership peers."""

import importlib.util
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
SPEC = importlib.util.spec_from_file_location("split_focus_peers", Path(__file__).with_name("glance_links_test.py"))
PEER = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PEER)


def private_press_checks():
    owner = (ROOT / "platforms/windows/chromium/pinned_private_page.h").read_text()
    split = (ROOT / "platforms/windows/chromium/pinned_private_split.h").read_text()
    split = re.sub(r"//[^\n]*", "", split)
    methods = "\n".join(
        PEER.method(owner, signature)
        for signature in ("static bool IsOwnWindowClass(", "bool IsPrivateDialogSite(", "bool IsPrivateRowSite(")
    )
    methods += "\n".join(
        PEER.method(split, signature).replace("inline ", "").replace("PinnedPrivatePage::", "")
        for signature in (
            "inline HWND PinnedPrivatePage::MountedPrivateRenderer(",
            "inline void PinnedPrivatePage::ContentsMouseEvent(",
        )
    )
    return r"""
struct PrivateOwner{
 struct Key{HWND window=1;}key_;
 std::shared_ptr<int>life=std::make_shared<int>(0);
 struct Factory{PrivateOwner*self;auto GetWeakPtr(){return base::WeakPtr<PrivateOwner>(self,self->life);}}weak_{this};
 std::unique_ptr<views::Widget>widget_=std::make_unique<views::Widget>();
 bool page_visible_=true,split_resize_=false,split_gesture_=false,menu=false;
 bool page_library_=false;struct{bool presented=true;bool ready()const{return presented;}}library_page_fade_;
 uint64_t split_resize_input_=0;
 content::WebContents page,other; aura::Window page_window,other_window;
 std::unique_ptr<WebView>web_=std::make_unique<WebView>(&page);
 struct Board{
  WebView*selected;bool moving=false,blocked_=false,split_=true,hidden=false;
  bool split(){return split_;}bool blocked(){return blocked_;}
  bool rearranging(){return moving;}WebView*selected_view(){return selected;}
  Board&WebFrame(content::WebContents*){return *this;}bool IsEmpty(){return hidden;}
 }board{web_.get()},*split_board_=&board;
 struct Tabs{
  PrivateOwner*owner;
  struct Row{int id;};std::array<Row,2>list{Row{1},Row{2}};
  int selections=0;bool refuse=false;std::function<void()>on_select{};
  auto&rows(){return list;}
  content::WebContents*Page(int id){return id==1?&owner->page:&owner->other;}
  bool OwnsPage(content::WebContents*p){return p->GetDelegate()==owner;}
  bool Select(Key,int id){
   ++selections;if(refuse)return false;
   owner->web_->page=Page(id);
   auto f=std::exchange(on_select,{});if(f)f();return true;
  }
 }tabs{this},*tabs_=&tabs;
 PrivateOwner(){
  native[2].name=L"Chrome_WidgetWin_1";
  page.delegate=other.delegate=this;page.view.window=&page_window;other.view.window=&other_window;
  page.frame.view=&page.view;other.frame.view=&other.view;other.view.override_endpoint=9;
  widget_->root.child=&page_window;widget_->root.sibling=&other_window;
 }
 bool PrivateRowCanTransferFocus(){return !menu;}
 bool SplitAvailable(){return foreground==key_.window&&!board.blocked_;}
 content::WebContents*CurrentPage()const{return web_->page;}
ACTUAL
};
void PrivatePress(){
 ui::MouseEvent press;
 for(const HWND receiver:{2,4})for(const HWND held:{0,2})for(const HWND origin:{1,2,3,9}){
  Reset();PrivateOwner owner;capture=held;focus=origin;
  auto event=press;event.message.hwnd=receiver;
  owner.ContentsMouseEvent(&owner.page,event);
  assert(!owner.tabs.selections&&owner.page.focuses==1&&focus==4&&native_focus_calls==1);
  assert(capture==held&&!event.handled);
  owner.ContentsMouseEvent(&owner.page,event);assert(native_focus_calls==1);
  // Switch to an unselected private sibling without losing the field press.
  event.message.hwnd=hit=9;
  owner.ContentsMouseEvent(&owner.other,event);
  assert(owner.tabs.selections==1&&owner.CurrentPage()==&owner.other&&focus==9);
  assert(owner.other.focuses==1&&native_focus_calls==2&&capture==held&&!event.handled);
 }
 // An unrelated island, capture, menu, pending navigation or covered page cannot take keys.
 for(int failure=0;failure<21;++failure){
  Reset();PrivateOwner owner;auto event=press;
  if(failure==0)foreground=8;
  if(failure==1)focus=6;
  if(failure==2)capture=9;
  if(failure==3)owner.menu=true;
  if(failure==4)owner.page.controller.pending=true;
  if(failure==5)owner.page.frame.view=&owner.other.view;
  if(failure==6)owner.board.moving=true;
  if(failure==7)owner.board.blocked_=true;
  if(failure==8)owner.board.selected=nullptr;
  if(failure==9)owner.board.hidden=true;
  if(failure==10)owner.split_gesture_=true;
  if(failure==11)owner.split_resize_=true;
  if(failure==12)native[4].thread=9;
  if(failure==13)native[4].parent=8;
  if(failure==14)native[7].enabled=false;
  if(failure==15)hit=9;
  if(failure==16)event.synthesized=true;
  if(failure==17)event.message.hwnd=9;
  if(failure==18)event.kind=ui::EventType::kMouseReleased;
  if(failure==19)event.changed=2;
  if(failure==20)owner.page.delegate=nullptr;
  owner.ContentsMouseEvent(&owner.page,event);
  assert(!native_focus_calls&&!owner.page.focuses&&!owner.tabs.selections);
 }
 // A real press can leave search for the live page beside Media, but
 // never select a retained sibling, hidden page or blocked preview.
 for(int state=0;state<10;++state){
  Reset();PrivateOwner owner;owner.board.split_=false;auto event=press;
  auto*target=&owner.page;
  if(state==1){target=&owner.other;event.message.hwnd=hit=9;}
  if(state==2)owner.page_library_=true;
  if(state==3)owner.page_visible_=false;
  if(state==4)owner.board.blocked_=true;
  if(state==5)owner.library_page_fade_.presented=false;
  if(state==6)owner.board.selected=nullptr;
  if(state==7)foreground=8;
  if(state==8)owner.page.visibility=content::Visibility::HIDDEN;
  if(state==9)owner.page.on_focus=[&]{owner.board.split_=true;};
  owner.ContentsMouseEvent(target,event);
  assert(!owner.tabs.selections&&native_focus_calls==(state==0)&&focus==(state==0?4:3));
 }
 for(int boundary=0;boundary<2;++boundary)for(int change=0;change<10;++change){
  Reset();auto*owner=new PrivateOwner;auto event=press;event.message.hwnd=hit=9;
  auto mutation=[&]{
   if(change==0)owner->other.frame.valid=false;
   if(change==1)owner->other.view.override_endpoint=4;
   if(change==2)++owner->split_resize_input_;
   if(change==3)focus=8;
   if(change==4)capture=2;
   if(change==5)owner->board.selected=nullptr;
   if(change==6)owner->widget_=std::make_unique<views::Widget>();
   if(change==7)owner->web_->page=&owner->page;
   if(change==8)owner->other.life.reset();
   if(change==9){delete owner;owner=nullptr;}
  };
  if(boundary==0)owner->tabs.on_select=mutation;else owner->other.on_focus=mutation;
  owner->ContentsMouseEvent(&owner->other,event);
  assert(!native_focus_calls);delete owner;
 }
 Reset();PrivateOwner refused;refused.tabs.refuse=true;press.message.hwnd=hit=9;
 refused.ContentsMouseEvent(&refused.other,press);
 assert(refused.tabs.selections==1&&!refused.other.focuses&&!native_focus_calls);
 Reset();PrivateOwner lost;press.message.hwnd=4;
 lost.page.on_focus=[] {aura::focus_client.focused=nullptr;};
 lost.ContentsMouseEvent(&lost.page,press);assert(!native_focus_calls);
}
""".replace("ACTUAL", methods)


class SplitPageFocusTests(unittest.TestCase):
    def test_page_actions_require_the_model_selection_in_its_drawn_slot(self):
        native = (ROOT / "platforms/windows/chromium/window.cc").read_text()
        method = PEER.method(native, "bool SelectedSplitPaneMounted(")
        source = (
            r"""
#include <array>
#include <cassert>
#include <memory>
#include <optional>
#include <vector>
namespace content {struct WebContents{};}
using Page=content::WebContents;
struct Pane {
 bool drawn=true,selected=false;
 Page* mounted=nullptr;
 const Pane* frame=this;
 const Pane* web=this;
 bool IsDrawn()const{return drawn;}
 Page* web_contents()const{return mounted;}
};
struct Split {
 int layout=1;
 Page* selected=nullptr;
 std::vector<std::shared_ptr<Page>> pages;
};
struct Owner {
 std::optional<int>split_layout_=1;
 std::optional<Split>group=Split{};
 std::array<Pane,4>panes_{};
 auto GetActiveSplit()const{return group;}
"""
            + method
            + r"""
};
int main(){
 for(size_t count=2;count<=4;++count){
  Owner owner;auto&group=*owner.group;
  for(size_t i=0;i<count;++i){
   group.pages.push_back(std::make_shared<Page>());
   owner.panes_[i].mounted=group.pages.back().get();
  }
  for(size_t i=0;i<count;++i){
   auto&slot=owner.panes_[i];
   auto&other=owner.panes_[(i+1)%count];
   group.selected=slot.mounted;
   assert(!owner.SelectedSplitPaneMounted(group.selected));
   slot.selected=true;
   assert(owner.SelectedSplitPaneMounted(group.selected));
   assert(!owner.SelectedSplitPaneMounted(other.mounted));
   slot.drawn=false;assert(!owner.SelectedSplitPaneMounted(group.selected));slot.drawn=true;
   // Model order changes before the mounted WebViews finish swapping.
   std::swap(group.pages[i],group.pages[(i+1)%count]);
   assert(!owner.SelectedSplitPaneMounted(group.selected));
   std::swap(slot.mounted,other.mounted);
   assert(!owner.SelectedSplitPaneMounted(group.selected));
   slot.selected=false;other.selected=true;
   assert(owner.SelectedSplitPaneMounted(group.selected));
   owner.split_layout_=2;assert(!owner.SelectedSplitPaneMounted(group.selected));owner.split_layout_=1;
   other.selected=false;
  }
  Page* mounted=owner.panes_[0].mounted;
  owner.panes_[0].selected=true;
  owner.group.reset();assert(!owner.SelectedSplitPaneMounted(mounted));
 }
}
"""
        )
        PEER.BASE.LinksSettingsTests.compile_run(self, source)

    def test_actual_press_handoff_preserves_capture_selection_and_refusal_guards(self):
        text = (ROOT / "platforms/windows/chromium/window.cc").read_text()
        # Keep source offsets while ignoring comments/strings, including dismissal's apostrophe.
        masked = re.sub(
            r'//[^\n]*|/\*[\s\S]*?\*/|"(?:\\.|[^"\\])*"|\'(?:\\.|[^\'\\])*\'',
            lambda match: " " * len(match[0]),
            text,
        )

        def method(signature):
            start = text.index(signature)
            end = masked.index("{", start) + 1
            depth = 1
            while depth:
                depth += (masked[end] == "{") - (masked[end] == "}")
                end += 1
            return text[start:end]

        # The owning nested type precedes its uses in the peer, as in class-scope lookup.
        state = method("struct PinnedSplitPagePress {") + ";\n"
        actual = "\n".join(
            method(signature)
            for signature in (
                "void BeforeUnloadFired(content::WebContents* page,",
                "static bool IsNativeOwner(",
                "static bool IsPrimarySiteFocus(",
                "bool IsPinnedSplitPagePressOrigin(",
                "static bool IsRendererFocusChild(",
                "void ContentsMouseEvent(",
                "void FocusPinnedSplitAfterCommand(",
                "void RestorePinnedSplitAfterCommand(",
            )
        )
        source = (
            r"""
#include <algorithm>
#include <array>
#include <cassert>
#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <string_view>
#include <type_traits>
#include <utility>
#include <vector>
struct HWND{int value=0;constexpr HWND(int n=0):value(n){}constexpr HWND(std::nullptr_t){}
 explicit operator bool()const{return value!=0;}bool operator==(const HWND&)const=default;};
using DWORD=unsigned;constexpr unsigned WM_LBUTTONDOWN=0x201;
constexpr unsigned GA_ROOT=2,GW_OWNER=4;
struct POINT{int32_t x=0,y=0;};struct CHROME_POINT{int32_t x=0,y=0;};
constexpr intptr_t Coordinates(int x,int y){return uint16_t(x)|(uint32_t(uint16_t(y))<<16);}
int GET_X_LPARAM(intptr_t value){return int16_t(value&0xffff);}
int GET_Y_LPARAM(intptr_t value){return int16_t((value>>16)&0xffff);}
struct MSG{HWND hwnd=4;unsigned message=WM_LBUTTONDOWN;POINT pt{1221,658};};
struct CHROME_MSG{HWND hwnd=4;unsigned message=WM_LBUTTONDOWN;CHROME_POINT pt{1221,658};intptr_t lParam=Coordinates(1221,658);};
static_assert(!std::is_convertible_v<CHROME_POINT,POINT>);
static_assert(!std::is_same_v<CHROME_MSG,MSG>);
struct Native{HWND parent,owner;const wchar_t*name=L"Other";unsigned thread=7,process=11;
 bool visible=true,enabled=true;POINT origin{1137,209};};
std::array<Native,16>native;
HWND foreground=1,focus=3,capture=0,hit=4,parent=1,endpoint=4;
POINT expected_screen{2358,867},last_screen;bool convert=true;unsigned conversions=0,native_focus_calls=0;
std::function<void()>on_native_focus;
HWND GetForegroundWindow(){return foreground;}HWND GetFocus(){return focus;}HWND GetCapture(){return capture;}
HWND GetParent(HWND hwnd){return hwnd==2?parent:native.at(hwnd.value).parent;}
HWND GetAncestor(HWND hwnd,unsigned flag){assert(flag==GA_ROOT);if(!hwnd)return 0;
 for(unsigned n=0;n<native.size();++n){auto p=GetParent(hwnd);if(!p)return hwnd;hwnd=p;}return 0;}
HWND GetWindow(HWND hwnd,unsigned flag){assert(flag==GW_OWNER);return native.at(hwnd.value).owner;}
bool IsChild(HWND owner,HWND child){for(unsigned n=0;child&&n<native.size();++n){child=GetParent(child);if(child==owner)return true;}return false;}
bool IsWindowVisible(HWND hwnd){return hwnd&&native.at(hwnd.value).visible;}
bool IsWindowEnabled(HWND hwnd){return hwnd&&native.at(hwnd.value).enabled;}
unsigned GetCurrentThreadId(){return 7;}unsigned GetCurrentProcessId(){return 11;}
unsigned GetWindowThreadProcessId(HWND hwnd,DWORD*process){auto&n=native.at(hwnd.value);if(process)*process=n.process;return n.thread;}
int GetClassNameW(HWND hwnd,wchar_t*out,int size){auto name=std::wstring_view(native.at(hwnd.value).name);
 auto count=std::min(size_t(size-1),name.size());name.copy(out,count);out[count]=0;return int(count);}
bool ClientToScreen(HWND hwnd,POINT*point){++conversions;if(!convert)return false;
 point->x+=native.at(hwnd.value).origin.x;point->y+=native.at(hwnd.value).origin.y;last_screen=*point;return true;}
HWND WindowFromPoint(POINT point){return point.x==expected_screen.x&&point.y==expected_screen.y?hit:HWND(0);}
HWND SetFocus(HWND value){++native_focus_calls;focus=value;auto f=std::exchange(on_native_focus,{});if(f)f();return 0;}
namespace base {
template<class T>struct WeakPtr{T*value=nullptr;std::weak_ptr<int>life;
 WeakPtr()=default;WeakPtr(std::nullptr_t){}WeakPtr(T*p,const std::shared_ptr<int>&l):value(p),life(l){}
 T*get()const{return life.expired()?nullptr:value;}T*operator->()const{return get();}T&operator*()const{return *get();}
 explicit operator bool()const{return get();}};
template<class F,class W,class...A>auto BindOnce(F f,W w,A...a){return [=]()mutable{
 if constexpr(std::is_member_function_pointer_v<F>){if(w)(w.get()->*f)(a...);}
 else f(w,a...);
};}
struct Closure{std::function<void()>f;template<class F>void Reset(F value){f=std::move(value);}auto callback(){return f;}};
struct SingleThreadTaskRunner{unsigned queued=0;static auto GetCurrentDefault(){static SingleThreadTaskRunner r;return &r;}
 void PostTask(int,std::function<void()>){++queued;}};
}
#define FROM_HERE 0
namespace aura{
struct Window{Window*child=nullptr,*sibling=nullptr;bool Contains(Window*w)const{return child==w||sibling==w;}};
struct FocusClient{Window*focused=nullptr;unsigned resets=0;Window*GetFocusedWindow(){return focused;}
 void ResetFocusWithinActiveWindow(Window*){++resets;focused=nullptr;}};
FocusClient focus_client;
namespace client{FocusClient*GetFocusClient(Window*){return &aura::focus_client;}}
}
namespace content{
struct BrowserContext{};struct WeakDocumentPtr;
struct Frame{bool valid=true;bool IsRenderFrameLive()const{return valid;}WeakDocumentPtr GetWeakDocumentPtr();
 void*view=nullptr;void*GetView(){return view;}};
struct WeakDocumentPtr{Frame*frame=nullptr;Frame*AsRenderFrameHostIfValid()const{return frame&&frame->valid?frame:nullptr;}};
WeakDocumentPtr Frame::GetWeakDocumentPtr(){return {this};}
enum class Visibility{VISIBLE,HIDDEN};
struct RenderWidgetHostViewBase{
 aura::Window*window=nullptr;aura::Window*GetNativeView(){return window;}
 bool IsShowing(){return true;}
 HWND override_endpoint=0;
 HWND AccessibilityGetAcceleratedWidget(){return override_endpoint?override_endpoint:endpoint;}
};
struct Controller{bool pending=false;void*GetPendingEntry(){return pending?this:nullptr;}};
struct WebContents{
 Controller controller;Controller&GetController(){return controller;}
 std::shared_ptr<int>life=std::make_shared<int>(0);void*delegate=nullptr;Frame frame;BrowserContext profile;
 RenderWidgetHostViewBase view;bool destroyed=false,crashed=false;Visibility visibility=Visibility::VISIBLE;
 unsigned focuses=0;std::function<void()>on_focus;
 auto GetWeakPtr(){return base::WeakPtr<WebContents>(this,life);}auto GetPrimaryMainFrame(){return &frame;}
 auto GetRenderWidgetHostView(){return &view;}auto GetBrowserContext(){return &profile;}
 void*GetDelegate(){return delegate;}bool IsBeingDestroyed(){return destroyed;}bool IsCrashed(){return crashed;}
 auto GetVisibility(){return visibility;}
 void Focus(){++focuses;aura::focus_client.focused=view.window;auto f=std::exchange(on_focus,{});if(f)f();}
};
}
namespace views{
struct Widget{std::shared_ptr<int>life=std::make_shared<int>(0);bool closed=false;aura::Window root;
 unsigned layouts=0;auto GetWeakPtr(){return base::WeakPtr<Widget>(this,life);}bool IsClosed(){return closed;}
 auto GetNativeWindow(){return &root;}void LayoutRootViewIfNecessary(){++layouts;}};
HWND HWNDForWidget(Widget*){return 2;}
}
namespace ui{
enum class EventType{kMousePressed,kMouseReleased,kMouseMoved};constexpr int EF_LEFT_MOUSE_BUTTON=1;
struct MouseEvent;
struct Event{
 EventType kind=EventType::kMousePressed;bool synthesized=false,native=true,handled=false;CHROME_MSG message;
 auto type()const{return kind;}bool IsSynthesized()const{return synthesized;}bool HasNativeEvent()const{return native;}
 const CHROME_MSG&native_event()const{return message;}const MouseEvent*AsMouseEvent()const;
};
struct MouseEvent:Event{int changed=EF_LEFT_MOUSE_BUTTON;int changed_button_flags()const{return changed;}};
const MouseEvent*Event::AsMouseEvent()const{return static_cast<const MouseEvent*>(this);}
}
enum class SplitLayout{Columns,Rows};
struct FrameView{bool drawn=true;bool IsDrawn(){return drawn;}};
struct WebView{content::WebContents*page=nullptr;auto web_contents(){return page;}};
struct Pane{FrameView*frame=nullptr;WebView*web=nullptr;};
struct Split{SplitLayout layout=SplitLayout::Columns;content::WebContents*selected=nullptr;
 std::vector<content::WebContents*>pages;};
struct Target{HWND hwnd;};
struct Desktop{
 static inline bool quitting=false;
 static bool ApplicationQuitPending(){return quitting;}
 void BeforeUnloadFired(content::WebContents*,bool,bool*fire){*fire=false;quitting=false;}
};
struct WindowsWindow:Desktop{
 bool child=false,pinned_close_queued_=false;
 bool IsRegularChild()const{return child;}
 bool WindowClosePending()const{return false;}
 bool IsPendingWindowCloseCheck(content::WebContents*)const{return true;}
 bool PinnedSplitBeforeUnload(content::WebContents*,bool,bool*){return false;}
 struct Updates{bool restarting(){return false;}void CancelRestart(){assert(false);}};
 Updates*BrowserUpdates(){return nullptr;}
 static void TraceChildCancelFocus(HWND,int,int=0){}
 void FocusRegularTabWhenActive(content::WebContents*target){assert(target==selected);++target->focuses;}
 std::shared_ptr<int>life=std::make_shared<int>(0);
 struct Factory{WindowsWindow*self;auto GetWeakPtr(){return base::WeakPtr<WindowsWindow>(self,self->life);}}weak_factory_{this};
 std::unique_ptr<views::Widget>renderer_=std::make_unique<views::Widget>();
 HWND host_=1;std::optional<SplitLayout>split_layout_=SplitLayout::Columns;uint64_t pinned_split_input_=10;
 bool present=true,accessible=true,target_valid=true,sibling_access=true,sibling_in_group=true;unsigned active_calls=0;
 std::function<void()>on_available,on_access,on_group,on_sibling_access;
 content::WebContents page,other;content::WebContents*selected=&page;aura::Window page_window,other_window;
 FrameView frame,other_frame;WebView web{&page},other_web{&other};std::vector<Pane>panes_{{&frame,&web},{&other_frame,&other_web}};
 base::Closure page_focus_handoff_;
 WindowsWindow(){page.delegate=other.delegate=this;page.view.window=&page_window;other.view.window=&other_window;other.view.override_endpoint=9;
  renderer_->root.child=&page_window;aura::focus_client.focused=&page_window;}
 virtual~WindowsWindow()=default;
 auto active(){return selected;}bool CanPresentPinnedSplit(){
  auto f=std::exchange(on_available,{});bool result=present;if(f)f();return result;}
 bool CanRunPinnedSplit(){return CanPresentPinnedSplit()&&!capture;}
 bool IsWorkspacePageAccessible(content::WebContents*p){
  if(p==&other){auto f=std::exchange(on_sibling_access,{});if(f){const bool result=accessible&&sibling_access;f();return result;}return accessible&&sibling_access;}
  auto f=std::exchange(on_access,{});bool result=accessible;if(f)f();return result;}
 auto GetActiveSplit(){auto result=std::optional(Split{*split_layout_,selected,{&page,&other}});
  if(!sibling_in_group)result->pages.pop_back();
  auto f=std::exchange(on_group,{});if(f)f();return result;}
 std::optional<Target>CapturePinnedRendererFocusTarget(content::WebContents&,HWND,HWND hwnd){return target_valid?std::optional(Target{hwnd}):std::nullopt;}
 bool MatchesPinnedRendererFocusTarget(const Target&t,content::WebContents&,HWND){return target_valid&&t.hwnd==endpoint;}
"""
            + state
            + actual.replace(" override", "")
            + r"""
};
void Reset(){foreground=1;focus=3;capture=0;hit=4;parent=1;endpoint=4;native_focus_calls=0;
 native.fill(Native{});native[1].name=L"AvenPrimaryIslandWindow";native[2].parent=1;
 native[3].name=native[6].name=L"InputSiteWindowClass";native[3].parent=7;native[6].parent=5;
 native[4].parent=native[9].parent=2;native[4].name=native[9].name=L"Chrome_RenderWidgetHostHWND";
 native[5].name=L"Microsoft.UI.Content.PopupWindowSiteBridge";native[5].owner=1;
 native[7].name=L"Microsoft.UI.Content.DesktopChildSiteBridge";native[7].parent=1;
 convert=true;conversions=0;expected_screen={2358,867};last_screen={};
 aura::focus_client.resets=0;on_native_focus={};base::SingleThreadTaskRunner::GetCurrentDefault()->queued=0;}
"""
            + private_press_checks()
            + r"""
int main(){
 PrivatePress();
 for(bool child:{false,true})for(int change=0;change<7;++change){
  Reset();WindowsWindow c;c.child=child;Desktop::quitting=true;
  bool fire=true;
  c.BeforeUnloadFired(change==1?&c.other:&c.page,change==2,&fire);
  assert(!fire&&!Desktop::quitting);
  if(change==1||change==2){assert(!c.page_focus_handoff_.f);continue;}
  assert(c.page_focus_handoff_.f&&!c.page.focuses);
  if(change==3)c.page.frame.valid=false;
  if(change==4)c.selected=&c.other;
  if(change==5)c.host_=5;
  if(change==6)Desktop::quitting=true;
  c.page_focus_handoff_.f();
  assert(c.page.focuses==(change==0)&&!c.other.focuses);
  Desktop::quitting=false;
 }
 ui::MouseEvent press;
 // A reload may retire the focused renderer while its split viewport lives.
 for(unsigned change=0;change<11;++change){
  Reset();WindowsWindow c;focus=2;capture=2;native[2].name=L"Chrome_WidgetWin_1";
  auto event=press;event.message.hwnd=2;
  if(change==1)native[2].name=L"Other";
  if(change==2)native[2].thread=8;
  if(change==3)native[2].process=12;
  if(change==4)native[2].visible=false;
  if(change==5)native[2].enabled=false;
  if(change==6)parent=8;
  if(change==7)hit=9;
  if(change==8)c.on_access=[&]{c.page.frame.valid=false;};
  if(change==9)c.on_access=[&]{foreground=8;};
  if(change==10)c.page.on_focus=[&]{endpoint=9;};
  c.ContentsMouseEvent(&c.page,event);
  assert(native_focus_calls==(change==0)&&focus==(change==0?4:2));
  assert(capture==2&&!event.handled);
 }
 {
  Reset();WindowsWindow c;focus=9;capture=2;c.other.view.override_endpoint=9;
  c.ContentsMouseEvent(&c.page,press);
  assert(focus==4&&capture==2&&c.page.focuses==1&&native_focus_calls==1);
 }
 for(unsigned invalid=0;invalid<12;++invalid){
  Reset();WindowsWindow c;focus=9;c.other.view.override_endpoint=9;
  if(invalid==0)native[9].parent=8;
  if(invalid==1)native[9].thread=8;
  if(invalid==2)native[9].process=12;
  if(invalid==3)c.sibling_in_group=false;
  if(invalid==4)c.other_frame.drawn=false;
  if(invalid==5)c.other.visibility=content::Visibility::HIDDEN;
  if(invalid==6)c.other.frame.valid=false;
  if(invalid==7)c.sibling_access=false;
  if(invalid==8)c.other.view.override_endpoint=8;
  if(invalid==9)c.other.delegate=nullptr;
  if(invalid==10)c.other.crashed=true;
  if(invalid==11)native[9].visible=false;
  c.ContentsMouseEvent(&c.page,press);
  assert(focus==9&&c.page.focuses==0&&native_focus_calls==0);
 }
 for(unsigned change=0;change<5;++change){
  Reset();auto*c=new WindowsWindow;focus=9;c->other.view.override_endpoint=9;
  c->on_sibling_access=[&]{
   if(change==0)c->other.life.reset();
   if(change==1)c->other.frame.valid=false;
   if(change==2)c->renderer_=std::make_unique<views::Widget>();
   if(change==3)c->sibling_in_group=false;
   if(change==4){delete c;c=nullptr;}
  };
  c->ContentsMouseEvent(&c->page,press);
  assert(focus==9&&native_focus_calls==0);
  if(c){assert(c->page.focuses==0);delete c;}
 }

 // Both direct and Chromium-forwarded presses use signed client lParam pixels, not CHROME_MSG.pt.
 for(const HWND receiver:{4,2})for(const HWND held:{0,2})for(unsigned origin=0;origin<5;++origin){
  Reset();capture=held;auto event=press;event.message.hwnd=receiver;
  if(origin){focus=6;foreground=origin==1?HWND(1):HWND(5);}
  if(origin==3)native[6].visible=false;
  if(origin==4)native[6].enabled=false;
  WindowsWindow c;c.ContentsMouseEvent(&c.page,event);
  assert(focus==4&&capture==held&&c.page.focuses==1&&native_focus_calls==1);
  assert(c.renderer_->layouts==0&&aura::focus_client.resets==0&&!press.handled);
  assert(base::SingleThreadTaskRunner::GetCurrentDefault()->queued==0);
  // Replayed notification cannot steal focus again after a successful handoff.
  c.ContentsMouseEvent(&c.page,event);assert(c.page.focuses==1&&native_focus_calls==1);
 }
 {
  Reset();native[2].origin=native[4].origin={-1500,-800};expected_screen={-1600,-820};
  auto event=press;event.message.hwnd=2;event.message.lParam=Coordinates(-100,-20);
  WindowsWindow c;c.ContentsMouseEvent(&c.page,event);
  assert(c.page.focuses==1&&focus==4&&last_screen.x==-1600&&last_screen.y==-820);
 }
 for(unsigned invalid=0;invalid<18;++invalid){
  Reset();WindowsWindow c;auto event=press;auto*source=&c.page;
  if(invalid==0)event.kind=ui::EventType::kMouseReleased;
  if(invalid==1)event.kind=ui::EventType::kMouseMoved;
  if(invalid==2)event.synthesized=true;
  if(invalid==3)event.native=false;
  if(invalid==4)event.changed=2;
  if(invalid==5)source=&c.other; // Refused/unchanged selection is never retried by this path.
  if(invalid==6)hit=8; // Grip/sidebar/covering modal is not the authenticated page endpoint.
  if(invalid==7)capture=8;
  if(invalid==8)parent=8;
  if(invalid==9)foreground=8;
  if(invalid==10)c.page.frame.valid=false;
  if(invalid==11)c.page.delegate=nullptr;
  if(invalid==12)c.target_valid=false;
  if(invalid==13)c.present=false;
  if(invalid==14)focus=8;
  if(invalid==15)convert=false;
  if(invalid==16)event.message.hwnd=8;
  if(invalid==17)event.message.message=0x202;
  c.ContentsMouseEvent(source,event);
  assert(native_focus_calls==0&&c.page.focuses==0&&!event.handled);
 }
 // The captured popup is direct-owned, live, same PID/TID/class, and still the exact origin root.
 for(unsigned invalid=0;invalid<10;++invalid){
  Reset();focus=6;foreground=5;WindowsWindow c;
  if(invalid==0)native[5].owner=8;
  if(invalid==1)native[5].parent=8;
  if(invalid==2)native[5].visible=false;
  if(invalid==3)native[5].enabled=false;
  if(invalid==4)native[5].thread=8;
  if(invalid==5)native[5].process=12;
  if(invalid==6)native[5].name=L"Other";
  if(invalid==7)native[6].thread=8;
  if(invalid==8)native[6].process=12;
  if(invalid==9)native[6].name=L"Other";
  c.ContentsMouseEvent(&c.page,press);assert(c.page.focuses==0&&native_focus_calls==0);
 }
 for(unsigned race=0;race<8;++race){
  Reset();focus=6;foreground=5;WindowsWindow c;
  c.page.on_focus=[&]{
   if(race==0)native[5].owner=8;
   if(race==1)native[5].visible=false;
   if(race==2)native[5].thread=8;
   if(race==3)native[6].parent=8;
   if(race==4)foreground=8;
   if(race==5)focus=3;
   if(race==6)capture=8;
   if(race==7)endpoint=9;
  };
  c.ContentsMouseEvent(&c.page,press);assert(c.page.focuses==1&&native_focus_calls==0);
 }
 for(unsigned race=0;race<7;++race){
  Reset();WindowsWindow c;
  c.page.on_focus=[&]{
   if(race==0)++c.pinned_split_input_;
   if(race==1)c.page.frame.valid=false;
   if(race==2)parent=8;
   if(race==3)capture=8;
   if(race==4)focus=8;
   if(race==5)c.split_layout_=SplitLayout::Rows;
   if(race==6)c.accessible=false;
  };
  c.ContentsMouseEvent(&c.page,press);assert(c.page.focuses==1&&native_focus_calls==0);
 }
 // Availability/access/Core can return true after retiring or replacing the captured subject.
 for(unsigned boundary=0;boundary<3;++boundary)for(unsigned change=0;change<6;++change){
  Reset();auto*c=new WindowsWindow;
  auto mutation=[&]{
   if(change==0)c->page.life.reset();
   if(change==1)c->page.frame.valid=false;
   if(change==2)c->renderer_=std::make_unique<views::Widget>();
   if(change==3)c->selected=&c->other;
   if(change==4)c->host_=8;
   if(change==5){delete c;c=nullptr;}
  };
  if(boundary==0)c->on_available=mutation;
  if(boundary==1)c->on_access=mutation;
  if(boundary==2)c->on_group=mutation;
  c->ContentsMouseEvent(&c->page,press);assert(native_focus_calls==0);
  if(c){assert(c->page.focuses==0);delete c;}
 }
 // Snapshot-before-availability also applies to the helper and restoration's own Core reads.
 for(unsigned boundary=0;boundary<4;++boundary){
  Reset();WindowsWindow c;
  auto mutation=[&]{c.page.frame.valid=false;};
  if(boundary==0)c.on_available=[&]{c.on_available=mutation;};
  if(boundary==1)c.on_available=[&]{c.on_available=[&]{c.on_available=mutation;};};
  if(boundary==2)c.on_group=[&]{c.on_group=mutation;};
  if(boundary==3)c.on_group=[&]{c.on_group=[&]{c.on_group=mutation;};};
  c.ContentsMouseEvent(&c.page,press);assert(native_focus_calls==0&&c.page.focuses==0);
 }
 {
  Reset();auto*c=new WindowsWindow;auto*page=&c->page;
  c->page.on_focus=[&]{delete c;c=nullptr;};
  // Focus() in this peer retains no state access after its callback; actual owner guards must stop.
  c->ContentsMouseEvent(page,press);assert(!c&&native_focus_calls==0);
 }
 {
  Reset();WindowsWindow c;auto event=press;endpoint=hit=9;event.message.hwnd=9;
  // The ordinary guarded activation has already selected the other clicked pane.
  c.selected=&c.other;c.renderer_->root.child=&c.other_window;aura::focus_client.focused=&c.other_window;
  c.ContentsMouseEvent(&c.other,event);assert(c.other.focuses==1&&focus==9&&c.page.focuses==0);
 }
 for(unsigned boundary=0;boundary<2;++boundary)for(unsigned change=0;change<4;++change){
  Reset();auto*c=new WindowsWindow;c->FocusPinnedSplitAfterCommand();
  assert(base::SingleThreadTaskRunner::GetCurrentDefault()->queued==1);
  auto run=c->page_focus_handoff_.f;
  auto mutation=[&]{
   if(change==0)c->page.life.reset();
   if(change==1)c->page.frame.valid=false;
   if(change==2)c->renderer_=std::make_unique<views::Widget>();
   if(change==3){delete c;c=nullptr;}
  };
  if(boundary==0)c->on_available=mutation;
  if(boundary==1)c->on_group=mutation;
  run();assert(native_focus_calls==0);
  if(c){assert(c->page.focuses==0);delete c;}
 }
 {
  Reset();auto*c=new WindowsWindow;
  on_native_focus=[&]{delete c;c=nullptr;};
  c->ContentsMouseEvent(&c->page,press);assert(!c&&native_focus_calls==1);
 }
 // The existing command caller stays deferred and does not run with page capture.
 Reset();WindowsWindow c;capture=2;c.FocusPinnedSplitAfterCommand();
 assert(base::SingleThreadTaskRunner::GetCurrentDefault()->queued==0&&native_focus_calls==0);
 capture=0;c.FocusPinnedSplitAfterCommand();assert(base::SingleThreadTaskRunner::GetCurrentDefault()->queued==1);
 c.page_focus_handoff_.f();
 assert(c.renderer_->layouts==1&&aura::focus_client.resets==1);
 assert(c.page.focuses==1&&native_focus_calls==1&&focus==4&&capture==0);
}
"""
        )
        PEER.BASE.LinksSettingsTests.compile_run(self, source)


if __name__ == "__main__":
    unittest.main()

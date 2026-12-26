"""Owning Windows tab-transfer methods against the existing controlled peers.

These source checks exercise lifetime/save ordering; they do not qualify Win32
input, Chromium capture or the real Windows compiler/ABI.
"""

import importlib.util
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
SPEC = importlib.util.spec_from_file_location("owning_peers", Path(__file__).with_name("glance_links_test.py"))
PEER = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PEER)


class TabWindowDragNativeTests(unittest.TestCase):
    def test_actual_factory_waits_for_readiness_and_closes_only_reserved_empty_target(self):
        text = (ROOT / "platforms/desktop/chromium/desktop.cc").read_text()
        actual = PEER.method(text, "bool DesktopParts::DetachRegularTab(")
        source = r"""
#include <cassert>
#include <cstdint>
#include <functional>
#include <limits>
#include <map>
#include <memory>
#include <optional>
#include <string>
#include <tuple>
#include <utility>
#include <vector>
#define CHECK(x) assert(x)
namespace base {
template<class T>struct WeakPtr {T*p=nullptr;WeakPtr()=default;WeakPtr(T*v):p(v){}
 T*get()const{return p&&p->alive?p:nullptr;}T*operator->()const{return get();}
 T&operator*()const{return *get();}void reset(){p=nullptr;}explicit operator bool()const{return get();}};
template<class T>struct WeakFactory{T*p;WeakPtr<T>GetWeakPtr(){return p;}};
template<class S>struct OnceCallback;
template<class R,class...A>struct OnceCallback<R(A...)>{std::function<R(A...)>f;
 OnceCallback()=default;template<class F>OnceCallback(F value):f(std::move(value)){}
 explicit operator bool()const{return bool(f);}R Run(A...a){assert(f);auto once=std::move(f);f={};return once(a...);}};
template<class S>struct RepeatingCallback;
template<class R,class...A>struct RepeatingCallback<R(A...)>{std::function<R(A...)>f;
 RepeatingCallback()=default;template<class F>RepeatingCallback(F value):f(std::move(value)){}
 explicit operator bool()const{return bool(f);}R Run(A...a){return f(a...);}};
template<class F,class...A>auto BindOnce(F f,A...a){return [f,args=std::tuple(std::move(a)...)](auto&&...rest)mutable{
 return std::apply([&](auto&...bound){return std::invoke(f,std::move(bound)...,std::forward<decltype(rest)>(rest)...);},args);};}
}
namespace gfx{struct Point{int x=0,y=0;};}
struct Desktop;struct DesktopParts;
namespace content{struct WebContents{bool alive=true;Desktop*owner=nullptr;base::WeakPtr<WebContents>GetWeakPtr(){return this;}};}
struct Desktop{bool alive=true,closing_=false,unloading_=false,eligible=true,owned=false,detached=false;
 bool fail_open=false,fail_save=false,closed=false;int profile_=1,saves=0,presents=0;
 DesktopParts*parts_=nullptr;base::WeakFactory<Desktop>weak_{this};
 struct Regular{bool detached=false;};std::unique_ptr<Regular>regular_window_=std::make_unique<Regular>();
 base::OnceCallback<void(bool)>ready;
 bool CanTransferRegularTab(content::WebContents*p){return alive&&eligible&&p&&p->alive&&p->owner==this;}
 bool OpenRegularWorkspace(Desktop&source){fail_save=source.fail_save;return !source.fail_open;}
 bool HasLogicalOwnedTabs()const{return owned;}
 bool ReceiveDraggedTab(Desktop&source,content::WebContents*p){if(fail_save||!source.CanTransferRegularTab(p))return false;
  ++saves;owned=true;source.owned=false;p->owner=this;return true;}
 void ShowDetachedRegularWindow(Desktop&,uint64_t,const gfx::Point&,bool,base::OnceCallback<void(bool)>callback){ready=std::move(callback);}
 void PresentPreparedRegularTab(){++presents;}
 void CloseWindow(){closed=true;}
};
struct DesktopParts{bool alive=true;uint64_t regular_generation_=0;int layout_saves=0;
 base::WeakFactory<DesktopParts>weak_{this};
 struct RegularEntry{std::shared_ptr<Desktop>window;bool published=false,restored=false;std::optional<int>frame;bool native=true;};
 std::map<uint64_t,RegularEntry>regular_windows_;std::vector<std::shared_ptr<Desktop>>sources;
 std::shared_ptr<Desktop>created;
 std::shared_ptr<Desktop>RetainRegisteredWindow(Desktop*p){for(auto&s:sources)if(s.get()==p&&p->alive)return s;return {};}
 std::shared_ptr<Desktop>CreateWindow(int,base::OnceCallback<void()>){created=std::make_shared<Desktop>();return created;}
 void RegularClosed(uint64_t){}
 int wakes=0;void WakeExternal(){++wakes;}
 void SaveRegularLayout(Desktop&){++layout_saves;}
 bool DetachRegularTab(Desktop&,content::WebContents*,uint64_t,const gfx::Point&,bool,
 base::RepeatingCallback<bool(Desktop*)>,base::OnceCallback<void(bool)>);
};
ACTUAL
struct Scene{DesktopParts parts;std::shared_ptr<Desktop>source=std::make_shared<Desktop>();content::WebContents page;
 int checks=0,completions=0;bool result=false,current=true;std::function<void(Desktop*)>on_current;
 Scene(){source->owned=true;source->parts_=&parts;parts.sources.push_back(source);page.owner=source.get();}
 bool Start(bool menu=false,uint64_t serial=7){return parts.DetachRegularTab(*source,&page,serial,{},menu,[&](Desktop*target){++checks;if(on_current)on_current(target);return current;},
  [&](bool ok){++completions;result=ok;});}
 void Ready(bool ok=true){auto callback=std::move(parts.created->ready);callback.Run(ok);}
};
int main(){
 {Scene s;assert(s.Start());assert(s.source->owned&&s.parts.created->saves==0&&s.completions==0);
  s.Ready();assert(s.result&&s.completions==1&&s.checks==2&&!s.source->owned&&s.parts.wakes==1);
  assert(s.page.owner==s.parts.created.get()&&s.parts.created->saves==1&&s.parts.created->presents==1&&s.parts.layout_saves==1);}
 for(int failure=0;failure<6;++failure){Scene s;assert(s.Start());
  if(failure==0)s.current=false;if(failure==1)s.source->alive=false;
  if(failure==2)s.page.alive=false;if(failure==3)s.source->eligible=false;
  if(failure==4)s.parts.created->fail_save=true;
  s.Ready(failure!=5);assert(!s.result&&s.completions==1&&s.source->owned&&s.parts.wakes==0);
  assert(s.parts.created->saves==0&&s.parts.created->closed&&s.parts.layout_saves==0);}
 {Scene s;s.on_current=[&](Desktop*target){if(target){target->alive=false;target->closed=true;}};
  assert(s.Start());s.Ready();assert(!s.result&&s.source->owned&&s.parts.created->saves==0);}
 {Scene s;assert(s.Start());s.parts.created->owned=true;s.Ready();assert(!s.result&&s.source->owned&&!s.parts.created->closed);}
 {Scene s;s.source->fail_open=true;assert(!s.Start());assert(s.source->owned&&s.parts.regular_windows_.empty()&&s.completions==0);}
 {Scene s;s.parts.regular_generation_=std::numeric_limits<uint64_t>::max();assert(!s.Start());assert(!s.parts.created);}
 {Scene s;s.source->detached=true;assert(s.Start());s.Ready();assert(s.result);}
 {Scene s;assert(s.Start(true,0));assert(s.source->owned&&s.parts.created->saves==0);s.Ready();assert(s.result);}
 {Scene s;assert(!s.Start(false,0));assert(!s.parts.created&&s.source->owned);}
 {Scene s;assert(!s.Start(true,7));assert(!s.parts.created&&s.source->owned);}
}
""".replace("ACTUAL", actual)
        PEER.BASE.LinksSettingsTests.compile_run(self, source)

    def test_actual_receive_orders_save_before_adoption_and_rechecks_preparation(self):
        text = (ROOT / "platforms/desktop/chromium/desktop.cc").read_text()
        actual = "\n".join(
            PEER.method(text, name)
            for name in (
                "bool Desktop::CanReceiveDraggedTab(",
                "bool Desktop::ReceiveDraggedTab(",
                "bool Desktop::HasLogicalOwnedTabs() const",
                "void Desktop::MoveRegularTabTo(",
                "void Desktop::RequestWindowClose()",
                "bool Desktop::HandleRegularChildOnPrimaryClose()",
            )
        )
        source = r"""
#include <algorithm>
#include <cassert>
#include <functional>
#include <memory>
#include <ranges>
#include <set>
#include <string>
#include <utility>
#include <vector>
#define IS_WIN 1
#define IS_LINUX 0
#define BUILDFLAG(x) x
#define FROM_HERE 0
#define CHECK(x) assert(x)
#define CHECK_EQ(a,b) assert((a)==(b))
struct Desktop;struct Page;struct Frame;
namespace base {
template<class T>struct WeakPtr {T*p=nullptr;WeakPtr()=default;WeakPtr(T*v):p(v){}
 T*get()const{return p&&p->alive?p:nullptr;}T*operator->()const{return get();}
 explicit operator bool()const{return get();}};
template<class T>struct WeakFactory {T*p;WeakPtr<T>GetWeakPtr(){return p;}};
template<class F,class...A>auto BindOnce(F f,A...a){return [=]()mutable{f(a...);};}
struct Runner {std::vector<std::function<void()>>tasks;
 template<class F>void PostTask(int,F f){tasks.emplace_back(f);}
 void Drain(){auto pending=std::exchange(tasks,{});for(auto&f:pending)f();}};
struct SingleThreadTaskRunner {static Runner*GetCurrentDefault(){static Runner r;return &r;}};
}
struct Frame{bool alive=true;};
namespace content {using WebContents=Page;struct WeakDocumentPtr {
 Frame*p=nullptr;WeakDocumentPtr()=default;WeakDocumentPtr(Frame*v):p(v){}
 Frame*AsRenderFrameHostIfValid()const{return p&&p->alive?p:nullptr;}};}
struct FrameHost:Frame{content::WeakDocumentPtr GetWeakDocumentPtr(){return this;}};
struct TabState {std::string id,space_id;static TabState*Get(Page*);template<class T>void SetOwner(T){}};
struct Page {bool alive=true;Desktop*delegate=nullptr;TabState state;FrameHost frame;
 Desktop*GetDelegate(){return delegate;}void SetDelegate(Desktop*v){delegate=v;}FrameHost*GetPrimaryMainFrame(){return &frame;}
 base::WeakPtr<Page>GetWeakPtr(){return this;}};
TabState*TabState::Get(Page*p){return &p->state;}
struct Space {struct Tab{std::string id;};std::string space_id;std::vector<Tab>tabs;};
struct Summary{std::string id;};
struct Regular {std::set<std::string>tab_ids;};
struct Core {bool fail=false,committed=false;int saves=0,preflights=0;
 std::vector<Space>spaces{{"space",{}}};
 bool TransferWindowTab(Regular*,Regular*,const std::string&,const std::string&,bool commit){
  if(commit){if(fail)return false;++saves;committed=true;}else ++preflights;return true;}
 ::Space Space(const std::string&id,Regular*){for(auto&s:spaces)if(s.space_id==id)return s;return {};}};
struct Parts {std::vector<std::shared_ptr<Desktop>>owners;
 std::shared_ptr<Desktop>RetainRegisteredWindow(Desktop*,bool=false);bool ParkPrimaryIfChildExists(Desktop&);};
struct Desktop {bool alive=true,closing_=false,switching_space_=false,retiring_profile_page_=false;
 bool profile_replacement_=false,eligible=true,detached=false,prepared=true,focusable=true;
 bool close_allowed=true,closed=false,primary=false,parked=false;int close_checks=0,canceled_restore=0;int focuses=0,moves=0;std::set<int>tab_closes_;
 std::set<std::string>elsewhere,locked;std::function<void()>prepare_hook,update_hook;
 Parts*parts_;Core*swift_workspace_;std::string active_space_id_="space";
 std::unique_ptr<Regular>regular_window_=std::make_unique<Regular>();
 std::vector<std::unique_ptr<Page>>tabs_;Page*active_=nullptr;
 base::WeakFactory<Desktop>weak_{this};
 Desktop(Parts*p,Core*c):parts_(p),swift_workspace_(c){}
 bool SupportsRegularTabWindows()const{return alive&&eligible;}
 bool CanTraversePageFocus()const{return alive&&focusable;}
 bool CanTransferRegularTab(Page*p)const{return alive&&eligible&&p&&p->alive&&p->delegate==this;}
 bool OwnsTab(const std::string&id)const{return std::ranges::any_of(tabs_,[&](auto&p){return p->alive&&p->state.id==id;});}
 bool PrepareRegularTabHost(){if(prepare_hook)prepare_hook();return prepared;}
 bool InActiveSpace(Page*p)const{return p->state.space_id==active_space_id_;}
 void SelectPage(Page*p){active_=p;}
 struct Find{Page*web_contents(){return nullptr;}};Find*find_=nullptr;
 void DismissFind(bool){}
 void Update(){if(update_hook)update_hook();}
 void MoveRegularTabTo(Desktop&,Page*,size_t,bool);
 void NotifyOtherWindowOfWorkspaceChange(){}
 void FocusRegularTabWhenActive(Page*p){assert(p&&p->alive&&p->delegate==this);++focuses;}
 bool RequestClose(){++close_checks;return close_allowed;}
 void CancelRegularRestoreCloseIntent(){++canceled_restore;}
 void RequestWindowClose();bool HandleRegularChildOnPrimaryClose();
 void CloseWindow(){closed=true;}
 bool IsDetachedWindow()const{return detached;}
 std::vector<Summary>Spaces()const{std::vector<Summary>out;for(auto&s:swift_workspace_->spaces)out.push_back({s.space_id});return out;}
 bool IsWorkspaceSpaceAccessible(const std::string&id)const{return !locked.contains(id);}
 bool TabInOtherWindow(const std::string&id)const{return elsewhere.contains(id);}
 bool CanReceiveDraggedTab(const Desktop&,Page*,const std::string&before={})const;
 bool ReceiveDraggedTab(Desktop&,Page*,const std::string&before={});
 bool HasLogicalOwnedTabs()const;
};
std::shared_ptr<Desktop>Parts::RetainRegisteredWindow(Desktop*p,bool){for(auto&o:owners)if(o.get()==p&&p->alive)return o;return {};}
bool Parts::ParkPrimaryIfChildExists(Desktop&source){
 if(!source.primary||!std::ranges::any_of(owners,[&](auto&o){return o.get()!=&source&&o->alive&&!o->tabs_.empty();}))return false;
 source.parked=true;return true;}
ACTUAL
struct Scene {Parts parts;Core core;std::shared_ptr<Desktop>source=std::make_shared<Desktop>(&parts,&core),target=std::make_shared<Desktop>(&parts,&core);
 Page*page;Scene(){parts.owners={source,target};auto p=std::make_unique<Page>();page=p.get();p->delegate=source.get();
 p->state={"a","space"};source->tabs_.push_back(std::move(p));source->active_=page;source->regular_window_->tab_ids.insert("a");}
 ~Scene(){base::SingleThreadTaskRunner::GetCurrentDefault()->tasks.clear();}};
int main(){
 {Scene s;assert(s.target->ReceiveDraggedTab(*s.source,s.page));assert(s.core.saves==1&&s.target->tabs_.size()==1);
  assert(s.target->active_==s.page&&s.page->delegate==s.target.get()&&s.target->focuses==1);
  base::SingleThreadTaskRunner::GetCurrentDefault()->Drain();assert(s.source->closed);}
 {Scene s;s.core.fail=true;assert(!s.target->ReceiveDraggedTab(*s.source,s.page));assert(s.source->OwnsTab("a")&&s.core.saves==0&&s.target->tabs_.empty());}
 {Scene s;s.source->primary=true;assert(s.target->ReceiveDraggedTab(*s.source,s.page));
  base::SingleThreadTaskRunner::GetCurrentDefault()->Drain();assert(s.source->parked&&!s.source->closed&&s.source->close_checks==0&&s.target->OwnsTab("a"));}
 {Scene s;s.source->detached=true;assert(s.target->ReceiveDraggedTab(*s.source,s.page));
  base::SingleThreadTaskRunner::GetCurrentDefault()->Drain();assert(s.source->closed&&!s.source->parked&&s.source->close_checks==1);}
 {Scene s;s.source->close_allowed=false;assert(s.target->ReceiveDraggedTab(*s.source,s.page));
  base::SingleThreadTaskRunner::GetCurrentDefault()->Drain();assert(!s.source->closed&&s.source->close_checks==1&&s.source->canceled_restore==1);}

 for(int mode=0;mode<5;++mode){Scene s;s.target->prepare_hook=[&]{
   if(mode==0)s.source->alive=false;if(mode==1)s.target->alive=false;
   if(mode==2)s.page->frame.alive=false;if(mode==3)s.page->delegate=nullptr;if(mode==4)s.target->eligible=false;};
  assert(!s.target->ReceiveDraggedTab(*s.source,s.page));assert(s.core.saves==0&&s.target->tabs_.empty());}
 {Scene s;s.target->update_hook=[&]{s.page->alive=false;};assert(s.target->ReceiveDraggedTab(*s.source,s.page));assert(s.target->focuses==0&&s.target->active_==nullptr);}
 {Scene s;s.target->update_hook=[&]{s.page->frame.alive=false;};assert(s.target->ReceiveDraggedTab(*s.source,s.page));
  assert(s.target->focuses==0&&s.target->active_==s.page&&s.target->OwnsTab("a"));}
 {Scene s;s.source->update_hook=[&]{s.page->alive=false;};assert(s.target->ReceiveDraggedTab(*s.source,s.page));
  assert(s.target->active_==nullptr&&s.target->focuses==0);}
 {Scene s;s.source->update_hook=[&]{s.target->alive=false;};assert(s.target->ReceiveDraggedTab(*s.source,s.page));
  assert(s.target->active_==nullptr&&s.target->focuses==0);}

 {Scene s;s.source->detached=true;s.source->regular_window_->tab_ids.insert("unloaded");
  assert(s.target->ReceiveDraggedTab(*s.source,s.page));base::SingleThreadTaskRunner::GetCurrentDefault()->Drain();assert(!s.source->closed);}
 {Scene s;s.core.spaces[0].tabs={{"unloaded"}};assert(s.source->HasLogicalOwnedTabs());
  s.source->tabs_.clear();s.source->elsewhere.insert("unloaded");assert(!s.source->HasLogicalOwnedTabs());
  s.source->locked.insert("space");assert(s.source->HasLogicalOwnedTabs());}
 {Scene s;assert(s.target->ReceiveDraggedTab(*s.source,s.page));s.source->regular_window_->tab_ids.insert("new");
  s.source->detached=true;base::SingleThreadTaskRunner::GetCurrentDefault()->Drain();assert(!s.source->closed);}
}
""".replace("ACTUAL", actual)
        PEER.BASE.LinksSettingsTests.compile_run(self, source)

    def test_actual_subject_lease_and_exact_serial_invalidation(self):
        text = (ROOT / "platforms/windows/chromium/window.cc").read_text()
        actual = "\n".join(
            PEER.method(text, name)
            for name in (
                "bool CurrentTabWindowDrag(",
                "void RetireTabWindowDrag(",
                "void CancelTabWindowDrag(",
                "void ValidateTabWindowDrag(",
                "void RetireTabWindowDrags(",
                "bool CancelTabWindowDragForEscape(",
                "bool ReadTabWindowDropTarget(",
                "bool CommitTabWindowDrag(",
                "bool StartTabWindowDetach(",
                "uint64_t QueryTabWindowDetach(",
                "void CancelTabWindowDetach(",
                "bool InvokeTabWindowDetach(",
                "bool PreviewTabWindowDrag(",
                "void CaptureTabWindowSnapshot(",
            )
        )
        source = r"""
#include <cassert>
#include <algorithm>
#include <cstring>
#include <cstdint>
#include <functional>
#include <memory>
#include <map>
#include <limits>
#include <optional>
#include <ranges>
#include <string>
#include <utility>
struct Handle{int value;Handle(int v=0):value(v){}Handle(std::nullptr_t):value(0){}
 explicit operator bool()const{return value!=0;}friend bool operator==(Handle,Handle)=default;};
using HWND=Handle;struct Desktop{};struct WindowsWindow;
struct POINT{int x=0,y=0;};struct RECT{int left=0,top=0,right=0,bottom=0;};
bool EqualRect(const RECT*a,const RECT*b){return a->left==b->left&&a->right==b->right&&a->top==b->top&&a->bottom==b->bottom;}
using DWORD=unsigned long;constexpr int GA_ROOT=1,GW_HWNDNEXT=2,GA_ROOTOWNER=3;int hit_root=0;
constexpr int WM_KEYDOWN=100,VK_ESCAPE=27;struct MSG{HWND hwnd;int message,wParam;};
bool IsChild(HWND owner,HWND child){return owner==1&&child==4;}
bool GetWindowRect(HWND h,RECT*r){*r=h==1?RECT{0,0,100,100}:RECT{200,0,300,100};return true;}
bool PtInRect(const RECT*r,POINT p){return p.x>=r->left&&p.x<r->right&&p.y>=r->top&&p.y<r->bottom;}
HWND WindowFromPoint(POINT){return hit_root;}HWND GetAncestor(HWND h,int mode){return mode==GA_ROOTOWNER&&h==5?HWND(1):h;}
HWND GetWindow(HWND,int){return 0;}int GetWindowThreadProcessId(HWND h,DWORD*p){if(p)*p=h==10?2:1;return 1;}
DWORD GetCurrentProcessId(){return 1;}bool IsNativeOwner(HWND h,const wchar_t*){return h==66;}

namespace gfx {struct Point{Point(int,int){}};
struct Size{int w=0,h=0;Size(int x=0,int y=0):w(x),h(y){}int width()const{return w;}int height()const{return h;}bool IsEmpty()const{return w<=0||h<=0;}};
struct Rect{int x_=0,y_=0,w_=0,h_=0;Rect(int x=0,int y=0,int w=0,int h=0):x_(x),y_(y),w_(w),h_(h){}
 Size size()const{return {w_,h_};}int x()const{return x_;}int y()const{return y_;}int width()const{return w_;}int height()const{return h_;}};}
namespace base {template<class T>struct WeakPtr{T*p=nullptr;WeakPtr()=default;WeakPtr(T*v):p(v){}
 T*get()const{return p&&p->alive?p:nullptr;}T*operator->()const{return get();}T&operator*()const{return *get();}void reset(){p=nullptr;}explicit operator bool()const{return get();}};
template<class T>struct Factory{T*p;WeakPtr<T>GetWeakPtr(){return p;}};
template<class F,class...A>auto BindRepeating(F f,A...a){return std::bind_front(f,a...);}
template<class F,class...A>auto BindOnce(F f,A...a){return std::bind_front(f,a...);}
template<class F>auto BindPostTaskToCurrentDefault(F f){return f;}int Milliseconds(int v){return v;}
std::string ToLowerASCII(const std::string&s){return s;}
struct Uuid{bool valid;static Uuid ParseLowercase(const std::string&s){return {s=="11111111-1111-4111-8111-111111111111"};}bool is_valid()const{return valid;}};}
int foreground=1,capture=0;int GetForegroundWindow(){return foreground;}int GetCapture(){return capture;}
int GetCurrentThreadId(){return 1;}int SetForegroundWindow(HWND h){foreground=h.value;return 1;}
bool IsWindowVisible(HWND){return true;}bool IsWindowEnabled(HWND){return true;}bool IsIconic(HWND){return false;}
struct Widget {bool alive=true,closed=false;bool IsClosed(){return closed;}base::WeakPtr<Widget>GetWeakPtr(){return this;}};
struct NativeView{bool alive=true;NativeView*GetWeakPtrAsWindow(){return this;}};
struct View {NativeView own;NativeView*native=&own;int width=640,height=400,copies=0,timeout=0;gfx::Rect copied;gfx::Size output;
 NativeView*GetNativeView(){return native;}gfx::Rect GetViewBounds(){return {35,55,width,height};}
 template<class F>void CopyFromSurface(gfx::Rect from,gfx::Size to,int ms,F){++copies;copied=from;output=to;timeout=ms;}};
struct Page {bool alive=true,document=true;void*profile=this;View view;Desktop*delegate=nullptr;
 Desktop*GetDelegate(){return delegate;}base::WeakPtr<Page>GetWeakPtr(){return this;}
 View*GetRenderWidgetHostView(){return &view;}void*GetBrowserContext(){return profile;}};
namespace screenshot {
struct FullPage {
  static inline bool busy = false;
  static bool InFlight(Page&) { return busy; }
};
}
enum class TabWindowDragMode{kInside,kOutside,kForeignWindow,kRefused};
enum class PinnedSidebarAction{kSelect,kToggle};enum class SidebarRowKind{kRegular,kSplit,kPin};
struct Target{uint64_t ticket=9;bool local=true;PinnedSidebarAction action=PinnedSidebarAction::kSelect;
 SidebarRowKind kind=SidebarRowKind::kRegular;std::vector<int>group;base::WeakPtr<Page>page;bool Matches(const Target&o)const{return ticket==o.ticket;}};
struct Captured{Target target;bool current=true,unloaded=false;};
struct TabWindowDragDecision{uint64_t ticket=0;TabWindowDragMode mode=TabWindowDragMode::kInside;};
struct TabWindowDropTarget{char before_tab[37]{};uint64_t row_ticket=0;RECT screen_cue;};
struct Lease {Captured source;std::string ui_id="tab",space="space";base::WeakPtr<Widget>widget;base::WeakPtr<Page>selected;
 base::WeakPtr<View>unused;struct Native{void*p;Native(void*v=nullptr):p(v){}void*get()const{return p;}explicit operator bool()const{return p;}}native_view;
 void*profile=nullptr;HWND owner=1;void*context=nullptr;uint64_t serial=0,input=4;bool accepted=false,had_selection=true,from_menu=false;std::string tab="tab";
 uint64_t ticket=0;bool released=false;POINT point;TabWindowDragMode mode=TabWindowDragMode::kInside;
 base::WeakPtr<WindowsWindow>target;HWND target_owner=0;void*target_context=nullptr;
 uint64_t target_revision=1,target_input=4,before_ticket=9;std::string before;bool snapshot_requested=false;RECT screen_cue{};};
using TabWindowDrag=Lease;
struct Api {std::function<bool(HWND,void*,HWND,void*,uint64_t,const void*)>cue;
 std::function<bool(HWND,void*,uint64_t)>invalidate;
 struct CaptureCall{std::function<bool(HWND,void*,uint64_t,HWND,bool)>f;
 template<class F>CaptureCall&operator=(F value){f=value;return *this;}
 bool operator()(HWND h,void*c,uint64_t s,HWND cap,bool r){return f(h,c,s,cap,r);}
 bool operator()(HWND h,void*c,uint64_t s,std::nullptr_t,bool r){return f(h,c,s,0,r);}}captured;
 std::function<bool(HWND,void*,POINT,TabWindowDropTarget*)>target;};
struct WindowsWindow:Desktop{bool alive=true,supported=true,eligible=true;HWND host_=1;void*context=this;
 uint64_t tab_window_input_=4;Widget widget;Page page;std::unique_ptr<Widget,void(*)(Widget*)>renderer_{&widget,[](Widget*){}};
 struct Sidebar{std::string space="space";std::map<std::string,Target>targets;}pinned_sidebar_;
 uint64_t pinned_sidebar_ticket_=1;bool receive=true;int saves=0,presents=0;Page*selected=&page;
 std::optional<Lease>tab_window_drag_;Api*tab_window_drag_api_=nullptr;
 bool tab_window_drag_bound_=true;
 base::Factory<WindowsWindow>weak_factory_{this};
 uint64_t tab_window_drag_ticket_=10;bool profile_allowed=true,capture_allowed=true,can_open=true,start_allowed=false,immediate=false;
 int snapshots=0;std::vector<base::WeakPtr<WindowsWindow>>owners;
 int starts=0;bool last_menu=false;uint64_t last_serial=99;
 std::function<void()>open_hook;std::function<bool(Desktop*)>ready_current;std::function<void(bool)>ready_done;
 std::vector<base::WeakPtr<WindowsWindow>>RegularWindowOwners(){return owners;}
 std::optional<Captured>CurrentPinnedSplitSidebarSource(const char*id){auto i=pinned_sidebar_.targets.find(id);return i==pinned_sidebar_.targets.end()?std::nullopt:std::optional<Captured>(Captured{i->second});}
 void TabWindowSnapshotReady(uint64_t,const int&){}
 bool CanOpenNativeRegularChild(){if(open_hook)open_hook();return can_open;}
 std::optional<std::string>TabPlacementProfile(const std::string&,const char*){return profile_allowed?std::optional<std::string>("profile"):std::nullopt;}
 std::optional<Captured>CapturePinnedDragTarget(const Target&row,const std::string&){return capture_allowed?std::optional<Captured>(Captured{row}):std::nullopt;}
 bool SupportsRegularTabWindows(){return supported;}
 bool CurrentPinnedDragTarget(const Captured&s){return s.current&&page.document;}
 bool CanTransferRegularTab(Page*p){return eligible&&p==&page&&p->alive;}
 std::string SidebarPageTabID(Page*){return "tab";}Page*active(){return selected;}void*PinnedSettingsContext(){return context;}
 bool CanReceiveDraggedTab(Desktop&,Page*,const std::string& = {}){return receive;}
 bool ReceiveDraggedTab(Desktop&,Page*p,const std::string&){++saves;p->delegate=this;selected=p;return true;}
 bool IsPinnedRegularOwner(){return alive&&supported;}
 void PresentPreparedRegularTab(){++presents;}
 std::vector<int>GetSplitGroups(bool*complete){*complete=true;return {};}
 std::optional<Sidebar>ProjectPinnedSidebar(const std::vector<int>&,bool){return pinned_sidebar_;}
 const Target*PinnedSplitPlacementAnchor(const Sidebar&,const std::string&){return nullptr;}
 template<class F,class D>bool DetachRegularTab(Page*,uint64_t serial,gfx::Point,bool menu,F current,D done){
  if(!start_allowed)return false;++starts;last_menu=menu;last_serial=serial;ready_current=current;ready_done=done;
  if(immediate)done(true);return true;}
 void Start(){Lease l;l.source.target.page=&page;l.selected=&page;l.widget=&widget;l.native_view={page.view.GetNativeView()};
 l.profile=page.profile;l.context=context;l.serial=7;l.ticket=3;l.released=true;
 l.mode=TabWindowDragMode::kForeignWindow;tab_window_drag_=l;page.delegate=this;}
ACTUAL
};
int main(){
 WindowsWindow owner;owner.Start();assert(owner.CurrentTabWindowDrag());
 auto refuse=[](auto change){WindowsWindow w;w.Start();change(w);assert(!w.CurrentTabWindowDrag());};
 refuse([](auto&w){w.supported=false;});refuse([](auto&w){w.eligible=false;});
 refuse([](auto&w){w.page.document=false;});refuse([](auto&w){w.page.alive=false;});
 refuse([](auto&w){w.widget.closed=true;});refuse([](auto&w){w.context=nullptr;});
 refuse([](auto&w){w.page.profile=nullptr;});refuse([](auto&w){w.page.view.native=nullptr;});
 refuse([](auto&w){w.pinned_sidebar_.space="other";});
 owner.tab_window_drag_->accepted=true;owner.CancelTabWindowDrag(7);assert(owner.tab_window_drag_);
 WindowsWindow destination;destination.host_=2;foreground=2;assert(owner.CurrentTabWindowDrag(&destination));
 assert(!owner.CurrentTabWindowDrag());foreground=1;
 ++owner.tab_window_input_;assert(!owner.CurrentTabWindowDrag());--owner.tab_window_input_;
 capture=9;assert(!owner.CurrentTabWindowDrag(&destination));capture=0;
 int cleared=0,invalidated=0;Api api;
 api.cue=[&](auto,auto,auto,auto,auto,const void*){++cleared;assert(!owner.tab_window_drag_);return true;};
 api.invalidate=[&](auto,auto,uint64_t serial){++invalidated;assert(serial==7&&!owner.tab_window_drag_);
  owner.CancelTabWindowDrag(serial);owner.Start();owner.tab_window_drag_->serial=8;return true;};
 owner.tab_window_drag_api_=&api;owner.tab_window_drag_->target=&destination;
 owner.RetireTabWindowDrag(6,true);assert(owner.tab_window_drag_&&cleared==0);
 owner.RetireTabWindowDrag(7,true);assert(cleared==1&&invalidated==1&&owner.tab_window_drag_->serial==8);
 owner.CancelTabWindowDrag(7);assert(owner.tab_window_drag_->serial==8);
 owner.CancelTabWindowDrag(8);assert(!owner.tab_window_drag_&&invalidated==1);
 const std::string id="11111111-1111-4111-8111-111111111111";
 auto configure=[&](WindowsWindow&source,WindowsWindow&target,Api&callbacks){
  foreground=1;source.Start();target.host_=2;source.tab_window_drag_api_=&callbacks;target.tab_window_drag_api_=&callbacks;
  target.pinned_sidebar_.targets[id]=Target{};source.tab_window_drag_->target=&target;
  source.tab_window_drag_->target_owner=2;source.tab_window_drag_->target_context=target.context;
  source.tab_window_drag_->before=id;
  callbacks.captured=[](auto,auto,auto,auto,auto){return true;};
  callbacks.cue=[](auto,auto,auto,auto,auto,const void*){return true;};
  callbacks.target=[&](auto,auto,auto,TabWindowDropTarget*out){*out={};std::memcpy(out->before_tab,id.c_str(),37);out->row_ticket=9;return true;};
 };
 {WindowsWindow s,t;Api a;configure(s,t,a);TabWindowDropTarget drop;assert(s.ReadTabWindowDropTarget(t,{},&drop));
  a.target=[](auto,auto,auto,TabWindowDropTarget*out){std::memset(out->before_tab,'x',37);return true;};assert(!s.ReadTabWindowDropTarget(t,{},&drop));
  a.target=[](auto,auto,auto,TabWindowDropTarget*out){*out={};std::memcpy(out->before_tab,"malformed",10);return true;};assert(!s.ReadTabWindowDropTarget(t,{},&drop));}
 for(int failure=0;failure<6;++failure){WindowsWindow s,t;Api a;configure(s,t,a);
  if(failure==0)t.pinned_sidebar_.targets[id].ticket=10;
  if(failure==1)t.pinned_sidebar_.targets[id].kind=SidebarRowKind::kPin;
  if(failure==2)t.receive=false;
  if(failure==3)a.target=[&](auto,auto,auto,auto*){s.tab_window_drag_.reset();return true;};
  if(failure==4)t.alive=false;
  if(failure==5)t.pinned_sidebar_.targets[id].local=false;
  TabWindowDropTarget drop;assert(!s.ReadTabWindowDropTarget(t,{},&drop));}
 {WindowsWindow s,t;Api a;configure(s,t,a);assert(s.CommitTabWindowDrag(1,7,3));assert(t.saves==1&&t.presents==1&&foreground==2);}
 for(int failure=0;failure<4;++failure){WindowsWindow s,t;Api a;configure(s,t,a);
  a.cue=[&](auto,auto,auto,auto,auto,const void*){
   if(failure==0)s.page.document=false;if(failure==1)s.eligible=false;
   if(failure==2)++s.tab_window_input_;if(failure==3)t.context=nullptr;return true;};
  assert(!s.CommitTabWindowDrag(1,7,3));assert(t.saves==0&&t.presents==0);}
 for(HWND focused:{1,4,5}){
  WindowsWindow s,t;Api a;configure(s,t,a);int retired=0;int hidden=0;
  a.invalidate=[&](auto,auto,uint64_t n){assert(n==7);++retired;return true;};
  a.cue=[&](auto,auto,auto,auto,auto,const void*cue){assert(!cue);++hidden;return true;};
  assert(!s.CancelTabWindowDragForEscape({focused,WM_KEYDOWN,VK_ESCAPE}));
  s.tab_window_drag_->released=false;
  s.tab_window_drag_->accepted=true;assert(!s.CancelTabWindowDragForEscape({focused,WM_KEYDOWN,VK_ESCAPE}));
  s.tab_window_drag_->accepted=false;
  s.tab_window_drag_->owner=2;assert(!s.CancelTabWindowDragForEscape({focused,WM_KEYDOWN,VK_ESCAPE}));
  s.tab_window_drag_->owner=1;
  assert(!s.CancelTabWindowDragForEscape({2,WM_KEYDOWN,VK_ESCAPE}));
  foreground=2;assert(!s.CancelTabWindowDragForEscape({focused,WM_KEYDOWN,VK_ESCAPE}));foreground=1;
  assert(s.CancelTabWindowDragForEscape({focused,WM_KEYDOWN,VK_ESCAPE}));
  assert(!s.tab_window_drag_&&retired==1&&hidden==1);
  assert(!s.CommitTabWindowDrag(1,7,3)&&s.page.delegate==&s&&!t.saves&&!t.presents);
 }
 {WindowsWindow s,t;Api a;configure(s,t,a);int escapes=0;
  a.invalidate=[&](auto h,void*context,uint64_t n){assert(h==1&&context==s.context&&n==0);return ++escapes==1;};
  s.tab_window_drag_->from_menu=true;s.tab_window_drag_->serial=0;s.tab_window_drag_->released=false;
  assert(!s.CancelTabWindowDragForEscape({1,WM_KEYDOWN,VK_ESCAPE}));
  s.RetireTabWindowDrag(0,true);assert(!escapes);
  s.tab_window_drag_bound_=false;assert(!s.CancelTabWindowDragForEscape({1,WM_KEYDOWN,VK_ESCAPE}));
  s.tab_window_drag_bound_=true;
  assert(!s.CancelTabWindowDragForEscape({1,WM_KEYDOWN,0}));
  assert(!s.CancelTabWindowDragForEscape({2,WM_KEYDOWN,VK_ESCAPE}));
  assert(!escapes&&s.CancelTabWindowDragForEscape({4,WM_KEYDOWN,VK_ESCAPE}));
  assert(!s.CancelTabWindowDragForEscape({4,WM_KEYDOWN,VK_ESCAPE})&&escapes==2);
 }
 for(int loss=0;loss<3;++loss){
  WindowsWindow s,t;Api a;configure(s,t,a);t.owners={&s,&t};int retired=0;
  s.tab_window_drag_->released=false;
  a.invalidate=[&](auto,auto,uint64_t n){assert(n==7);++retired;return true;};
  if(loss==0)t.RetireTabWindowDrags();
  if(loss==1)t.alive=false;
  if(loss==2)t.context=nullptr;
  s.ValidateTabWindowDrag();
  assert(retired==1&&!s.tab_window_drag_&&!s.CommitTabWindowDrag(1,7,3));
  assert(s.page.delegate==&s&&!t.saves&&!t.presents);
 }
 for(int changed=0;changed<9;++changed){
  WindowsWindow s,t;Api a;configure(s,t,a);s.owners={&s,&t};hit_root=2;
  s.tab_window_drag_.reset();Target row;row.page=&s.page;s.pinned_sidebar_.targets["tab"]=row;
  TabWindowDragDecision held,up;const POINT point{250,50};s.start_allowed=true;
  assert(s.PreviewTabWindowDrag(1,"tab",9,7,point,0,false,&held));
  assert(held.mode==TabWindowDragMode::kForeignWindow&&held.ticket);
  if(changed==0)t.alive=false;
  if(changed==1)hit_root=10;
  if(changed==2)t.context=nullptr;
  if(changed==3)++t.pinned_sidebar_ticket_;
  if(changed==4)a.target=[](auto,auto,auto,TabWindowDropTarget*out){*out={};return true;};
  if(changed==7)a.target=[&](auto,auto,auto,TabWindowDropTarget*out){*out={};std::memcpy(out->before_tab,id.c_str(),37);
    out->row_ticket=9;out->screen_cue.top=80;return true;};
  if(changed<=4||changed==7){
   assert(!s.PreviewTabWindowDrag(1,"tab",9,7,point,0,true,&up));
   assert(!up.ticket&&!s.CommitTabWindowDrag(1,7,held.ticket));
   assert(s.page.delegate==&s&&!s.starts&&!t.saves&&!t.presents);
  }else{
   // A stationary release keeps the same row. A genuine final move can
   // select an append or a new window.
   if(changed==5)a.target=[](auto,auto,auto,TabWindowDropTarget*out){*out={};return true;};
   if(changed==6)hit_root=10;
   assert(s.PreviewTabWindowDrag(1,"tab",9,7,changed==8?point:POINT{250,60},0,true,&up));
   assert(up.ticket&&up.ticket!=held.ticket&&s.CommitTabWindowDrag(1,7,up.ticket));
   assert(s.starts==(changed==6)&&t.saves==(changed!=6)&&t.presents==(changed!=6));
  }
 }
 auto menu=[](WindowsWindow&s){foreground=1;capture=0;s.Start();s.tab_window_drag_.reset();
  Target row;row.page=&s.page;s.pinned_sidebar_.targets["tab"]=row;};
 {WindowsWindow s;menu(s);s.start_allowed=true;auto ticket=s.QueryTabWindowDetach(1,"tab",9);
  assert(ticket&&s.saves==0&&s.starts==0&&!s.tab_window_drag_->accepted);
  ++s.tab_window_input_;assert(s.InvokeTabWindowDetach(1,"tab",9,ticket));
  assert(s.starts==1&&s.last_menu&&s.last_serial==0&&s.ready_current(nullptr));
  s.CancelTabWindowDetach(ticket);assert(s.tab_window_drag_&&s.tab_window_drag_->accepted);
  auto old_current=s.ready_current;auto old_done=s.ready_done;s.RetireTabWindowDrag(0,false);
  auto next=s.QueryTabWindowDetach(1,"tab",9);assert(next!=ticket&&s.InvokeTabWindowDetach(1,"tab",9,next));
  assert(!old_current(nullptr));old_done(true);assert(s.tab_window_drag_&&s.tab_window_drag_->ticket==next);
  s.ready_done(true);assert(!s.tab_window_drag_);}
 {WindowsWindow s;menu(s);s.start_allowed=true;s.immediate=true;auto ticket=s.QueryTabWindowDetach(1,"tab",9);
  assert(s.InvokeTabWindowDetach(1,"tab",9,ticket)&&s.starts==1&&!s.tab_window_drag_);}
 {WindowsWindow s;menu(s);auto first=s.QueryTabWindowDetach(1,"tab",9),next=s.QueryTabWindowDetach(1,"tab",9);
  s.CancelTabWindowDetach(first);assert(s.tab_window_drag_->ticket==next);
  s.CancelTabWindowDetach(next);assert(!s.tab_window_drag_&&s.starts==0&&s.saves==0);}
 for(int failure=0;failure<7;++failure){WindowsWindow s;menu(s);s.start_allowed=true;auto ticket=s.QueryTabWindowDetach(1,"tab",9);assert(ticket);
  if(failure==0)s.page.document=false;if(failure==1)s.page.profile=nullptr;
  if(failure==2)++s.pinned_sidebar_.targets["tab"].ticket;if(failure==3)s.context=nullptr;
  if(failure==4)s.can_open=false;if(failure==5)foreground=2;if(failure==6)capture=7;
  assert(!s.InvokeTabWindowDetach(1,"tab",9,ticket)&&s.starts==0&&s.saves==0);}
 for(int failure=0;failure<4;++failure){WindowsWindow s;menu(s);s.start_allowed=true;auto ticket=s.QueryTabWindowDetach(1,"tab",9);
  s.open_hook=[&]{if(failure==0)s.page.document=false;if(failure==1)s.alive=false;if(failure==2)s.context=nullptr;if(failure==3)++s.tab_window_input_;};
  assert(!s.InvokeTabWindowDetach(1,"tab",9,ticket)&&s.starts==0);}
 {WindowsWindow s;menu(s);s.profile_allowed=false;assert(!s.QueryTabWindowDetach(1,"tab",9));}
 {WindowsWindow s;menu(s);s.pinned_sidebar_.targets["tab"].kind=SidebarRowKind::kPin;assert(!s.QueryTabWindowDetach(1,"tab",9));}
 {WindowsWindow s;s.Start();s.CancelTabWindowDetach(3);assert(s.tab_window_drag_&&!s.tab_window_drag_->from_menu);}
 {WindowsWindow s,t;Api a;configure(s,t,a);s.tab_window_drag_.reset();s.owners={&s,&t};
  Target row;row.page=&s.page;s.pinned_sidebar_.targets["tab"]=row;TabWindowDragDecision decision;
  assert(s.PreviewTabWindowDrag(1,"tab",9,7,{30,25},0,false,&decision));
  assert(decision.mode==TabWindowDragMode::kInside&&s.page.view.copies==0);
  a.target=[](auto,auto,auto,auto*){return false;};hit_root=2;
  assert(s.PreviewTabWindowDrag(1,"tab",9,7,{250,5},0,false,&decision));
  assert(decision.mode==TabWindowDragMode::kRefused&&decision.ticket==0&&s.page.view.copies==1);
  hit_root=9;assert(s.PreviewTabWindowDrag(1,"tab",9,7,{250,50},0,false,&decision));
  assert(decision.mode==TabWindowDragMode::kRefused&&s.page.view.copies==1);
  hit_root=10;assert(!s.PreviewTabWindowDrag(1,"tab",9,7,{250,50},0,true,&decision));
  assert(!s.CommitTabWindowDrag(1,7,decision.ticket)&&t.saves==0);
  a.target=[&](auto,auto,auto,TabWindowDropTarget*out){*out={};std::memcpy(out->before_tab,id.c_str(),37);out->row_ticket=9;return true;};
  hit_root=2;assert(s.PreviewTabWindowDrag(1,"tab",9,7,{250,50},0,false,&decision));
  assert(decision.mode==TabWindowDragMode::kForeignWindow&&decision.ticket&&s.page.view.copies==1);
  hit_root=1;assert(s.PreviewTabWindowDrag(1,"tab",9,7,{50,50},0,false,&decision));
  assert(decision.mode==TabWindowDragMode::kInside&&s.page.view.copies==1);
  s.page.document=false;assert(!s.PreviewTabWindowDrag(1,"tab",9,7,{250,5},0,false,&decision));}
 foreground=1;capture=0;
 for(auto size:std::vector<gfx::Size>{{1600,600},{600,1600},{641,403},{199,399}}){WindowsWindow s;s.Start();
  s.page.view.width=size.width();s.page.view.height=size.height();s.CaptureTabWindowSnapshot(7);auto&v=s.page.view;
  assert(v.copies==1&&v.timeout==150&&v.output.width()==320&&v.output.height()==200);
  assert(v.copied.x()>=0&&v.copied.y()==0&&v.copied.width()>0&&v.copied.height()>0);
  assert(v.copied.x()+v.copied.width()<=size.width()&&v.copied.height()<=size.height());
  assert(v.copied.x()==(size.width()-v.copied.width())/2);
  auto cross=static_cast<int64_t>(v.copied.width())*200-static_cast<int64_t>(v.copied.height())*320;
  assert(cross<320&&cross> -320); // At most one source-pixel rounding on the cropped axis.
  if(size.width()==1600)assert(v.copied.x()==320&&v.copied.width()==960&&v.copied.height()==600);
  if(size.height()==1600)assert(v.copied.width()==600&&v.copied.height()==375);
  s.CaptureTabWindowSnapshot(8);assert(v.copies==1);}
 {WindowsWindow s;s.Start();s.page.view.width=0;s.CaptureTabWindowSnapshot(7);assert(s.page.view.copies==0);}
 {WindowsWindow s;s.Start();screenshot::FullPage::busy=true;s.CaptureTabWindowSnapshot(7);
  assert(s.page.view.copies==0);screenshot::FullPage::busy=false;
  s.CaptureTabWindowSnapshot(7);assert(s.page.view.copies==1);}
}
""".replace("ACTUAL", actual)
        PEER.BASE.LinksSettingsTests.compile_run(self, source)


if __name__ == "__main__":
    unittest.main()

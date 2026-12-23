"""Run the private split dispatch, consent and duplicate methods with controlled host peers."""

import unittest
from pathlib import Path

from platforms.windows.Tests import links_settings_test
from platforms.windows.Tests.application_quit_test import body

NATIVE = Path(__file__).resolve().parents[1] / "chromium"


class PrivateSplitActionsTests(unittest.TestCase):
    def test_prepare_dispatch_consent_and_renderer_failure(self):
        private = (NATIVE / "pinned_private_tab_pages.h").read_text()
        ui = (NATIVE / "pinned_private_split.h").read_text()
        model = (NATIVE / "private_split_model.h").read_text()
        actions = (NATIVE / "ui_bridge.h").read_text()
        types = "\n".join(
            body(private, f"struct {name} {{") + ";" for name in ("PageIdentity", "SplitIntent", "CloseTransaction")
        )
        methods = [
            "uint64_t PrepareSplit(",
            "inline uint64_t PinnedPrivateTabPages::PrepareSplitIntent(",
            "inline bool PinnedPrivateTabPages::Matches(",
            "inline bool PinnedPrivateTabPages::CloseTargetMatches(",
            "inline bool PinnedPrivateTabPages::CommitSplit(",
            "inline bool PinnedPrivateTabPages::DuplicateSplitPane(",
            "inline std::unique_ptr<content::WebContents>\nPinnedPrivateTabPages::CreateProtectedPage(",
            "inline bool PinnedPrivateTabPages::BeginClose(",
            "inline void PinnedPrivateTabPages::CheckNextClose(",
            "inline void PinnedPrivateTabPages::CancelClose(",
            "inline void PinnedPrivateTabPages::BeforeUnloadFired(",
            "inline void PinnedPrivateTabPages::Retire(",
            "inline void PinnedPrivateTabPages::FinishRetirement(",
        ]
        logic = "\n".join(body(private, name).replace("PinnedPrivateTabPages::", "", 1) for name in methods)
        # Supply the default empty application fields explicitly for the host compiler.
        logic = logic.replace("whole_window, {}};", "whole_window, {}, 0, false, false, {}, {}, {}};")
        dispatch = "\n".join(
            body(ui, name).replace("PinnedPrivatePage::", "")
            for name in (
                "inline bool PinnedPrivatePage::SplitRow(",
                "inline uint64_t PinnedPrivatePage::PrepareSplitAction(",
                "inline bool PinnedPrivatePage::CommitSplitAction(",
            )
        )
        source = (
            FIXTURE.replace("SPLIT_REQUEST", body(model, "struct PrivateSplitRequest {") + ";")
            .replace("UI_ACTION", body(actions, "enum class PinnedSplitAction {") + ";")
            .replace("CLOSE_TYPES", types)
            .replace("TAB_METHODS", logic)
            .replace("DISPATCH", dispatch)
        )
        links_settings_test.LinksSettingsTests.compile_run(self, source)


FIXTURE = r"""
#include <algorithm>
#include <cassert>
#include <cstdint>
#include <functional>
#include <map>
#include <memory>
#include <optional>
#include <set>
#include <string>
#include <utility>
#include <vector>
#define FROM_HERE 0
namespace base {
struct Uuid {
  int number;
  Uuid(int value=0):number(value){}
  auto operator<=>(const Uuid&) const = default;
  bool is_valid() const {return number>0;}
  static Uuid ParseCaseInsensitive(const char* text){return *text-'0';}
};
template<class T> struct WeakPtr {
  T* object;
  WeakPtr(T* value=nullptr):object(value){}
  T* get()const{return object;}
  T* operator->()const{return object;}
  T& operator*()const{return *object;}
  explicit operator bool()const{return object;}
};
template<class T> struct Factory { T* owner; WeakPtr<T> GetWeakPtr(){return owner;} };
template<class T> struct OnceCallback {
  explicit operator bool()const{return false;}
  void Run(bool){assert(false);}
};
template<class... Args> auto BindOnce(Args... args){return std::bind_front(args...);}
template<class... Args> auto BindRepeating(Args... args){return std::bind_front(args...);}
struct SingleThreadTaskRunner {
  std::vector<std::function<void()>> tasks;
  static auto GetCurrentDefault(){static SingleThreadTaskRunner runner;return &runner;}
  bool PostTask(int,std::function<void()> action){tasks.push_back(std::move(action));return true;}
  void Drain(){while(!tasks.empty()){auto task=std::move(tasks.front());tasks.erase(tasks.begin());task();}}
};
}
void drain(){base::SingleThreadTaskRunner::GetCurrentDefault()->Drain();}
using GURL=std::string;
static bool can_create=true, can_protect=true;
namespace ui {enum {PAGE_TRANSITION_TYPED};}
namespace content {
struct Frame;
struct WeakDocumentPtr {Frame* frame;Frame* AsRenderFrameHostIfValid()const{return frame;}};
struct Frame {int marker=0;WeakDocumentPtr GetWeakDocumentPtr(){return {this};}};
struct NavigationController {
  struct LoadURLParams {GURL url; int transition_type=0; explicit LoadURLParams(GURL value):url(value){}};
};
struct WebContents {
  struct ScopedIgnoreInputEvents {
    int* held;
    explicit ScopedIgnoreInputEvents(int* count):held(count){++*held;}
    ScopedIgnoreInputEvents(ScopedIgnoreInputEvents&& old):held(std::exchange(old.held,nullptr)){}
    ~ScopedIgnoreInputEvents(){if(held)--*held;}
  };
  struct CreateParams {explicit CreateParams(int*){}};
  static std::unique_ptr<WebContents> Create(CreateParams){
    return can_create?std::make_unique<WebContents>():nullptr;
  }
  Frame original,replacement;
  Frame* live=&original;
  int* delegate=nullptr;
  bool pending=false;
  int input=0,prompts=0,closed=0,loads=0;
  GURL url="https://private.test/";
  ScopedIgnoreInputEvents IgnoreInputEvents(std::nullopt_t){return ScopedIgnoreInputEvents(&input);}
  base::WeakPtr<WebContents> GetWeakPtr(){return this;}
  bool IsBeingDestroyed()const{return false;}
  bool IsCrashed()const{return false;}
  void SetDelegate(int* value){delegate=value;}
  int* GetDelegate()const{return delegate;}
  Frame* GetPrimaryMainFrame(){return live;}
  const GURL& GetLastCommittedURL()const{return url;}
  WebContents& GetController(){return *this;}
  bool GetPendingEntry(){return pending;}
  bool NeedToFireBeforeUnloadOrUnloadEvents(){return true;}
  void DispatchBeforeUnload(bool){++prompts;}
  void ClosePage(){++closed;}
  void LoadURLWithParams(const NavigationController::LoadURLParams& load){assert(load.url==url);++loads;}
};
}
using PageType=content::WebContents;
using Id=base::Uuid;
using SplitSizing=int;
struct PreparedCloseKey {explicit operator bool()const{return false;}};
struct PinnedPrivateTab {Id id;GURL url;};
struct Group {Id id;std::vector<Id> panes;};
bool IsPinnedPrivateBrowserContext(int*){return true;}
template<class F> bool ProtectPinnedPrivatePage(PageType&, F){return can_protect;}
namespace tools {void PreparePage(PageType*){}}
SPLIT_REQUEST
UI_ACTION
struct PinnedPrivateTabPages {
  CLOSE_TYPES
  struct Tab {
    std::unique_ptr<PageType> page;
    Tab(base::WeakPtr<PinnedPrivateTabPages>,Id,std::unique_ptr<PageType> fresh):page(std::move(fresh)){}
  };
  struct Notice {std::shared_ptr<int> calls=std::make_shared<int>(0);void Run(int)const{++*calls;}};
  struct Callbacks {
    struct Split {
      bool grouped=true;
      int commits=0;
      uint64_t revision=7;
      explicit operator bool()const{return true;}
      bool Run(PrivateSplitRequest& request,bool save){
        if(!grouped||request.selected!=Id(1))return false;
        if(!save){request.revision=revision;return true;}
        if(request.revision!=revision)return false;
        if(request.operation==PrivateSplitRequest::kDuplicatePane)request.duplicate=4;
        ++commits;
        return true;
      }
    } split;
    bool mount=true;
    struct Permits {bool allowed=true;bool Run(Id,const GURL&){return allowed;}} permits_tab;
    struct Stamp {std::optional<std::string> Run(){return std::nullopt;}} application_quit_stamp;
    struct Single {bool Run(Id){assert(false);return false;}} commit_consented_close;
    struct Detach {explicit operator bool()const{return true;} void Run(PageType*){}} detach;
    Notice changed,close_refused,close_window;
  } callbacks_;
  struct View {PageType* web_contents(){return nullptr;}void SetWebContents(PageType*){}} *view_=nullptr;
  std::map<Id,std::unique_ptr<Tab>> pages_,retiring_;
  std::optional<CloseTransaction> close_;
  std::optional<SplitIntent> split_intent_,split_origin_;
  std::optional<Id> selected_=1;
  std::vector<PinnedPrivateTab> rows_;
  base::Factory<PinnedPrivateTabPages> weak_{this};
  uint64_t close_serial_=0,split_serial_=0;
  bool projection_failed_=false;
  int key_=1,owner=1,*delegate_=&owner,*profile_=&owner;
  PinnedPrivateTabPages(){
    for(int id:{1,2,3}){
      auto page=std::make_unique<PageType>();
      page->SetDelegate(delegate_);
      rows_.push_back({id,page->url});
      pages_.emplace(id,std::make_unique<Tab>(this,id,std::move(page)));
    }
  }
  Tab* Find(Id id)const{return pages_.contains(id)?pages_.at(id).get():nullptr;}
  PageType* Page(Id id)const{return Find(id)?Find(id)->page.get():nullptr;}
  PageType* selected(){return Page(*selected_);}
  std::optional<Id> selected_id(){return selected_;}
  bool busy()const{return close_.has_value()||projection_failed_;}
  bool OwnsPage(PageType*)const{return true;}
  bool OwnsWindow()const{return true;}
  bool CanInteract()const{return !busy();}
  bool CanInteractWithCommand()const{return CanInteract();}
  void CancelCommand(){}
  void CancelSplit(){}
  bool UseSplitOrigin(uint64_t){return false;}
  void CloseContents(PageType*){assert(false);}
  bool Permits(PageType*,const GURL&){return true;}
  bool RefreshSelection(){if(Find(4))selected_=4;return true;}
  bool MaterializeSplitRows(){assert(false);return false;}
  std::optional<std::vector<Group>> splits(){
    std::vector<Group> groups;
    if(callbacks_.split.grouped)groups.push_back({9,{2,3}});
    return groups;
  }
  TAB_METHODS
  void answer(PageType* page,bool proceed){
    bool fire=true;
    BeforeUnloadFired(page,proceed,&fire);
    assert(!fire);
    drain();
  }
};
struct Window {
  std::map<Id,uint64_t> split_rows_{{1,11},{2,12},{3,13}};
  PinnedPrivateTabPages tabs,*tabs_=&tabs;
  bool command_open_=false,split_command_=false;
  enum class Action{kNewTab};
  struct Board {void PreviewAdd(){}} *split_board_=nullptr;
  base::Factory<Window> weak_{this};
  void HandleTabbedWindowAction(Action){}
  void Focus(){}
  bool GetCapture(){return false;}
  bool SplitAvailable(){return tabs.CanInteract();}
  DISPATCH
  uint64_t prepare(PinnedSplitAction action,bool query=false){
    return PrepareSplitAction("2",12,action,"",query);
  }
};
int main(){
  using Action=PinnedSplitAction;
  for(bool approve:{false,true}){
    Window w;
    auto& tabs=w.tabs;
    auto* a=tabs.Page(2);
    auto* b=tabs.Page(3);
    const auto token=w.prepare(Action::kCloseGroup);
    assert(token&&w.CommitSplitAction(token));
    assert(a->input==1&&b->input==1&&!tabs.Page(1)->input);
    drain();
    assert(a->prompts==1&&b->prompts==0);
    tabs.answer(a,true);
    assert(b->prompts==1&&a->input==1&&b->input==1&&!a->closed);
    tabs.answer(b,approve);
    if(!approve){
      assert(!tabs.busy()&&!a->input&&!b->input&&!tabs.callbacks_.split.commits);
      assert(*tabs.callbacks_.close_refused.calls==1&&!a->closed&&!b->closed);
      assert(!w.CommitSplitAction(token));
    }else{
      assert(a->input==1&&b->input==1&&a->closed==1&&b->closed==1);
      tabs.Retire(tabs.close_serial_,2,a);
      assert(tabs.busy()&&b->input==1);
      tabs.Retire(tabs.close_serial_,3,b);
      assert(!tabs.busy()&&tabs.callbacks_.split.commits==1);
    }
  }
  for(int change=0;change<6;++change){
    Window w;
    auto& tabs=w.tabs;
    auto* page=tabs.Page(2);
    assert(!w.PrepareSplitAction("1",11,Action::kClosePane,"",false));
    const auto token=w.prepare(Action::kClosePane);
    assert(token&&w.prepare(Action::kCloseGroup,true));
    if(change==1)page->live=&page->replacement;
    if(change==2)page->pending=true;
    if(change==3)++tabs.callbacks_.split.revision;
    if(change==4)tabs.callbacks_.split.grouped=false;
    assert(w.CommitSplitAction(token)==(change==0||change==5));
    drain();
    if(change==0||change==5){
      assert(page->prompts==1&&!tabs.Page(3)->prompts);
      if(change==5)++tabs.callbacks_.split.revision;
      tabs.answer(page,true);
    }
    assert(tabs.callbacks_.split.commits==(change==0));
    assert(!w.CommitSplitAction(token));
    if(change!=0)assert(!tabs.busy()&&!page->closed);
  }
  for(int failure=0;failure<4;++failure){
    Window w;
    auto& tabs=w.tabs;
    const auto token=w.prepare(Action::kDuplicatePane);
    tabs.callbacks_.permits_tab.allowed=failure!=1;
    can_create=failure!=2;
    can_protect=failure!=3;
    assert(token&&w.CommitSplitAction(token)==(failure==0));
    assert(!tabs.busy()&&tabs.callbacks_.split.commits==(failure==0));
    if(!failure)assert(tabs.selected()==tabs.Page(4)&&tabs.Page(4)->loads==1);
    else assert(tabs.selected()==tabs.Page(1)&&!tabs.Find(4));
  }
}
"""

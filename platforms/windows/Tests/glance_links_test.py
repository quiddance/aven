"""Actual Glance/restore owning bodies against explicit disposable host peers.

No Windows/Chromium runtime, OS input, profile data or SDK is accessed.
"""

import importlib.util
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
SPEC = importlib.util.spec_from_file_location("links_peer_checks", Path(__file__).with_name("links_settings_test.py"))
BASE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(BASE)


def braces(text, start):
    first = text.index("{", start)
    depth = 1
    cursor = first + 1
    quote = None
    while depth:
        char = text[cursor]
        if quote:
            if char == "\\":
                cursor += 2
                continue
            if char == quote:
                quote = None
        elif text.startswith("//", cursor):
            cursor = text.index("\n", cursor)
            continue
        elif char in "\"'":
            quote = char
        elif char == "{":
            depth += 1
        elif char == "}":
            depth -= 1
        cursor += 1
    return first, cursor


def method(text, signature):
    start = text.index(signature)
    _, end = braces(text, start)
    return text[start:end]


def lambda_body(text, field):
    start = re.search(r"result->" + field + r"\s*=", text).start()
    begin = text.index("[](", start) + 2
    cursor = begin + 1
    depth = 1
    while depth:
        depth += (text[cursor] == "(") - (text[cursor] == ")")
        cursor += 1
    first, last = braces(text, cursor)
    return text[first:last]


class GlanceLinksTests(unittest.TestCase):
    def compile_run(self, source):
        BASE.LinksSettingsTests.compile_run(self, source)

    def test_saved_ordinary_close_requires_an_unchanged_row_and_no_document(self):
        desktop = (ROOT / "platforms/desktop/chromium/desktop.cc").read_text()
        close = method(desktop, "void Desktop::CloseSavedRegularTab(")
        peers = r"""
#include <cassert>
#include <memory>
#include <optional>
#include <string>
#include <utility>
namespace base {
struct Uuid {
  static Uuid GenerateRandomV4() { return {}; }
  std::string AsLowercaseString() const { return "operation"; }
};
}
struct Workspace {
  bool refused = false, changed = false, approved = false;
  int begun = 0, finished = 0;
  bool SupportsTabClose() const { return true; }
  std::pair<std::string, std::u16string> BeginTabClose(int*, std::string id, std::string op) {
    assert(id == "tab" && op == "operation");
    ++begun;
    return {"token", {}};
  }
  std::u16string FinishTabClose(int*, std::string id, std::string op, std::string token, bool allow) {
    assert(id == "tab" && op == "operation" && token == "token");
    ++finished;
    approved = allow;
    return refused ? u"could not save" : u"";
  }
  int Space(std::string, int*) { return 42; }
};
struct Desktop {
  struct SavedRegularTab {
    std::string space = "space", id = "tab", profile = "profile", raw_url = "https://owned.test";
    bool operator==(const SavedRegularTab&) const = default;
  };
  SavedRegularTab row;
  std::string active_space_id_ = "space";
  Workspace store;
  Workspace* swift_workspace_ = &store;
  std::unique_ptr<int> regular_window_;
  struct Weak { bool GetWeakPtr() { return true; } } weak_;
  bool active_ = false, eligible = true, absent = true, foreground = true;
  int updates = 0, restored = 0, notified = 0, errors = 0;
  bool CanSwitchSpace() { return true; }
  bool RegularWindowHasForeground() { return foreground; }
  bool CanTraversePageFocus() { return true; }
  bool RegularBrowsingContainerAvailable() { return true; }
  bool CanSelectSavedRegularTab(std::string, bool*, bool pinned, std::optional<SavedRegularTab>* result) {
    assert(!pinned);
    if (eligible) *result = row;
    return true;
  }
  bool SavedTabPageAbsent(std::string id, bool restoring, void* page) {
    assert(id == "tab" && !restoring && !page);
    return absent && !(store.begun && store.changed);
  }
  void ShowRegularTabCloseError(std::u16string error) { assert(!error.empty()); ++errors; }
  void NotifyOtherWindowOfWorkspaceChange() { ++notified; }
  void RestoreSpace(int state, bool focus) { assert(state == 42 && !focus); ++restored; }
  void Update() { ++updates; }
  void CloseSavedRegularTab(const SavedRegularTab&);
};
"""
        cases = r"""
int main() {
  const Desktop::SavedRegularTab original;
  for (int i = 0; i != 6; ++i) {
    Desktop d;
    if (i == 0) d.row.raw_url += "/";
    if (i == 1) d.row.profile = "new profile";
    if (i == 2) d.row.space = "different";
    if (i == 3) d.absent = false;
    if (i == 4) d.eligible = false;
    if (i == 5) d.foreground = false;
    d.CloseSavedRegularTab(original);
    assert(!d.store.begun && !d.updates);
  }
  Desktop racing;
  racing.store.changed = true;
  racing.CloseSavedRegularTab(original);
  assert(racing.store.finished == 1 && !racing.store.approved && !racing.notified);
  Desktop failed;
  failed.store.refused = true;
  failed.CloseSavedRegularTab(original);
  assert(failed.errors == 1 && !failed.updates && !failed.restored);
  for (bool active : {false, true}) {
    Desktop d;
    d.active_ = active;
    d.CloseSavedRegularTab(original);
    assert(d.store.approved && d.store.finished == 1 && d.notified == 1);
    assert(d.updates == 1 && d.restored == !active);
  }
}
"""
        self.compile_run(peers + close + cases)

    def test_actual_restore_custody_blocks_other_owner_until_retirement_and_prepares_mapped_profile(self):
        desktop = (ROOT / "platforms/desktop/chromium/desktop.cc").read_text()
        pending = method(desktop, "bool Desktop::HasPendingTabRestore(")
        adoption = method(desktop, "base::ScopedClosureRunner Desktop::AcquirePinnedGlanceAdoption(")
        restore = method(desktop, "void Desktop::RestoreSpace(")
        restore_start = desktop.index("void Desktop::RestoreTab(")
        first, _ = braces(desktop, restore_start)
        guard = desktop[first + 1 : desktop.index("  const auto owner =", first)]
        prepare = lambda_body(desktop, "prepare")
        save = lambda_body(desktop, "save")
        publish = lambda_body(desktop, "publish")
        peers = (
            r"""
#include <algorithm>
#include <cassert>
#include <cstdint>
#include <cstring>
#include <functional>
#include <map>
#include <memory>
#include <optional>
#include <set>
#include <string>
#include <string_view>
#include <tuple>
#include <utility>
#include <vector>
#define BUILDFLAG(x) 1
namespace base {
template<class>class OnceCallback;
template<class R,class...A>class OnceCallback<R(A...)>{
 struct Call{virtual~Call()=default;virtual R Run(A...)=0;};template<class F>struct Fn:Call{F f;explicit Fn(F value):f(std::move(value)){}R Run(A...a)override{return f(std::move(a)...);}};
 std::unique_ptr<Call> call;
 public:OnceCallback()=default;template<class F>OnceCallback(F f):call(std::make_unique<Fn<F>>(std::move(f))){}
 OnceCallback(OnceCallback&&)=default;OnceCallback&operator=(OnceCallback&&)=default;explicit operator bool()const{return !!call;}
 R Run(A...a){auto held=std::move(call);return held->Run(std::move(a)...);}
};
template<class F,class...A>auto BindOnce(F f,A...a){return [f,args=std::make_tuple(std::move(a)...)](auto...rest)mutable{return std::apply([&](auto...bound){return f(std::move(bound)...,std::move(rest)...);},std::move(args));};}
class ScopedClosureRunner{OnceCallback<void()> held;
 public:ScopedClosureRunner()=default;template<class F>explicit ScopedClosureRunner(F f):held(std::move(f)){}
 ScopedClosureRunner(ScopedClosureRunner&&)=default;ScopedClosureRunner&operator=(ScopedClosureRunner&& other){RunAndReset();held=std::move(other.held);return *this;}
 ~ScopedClosureRunner(){RunAndReset();}void RunAndReset(){if(held)std::move(held).Run();}explicit operator bool()const{return !!held;}
};
std::u16string UTF8ToUTF16(const char* text){std::u16string result;while(*text)result+=*text++;return result;}
}
namespace content{struct WebContents;}
struct TabState{std::string id,space_id;static TabState* Get(content::WebContents*);};
namespace content{struct WebContents{TabState state;};}
TabState*TabState::Get(content::WebContents*page){return &page->state;}
struct WorkspaceSpace{struct Tab{std::string id,profile_id,url;std::u16string title;bool selected=false,pending_web_navigation=true;std::string raw_url;bool folio=false;};std::string space_id="space",profile_id="base";std::vector<Tab>tabs;};
struct Profile{bool ShutdownStarted()const{return false;}bool IsRegularProfile()const{return true;}bool IsOffTheRecord()const{return false;}};
struct RegularWindow{std::shared_ptr<int>handle=std::make_shared<int>(1);};
struct Desktop;
struct Parts {
  struct WindowRef {
    std::weak_ptr<Desktop> owner;
    explicit operator bool() const { return !owner.expired(); }
    Desktop* get() const { return owner.lock().get(); }
  };
  std::vector<std::shared_ptr<Desktop>> owners;
  auto ObservedRegularWindows() { return owners; }
  auto Windows() {
    std::vector<WindowRef> refs{{}};  // Skip a retired window before the live ones.
    for (const auto& owner : owners)
      refs.push_back({owner});
    return refs;
  }
  std::shared_ptr<Desktop> RetainRegisteredWindow(Desktop*);
};
struct Workspace{WorkspaceSpace space;WorkspaceSpace Space(const std::string&,RegularWindow*){return space;}bool Select(int,const std::string& id,RegularWindow*){for(auto&tab:space.tabs)tab.selected=tab.id==id;return true;}};
constexpr int AVEN_WORKSPACE_SELECT_TAB=3;
inline unsigned loads=0,ready_calls=0;inline bool valid=true,write_refused=false;inline std::function<void()>on_save;
struct Desktop:std::enable_shared_from_this<Desktop>{
 Parts*parts_;std::set<std::string,std::less<>>restoring_tab_ids_,glance_adoptions_;std::vector<std::unique_ptr<content::WebContents>>tabs_;
 struct Weak{Desktop*value;Desktop*GetWeakPtr()const{return value;}}weak_{this};
 bool regular_restore_busy_=false,presenting_regular_restore_=false;content::WebContents*active_=nullptr;
 std::string active_space_id_="space",space_profile_id_="base";std::shared_ptr<Workspace>swift_workspace_;std::unique_ptr<RegularWindow>regular_window_;
 std::set<std::string>loaded{"base"};Profile context;base::OnceCallback<void(std::string)>profile_ready;std::vector<std::string>requested;
 static inline bool quitting=false;static bool ApplicationQuitPending(){return quitting;}
 explicit Desktop(Parts*parts,std::shared_ptr<Workspace>workspace):parts_(parts),swift_workspace_(workspace){}
 bool CanTraversePageFocus()const{return true;}
 bool minimized=false,enabled=true;
 bool RegularBrowsingContainerAvailable()const{return !minimized;}
 bool CanRestoreGlanceDestination()const{return minimized&&enabled;}
 bool IsWorkspaceProfileAccessible(const std::string&)const{return true;}bool IsRegularChild()const{return false;}bool SupportsMultipleRegularWindows()const{return true;}
 bool OwnsTab(std::string_view id)const{return std::ranges::any_of(tabs_,[&](auto& p){return p->state.id==id;});}
 bool TabInOtherWindow(const std::string& id)const{for(auto&owner:parts_->owners)if(owner.get()!=this&&owner->OwnsTab(id))return true;return false;}
 bool HasPendingTabRestore(std::string_view)const;base::ScopedClosureRunner AcquirePinnedGlanceAdoption(const std::string&);
 void RestoreSpace(const WorkspaceSpace&,bool);
 void RestoreTab(const std::string& id,const std::string&space,const std::string&,const std::string&raw_url,const std::u16string&,bool selected,bool){
"""
            + guard
            + r"""
  assert(raw_url=="https://owned.test");
  ++loads;auto page=std::make_unique<content::WebContents>();page->state={id,space};if(selected)active_=page.get();tabs_.push_back(std::move(page));
 }
 void SpaceChanged(){}void Update(){}void FocusActive(bool){}void ActivateRegularWindow(){}
 Profile*LoadedProfile(const std::string& id){return loaded.contains(id)?&context:nullptr;}
 std::optional<std::vector<std::string>>PendingProfiles(const WorkspaceSpace& space){for(const auto&tab:space.tabs)if(!loaded.contains(tab.profile_id))return std::vector<std::string>{tab.profile_id};return std::vector<std::string>{};}
 void SelectSpace(const std::string& id,bool){active_space_id_=id;}
 void NotifyOtherWindowOfWorkspaceChange(){for(auto&owner:parts_->owners)if(owner.get()!=this)owner->RestoreSpace(swift_workspace_->space,false);}
 void PreparePinnedGlanceDestination(const std::string&,base::OnceCallback<void(std::string)>done){std::move(done).Run({});}
 void LoadWorkspaceProfiles(std::vector<std::string>pending,base::OnceCallback<void(std::string)>done){requested=pending;if(pending.empty())std::move(done).Run({});else profile_ready=std::move(done);}
};
std::shared_ptr<Desktop>Parts::RetainRegisteredWindow(Desktop* owner){for(auto&candidate:owners)if(candidate.get()==owner)return candidate;return {};}
struct State{std::shared_ptr<Parts>parts;std::shared_ptr<Workspace>workspace;bool retired=false,promoted=false;};
using Visitor=void(*)(void*,const char*,const char*,const char*,const char*,const char*);
struct LinksSettingsCore{void*workspace=nullptr;int(*reload_visit)(void*,void*,Visitor);char*(*reload_save)(void*,void*,char**);int(*reload_rollback)(void*);int(*reload_ready)(void*);void(*dispose)(char*);};
"""
            + pending
            + "\n"
            + adoption
            + "\n"
            + restore
            + r"""
void Prepare(std::shared_ptr<State>state,std::shared_ptr<void>plan,LinksSettingsCore core,std::string target,std::string profile,base::OnceCallback<void(std::shared_ptr<Desktop>,std::string)>done)
"""
            + prepare
            + r"""
std::pair<std::string,std::u16string>Save(std::shared_ptr<State>state,std::shared_ptr<void>plan,LinksSettingsCore core,std::shared_ptr<std::string>saved,std::shared_ptr<base::ScopedClosureRunner>custody,std::string pending_id,std::shared_ptr<Desktop>destination)
"""
            + save
            + r"""
bool Publish(std::shared_ptr<State>state,std::shared_ptr<void>plan,LinksSettingsCore core,std::string target,std::string profile,std::shared_ptr<std::string>saved,std::shared_ptr<base::ScopedClosureRunner>custody,std::shared_ptr<Desktop>destination)
"""
            + publish
            + r"""
int main(){
 auto parts=std::make_shared<Parts>();auto workspace=std::make_shared<Workspace>();auto first=std::make_shared<Desktop>(parts.get(),workspace),other=std::make_shared<Desktop>(parts.get(),workspace);parts->owners={first,other};
 auto state=std::make_shared<State>();state->parts=parts;state->workspace=workspace;auto plan=std::static_pointer_cast<void>(workspace);auto saved=std::make_shared<std::string>();auto custody=std::make_shared<base::ScopedClosureRunner>();
 LinksSettingsCore core{workspace.get(),+[](void*,void*,Visitor){return valid?1:0;},+[](void* value,void*,char**)->char*{if(write_refused)return nullptr;auto&space=static_cast<Workspace*>(value)->space;space.tabs.push_back({"row","mapped","https://owned.test/",u"Owned",false,true,"https://owned.test"});if(on_save)on_save();auto*id=new char[4];std::memcpy(id,"row",4);return id;},+[](void*){return 1;},+[](void*){++ready_calls;return valid?1:0;},+[](char*value){delete[]value;}};
 // A native tab must never reach the renderer restore path.
 WorkspaceSpace native;native.tabs.push_back({"native","base","",u"Drawing",true,false,"",true});
 first->RestoreSpace(native,false);
 assert(!loads&&!first->active_);
 // Acquiring custody precedes restoration. A disabled window still cannot
 // be used and an existing adoption cannot be reserved a second time.
 first->minimized=true;
 first->enabled=false;
 assert(!first->AcquirePinnedGlanceAdoption("preview"));
 first->enabled=true;
 auto lease=first->AcquirePinnedGlanceAdoption("preview");
 assert(lease&&!first->AcquirePinnedGlanceAdoption("preview"));
 lease.RunAndReset();
 first->minimized=false;
 unsigned prepared=0;Prepare(state,plan,core,"space","mapped",[&](auto destination,std::string error){assert(destination==first&&error.empty());++prepared;});
 assert(prepared==0&&first->requested==std::vector<std::string>{"mapped"}&&loads==0);
 first->loaded.insert("mapped");std::move(first->profile_ready).Run({});assert(prepared==1);
 first->loaded.erase("mapped");Prepare(state,plan,core,"space","mapped",[&](auto destination,std::string error){assert(!destination&&!error.empty());++prepared;});valid=false;first->loaded.insert("mapped");std::move(first->profile_ready).Run({});assert(prepared==2&&loads==0);valid=true;
 on_save=[&]{other->RestoreSpace(workspace->space,false);assert(loads==0);};
 auto result=Save(state,plan,core,saved,custody,"row",first);assert(result.first=="row"&&*custody&&first->glance_adoptions_.contains("row"));
 other->RestoreSpace(workspace->space,false);first->RestoreSpace(workspace->space,false);assert(loads==0);
 assert(!Publish(state,plan,core,"space","mapped",saved,custody,first)&&loads==0&&ready_calls==0&&*custody);
 state->retired=true;assert(Publish(state,plan,core,"space","mapped",saved,custody,first));assert(loads==1&&ready_calls==1&&!*custody&&first->glance_adoptions_.empty());
 other->RestoreSpace(workspace->space,false);first->RestoreSpace(workspace->space,false);assert(loads==1);
 // A save refusal releases only its exact reservation and creates no page.
 auto saved2=std::make_shared<std::string>();auto custody2=std::make_shared<base::ScopedClosureRunner>();write_refused=true;state->retired=false;
 assert(Save(state,plan,core,saved2,custody2,"refused",first).first.empty());assert(!*custody2&&!first->HasPendingTabRestore("refused")&&loads==1);
 parts->owners.clear();
}
"""
        )
        self.compile_run(peers)

    def test_complete_native_reload_and_promotion_bodies(self):
        native = (ROOT / "platforms/windows/chromium/window.cc").read_text()
        signatures = (
            "void WindowsWindow::PinnedGlanceController::Retire(",
            "bool WindowsWindow::PinnedGlanceController::ResumeReloadPreview(",
            "void WindowsWindow::PinnedGlanceController::BeginReload(",
            "void WindowsWindow::PinnedGlanceController::ReloadConfirmed(",
            "void WindowsWindow::PinnedGlanceController::ReloadDestinationReady(",
            "void WindowsWindow::PinnedGlanceController::ReloadPrepared(",
            "void WindowsWindow::PinnedGlanceController::CancelReload(",
            "void WindowsWindow::PinnedGlanceController::Promote(",
            "void WindowsWindow::PinnedGlanceController::DestinationReady(",
            "void WindowsWindow::PinnedGlanceController::ProfilesReady(",
            "bool WindowsWindow::PinnedGlanceController::StageDestination(",
            "bool WindowsWindow::PinnedGlanceController::RollbackDestination(",
            "void WindowsWindow::PinnedGlanceController::FinishPromotion(",
        )
        actual = "\n".join(method(native, signature) for signature in signatures)
        peers = r"""
#include <algorithm>
#include <cassert>
#include <cstdint>
#include <functional>
#include <iostream>
#define LOG(x) std::cerr
#include <limits>
#include <map>
#include <memory>
#include <optional>
#include <string>
#include <tuple>
#include <utility>
#include <vector>
#include "platforms/desktop/chromium/prepared_close.h"
#define FROM_HERE 0
using HWND=int; inline HWND foreground=10; inline HWND GetForegroundWindow(){return foreground;}inline bool GetCapture(){return false;}inline unsigned requests=0;inline bool enabled=true,grant=true;
inline bool IsWindowEnabled(HWND){return enabled;}
constexpr int GW_OWNER=4;
inline int preview_owner=11;
inline bool visible=true,closed=false;
inline std::function<void()> on_foreground,on_close;
int GetWindow(HWND w,int type){assert(w==10&&type==GW_OWNER);return preview_owner;}
bool IsWindowVisible(HWND){return visible;}
bool IsWindow(HWND){return !closed;}
bool IsIconic(HWND){return false;}
bool PinnedGlancePopupsClear(HWND){return true;}
inline bool minimized=false,restore=true;inline unsigned restores=0;
constexpr int SW_SHOWNOACTIVATE=4;
void ShowWindow(HWND target,int how){
 assert(target==20&&foreground==10&&how==SW_SHOWNOACTIVATE);
 ++restores;if(restore)minimized=false;
}
inline bool SetForegroundWindow(HWND value){++requests;if(grant)foreground=value;if(on_foreground)on_foreground();return grant;}
namespace base {
template<class T>class WeakPtr {T* value=nullptr;public:WeakPtr()=default;WeakPtr(std::nullptr_t){}WeakPtr(T* v):value(v){}T*get()const{return value;}T*operator->()const{return value;}explicit operator bool()const{return value;} };
template<class>class OnceCallback;template<class R,class...A>class OnceCallback<R(A...)>{struct Call{virtual~Call()=default;virtual R Run(A...)=0;};template<class F>struct Fn:Call{F f;explicit Fn(F value):f(std::move(value)){}R Run(A...a)override{return f(std::move(a)...);}};std::unique_ptr<Call> call;public:OnceCallback()=default;template<class F>OnceCallback(F f):call(std::make_unique<Fn<F>>(std::move(f))){}OnceCallback(OnceCallback&&)=default;OnceCallback&operator=(OnceCallback&&)=default;explicit operator bool()const{return !!call;}R Run(A...a){auto held=std::move(call);return held->Run(std::move(a)...);}};
template<class>struct RepeatingCallback;template<class R,class...A>struct RepeatingCallback<R(A...)>{std::function<R(A...)> value;RepeatingCallback()=default;template<class F>RepeatingCallback(F f):value(std::move(f)){}explicit operator bool()const{return !!value;}R Run(A...a)const{return value(std::move(a)...);}};
template<class F,class...A>auto BindOnce(F f,A...a){return [f,args=std::make_tuple(std::move(a)...)](auto...rest)mutable{return std::apply([&](auto...bound){return f(std::move(bound)...,std::move(rest)...);},std::move(args));};}
class ScopedClosureRunner{OnceCallback<void()> held;public:ScopedClosureRunner()=default;template<class F>explicit ScopedClosureRunner(F f):held(std::move(f)){}ScopedClosureRunner(ScopedClosureRunner&&)=default;ScopedClosureRunner&operator=(ScopedClosureRunner&& other){RunAndReset();held=std::move(other.held);return *this;}~ScopedClosureRunner(){RunAndReset();}void RunAndReset(){if(held)std::move(held).Run();}explicit operator bool()const{return !!held;}};
inline std::u16string UTF8ToUTF16(const std::string&text){return {text.begin(),text.end()};}inline std::wstring UTF16ToWide(const std::u16string&text){return {text.begin(),text.end()};}
struct SingleThreadTaskRunner{static auto GetCurrentDefault(){static SingleThreadTaskRunner result;return &result;}std::vector<OnceCallback<void()>> pending;template<class F>void PostTask(int,F f){pending.emplace_back(std::move(f));}void Drain(){while(!pending.empty()){auto call=std::move(pending.front());pending.erase(pending.begin());std::move(call).Run();}}};
}
using aven::PreparedCloseKey;
struct GURL{std::string value="https://owned.test/";std::string spec()const{return value;}bool operator==(const GURL&)const=default;};
namespace content{struct WebContents{void SetDelegate(void*){}void*context=nullptr;base::WeakPtr<WebContents>GetWeakPtr(){return this;}void*GetBrowserContext(){return context;}int IgnoreInputEvents(std::nullopt_t){return 1;}};}
struct Widget{bool closed=false,visible=true;base::WeakPtr<Widget>GetWeakPtr(){return this;}bool IsClosed()const{return closed;}bool IsVisible()const{return visible;}void Hide(){visible=false;}void ShowInactive(){visible=true;}};
struct Web{content::WebContents*page=nullptr;content::WebContents*web_contents(){return page;}void SetWebContents(content::WebContents*p){page=p;}std::unique_ptr<int>DisconnectWebContentsAccessibility(){return std::make_unique<int>(1);}};
struct Desktop{virtual~Desktop()=default;};
struct PinnedGlancePromotion{std::shared_ptr<Desktop>destination;std::string url="https://owned.test/";uint64_t workspace_revision=1,rows_revision=1,navigation_revision=1;};
struct PinnedGlanceReload{std::u16string title=u"Mapped";base::RepeatingCallback<bool()>valid; base::RepeatingCallback<void(base::OnceCallback<void(std::shared_ptr<Desktop>,std::string)>)>prepare;base::RepeatingCallback<std::pair<std::string,std::u16string>(std::shared_ptr<Desktop>)>save;base::RepeatingCallback<bool()>undo;base::RepeatingCallback<bool(std::shared_ptr<Desktop>)>publish;};
struct DestinationSource{};
struct Target{std::string id="space";bool enabled=true;};
struct Session{base::RepeatingCallback<std::vector<Target>()>targets=[](){return std::vector<Target>{{}};};std::string id="source";void*profile=nullptr;base::RepeatingCallback<std::shared_ptr<PinnedGlanceReload>(std::string)>reload_target;base::RepeatingCallback<void(DestinationSource,base::OnceCallback<void(bool)>)>create_destination;base::RepeatingCallback<void(PinnedGlancePromotion,DestinationSource,base::OnceCallback<void(bool)>)>reopen_destination;base::RepeatingCallback<std::optional<PinnedGlancePromotion>(std::string)>prepare;base::RepeatingCallback<std::pair<std::string,std::u16string>(PinnedGlancePromotion)>commit;};
struct Key{uint64_t generation=7;int window=11;bool operator==(const Key&)const=default;};
struct PreviewKey{
 Key source;
 struct View{uint64_t generation=8;int window=10,owner=11;bool operator==(const View&)const=default;}view;
 bool operator==(const PreviewKey&)const=default;
};
struct LinksUI{
 bool close_preview(void*,PreviewKey){closed=true;if(on_close)on_close();return true;}
bool(*confirm_reload)(DestinationSource,const wchar_t*,void*,void(*)(void*,bool),void(*)(void*,bool));void(*cancel_reload)(void*);};
struct WindowsWindow:Desktop{
 struct PinnedGlanceController;
 struct Pane{std::unique_ptr<Web>web=std::make_unique<Web>();};std::vector<Pane>panes_{2};std::unique_ptr<Widget>renderer_=std::make_unique<Widget>();struct Surface{bool access_parked=false;};std::unique_ptr<Surface>pinned_quick_view_surface_;
 HWND host_=20;bool command_open_=false,pinned_library_=false,available=true,registered=true;content::WebContents*active_page=nullptr;unsigned adopted=0,finished=0,warnings=0,leases=0;bool adoption_fails=false,finish_fails=false;
 bool RegularBrowsingContainerAvailable()const{return available&&!minimized;}
 bool CanRestoreGlanceDestination()const{return available&&minimized&&enabled;}
 bool IsPinnedRegularOwner()const{return registered;}struct { HWND window{}; } private_key_;void ShowRegularWindowWarning(const char16_t*,const char16_t*){++warnings;}void PreparePinnedGlanceDestination(std::string,base::OnceCallback<void(std::string)>done){std::move(done).Run({});}
 base::ScopedClosureRunner AcquirePinnedGlanceAdoption(std::string){++leases;return base::ScopedClosureRunner([this]{--leases;if(switch_away)foreground=30;});}
 bool AdoptPinnedGlancePage(PinnedGlancePromotion,std::string,std::unique_ptr<content::WebContents>&page){if(adoption_fails)return false;++adopted;active_page=page.release();return true;}
 bool FinishPinnedGlancePage(PinnedGlancePromotion,std::string,content::WebContents*){++finished;return !finish_fails;}content::WebContents*active()const{return active_page;}void ActivateRegularWindow(){}
 unsigned focused=0;bool switch_away=false;
 void FocusRegularTabWhenActive(content::WebContents*page){assert(foreground==host_&&page==active_page);++focused;}
 ~WindowsWindow(){delete active_page;}
};
struct WindowsWindow::PinnedGlanceController:std::enable_shared_from_this<PinnedGlanceController>{
 struct {
  bool retired=false;
  void Retire(){retired=true;}
  void Exit(){}
 } website_fullscreen_;
 enum class Phase{kLive,kPreparing,kChecking,kStaging,kCommitted,kClosing,kRetiring,kRetired};struct Document{GURL url;unsigned revision=1;};struct Target{std::string id="space";bool enabled=true;};struct DestinationMount{base::WeakPtr<Widget>widget;bool visible=false;std::vector<std::pair<uintptr_t,base::WeakPtr<content::WebContents>>>original;};struct Prepared{PreparedCloseKey key;bool committing=false;};
 std::unique_ptr<content::WebContents>page_=std::make_unique<content::WebContents>();std::unique_ptr<Widget>widget_=std::make_unique<Widget>();std::unique_ptr<Web>web_=std::make_unique<Web>();std::shared_ptr<Session>session_=std::make_shared<Session>();LinksUI*links_ui_=nullptr;
 uint64_t document_generation_=1,presented_generation_=1;
 std::optional<Document>published_document_=Document{},promotion_document_;std::optional<PinnedGlancePromotion>promotion_;std::optional<DestinationMount>destination_mount_;std::optional<Prepared>prepared_;std::shared_ptr<PinnedGlanceReload>reload_plan_;std::shared_ptr<Desktop>reload_destination_;PreparedCloseKey reload_close_key_;uint64_t close_serial_=0;std::optional<int>reload_input_;std::unique_ptr<int>reload_ax_;bool reload_saved_=false;
 bool access_parked_=false,recovery_pending_=false,finish_running_=false,published_ready_=true,preview=false,current=true,allowed=true,prepare_admit=true,consent=true,commit_admit=true;uint64_t prompt_=0;bool dialog_=false;Phase phase_=Phase::kLive;std::string selected_space_,adopted_id_;std::u16string error_;PreviewKey preview_key_;Key key_;std::vector<Target>targets_{{}};base::WeakPtr<content::WebContents>adopted_page_;base::ScopedClosureRunner adoption_lease_;base::OnceCallback<void(bool)>retired;unsigned reports=0,retires=0,observations=0;
 static inline bool quitting=false;static bool ApplicationQuitPending(){return quitting;}static auto Pin(void*context){return static_cast<PinnedGlanceController*>(context)->shared_from_this();}void*ContextToken(){return this;}bool Current(bool=false)const{return current;}bool AccessAllowed()const{return allowed;}bool CanInteract()const{return current&&allowed&&!quitting&&GetForegroundWindow()==Window();}bool Preview()const{return preview;}HWND Window()const{return hwnd;}bool PublishReady()const{return true;}std::optional<Document>ReadyDocument(){return Document{};}bool MatchesDocument(const Document&doc)const{return current&&doc.revision==1;}auto DestinationSource()const->::DestinationSource{return {};}
 void Report(std::u16string text){++reports;error_=std::move(text);}void Refresh(){}void Observe(content::WebContents*){++observations;}void Retire();
 HWND hwnd=10;
 bool ResumeReloadPreview();
 bool preview_revealed_=true,retire_running_=false,ui_retired_=false,ui_lease_=true,quick_view_source_suspended_=false;
 std::optional<Document> preview_source_document_=Document{};
 std::weak_ptr<PinnedGlanceController> preview_parent_;
 std::shared_ptr<PinnedGlanceController> preview_child_;
 std::unique_ptr<int> access_hold_;
 base::RepeatingCallback<void()> external_wake_;
 struct RegularUI {
   bool retire(void* context,Key){
     auto& c=*static_cast<PinnedGlanceController*>(context);
     ++c.retires;c.current=false;
     if(foreground==c.Window())foreground=30;
     return true;
   }
 } regular_ui, *ui_=&regular_ui;
 static auto& Registry(){static std::map<void*,int> r;return r;}
 bool Matches(Key k)const{return current&&k==key_;}
 void RefreshPermission(){}
 void RestorePreviewSource(){}
 unsigned focused=0;
 void FinishPrepared(bool ok){assert(ok);if(retired)std::move(retired).Run(ok);}
 void DetachViewport(){}bool BuildViewport(){widget_=std::make_unique<Widget>();web_=std::make_unique<Web>();web_->page=page_.get();return true;}bool Layout(){return true;}void FocusPage(){if(foreground==Window())++focused;}
 bool PrepareClose(PreparedCloseKey key,base::OnceCallback<void(bool)>done){if(!prepare_admit)return false;prepared_=Prepared{key};phase_=Phase::kChecking;std::move(done).Run(consent);return true;}
 bool ValidatePreparedClose(PreparedCloseKey key)const{return prepared_&&prepared_->key==key&&!prepared_->committing&&consent;}
 bool CancelPreparedClose(PreparedCloseKey key){if(!prepared_||prepared_->key!=key||prepared_->committing)return false;prepared_.reset();phase_=Phase::kLive;return true;}
 bool CommitPreparedClose(PreparedCloseKey key,base::OnceCallback<void(bool)>done){if(!commit_admit||!ValidatePreparedClose(key))return false;prepared_->committing=true;retired=std::move(done);return true;}
 void BeginReload(std::shared_ptr<PinnedGlanceReload>,Document);void ReloadConfirmed(bool);void ReloadDestinationReady(bool);void ReloadPrepared(std::shared_ptr<Desktop>,std::string);void CancelReload(std::u16string);
 void Promote(std::string);void DestinationReady(std::string,Document,bool);void ProfilesReady(std::string,Document,std::string);bool StageDestination();bool RollbackDestination();void FinishPromotion();
};

"""
        main = r"""
int main(){
 using Controller=WindowsWindow::PinnedGlanceController;
 auto make=[](){auto self=std::make_shared<Controller>();self->web_->page=self->page_.get();self->session_->profile=reinterpret_cast<void*>(1);self->page_->context=self->session_->profile;return self;};
 auto destination=std::make_shared<WindowsWindow>();
 // Complete native reload bodies: no publication until actual normal retirement.
 auto source=make();unsigned saves=0,publications=0,undos=0;auto plan=std::make_shared<PinnedGlanceReload>();
 plan->valid=[](){return true;};plan->prepare=[&](auto done){std::move(done).Run(destination,{});};plan->save=[&](auto){++saves;return std::pair<std::string,std::u16string>{"row",{}};};plan->publish=[&](auto){++publications;return true;};plan->undo=[&](){++undos;return true;};
 LinksUI ui{+[](::DestinationSource,const wchar_t*,void*,void(*)(void*,bool),void(*)(void*,bool)){return true;},+[](void*){}};source->links_ui_=&ui;source->session_->create_destination=[](auto,auto done){std::move(done).Run(true);};
 source->BeginReload(plan,{});assert(saves==0&&publications==0);source->ReloadConfirmed(true);assert(saves==1&&publications==0&&source->retired&&source->reload_saved_);
 source->page_.reset();std::move(source->retired).Run(true);assert(publications==1&&!source->reload_plan_&&!source->reload_ax_&&undos==0);
 auto veto=make();veto->links_ui_=&ui;veto->session_->create_destination=source->session_->create_destination;veto->consent=false;veto->BeginReload(plan,{});veto->ReloadConfirmed(true);assert(saves==1&&publications==1&&veto->page_&&!veto->reload_plan_&&undos==0);
 auto commit_refused=make();commit_refused->links_ui_=&ui;commit_refused->session_->create_destination=source->session_->create_destination;commit_refused->commit_admit=false;commit_refused->BeginReload(plan,{});commit_refused->ReloadConfirmed(true);assert(saves==2&&publications==1&&undos==1&&commit_refused->page_&&!commit_refused->reload_plan_);
 // Lock while a menu item is queued. Never create a regular window or ask
 // for consent for a stale destination. Keep the live source for retry.
 auto stale=make();
 stale->session_->targets=[](){return std::vector<Target>{{"space",false}};};
 stale->Promote("space");
 assert(stale->reports==1&&stale->page_&&!stale->promotion_&&!stale->promotion_document_);
 ++stale->document_generation_;
 stale->Promote("space");
 assert(stale->reports==2&&stale->page_&&!stale->promotion_&&!stale->promotion_document_);
 stale->presented_generation_=stale->document_generation_;
 stale->published_document_->revision=2;
 stale->Promote("space");
 assert(stale->reports==3&&stale->page_&&!stale->promotion_&&!stale->promotion_document_);
 // Exercise the actual Stage/Rollback/Commit/Finish sequence. Closing
 // foreground Glance returns focus to the external app in this fixture.
 enum class Handoff { Normal, SwitchedAway, Disabled, Denied, Minimized, RestoreFailed, Private, Changed };
 for (const auto mode : {Handoff::Normal, Handoff::SwitchedAway, Handoff::Disabled,
                         Handoff::Denied, Handoff::Minimized, Handoff::RestoreFailed, Handoff::Private, Handoff::Changed}) {
   auto transfer = make();
   auto target = std::make_shared<WindowsWindow>();
   unsigned commits = 0;
   foreground = 10;
   requests = restores = 0;
   enabled = mode != Handoff::Disabled;
   grant = mode != Handoff::Denied;
   restore = mode != Handoff::RestoreFailed;
   const bool needs_restore = mode == Handoff::Minimized || !restore;
   minimized = needs_restore;
   target->switch_away = mode == Handoff::SwitchedAway;
   if (mode == Handoff::Private) target->private_key_.window = 40;
   transfer->session_->create_destination = [](auto, auto done) { std::move(done).Run(true); };
   unsigned prepares = 0;
   transfer->session_->prepare = [&](auto) {
     auto intent = PinnedGlancePromotion{target,"https://owned.test/"};
     if (mode == Handoff::Changed && ++prepares == 2) ++intent.workspace_revision;
     return std::optional{intent};
   };
   transfer->session_->commit = [&](auto) {
     assert(!minimized && foreground == 10);
     ++commits;
     return std::pair<std::string,std::u16string>{"live-row",{}};
   };
   auto* live = transfer->page_.get();
   transfer->Promote("space");
   assert(restores == unsigned(needs_restore) && target->leases == 0);
   if (!restore || mode == Handoff::Private || mode == Handoff::Changed) {
     assert(!commits && !transfer->retires && transfer->page_.get() == live);
     assert(!requests && foreground == 10);
     continue;
   }
   assert(commits == 1 && target->adopted == 1 && target->finished == 1);
   assert(target->active() == live && !transfer->page_ && transfer->retires == 1);
   const bool requested = !target->switch_away && enabled;
   const bool activated = requested && grant;
   assert(requests == unsigned(requested) && target->focused == unsigned(activated));
   assert(foreground == (activated ? target->host_ : 30));
 }
 foreground = 10;
 minimized = false;
 enabled = grant = restore = true;
 // The actual Retire body must leave a promoted preview at its new
 // destination even when Windows denies the initial handoff.
 using Phase=Controller::Phase;
 auto preview=[&](const auto& parent){
   foreground=10;requests=0;closed=false;enabled=visible=grant=true;
   preview_owner=parent->hwnd=11;
   auto child=make();
   parent->preview_child_=child;child->preview_parent_=parent;
   child->preview=true;child->links_ui_=&ui;
   return child;
 };
 for (int mode=0;mode<3;++mode) {
   auto parent=make(),child=preview(parent);
   auto target=std::make_shared<WindowsWindow>();
   grant=mode!=1;
   if(mode==2)foreground=30;
   child->promotion_=PinnedGlancePromotion{target};
   child->adopted_id_="live";child->phase_=Phase::kCommitted;
   child->FinishPromotion();
   assert(closed&&!parent->preview_child_&&!parent->focused);
   assert(requests==unsigned(mode!=2)&&target->focused==unsigned(mode==0));
   assert(foreground==(mode==0?20:mode==1?10:30));
 }
 // Only a foreground dismissal returns to the same parent. Closing the
 // preview can synchronously activate another app, so guard page focus too.
 for(int mode=0;mode<7;++mode){
   auto parent=make(),child=preview(parent);
   child->phase_=Phase::kClosing;
   if(mode==1)foreground=30;
   if(mode==2)child->reload_saved_=true;
   if(mode==3)++parent->key_.generation;
   if(mode==4)on_close=[](){foreground=30;};
   if(mode==5)Controller::quitting=true;
   if(mode==6)child->external_wake_=[](){foreground=30;};
   child->Retire();
   assert(child->website_fullscreen_.retired);
   assert(closed&&!parent->preview_child_&&parent->focused==unsigned(mode==0));
   assert(requests==unsigned(mode==0||mode==4));
   assert(foreground==(mode==0?11:(mode==1||mode==4||mode==6)?30:10));
   on_close={};Controller::quitting=false;
 }
 // A previously hidden preview is restored without activation by WinUI.
 // A windowless destination requires that exact preview back in front.
 for(int mode=0;mode<12;++mode){
   auto parent=make(),child=preview(parent);
   unsigned created=0;
   child->session_->create_destination=[&](auto,auto done){
     assert(foreground==child->Window());++created;std::move(done).Run(false);
   };
   child->BeginReload(plan,{});
   foreground=11;
   if(mode==1)foreground=30;
   if(mode==2)visible=false;
   if(mode==3)grant=false;
   if(mode==4)++parent->key_.generation;
   if(mode==5)on_foreground=[](){foreground=30;};
   if(mode==6)on_foreground=[&](){++child->preview_key_.view.generation;};
   if(mode==7)Controller::quitting=true;
   if(mode==8)on_foreground=[](){Controller::quitting=true;};
   if(mode==9)preview_owner=90;
   if(mode==10)foreground=10;
   child->ReloadConfirmed(mode!=11);
   assert(created==unsigned(mode==0||mode==10));
   assert(requests==unsigned(mode==0||mode==3||mode==5||mode==6||mode==8));
   assert(child->page_&&!child->reload_plan_);
   if(mode==1||mode==5)assert(foreground==30);
   on_foreground={};Controller::quitting=false;
 }
 foreground=10;
 // Complete nested reopen/recovery lambdas compile against the numeric epoch.
 auto recovery=make();auto unavailable=std::make_shared<WindowsWindow>();unavailable->available=false;recovery->promotion_=PinnedGlancePromotion{unavailable};recovery->phase_=Controller::Phase::kCommitted;recovery->adopted_id_="saved";base::OnceCallback<void(bool)> reopened;
 recovery->session_->reopen_destination=[&](auto,auto,auto done){reopened=std::move(done);};recovery->FinishPromotion();assert(recovery->recovery_pending_&&unavailable->adopted==1&&reopened);
 std::move(reopened).Run(false);assert(recovery->reports==0);base::SingleThreadTaskRunner::GetCurrentDefault()->Drain();assert(recovery->reports==1&&!recovery->recovery_pending_&&recovery->retires==0);
 // A newer generation rejects a late completion without publishing or retiring.
 recovery->FinishPromotion();assert(reopened);++recovery->key_.generation;std::move(reopened).Run(true);base::SingleThreadTaskRunner::GetCurrentDefault()->Drain();assert(recovery->reports==1&&recovery->retires==0);
 auto rollback=make();auto rollback_target=std::make_shared<WindowsWindow>();content::WebContents original;rollback_target->panes_[0].web->page=&original;rollback->promotion_=PinnedGlancePromotion{rollback_target};rollback->promotion_document_=Controller::Document{};rollback->phase_=Controller::Phase::kStaging;assert(rollback->StageDestination());assert(rollback_target->panes_[0].web->page==rollback->page_.get());assert(rollback->RollbackDestination());assert(rollback_target->panes_[0].web->page==&original&&rollback->web_->page==rollback->page_.get());
}

"""
        self.compile_run(peers + actual + main)

    def test_modifier_glance_consumes_only_fresh_left_clicks_and_normalizes_chromium_split_requests(self):
        desktop = (ROOT / "platforms/desktop/chromium/desktop.cc").read_text()
        observe = method(desktop, "void Desktop::ObserveModifierGlanceMouse(")
        match = method(desktop, "std::optional<Desktop::ModifierGlanceRequest> Desktop::ModifierGlanceLink(")
        open_tab = method(desktop, "content::WebContents* Desktop::OpenURLFromTab(")
        created = method(desktop, "content::WebContents* Desktop::AddNewContents(")
        direct = open_tab[
            open_tab.index("  std::optional<content::OpenURLParams> background;") : open_tab.index("#else")
        ]
        adopted = created[created.index("  if (user_gesture && disposition ==") : created.index("#endif")]
        for path in (open_tab, created):
            self.assertLess(path.index("ModifierGlanceLink("), path.index("QuickViewLink("))
        fixture = r"""
#include <cassert>
#include <cstdint>
#include <memory>
#include <optional>
#include <string>
#include <utility>
using std::optional;
namespace base {
using TimeDelta = int;
constexpr int Seconds(int n) {return n*1000;}
struct TimeTicks {static inline int now=10; static int Now(){return now;}};
}
namespace blink {
struct WebInputEvent {
 enum class Type {kMouseDown,kMouseUp};
 enum {kControlKey=1,kAltKey=2,kShiftKey=4,kAltGrKey=8};
};
struct WebPointerProperties {enum class Button {kLeft,kRight,kMiddle};};
struct WebMouseEvent {
 int modifiers;
 WebPointerProperties::Button button=WebPointerProperties::Button::kLeft;
 auto GetType() const {return WebInputEvent::Type::kMouseDown;}
 int GetModifiers() const {return modifiers;}
};
}
namespace ui {
enum {PAGE_TRANSITION_LINK};
bool PageTransitionCoreTypeIs(int value,int expected){return value==expected;}
}
enum class WindowOpenDisposition {kNewSplitView,kNewBackgroundTab,kCurrentTab};
namespace content {
struct WebContents {int frame=10;int GetPrimaryMainFrame()const{return frame;}};
struct OpenURLParams {
 WindowOpenDisposition disposition=WindowOpenDisposition::kNewSplitView;
 bool user_gesture=true,started_from_context_menu=false,post_data=false;
 int transition=ui::PAGE_TRANSITION_LINK;
};
}
auto Direct(content::OpenURLParams incoming){
DIRECT
 return params.disposition;
}
auto Created(WindowOpenDisposition disposition, bool user_gesture) {
ADOPTED
 return disposition;
}
struct GURL {
 bool web=true;
 bool SchemeIsHTTPOrHTTPS()const{return web;}
 std::string spec()const{return "https://example.test/";}
};
struct Document {int frame;int AsRenderFrameHostIfValid()const{return frame;}};
struct QuickViewGesture {int at;Document document;int modifiers;optional<int> anchor;};
struct Source {Document document;std::string tab_id="a",profile_id="p";};
struct TabState {
 optional<QuickViewGesture> links_glance_gesture;
 static TabState* Get(content::WebContents*){static TabState state;return &state;}
};
struct Core {
 void* workspace=nullptr;
 void (*dispose)(char*)=+[](char*){};
 char* link(void*,void*,const char*,const char*,const char*,uint32_t,void*,void*) const {
   static char profile[]="p";return profile;
 }
};
enum {AVEN_LINK_GLANCE_CHORD=16, AVEN_LINK_OPENS_NEW_PAGE=4, AVEN_LINKS_MODIFIER_GLANCE=1};
struct Desktop {
 struct ModifierGlanceRequest {Source source;GURL url;uint32_t flags;std::string profile;int observed;};
 struct Window {std::unique_ptr<int> handle;} *regular_window_=nullptr;
 struct Preferences {bool flags[2];};
 bool enabled=true;
 optional<Core> GetModifierGlanceCore(){return Core{};}
 optional<Preferences> ReadLinksSettings(const Core&){return Preferences{{false,enabled}};}
 optional<Source> CaptureHoverSource(content::WebContents* page){return Source{{page->frame}};}
 void ObserveModifierGlanceMouse(content::WebContents*,const blink::WebMouseEvent&);
 optional<ModifierGlanceRequest> ModifierGlanceLink(content::WebContents*,const GURL&,bool,bool);
};
OBSERVE
MATCH
int main(){
 using D=WindowOpenDisposition;
 content::OpenURLParams p;
 assert(Direct(p)==D::kNewBackgroundTab&&Created(D::kNewSplitView,true)==D::kNewBackgroundTab);
 p.post_data=true;assert(Direct(p)==D::kNewSplitView);p.post_data=false;
 p.started_from_context_menu=true;assert(Direct(p)==D::kNewSplitView);
 assert(Created(D::kNewSplitView,false)==D::kNewSplitView);
 Desktop d;content::WebContents page;
 auto down=[&](int flags){d.ObserveModifierGlanceMouse(&page,{flags});};
 auto request=[&](bool menu=false){return d.ModifierGlanceLink(&page,{},true,menu);};
 down(3);auto link=request();assert(link&&link->flags==20&&link->profile=="p"&&!request());
 down(7);assert(request());
 for(int flags:{0,1,2,4,11}){down(3);down(flags);assert(!request());}
 for(auto b:{blink::WebPointerProperties::Button::kRight,blink::WebPointerProperties::Button::kMiddle}){
   d.ObserveModifierGlanceMouse(&page,{3,b});assert(!request());
 }
 down(3);assert(!request(true)&&!request());
 down(3);++page.frame;assert(!request());
 down(3);base::TimeTicks::now+=1000;assert(!request());
 down(3);d.enabled=false;assert(!request());d.enabled=true;assert(!request());
 down(3);assert(!d.ModifierGlanceLink(&page,{false},true,false)&&!request());
}
"""
        self.compile_run(
            fixture.replace("DIRECT", direct)
            .replace("ADOPTED", adopted)
            .replace("OBSERVE", observe)
            .replace("MATCH", match)
        )


if __name__ == "__main__":
    unittest.main()

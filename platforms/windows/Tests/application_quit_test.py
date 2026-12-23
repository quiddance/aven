"""Compile actual Parts request methods with controlled owner/lifetime peers.

The peers exercise consent/preparation/retirement ordering and cancellation;
they do not qualify WinUI prompts, real beforeunload or Windows shutdown.
"""

from __future__ import annotations

import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]


def body(source: str, marker: str) -> str:
    start = source.index(marker)
    end = source.index("{", start) + 1
    depth = 1
    while depth:
        depth += (source[end] == "{") - (source[end] == "}")
        end += 1
    return source[start:end]


def main(source_path: Path | None = None) -> None:
    source = (source_path or ROOT / "platforms/desktop/chromium/application_quit_parts.h").read_text()
    source = source.replace(
        "std::optional<std::vector<ApplicationQuitParticipant>>\nApplicationQuitParticipants",
        "std::optional<std::vector<ApplicationQuitParticipant>> ApplicationQuitParticipants",
    )
    records = (ROOT / "platforms/desktop/chromium/application_quit.h").read_text()
    records = records[records.index("inline bool ShouldWarnBeforeQuitting") : records.index("}  // namespace aven")]
    glance = body(
        (ROOT / "platforms/windows/chromium/window.cc").read_text(),
        "bool WindowsWindow::PinnedGlanceController::CollectApplicationQuitParticipants(",
    ).replace("bool WindowsWindow::PinnedGlanceController::", "static bool ")
    methods = "\n".join(
        body(source, name)
        for name in (
            "bool ApplicationQuitPending()",
            "bool ApplicationQuitSucceeded(",
            "bool MatchesApplicationQuit(",
            "std::optional<std::vector<ApplicationQuitParticipant>> ApplicationQuitParticipants()",
            "bool ApplicationQuitMembershipMatches()",
            "void NotifyApplicationQuitState(",
            "void FinishApplicationQuit(",
            "void AdvanceApplicationQuit(",
            "void ApplicationQuitPrepared(",
            "void CommitNextApplicationQuit(",
            "void ApplicationQuitRetired(",
            "bool RequestApplicationQuit(",
        )
    )
    request = body(source, "struct ApplicationQuitRequest") + ";"
    harness = (
        r"""
#include <algorithm>
#include <cassert>
#include <cstdint>
#include <functional>
#include <limits>
#include <map>
#include <memory>
#include <optional>
#include <ranges>
#include <set>
#include <tuple>
#include <utility>
#include <vector>
#include <string>
#include <deque>
#define FROM_HERE 0
namespace base {
template<class Signature>struct Callback;
template<class R,class...Args>struct Callback<R(Args...)> {
 std::function<R(Args...)> fn;
 Callback()=default;
 template<class F> Callback(F f):fn(std::move(f)){}
 explicit operator bool()const{return bool(fn);}
 R Run(Args...args)const{return fn(std::forward<Args>(args)...);}
};
template<class S>using OnceCallback=Callback<S>;
template<class S>using RepeatingCallback=Callback<S>;
template<class F,class...Args>struct Bound {
 F f;std::tuple<Args...>args;
 template<class...Tail>decltype(auto) Run(Tail...tail){return std::apply([&](auto&...head){return std::invoke(f,head...,std::move(tail)...);},args);}
 template<class...Tail>decltype(auto) operator()(Tail...tail){return Run(std::move(tail)...);}
};
template<class F,class...Args>auto BindOnce(F f,Args...args){return Bound<F,Args...>{f,{args...}};}
template<class F,class...Args>auto BindRepeating(F f,Args...args){return BindOnce(f,args...);}
struct SingleThreadTaskRunner {
 std::deque<std::function<void()>> tasks;
 static SingleThreadTaskRunner* GetCurrentDefault(){static SingleThreadTaskRunner q;return &q;}
 template<class F>void PostTask(int,F f){tasks.emplace_back(std::move(f));}
 static void Drain(){auto& q=GetCurrentDefault()->tasks;while(!q.empty()){auto f=std::move(q.front());q.pop_front();f();}}
};
}
struct PreparedCloseKey {uintptr_t issuer=0;uint64_t serial=0;auto operator<=>(const PreparedCloseKey&)const=default;};
RECORDS
struct PinnedGlanceController:std::enable_shared_from_this<PinnedGlanceController>{
 struct Session { void* workspace_identity; };
 Session* session_ = nullptr;
 struct Key { uint64_t generation=1; } key_;
 struct PreviewKey { Key view; } preview_key_;
 std::weak_ptr<PinnedGlanceController> preview_parent_;
 static inline std::vector<std::shared_ptr<PinnedGlanceController>> registry;
 bool preview=false,current=true;
 bool Preview() const {return preview;}
 bool Current(bool) const {return current;}
 void* ContextToken(){return this;}
 static auto CloseParticipants(){return registry;}
 bool PrepareClose(PreparedCloseKey,base::OnceCallback<void(bool)>){return false;}
 bool ValidatePreparedClose(PreparedCloseKey){return false;}
 bool CancelPreparedClose(PreparedCloseKey){return false;}
 bool CommitPreparedClose(PreparedCloseKey,base::OnceCallback<void(bool)>){return false;}
 GLANCE_COLLECTOR
};
enum class KeepAliveOrigin{BROWSER};enum class KeepAliveRestartOption{DISABLED};
struct ScopedKeepAlive {static inline int active=0;ScopedKeepAlive(KeepAliveOrigin,KeepAliveRestartOption){++active;}~ScopedKeepAlive(){--active;}};
struct DesktopParts;
struct WeakParts {DesktopParts* value;explicit operator bool()const{return value;}DesktopParts* operator->()const{return value;}DesktopParts& operator*()const{return *value;}};
namespace base {template<class T>using WeakPtr=WeakParts;}
struct Desktop {
 ApplicationQuitParticipant item;
 bool collect=true, restart_ready=false;
 uint64_t approved_restart=0;
 bool ApplicationRestartReady() const { return restart_ready; }
 std::vector<int>* events=nullptr;
 bool CollectApplicationQuitParticipants(std::vector<ApplicationQuitParticipant>& out){if(collect)out.push_back(item);return collect;}
 void ApplicationQuitStateChanged(PreparedCloseKey,bool pending){if(!pending){assert(ScopedKeepAlive::active);events->push_back(90);}}
 void ApplicationQuitCompleted(uint64_t serial,bool restart,bool success){
  assert(ScopedKeepAlive::active);
  if(restart) approved_restart=success?serial:0;
 }
};
struct DesktopParts {
REQUEST
 std::unique_ptr<ApplicationQuitRequest> application_quit_;
 uint64_t application_quit_serial_=0,completed_application_quit_=0;
 std::vector<std::shared_ptr<Desktop>> owners;
 std::shared_ptr<Desktop> window_;
 bool restoring_regular_=false,retiring_regular_owners_=false,primary_reopening_=false,
 external_presenting_=false,draining_external_=false,windowless_external_=false;
 struct Entry{bool published=true;};std::map<int,Entry>regular_windows_;
 struct Factory{DesktopParts* owner;WeakParts GetWeakPtr(){return {owner};}}weak_{this};
 bool save=true,capture=true;int saves=0,wakes=0;
 auto ObservedRegularWindows(){return owners;}
 bool CaptureApplicationQuitModel(PreparedCloseKey){return capture;}
 bool SaveApplicationQuitModel(){++saves;return save;}
 void WakeExternal(){assert(ScopedKeepAlive::active);assert(!ApplicationQuitPending());++wakes;}
METHODS
};
struct Fixture {
 DesktopParts parts;std::vector<int>events;bool finished=false,success=false;
 std::vector<base::OnceCallback<void(bool)>>ready,retired;
 Fixture(int count=4){
  for(int i=0;i<count;++i){auto owner=std::make_shared<Desktop>();owner->events=&events;
   owner->item.key={uintptr_t(i+1),1,uint32_t(i)};owner->item.order=uint32_t(count-i);
   owner->item.prepare=[this,i](PreparedCloseKey,base::OnceCallback<void(bool)> done){events.push_back(10+i);ready.push_back(std::move(done));return true;};
   owner->item.validate=[](PreparedCloseKey){return true;};
   owner->item.cancel=[this,i](PreparedCloseKey){events.push_back(50+i);return true;};
   owner->item.commit=[this,i](PreparedCloseKey,base::OnceCallback<void(bool)> done){events.push_back(30+i);retired.push_back(std::move(done));return true;};
   parts.owners.push_back(owner);
  }parts.window_=parts.owners.front();
 }
 bool Start(bool restart=false, ApplicationQuitConsent consent={}){
  return parts.RequestApplicationQuit(std::move(consent),[this](bool ok){
    assert(ScopedKeepAlive::active);finished=true;success=ok;
  },restart);
 }
 void Approve(){auto callback=ready.back();callback.Run(true);base::SingleThreadTaskRunner::Drain();}
 void Retire(){auto callback=retired.back();callback.Run(true);base::SingleThreadTaskRunner::Drain();}
};
int main(){
 {
  using Glance= PinnedGlanceController;
  int workspace=0, other=0;
  Glance::Session session{&workspace};
  auto parent=std::make_shared<Glance>(), child=std::make_shared<Glance>();
  Glance::registry={child,parent};
  parent->session_=child->session_=&session;
  parent->key_.generation=9;
  child->preview=true;
  std::vector<ApplicationQuitParticipant> items;
  assert(!Glance::CollectApplicationQuitParticipants(items,&workspace));
  child->preview_parent_=parent;
  assert(!Glance::CollectApplicationQuitParticipants(items,&other));
  child->current=false;
  assert(!Glance::CollectApplicationQuitParticipants(items,&workspace));
  child->current=true;
  assert(Glance::CollectApplicationQuitParticipants(items,&workspace));
  assert(items.size()==2&&items[0].parent==items[1].key);
  Glance::registry.clear();
 }
 assert(ShouldWarnBeforeQuitting(std::nullopt));
 assert(ShouldWarnBeforeQuitting(true));
 assert(!ShouldWarnBeforeQuitting(false));
 {
  Fixture f(3);
  auto& primary=*f.parts.window_;
  auto& parent=f.parts.owners[1]->item;
  auto& preview=f.parts.owners[2]->item;
  // The private preview and its private owner share a callback context.
  // Deliberately use equal generations and prefer the parent numerically.
  parent.key={42,7,1}; parent.order=0;
  preview.key={42,7,3}; preview.parent=parent.key; preview.order=1;
  primary.restart_ready=true;
  base::OnceCallback<void(bool,std::optional<bool>)> consent;
  assert(f.Start(true,[&](PreparedCloseKey,auto done){consent=std::move(done);}));
  assert(!f.Start()&&!f.Start(true)&&f.ready.empty());
  consent.Run(true,true);
  assert(!f.Start()&&!f.Start(true));
  f.Approve(); f.Approve();
  assert((f.events==std::vector<int>{12,11,10}));
  auto stale=f.ready.back();
  stale.Run(false);
  assert(f.finished&&!f.success&&!f.parts.ApplicationQuitPending());
  assert(!f.parts.saves&&f.retired.empty()&&!primary.approved_restart);
  assert(ScopedKeepAlive::active==0);
  f.finished=false;
  assert(f.Start(true));
  stale.Run(true);
  base::SingleThreadTaskRunner::Drain();
  assert(f.ready.size()==4&&!f.finished);
  for(int i=0;i<3;++i) f.Approve();
  assert(f.parts.saves==1&&!f.Start()&&!f.Start(true));
  f.Retire(); f.Retire();
  assert(!primary.approved_restart&&!f.finished);
  f.Retire();
  assert(f.success&&primary.approved_restart==2&&f.parts.ApplicationQuitSucceeded(2));
 }
 {
  Fixture f(2);
  f.parts.window_->restart_ready=true;
  assert(f.Start(true));
  f.Approve();
  f.parts.window_->restart_ready=false;
  f.Approve();
  assert(f.finished&&!f.success&&!f.parts.saves&&f.retired.empty());
  assert(!f.parts.window_->approved_restart&&ScopedKeepAlive::active==0);
 }
 {
  Fixture f(2);
  auto& preview=f.parts.owners[1]->item;
  preview.parent=f.parts.window_->item.key;
  ++preview.parent->generation;
  assert(!f.Start());
  preview.parent.reset();
  preview.key=f.parts.window_->item.key;
  assert(!f.Start()&&ScopedKeepAlive::active==0);
 }
 {Fixture f;assert(f.Start());assert(ScopedKeepAlive::active==1);for(int i=0;i<3;++i)f.Approve();
  assert(f.retired.empty()&&f.parts.saves==0);auto callback=f.ready.back();callback.Run(false);base::SingleThreadTaskRunner::Drain();
  assert(f.finished&&!f.success&&!f.parts.ApplicationQuitPending()&&f.parts.saves==0&&f.parts.wakes==EXPECTED_WAKES&&ScopedKeepAlive::active==0);
  auto events=f.events;callback.Run(true);base::SingleThreadTaskRunner::Drain();assert(f.events==events);
 }
 {Fixture f(3);f.parts.owners[0]->item.parent=f.parts.owners[2]->item.key; // exact child must precede parent regardless of numeric order.
  assert(f.Start());assert(f.events.front()==11);for(int i=0;i<3;++i)f.Approve();assert(f.events[1]==10&&f.events[2]==12);assert(f.parts.saves==1&&f.retired.size()==1);
  assert(!f.parts.ApplicationQuitSucceeded(1));for(int i=0;i<2;++i){f.Retire();assert(!f.finished&&ScopedKeepAlive::active==1);}
  f.Retire();assert(f.finished&&f.success&&ScopedKeepAlive::active==0&&f.parts.ApplicationQuitSucceeded(1)&&f.parts.ApplicationQuitPending());
  assert(!f.Start()); // terminal gate cannot re-register global effects or revive owners.
 }
 {Fixture f(2);assert(f.Start());f.parts.owners.pop_back();f.Approve();assert(f.finished&&!f.success&&f.parts.saves==0);}
 {Fixture f(2);f.parts.save=false;assert(f.Start());f.Approve();f.Approve();assert(f.finished&&!f.success&&f.retired.empty()&&ScopedKeepAlive::active==0);}
 {Fixture f(2);f.parts.owners[0]->item.parent=f.parts.owners[1]->item.key;f.parts.owners[1]->item.parent=f.parts.owners[0]->item.key;assert(!f.Start());assert(ScopedKeepAlive::active==0);}
 {Fixture f(2);assert(f.Start());f.Approve();f.Approve();auto failed=f.retired.back();failed.Run(false);base::SingleThreadTaskRunner::Drain();assert(f.finished&&!f.success&&!f.parts.ApplicationQuitSucceeded(1));}
}
""".replace("REQUEST", request)
        .replace("METHODS", methods)
        .replace("RECORDS", records)
        .replace("GLANCE_COLLECTOR", glance)
        .replace("EXPECTED_WAKES", "1" if "WakeExternal();" in methods else "0")
    )
    with tempfile.TemporaryDirectory(prefix="aven-app-quit-") as directory:
        cpp = Path(directory) / "quit.cpp"
        binary = Path(directory) / "quit"
        cpp.write_text(harness)
        subprocess.run(
            [
                "clang++",
                "-std=c++20",
                "-Wall",
                "-Wextra",
                "-Werror",
                "-fsanitize=address,undefined",
                str(cpp),
                "-o",
                str(binary),
            ],
            check=True,
        )
        subprocess.run([str(binary)], check=True)
    print("application_quit=actual_parts_prepare_veto_membership_order_lease_and_retirement_passed")


if __name__ == "__main__":
    main()

"""Exercise the Windows private Space owner paths with inert vault and window peers."""

from __future__ import annotations

import subprocess
import tempfile
from pathlib import Path

from platforms.windows.Tests.application_quit_test import body

ROOT = Path(__file__).resolve().parents[3]


def main() -> None:
    desktop = (ROOT / "platforms/desktop/chromium/desktop.cc").read_text()
    window = (ROOT / "platforms/windows/chromium/window.cc").read_text()
    spaces = (ROOT / "platforms/windows/chromium/spaces_manager_native.h").read_text()
    desktop_methods = "\n".join(
        body(desktop, name)
        for name in (
            "bool Desktop::EnableSpaceProtection(",
            "bool Desktop::OwnsPrivateShutdown(",
            "bool Desktop::PrivateShutdownBlocked(",
            "void Desktop::ResumePrivateUnload()",
            "void Desktop::CancelPrivateCloseChecks(",
            "void Desktop::ReleasePrivateTabOwnership(",
            "bool Desktop::RestorePrivateSpaceOwners(",
            "void Desktop::RefreshPrivateSpaceOwners(",
            "void Desktop::RecordPrivateSeal(",
            "Desktop::PrivateSeal Desktop::PrivateSealFor(",
            "void Desktop::SealPrivateSpace(",
        )
    )
    # The worker may publish success only after the real Seal call and its result.
    drain = body(desktop, "void Desktop::DrainPrivateProfile(")
    assert drain.index("vault->Seal()") < drain.index("if (result.second)") < drain.index("owner->RecordPrivateSeal(")
    assert drain.index("RecordPrivateSeal(") < drain.index("owner->encrypted_profiles_.erase(id)")
    lock = body(window, "static LRESULT CALLBACK EmptyPrimaryFocusSubclass(")
    for name in ("PBT_APMSUSPEND", "WTS_SESSION_LOCK", "GUID_SESSION_DISPLAY_STATUS"):
        assert name in lock
    harness = r"""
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

#define IS_WIN 1
#define IS_LINUX 0
#define BUILDFLAG(x) x
#define FROM_HERE 0

namespace base {
template<class T> struct WeakPtr {
  T* ptr{};
  T* get() const { return ptr; }
  void reset() { ptr=nullptr; }
  T* operator->() const { return ptr; }
  explicit operator bool() const { return ptr; }
  WeakPtr GetWeakPtr() { return *this; }
};
template<class F, class... Args>
auto BindOnce(F f, Args... args) {
  return [=](auto... more) { return f(args..., more...); };
}
}
struct WindowsVault {
  bool ready=true;
  int locks=0;
  bool BeginLock() { ++locks; return ready; }
};
struct Worker {
  std::vector<std::function<void()>> tasks;
  template<class Work, class Reply>
  void PostTaskAndReplyWithResult(int, Work work, Reply reply) {
    tasks.emplace_back([=] { reply(work()); });
  }
  void drain() {
    auto jobs=std::exchange(tasks,{});
    for(auto& job:jobs)job();
  }
} worker;
Worker* WindowsPrivateSpaceWorker() { return &worker; }

namespace content {
struct WebContents {std::string profile;};
}
struct TabState {
  std::string id="saved",page_generation="generation";
  struct Lease {std::string token="lease";};
  std::optional<Lease> child_close_lease;
  bool renderer_close_profile=false;
  static TabState* Get(content::WebContents*) {static TabState state;return &state;}
};
struct RegularWindow {
  std::set<std::string> tab_ids,borrowed_tab_predecessors;
  base::WeakPtr<content::WebContents> borrowed_tab;
  bool restore_borrowed_focus=false;
  std::string space="A",profile="one";
};
struct Core {
  bool saved=true, enabled=true;
  int locks=0,lease_cancellations=0;
  void FinishChildTabClose(RegularWindow&,std::string id,std::string generation,std::string token,bool ok) {
    assert(id=="saved" && generation=="generation" && token=="lease" && !ok);
    ++lease_cancellations;
  }
  struct Selection {std::string space_id,profile_id;};
  Selection Space(std::string,RegularWindow* owner) {
    return owner ? Selection{owner->space,owner->profile} : Selection{"B","two"};
  }
  bool EnableSpaceProtection() const { return enabled; }
  bool LockSpaces(const std::string&, uint64_t) { ++locks; return saved; }
};
struct QuickViewSession {
  enum class Phase {kLive,kClosing};
  Phase phase_=Phase::kLive;
  struct {std::string profile_id;} source_;
  mutable content::WebContents owned;
  content::WebContents* page() const {return &owned;}
};
struct Desktop {
  using Weak = base::WeakPtr<Desktop>;
  Weak primary_,weak_{this};
  base::WeakPtr<Core> swift_workspace_;
  std::vector<Weak> owners;
  bool unloading_=false,space_protection_ready_=false;
  bool opening_encrypted_profile_=false,parts_=true;
  int encrypted_generation_=0, updates=0, flushes=0, closes=0, warnings=0;
  std::unique_ptr<RegularWindow> regular_window_;
  bool switching_space_=false, accessible=true, mounted=true;
  int restores=0;
  bool IsWorkspaceSpaceAccessible(const std::string&) const {return accessible;}
  bool PrivateSpaceVault(const std::string&) const {return mounted;}
  void RestoreTabs(bool focus) {assert(!focus);++restores;}
  struct State {
    std::string space;
    bool core_admitted=true,sealing=false,sealing_admitted_profile=false;
    bool provider_exited=false,removing=false,seal_retrying=false;
    int loading=0;
    std::shared_ptr<WindowsVault> vault=std::make_shared<WindowsVault>();
  };
  std::map<std::string,State> encrypted_profiles_;
  std::map<std::string,std::string> sealed_private_spaces_,pending_private_recovery_;
  enum class PrivateSeal {kUnknown,kRetrying,kSealed};
  bool EnableSpaceProtection();
  bool OwnsPrivateShutdown() const;
  bool PrivateShutdownBlocked() const;
  enum class TabClosePhase {kChecking,kUnloading};
  std::map<content::WebContents*,TabClosePhase> tab_closes_;
  bool closing_=false;
  QuickViewSession* quick_view_=nullptr;
  std::vector<QuickViewSession*> previews;
  auto QuickViews() const {return previews;}
  QuickViewSession* QuickViewForPage(content::WebContents* page) {
    for(auto* preview:previews) if(preview->page()==page)return preview;
    return nullptr;
  }
  const std::string* ProfileID(content::WebContents* page) const {return &page->profile;}
  struct Preparation {
    bool committing=false,normal_tail_started=false;
    int key=42;
    struct Item {base::WeakPtr<content::WebContents> page;};
    std::vector<Item> pages;
  };
  std::optional<Preparation> application_close_;
  content::WebContents* checking_page_=nullptr;
  std::vector<base::WeakPtr<content::WebContents>> close_checks_;
  int aborted=0;
  void CancelRegularRestoreCloseIntent(){++aborted;}
  void SetQuickViewPromptPresented(bool shown){assert(!shown);}
  void ApplicationCloseRetired(bool ok){assert(!ok);application_close_.reset();}
  void CancelApplicationClose(int key){
    assert(key==42 && !application_close_->committing);
    checking_page_=nullptr;close_checks_.clear();closing_=false;application_close_.reset();
  }
  std::vector<content::WebContents*> tabs_;
  int window_closes=0;
  void CloseWindow(){ ++window_closes; }
  void ResumePrivateUnload();
  virtual void CancelPrivateCloseChecks(const std::set<std::string>&);
  void ReleasePrivateTabOwnership(content::WebContents*);
  bool RestorePrivateSpaceOwners(const std::string&,const std::string&);
  void RefreshPrivateSpaceOwners(const std::set<std::string>&);
  void RecordPrivateSeal(const std::string&);
  PrivateSeal PrivateSealFor(const std::string&,const std::string&) const;
  void SealPrivateSpace(const std::string&);
  auto RegularWindowOwners() const {return primary_ ? primary_->owners : owners;}
  std::function<void()> refreshing;
  virtual void PrivateSpaceAccessChanged() {++updates; if(refreshing)refreshing();}
  void ClosePrivateProfiles(const std::set<std::string>& ids) {
    for(auto& id:ids) assert(encrypted_profiles_.at(id).sealing);
    ++closes;
  }
  void MarkPrivateRecovery(const std::string& id) {pending_private_recovery_[id]=encrypted_profiles_.at(id).space;}
  void FlushWindowsPrivateProfile(const std::string& id) {
    assert(!encrypted_profiles_.at(id).loading); ++flushes;
  }
  void ShowRegularWindowWarning(const char16_t*,const char16_t*) { ++warnings; }
};
struct Window final : Desktop {
  struct Split {
    struct Target {std::string profile;};
    std::vector<Target> close_group;
  };
  struct Close {
    bool cancelled=false;
    Split source;
    std::vector<int> input{1,2};
    struct {bool held=true;void RunAndReset(){held=false;}} reservation;
  };
  std::shared_ptr<Close> pinned_split_close_;
  std::optional<Split> pinned_split_request_;
  Weak weak_factory_{this};
  struct {
    content::WebContents* current=nullptr;
    bool active() const {return current!=nullptr;}
    auto page() const {return current;}
    void Exit(){current=nullptr;}
  } website_fullscreen_;
  bool IsWorkspacePageAccessible(content::WebContents* page) const {
    return page->profile=="public";
  }
  std::optional<int> hover_preview_{1};
  int resizes=0,drags=0,cancels=0;
  struct {
    bool reset_unlock=false;
    int request=0, pin_reset=0, generation=0;
  } native_spaces_;
  void CancelSpacePinPrompt(){ native_spaces_.pin_reset=0; }
  bool NativeSpacesCreationPending(){ return false; }
  void CancelNativeSpacesCreation(){ assert(false); }
  void CancelPinnedSplitResize(){++resizes;}
  void RetireTabWindowDrags(){++drags;}
  void CancelNativeSpacesRequest(int){++cancels;}
"""
    harness += body(window, "void CancelPrivateCloseChecks(") + "\n"
    harness += body(window, "void PrivateSpaceAccessChanged() override") + "\n"
    harness += body(spaces, "void LockNativeSpacesForSystem()") + "\n};\n" + desktop_methods
    harness += r"""
int main() {
  using Seal=Desktop::PrivateSeal;
  Window root,a,b,other;
  Core core,unrelated;
  root.swift_workspace_=a.swift_workspace_=b.swift_workspace_={&core};
  other.swift_workspace_={&unrelated};
  a.primary_=b.primary_={&root};
  root.owners={{&root},{&a},{},{&b},{&other}};
  assert(!a.OwnsPrivateShutdown());
  assert(a.EnableSpaceProtection() && root.space_protection_ready_);
  root.encrypted_profiles_["one"].space="A";
  root.encrypted_profiles_["two"].space="B";
  auto& first=root.encrypted_profiles_.at("one");
  content::WebContents ordinary{"public"},private_tab{"one"};
  a.website_fullscreen_.current=&private_tab;
  b.website_fullscreen_.current=&ordinary;
  QuickViewSession preview;
  preview.source_.profile_id="one";
  a.regular_window_=std::make_unique<RegularWindow>();
  b.regular_window_=std::make_unique<RegularWindow>();
  b.previews={&preview};
  a.closing_=b.closing_=true;
  a.checking_page_=&private_tab;
  a.close_checks_={{&ordinary}};
  b.close_checks_={{preview.page()}};
  b.tab_closes_[&private_tab]=root.tab_closes_[&ordinary]=Desktop::TabClosePhase::kChecking;
  TabState::Get(&private_tab)->child_close_lease.emplace();
  b.regular_window_->tab_ids={"saved","other"};
  auto posted=std::make_shared<Window::Close>();
  posted->source.close_group={{"one"},{"one"}};
  root.pinned_split_request_=posted->source;
  root.pinned_split_close_=posted;
  a.refreshing=[&] {
    assert(core.locks && first.sealing && first.loading && !root.closes);
    assert(!a.closing_ && !a.checking_page_ && a.close_checks_.empty());
  };
  core.saved=false;
  a.SealPrivateSpace("A");
  a.refreshing={};
  assert(!a.website_fullscreen_.active() && b.website_fullscreen_.active());
  assert(!b.closing_ && b.close_checks_.empty() && a.aborted==1 && b.aborted==1);
  assert(!root.pinned_split_close_ && !root.pinned_split_request_);
  assert(posted->cancelled && !posted->reservation.held && posted->input.empty());
  assert(root.tab_closes_.size()==1 && root.tab_closes_.contains(&ordinary));
  assert(core.lease_cancellations==1 && !TabState::Get(&private_tab)->child_close_lease);
  b.ReleasePrivateTabOwnership(&private_tab);
  assert(b.regular_window_->tab_ids.contains("other") && b.regular_window_->tab_ids.insert("saved").second);
  for(bool committing:{false,true}){
    b.closing_=true;
    auto& prep=b.application_close_.emplace();
    prep.committing=committing;
    prep.pages.push_back({{preview.page()}});
    b.CancelPrivateCloseChecks({"two"});
    assert(b.closing_ && b.application_close_);
    b.CancelPrivateCloseChecks({"one"});
    assert(!b.closing_ && !b.application_close_);
  }
  b.closing_=true;
  b.application_close_.emplace().normal_tail_started=true;
  b.CancelPrivateCloseChecks({"one"});
  assert(b.closing_ && b.application_close_);
  b.application_close_.reset();
  b.closing_=false;
  assert(root.warnings==1);
  for(auto* w:{&root,&a,&b}) {
    assert(w->updates==1 && w->drags==1 && w->resizes==1 && !w->hover_preview_);
  }
  assert(!other.updates && worker.tasks.size()==1 && !first.vault->locks);
  assert(!root.encrypted_profiles_.at("two").sealing);
  assert(b.PrivateSealFor("A","one")==Seal::kUnknown);
  core.saved=true;
  b.native_spaces_.request=9;
  b.native_spaces_.pin_reset=1;
  b.LockNativeSpacesForSystem();
  assert(!b.native_spaces_.pin_reset && b.native_spaces_.generation==1);
  assert(b.cancels==1 && b.native_spaces_.reset_unlock);
  assert(worker.tasks.size()==2 && !root.flushes);
  root.encrypted_profiles_.at("two").vault->ready=false;
  worker.drain();
  assert(root.flushes==2 && root.closes==2 && first.vault->locks==1);
  assert(a.PrivateShutdownBlocked());
  first.seal_retrying=true;
  assert(a.PrivateSealFor("A","one")==Seal::kRetrying);
  root.RecordPrivateSeal("one");
  root.encrypted_profiles_.erase("one");
  assert(a.PrivateSealFor("A","one")==Seal::kSealed);
  assert(a.PrivateSealFor("B","one")==Seal::kUnknown);
  root.RecordPrivateSeal("two");
  root.encrypted_profiles_.erase("two");
  assert(b.PrivateSealFor("B","two")==Seal::kUnknown);
  for(int i=0;i<3;++i) {
    auto& s=root.encrypted_profiles_["uncertain"];
    s.space="C";s.sealing_admitted_profile=i!=0;s.provider_exited=i==1;s.removing=i==2;
    root.RecordPrivateSeal("uncertain");
    root.encrypted_profiles_.erase("uncertain");
    assert(b.PrivateSealFor("C","uncertain")==Seal::kUnknown);
  }
  root.pending_private_recovery_.clear();
  assert(a.RestorePrivateSpaceOwners("A","one"));
  assert(a.restores==1 && b.restores==1 && !root.restores && !other.restores);
  b.regular_window_->profile="different";
  assert(a.RestorePrivateSpaceOwners("A","one"));
  assert(a.restores==2 && b.restores==1);
  a.mounted=false;
  assert(!a.RestorePrivateSpaceOwners("A","one"));
  a.mounted=true;
  a.accessible=false;
  assert(!a.RestorePrivateSpaceOwners("A","one") && a.restores==2);
  root.owners={{&a},{&b}};
  assert(!a.OwnsPrivateShutdown());
  // Only a previously approved unload may resume. A remaining ordinary
  // tab or Quick View still owns the close path.
  b.previews.clear();
  b.ResumePrivateUnload();
  assert(!b.window_closes);
  b.unloading_=true;
  b.tabs_={&ordinary};
  b.ResumePrivateUnload();
  b.tabs_.clear();
  b.previews={&preview};
  b.ResumePrivateUnload();
  assert(!b.window_closes);
  b.previews.clear();
  b.ResumePrivateUnload();
  assert(b.window_closes==1);
  assert(a.OwnsPrivateShutdown());
  root.owners={{&a}};
  assert(!a.PrivateShutdownBlocked());
  root.opening_encrypted_profile_=true;
  assert(a.PrivateShutdownBlocked());
  const int before=a.updates;
  a.SealPrivateSpace({});
  assert(a.updates==before+1 && worker.tasks.empty());
}
"""
    with tempfile.TemporaryDirectory(prefix="aven-protected-owners-") as folder:
        binary = Path(folder) / "owners"
        subprocess.run(
            ["clang++", "-std=c++20", "-Werror", "-fsanitize=address,undefined", "-x", "c++", "-", "-o", binary],
            input=harness,
            text=True,
            check=True,
        )
        subprocess.run([binary], check=True)


if __name__ == "__main__":
    main()

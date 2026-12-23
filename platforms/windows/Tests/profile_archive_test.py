#!/usr/bin/env python3
"""Exercise the actual archive pass with controlled page/ownership/persistence peers.

No Chromium windows or browser profiles are created. Runtime coverage is separate.
"""

import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]


class ProfileArchiveTest(unittest.TestCase):
    def test_page_retention_and_commit_before_close(self):
        compiler = os.environ.get("CXX") or shutil.which("clang++")
        self.assertIsNotNone(compiler)
        source = (ROOT / "platforms/desktop/chromium/desktop.cc").read_text()
        start = source.index("std::u16string Desktop::ArchiveInactiveProfileTabs()")
        end = source.index("std::optional<ContentBlockingCore>", start)
        method = source[start:end]
        peers = r"""
#include <cassert>
#include <map>
#include <memory>
#include <optional>
#include <string>
#include <vector>
struct GURL {
  std::string value;
  explicit GURL(std::string s = {}) : value(std::move(s)) {}
  bool operator==(const GURL&) const = default;
};
namespace base {
template<class T> struct WeakPtr {
  T* p = nullptr;
  WeakPtr() = default;
  WeakPtr(T* value) : p(value) {}
  explicit operator bool() const { return p; }
  T* get() const { return p; }
  T* operator->() const { return p; }
};
struct Time {
  static Time Now() { return {}; }
  double InSecondsFSinceUnixEpoch() const { return 100000; }
};
}
struct TabState;
namespace content {
enum class Visibility { HIDDEN, VISIBLE };
struct WebContents {
  TabState* state = nullptr;
  Visibility visibility = Visibility::HIDDEN;
  bool destroyed = false, crashed = false, loading = false, handlers = false;
  int context = 1, closes = 0;
  GURL url{"https://fixture.test/old"};
  Visibility GetVisibility() const { return visibility; }
  bool IsBeingDestroyed() const { return destroyed; }
  bool IsCrashed() const { return crashed; }
  bool IsLoading() const { return loading; }
  bool NeedToFireBeforeUnloadOrUnloadEvents() const { return handlers; }
  GURL GetLastCommittedURL() const { return url; }
  int GetBrowserContext() const { return context; }
  base::WeakPtr<WebContents> GetWeakPtr() { return this; }
  void ClosePage();
};
}
struct TabState {
  std::string id = "tab", space_id = "space";
  GURL saved_url{"https://fixture.test/old"};
  bool unpresented_placeholder = false, placeholder_clear = false;
  bool close_committed = false, current_title = true;
  std::optional<unsigned> media = 0;
  static TabState* Get(content::WebContents* page) { return page->state; }
  auto ClearMediaFlags() const { return media; }
  bool IsClearPlaceholder() const { return placeholder_clear; }
  bool HasCurrentSavedTitle() const { return current_title; }
};
constexpr int AVEN_WORKSPACE_OK = 0;
struct Core {
  void* workspace = nullptr;
  static inline int commits = 0, result = 0;
  bool complete = true;
  bool archive_complete() const { return complete; }
  bool archive_candidates(void*, double now, void* sink,
      void (*visit)(void*, const char*, const char*, const char*, const char*, double)) const {
    assert(now == 100000);
    visit(sink, "tab", "space", "profile", "https://fixture.test/old", 50000);
    return true;
  }
  int archive_candidate(void*, const char* id, const char* space, const char* profile,
      const char* url, double visited, double now, char**) const {
    assert(std::string(id) == "tab" && std::string(space) == "space");
    assert(std::string(profile) == "profile" && std::string(url) == "https://fixture.test/old");
    assert(visited == 50000 && now == 100000);
    ++commits; return result;
  }
  void (*dispose)(char*) = [](char* p) { assert(!p); };
};
enum class TabClosePhase { kUnloading };
class Desktop {
 public:
  bool closing_ = false, unloading_ = false, switching_space_ = false;
  bool regular_restore_busy_ = false, profile_change = false, pending_restore = false;
  bool profile_replacement_ = false, retiring_profile_page_ = false;
  bool accessible = true, owned = true;
  int context = 1, notifications = 0, updates = 0;
  Desktop* primary = this;
  content::WebContents* selected = nullptr;
  std::map<content::WebContents*, TabClosePhase> tab_closes_;
  std::vector<int> close_checks_;
  std::vector<std::shared_ptr<content::WebContents>> tabs_;
  std::vector<base::WeakPtr<Desktop>> owners{this};
  Core core;
  struct Factory { Desktop* owner; base::WeakPtr<Desktop> GetWeakPtr() { return owner; } } weak_{this};
  std::optional<Core> GetProfileSettingsCore() const { return core; }
  Desktop* ApplicationPrimaryOwner() { return primary; }
  bool HasPendingSpaceProfileChange() const { return profile_change; }
  bool HasPendingTabRestore(const std::string&) const { return pending_restore; }
  bool IsWorkspaceProfileAccessible(const std::string&) const { return accessible; }
  bool IsWorkspacePageAccessible(content::WebContents*) const { return accessible; }
  bool SavedTabPageAbsent(const std::string&, bool value, content::WebContents* page) {
    assert(!value && page); return owned;
  }
  bool SavedPinPageAbsent(const std::string&) const { return owned; }
  int LoadedProfile(const std::string&) const { return context; }
  auto RegularWindowOwners() const { return owners; }
  content::WebContents* active() const { return selected; }
  void NotifyOtherWindowOfWorkspaceChange() { ++notifications; }
  void Update() { ++updates; }
  void CloseApprovedPage(base::WeakPtr<content::WebContents> page) {
    assert(page && page->state->close_committed);
    page->ClosePage();
  }
  std::u16string ArchiveInactiveProfileTabs();
};
void content::WebContents::ClosePage() {
  assert(Core::commits == 1 && Core::result == 0 && state->close_committed); ++closes;
}
struct Fixture {
  Desktop owner;
  TabState state;
  std::shared_ptr<content::WebContents> page = std::make_shared<content::WebContents>();
  Fixture() { Core::commits = 0; Core::result = 0; page->state = &state; owner.tabs_.push_back(page); }
  void Kept() {
    assert(owner.ArchiveInactiveProfileTabs().empty());
    assert(Core::commits == 0 && page->closes == 0 && !state.close_committed);
  }
  void Archived() {
    assert(owner.ArchiveInactiveProfileTabs().empty());
    assert(Core::commits == 1 && page->closes == 1 && state.close_committed);
    assert(owner.notifications == 1 && owner.updates == 1);
  }
};
"""
        checks = r"""
int main() {
  { Fixture f; f.Archived(); }
  { Fixture f; f.state.unpresented_placeholder = f.state.placeholder_clear = true;
    f.state.current_title = false; f.page->url = GURL("about:blank"); f.Archived(); }
  { Fixture f; f.state.unpresented_placeholder = true; f.state.current_title = false;
    f.page->url = GURL("about:blank"); f.Kept(); }
  { Fixture f; f.owner.tabs_.clear(); assert(f.owner.ArchiveInactiveProfileTabs().empty());
    assert(Core::commits == 1 && f.page->closes == 0); }
  { Fixture f; f.owner.tabs_.clear(); f.owner.owned = false; f.Kept(); }
  { Fixture f; f.owner.owned = false; f.Kept(); }
  { Fixture f; f.owner.selected = f.page.get(); f.Kept(); }
  { Fixture f; f.page->visibility = content::Visibility::VISIBLE; f.Kept(); }
  { Fixture f; f.page->loading = true; f.Kept(); }
  { Fixture f; f.page->destroyed = true; f.Kept(); }
  { Fixture f; f.page->crashed = true; f.Kept(); }
  { Fixture f; f.page->handlers = true; f.Kept(); }
  { Fixture f; f.state.current_title = false; f.Kept(); }
  { Fixture f; f.state.media.reset(); f.Kept(); }
  for (unsigned media : {1u, 2u, 4u}) { Fixture f; f.state.media = media; f.Kept(); }
  { Fixture f; f.page->url = GURL("https://fixture.test/changed"); f.Kept(); }
  { Fixture f; f.page->context = 9; f.Kept(); }
  { Fixture f; f.state.space_id = "different"; f.Kept(); }
  { Fixture f; f.owner.accessible = false; f.Kept(); }
  { Fixture f; f.owner.pending_restore = true; f.Kept(); }
  { Fixture f; f.owner.regular_restore_busy_ = true; f.Kept(); }
  { Fixture f; f.owner.switching_space_ = true; f.Kept(); }
  { Fixture f; f.owner.profile_change = true; f.Kept(); }
  { Fixture f; f.owner.unloading_ = true; f.Kept(); }
  { Fixture f; f.owner.profile_replacement_ = true; f.Kept(); }
  { Fixture f; f.owner.close_checks_.push_back(1); f.Kept(); }
  { Fixture f; f.owner.core.complete = false; f.Kept(); }
  { Fixture f; Desktop other; other.tabs_.push_back(f.page); f.owner.owners.push_back(&other); f.Kept(); }
  { Fixture f; Desktop other; f.owner.tabs_.clear(); other.tabs_.push_back(f.page);
    f.owner.owners.push_back(&other); f.Archived(); assert(other.tab_closes_.size() == 1); }
  { Fixture f; Core::result = 1; assert(!f.owner.ArchiveInactiveProfileTabs().empty());
    assert(Core::commits == 1 && f.page->closes == 0 && !f.state.close_committed);
    assert(f.owner.tab_closes_.empty() && f.owner.notifications == 0); }
}
"""
        with tempfile.TemporaryDirectory(prefix="aven-profile-archive-") as temporary:
            fixture = Path(temporary) / "fixture.cc"
            fixture.write_text(peers + method + checks)
            executable = Path(temporary) / "fixture"
            subprocess.run(
                [
                    compiler,
                    "-std=c++20",
                    "-Wall",
                    "-Wextra",
                    "-Werror",
                    "-fsanitize=address,undefined",
                    "-fno-omit-frame-pointer",
                    str(fixture),
                    "-o",
                    str(executable),
                ],
                check=True,
            )
            subprocess.run([executable], check=True)


if __name__ == "__main__":
    unittest.main()

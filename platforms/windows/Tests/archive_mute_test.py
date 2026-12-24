"""Run Desktop's actual archive completion with controlled page and workspace peers."""

import unittest
from pathlib import Path

from platforms.windows.Tests import application_quit_test, links_settings_test

ROOT = Path(__file__).resolve().parents[3]


class ArchiveMuteTests(unittest.TestCase):
    def test_restore_applies_saved_mute_before_publishing_or_navigating(self):
        source = (ROOT / "platforms/desktop/chromium/desktop.cc").read_text()
        method = application_quit_test.body(source, "void Desktop::FinishPinnedArchiveRestore(")
        links_settings_test.LinksSettingsTests.compile_run(
            self,
            r"""
#include <algorithm>
#include <cassert>
#include <memory>
#include <set>
#include <string>
#include <vector>

using GURL = std::string;
#define BUILDFLAG(flag) flag
#define IS_WIN 1
#define CHECK assert
#define CHECK_EQ(a,b) assert((a)==(b))
namespace base {
std::u16string UTF8ToUTF16(std::string) { return u"failed"; }
template<class> struct RepeatingCallback { bool Run() { return true; } };
template<class> struct OnceCallback {
  void Run(std::u16string message) { assert(message.empty()); }
};
}
struct Profile {
  bool IsRegularProfile() { return true; }
  bool IsOffTheRecord() { return false; }
};
struct WorkspaceSpace {
  struct Tab { std::string id, profile_id, url, title; bool muted; };
  std::string space_id;
  std::vector<Tab> tabs;
};
struct Window { std::set<std::string> tab_ids; };
struct Workspace {
  bool muted;
  auto PrepareArchive(std::string) { return std::pair<std::string,std::string>("url","p"); }
  auto RestoreArchive(std::string, std::string, Window*) {
    return std::pair<std::string,std::u16string>("restored",u"");
  }
  WorkspaceSpace Space(std::string, Window*) {
    return {"s", {{"other","p","url","other",!muted},{"restored","p","url","title",muted}}};
  }
};
struct TabState {
  std::string saved_url, saved_title;
  bool load_saved_url = false, unpresented_placeholder = false;
  static TabState* Get(TabState* page) { return page; }
};
namespace content {
enum class RestoreType { kRestored };
struct NavigationEntry {
  static auto Create() { return std::make_unique<NavigationEntry>(); }
  void SetURL(std::string) {}
  void SetTitle(std::string) {}
};
struct WebContents : TabState {
  struct CreateParams {
    explicit CreateParams(Profile*) {}
    bool initially_hidden = false;
  };
  static auto Create(CreateParams params) {
    assert(params.initially_hidden);
    return std::make_unique<WebContents>();
  }
  bool muted = false, added = false, restored = false;
  void SetAudioMuted(bool value) { assert(!added); muted = value; }
  WebContents& GetController() { return *this; }
  void Restore(int, RestoreType, std::vector<std::unique_ptr<NavigationEntry>>*) {
    assert(added && load_saved_url && saved_title == "title");
    restored = true;
  }
};
}
struct Desktop {
  Workspace* swift_workspace_;
  Profile profile;
  std::unique_ptr<Window> regular_window_;
  std::unique_ptr<content::WebContents> page;
  bool CanTraversePageFocus() { return true; }
  bool SupportsPinnedArchive() { return true; }
  Profile* LoadedProfile(std::string) { return &profile; }
  void Add(std::unique_ptr<content::WebContents> next, bool, std::string id, std::string, bool) {
    assert(id == "restored" && next->muted == swift_workspace_->muted);
    next->added = true;
    page = std::move(next);
  }
  void RestoreSpace(const WorkspaceSpace&, bool) {}
  void NotifyOtherWindowOfWorkspaceChange() {}
  void FinishPinnedArchiveRestore(std::string, GURL, std::string, base::RepeatingCallback<bool()>,
                                  base::OnceCallback<void(std::u16string)>, std::string);
};
ACTUAL_METHOD
int main() {
  for (bool muted : {true, false}) {
    Workspace workspace{muted};
    Desktop owner;
    owner.swift_workspace_ = &workspace;
    owner.FinishPinnedArchiveRestore("archived", "url", "p", {}, {}, "");
    assert(owner.page && owner.page->restored && owner.page->muted == muted);
  }
}
""".replace("ACTUAL_METHOD", method),
        )

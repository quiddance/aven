"""Host peers for retiring untouched Windows Essential placeholders after a Core mutation."""

import importlib.util
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
SPEC = importlib.util.spec_from_file_location("owning_peers", Path(__file__).with_name("glance_links_test.py"))
PEER = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PEER)


class SharedEssentialsTests(unittest.TestCase):
    def test_retire_only_unchanged_unused_placeholders_after_commit(self):
        desktop = (ROOT / "platforms/desktop/chromium/desktop.cc").read_text()
        source = r"""
#include <algorithm>
#include <cassert>
#include <functional>
#include <map>
#include <memory>
#include <optional>
#include <set>
#include <string>
#include <vector>

using GURL = std::string;
struct Desktop;
namespace base {
template <typename T> using WeakPtr = std::shared_ptr<T>;
template <typename F, typename... Args> auto BindOnce(F f, Args... args) {
  return [=] { std::invoke(f, args...); };
}
struct SingleThreadTaskRunner {
  static auto GetCurrentDefault() {
    static SingleThreadTaskRunner instance;
    return &instance;
  }
  bool PostTask(int, std::function<void()> task) {
    if (!accept || pending) return false;
    pending = task;
    return true;
  }
  bool accept = true;
  std::function<void()> pending;
};
}
constexpr int FROM_HERE = 1;
struct TabState {
  std::string id = "tab", space_id = "space", saved_url = "old";
  bool occupied = false, close_committed = false, workspace_close = false;
  bool IsClearPlaceholder() const { return !occupied; }
  static TabState* Get(TabState* page) { return page; }
};
namespace content {
struct WebContents : TabState, std::enable_shared_from_this<WebContents> {
  Desktop* owner = nullptr;
  auto GetWeakPtr() { return shared_from_this(); }
  Desktop* GetDelegate() const { return owner; }
};
}
using Page = content::WebContents;
struct WorkspaceSpace {
  struct Tab {
    std::string id = "tab", url = "old";
    bool selected = false, pinned = true, pending_web_navigation = false;
    bool essential = false;
  };
  std::string space_id = "space";
  std::vector<Tab> tabs{{}};
};
struct Preview {
  struct Source { std::string tab_id; } source_;
  std::string id_;
};
struct Regular {
  std::shared_ptr<Page> borrowed_tab;
  std::set<std::string> borrowed_tab_predecessors;
};
struct SpaceProfileChange {
  struct Member { std::string previous, next; };
  std::vector<Member> pages;
};
struct ProfileReplacement {
  std::optional<WorkspaceSpace::Tab> renderer_source;
  std::shared_ptr<Page> page;
};
enum AvenCoreEssentialContext {
  AVEN_ESSENTIAL_REGULAR, AVEN_ESSENTIAL_DETACHED, AVEN_ESSENTIAL_RESTORING
};
struct Workspace {
  WorkspaceSpace space;
  WorkspaceSpace Space(std::string, Regular*) { return space; }
  std::string SharedEssentials(Regular*, AvenCoreEssentialContext context, std::string) {
    return std::to_string(context);
  }
};
struct Parts {
  std::vector<std::shared_ptr<Desktop>> owners;
  auto ObservedRegularWindows() { return owners; }
  bool parked = false;
  auto RetainWorkspaceOwner() { return owners.front(); }
  bool RegularOwnerRetiring() { return false; }
  bool RetainRegisteredWindow(Desktop* owner) {
    return !parked || owner != owners.front().get();
  }
};
struct Desktop {
  Parts* parts_;
  Workspace* swift_workspace_;
  std::unique_ptr<Regular> regular_window_;
  std::vector<std::shared_ptr<Page>> tabs_, close_checks_, retiring_space_pages_;
  std::map<Page*, int> tab_closes_;
  std::shared_ptr<Page> retiring_profile_page_;
  std::shared_ptr<SpaceProfileChange> space_profile_change_;
  std::unique_ptr<ProfileReplacement> profile_replacement_;
  std::set<std::string, std::less<>> restoring_tab_ids_, glance_adoptions_;
  Page* active_ = nullptr;
  Page* checking_page_ = nullptr;
  bool closing_ = false, competing = false, protected_space = false;
  bool regular_restore_busy_ = false, switching_space_ = false;
  bool reconciling_regular_pages_ = false, detached = false;
  bool IsDetachedWindow() const { return detached; }
  bool HasPendingSpaceProfileChange() const { return !!space_profile_change_; }
  bool OwnsTab(std::string id) const {
    return competing || std::ranges::any_of(tabs_, [&](const auto& p) { return p->id == id; });
  }
  const Preview* QuickViewForPage(Page*) const { return nullptr; }
  std::vector<Preview*> QuickViews() const { return {}; }
  bool HasPendingTabRestore(std::string_view) const;
  enum class TabPageCheck { kExclusive, kEssentialOccupancy };
  bool TabPageOwnersClear(const std::string&, TabPageCheck, Page*, bool = false,
                          const SpaceProfileChange* = nullptr) const;
  std::optional<std::string> SharedEssentialsRequest(const std::string&) const;
  bool IsWorkspaceSpaceAccessible(std::string) { return !protected_space; }
  int removed = 0;
  void Remove(base::WeakPtr<Page> page) {
    assert(page->close_committed && !page->occupied);
    ++removed;
  }
  bool RetainEssentialPage(const std::string&) const;
  void RefreshEssentialPlaceholder(base::WeakPtr<Page>, std::string, std::string, GURL);
};

OWNING_METHODS

int main() {
  Parts parts;
  Workspace workspace;
  auto primary = std::make_shared<Desktop>();
  primary->parts_ = &parts;
  primary->swift_workspace_ = &workspace;
  parts.owners.push_back(primary);
  auto window = std::make_shared<Desktop>();
  window->parts_ = &parts;
  window->swift_workspace_ = &workspace;
  parts.owners.push_back(window);
  auto* queue = base::SingleThreadTaskRunner::GetCurrentDefault();
  auto retain = [&] { return primary->RetainEssentialPage("tab"); };
  auto exclusive = [&] {
    return window->TabPageOwnersClear("tab", Desktop::TabPageCheck::kExclusive, nullptr);
  };
  assert(!retain() && !queue->pending && exclusive());
  primary->restoring_tab_ids_.insert("unrelated");
  assert(window->SharedEssentialsRequest("") == "0");
  primary->restoring_tab_ids_.insert("tab");
  assert(window->SharedEssentialsRequest("") == "0");  // A pending ordinary pin.
  // A split Essential occurs only in the complete tab list, with no sidebar tile.
  workspace.space.tabs.front().essential = true;
  assert(window->SharedEssentialsRequest("") == "2" && retain());
  window->detached = true;
  assert(window->SharedEssentialsRequest("") == "1");
  window->detached = false;
  primary->restoring_tab_ids_.clear();
  // The callback still runs on the parked primary while the child uses Settings.
  parts.parked = true;
  assert(!retain() && !queue->pending);
  // A swap in another window must not create phantom pins or block address edits.
  primary->profile_replacement_ = std::make_unique<ProfileReplacement>();
  auto& swap = *primary->profile_replacement_;
  swap.renderer_source.emplace();
  assert(retain());
  swap.renderer_source->id = "other";
  assert(!retain() && !exclusive());
  primary->switching_space_ = true;
  assert(!retain());
  // Moving one shared tile into a folder sets this transaction on all owners.
  auto change = std::make_shared<SpaceProfileChange>();
  change->pages.push_back({"source", "replacement"});
  window->space_profile_change_ = primary->space_profile_change_ = change;
  assert(!retain() && !exclusive());
  change->pages.push_back({"tab", ""});
  assert(retain());
  change->pages.pop_back();
  auto page = std::make_shared<Page>();
  page->owner = window.get();
  window->tabs_.push_back(page);
  // Keep the unrelated operations active while checking clear placeholders.
  swap.page = page;
  assert(retain() && !queue->pending);
  swap.page.reset();
  window->restoring_tab_ids_.insert("tab");
  assert(retain() && !queue->pending);
  window->restoring_tab_ids_.clear();
  for (auto flag : {&primary->competing, &page->occupied,
                    &page->workspace_close, &page->close_committed}) {
    *flag = true;
    assert(retain() && !queue->pending);
    *flag = false;
  }
  queue->accept = false;
  assert(retain() && !queue->pending);
  queue->accept = true;
  assert(!retain() && queue->pending);
  auto finish = std::move(queue->pending);
  finish();  // Save failed or only the label changed.
  assert(!window->removed && !page->close_committed);
  auto& tab = workspace.space.tabs.front();
  tab.url = "new";
  for (auto flag : {&primary->competing, &window->closing_, &window->protected_space,
                    &page->occupied, &page->workspace_close,
                    &tab.selected, &tab.pending_web_navigation}) {
    *flag = true;
    finish();
    *flag = false;
  }
  window->active_ = page.get();
  finish();
  window->active_ = nullptr;
  page->id = "other";
  finish();
  page->id = "tab";
  page->saved_url = "newer";
  finish();
  page->saved_url = "old";
  assert(!window->removed && !page->close_committed);
  finish();  // Successfully edited shortcut.
  finish();
  assert(window->removed == 1 && page->close_committed);
  page->close_committed = false;
  workspace.space.tabs.clear();
  finish();  // Unused generated copy dropped on rollback.
  assert(window->removed == 2 && page->close_committed);
}
"""
        methods = "\n".join(
            PEER.method(desktop, signature)
            for signature in (
                "bool Desktop::HasPendingTabRestore(",
                "bool Desktop::TabPageOwnersClear(",
                "bool Desktop::RetainEssentialPage(",
                "void Desktop::RefreshEssentialPlaceholder(",
                "std::optional<std::string> Desktop::SharedEssentialsRequest(",
            )
        )
        PEER.BASE.LinksSettingsTests.compile_run(self, source.replace("OWNING_METHODS", methods))

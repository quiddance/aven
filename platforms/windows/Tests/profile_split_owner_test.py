"""Exercise the desktop replacement loader against two controlled window owners."""

import subprocess
import tempfile
from pathlib import Path

from application_quit_test import body

ROOT = Path(__file__).resolve().parents[3]


def main() -> None:
    source = (ROOT / "platforms/desktop/chromium/desktop.cc").read_text()
    method = body(source, "content::WebContents* Desktop::FinishBackgroundLink(")
    harness = r"""
#include <algorithm>
#include <array>
#include <cassert>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <vector>

template<class T> struct Ref {
  T* value;
  T* get() const { return value; }
  T* operator->() const { return value; }
  explicit operator bool() const { return value; }
  Ref GetWeakPtr() const { return *this; }
};
struct Profile {
  bool IsRegularProfile() { return true; }
  bool IsOffTheRecord() { return false; }
};
struct TabState {
  std::string id, space_id, saved_url, saved_title;
  bool pending_web_navigation = false, attempted_pending_load = false;
  int back_opener = 0;
  std::optional<int> pending_initiator;
  static TabState* Get(TabState* page) { return page; }
};
namespace content {
struct NavigationController {
  struct LoadURLParams {
    explicit LoadURLParams(const std::string& url) { assert(url == "https://page.test/"); }
    int frame_tree_node_id = 0;
    std::optional<int> initiator_origin;
  };
  int loads = 0;
  int* LoadURLWithParams(LoadURLParams& load) {
    assert(load.initiator_origin);
    ++loads;
    return nullptr;
  }
};
struct WebContents : TabState {
  struct CreateParams { Profile* profile; bool initially_hidden = false; };
  static inline std::function<void()> during_creation;
  static auto Create(CreateParams params) {
    assert(params.profile && params.initially_hidden);
    during_creation();
    return std::make_unique<WebContents>();
  }
  bool muted = false;
  void SetAudioMuted(bool value) { muted = value; }
  Ref<WebContents> GetWeakPtr() { return {this}; }
  NavigationController navigation;
  auto& GetController() { return navigation; }
};
}
struct WorkspaceSpace {
  struct Tab {
    std::string id = "replacement", title = "Page", url = "https://page.test/", profile_id = "chosen";
    bool pending_web_navigation = true, selected = false, muted = false;
  };
  std::string space_id = "shared";
  std::vector<Tab> tabs{Tab{}};
};
struct BackgroundLink {
  std::string tab = "replacement", space = "shared", params;
  WorkspaceSpace::Tab target_tab;
  WorkspaceSpace::Tab* target = &target_tab;
  bool profile_replacement = true;
  int source = 0;
  struct Callback {
    explicit operator bool() { return false; }
    void Run(int) { assert(false); }
  } callback;
};
struct Workspace {
  struct Split { std::vector<std::string> panes{"sibling", "replacement"}; };
  WorkspaceSpace Space(std::string, WorkspaceSpace* window) { return *window; }
  std::array<Split, 1> SplitGroups(bool& complete, WorkspaceSpace*) { complete = true; return {}; }
  bool CanNavigate(std::string, std::string profile, std::string tab, WorkspaceSpace*) {
    return profile == "chosen" && tab == "replacement";
  }
};
struct Desktop {
  using Page = content::WebContents;
  Ref<Desktop> weak_{this};
  static inline Workspace workspace;
  Workspace* swift_workspace_ = &workspace;
  std::unique_ptr<WorkspaceSpace> regular_window_ = std::make_unique<WorkspaceSpace>();
  std::string active_space_id_ = "shared";
  bool accessible = true, activated = false;
  int updates = 0, projection_updates = 0;
  std::vector<std::unique_ptr<Page>> tabs_;
  static inline int focused = 0;
  static inline std::array<Ref<Desktop>, 2> owners;
  static inline Profile profile;
  Profile* LoadedProfile(std::string) { return &profile; }
  auto RegularWindowOwners() { return owners; }
  std::optional<int> RegularPageHost(std::string, const auto&, bool) { return focused; }
  bool OwnsBackgroundLinkTarget(const BackgroundLink&, bool* muted = nullptr) {
    if (muted) *muted = regular_window_->tabs.front().muted;
    return tabs_.empty();
  }
  bool IsWorkspaceSpaceAccessible(std::string) { return accessible; }
  bool IsWorkspaceProfileAccessible(std::string) { return accessible; }
  void FinishSavedRegularTabSelection(WorkspaceSpace, std::string, std::string) { assert(false); }
  void ShowRegularWindowWarning(std::u16string, std::u16string) { assert(false); }
  void Add(std::unique_ptr<Page> page, bool activate, std::string id, std::string space, bool) {
    assert(id == "replacement" && space == "shared");
    assert(page->muted == regular_window_->tabs.front().muted);
    activated = activate;
    tabs_.push_back(std::move(page));
  }
  void Update() { ++updates; }
  void QueueFolderProjectionUpdate() { ++projection_updates; }
  Page* FinishBackgroundLink(std::unique_ptr<BackgroundLink>, std::string);
};
ACTUAL_METHOD
int main() {
  for (int initial : {0, 1}) for (int final : {0, 1})
    for (bool selected : {false, true}) for (bool accessible : {false, true}) {
      Desktop windows[2];
      Desktop::owners = {windows[0].weak_, windows[1].weak_};
      Desktop::focused = initial;
      content::WebContents::during_creation = [&] {
        Desktop::focused = final;
        windows[final].regular_window_->tabs.front().selected = selected;
        windows[final].regular_window_->tabs.front().muted = !selected;
        windows[final].accessible = accessible;
      };
      auto request = std::make_unique<BackgroundLink>();
      request->target_tab.muted = selected;
      auto* page = windows[0].FinishBackgroundLink(std::move(request), {});
      assert(windows[1 - final].tabs_.empty() && !windows[1 - final].updates);
      auto& destination = windows[final];
      if (!accessible) {
        assert(!page && destination.tabs_.empty() && !destination.updates);
        continue;
      }
      assert(page && destination.tabs_.size() == 1 && destination.tabs_.front().get() == page);
      assert(destination.activated == selected && destination.updates == 1);
      assert(page->muted == !selected && destination.projection_updates == 1);
      assert(page->pending_web_navigation && page->navigation.loads == 1);
    }
}
""".replace("ACTUAL_METHOD", method)
    with tempfile.TemporaryDirectory(prefix="aven-profile-split-") as directory:
        path = Path(directory)
        (path / "test.cc").write_text(harness)
        subprocess.run(
            ["clang++", "-std=c++23", "-fsanitize=address,undefined", str(path / "test.cc"), "-o", str(path / "test")],
            check=True,
        )
        subprocess.run([str(path / "test")], check=True)
    print("Passed 16 split replacement checks across two window owners")


if __name__ == "__main__":
    main()

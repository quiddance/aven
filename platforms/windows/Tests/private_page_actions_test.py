"""Check private page-action availability independently of keyboard focus."""

import subprocess
import tempfile
from pathlib import Path

from platforms.windows.Tests.glance_links_test import method

ROOT = Path(__file__).resolve().parents[3]


def main():
    native = (ROOT / "platforms/windows/chromium/pinned_private_page.h").read_text()
    actual = "\n".join(
        method(native, signature)
        for signature in (
            "bool PageActionsOwnerAvailable() const",
            "bool EmptyExtensionWindow() const",
            "base::WeakPtr<content::WebContents> PageActionsPage() const",
        )
    )
    window = (ROOT / "platforms/windows/chromium/window.cc").read_text()
    focus = "\n".join(
        method(window, signature)
        for signature in ("void ClosePrivatePageActions(bool focus)", "void RestorePrivatePageActionFocus(")
    )
    tabs = (ROOT / "platforms/windows/chromium/pinned_private_tab_pages.h").read_text()
    visibility = method(tabs, "inline void PinnedPrivateTabPages::Tab::RefreshPageActions()")
    effects = "\n".join(
        "inline void " + method(tabs, "PinnedPrivateTabPages::Tab::" + name + "(")
        for name in (
            "OnVisibilityChanged",
            "OnAudioStateChanged",
            "DidStartLoading",
            "DidStopLoading",
            "DocumentOnLoadCompletedInPrimaryMainFrame",
        )
    )
    source = (
        r"""
#include <cassert>
#include <functional>
#include <memory>
#include <optional>
#include <utility>
#include <vector>
namespace base { template<class T> using WeakPtr=T*; }
struct Profile { bool otr=true; bool IsOffTheRecord() const { return otr; } };
struct Window { bool visible=true, enabled=true; };
bool IsWindowVisible(Window* w) { return w->visible; }
bool IsWindowEnabled(Window* w) { return w->enabled; }
struct Tabs {
  bool working=false,id=false;
  std::vector<int> data;
  bool busy() const {return working;}
  bool selected_id() const {return id;}
  auto rows() const {return data;}
};
namespace content {
enum class Visibility { VISIBLE, OCCLUDED, HIDDEN };
struct WebContents {
  void* delegate=nullptr; Profile* profile=nullptr;
  bool destroyed=false, crashed=false, loading=false;
  Visibility visibility=Visibility::VISIBLE;
  void* GetDelegate() { return delegate; }
  Profile* GetBrowserContext() { return profile; }
  bool IsBeingDestroyed() { return destroyed; }
  bool IsCrashed() { return crashed; }
  bool IsLoading() { return loading; }
  Visibility GetVisibility() { return visibility; }
  WebContents* GetWeakPtr() { return this; }
};
}
struct Owner {
  Profile profile; Profile* profile_=&profile;
  Window window; struct { Window* window; } key_{&window};
  Tabs tabs; Tabs* tabs_=&tabs;
  bool owned=true, tabs_presentation_failed_=false, tabs_close_dispatched_=false,
       close_requested_=false, close_pending_=false, dialog_=false,
       command_open_=false, recent_presented_=false;
  content::WebContents first{this, &profile}, second{this, &profile};
  content::WebContents* selected=&first;
  bool IsOwnedWindow() const { return owned; }
  content::WebContents* CurrentPage() const { return selected; }
ACTUAL
};
#define FROM_HERE 0
namespace base {
template<class F, class... A> auto BindOnce(F f, A... args) { return std::bind(f, args...); }
struct SingleThreadTaskRunner {
  std::vector<std::function<void()>> tasks;
  static SingleThreadTaskRunner* GetCurrentDefault() { static SingleThreadTaskRunner r; return &r; }
  void PostTask(int, std::function<void()> task) { tasks.push_back(task); }
  void Run() { auto copy=std::exchange(tasks, {}); for(auto& task:copy) task(); }
};
}
struct PrivateWindowKey { int window=1; bool operator==(const PrivateWindowKey&) const=default; };
struct PinnedPageActionTarget { int page=1, document=1; bool operator==(const PinnedPageActionTarget&) const=default; };
struct Context { void* get() { return this; } explicit operator bool() const { return true; } };
struct Actions { int closes=0; void close(int, void*) { ++closes; } };
struct PrivatePage { int focus=0; void FocusAfterRecentTabs(int, int) { ++focus; } };
struct WindowsWindow {
  struct Factory { WindowsWindow* value; auto GetWeakPtr() { return value; } } weak_factory_{this};
  bool private_page_actions_bound_=true;
  unsigned private_tools_=42;
  Context private_tab_context_;
  PrivateWindowKey private_key_;
  Actions actions; Actions* pinned_page_actions_=&actions;
  PrivatePage page; PrivatePage* private_page_=&page;
  std::optional<PinnedPageActionTarget> private_page_action_target_{PinnedPageActionTarget{}};
  std::optional<PinnedPageActionTarget> current{PinnedPageActionTarget{}};
  auto CurrentPrivatePageActionTarget() { return current; }
  static bool SamePinnedPageActionTarget(const PinnedPageActionTarget& a,const PinnedPageActionTarget& b) { return a==b; }
FOCUS
};
struct PinnedPrivateTabPages {
  struct Closure { bool bound=true; int count=0; explicit operator bool() const {return bound;} void Run(){++count;} };
  struct { Closure page_actions_changed; } callbacks_;
  int* chosen=nullptr; int* selected(){return chosen;}
  struct Tab {
    PinnedPrivateTabPages* owner_=nullptr;
    std::unique_ptr<int> page=std::make_unique<int>(0);
    void RefreshPageActions();
    void OnVisibilityChanged(content::Visibility);
    void OnAudioStateChanged(bool);
    void DidStartLoading();
    void DidStopLoading();
    void DocumentOnLoadCompletedInPrimaryMainFrame();
  };
};
VISIBILITY
EFFECTS
void CheckVisibility() {
  PinnedPrivateTabPages owner; PinnedPrivateTabPages::Tab tab;
  tab.owner_=&owner; owner.chosen=tab.page.get();
  tab.OnVisibilityChanged(content::Visibility::VISIBLE);
  tab.OnVisibilityChanged(content::Visibility::HIDDEN);
  tab.OnAudioStateChanged(true);
  tab.DidStartLoading();
  tab.DocumentOnLoadCompletedInPrimaryMainFrame();
  tab.DidStopLoading();
  assert(owner.callbacks_.page_actions_changed.count==6);
  owner.chosen=nullptr; tab.OnVisibilityChanged(content::Visibility::VISIBLE);
  assert(owner.callbacks_.page_actions_changed.count==6);
  owner.chosen=tab.page.get(); owner.callbacks_.page_actions_changed.bound=false;
  tab.OnVisibilityChanged(content::Visibility::VISIBLE);
  assert(owner.callbacks_.page_actions_changed.count==6);
  tab.owner_=nullptr; tab.OnVisibilityChanged(content::Visibility::VISIBLE);
}
void CheckFocus() {
  auto* runner=base::SingleThreadTaskRunner::GetCurrentDefault();
  WindowsWindow w; w.ClosePrivatePageActions(true);
  assert(!w.private_tools_);
  assert(w.actions.closes==1 && !w.private_page_action_target_ && w.page.focus==0);
  runner->Run(); assert(w.page.focus==1);
  w.private_page_action_target_=w.current; w.ClosePrivatePageActions(true);
  ++w.private_key_.window; runner->Run(); assert(w.page.focus==1);
  w.private_page_action_target_=w.current; w.ClosePrivatePageActions(true);
  ++w.current->document; runner->Run(); assert(w.page.focus==1);
  w.private_page_action_target_=w.current; w.ClosePrivatePageActions(false);
  assert(runner->tasks.empty() && w.page.focus==1);
}
int main() {
  CheckFocus(); CheckVisibility();
  Owner owner; assert(owner.PageActionsPage()==&owner.first);
  owner.selected=&owner.second; assert(owner.PageActionsPage()==&owner.second);
  owner.second.visibility=content::Visibility::OCCLUDED;
  assert(owner.PageActionsPage()==&owner.second);
  assert(!owner.EmptyExtensionWindow());
  owner.selected=nullptr;
  assert(owner.EmptyExtensionWindow());
  owner.tabs.data={1}; assert(!owner.EmptyExtensionWindow());
  owner.tabs.data.clear(); owner.tabs.id=true; assert(!owner.EmptyExtensionWindow());
  auto refuse=[](auto change) {
    Owner o; change(o); assert(!o.PageActionsPage());
    if (!o.PageActionsOwnerAvailable()) { o.selected=nullptr; assert(!o.EmptyExtensionWindow()); }
  };
  refuse([](Owner& o){o.owned=false;});
  refuse([](Owner& o){o.tabs_=nullptr;});
  refuse([](Owner& o){o.tabs.working=true;});
  refuse([](Owner& o){o.tabs_presentation_failed_=true;});
  refuse([](Owner& o){o.tabs_close_dispatched_=true;});
  refuse([](Owner& o){o.close_requested_=true;});
  refuse([](Owner& o){o.close_pending_=true;});
  refuse([](Owner& o){o.dialog_=true;});
  refuse([](Owner& o){o.command_open_=true;});
  refuse([](Owner& o){o.recent_presented_=true;});
  refuse([](Owner& o){o.profile.otr=false;});
  refuse([](Owner& o){o.window.visible=false;});
  refuse([](Owner& o){o.window.enabled=false;});
  refuse([](Owner& o){o.selected=nullptr;});
  refuse([](Owner& o){o.first.delegate=nullptr;});
  refuse([](Owner& o){o.first.profile=nullptr;});
  refuse([](Owner& o){o.first.destroyed=true;});
  refuse([](Owner& o){o.first.crashed=true;});
  refuse([](Owner& o){o.first.loading=true;});
  refuse([](Owner& o){o.first.visibility=content::Visibility::HIDDEN;});
}
""".replace("ACTUAL", actual)
        .replace("FOCUS", focus)
        .replace("VISIBILITY", visibility)
        .replace("EFFECTS", effects)
    )
    with tempfile.TemporaryDirectory(prefix="aven-private-actions-") as directory:
        path = Path(directory)
        (path / "test.cc").write_text(source)
        subprocess.run(
            ["clang++", "-std=c++20", "-fsanitize=address,undefined", str(path / "test.cc"), "-o", str(path / "test")],
            check=True,
        )
        subprocess.run([str(path / "test")], check=True)
    print("Private Page Actions: selected/occluded page, owner/profile/loading/modal refusal PASS")


if __name__ == "__main__":
    main()

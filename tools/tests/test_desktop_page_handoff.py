"""Run the desktop selection and native adapter code against a deferred Views layout."""

import unittest
from pathlib import Path

from platforms.windows.Tests import links_settings_test
from platforms.windows.Tests.glance_links_test import method

PLATFORMS = Path(__file__).resolve().parents[2] / "platforms"


def fixture():
    desktop = (PLATFORMS / "desktop/chromium/desktop.cc").read_text()
    windows = (PLATFORMS / "windows/chromium/window.cc").read_text()
    linux = (PLATFORMS / "linux/chromium/window.cc").read_text()
    return (
        PEERS.replace("FOCUS_ACTIVE", method(desktop, "void Desktop::FocusActive("))
        .replace("LOAD_PAGE", method(desktop, "void Desktop::LoadVisiblePage("))
        .replace("WINDOWS_LAYOUT", method(windows, "void LayoutSelectedPage("))
        .replace("LINUX_LAYOUT", method(linux, "void LayoutSelectedPage("))
        .replace("LINUX_MOUNT", method(linux, "bool HasSinglePage("))
    )


class DesktopPageHandoffTests(unittest.TestCase):
    def test_immediate_layout_and_focus_on_both_clients(self):
        source = fixture()
        for client in ("Windows", "Linux"):
            with self.subTest(client=client):
                flags = f"#define IS_WIN {int(client == 'Windows')}\n"
                links_settings_test.LinksSettingsTests.compile_run(self, flags + source)


PEERS = r"""
#include <algorithm>
#include <cassert>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <utility>
#include <vector>
#define BUILDFLAG(flag) flag

namespace content {
enum class Visibility { HIDDEN, VISIBLE };
struct NavigationController {
  struct LoadURLParams {
    explicit LoadURLParams(int) {}
    std::optional<int> initiator_origin;
  };
  int navigations = 0;
  bool needs_reload = false;
  void LoadIfNecessary() {
    if (std::exchange(needs_reload, false))
      ++navigations;
  }
  void LoadURLWithParams(LoadURLParams&) { ++navigations; }
};
struct WebContents : std::enable_shared_from_this<WebContents> {
  Visibility visibility = Visibility::HIDDEN;
  NavigationController controller;
  bool permitted = true, owned = true;
  int focuses = 0, visible_focuses = 0;
  auto GetVisibility() { return visibility; }
  auto& GetController() { return controller; }
  struct Weak {
    std::weak_ptr<WebContents> value;
    Weak(std::nullptr_t) {}
    Weak(std::weak_ptr<WebContents> page) : value(page) {}
    WebContents* get() const { return value.lock().get(); }
    WebContents* operator->() const { return get(); }
    explicit operator bool() const { return get(); }
  };
  Weak GetWeakPtr() { return weak_from_this(); }
  void Focus() {
    ++focuses;
    if (visibility == Visibility::VISIBLE)
      ++visible_focuses;
  }
};
}
namespace base {
template <class T> using WeakPtr = typename T::Weak;
}
using Page = content::WebContents;
using Visibility = content::Visibility;
struct SplitGroup {
  std::vector<Page*> pages;
  std::vector<std::string> pane_ids;
};
struct TabState {
  bool pending_web_navigation = false, load_saved_url = true;
  bool attempted_pending_load = false;
  int saved_url = 0, presentations = 0;
  std::optional<int> pending_initiator;
  void MarkPresented() { ++presentations; }
  static TabState* Get(Page*) { static TabState state; return &state; }
};
struct WebView {
  Page* mounted = nullptr;
  bool drawn = true;
  Page* web_contents() const { return mounted; }
  bool IsDrawn() const { return drawn; }
  void Attach(Page* page) {
    if (page == mounted)
      return;
    if (mounted)
      mounted->visibility = Visibility::HIDDEN;
    mounted = page;  // NativeViewHost::Attach schedules layout, not Show.
  }
};
struct Widget {
  WebView* view;
  int layouts = 0;
  std::function<void()> on_layout = {};
  void LayoutRootViewIfNecessary() {
    ++layouts;
    assert(view->mounted && view->drawn && view->mounted->permitted);
    view->mounted->visibility = Visibility::VISIBLE;
    if (auto callback = std::exchange(on_layout, {}))
      callback();
  }
};

struct Desktop {
  virtual ~Desktop() = default;
  virtual void LayoutSelectedPage(Page*) = 0;
  struct Factory {
    std::shared_ptr<int> life = std::make_shared<int>(0);
    struct Weak {
      std::weak_ptr<int> value;
      explicit operator bool() const { return !value.expired(); }
    };
    Weak GetWeakPtr() { return {life}; }
  } weak_;
  WebView view;
  Widget widget{&view};
  Page* active_ = nullptr;
  struct Find { Page* target; Page* web_contents() const { return target; } };
  std::optional<Find> find_;
  int dismissals = 0;
  std::function<void()> on_dismiss;
  void DismissFind(bool focus) {
    assert(find_ && !focus);
    ++dismissals;
    find_.reset();
    if (on_dismiss) on_dismiss();
  }
  bool closing_ = false, available = true, foreground = true;
  std::optional<SplitGroup> split_layout_;
  std::optional<SplitGroup> DisplaySplit() const { return split_layout_; }
#if BUILDFLAG(IS_WIN)
  std::string selected_folio;
  std::string SelectedFolioTab() const { return selected_folio; }
#endif
  int empty_focus = 0, preview_focus = 0;
  struct Preview { Page value; Page* page() { return &value; } } preview, *quick_view_ = nullptr;
  bool CanFocusQuickView(Page*) { return true; }
  void FocusQuickView(Page&) { ++preview_focus; }
  void FocusEmptyPage() { ++empty_focus; }
  bool RegularBrowsingContainerAvailable() const { return available; }
  bool CanFocusAfterSpaceSwitch() const { return foreground; }
  bool InActiveSpace(Page* page) const { return page->owned; }
  bool IsWorkspacePageAccessible(Page* page) const { return page->permitted; }
  bool SupportsPendingWebNavigation() { return true; }
  bool CanNavigate(int, Page*) { return true; }
  void RetryProfileAcknowledgment(Page*) {}
  void ReconcileRegularPageHosts() {}
  void Update() { view.Attach(active_); }
  void FocusActive(bool focus_page);
  void LoadVisiblePage(Page* page);
};
FOCUS_ACTIVE
LOAD_PAGE
struct Windows : Desktop {
  Widget* renderer_ = &widget;
  struct Pane { WebView* web; } panes_[1]{{&view}};
  bool RegularViewportMounted(Page* page) const {
    return RegularBrowsingContainerAvailable() && view.web_contents() == page;
  }
  WINDOWS_LAYOUT
};
struct Linux : Desktop {
  Widget* widget_ = &widget;
  Linux* surface_ = this;
  WebView* page_ = &view;
  LINUX_MOUNT
  LINUX_LAYOUT
};

template <typename Client>
void Exercise() {
  Client client;
  auto first = std::make_shared<Page>(), second = std::make_shared<Page>();
  first->controller.needs_reload = true;
  client.active_ = first.get();
  client.FocusActive(false);
  assert(first->controller.navigations == 1 && first->focuses == 0);
  assert(first->visibility == Visibility::VISIBLE);
  client.find_ = typename Client::Find{first.get()};
  client.FocusActive(true);
  assert(client.find_ && !client.dismissals);
  assert(client.widget.layouts == 1 && first->focuses == 1);
  for (int i = 0; i < 30; ++i) {
    auto& next = i % 2 ? first : second;
    auto& prior = i % 2 ? second : first;
    client.active_ = next.get();
    client.FocusActive(true);
    assert(!client.find_ && client.dismissals == 1);
    assert(prior->visibility == Visibility::HIDDEN);
    assert(next->visibility == Visibility::VISIBLE);
    assert(client.widget.layouts == i + 2);
  }
  assert(first->focuses == 16 && second->focuses == 15);
  assert(first->visible_focuses == 16 && second->visible_focuses == 15);
  assert(first->controller.navigations == 1 && second->controller.navigations == 0);
  client.quick_view_ = &client.preview;
  client.FocusActive(true);
  assert(client.preview_focus == 1 && first->focuses == 16);
  client.quick_view_ = nullptr;
  client.find_ = typename Client::Find{first.get()};
  client.active_ = nullptr;
  client.FocusActive(true);
  assert(!client.find_ && client.dismissals == 2);
  assert(client.empty_focus == 1 && first->visibility == Visibility::HIDDEN);

  Client split;
  split.active_ = first.get();
  split.split_layout_ = SplitGroup{{first.get(), second.get()}, {"first", "second"}};
  second->controller.needs_reload = true;
  split.FocusActive(true);
  assert(split.widget.layouts == 0 && first->focuses == 17);
  assert(second->controller.navigations == 1 && second->focuses == 15);
  split.find_ = typename Client::Find{first.get()};
  split.active_ = second.get();
  split.on_dismiss = [&] { split.active_ = first.get(); };
  split.FocusActive(true);
  assert(!split.find_ && first->focuses == 17 && second->focuses == 15);

#if BUILDFLAG(IS_WIN)
  // Restoring a selected native pane loads its web sibling without moving focus.
  Client native;
  native.selected_folio = "folio";
  native.split_layout_ = SplitGroup{{nullptr, second.get()}, {"folio", "second"}};
  second->controller.needs_reload = true;
  native.FocusActive(true);
  assert(!native.empty_focus && !native.widget.layouts);
  assert(second->controller.navigations == 2 && second->focuses == 15);
#endif

  for (int event = 0; event < 10; ++event) {
    Client owner;
    auto page = std::make_shared<Page>();
    owner.active_ = page.get();
    if (event == 0) owner.available = false;
    if (event == 1) owner.view.drawn = false;
    if (event == 2) page->permitted = false;
    owner.widget.on_layout = [&] {
      if (event == 3) owner.foreground = false;
      if (event == 4) owner.active_ = second.get();
      if (event == 5) page->owned = false;
      if (event == 6) page->permitted = false;
      if (event == 7) owner.weak_.life.reset();
      if (event == 8) { owner.active_ = nullptr; page.reset(); }
      if (event == 9) {
        owner.active_ = second.get();
        owner.FocusActive(false);
      }
    };
    owner.FocusActive(true);
    assert(owner.widget.layouts == (event >= 3) + (event == 9));
    assert(!page || page->focuses == 0);
    assert(second->focuses == 15 && owner.empty_focus == 0);
  }
}
int main() {
#if BUILDFLAG(IS_WIN)
  Exercise<Windows>();
#else
  Exercise<Linux>();
#endif
}
"""

"""Exercise the embedded Save Page request through delayed picker callbacks."""

import re
import unittest
from pathlib import Path

from platforms.windows.Tests import links_settings_test

ROOT = Path(__file__).resolve().parents[2]
WINDOWS = ROOT / "platforms/windows/chromium"


class SavePageTests(unittest.TestCase):
    def test_original_owner_document_and_save_policy(self):
        adapter = re.sub(r"^#include .*?$", "", (WINDOWS / "pinned_save_page.h").read_text(), flags=re.MULTILINE)
        patch = (WINDOWS / "pinned_save_page.patch").read_text()
        picker = "\n".join(line[1:] for line in patch.splitlines() if line.startswith(("+", " ")))
        choose = picker[picker.index("    const HWND owner =") : picker.index("    if (!select_file_dialog_)")]
        commit = picker[picker.index("  // Validate before touching") : picker.index("  RenderProcessHost* process")]
        fixture = r"""
#include <cassert>
#include <memory>
#include <utility>
#include <vector>
struct Window {
  Window* parent = nullptr;
  bool enabled = true, visible = true, iconic = false;
  int thread = 1;
  auto* GetHost() { return this; }
  bool IsVisible() { return visible; }
  auto* GetAcceleratedWidget() { return this; }
};
using HWND = Window*;
HWND foreground;
constexpr int GA_ROOT = 2;
HWND GetParent(HWND w) { return w->parent; }
HWND GetAncestor(HWND w, int) {
  while (w->parent) w = w->parent;
  return w;
}
bool IsWindowVisible(HWND w) { return w->visible; }
bool IsWindowEnabled(HWND w) { return w->enabled; }
bool IsIconic(HWND w) { return w->iconic; }
int GetCurrentThreadId() { return 1; }
int GetWindowThreadProcessId(HWND w, void*) { return w->thread; }
HWND GetForegroundWindow() { return foreground; }
namespace base {
struct SupportsUserData {
  struct Data { virtual ~Data() = default; };
  std::unique_ptr<Data> data;
  Data* GetUserData(const void*) { return data.get(); }
  void SetUserData(const void*, std::unique_ptr<Data> d) { data = std::move(d); }
  auto TakeUserData(const void*) { return std::move(data); }
};
}
using GURL = int;
struct Profile {
  bool shutdown = false, private_window = false;
  static Profile* FromBrowserContext(Profile* p) { return p; }
  bool ShutdownStarted() { return shutdown; }
  bool IsOffTheRecord() { return private_window; }
};
namespace content {
struct Page {};
enum class Visibility { VISIBLE, OCCLUDED, HIDDEN };
struct NavigationEntry {
  int id = 1, url = 10;
  int GetUniqueID() { return id; }
  int GetURL() { return url; }
};
struct WebContents;
struct WeakDocumentPtr {
  WebContents* page;
  int generation;
  WebContents* AsRenderFrameHostIfValid() const;
};
struct WebContentsObserver {
  WebContents* page;
  explicit WebContentsObserver(WebContents* source);
  virtual ~WebContentsObserver() = default;
  WebContents* web_contents() const { return page; }
  void Observe(WebContents* p) { page = p; }
  virtual void PrimaryPageChanged(Page&) {}
};
struct WebContents : base::SupportsUserData {
  Window* viewport = nullptr;
  Profile profile;
  NavigationEntry entry;
  WebContentsObserver* observer = nullptr;
  Visibility visibility = Visibility::VISIBLE;
  int saves = 0, generation = 1;
  bool active = true, allowed = true, destroying = false, crashed = false;
  bool IsBeingDestroyed() { return destroying; }
  bool IsCrashed() { return crashed; }
  bool IsRenderFrameLive() { return true; }
  bool IsContentsActive(WebContents*) { return active; }
  bool NeedsReload() { return false; }
  Profile* GetBrowserContext() { return &profile; }
  Window* GetNativeView() { return viewport; }
  Visibility GetVisibility() { return visibility; }
  WebContents& GetController() { return *this; }
  WebContents* GetDelegate() { return this; }
  WebContents* GetPrimaryMainFrame() { return this; }
  int GetLastCommittedURL() { return entry.url; }
  NavigationEntry* GetLastCommittedEntry() { return &entry; }
  NavigationEntry* GetVisibleEntry() { return &entry; }
  WeakDocumentPtr GetWeakDocumentPtr() { return {this, generation}; }
  void OnSavePage() { ++saves; }
};
WebContentsObserver::WebContentsObserver(WebContents* p) : page(p) { p->observer = this; }
WebContents* WeakDocumentPtr::AsRenderFrameHostIfValid() const {
  return generation == page->generation ? page : nullptr;
}
}
struct ChromeSelectFilePolicy { explicit ChromeSelectFilePolicy(content::WebContents*) {} };
namespace platform_util { HWND GetTopLevel(HWND window) { return window; } }
namespace aven {
HWND PinnedPrivateDownloadOwner(content::WebContents* page, int, bool returning) {
  if (!page->active || (!returning && !page->viewport->parent->enabled))
    return nullptr;
  return page->viewport;
}
HWND CreatePinnedPrivateSaveFileDialog(void*, std::unique_ptr<ChromeSelectFilePolicy>, HWND owner) {
  assert(owner == GetAncestor(owner, GA_ROOT));
  return owner;
}
}
namespace ui {
struct SelectFileDialog {
  static HWND Create(void*, std::unique_ptr<ChromeSelectFilePolicy>) {
    // Embedded child windows must never use Chromium's ordinary owner path.
    assert(false);
    return nullptr;
  }
};
}
ADAPTER
struct Picker {
  std::unique_ptr<aven::PinnedSavePage> pinned_save_page_;
  HWND select_file_dialog_ = nullptr;
  bool can_save_as_complete_ = true;
  std::vector<int> save_types_{0, 1, 2, 3};
  int committed = 0;
  void Open(content::WebContents* web_contents) {
    auto* source = web_contents;
    pinned_save_page_ = aven::PinnedSavePage::Take(*web_contents);
    CHOOSE
  }
  void FileSelected(int index) {
    COMMIT
    ++committed;
  }
};
int main() {
  using content::Visibility;
  for (bool priv : {false, true}) {
    for (bool after_open : {false, true}) {
      for (int change = 0; change < 15; ++change) {
        Window root, foreign, child{&root}, replacement{&root};
        foreground = &root;
        content::WebContents page;
        page.viewport = &child;
        page.profile.private_window = priv;
        const auto start = [&] {
          return aven::PinnedSavePage::Start(page, [](auto& source) { return source.allowed; });
        };
        assert(start());
        auto* observer = page.observer;
        assert(!start() && page.saves == 1);
        Picker picker;
        if (after_open) {
          picker.Open(&page);
          assert(picker.select_file_dialog_ == &root);
          foreground = &foreign;
          root.enabled = false;
          page.visibility = Visibility::OCCLUDED;
        }
        content::Page other;
        switch (change) {
          case 1: ++page.generation; break;
          case 2: ++page.entry.url; break;
          case 3: ++page.entry.id; break;
          case 4: page.active = false; break;
          case 5: child.parent = &foreign; break;
          case 6: page.viewport = &replacement; break;
          case 7: root.parent = &foreign; break;
          case 8: root.thread = 2; break;
          case 9: page.profile.shutdown = true; break;
          case 10: page.allowed = false; break;
          case 11: page.visibility = Visibility::HIDDEN; break;
          case 12: page.destroying = true; break;
          case 13: page.crashed = true; break;
          case 14: observer->PrimaryPageChanged(other); break;
        }
        if (!after_open) {
          picker.Open(&page);
          assert(picker.select_file_dialog_ == (change ? nullptr : &root));
        } else {
          picker.FileSelected(-1);
          picker.FileSelected(0);
          picker.FileSelected(4);
          assert(!picker.committed);
          picker.FileSelected(2);
          assert(picker.committed == !change);
        }
      }
    }
  }
}
"""
        program = fixture.replace("ADAPTER", adapter).replace("CHOOSE", choose).replace("COMMIT", commit)
        links_settings_test.LinksSettingsTests().compile_run(program)

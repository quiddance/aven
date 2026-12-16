"""Check that Settings and a sidebar menu can retain input while the page stays visible."""

from __future__ import annotations

import subprocess
import tempfile
from pathlib import Path

from application_quit_test import body

ROOT = Path(__file__).resolve().parents[3]


def main(source_path: Path | None = None) -> None:
    source = (source_path or ROOT / "platforms/windows/WinUI/window.cpp").read_text()
    methods = "\n".join(
        body(source, marker)
        for marker in (
            "bool CanPresentRegularPages(HWND owner) const",
            "bool CanUsePageHistory(HWND owner) const",
            "bool CanRestorePageFocus(HWND owner) const",
        )
    )
    view = (ROOT / "platforms/windows/WinUI/AvenView.h").read_text()
    sidebar = (ROOT / "platforms/windows/WinUI/SidebarSpaces.h").read_text()
    paint = "\n".join(
        body(view, marker)
        for marker in (
            "bool BrowsingSurfaceAvailable(",
            "bool CanPresentRegularPages() const",
            "bool BrowsingFocusAvailable(",
        )
    )
    harness = r"""
#include <cassert>
#include <memory>
#include <vector>
// Model the current flyout's visual ancestry separately from unrelated popups.
struct ToolTip {};
struct UIElement {
  int id;
  explicit operator bool() const { return id != 0; }
  bool operator==(const UIElement&) const = default;
  template<class T> bool try_as() const {return false;}
};
using DependencyObject = UIElement;
struct Popup { UIElement child; UIElement Child() const {return child;} };
namespace Microsoft::UI::Xaml::Media {
struct VisualTreeHelper {
  static inline std::vector<Popup> popups;
  static const auto& GetOpenPopupsForXamlRoot(int) {return popups;}
  static UIElement GetParent(UIElement item) {return {item.id/10};}
};
}
namespace Media = Microsoft::UI::Xaml::Media;
struct Surface {
  int XamlRoot() const {return 1;}
  bool composing() const {return false;}
  bool covers_page() const {return false;}
  bool presented() const {return false;}
  bool open() const {return false;}
  bool blocks_page() const {return false;}
  bool media_open() const {return false;}
  bool FolderEditing() const {return false;}
  bool OwnsPopup(UIElement) const {return false;}
  bool OwnsMediaPreviewPopup(UIElement) const {return false;}
  bool FolderOwnsPopup(UIElement) const {return false;}
};
struct Sidebar : Surface {
  struct MenuFlyoutSubItem;
  struct Item {
    int id;
    operator UIElement() const {return {id};}
    template<class T> T try_as() const {return T{id == 124};}
  };
  struct MenuFlyoutSubItem {
    bool nested;
    explicit operator bool() const {return nested;}
    std::vector<Item> Items() const {return {{456}};}
  };
  struct Menu {
    explicit operator bool() const {return true;}
    std::vector<Item> Items() const {return {{123}, {124}};}
    Menu get() const {return *this;}
  } tab_menu_;
  ACTUAL_MENU
};
struct Browser {
  Surface root_, command_bar_, recent_tabs_, library_, page_actions_, toast_, split_board_, split_resize_;
  Sidebar spaces_;
  bool HasCompetingCommandSurface(bool) const {return false;}
  ACTUAL_PAINT
};
using HWND = int;
bool enabled = true, visible = true, minimized = false;
bool IsWindowEnabled(HWND) { return enabled; }
bool IsWindowVisible(HWND) { return visible; }
bool IsIconic(HWND) { return minimized; }
struct View {
  bool presentation = true;
  bool CanPresentRegularPages() const { return presentation; }
  bool CanUsePageHistory() const { return true; }
  bool CanRestorePageFocus() const { return true; }
};
struct Window {
  HWND hwnd_ = 1;
  bool primary_ready_ = true, primary_close_queued_ = false;
  bool regular_close_queued_ = false, island_ = true, unload_dialog_ = false;
  bool full_regular_window_ = false, restore_regular_window_ = false;
  std::unique_ptr<View> view_ = std::make_unique<View>();
  struct Settings { bool shown = false; bool open() const { return shown; } } settings_;
  struct QuickView { int context = 0, key = 0; };
  std::unique_ptr<QuickView> pinned_quick_view_;
  bool OwnsPinnedQuickView(int, int) const { return false; }
  bool Windowed() const { return true; }
ACTUAL_METHODS
};
int main() {
  Browser browser;
  auto& open = Media::VisualTreeHelper::popups;
  open.push_back({{1}});
  assert(browser.CanPresentRegularPages());
  assert(!browser.BrowsingFocusAvailable(true));
  assert(!browser.BrowsingSurfaceAvailable(true, true));
  // A second popup rooted at 4 hosts the pin actions, not a new page.
  open.push_back({{4}});
  assert(browser.CanPresentRegularPages());
  assert(!browser.BrowsingFocusAvailable(true));
  open.push_back({{9}});
  assert(!browser.CanPresentRegularPages());
  open.clear();
  assert(browser.BrowsingFocusAvailable(true));
  Window window;
  assert(window.CanPresentRegularPages(1));
  window.settings_.shown = true;
  // Settings owns input without replacing or covering the page's native host.
  assert(window.CanPresentRegularPages(1));
  assert(!window.CanUsePageHistory(1));
  assert(!window.CanRestorePageFocus(1));
  window.settings_.shown = false;
  assert(window.CanPresentRegularPages(1));
  assert(window.CanUsePageHistory(1));
  assert(window.CanRestorePageFocus(1));
  assert(!window.CanPresentRegularPages(0));
  assert(!window.CanPresentRegularPages(2));
  for (bool* gate : {&window.primary_close_queued_, &window.regular_close_queued_,
                     &window.unload_dialog_}) {
    *gate = true;
    assert(!window.CanPresentRegularPages(1));
    *gate = false;
  }
  for (bool* gate : {&window.primary_ready_, &window.island_, &enabled,
                     &visible, &window.view_->presentation}) {
    *gate = false;
    assert(!window.CanPresentRegularPages(1));
    *gate = true;
  }
  minimized = true;
  assert(!window.CanPresentRegularPages(1));
  minimized = false;
  window.view_.reset();
  assert(!window.CanPresentRegularPages(1));
}
""".replace("ACTUAL_METHODS", methods)
    harness = harness.replace("ACTUAL_PAINT", paint).replace("ACTUAL_MENU", body(sidebar, "bool TabMenuOwnsPopup("))
    with tempfile.TemporaryDirectory(prefix="aven-page-presentation-") as directory:
        path = Path(directory)
        (path / "test.cc").write_text(harness)
        subprocess.run(
            [
                "clang++",
                "-std=c++20",
                "-fsanitize=address,undefined",
                "-fno-omit-frame-pointer",
                str(path / "test.cc"),
                "-o",
                str(path / "test"),
            ],
            check=True,
        )
        subprocess.run([str(path / "test")], check=True)
    print("Actual page presentation, Settings focus isolation and unavailable-owner gates: PASS")


if __name__ == "__main__":
    import sys

    main(Path(sys.argv[1]) if len(sys.argv) > 1 else None)

"""Exercise the sidebar Website Profile handoff with live WinUI popup predicates and controlled peers."""

import importlib.util
import unittest
from pathlib import Path

SPEC = importlib.util.spec_from_file_location("website_peer", Path(__file__).with_name("links_settings_test.py"))
PEER = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PEER)


class WebsiteProfileMenuTests(unittest.TestCase):
    def test_dismissal_accepts_the_idle_pane_strip_but_rejects_competing_input(self):
        view = (Path(__file__).resolve().parents[1] / "WinUI/AvenView.h").read_text()
        methods = ("CanInvokeSidebarTabAction", "BrowsingFocusAvailable", "BrowsingSurfaceAvailable")
        source = (
            r"""
#include <cassert>
#include <vector>

struct ToolTip {};
struct Element {
  int id;
  operator bool() const { return id != 0; }
  template<class T> bool try_as() const { return id == 3; }
};
struct Popup {
  int id;
  Element Child() const { return {id}; }
};
std::vector<Popup> popups{{1}, {2}, {3}};
namespace Media::VisualTreeHelper {
auto GetOpenPopupsForXamlRoot(int root) { assert(root == 1); return popups; }
}
struct Control {
  int id = -1;
  bool busy = false;
  bool OwnsPopup(Element e) const { return e.id == id; }
  bool OwnsReader(Element) const { return false; }
  bool OwnsMediaPreviewPopup(Element) const { return false; }
  bool TabMenuOwnsPopup(Element) const { return false; }
  bool OwnsSpaceEditorPopup(Element) const { return false; }
  bool FolderOwnsPopup(Element) const { return false; }
  bool Active() const { return busy; }
  bool GestureActive() const { return busy; }
  bool MenuOpen() const { return busy; }
  bool open() const { return busy; }
  bool FolderEditing() const { return false; }
  bool PinnedReturnInputAvailable() const { return !busy; }
  bool sidebar_visible() const { return !busy; }
  bool sidebar_revealed() const { return false; }
  bool covers_page() const { return busy; }
  bool presented() const { return busy; }
  bool blocks_page() const { return false; }
  bool media_open() const { return false; }
  int XamlRoot() const { return 1; }
};
struct View {
  Control root_, spaces_, library_, page_actions_, recent_tabs_, command_bar_;
  Control split_board_{1}, split_resize_{2}, toast_, find_bar_, store_, website{99};
  bool (*owns_form_popup_)(int, int, Element) = nullptr;
  int native_ = 42, foreground = 42;
  bool find_open_ = false, capture = false, enabled = true;
  bool GetCapture() const { return capture; }
  int GetForegroundWindow() const { return foreground; }
  bool IsWindowEnabled(int h) const { return h == native_ && enabled; }
  bool HasCompetingCommandSurface(bool, bool) const { return false; }
"""
            + "\n".join(PEER.method(view, f"  bool {name}(") for name in methods)
            + r"""
};
int main() {
  View v;
  assert(v.CanInvokeSidebarTabAction());
  for (auto* control : {&v.spaces_, &v.library_, &v.split_board_, &v.split_resize_,
                        &v.page_actions_, &v.command_bar_, &v.recent_tabs_, &v.store_}) {
    control->busy = true;
    assert(!v.CanInvokeSidebarTabAction());
    control->busy = false;
  }
  for (int foreign : {0, 4}) {
    popups.push_back({foreign});
    assert(!v.CanInvokeSidebarTabAction());
    popups.pop_back();
  }
  v.foreground = 43;
  assert(!v.CanInvokeSidebarTabAction());
  v.foreground = v.native_;
  v.capture = true;
  assert(!v.CanInvokeSidebarTabAction());
  v.capture = false;
  v.enabled = false;
  assert(!v.CanInvokeSidebarTabAction());
  v.enabled = true;
  assert(v.CanInvokeSidebarTabAction());
}
"""
        )
        PEER.LinksSettingsTests.compile_run(self, source)

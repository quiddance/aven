"""Actual Native split publication and input gates with controlled host peers."""

import unittest

import links_settings_test as peer


class SplitHoverCaptureTests(unittest.TestCase):
    def test_renderer_capture_preserves_panes_but_blocks_hover_and_shortcut(self):
        native = (peer.ROOT / "platforms/windows/chromium/window.cc").read_text()
        actual = "\n".join(
            peer.method(native, marker)
            for marker in (
                "  bool CanPresentPinnedSplit(",
                "  bool CanRunPinnedSplit(",
                "  bool OwnsArmedSplitCapture(",
                "  void PublishPinnedSplitControls(",
                "  void ObservePinnedSplitPointer(",
                "  bool PreTranslateSplitShortcut(const MSG&",
            )
        )
        source = (
            r"""
#include <algorithm>
#include <cassert>
#include <cmath>
#include <memory>
#include <optional>
#include <string>
#include <vector>

using HWND = int;
using UINT = unsigned;
struct RECT { int left, top, right, bottom; };
struct POINT { int x, y; };
struct MSG { HWND hwnd; unsigned message; POINT pt; long lParam = 0; unsigned wParam = 0; };
enum { WM_MOUSELEAVE, WM_NCMOUSELEAVE, WM_SHOWWINDOW, WM_SIZE, WM_DPICHANGED,
       WM_MOUSEMOVE, WM_NCMOUSEMOVE, WM_KEYDOWN, WM_SYSKEYDOWN, VK_RMENU, VK_CONTROL, VK_ESCAPE, GA_ROOTOWNER };
HWND capture = 0;
HWND GetCapture() { return capture; }
bool IsWindowVisible(HWND) { return true; }
bool IsWindowEnabled(HWND) { return true; }
bool IsIconic(HWND) { return false; }
bool RecentTabsForeground(HWND) { return true; }
bool RecentTabsComposition(bool) { return false; }
bool IsChild(HWND host, HWND child) { return host == 1 && child == 2; }
HWND foreground = 1;
HWND GetForegroundWindow() { return foreground; }
HWND GetAncestor(HWND child, int) { return child == 3 ? 1 : child; }
HWND GetParent(HWND) { return 1; }
UINT GetDpiForWindow(HWND) { return 96; }
int GetKeyState(int) { return 0; }
bool GetClientRect(HWND, RECT* rect) { *rect = {0, 0, 200, 100}; return true; }
bool ScreenToClient(HWND, POINT*) { return true; }
struct Area { int x = 0, y = 0, width = 200, height = 100; bool visible = true; };
std::optional<Area> ReadSettingsDockLayout(HWND) { return Area{}; }

namespace base { int ClampRound(double v) { return int(std::round(v)); } }
struct Widget { bool closed = false; bool IsClosed() const { return closed; } };
namespace views { HWND HWNDForWidget(Widget*) { return 2; } }
struct Page {
  const char* id;
  bool RunSplitShortcut(int) { assert(false); return false; }
};
namespace gfx { struct Insets { static int TLBR(int top,int,int,int){return top;} }; }
struct Bounds {

  void Inset(int value){top=value;}
  int left, top = 0;
  int x() const { return left; }
  int y() const { return top; }
  int right() const { return left + 100; }
  int bottom() const { return 100; }
};
struct Frame {
  Bounds rectangle;
  bool IsDrawn() const { return true; }
  Bounds bounds() const { return rectangle; }
};
struct Web { Page* page; Page* web_contents() const { return page; } };
struct Group { std::vector<std::shared_ptr<Page>> pages; };
struct PinnedSplitPaneDisplay { const char* id; RECT rect; bool selected; };
struct SplitAPI {
  int updates = 0, available_calls = 0;
  std::vector<std::string> ids;
  std::vector<bool> selected;
  std::string hovered;
  bool update(HWND, int, const PinnedSplitPaneDisplay* panes, size_t count) {
    ++updates;
    ids.clear();
    selected.clear();
    assert((panes != nullptr) == (count != 0));
    for (size_t i = 0; i < count; ++i) {
      ids.emplace_back(panes[i].id);
      selected.push_back(panes[i].selected);
      assert(panes[i].rect.left == int(i) * 100);
      assert(panes[i].rect.right == int(i + 1) * 100);
    }
    return true;
  }
  bool hover(HWND, int, const char* id) {
    if (*id && std::find(ids.begin(), ids.end(), id) == ids.end())
      return false;
    hovered = id;
    return true;
  }
  bool available(HWND, int) { ++available_calls; return true; }
};
struct DropAPI {
  bool armed = false;
  bool captured(HWND, int, int, HWND, bool) { return armed; }
};
struct Binding { int key, modifiers, action; };
std::vector<Binding> SplitShortcuts() { return {{0, 0, 0}}; }
bool MatchesDesktopShortcut(int, int, const MSG&) { return true; }
enum class PinnedSplitAction { kMoveLeft, kMoveRight, kMoveUp, kMoveDown, kRotate, kDetach };

struct Window {
  struct PinnedSplitClose {};
  struct QuickView { bool access_parked; };
  struct Weak { Window* value; Window* GetWeakPtr() const { return value; } };
  struct Header { int height()const{return 34;} } header;
  struct Pane { Frame* frame; Web* web; struct { bool enabled=false; Header* root=nullptr; } developer{}; };

  Group group{{std::make_shared<Page>("first"), std::make_shared<Page>("second")}};
  Frame frames[2]{{{0}}, {{100}}};
  Web webs[2]{{group.pages[0].get()}, {group.pages[1].get()}};
  Pane panes_[2]{{&frames[0], &webs[0]}, {&frames[1], &webs[1]}};
  struct {bool running=false;bool IsRunning()const{return running;}} pinned_split_motion_;
  SplitAPI api;
  DropAPI drop_api;
  SplitAPI* pinned_split_api_ = &api;
  DropAPI* pinned_split_drop_api_ = &drop_api;
  Weak weak_factory_{this};
  std::shared_ptr<Widget> renderer_ = std::make_shared<Widget>();
  QuickView* pinned_quick_view_surface_ = nullptr;
  Page* private_page_ = nullptr;
  struct PrivateKey { HWND window = 0; } private_key_;
  HWND host_ = 1;
  size_t selection = 0;
  int pinned_split_hover_accepted_ = 0, hides = 0, commands = 0;
  struct {bool showing=false;bool active()const{return showing;}} website_fullscreen_;
  bool owner = true, board_ = true, pinned_split_bound_ = true, full_regular_ui_ = true;
  bool pinned_split_drop_bound_ = true, pinned_split_drop_ = false;
  bool parked_ = false, primary_ready_ = false, regular_child_ready_ = false;
  bool pinned_close_queued_ = false, pinned_retire_failed_ = false, command_open_ = false;
  bool pinned_recent_ = false, pinned_library_ = false;

  bool SupportsRegularSplitActions() const { return true; }
  bool IsPinnedRegularOwner() const { return owner; }
  bool CanTraversePinnedSplitClose(const PinnedSplitClose*) const { return true; }
  bool CanTraversePageFocus() const { return true; }
  const Group* GetActiveSplit() const { return &group; }
  Page* active() const { return group.pages[selection].get(); }
  std::string SidebarPageTabID(const Page* page) const { return page->id; }
  int PinnedSettingsContext() const { return 0; }
  template<class... Args> void TracePinnedSplitHover(Args...) {}
  void HidePinnedSplitControls() { ++hides; api.hovered.clear(); }
  bool OpenSplitCommand() { ++commands; return true; }
  struct SidebarState { std::string selected_tab_id; };
  SidebarState Sidebar() const { return {active()->id}; }
  int PreparePinnedSplit(HWND, const char*, int, PinnedSplitAction, const char*) { return 0; }
  bool CommitPinnedSplit(HWND, int) { return false; }
"""
            + actual
            + r"""
};
int main() {
  Window window;
  const MSG move{2, WM_MOUSEMOVE, {120, 10}};
  const MSG shortcut{2, WM_KEYDOWN, {}};
  window.PublishPinnedSplitControls();
  assert(window.api.updates == 1 && window.pinned_split_hover_accepted_ == 2);

  capture = 2;
  window.selection = 1;
  window.PublishPinnedSplitControls();
  assert(window.api.updates == 2 && window.pinned_split_hover_accepted_ == 2);
  assert((window.api.ids == std::vector<std::string>{"first", "second"}));
  assert((window.api.selected == std::vector<bool>{false, true}));
  window.ObservePinnedSplitPointer(move);
  assert(window.hides == 1 && window.api.hovered.empty());
  assert(!window.PreTranslateSplitShortcut(shortcut));
  assert(window.api.available_calls == 0 && window.commands == 0);

  window.drop_api.armed = true;
  window.PublishPinnedSplitControls();
  capture = 0;
  assert(window.OwnsArmedSplitCapture());
  window.PublishPinnedSplitControls();
  window.drop_api.armed = false;
  assert(!window.OwnsArmedSplitCapture());
  window.pinned_split_drop_ = true;
  window.PublishPinnedSplitControls();
  window.pinned_split_drop_ = false;
  assert(window.api.updates == 2 && window.hides == 1);

  capture = 2;
  window.owner = false;
  window.PublishPinnedSplitControls();
  assert(window.api.updates == 3 && window.api.ids.empty() && window.hides == 2);
  assert(window.pinned_split_hover_accepted_ == 0);
  window.owner = true;
  window.PublishPinnedSplitControls();
  assert(window.pinned_split_hover_accepted_ == 2);
  window.renderer_->closed = true;
  window.PublishPinnedSplitControls();
  assert(window.api.updates == 5 && window.api.ids.empty() && window.hides == 3);
  assert(window.pinned_split_hover_accepted_ == 0);

  window.renderer_->closed = false;
  window.PublishPinnedSplitControls();
  capture = 0;
  window.ObservePinnedSplitPointer(move);
  assert(window.api.hovered == "second" && window.api.updates == 6);
  assert(window.PreTranslateSplitShortcut(shortcut));
  assert(window.api.available_calls == 1 && window.commands == 1);

  window.website_fullscreen_.showing = true;
  window.PublishPinnedSplitControls();
  assert(window.api.ids.empty() && !window.CanRunPinnedSplit());
  window.website_fullscreen_.showing = false;
  window.PublishPinnedSplitControls();
  assert(window.api.ids.size() == 2);

  // Publication while the owner is inactive clears WinUI's pane cache.
  // Returning and moving over a live pane must recover it without a click.
  window.owner = false;
  window.PublishPinnedSplitControls();
  assert(window.api.ids.empty());
  window.owner = true;
  window.ObservePinnedSplitPointer(move);
  assert(window.api.hovered == "second" && window.api.ids.size() == 2);
  window.panes_[1].developer={true, &window.header};
  window.PublishPinnedSplitControls();
  window.ObservePinnedSplitPointer(move);
  assert(window.api.hovered.empty());
  window.ObservePinnedSplitPointer(MSG{2, WM_MOUSEMOVE, {120, 40}});
  assert(window.api.hovered=="second");
  window.panes_[1].developer.enabled=false;
  window.PublishPinnedSplitControls();
  const auto updates = window.api.updates;
  window.ObservePinnedSplitPointer(move);
  assert(window.api.updates == updates && window.selection == 1);

  // A mouse move during a swap must not reopen cached Close controls at
  // their previous positions, or publish intermediate rectangles.
  window.pinned_split_motion_.running = true;
  window.HidePinnedSplitControls();
  std::swap(window.group.pages[0], window.group.pages[1]);
  std::swap(window.webs[0].page, window.webs[1].page);
  window.PublishPinnedSplitControls();
  window.ObservePinnedSplitPointer(move);
  assert(window.api.hovered.empty() && window.api.updates == updates);
  window.pinned_split_motion_.running = false;
  window.PublishPinnedSplitControls();
  window.ObservePinnedSplitPointer(move);
  assert(window.api.hovered == "first" && window.api.updates == updates + 1);

  window.pinned_split_drop_ = true;
  const auto hides = window.hides;
  assert(!window.PreTranslateSplitShortcut(MSG{4,WM_KEYDOWN,{},0,VK_ESCAPE}));
  foreground=4;
  assert(!window.PreTranslateSplitShortcut(MSG{2,WM_KEYDOWN,{},0,VK_ESCAPE}));
  foreground=1;
  for(HWND target:{1,2,3})
    assert(window.PreTranslateSplitShortcut(MSG{target,WM_KEYDOWN,{},0,VK_ESCAPE}));
  assert(window.hides == hides + 3);
  window.pinned_split_drop_ = false;
  assert(!window.PreTranslateSplitShortcut(MSG{3,WM_KEYDOWN,{},0,VK_ESCAPE}));
  assert(window.hides == hides + 3);
}
"""
        )
        peer.LinksSettingsTests.compile_run(self, source)


if __name__ == "__main__":
    unittest.main()

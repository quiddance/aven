"""Exercise regular fullscreen layout and accessibility locks with host peers."""

import unittest

import links_settings_test as peer
from private_split_board_test import method


class WebsiteSplitAccessibilityTests(unittest.TestCase):
    def test_hidden_renderers_stay_disconnected_until_current_split_is_mounted(self):
        header = (peer.ROOT / "platforms/windows/chromium/regular_website_fullscreen.h").read_text()
        methods = "\n".join(method(header, name) for name in ("void LayoutWebsite()", "void RefreshWebsiteLayout()"))
        source = r"""
#include <cassert>
#include <functional>
#include <memory>
#include <optional>
#include <utility>

namespace appearance { constexpr int kPageCornerRadius = 6; }
namespace gfx { using RoundedCornersF = int; }

struct Page {
  struct Weak {
    Page* page;
    Page* get() const { return page; }
    explicit operator bool() const { return page != nullptr; }
  };
  Weak GetWeakPtr() { return {this}; }
};

struct View {
  bool visible = true;
  int width = 400, radius = appearance::kPageCornerRadius;
  void SetVisible(bool show) { visible = show; }
  int GetLocalBounds() const { return width; }
  void SetBoundsRect(int value) { width = value; }
  View* layer() { return this; }
  void SetRoundedCornerRadius(int value) { radius = value; }
};

struct WebView : View {
  struct Lock {
    int& count;
    explicit Lock(int& count) : count(count) { ++count; }
    ~Lock() { --count; }
  };
  Page* page = nullptr;
  int locks = 0, acquisitions = 0;
  std::function<void()> on_disconnect;
  Page* web_contents() const { return page; }
  auto DisconnectWebContentsAccessibility() {
    ++acquisitions;
    auto lock = std::make_unique<Lock>(locks);
    if (on_disconnect)
      on_disconnect();
    return lock;
  }
};

struct Pane {
  std::unique_ptr<WebView> web = std::make_unique<WebView>();
  std::unique_ptr<WebView> tools = std::make_unique<WebView>();
  std::unique_ptr<View> frame = std::make_unique<View>();
  std::unique_ptr<View> selection = std::make_unique<View>();
  struct {
    std::unique_ptr<View> root = std::make_unique<View>();
    bool enabled = true;
  } developer;
  std::unique_ptr<WebView::Lock> website_ax, website_tools_ax;
};

struct Window {
  struct {
    Page* owner = nullptr;
    Page* page() const { return owner; }
    bool active() const { return owner != nullptr; }
    bool Owns(Page* source) const { return owner && source == owner; }
  } website_fullscreen_;
  struct { bool GetWeakPtr() const { return true; } } weak_factory_;
  struct Renderer { bool IsClosed() const { return false; } } renderer;
  Renderer* renderer_ = &renderer;
  View board;
  View* board_ = &board;
  Pane panes_[3];
  bool IsPinnedRegularOwner() const { return true; }
  void PublishPinnedSplitControls() {}
  void PublishPinnedSplitResize() {}
  struct Split { Page* sibling; };
  std::optional<Split> group;
  auto GetActiveSplit() const { return group; }
  void UpdatePanes(const Split* split) {
    // Membership can change while the hidden page remains attached.
    assert(panes_[0].website_ax && panes_[0].website_tools_ax);
    assert(panes_[1].website_tools_ax);
    panes_[0].web->page = split ? split->sibling : nullptr;
    panes_[0].frame->SetVisible(split != nullptr);
  }
  void LayoutPanes() {
    if (website_fullscreen_.active())
      return LayoutWebsite();
    for (const auto& pane : panes_)
      assert(!pane.website_ax && !pane.website_tools_ax);
  }
  METHODS
};

int main() {
  Page draft, selected, replacement, draft_tools, selected_tools;
  Window window;
  auto& sibling = window.panes_[0];
  auto& owner = window.panes_[1];
  auto& empty = window.panes_[2];
  sibling.web->page = &draft;
  sibling.tools->page = &draft_tools;
  owner.web->page = &selected;
  owner.tools->page = &selected_tools;
  window.group = Window::Split{&draft};
  auto other_hold = sibling.web->DisconnectWebContentsAccessibility();
  window.website_fullscreen_.owner = &selected;
  window.RefreshWebsiteLayout();
  window.board.width = 1200;
  window.RefreshWebsiteLayout();
  assert(!sibling.frame->visible && sibling.web->page == &draft);
  assert(sibling.web->locks == 2 && sibling.web->acquisitions == 2);
  assert(owner.frame->visible && owner.web->page == &selected);
  assert(!owner.web->acquisitions && owner.web->width == 1200);
  assert(!owner.tools->visible && !owner.developer.root->visible);
  assert(!empty.web->acquisitions && !empty.tools->acquisitions);
  for (auto* pane : {&sibling, &owner})
    assert(pane->tools->locks == 1 && pane->tools->acquisitions == 1);

  window.group = Window::Split{&replacement};
  window.website_fullscreen_.owner = nullptr;
  window.RefreshWebsiteLayout();
  assert(sibling.frame->visible && sibling.web->page == &replacement);
  assert(sibling.web->locks == 1 && owner.developer.root->visible);
  assert(!sibling.tools->locks && !owner.tools->locks);
  other_hold.reset();
  assert(!sibling.web->locks);

  // A synchronous exit while acquiring a lock must not retain the new lock
  // or hide the just-restored sibling.
  window.website_fullscreen_.owner = &selected;
  sibling.web->on_disconnect = [&] { window.website_fullscreen_.owner = nullptr; };
  window.LayoutWebsite();
  assert(!sibling.web->locks && sibling.frame->visible && !owner.tools->locks);
}
"""
        peer.LinksSettingsTests.compile_run(self, source.replace("METHODS", methods))


if __name__ == "__main__":
    unittest.main()

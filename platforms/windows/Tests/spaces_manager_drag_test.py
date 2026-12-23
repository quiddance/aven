"""Exercise WinUI Spaces Manager decisions with controlled host peers."""

import importlib.util
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1] / "WinUI"
SPEC = importlib.util.spec_from_file_location("peers", Path(__file__).with_name("glance_links_test.py"))
PEER = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PEER)


class SpacesManagerDragTests(unittest.TestCase):
    def test_drag_authority_edge_priority_and_reorder_completion(self):
        manager = (ROOT / "SpacesManager.h").read_text()
        sidebar = (ROOT / "SidebarSpaces.h").read_text()
        methods = (
            "static bool Contains(",
            "ScrollEdge DragScrollEdge(",
            "bool DragSnapshotCurrent(",
            "bool CancelDrag(",
            "static std::string NextDropAnchor(",
            "void CompleteColumnMove(",
        )
        source = r"""
#include <algorithm>
#include <cassert>
#include <cstdint>
#include <map>
#include <memory>
#include <optional>
#include <span>
#include <string>
#include <utility>
#include <vector>
namespace Windows::Foundation {
struct Point { float X, Y; };
struct Rect { float X, Y, Width, Height; };
}
using Windows::Foundation::Rect;
using hstring = std::wstring;
enum class FocusState { Keyboard };
enum class Visibility { Visible };
int focused = 0;
std::wstring announced;
struct Button {
  int id;
  bool enabled;
  bool IsEnabled() const { return enabled; }
  bool IsLoaded() const { return true; }
  void Focus(FocusState) const { focused = id; }
};
namespace Automation::Peers {
enum class AutomationNotificationKind { Other };
enum class AutomationNotificationProcessing { CurrentThenMostRecent };
struct FrameworkElementAutomationPeer {
  static FrameworkElementAutomationPeer CreatePeerForElement(Button) { return {}; }
  operator bool() const { return true; }
  void RaiseNotificationEvent(AutomationNotificationKind, AutomationNotificationProcessing,
                              const hstring& text, const wchar_t* channel) {
    assert(hstring(channel) == L"Aven.SpaceOrder");
    announced = text;
  }
};
}
struct ScrollViewer {
  double offset = 0;
  double HorizontalOffset() const { return offset; }
  double VerticalOffset() const { return offset; }
  double ScrollableWidth() const { return 100; }
  double ScrollableHeight() const { return 100; }
  bool IsLoaded() const { return true; }
  auto Visibility() const { return ::Visibility::Visible; }
  bool presented() const { return false; }
};
enum class SidebarRowKind { kRegular, kSplit, kFolder, kFolderTab };
struct SidebarSpaces {
  struct Row { SidebarRowKind kind; std::string id; };
  ScrollViewer scroll_;
  STEP
};
struct SpacesManagerColumn { const char* id; uint64_t ticket; bool locked; };
struct SpacesManagerResult { uint64_t request; bool busy, succeeded; };
struct Column {
  uint64_t ticket;
  bool locked;
  SidebarSpaces* sidebar;
  ScrollViewer root{};
  std::wstring name = L"Work";
  Button left{1, false}, right{2, true};
};
struct Manager {
  struct ScrollEdge { ScrollViewer view{}; bool horizontal = false; double step = 0; };
  MOVE;
  std::optional<ColumnMove> pending_order_;
  ScrollViewer scroll_, root_;
  ScrollViewer* editor_ = nullptr;
  bool drag_ = true, finishing_drag_ = false, dialog_ = false;
  int owner_ = 8;
  int GetForegroundWindow() const { return 8; }
  bool bound() const { return true; }
  std::shared_ptr<int> lifetime_ = std::make_shared<int>(0);
  Rect Bounds(const ScrollViewer&) const { return {20, 50, 300, 500}; }
  void FinishDrag(bool commit) { assert(!commit); drag_ = false; }
  SidebarSpaces list;
  Column a{1, false, &list}, b{2, false, &list};
  std::map<std::string, Column*> entries_{{"a", &a}, {"b", &b}};
  std::vector<std::string> ordered_{"a", "b"};
  METHODS
};
int main() {
  Manager m;
  using enum SidebarRowKind;
  SidebarSpaces::Row mixed[] = {{kRegular, "a"}, {kSplit, "group"}, {kRegular, "b"}};
  // Dropping after a tab inserts before a split, and vice versa.
  assert(m.NextDropAnchor(std::span(mixed).subspan(1), false, "x") == "group");
  assert(m.NextDropAnchor(std::span(mixed).subspan(2), false, "x") == "b");
  assert(m.NextDropAnchor(std::span(mixed).subspan(1), false, "group") == "b");
  SidebarSpaces::Row children[] = {{kFolderTab, "child"}, {kFolder, "next"}, {kFolderTab, "other"}};
  assert(m.NextDropAnchor(children, true, "x") == "child");
  assert(m.NextDropAnchor(children, true, "child").empty());
  SpacesManagerColumn fresh[] = {{"a", 1, false}, {"b", 2, false}};
  assert(m.DragSnapshotCurrent(fresh));
  fresh[1].ticket++;
  assert(!m.DragSnapshotCurrent(fresh));
  fresh[1].ticket--;
  fresh[1].locked = true;
  assert(!m.DragSnapshotCurrent(fresh));
  fresh[1].locked = false;
  std::swap(fresh[0], fresh[1]);
  assert(!m.DragSnapshotCurrent(fresh));
  assert(!m.DragSnapshotCurrent(std::span(fresh).first(1)));
  m.scroll_.offset = 95;
  auto edge = m.DragScrollEdge({319, 549});
  assert(edge.horizontal && edge.step == 5);
  m.scroll_.offset = 100;
  edge = m.DragScrollEdge({319, 549});
  assert(!edge.horizontal && edge.step > 0);
  assert(!m.DragScrollEdge({320, 549}).step);
  m.a.locked = m.b.locked = true;
  assert(!m.DragScrollEdge({319, 549}).step);
  assert(m.CancelDrag() && !m.CancelDrag());

  m.pending_order_ = Manager::ColumnMove{"a", 4, 1, true, true};
  m.CompleteColumnMove({3, false, true});
  m.CompleteColumnMove({4, true, true});
  assert(announced.empty() && !focused);
  m.CompleteColumnMove({4, false, false});
  assert(announced.empty() && !focused && !m.pending_order_);
  m.pending_order_ = Manager::ColumnMove{"a", 5, 1, true, true};
  m.CompleteColumnMove({5, false, true});
  assert(focused == 2 && announced == L"Work, Space 1 of 2");
  announced.clear();
  m.CompleteColumnMove({5, false, true});
  assert(announced.empty());
}
"""
        source = source.replace("STEP", PEER.method(sidebar, "static double DragScrollStep("))
        source = source.replace("MOVE", PEER.method(manager, "struct ColumnMove {"))
        source = source.replace("METHODS", "\n".join(PEER.method(manager, signature) for signature in methods))
        PEER.BASE.LinksSettingsTests.compile_run(self, source)

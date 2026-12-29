"""Exercise the WinUI and native folder projection methods with controlled host peers."""

import importlib.util
import unittest
from pathlib import Path

WINDOWS = Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location("peers", Path(__file__).with_name("glance_links_test.py"))
PEER = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PEER)


class FolderProjectionTests(unittest.TestCase):
    def test_search_field_stays_at_its_unfiltered_position(self):
        preview = (WINDOWS / "WinUI/FolderPreview.h").read_text()
        source = r"""
#include <algorithm>
#include <cassert>
struct Panel {
  double unfiltered_height_ = 0;
  PLACE
};
int main() {
  Panel panel;
  assert(panel.PlacementHeight(193, false) == 193);
  assert(panel.PlacementHeight(102, true) == 193);
  assert(panel.PlacementHeight(101, true) == 193);
  // A sibling with fewer pins starts from its own height.
  assert(panel.PlacementHeight(101, false) == 101);
  // A larger empty message must still fit in the viewport.
  assert(panel.PlacementHeight(112, true) == 112);
}
"""
        source = source.replace("PLACE", PEER.method(preview, "double PlacementHeight("))
        PEER.BASE.LinksSettingsTests.compile_run(self, source)

    def test_retired_branch_releases_feedback_and_late_completion_cannot_move_successor(self):
        sidebar = (WINDOWS / "WinUI/SidebarSpaces.h").read_text()
        source = r"""
#include <cassert>
#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <utility>
enum class BranchOperation { Move, None };
enum class PinnedFolderEdit { kMove };
struct Button {
  double* opacity;
  bool* captured = nullptr;
  void ReleasePointerCapture(int) const { *captured = false; }
  explicit operator bool() const { return opacity; }
  void Opacity(double value) const { *opacity = value; }
};
struct Source { Button button; Button get() const { return button; } };
struct Pointer {
  uint32_t PointerId() const { return 5; }
  operator int() const { return 5; }
};
struct Press { Source button; Pointer pointer; bool started = true; uint64_t serial = 1; std::string id = "source"; };
struct Drag {
  uint64_t session;
  Source source;
  double opacity;
  std::optional<std::string> target;
};
struct Sidebar {
  std::shared_ptr<int> lifetime_ = std::make_shared<int>(0);
  struct Revoker { int count = 0; void revoke() { ++count; } } branch_completion_;
  struct View {
    std::function<void()> pending;
    View& DispatcherQueue() { return *this; }
    bool TryEnqueue(std::function<void()> f) {
      pending = [previous = std::move(pending), next = std::move(f)] {
        if (previous) previous();
        next();
      };
      return true;
    }
  } viewport_;
  struct Preview {
    int moves = 0, dismissals = 0;
    uint64_t BranchSession() const { return 7; }
    void Dismiss() { ++dismissals; }
    void CommitBranch(PinnedFolderEdit, std::string parent) {
      assert(parent == "folder");
      ++moves;
    }
  } preview, *folder_preview_ = &preview;
  uint64_t branch_serial_ = 1;
  std::optional<Drag> branch_drag_;
  std::optional<Press> branch_press_;
  std::string suppressed_click_;
  bool HasDragPointerCapture(Button source, uint32_t id) {
    return id == 5 && source.captured && *source.captured;
  }
  int resets = 0, highlights = 0;
  bool BranchCurrent() const { return true; }
  void HighlightBranch(std::string, bool on) { if (on) ++highlights; else ++resets; }
  void RefreshFolderBrushes() {}
  CLEAR
  FINISH
  CANCEL
  UPDATE
};
int main() {
  Sidebar s;
  double opacity = .45;
  const Drag drag{7, {{&opacity}}, .85, "folder"};
  bool captured = true;
  s.branch_press_ = Press{{{&opacity, &captured}}, {}};
  s.branch_drag_ = drag;
  s.ClearBranchDrag();
  s.ClearBranchDrag();
  assert(!s.branch_press_ && !captured);
  assert(opacity == .85 && !s.branch_drag_ && s.resets == 1 && s.branch_completion_.count == 1);
  s.branch_drag_ = drag;
  s.branch_serial_ = 2;
  s.FinishBranchDrag(1, BranchOperation::Move);
  assert(s.branch_drag_ && !s.viewport_.pending);
  s.FinishBranchDrag(2, BranchOperation::Move);
  assert(!s.branch_drag_ && s.viewport_.pending);
  s.branch_drag_ = drag;
  s.branch_serial_ = 3;
  s.viewport_.pending();
  assert(s.preview.moves == 0 && s.branch_drag_);
  s.FinishBranchDrag(3, BranchOperation::None);
  assert(!s.branch_drag_ && s.preview.dismissals == 1 && s.preview.moves == 0);

  Sidebar mouse;
  auto start = [&] {
    mouse.branch_press_ = Press{{{&opacity, &captured}}, {}, true, ++mouse.branch_serial_};
    mouse.branch_drag_ = drag;
    mouse.branch_drag_->target.reset();
    mouse.UpdateBranchTarget(mouse.branch_serial_, "folder", false);
    assert(mouse.branch_drag_->target == "folder");
  };
  start();
  assert(mouse.CancelBranchPress());
  assert(!mouse.branch_drag_ && !mouse.branch_press_ && !mouse.viewport_.pending);
  start();
  mouse.UpdateBranchTarget(mouse.branch_serial_, std::nullopt, true);
  assert(!mouse.branch_drag_ && mouse.suppressed_click_ == "source");
  std::exchange(mouse.viewport_.pending, {})();
  assert(mouse.suppressed_click_.empty() && mouse.preview.moves == 0);
  start();
  mouse.UpdateBranchTarget(mouse.branch_serial_, "other", true);
  assert(!mouse.branch_drag_ && mouse.suppressed_click_ == "source");
  std::exchange(mouse.viewport_.pending, {})();
  assert(mouse.suppressed_click_.empty() && mouse.preview.moves == 0);
  start();
  mouse.UpdateBranchTarget(mouse.branch_serial_ - 1, "folder", true);
  assert(mouse.branch_drag_ && !mouse.viewport_.pending);
  mouse.UpdateBranchTarget(mouse.branch_serial_, "folder", true);
  assert(!mouse.branch_drag_ && !mouse.branch_press_ && mouse.viewport_.pending);
  mouse.viewport_.pending();
  assert(mouse.preview.moves == 1 && mouse.highlights == 4 && mouse.suppressed_click_.empty());
}
"""
        source = source.replace("CLEAR", PEER.method(sidebar, "void ClearBranchDrag("))
        source = source.replace("FINISH", PEER.method(sidebar, "void FinishBranchDrag("))
        source = source.replace("CANCEL", PEER.method(sidebar, "bool CancelBranchPress("))
        source = source.replace("UPDATE", PEER.method(sidebar, "void UpdateBranchTarget("))
        PEER.BASE.LinksSettingsTests.compile_run(self, source)

    def test_counts_edit_trim_and_motion_only_for_changed_children(self):
        sidebar = (WINDOWS / "WinUI/SidebarSpaces.h").read_text()
        preview = (WINDOWS / "WinUI/FolderPreview.h").read_text()
        source = r"""
#include <algorithm>
#include <cassert>
#include <span>
#include <set>
#include <string>
#include <vector>
using hstring = std::wstring;
enum class SidebarRowKind { kFolder, kFolderTab, kSplit, kSidebar, kRegular };
struct Row {
  SidebarRowKind kind;
  std::string id;
  bool collapsed = false;
  size_t visible_children = 0;
  std::string parent = {};
  size_t depth = 0;
  std::wstring title = {}, leaf = {};
};
COUNT
STATUS
TRIM
CHANGE;
MOTION
int main() {
  using enum SidebarRowKind;
  std::vector<Row> full{{kFolder, "one"}, {kFolderTab, "a"}, {kFolderTab, "b"},
                        {kFolderTab, "c"}, {kFolderTab, "d"}, {kFolder, "two"},
                        {kSplit, "split"}, {kRegular, "r"}, {kSidebar, "hidden"}};
  std::vector<Row> partial{{kFolder, "one", true}, {kFolderTab, "b"}, {kFolderTab, "d"},
                           {kFolder, "two", true}, {kSplit, "split"}, {kRegular, "r"},
                           {kSidebar, "a"}, {kSidebar, "c"}};
  CountFolderChildren(full);
  CountFolderChildren(partial);
  CountFolderChildren(partial);
  assert(full[0].visible_children == 4 && !full[5].visible_children);
  assert(partial[0].visible_children == 2 && !partial[3].visible_children);
  assert(FolderStatus(true, 0) == L"Collapsed");
  assert(FolderStatus(true, 1) == L"Partially expanded, 1 open pin");
  assert(FolderStatus(true, 2) == L"Partially expanded, 2 open pins");
  assert(FolderStatus(false, 0) == L"Expanded, 0 pins");
  assert(FolderStatus(false, 1) == L"Expanded, 1 pin");
  assert(FolderStatus(false, 4) == L"Expanded, 4 pins");
  const auto delta = ChangedFolderRows(full, partial);
  assert(delta.size() == 2);
  assert(delta[0].header == 0 && delta[0].child == 1 && delta[0].offset == 0);
  assert(delta[1].header == 0 && delta[1].child == 3 && delta[1].offset == 2);
  assert(ChangedFolderRows(partial, full).empty());
  assert(ChangedFolderRows(full, {}).empty());
  assert(ChangedFolderRows(full, full).empty());
  std::vector<Row> tree{{kFolder,"a"}, {kFolder,"b",false,0,"a"},
                        {kFolder,"c",false,0,"b"}, {kFolderTab,"open",false,0,"c"},
                        {kFolderTab,"sibling",false,0,"a"}, {kFolder,"d",false,0,"a"},
                        {kFolder,"other"}};
  tree[0].title = L"A › literal";
  tree[1].title = L"A › literal › B › literal";
  tree[2].title = L"A › literal › B › literal › C";
  CountFolderChildren(tree);
  assert(tree[0].leaf == L"A › literal" && tree[1].leaf == L"B › literal");
  assert(tree[0].visible_children == 2 && tree[1].visible_children == 1);
  assert(tree[2].depth == 2 && tree[3].depth == 3);
  assert(tree[4].depth == 1 && tree[5].depth == 1 && tree[6].depth == 0);
  auto folded = tree;
  folded.erase(folded.begin()+4, folded.begin()+6);
  folded[0].collapsed = folded[1].collapsed = folded[2].collapsed = true;
  CountFolderChildren(folded);
  assert(folded[0].visible_children == 1 && folded[1].visible_children == 1);
  const auto nested = ChangedFolderRows(tree, folded);
  assert(nested.size() == 2 && nested[0].child == 4 && nested[1].child == 5);
  auto empty = std::vector<Row>{{kFolder, "a", true}, {kFolder, "other"}};
  assert(ChangedFolderRows(tree, empty).size() == 5);
  assert(Trim(L"   Projects  \t") == L"Projects");
  assert(Trim(L" \r\n").empty());
}
"""
        source = source.replace("TRIM", PEER.method(preview, "static std::wstring Trim("))
        for marker, signature in {
            "COUNT": "static void CountFolderChildren(",
            "STATUS": "static std::wstring FolderStatus(",
            "CHANGE": "struct FolderChange {",
            "MOTION": "static std::vector<FolderChange> ChangedFolderRows(",
        }.items():
            source = source.replace(marker, PEER.method(sidebar, signature))
        PEER.BASE.LinksSettingsTests.compile_run(self, source)

    def test_live_pending_and_stale_manager_authority(self):
        desktop = (WINDOWS.parent / "desktop/chromium/desktop.cc").read_text()
        manager = (WINDOWS / "chromium/spaces_manager_native.h").read_text()
        source = r"""
#include <algorithm>
#include <cassert>
#include <memory>
#include <string>
#include <vector>
struct SpacesManagerSnapshot {
  struct Row { int kind; std::string id, folder; };
  struct Column { std::string id; std::vector<Row> rows; };
  unsigned revision, rows_revision;
  std::vector<Column> columns;
};
COMPARE
struct Desktop {
  struct TabState {
    std::string id;
    bool close_committed, unpresented_placeholder, pending_web_navigation;
    const Desktop* owner;
    const Desktop* GetDelegate() const { return owner; }
    static const TabState* Get(const TabState* page) { return page; }
  };
  std::vector<std::shared_ptr<TabState>> tabs_;
  std::vector<std::shared_ptr<Desktop>> others;
  const auto& RegularWindowOwners() const { return others; }
  const TabState* LiveTabState(TabState*, bool) const;
  bool HasLiveTabInAnyWindow(std::string_view, bool = false) const;
};
namespace content {using WebContents = Desktop::TabState;}
TAB_STATE
LIVE
int main() {
  Desktop window;
  auto page = std::make_shared<Desktop::TabState>("x", false, true, false, &window);
  window.tabs_.push_back(page);
  assert(!window.HasLiveTabInAnyWindow("x", true));
  page->pending_web_navigation = true;
  assert(window.HasLiveTabInAnyWindow("x", true));
  assert(!window.HasLiveTabInAnyWindow("x"));
  page->unpresented_placeholder = false;
  assert(window.HasLiveTabInAnyWindow("x"));
  auto peer = std::make_shared<Desktop>();
  page->owner = peer.get();
  assert(!window.HasLiveTabInAnyWindow("x", true));
  peer->tabs_.push_back(page);
  window.others.push_back(peer);
  assert(window.HasLiveTabInAnyWindow("x", true));
  page->close_committed = true;
  assert(!window.HasLiveTabInAnyWindow("x", true));
  const SpacesManagerSnapshot original{5, 7, {{"space", {{6, "folder", ""}, {7, "x", "folder"},
                                                         {3, "y", "folder"}}}}};
  auto newer = original;
  assert(SameNativeSpacesRows(original, newer));
  newer.columns[0].rows[1].kind = 3;
  assert(!SameNativeSpacesRows(original, newer));
  newer = original;
  std::swap(newer.columns[0].rows[1], newer.columns[0].rows[2]);
  assert(!SameNativeSpacesRows(original, newer));
  newer = original;
  newer.columns[0].rows[2].folder = "moved";
  assert(!SameNativeSpacesRows(original, newer));
  newer = original;
  newer.rows_revision++;
  assert(!SameNativeSpacesRows(original, newer));
}
"""
        source = source.replace("COMPARE", PEER.method(manager, "static bool SameNativeSpacesRows("))
        source = source.replace("TAB_STATE", PEER.method(desktop, "const Desktop::TabState* Desktop::LiveTabState("))
        source = source.replace("LIVE", PEER.method(desktop, "bool Desktop::HasLiveTabInAnyWindow("))
        PEER.BASE.LinksSettingsTests.compile_run(self, source)

    def test_live_folder_refresh_resamples_open_tabs_without_expanding_discovery(self):
        desktop = (WINDOWS.parent / "desktop/chromium/desktop.cc").read_text()
        native = (WINDOWS / "chromium/integrations_native.h").read_text()
        poll = PEER.method(native, "void PollIntegrations()")
        finish = PEER.method(native, "void FinishSmartRead(")
        source = r"""
#include <algorithm>
#include <cassert>
#include <map>
#include <memory>
#include <set>
#include <string>
#include <vector>
namespace base {
struct Uuid {
  std::string value;
  static Uuid ParseCaseInsensitive(std::string value) {
    std::ranges::replace(value, 'A', 'a');
    return {value};
  }
  bool is_valid() const { return value.size() == 36; }
  const auto& AsLowercaseString() const { return value; }
  auto operator<=>(const Uuid&) const = default;
};
struct ListValue : std::vector<std::string> {
  void Append(const std::string& id) { push_back(id); }
};
struct DictValue : std::map<std::string, ListValue> {
  void Set(std::string key, ListValue value) { emplace(key, std::move(value)); }
  void Set(std::string key, std::string value) { assert(key == "op" && value == "poll"); }
};
}
struct Desktop;
namespace content {
struct WebContents {
  const Desktop* owner;
  std::string id;
  bool close_committed = false, unpresented_placeholder = false, pending_web_navigation = false;
  const Desktop* GetDelegate() const { return owner; }
  static const auto* Get(WebContents* page) { return page; }
};
}
struct Desktop {
  using TabState = content::WebContents;
  std::vector<std::unique_ptr<TabState>> tabs_;
  std::set<std::string> restoring_tab_ids_;
  int swift_workspace_ = 1;
  struct Parts {
    std::vector<std::shared_ptr<Desktop>> owners;
    const auto& ObservedRegularWindows() const { return owners; }
  };
  Parts* parts_ = nullptr;
  const TabState* LiveTabState(TabState*, bool) const;
  std::set<base::Uuid> MountedWorkspaceTabIDs() const;
};
TAB_STATE
INVENTORY
struct Window : Desktop {
  OPEN_TABS
  base::DictValue Poll() {
    base::DictValue request;
    base::ListValue pages;
    pages.Append("only the discoverable page");
    POLL
    return request;
  }
  base::DictValue Finish() {
    base::DictValue request;
    RESULT
    return request;
  }
};
int main() {
  const std::string inactive = "11111111-1111-4111-8111-111111111111";
  const std::string pending = "22222222-2222-4222-8222-222222222222";
  const std::string saved = "33333333-3333-4333-8333-333333333333";
  const std::string other = "44444444-4444-4444-8444-444444444444";
  const std::string restoring = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
  Window window;
  auto peer = std::make_shared<Desktop>();
  auto unrelated = std::make_shared<Desktop>();
  unrelated->swift_workspace_ = 2;
  unrelated->restoring_tab_ids_.insert(other);
  Desktop::Parts parts{{nullptr, peer, unrelated}};
  window.parts_ = &parts;
  window.tabs_.push_back(std::make_unique<Desktop::TabState>(&window, inactive));
  window.tabs_.push_back(std::make_unique<Desktop::TabState>(&window, saved, false, true));
  window.tabs_.push_back(std::make_unique<Desktop::TabState>(peer.get(), other));
  peer->tabs_.push_back(std::make_unique<Desktop::TabState>(peer.get(), pending, false, true, true));
  peer->restoring_tab_ids_ = {"AAAAAAAA-AAAA-4AAA-8AAA-AAAAAAAAAAAA", "invalid"};
  window.restoring_tab_ids_.insert(restoring);
  const auto poll = window.Poll();
  assert(poll.at("pages") == std::vector<std::string>{"only the discoverable page"});
  assert((poll.at("open") == std::vector<std::string>{inactive, pending, restoring}));
  // The result arrives after a close, an opening in another window and a cancelled restore.
  window.tabs_.front()->close_committed = true;
  window.restoring_tab_ids_.clear();
  peer->restoring_tab_ids_.clear();
  peer->tabs_.push_back(std::make_unique<Desktop::TabState>(peer.get(), other));
  const auto result = window.Finish();
  assert(result.size() == 1 && !result.contains("pages"));
  assert((result.at("open") == std::vector<std::string>{pending, other}));
  parts.owners.clear();
  assert(window.Finish().at("open").empty());
}
"""
        source = source.replace("TAB_STATE", PEER.method(desktop, "const Desktop::TabState* Desktop::LiveTabState("))
        source = source.replace(
            "INVENTORY", PEER.method(desktop, "std::set<base::Uuid> Desktop::MountedWorkspaceTabIDs(")
        )
        source = source.replace("OPEN_TABS", PEER.method(native, "base::ListValue OpenIntegrationTabs("))
        source = source.replace("POLL", poll[poll.index('request.Set("op"') : poll.index("const auto encoded")])
        source = source.replace(
            "RESULT",
            finish[finish.index("StopSmartRead();") + len("StopSmartRead();") : finish.index("if (const auto json")],
        )
        PEER.BASE.LinksSettingsTests.compile_run(self, source)

    def test_expanded_neighbor_keeps_pending_close_and_only_current_picker_owns_popup(self):
        preview = (WINDOWS / "WinUI/FolderPreview.h").read_text()
        picker = (WINDOWS / "WinUI/IconPicker.h").read_text()
        source = r"""
#include <cassert>
#include <memory>
#include <string>
#include <vector>

struct FlyoutPresenter {};
struct MenuFlyoutSubItem {};
struct UIElement {
  int id = 0, content = 0, root = 1;
  bool open = false, loaded = true, presenter = false;
  explicit operator bool() const { return id != 0; }
  bool operator==(const UIElement& other) const { return id == other.id; }
  int XamlRoot() const { return root; }
  bool IsLoaded() const { return loaded; }
  bool IsOpen() const { return open; }
  UIElement Content() const { return {content}; }
  template<class T> UIElement try_as() const { return presenter ? *this : UIElement{}; }
  std::vector<UIElement> Items() const { return {}; }
};
using DependencyObject = UIElement;
struct VisualTreeHelper {
  static UIElement GetParent(UIElement) { return {}; }
};
struct Picker {
  UIElement view{1}, emoji{2}, emoji_flyout_{3, 4, 1, true}, emoji_panel_{4};
  PICKER_OPEN
  EMOJI
};
struct Preview {
  enum class Phase { kIdle, kPreview, kMenu, kRename, kIcon };
  using Button = int;
  struct Source { std::string id; bool collapsed; uint64_t ticket = 3; int button = 4; };
  struct Anchor { int get() const { return 4; } } anchor_;
  uint64_t header_ticket_ = 3;
  const Source current{"a", true};
  Source other{"c", true};
  const Source* source_(const std::string& id) {
    return id == current.id ? &current : id == other.id ? &other : nullptr;
  }
  int closes = 0, opens = 0;
  void Open(const Source& source) { ++opens; folder_ = source.id; }
  bool FinishDismissal() { closing_ = false; phase_ = Phase::kIdle; return true; }
  std::string hovered_header_;
  bool active_drag_ = false, press_ = false, dwell_ = false, pending_drop_ = false;
  bool querying_ = false, refreshing_ = false, composing_ = false;
  void Close(bool) { ++closes; }
  FINISH
  void Abort(bool) { scheduled = "aborted"; }
  Phase phase_ = Phase::kPreview;
  bool intent_ = false, in_panel_ = false, closing_ = false;
  std::string folder_ = "a", scheduled;
  int delay = 0, stops = 0;
  bool opening = false;
  bool bound() const { return true; }
  bool editing() const { return phase_ == Phase::kRename || phase_ == Phase::kIcon; }
  void StopHover() { ++stops; scheduled.clear(); }
  void Schedule(const Source& source, int ms, bool open) {
    scheduled = source.id;
    delay = ms;
    opening = open;
  }
  HOVER
  int session_ = 42, root_ = 1;
  UIElement popup_, panel_, menu_, dialog_{5}, icon_input_{2};
  struct Backdrop { UIElement get() const { return {12}; } } icon_backdrop_;
  std::shared_ptr<Picker> icon_picker_ = std::make_shared<Picker>();
  static bool Within(UIElement item, UIElement child) { return item == child; }
  OWNS
};

int main() {
  Preview preview;
  preview.hovered_header_ = "a";
  preview.Hover({"a", true}, false);
  assert(preview.scheduled == "a" && preview.delay == 180 && !preview.opening);
  preview.Hover({"b", false}, true);
  preview.Hover({"b", false}, false);
  assert(preview.stops == 1 && preview.scheduled == "a" && preview.delay == 180 && !preview.opening);
  preview.Hover({"c", true}, true);
  assert(preview.stops == 2 && preview.scheduled.empty() && preview.opens == 1 && preview.folder_ == "c");
  preview.Hover({"a", true}, false);
  assert(preview.scheduled.empty());
  preview.Hover({"c", true}, false);
  assert(preview.scheduled == "c" && preview.delay == 180 && !preview.opening);
  preview.Hover({"a", true}, true);
  assert(preview.scheduled.empty());
  assert(preview.opens == 2 && preview.folder_ == "a");
  preview.closing_ = true;
  preview.Hover({"c", true}, true);
  assert(!preview.closing_ && preview.phase_ == Preview::Phase::kIdle);
  assert(preview.scheduled == "c" && preview.delay == 450 && preview.opening);
  preview.Hover({"c", true}, false);
  assert(preview.scheduled.empty());
  preview.phase_ = Preview::Phase::kPreview;
  preview.opens = 0;
  preview.header_ticket_ = 5;
  preview.Hover({"a", true}, true);
  preview.Hover({"a", true}, false);
  assert(preview.scheduled == "aborted");
  preview.FinishHover("missing", 3, 4, true);
  preview.other.collapsed = false;
  preview.FinishHover("c", 3, 4, true);
  preview.other.collapsed = true;
  preview.FinishHover("c", 2, 4, true);
  preview.FinishHover("c", 3, 5, true);
  assert(preview.closes == 4 && preview.opens == 0);
  preview.FinishHover("c", 3, 4, true);
  preview.in_panel_ = true;
  preview.FinishHover("missing", 3, 4, true);
  assert(preview.closes == 4 && preview.opens == 1);

  const UIElement presenter{6, 4, 1, true, true, true};
  assert(!preview.OwnsPopup(presenter));
  preview.phase_ = Preview::Phase::kIcon;
  assert(preview.OwnsPopup(preview.dialog_));
  assert(preview.OwnsPopup({12}));
  assert(!preview.OwnsPopup({13}));
  assert(!preview.OwnsPopup({12, 0, 2}));
  preview.dialog_.loaded = false;
  assert(!preview.OwnsPopup({12}));
  preview.dialog_.loaded = true;
  assert(preview.OwnsPopup(presenter));
  assert(!preview.OwnsPopup({}));
  assert(!preview.OwnsPopup({7, 4, 1, true, true, false}));
  assert(!preview.OwnsPopup({8, 4, 2, true, true, true}));
  assert(!preview.OwnsPopup({9, 10, 1, true, true, true}));
  auto& picker = *preview.icon_picker_;
  picker.emoji_flyout_.open = false;
  assert(!preview.OwnsPopup(presenter));
  picker.emoji_flyout_.open = true;
  picker.emoji_flyout_.content = 11;
  assert(!preview.OwnsPopup(presenter));
  picker.emoji_flyout_.content = 4;
  picker.view.loaded = false;
  assert(!preview.OwnsPopup(presenter));
  picker.view.loaded = true;
  preview.root_ = 2;
  assert(!preview.OwnsPopup(presenter));
  preview.root_ = 1;
  preview.icon_input_.id = 12;
  assert(!preview.OwnsPopup(presenter));
  preview.icon_input_.id = 2;
  preview.session_ = 0;
  assert(!preview.OwnsPopup(presenter));
  preview.session_ = 43;
  preview.icon_picker_.reset();
  assert(!preview.OwnsPopup(presenter));
}
"""
        source = source.replace(
            "HOVER", PEER.method(preview, "void ScheduleExit(") + "\n" + PEER.BASE.method(preview, "void Hover(")
        )
        source = source.replace("FINISH", PEER.method(preview, "void FinishHover("))
        source = source.replace("OWNS", PEER.method(preview, "bool OwnsPopup("))
        source = source.replace("PICKER_OPEN", PEER.method(picker, "bool EmojiPopupOpen("))
        source = source.replace("EMOJI", PEER.method(picker, "bool OwnsEmojiPopup("))
        PEER.BASE.LinksSettingsTests.compile_run(self, source)

    def test_manager_folder_root_size_resize_and_dismiss_all_columns(self):
        manager = (WINDOWS / "WinUI/SpacesManager.h").read_text()
        source = r"""
#include <cassert>
#include <map>
#include <memory>
#include <string>
#include <vector>
struct Sidebar {
  float width = 0, height = 0;
  int dismissed = 0;
  void FolderResize(float w, float h, bool left) {
    assert(left);
    width = w;
    height = h;
  }
  void FolderDismiss() { ++dismissed; }
};
struct Column {
  bool folder_bound = true, locked = false;
  std::unique_ptr<Sidebar> sidebar = std::make_unique<Sidebar>();
};
struct Manager {
  std::shared_ptr<int> lifetime_ = std::make_shared<int>(0);
  struct Root {
    float Width = 1200, Height = 900;
    bool loaded = true;
    Root XamlRoot() const { return *this; }
    explicit operator bool() const { return Width != 0; }
    bool IsLoaded() const { return loaded; }
    Root Size() const { return *this; }
  } root_;
  struct Anchor { Root get() const { return {0, 0}; } } sidebar_editor_anchor_;
  double editor_sidebar_ = 0;
  bool editor_left_ = true;
  struct Dialog {
    explicit operator bool() const { return false; }
    bool operator==(const Dialog&) const = default;
    void Hide() const {}
  } dialog_;
  struct Editor {
    void Close(bool) {}
    void Layout(double, double, double, bool) {}
  } *editor_ = nullptr;
  std::map<std::string, std::unique_ptr<Column>> entries_;
  std::vector<std::string> ordered_{"one", "two", "three"};
  int form_generation_ = 0;
  void CancelGroupFocus() {}
  void FinishDrag(bool) {}
  void ResetFormState() {}
  RESIZE
  LAYOUT
  DISMISS
};
int main() {
  Manager manager;
  for (const auto& id : manager.ordered_)
    manager.entries_[id] = std::make_unique<Column>();
  auto& one = *manager.entries_.at("one");
  auto& two = *manager.entries_.at("two");
  auto& three = *manager.entries_.at("three");
  two.locked = true;
  three.folder_bound = false;
  manager.root_.loaded = false;
  manager.Layout(300, 600);
  assert(one.sidebar->width == 0);
  manager.root_.loaded = true;
  manager.Layout(300, 600);
  assert(one.sidebar->width == 1200 && one.sidebar->height == 900);
  assert(two.sidebar->width == 0 && three.sidebar->width == 0);
  manager.root_ = {840, 680};
  two.locked = false;
  manager.ResizeFolderPreviews();
  assert(one.sidebar->width == 840 && two.sidebar->height == 680);
  manager.DismissForms();
  assert(one.sidebar->dismissed == 1 && two.sidebar->dismissed == 1 && three.sidebar->dismissed == 1);
}
"""
        source = source.replace("RESIZE", PEER.BASE.method(manager, "void ResizeFolderPreviews("))
        source = source.replace("LAYOUT", PEER.method(manager, "void Layout(double width,"))
        source = source.replace("DISMISS", PEER.method(manager, "void DismissForms("))
        PEER.BASE.LinksSettingsTests.compile_run(self, source)

    def test_first_presentation_and_pending_changes_refresh_owners_after_current_turn(self):
        desktop = (WINDOWS.parent / "desktop/chromium/desktop.cc").read_text()
        source = r"""
#include <cassert>
#include <functional>
#include <memory>
#include <utility>
#include <vector>
#define BUILDFLAG(flag) 1
#define FROM_HERE 0
namespace base {
template<class T> struct WeakPtr {
  std::weak_ptr<T> object;
  explicit operator bool() const { return !object.expired(); }
  T* operator->() const { return object.lock().get(); }
  WeakPtr GetWeakPtr() { return *this; }
};
template<class F, class W> auto BindOnce(F fn, W weak) { return [fn, weak] { fn(weak); }; }
struct SingleThreadTaskRunner {
  static SingleThreadTaskRunner* GetCurrentDefault() {
    static SingleThreadTaskRunner runner;
    return &runner;
  }
  std::vector<std::function<void()>> tasks;
  void PostTask(int, std::function<void()> task) { tasks.push_back(task); }
  void Drain() { for (const auto& task : std::exchange(tasks, {})) task(); }
};
}
struct Desktop {
  base::WeakPtr<Desktop> weak_;
  bool closing_ = false, folder_projection_queued_ = false;
  int updates = 0;
  std::vector<base::WeakPtr<Desktop>> owners;
  const auto& RegularWindowOwners() const { return owners; }
  void Update() { ++updates; }
  void QueueFolderProjectionUpdate();
};
QUEUE
struct Page {
  base::WeakPtr<Desktop> desktop_;
  bool unpresented_placeholder = true;
  MARK
};
int main() {
  auto owner = std::make_shared<Desktop>();
  auto peer = std::make_shared<Desktop>();
  auto retiring = std::make_shared<Desktop>();
  owner->weak_ = {owner};
  owner->owners = {{owner}, {peer}, {retiring}};
  auto& runner = *base::SingleThreadTaskRunner::GetCurrentDefault();
  Page page{{owner}};
  page.MarkPresented();
  page.MarkPresented();
  owner->QueueFolderProjectionUpdate();
  assert(!page.unpresented_placeholder && runner.tasks.size() == 3);
  assert(!owner->updates && !peer->updates);
  retiring.reset();
  runner.Drain();
  assert(owner->updates == 1 && peer->updates == 1);
  page.MarkPresented();
  assert(runner.tasks.empty());
  owner->QueueFolderProjectionUpdate();
  peer->closing_ = true;
  runner.Drain();
  assert(owner->updates == 2 && peer->updates == 1);
}
"""
        source = source.replace("QUEUE", PEER.method(desktop, "void Desktop::QueueFolderProjectionUpdate("))
        source = source.replace("MARK", PEER.method(desktop, "void MarkPresented()"))
        PEER.BASE.LinksSettingsTests.compile_run(self, source)

    def test_detached_shortcuts_and_manager_icon_tickets(self):
        desktop = (WINDOWS.parent / "desktop/chromium/desktop.cc").read_text()
        manager = (WINDOWS / "chromium/spaces_manager_native.h").read_text()
        sidebar = (WINDOWS / "WinUI/SidebarSpaces.h").read_text()
        source = r"""
#include <cassert>
#include <cstdint>
#include <map>
#include <string>
#include <string_view>
#include <vector>
struct Desktop {
  bool detached;
  bool IsDetachedWindow() const { return detached; }
};
struct Workspace {
  bool visit_sidebar_ = true, sidebar_shortcut_ = true;
  LIVE
};
enum class SidebarRowKind { kEssential, kRegular, kPin, kFolderTab, kSplit, kSidebar, kFolder };
struct SpacesManagerRow {
  struct Display { SidebarRowKind kind; const char* id; } display;
  uint64_t ticket;
};
TICKET
struct Sidebar {
  struct Icon { std::string id; uint64_t ticket; int tab_token = 0; };
  struct Row {
    SidebarRowKind kind;
    std::string id;
    uint64_t ticket;
    std::vector<Icon> panes;
    bool quick_view = false;
  };
  std::vector<Row> last_;
  static std::string PinnedSidebarQuickViewID(std::string id) { return "quick:" + id; }
  bool Accept(const Icon& icon) const VALIDATE
};
int main() {
  Workspace workspace;
  assert(workspace.SupportsLiveSidebar({false}));
  assert(!workspace.SupportsLiveSidebar({true}));
  workspace.sidebar_shortcut_ = false;
  assert(!workspace.SupportsLiveSidebar({false}));
  using enum SidebarRowKind;
  const Sidebar sidebar{{{kFolder, "folder", 1, {}}, {kFolderTab, "live", 2, {}},
                         {kSplit, "x", 3, {{"x", 3}, {"y", 3}}}, {kRegular, "z", 4, {}},
                         {kSidebar, "y", 5, {}}, {kSidebar, "cold", 6, {}}}};
  const std::map<std::string_view, uint64_t> panes{{"x", 3}, {"y", 3}};
  int accepted = 0;
  for (const auto& row : sidebar.last_) {
    const auto ticket = NativeSpacesFaviconTicket({{row.kind, row.id.c_str()}, row.ticket}, panes);
    if (row.kind == kFolder || row.id == "cold") {
      assert(!ticket);
      continue;
    }
    assert(ticket && sidebar.Accept({row.id, ticket}));
    ++accepted;
  }
  assert(accepted == 4);
  assert(!sidebar.Accept({"cold", 6}) && !sidebar.Accept({"y", 5}));
}
"""
        source = source.replace("LIVE", PEER.method(desktop, "bool SupportsLiveSidebar("))
        source = source.replace("TICKET", PEER.method(manager, "static uint64_t NativeSpacesFaviconTicket("))
        first, end = PEER.braces(sidebar, sidebar.index("icons_.Replace(rows, [this](const auto& icon)"))
        source = source.replace("VALIDATE", sidebar[first:end])
        PEER.BASE.LinksSettingsTests.compile_run(self, source)

    def test_navigation_filters_disabled_rows_and_returns_focus_to_search(self):
        preview = (WINDOWS / "WinUI/FolderPreview.h").read_text()
        fixture = r"""
#include <algorithm>
#include <cassert>
#include <map>
#include <string>
#include <vector>
namespace Windows::System { enum class VirtualKey { Down, Up, Enter }; }
using Key = Windows::System::VirtualKey;
enum class FocusState { Unfocused, Keyboard };
int focus = 0, revealed = -1;
struct Button {
  int id;
  bool enabled = true;
  explicit operator bool() const { return id > 0; }
  bool operator==(const Button&) const = default;
  bool IsEnabled() const { return enabled; }
  bool IsLoaded() const { return true; }
  bool Focus(FocusState) const { focus = id; return true; }
  void StartBringIntoView() const { revealed = id; }
};
struct Preview {
  bool ready = true;
  bool Ready() { return ready; }
  std::vector<std::string> matches_{"a","b","c"};
  struct Visual { Button button; };
  std::map<std::string, Visual> visuals_{{"a",{{1,false}}},{"b",{{2}}},{"c",{{3}}}};
  Visual FocusedResult() { return {{focus}}; }
  struct Input {
    auto FocusState() const { return focus ? ::FocusState::Unfocused : ::FocusState::Keyboard; }
    void Focus(::FocusState) const {focus=0;}
  } input_;
  std::string chosen;
  void Choose(const std::string& id) { chosen = id; }
  NAV
};
int main() {
  Preview p;
  p.Navigate(Key::Enter); assert(p.chosen == "b");
  p.Navigate(Key::Down); assert(focus == 2 && revealed == 2);
  p.Navigate(Key::Down); p.Navigate(Key::Down); assert(focus == 3 && revealed == 3);
  p.Navigate(Key::Enter); assert(p.chosen == "c");
  p.Navigate(Key::Up); p.Navigate(Key::Up); assert(!focus);
  p.Navigate(Key::Up); assert(focus == 3);
  p.matches_ = {"a","b"};
  p.chosen.clear(); p.Navigate(Key::Enter); assert(p.chosen.empty());
  focus = 0;
  p.ready = false; p.Navigate(Key::Down); assert(!focus);
  p.ready = true; p.matches_.clear();
  p.Navigate(Key::Down); p.Navigate(Key::Enter); assert(!focus && p.chosen.empty());
}
"""
        fixture = fixture.replace("NAV", PEER.method(preview, "void Navigate("))
        PEER.BASE.LinksSettingsTests.compile_run(self, fixture)

    def test_pinned_reorder_and_commit_allow_only_owned_dwell_and_escape_outside_focus(self):
        preview = (WINDOWS / "WinUI/FolderPreview.h").read_text()
        view = (WINDOWS / "WinUI/AvenView.h").read_text()
        sidebar = (WINDOWS / "WinUI/SidebarSpaces.h").read_text()
        source = r"""
#include <cassert>
#include <functional>
#include <memory>
#include <vector>
using HWND = int;
using DWORD = unsigned;
struct hresult_error {};
constexpr int WM_KEYDOWN = 1, VK_ESCAPE = 27, WM_KEYFIRST = 1, WM_KEYLAST = 7;
constexpr int GWL_STYLE=0, WS_CHILD=1, GA_ROOTOWNER=2;
struct MSG {int message, wParam; HWND hwnd=9;};
HWND GetParent(HWND viewport){return viewport == 8 ? 7 : 0;}
DWORD GetCurrentThreadId(){return 4;}
DWORD GetCurrentProcessId(){return 5;}
DWORD GetWindowThreadProcessId(HWND window, DWORD* process) {
 if(process)*process=GetCurrentProcessId();
 return window==14 ? 0 : GetCurrentThreadId();
}
int GetWindowLongPtrW(HWND,int){return WS_CHILD;}
bool IsChild(HWND owner, HWND target) {return (owner==7 || owner==8) && target==9;}
int GetAncestor(HWND window,int){return window==13 ? 7 : window;}
int GetFocus(){return 9;}
int foreground = 7;
int GetForegroundWindow(){return foreground;}
bool IsWindowEnabled(int owner){return owner == 7;}
struct ToolTip {};
struct UIElement {
 int id;
 explicit operator bool()const{return id!=0;}
 template<typename T>bool try_as()const{return id==2;}
};
struct Popup { UIElement element; UIElement Child()const{return element;} };
namespace Media::VisualTreeHelper{
 std::vector<Popup> popups;
 const auto& GetOpenPopupsForXamlRoot(int){return popups;}
}
struct Preview {
 enum class Phase { kPreview };
 Phase phase_ = Phase::kPreview;
 bool active_drag_=true, dwell_=true, intent_=false, menu_=false, session_=true;
 bool press_=false, pending_drop_=false;
 struct {bool IsOpen()const{return true;}} popup_;
 void Abort(bool){press_=pending_drop_=false;}
 DWELL
 CANCEL
};
struct OrdinaryTabReorderCallbacks {bool move = true;};
struct View {
 struct {int XamlRoot()const{return 1;}} root_;
 struct Surface {
  bool open()const{return false;}
  bool covers_page()const{return false;}
  bool presented()const{return false;}
  bool media_open()const{return false;}
  bool blocks_page()const{return false;}
  bool FolderEditing()const{return false;}
  bool OwnsPopup(UIElement)const{return false;}
  bool OwnsMediaPreviewPopup(UIElement)const{return false;}
  bool OwnsSpaceEditorPopup(UIElement)const{return false;}
  bool OwnsReader(UIElement)const{return false;}
  bool TabMenuOwnsPopup(UIElement)const{return false;}
  bool FolderOwnsPopup(UIElement child)const{return child.id==11;}
  bool FolderOwnsFocusedPopup(HWND window)const{return window==13;}
  bool InlineTabRenameActive()const{return false;}
  bool composing()const{return false;}
  bool pinned()const{return true;}
  bool sidebar_visible()const{return true;}
  bool sidebar_revealed()const{return false;}
  int command_surface()const{return 0;}
  std::function<bool()> reorder;
  void BindPinnedOrdinaryTabReorder(OrdinaryTabReorderCallbacks, std::function<bool()> test,
                                    std::function<int()>){reorder=test;}
  bool private_mode_=false;
  struct Drag {bool canceled=false;} drag;
  Drag* drag_=&drag;
  Preview preview;
  Preview* folder_preview_=&preview;
  bool branch=false;
  bool CancelBranchPress(){bool active=branch;branch=false;return active;}
  HELD
  ESCAPE
 } command_bar_,recent_tabs_,library_,page_actions_,spaces_,toast_,split_board_,split_resize_,website,store_,background_,find_bar_;
 bool blocked=false,find_open_=false;
 int native_=7;
 bool (*owns_form_popup_)(int,int,UIElement)=nullptr;
 bool HasCompetingCommandSurface(bool,bool)const{return blocked;}
 void InstallSidebarDragEscape(){}
 SURFACE
 AVAILABLE
 REORDER
 KEY
 bool Commit(int owner, std::function<bool()> owns_menu) const COMMIT
 void FolderObserveOutside(const MSG&){}
};
struct Window {
 View* view_;
 explicit Window(View* view):view_(view){}
 bool pinned_pretranslate_=true,pinned_browser_owner_=true,primary_ready_=true,site_=true;
 bool regular_callbacks_armed_=true,regular_close_queued_=false;
 struct {void* context=nullptr;} callbacks_;
 HWND hwnd_=7;
 std::shared_ptr<int> primary_lifetime_=std::make_shared<int>(0);
 bool IsRegularSecondary()const{return false;}
 bool OwnsPinnedRegularRegistration(HWND owner, void*){return owner==hwnd_ && regular_callbacks_armed_;}
 ROUTE
};
int main(){
 View v;
 auto owns = [] {return true;};
 v.BindPinnedOrdinaryTabReorder(7, {}, owns);
 auto& p = v.spaces_.preview;
 auto& popups = Media::VisualTreeHelper::popups;
 popups={{{11}}};
 assert(!v.BrowsingSurfaceAvailable(true,false) && v.spaces_.reorder() && v.Commit(7,owns));
 popups.push_back({{12}}); assert(!v.spaces_.reorder() && !v.Commit(7,owns)); popups.pop_back();
 p.intent_=true;assert(!v.spaces_.reorder() && !v.Commit(7,owns));p.intent_=false;
 p.dwell_=false;assert(!v.spaces_.reorder() && !v.Commit(7,owns));
 p.press_=true;
 MSG escape{WM_KEYDOWN,VK_ESCAPE};
 assert(!v.EscapeMemberDrag(8,escape) && p.press_);
 foreground=9; assert(!v.EscapeMemberDrag(7,escape) && p.press_);
 foreground=7;
 Window window(&v);
 window.regular_callbacks_armed_=false;
 assert(!window.PreTranslatePinnedMessage(nullptr,7,8,&escape) && p.press_);
 window.regular_callbacks_armed_=true;
 escape.hwnd=14;
 assert(!window.PreTranslatePinnedMessage(nullptr,7,8,&escape) && p.press_);
 escape.hwnd=9;
 v.spaces_.branch=true;
 assert(window.PreTranslatePinnedMessage(nullptr,7,8,&escape) && !v.spaces_.branch && p.press_);
 assert(window.PreTranslatePinnedMessage(nullptr,7,8,&escape) && !p.press_);
 assert(!v.EscapeMemberDrag(7,escape));
 p.pending_drop_=true;
 assert(!v.EscapeMemberDrag(7,{WM_KEYDOWN,12}) && p.pending_drop_);
 assert(window.PreTranslatePinnedMessage(nullptr,7,8,&escape) && !p.pending_drop_);
}
"""
        for marker, text, signature in (
            ("DWELL", preview, "bool DwellPresented("),
            ("CANCEL", preview, "bool EscapeMemberDrag("),
            ("HELD", sidebar, "bool FolderDwellPresented("),
            ("ESCAPE", sidebar, "bool EscapeMemberDrag("),
            ("SURFACE", view, "bool BrowsingSurfaceAvailable("),
            ("AVAILABLE", view, "bool SidebarDragSurfaceAvailable("),
            ("REORDER", view, "void BindPinnedOrdinaryTabReorder("),
            ("KEY", view, "bool EscapeMemberDrag("),
        ):
            source = source.replace(" " + marker + "\n", PEER.method(text, signature) + "\n")
        start = view.index("const auto available =", view.index("void BindPinnedSidebarPlacement("))
        first, end = PEER.braces(view, start)
        source = source.replace("COMMIT", view[first:end])
        window = (WINDOWS / "WinUI/window.cpp").read_text()
        start = window.index("bool PreTranslatePinnedMessage(")
        end = window.index("if (!primary_close_queued_", start)
        source = source.replace("ROUTE", window[start:end] + "return false; }")
        PEER.BASE.LinksSettingsTests.compile_run(self, source)

    def test_captured_dwell_uses_one_timer_and_restores_crossing_grace(self):
        preview = (WINDOWS / "WinUI/FolderPreview.h").read_text()
        fixture = r"""
#include <cassert>
#include <cmath>
#include <optional>
#include <string>
namespace Windows::Foundation { struct Point {float X, Y;}; }
namespace Input {
struct PointerRoutedEventArgs {
  Windows::Foundation::Point sample;
  auto GetCurrentPoint(int) const { return *this; }
  auto Position() const { return sample; }
};
}
struct Preview {
  struct Source { std::string id; int ticket; bool collapsed = true; };
  enum class Phase { kIdle, kPreview };
  Phase phase_ = Phase::kIdle;
  bool prepare_drop_ = true, active_drag_ = true, expired_dwell_ = false;
  bool closing_ = false, pending_drop_ = false, dwell_ = false;
  struct Timer { bool running = false; bool IsRunning() const {return running;} };
  struct ActiveTimer : Timer { explicit operator bool() const {return true;} } timer_;
  Timer& timer = timer_;
  std::string dwell_header_, visible;
  int dwell_ticket_ = 0, delay = 0, starts = 0, opens = 0;
  void StopHover() {timer.running=false;}
  void Schedule(const Source&, int ms, bool open) {assert(open); delay=ms; timer.running=true; ++starts;}
  void ScheduleExit() {timer.running=true; delay=180; ++starts;}
  bool Showing(const std::string& id) {return visible == id;}
  void Open(const Source& source) {visible=source.id; dwell_=true; phase_=Phase::kPreview; ++opens;}
  struct Guard { bool expired() const {return false;} };
  Guard Weak() const { return {}; }
  Guard Binding() const { return {}; }
  int intent_ = 0, session_ = 7, panel_ = 1;
  struct { double HorizontalOffset() const {return 20;} double VerticalOffset() const {return 40;} } popup_;
  void Abort(bool) { closing_ = dwell_ = false; phase_ = Phase::kIdle; }
  bool active() const {return phase_ != Phase::kIdle;}
  FINISH
  DWELL
  MOVED
  POINT
};
int main() {
  Preview p;
  Preview::Source a{"a",1}, b{"b",2};
  p.Dwell(a); p.Dwell(a); assert(p.delay == 450 && p.starts == 1);
  ++a.ticket; p.Dwell(a); assert(p.starts == 2);
  p.Dwell({}); assert(!p.timer.running);
  p.Dwell(a); p.Open(a); p.Dwell(b);
  assert(p.opens == 2 && p.visible == "b" && !p.timer.running);
  p.Dwell({}); p.Dwell({}); assert(p.delay == 180 && p.starts == 4);
  p.Dwell(b); assert(!p.timer.running && p.opens == 2);
  p.Dwell({}); p.closing_ = true; p.Dwell(a);
  assert(!p.closing_ && p.starts == 6 && p.delay == 450 && p.dwell_header_ == "a");
  p.expired_dwell_ = true; p.Dwell(b); assert(p.opens == 2);
  auto sample = p.MemberPoint({{-8, 15}});
  assert(sample.X == 12 && sample.Y == 55);
  assert(!p.Moved({0,0},{4,0}) && p.Moved({0,0},{3,4}));
}
"""
        fixture = fixture.replace("FINISH", PEER.method(preview, "bool FinishDismissal("))
        fixture = fixture.replace("POINT", PEER.method(preview, "Windows::Foundation::Point MemberPoint("))
        fixture = fixture.replace("DWELL", PEER.method(preview, "void Dwell("))
        fixture = fixture.replace("MOVED", PEER.method(preview, "static bool Moved("))
        PEER.BASE.LinksSettingsTests.compile_run(self, fixture)

    def test_queued_drop_requires_released_capture_and_same_session(self):
        preview = (WINDOWS / "WinUI/FolderPreview.h").read_text()
        fixture = r"""
#include <cassert>
#include <functional>
#include <utility>
int capture = 0;
int GetCapture() { return capture; }
using Drop = int;
std::function<void()> tick;
struct WeakRef { bool expired() const { return false; } };
struct Queue {
  explicit operator bool() const {return true;}
  bool TryEnqueue(std::function<void()> fn) const {tick = std::move(fn); return true;}
};
struct Preview {
  int canceled=0;
  struct { Queue DispatcherQueue() {return {};} } panel_;
  struct {
    int context = 2;
    int* canceled;
    void cancel(int, int, int intent, bool) const {assert(intent==8); ++*canceled;}
  } api_{2,&canceled};
  bool pending_drop_ = false, active_drag_ = false, press_ = false;
  int serial_ = 2, session_ = 3, intent_ = 0, owner_ = 4;
  int prepares = 0, closes = 0, aborts = 0;
  WeakRef Weak() const {return {};}
  WeakRef Binding() const {return {};}
  void StopHover() {}
  void ClearLine() {}
  void Close(bool) { ++closes; }
  void Abort(bool) { ++aborts; }
  int CheckDrop(int drop, bool prepare) {
    assert(prepare && pending_drop_);
    if (drop==8) { ++serial_; pending_drop_=false; }
    ++prepares;
    return drop;
  }
  QUEUE
};
int main() {
  Preview p;
  p.QueueDrop(1); ++p.serial_; tick();
  assert(!p.prepares && !p.closes && !p.aborts);
  p.QueueDrop(2); ++p.session_; tick();
  assert(!p.prepares && !p.closes && p.aborts == 1);
  p.QueueDrop(3); capture = 1; tick();
  assert(!p.prepares && !p.closes && p.aborts == 2);
  capture = 0; p.QueueDrop(4); p.active_drag_ = true; tick();
  assert(!p.prepares && !p.closes && p.aborts == 3);
  p.active_drag_ = false; p.QueueDrop(5); p.press_ = true; tick();
  assert(!p.prepares && !p.closes && p.aborts == 4);
  p.press_ = false; p.QueueDrop(0); tick();
  assert(p.prepares == 1 && !p.closes && p.aborts == 5);
  p.QueueDrop(8); tick(); assert(!p.closes && p.canceled==1);
  capture = 1; p.active_drag_ = true; p.QueueDrop(7);
  capture = 0; p.active_drag_ = false; tick(); tick();
  assert(p.intent_ == 7 && p.prepares == 3 && p.closes == 1 && !p.session_);
}
"""
        fixture = fixture.replace("QUEUE", PEER.method(preview, "void QueueDrop("))
        PEER.BASE.LinksSettingsTests.compile_run(self, fixture)

    def test_authenticated_popup_can_only_preview_a_move(self):
        desktop = (WINDOWS.parent / "desktop/chromium/desktop.cc").read_text()
        source = r"""
#include <cassert>
#include <optional>
#include <string>
namespace base {
template<typename> struct RepeatingCallback {
  bool active=false, current=false;
  explicit operator bool() const {return active;}
  bool Run() const {return current;}
};
}
enum class SidebarDropMode { kPlace };
struct Desktop {
  bool foreground=false;
  std::string active_space_id_="s";
  bool SupportsTabPlacement() const {return true;}
  bool CanTraversePageFocus() const {return true;}
  bool RegularWindowHasForeground() const {return foreground;}
  PROFILE
  return "profile";
  }
  PLACE
    return current.has_value();
  }
};
int main() {
  Desktop d;
  auto test=[&](bool commit, bool active, bool current) {
    return d.PlaceSidebarTabBeside("s","t","profile","","",false,false,commit,nullptr,SidebarDropMode::kPlace,{active,current});
  };
  assert(!test(false,false,false) && !test(false,true,false));
  assert(test(false,true,true) && !test(true,true,true) && !test(true,false,false));
  d.foreground=true;
  assert(test(true,false,false) && !test(true,true,true));
}
"""
        start = desktop.index("std::optional<std::string> Desktop::TabPlacementProfile(")
        end = desktop.index("const auto space =", start)
        source = source.replace("PROFILE", desktop[start:end].replace("Desktop::", ""))
        start = desktop.index("bool Desktop::PlaceSidebarTabBeside(")
        end = desktop.index("if (!current", start)
        placement = desktop[start:end].replace("Desktop::", "")
        for name in ("anchor", "anchor_profile", "profile", "after", "folder_header", "error", "mode"):
            placement = placement.replace(" " + name + ",", ",")
        source = source.replace("PLACE", placement)
        PEER.BASE.LinksSettingsTests.compile_run(self, source)

    def test_hidden_pin_requires_current_session_and_visible_anchor(self):
        native = (WINDOWS / "chromium/window.cc").read_text()
        fixture = r"""
#include <cassert>
#include <map>
#include <string>
namespace base {template<class> using RepeatingCallback = bool;}
enum class SidebarDropMode { kPlace };
enum class SidebarRowKind { kPin, kFolder };
struct Target { int ticket = 3; SidebarRowKind kind = SidebarRowKind::kPin;
  bool Matches(const Target& other) const { return other.kind == kind; } };
struct Visible { Target target; std::string profile="p"; };
struct FolderDrop { std::string row="row"; Visible visible; bool incoming = true, after = true; int generation = 7; };
struct SidebarFolderSelection {
  struct { bool collapsed=true, managed=false, manager=false; std::string space="s"; } folder;
  struct { std::string id="hidden",profile="p"; } member;
};
struct Native {
  struct {std::map<std::string,Target> targets{{"row",{}}}; std::string space="s";} pinned_sidebar_;
  int pinned_drag_generation_ = 7, pinned_drag_revision_ = 8, pinned_reorder_generation_ = 8;
  bool current=true;
  int writes=0;
  bool CurrentPinnedDragTarget(const Visible&) {return current;}
  bool PlaceSidebarTabBeside(std::string space, std::string id, std::string profile,
      std::string anchor, std::string, bool after, bool header, bool commit, std::u16string*, SidebarDropMode mode, bool preview) {
    assert(mode==SidebarDropMode::kPlace);
    assert(!preview || !commit);
    assert(space=="s" && profile=="p" && id!=anchor && after!=header);
    assert(id==(header?"hidden":"row") && anchor==(header?"row":"hidden"));
    if(commit) ++writes;
    return true;
  }
  PLACE
};
int main(){
  Native n; FolderDrop d; SidebarFolderSelection t;
  assert(n.PlaceFolderDrop(t,d,false) && !n.writes);
  assert(n.PlaceFolderDrop(t,d,true) && n.writes==1);
  t.folder.managed=true; assert(!n.PlaceFolderDrop(t,d,true)); t.folder.managed=false;
  t.folder.collapsed=false; assert(!n.PlaceFolderDrop(t,d,true)); t.folder.collapsed=true;
  ++n.pinned_drag_generation_; assert(!n.PlaceFolderDrop(t,d,true)); --n.pinned_drag_generation_;
  ++n.pinned_reorder_generation_; assert(!n.PlaceFolderDrop(t,d,true));
  d.incoming=false; d.after=false;
  d.visible.target.kind=SidebarRowKind::kFolder;
  assert(!n.PlaceFolderDrop(t,d,true));
  n.pinned_sidebar_.targets["row"].kind=SidebarRowKind::kFolder;
  n.current=false; assert(!n.PlaceFolderDrop(t,d,true)); n.current=true;
  assert(n.PlaceFolderDrop(t,d,true) && n.writes==2);
  ++d.visible.target.ticket; assert(!n.PlaceFolderDrop(t,d,true));
  n.pinned_sidebar_.targets.clear(); assert(!n.PlaceFolderDrop(t,d,true) && n.writes==2);
}
"""
        start = native.index("bool PlaceFolderDrop(")
        _, end = PEER.braces(native, native.index(") {", start))
        fixture = fixture.replace("PLACE", native[start:end])
        PEER.BASE.LinksSettingsTests.compile_run(self, fixture)

    def test_escape_cancels_prepared_member_before_closed(self):
        preview = (WINDOWS / "WinUI/FolderPreview.h").read_text()
        sidebar = (WINDOWS / "WinUI/SidebarSpaces.h").read_text()
        manager = (WINDOWS / "WinUI/SpacesManager.h").read_text()
        source = r"""
#include <algorithm>
#include <cassert>
#include <cstddef>
#include <string>
#include <utility>
#include <vector>
namespace Windows::System { enum class VirtualKey { Escape, Enter }; }
using Windows::System::VirtualKey;
struct Args {
  VirtualKey key;
  bool handled = false;
  VirtualKey Key() const { return key; }
  void Handled(bool value) { handled = value; }
};
enum class PopoverKind { kHover, kNone };
struct Policy { bool handles_escape; };
Policy ResolvePopover(PopoverKind, PopoverKind, bool composing) { return {!composing}; }
struct Preview {
  enum class Phase { kIdle, kPreview };
  Phase phase_ = Phase::kPreview;
  struct Guard { bool expired() const { return false; } };
  Guard Weak() const { return {}; }
  Guard Binding() const { return {}; }
  struct Menu {
    Menu(std::nullptr_t) {}
    explicit operator bool() const { return false; }
    void Hide() const {}
  } menu_{nullptr};
  struct Popup {
    bool IsOpen() const { return true; }
    void IsOpen(bool value) const { assert(!value); }
  } popup_;
  struct { void Stop() {} } motion_;
  struct { void revoke() {} } closed_;
  bool closing_ = false, composing_ = false, querying_ = false, refreshing_ = false, restore_ = false;
  bool press_ = false, pending_drop_ = false, dwell_ = false;
  int serial_ = 1, owner_ = 42, session_ = 7, intent_ = 0;
  int commits = 0, cancels = 0;
  struct Api {
    Preview* context;
    int prepare_select(Preview*, int, int session, const char*) const {
      assert(session == 7);
      return 9;
    }
    void commit_select(Preview* p, int, int token) const {
      assert(token == 9);
      ++p->commits;
    }
    void cancel(Preview* p, int, int token, bool restore) const {
      assert(token == 9 && !restore);
      ++p->cancels;
    }
  } api_{this};
  static constexpr int kPinnedFolderSelectAvailable = 1;
  struct Item { std::string id; int flags; };
  struct Snapshot { std::vector<Item> rows{{"pin", 1}}; } snapshot;
  Snapshot* data_ = &snapshot;
  bool Ready() const { return !closing_ && session_; }
  void StopHover() {}
  void changed_() {}
  void Close(bool restore) { closing_ = true; restore_ = restore; }
  void Reset() {
    ++serial_;
    phase_ = Phase::kIdle;
    closing_ = false;
    session_ = intent_ = 0;
  }
  CHOOSE
  DISMISS
  ABORT
  ON_CLOSED
  void Key(Args& args, Guard life = {}) KEY_HANDLER
  void Closed(int serial, Guard weak = {}, Guard binding = {}) CLOSED_HANDLER
};
struct Sidebar {
  Preview* folder_preview_;
  SIDEBAR_ESCAPE
};
struct Manager {
  bool picker = false;
  bool PickerOpen() const { return picker; }
  bool CancelDrag() const { return false; }
  bool dialog_ = false, form_composing_ = false;
  void DismissForms() { assert(false); }
  struct Editor {
    bool presented() const { return false; }
    bool composing() const { return false; }
    void Close() {}
  };
  Editor* editor_ = nullptr;
  struct Column { bool locked, folder_bound; Sidebar* sidebar; };
  struct Entry { int id; Column* column; };
  Entry entries_[1];
  MANAGER_ESCAPE
};
int main() {
  for (int route : {0, 1, 2}) {
    Preview p;
    const auto serial = p.serial_;
    p.Choose("pin");
    assert(p.closing_ && p.intent_ == 9 && !p.commits && !p.cancels);
    Args enter{VirtualKey::Enter};
    p.Key(enter);
    assert(enter.handled && p.intent_ == 9);
    Sidebar sidebar{&p};
    if (route == 0) {
      Args escape{VirtualKey::Escape};
      p.Key(escape);
      assert(escape.handled);
    } else if (route == 1) {
      assert(sidebar.DismissFolderPreview());
    } else {
      Manager manager;
      Manager::Column column{false, true, &sidebar};
      manager.entries_[0] = {1, &column};
      manager.picker = true;
      assert(manager.DismissModal() && p.intent_ == 9 && !p.cancels);
      manager.picker = false;
      assert(manager.DismissModal());
    }
    assert(!p.intent_ && p.cancels == 1 && !p.commits);
    p.phase_ = Preview::Phase::kPreview;
    p.session_ = 7;
    p.Choose("pin");
    p.Closed(serial);
    assert(p.intent_ == 9 && !p.commits && p.cancels == 1);
    p.Closed(p.serial_);
    assert(p.commits == 1 && p.cancels == 1);
  }
}
"""
        for marker, text, signature in (
            ("CHOOSE", preview, "void Choose("),
            ("DISMISS", preview, "bool DismissPreview()"),
            ("ABORT", preview, "void Abort("),
            ("ON_CLOSED", preview, "void OnClosed()"),
            ("SIDEBAR_ESCAPE", sidebar, "bool DismissFolderPreview()"),
            ("MANAGER_ESCAPE", manager, "bool DismissModal()"),
        ):
            source = source.replace(marker, PEER.method(text, signature))
        for marker, signature in (
            ("KEY_HANDLER", "panel_.PreviewKeyDown("),
            ("CLOSED_HANDLER", "closed_ = popup_.Closed("),
        ):
            first, end = PEER.braces(preview, preview.index(signature))
            source = source.replace(marker, preview[first:end])
        PEER.BASE.LinksSettingsTests.compile_run(self, source)

    def test_folder_rename_and_icon_own_escape_and_text_shortcuts(self):
        view = (WINDOWS / "WinUI/AvenView.h").read_text()
        library = (WINDOWS / "WinUI/LibraryView.h").read_text()
        manager = (WINDOWS / "WinUI/SpacesManager.h").read_text()
        preview = (WINDOWS / "WinUI/FolderPreview.h").read_text()
        shortcuts = (WINDOWS / "WinUI/ShortcutUi.h").read_text()
        source = r"""
#include <cassert>
#include <string>
#include <string_view>
struct Field {
  int id = 0;
  bool IsLoaded() const { return true; }
};
struct FolderPreview {
  Field field;
  Field EditField() const { return field; }
};
struct Surface {
  bool opened = false, ime = false;
  const FolderPreview* editor = nullptr;
  bool open() const { return opened; }
  bool presented() const { return opened; }
  bool composing() const { return ime; }
  bool picker = false;
  bool PickerOpen() const { return picker; }
  bool SpacesPickerOpen() const { return picker; }
  bool FolderComposing() const { return ime; }
  bool renaming = false;
  bool InlineTabRenameActive() const { return renaming; }
  const FolderPreview* FolderEditor() const { return editor; }
};
struct Args {
  bool handled = false;
  void Handled(bool value) { handled = value; }
};
struct Library : Surface {
  enum class LibrarySection { kSpaces, kDownloads };
  LibrarySection section_ = LibrarySection::kSpaces;
  bool composing_ = false;
  struct Manager : Surface {
    bool form_composing_ = false;
    Surface* editor_ = nullptr;
    struct Column { bool locked, folder_bound; Surface* sidebar; };
    struct Entry { int id; Column* column; };
    Surface sidebar;
    Column column{false, true, &sidebar};
    Entry entries_[1]{{0, &column}};
    MANAGER_RENAME
    MANAGER_COMPOSING
  } spaces_manager_;
  LIBRARY_RENAME
  bool SpacesModalPresented() const { return spaces_manager_.editor_ != nullptr; }
  bool focused = true, autosave = true;
  bool SidebarEditorPresented() const { return !opened && spaces_manager_.editor_; }
  bool SpaceAutosavePresented() const { return autosave; }
  bool CanInvokeSpacesManager(int request) const { return !request && focused; }
  bool ShowingFolios() const { return false; }
  struct NativeTabs { bool composing() const { return false; } } tabs;
  struct Panel { bool composing() const { return false; } } *folios_ = nullptr;
  LIBRARY_COMPOSING
  LIBRARY_EDITOR
  void Dismiss() { opened = false; }
  void Escape() { Dismiss(); }
  void Escape(Args& args) LIBRARY_ESCAPE
};
int GetForegroundWindow() { return 1; }
bool IsWindowVisible(int) { return true; }
bool IsWindowEnabled(int) { return true; }
bool GetCapture() { return false; }
bool menu = false;
bool ShortcutMenuOpen(Field) { return menu; }
bool ShortcutHasTextFocus(Field field) { return field.id != 0; }
EDITING
struct View {
  Field root_;
  Surface spaces_, command_bar_, find_bar_, recent_tabs_, quick_view_, page_actions_, space_editor_;
  struct Capture {
    bool parked = false;
    bool CanDismiss() const { return !parked; }
  };
  Capture* developer_capture_ = nullptr;
  Library library_;
  bool application_quit_key_ = false, browser_shortcut_routing_ = true;
  bool pinned_space_editor_ = true, focused_popup = false;
  bool has_page_ = true;
  bool BrowsingSurfaceAvailable(bool, bool, bool, bool, bool, bool, bool, bool) const { return true; }
  bool FocusedSpaceEditorPopup() const { return focused_popup; }
  bool unload_prompt_presented_ = false, naming_presented_ = false, editing_presented_ = false;
  int native_ = 1, selected = 0;
  bool PerformShortcutEditing(Field field, std::string_view command) {
    assert(command == "selectAll");
    selected = field.id;
    return true;
  }
  COMPETING
  EDITOR
  CAN_ROUTE
  PERFORM_EDIT
};
namespace Windows::System { enum class VirtualKey { Escape, Enter }; }
enum class PinnedFolderEdit { kRename };
struct Rename {
  enum class Phase { kIdle, kRename };
  Phase phase_ = Phase::kRename;
  bool composing_ = false, committing_ = false;
  struct WeakHandle { bool expired() const { return false; } } weak, binding;
  WeakHandle Weak() const { return weak; }
  WeakHandle Binding() const { return binding; }
  int serial = 1, serial_ = 1;
  std::string folder_ = "Projects", restored;
  struct Name { std::string Text() { return "Draft"; } } rename_;
  void Abort(bool) { ++serial_; phase_ = Phase::kIdle; }
  void RestoreHeader(const std::string& id) { restored = id; }
  int saves = 0;
  void Save(PinnedFolderEdit, std::string, bool = true) { ++saves; }
  struct Input : Args {
    Windows::System::VirtualKey Key() { return Windows::System::VirtualKey::Escape; }
  };
  CANCEL
  void KeyDown(Input& args) RENAME_ESCAPE
  void LostFocus() RENAME_LOST
};
int main() {
  View view;
  FolderPreview rename{{11}}, icon{{12}};
  View::Capture capture;
  view.developer_capture_ = &capture;
  assert(view.HasCompetingCommandSurface() && view.CanBrowserShortcut("dismissFeature"));
  assert(!view.CanBrowserShortcut("selectAll") && !view.CanBrowserShortcut("closeTab"));
  assert(!view.CanBrowserShortcut("dismissFeature", true));
  capture.parked = true;
  assert(!view.CanBrowserShortcut("dismissFeature"));
  view.developer_capture_ = nullptr;
  assert(view.CanBrowserShortcut("dismissFeature"));
  for (auto* field : {&view.page_actions_, &view.spaces_, &view.space_editor_}) {
    field->ime = true;
    assert(!view.CanBrowserShortcut("dismissFeature"));
    field->ime = false;
  }
  view.spaces_.renaming = true;
  assert(!view.CanBrowserShortcut("dismissFeature") && !view.CanBrowserShortcut("closeTab"));
  assert(view.CanBrowserShortcut("selectAll"));
  view.spaces_.renaming = false;
  view.spaces_.editor = &rename;
  assert(!view.CanBrowserShortcut("dismissFeature") && !view.CanBrowserShortcut("newTab"));
  assert(view.PerformBrowserShortcut("selectAll") && view.selected == 11);
  view.spaces_.editor = nullptr;
  view.library_.opened = true;
  auto& manager = view.library_.spaces_manager_;
  Surface editor;
  manager.sidebar.renaming = true;
  Args row;
  view.library_.Escape(row);
  assert(!row.handled && view.library_.open() && !view.CanBrowserShortcut("dismissFeature"));
  assert(view.CanBrowserShortcut("selectAll"));
  manager.sidebar.renaming = false;
  manager.editor_ = &editor;
  view.library_.picker = true;
  assert(!view.CanBrowserShortcut("dismissFeature"));
  view.library_.picker = false;
  assert(!view.CanBrowserShortcut("newTab") && view.CanBrowserShortcut("dismissFeature"));
  assert(view.CanBrowserShortcut("closeTab") && view.CanBrowserShortcut("selectAll"));
  for (auto* field : {&editor, &manager.sidebar}) {
    field->ime = true;
    Args composing;
    view.library_.Escape(composing);
    assert(!composing.handled && view.library_.open() && !view.CanBrowserShortcut("dismissFeature"));
    field->ime = false;
  }
  assert(!view.CanBrowserShortcut("nextSpace"));  // Manager card.
  view.library_.opened = false;
  view.root_.id = 21;  // Inline Name field.
  for (auto command : {"nextSpace", "previousSpace", "space1", "space9"}) {
    assert(view.CanBrowserShortcut(command));
    assert(!view.CanBrowserShortcut(command, true));
    view.focused_popup = true;
    assert(view.CanBrowserShortcut(command, true));
    view.focused_popup = false;
  }
  view.focused_popup = true;
  for (auto command : {"newTab", "nextTab", "spaceTheme", "spaceIcon", "space0", "space10", "quit"}) {
    assert(!view.CanBrowserShortcut(command));
    assert(!view.CanBrowserShortcut(command, true));
  }
  for (auto* guard : {&menu, &view.library_.picker, &editor.ime, &view.command_bar_.opened,
                      &view.recent_tabs_.opened, &view.quick_view_.opened, &view.page_actions_.opened,
                      &view.unload_prompt_presented_, &view.application_quit_key_}) {
    *guard = true;
    assert(!view.CanBrowserShortcut("nextSpace") && !view.CanBrowserShortcut("nextSpace", true));
    *guard = false;
  }
  for (auto* guard : {&view.library_.focused, &view.library_.autosave, &view.pinned_space_editor_}) {
    *guard = false;
    assert(!view.CanBrowserShortcut("previousSpace"));
    *guard = true;
  }
  manager.editor_ = nullptr;
  assert(!view.CanBrowserShortcut("nextSpace"));  // Unrelated text field.
  assert(!view.CanBrowserShortcut("nextSpace", true));
  view.root_.id = 0;
  view.library_.opened = true;
  view.library_.spaces_manager_.editor = &icon;
  Args args;
  view.library_.Escape(args);
  assert(view.library_.open() && !args.handled && !view.CanBrowserShortcut("dismissFeature"));
  assert(view.PerformBrowserShortcut("selectAll") && view.selected == 12);
  view.editing_presented_ = true;
  assert(!view.CanBrowserShortcut("selectAll"));
  view.editing_presented_ = false;
  view.library_.spaces_manager_.editor = nullptr;
  view.library_.Escape(args);
  assert(args.handled && !view.library_.open());
  Rename field;
  Rename::Input escape;
  field.composing_ = true;
  field.KeyDown(escape);
  assert(!escape.handled && field.restored.empty());
  field.composing_ = false;
  field.KeyDown(escape);
  field.LostFocus();
  assert(escape.handled && !field.saves && field.restored == "Projects");
}
"""
        for marker, text, signature in (
            ("MANAGER_RENAME", manager, "bool InlineTabRenameActive()"),
            ("LIBRARY_RENAME", library, "bool InlineTabRenameActive()"),
            ("MANAGER_COMPOSING", manager, "bool EditorComposing()"),
            ("LIBRARY_COMPOSING", library, "bool composing()"),
            ("LIBRARY_EDITOR", library, "const FolderPreview* FolderEditor()"),
            ("EDITING", shortcuts, "inline bool IsShortcutEditing("),
            ("COMPETING", view, "bool HasCompetingCommandSurface("),
            ("EDITOR", view, "const FolderPreview* FolderEditor()"),
            ("CAN_ROUTE", view, "bool CanBrowserShortcut("),
            ("CANCEL", preview, "void CancelHeaderEdit("),
        ):
            source = source.replace(marker, PEER.method(text, signature))
        for marker, text, signature in (
            ("LIBRARY_ESCAPE", library, "escape.Invoked("),
            ("RENAME_ESCAPE", preview, "rename_.PreviewKeyDown("),
            ("RENAME_LOST", preview, "rename_.LostFocus("),
        ):
            first, end = PEER.braces(text, text.index(signature))
            source = source.replace(marker, text[first:end])
        start = view.index("bool PerformBrowserShortcut(")
        end = view.index('if (command == "newTab")', start)
        source = source.replace("PERFORM_EDIT", view[start:end] + "return false; }")
        PEER.BASE.LinksSettingsTests.compile_run(self, source)

"""Exercise the WinUI command bar's actual pointer, scroll and Enter branches with host peers."""

from __future__ import annotations

import subprocess
import tempfile
from pathlib import Path

from platforms.windows.Tests.application_quit_test import body

ROOT = Path(__file__).resolve().parents[3]


def main() -> None:
    source = (ROOT / "platforms/windows/WinUI/CommandBar.h").read_text()
    start = source.index("    if (rendered_query_ != query)", source.index("  void RenderRows("))
    scroll = source[start : source.index("    rendered_query_ = query;", start) + len("    rendered_query_ = query;")]
    enter = source[source.index("        case VirtualKey::Enter:") : source.index("        case VirtualKey::Up:")]
    pointer = body(source, "  bool MousePositionChanged(")
    native = ROOT / "platforms/windows/chromium"
    tab_pages = (native / "pinned_private_tab_pages.h").read_text()
    presentation = (native / "native_command_presentation.h").read_text()
    desktop = (ROOT / "platforms/desktop/chromium/desktop.cc").read_text()
    press = source.index("          const auto modifiers = args.KeyModifiers();")
    fragments = {
        "ROW_MODIFIERS": source[press : source.index("          row->press =", press)],
        "RELEASE_INFO": body(source, "  struct AltRelease {") + ";",
        "SCROLL": scroll,
        "ENTER": enter,
        "POINTER": pointer,
        "SELECT_DEFAULT": body(desktop, "  void SelectAvailableDefault("),
        "PROJECT_SEARCH": body(desktop, "bool Desktop::SwiftWorkspace::ProjectNativeSearch(").replace(
            "Desktop::SwiftWorkspace::", ""
        ),
        "HAS_TARGET": body(presentation, "  static bool HasEnabledTarget("),
        "SPLIT_MODIFIER": body(source, "  bool SplitModifier()"),
        "CLICK_ROW": body(source, "    control->button.Click(") + ");",
        "NAVIGATION_ROW": body(desktop, "struct NavigationSelection {") + ";",
        "PREPARE_COMMAND": body(tab_pages, "  bool PrepareCommandSplit("),
        "COMMIT_COMMAND": body(tab_pages, "  bool CommitCommandSplit("),
        "CANCEL_COMMAND": body(tab_pages, "  void CancelCommand()"),
        "CANCEL_GESTURE": body(tab_pages, "  void CancelSplit()"),
        "COMMIT_SPLIT": body(tab_pages, "inline bool PinnedPrivateTabPages::CommitSplit("),
    }
    harness = r"""
#include <algorithm>
#include <cassert>
#include <cstdint>
#include <utility>
#include <vector>
#include <optional>
#include <string>
namespace base {
using Uuid = int;
std::u16string UTF8ToUTF16(const std::string& s) { return {s.begin(), s.end()}; }
}
enum { AVEN_COMMAND_OPEN_TAB, AVEN_COMMAND_NAVIGATION };
NAVIGATION_ROW
enum class CommandRowType { kOpenTab, kNavigation };
struct CommandRow { bool selected, enabled; CommandRowType type; };
struct Window {
  int cursor = 0;
  void Move(int offset) { cursor += offset; }
  SELECT_DEFAULT
  HAS_TARGET
};
namespace search {
enum { AVEN_NATIVE_SEARCH_LOADING, AVEN_NATIVE_SEARCH_READY, AVEN_NATIVE_SEARCH_UNAVAILABLE,
       AVEN_COMMAND_SUGGESTION };
constexpr auto AVEN_COMMAND_NATIVE_SEARCH_ID = "native-search";
struct Command {
  bool frequent = true;
  std::string term;
};
using AvenCoreCommandBarHandle = Command*;
struct NativeSearchState {
  bool loaded = true, available = true, suggestions = true;
  uint64_t revision = 7;
  NativeSearchState Read() const { return *this; }
  auto Resolve(uint64_t epoch, const std::vector<std::string>& terms) {
    assert(epoch == revision);
    return std::optional(terms);
  }
};
struct Adapter {
  void visit_(Command* command, void* sink, auto row) const {
    command->frequent = false;
    if (!command->term.empty())
      row(sink, AVEN_COMMAND_NAVIGATION, AVEN_COMMAND_NATIVE_SEARCH_ID, command->term.c_str(),
          "", "", 1, 1);
  }
  bool set_native_search_(Command* command, const char*, const char*, const char* const* terms,
                          const char* const*, int count, int state, bool, uint64_t) const {
    if (state == AVEN_NATIVE_SEARCH_READY && !command->term.empty())
      return count == 1 && terms[0] == command->term;
    return count == 0;
  }
  PROJECT_SEARCH
};
void VerifyProjection() {
  NativeSearchState state;
  Adapter adapter;
  std::optional<uint64_t> epoch;
  Command command;
  const auto project = [&] {
    return adapter.ProjectNativeSearch(&command, command.term, "profile", state, epoch);
  };
  assert(project() && epoch == state.revision);
  command.frequent = true;
  assert(project() && command.frequent);
  command.term = "coffee";
  assert(project() && !command.frequent);
}
}  // namespace search
struct PrivateSplitRequest {
  static constexpr int kCloseGroup = 15;
  static constexpr int kDuplicatePane = 16;
  static constexpr int kClosePane = 17;
  int selected, revision, operation = 0;
  std::vector<int> order = {};
  int target = 0;
  bool sizing = false;
};
struct PinnedPrivateTabPages {
  struct Intent { uint64_t serial; PrivateSplitRequest request; std::vector<int> pages; };
  std::optional<Intent> split_intent_, split_origin_, command_split_;
  std::optional<int> selected_ = 1;
  struct Close { std::optional<PrivateSplitRequest> split_close; };
  std::optional<Close> close_;
  bool DuplicateSplitPane(Intent&) { assert(false); return false; }
  bool BeginClose(bool whole, const std::vector<int>& ids) {
    assert(!whole && (ids == std::vector<int>{2, 3, 4, 5}));
    close_.emplace();
    return true;
  }
  int document = 1, command_epoch_ = 0, key_ = 1;
  bool projection_failed_ = false;
  struct { bool GetWeakPtr() { return true; } } weak_;
  struct {
    struct {
      int revision = 7, commits = 0;
      bool Run(PrivateSplitRequest& request, bool commit) {
        if (!commit) { request.revision = revision; return true; }
        if (request.revision != revision) return false;
        ++commits;
        return true;
      }
    } split;
    struct { void Run(int) { assert(false); } } changed;
  } callbacks_;
  bool PrepareSplitIntent(PrivateSplitRequest request, bool from_command) {
    assert(from_command);
    split_intent_ = Intent{42, request, {document}};
    return true;
  }
  bool popup = false;
  bool CanInteract() { return !popup; }
  bool CanInteractWithCommand() { return true; }
  bool CloseTargetMatches(int original) { return document == original; }
  bool MaterializeSplitRows() { return true; }
  bool RefreshSelection() { return true; }
  bool CommitSplit(uint64_t ticket);
  PREPARE_COMMAND
  COMMIT_COMMAND
  CANCEL_COMMAND
  CANCEL_GESTURE
};
COMMIT_SPLIT
void VerifySubmission() {
  for (bool sizing : {false, true}) {
    PinnedPrivateTabPages tabs;
    tabs.popup = true;
    PrivateSplitRequest request{1, 7};
    request.sizing = sizing;
    tabs.split_intent_ = PinnedPrivateTabPages::Intent{42, request, {1}};
    assert(tabs.CommitSplit(42) == sizing);
    assert(tabs.callbacks_.split.commits == (sizing ? 1 : 0));
  }
  NavigationSelection navigation;
  navigation.Visit(&navigation, AVEN_COMMAND_OPEN_TAB, "", "", "", "Switch", 1, 1);
  navigation.Visit(&navigation, AVEN_COMMAND_NAVIGATION, "", "", "", "Search", 0, 1);
  assert(navigation.index == 1 && navigation.label == u"Search");
  Window child;
  std::vector<CommandRow> rows{{true, false, CommandRowType::kOpenTab},
                               {false, true, CommandRowType::kNavigation}};
  assert(!Window::HasEnabledTarget({}, 0, false) && !Window::HasEnabledTarget(rows, 0, false));
  child.SelectAvailableDefault(rows);
  assert(child.cursor == 1 && !rows[0].selected && rows[1].selected);
  assert(Window::HasEnabledTarget(rows, 0, false));
  assert(!Window::HasEnabledTarget(rows, 0, true));
  assert(Window::HasEnabledTarget(rows, 1, true));
  assert(!Window::HasEnabledTarget(rows, 2, true));
  rows[0].enabled = true;
  rows[1].enabled = false;
  assert(Window::HasEnabledTarget(rows, 0, true));
  assert(!Window::HasEnabledTarget(rows, 1, true));
  for (int change = 0; change < 4; ++change) {
    PinnedPrivateTabPages tabs;
    assert(tabs.PrepareCommandSplit({1, 7}));
    tabs.CancelSplit();  // A key-up cancels a gesture while the overlay closes.
    if (change == 1) ++tabs.document;
    if (change == 2) ++tabs.callbacks_.split.revision;
    if (change == 3) tabs.CancelCommand();
    assert(tabs.CommitCommandSplit() == (change == 0));
    assert(!tabs.CommitCommandSplit());
    assert(tabs.callbacks_.split.commits == (change == 0));
  }
  for (int change = 0; change < 4; ++change) {
    PinnedPrivateTabPages tabs;
    tabs.split_intent_ = PinnedPrivateTabPages::Intent{
        22, {1, 7, PrivateSplitRequest::kCloseGroup, {2, 3, 4, 5}}, {1}};
    if (change == 1) ++tabs.document;
    if (change == 2) ++tabs.callbacks_.split.revision;
    if (change == 3) tabs.selected_ = 3;
    assert(tabs.CommitSplit(22) == (change == 0));
    assert(!tabs.CommitSplit(22) && !tabs.callbacks_.split.commits);
    assert(tabs.close_.has_value() == (change == 0));
    if (tabs.close_) assert(tabs.close_->split_close->order.size() == 4);
  }
}
struct Point { int X, Y; };
struct Cursor { int x, y; };
namespace Microsoft::UI::Xaml::Input { using PointerRoutedEventArgs = Point; }
enum class VirtualKey { Enter };
enum class VirtualKeyModifiers { None, Menu, Control };
struct Sample {
  VirtualKeyModifiers modifiers;
  uint64_t stamp;
  VirtualKeyModifiers KeyModifiers() const { return modifiers; }
  Sample GetCurrentPoint(void*) const { return *this; }
  uint64_t Timestamp() const { return stamp; }
};
enum { VK_MENU, VK_CONTROL, VK_SHIFT, VK_LWIN, VK_RWIN };
struct Key {
  bool WasKeyDown;
  Key KeyStatus() const { return *this; }
};
struct BringIntoViewOptions {
  bool animate = true;
  void AnimationDesired(bool value) { animate = value; }
};
struct Row {
  struct Button {
    int reveals = 0;
    void StartBringIntoView(BringIntoViewOptions options) {
      assert(!options.animate);
      ++reveals;
    }
  } button;
};
struct Bar {
  struct Scroll {
    int offset = 20;
    void ChangeView(void*, double y, void*, bool immediate) {
      assert(immediate && y == 0);
      offset = 0;
    }
  } ranked_scroll_;
  std::optional<std::string> rendered_query_;
  std::optional<Point> mouse_position_;
  std::optional<Cursor> opening_mouse_position_ = Cursor{10, 10};
  std::optional<Cursor> ReadMousePosition() { return Cursor{10, 10}; }
  std::optional<Point> ReadMouseEventPosition(Point point) { return point; }
  POINTER
  void Render(std::string query, Row* selected, bool reveal_selection) {
    SCROLL
  }
  bool alt = false;
  int extra_modifier = -1;
  struct Control {
    struct Button {
      template <class F> void Click(F click) { click(0, 0); }
    } button;
    struct Press { int generation, binding, ticket, index; bool split; };
    Press* press = nullptr;
    int generation = 1, binding = 2, index = 3, query = 42, ticket = 55;
  };
  struct Lifetime { bool expired() const { return false; } };
  struct Weak {
    Control* control;
    Control* lock() const { return control; }
  };
  bool current_row = true;
  bool CurrentRow(Control*) { return current_row; }
  void Click(Control::Press* press = nullptr) {
    Control row;
    row.press = press;
    auto* control = &row;
    Weak weak{control};
    Lifetime lifetime;
    CLICK_ROW
  }
  SPLIT_MODIFIER
  using LONG = int;
  RELEASE_INFO
  bool alt_down_ = false;
  std::optional<AltRelease> released_alt_;
  int GetMessageTime() const { return 100; }
  bool PointerSplit(Sample args) {
    ROW_MODIFIERS
    return split;
  }
  struct { bool split_state = true; } presentation_callbacks_;
  int GetKeyState(int key) const {
    return (alt && key == VK_MENU) || key == extra_modifier ? 0x8000 : 0;
  }
  int opens = 0, splits = 0;
  void Submit(int index, bool provider_only, int query, int ticket, bool split) {
    assert(!provider_only);
    if (ticket) assert(index == 3 && query == 42 && ticket == 55);
    if (split && presentation_callbacks_.split_state) ++splits;
    if (!split) ++opens;
  }
  void Press(Key args) {
    switch (VirtualKey::Enter) {
      ENTER
    }
  }
};
int main() {
  search::VerifyProjection();
  Bar bar;
  Row first, partial;
  bar.Render("fast", &first, false);
  assert(bar.ranked_scroll_.offset == 0);
  bar.ranked_scroll_.offset = 37;
  assert(!bar.MousePositionChanged({10, 10}));
  assert(bar.MousePositionChanged({11, 10}));
  bar.Render("fast", &partial, false);
  assert(!bar.MousePositionChanged({11, 10}));
  bar.Render("fast", &first, false);
  assert(bar.ranked_scroll_.offset == 37 && !partial.button.reveals && !first.button.reveals);
  bar.Render("fast", &partial, true);
  assert(partial.button.reveals == 1);
  bar.Render("fastmail.com", nullptr, false);
  assert(bar.ranked_scroll_.offset == 0);
  for (bool split : {false, true}) {
    bar.alt = split;
    bar.Press({false});
    bar.Press({true});
  }
  bar.Click();
  assert(bar.opens == 1 && bar.splits == 2);
  bar.current_row = false;
  bar.Click();
  bar.current_row = true;
  for (int key : {VK_CONTROL, VK_SHIFT, VK_LWIN, VK_RWIN}) {
    bar.extra_modifier = key;
    bar.Click();
    bar.Press({false});
  }
  bar.extra_modifier = -1;
  bar.alt = false;
  bar.Click();
  bar.alt = true;
  bar.presentation_callbacks_.split_state = false;
  bar.Click();
  bar.Press({false});
  assert(bar.opens == 10 && bar.splits == 2);
  bar.presentation_callbacks_.split_state = true;
  bar.alt = false;
  decltype(bar)::Control::Press press{1, 2, 55, 3, true};
  bar.Click(&press);
  assert(bar.splits == 3);
  for (int* field : {&press.generation, &press.binding, &press.ticket, &press.index}) {
    ++*field;
    bar.Click(&press);
    --*field;
  }
  assert(bar.opens == 10 && bar.splits == 3);
  using Mods = VirtualKeyModifiers;
  bar.released_alt_ = Bar::AltRelease{99, 200};
  assert(bar.PointerSplit({Mods::None, 199}));
  assert(!bar.PointerSplit({Mods::None, 199}));
  bar.released_alt_ = Bar::AltRelease{99, 200};
  assert(!bar.PointerSplit({Mods::None, 201}));
  bar.released_alt_ = Bar::AltRelease{100, 200};
  assert(bar.PointerSplit({Mods::None, 201}));
  bar.released_alt_ = Bar::AltRelease{100, 200};
  assert(!bar.PointerSplit({Mods::Control, 199}));
  assert(bar.PointerSplit({Mods::Menu, 201}));
  VerifySubmission();
}
"""
    with tempfile.TemporaryDirectory(prefix="aven-command-") as directory:
        cpp = Path(directory) / "selection.cpp"
        binary = cpp.with_suffix("")
        for name, fragment in fragments.items():
            harness = harness.replace(name, fragment)
        cpp.write_text(harness)
        subprocess.run(
            ["clang++", "-std=c++20", "-Wall", "-Wextra", "-Werror", str(cpp), "-o", str(binary)], check=True
        )
        subprocess.run([str(binary)], check=True)


if __name__ == "__main__":
    main()

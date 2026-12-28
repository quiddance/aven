"""QUI-346 host checks for page geometry and retiring an empty draft without a lookup."""

import unittest
from pathlib import Path

import links_settings_test

WINDOWS = Path(__file__).resolve().parents[1]


class EmptySearchTests(unittest.TestCase):
    def test_page_and_window_placement(self):
        links_settings_test.LinksSettingsTests.compile_run(
            self,
            r"""
#include "platforms/windows/WinUI/EmptySearch.h"
#include <cassert>
using namespace aven::winui;

int main() {
  assert(EmptySearchBlank(L""));
  assert(EmptySearchBlank(L" \t\r\n\u0085\u00a0\u1680\u2003\u2028\u202f\u205f\u3000"));
  assert(!EmptySearchBlank(L"\u3000x\t"));
  for (double side : {0., 216., 320., 460.}) {
    for (double width : {560., 568., 920., 1220.}) {
      for (double height : {520., 720., 1080.}) {
        const auto left = EmptySearchLayout::Page(width, height, side, 0, 40);
        const auto right = EmptySearchLayout::Page(width, height, 0, side, 40);
        assert(left.x - right.x == side && left.y == right.y);
        assert(left.width == right.width && left.width <= 520);
        assert(right.x >= 16 && left.x + left.width <= width - 16);
        assert((left.x + left.width / 2) == (width + side) / 2);
        assert(left.y + left.kHeight / 2 == 40 + (height - 40) * 0.43);
        assert(left.anchored() == (width - side >= 352));
        using namespace aven::desktop::appearance;
        const double top = left.anchored() ? left.y + left.kHeight
                                           : CommandBarTopInset(height) + kCommandBarInputHeight;
        assert(left.ResultsHeight(height, 70) <= 384);
        assert(top + left.ResultsHeight(height, 70) <= height - 16);
        assert(left.ResultsHeight(height, 1) == CommandBarResultsHeight(height, 1));
      }
    }
  }
  for (const auto width : {0., 84., 136., 272., 850.}) {
    const auto field = EmptySearchLayout::Page(width, 520, 0, 0, 40);
    assert(field.width >= 0);
    assert(std::wstring_view(field.label()) ==
           (width < 152 ? L"" : width < 272 ? L"Search" : L"Search or enter a URL"));
  }
}
""",
        )

    def test_clearing_cancels_pending_work_with_no_replacement_request(self):
        native = (WINDOWS / "chromium/window.cc").read_text()
        desktop = (WINDOWS.parent / "desktop/chromium/desktop.cc").read_text()
        reset = links_settings_test.method(desktop, "  void ResetEmptySearch(")
        rows = links_settings_test.method(native, "  void GetCommandRows(")
        fixture = r"""
#include <cassert>
#include <optional>
#include <string>
#include <vector>

namespace base {
std::wstring UTF16ToWide(const std::wstring& value) { return value; }
}
enum class CommandRowKind { kHistory };
struct CommandRowDisplay {
  CommandRowKind kind;
  const wchar_t *title, *detail, *action;
  bool selected, enabled;
};
using CommandResults = void (*)(void*, const CommandRowDisplay*, size_t, const wchar_t*);
struct Owner {
  static constexpr int kPauseEmptySearch = 1;
  struct {
    bool pending = true;
    bool IsRunning() const { return pending; }
    void Stop() { pending = false; }
  } debounce_;
  struct {
    bool pending = true;
    bool HasTrackedTasks() const { return pending; }
    void TryCancelAll() { pending = false; }
  } tasks_;
  bool resume_history_ = false;
  bool suggestions_attempted_ = true, suggestion_loader_ = true;
  void CancelSuggestions() { suggestion_loader_ = false; }
  std::string query_ = "discard me";
  struct Workspace {
    std::string query = "discard me";
    std::wstring provider = L"Test site";
    int selected = 1;
    void set_query_(int, const char* draft) {
      if (query != draft) selected = 0;
      query = draft;
    }
    void clear_provider_(int) { provider.clear(); }
  } workspace;
  Workspace* workspace_ = &workspace;
  struct { int get() { return 1; } } command_;
  RESET

  bool command_open_ = true, ranked_command_open_ = true, new_tab_ = true;
  std::optional<std::wstring> last_command_query_ = L"discard me";
  struct { int ticket = 7; void Clear() { ticket = 0; } } command_presentation_;
  unsigned icons = 1, lookups = 0;
  void RetireCommandIcons() { icons = 0; }
  std::wstring CommandProvider() { return workspace.provider; }
  bool PrepareCommandRows(const wchar_t* text, int, bool) {
    if (!text) return false;
    ++lookups;
    return true;
  }
  struct Row { int type; std::wstring title, detail, action; bool selected, enabled; };
  CommandRowKind WinUICommandRowKind(int) { return CommandRowKind::kHistory; }
  std::vector<Row> CommandRows() { return {}; }
  bool CommandHistoryUnavailable() { return false; }
  ROWS
};

int main() {
  auto accept = [](void* sink, const CommandRowDisplay*, size_t count, const wchar_t* provider) {
    assert(!count);
    *static_cast<std::wstring*>(sink) = provider;
  };
  for (const bool clear : {false, true}) {
    Owner live;
    std::wstring name = L"stale";
    live.GetCommandRows(nullptr, 0, clear, &name, accept);
    assert(name == (clear ? L"" : L"Test site"));
    assert(!live.lookups && !live.icons && !live.command_presentation_.ticket);
    assert(!live.last_command_query_ && live.query_.empty() && live.workspace.query.empty());
    assert(!live.debounce_.pending && !live.tasks_.pending);
    assert(!live.suggestion_loader_ && !live.suggestions_attempted_);
    live.GetCommandRows(L"", 0, false, &name, accept);
    assert(live.lookups == 1);
  }
  for (const bool pending : {false, true}) {
    Owner live;
    std::wstring name;
    live.debounce_.pending = false;
    live.tasks_.pending = live.suggestion_loader_ = pending;
    live.GetCommandRows(nullptr, Owner::kPauseEmptySearch, false, &name, accept);
    assert(live.workspace.selected == 1 && live.last_command_query_ == L"discard me");
    assert(live.query_ == live.workspace.query && live.workspace.query == "discard me");
    assert(!live.lookups && !live.command_presentation_.ticket && !live.icons);
    assert(!live.tasks_.pending && !live.suggestion_loader_ && live.resume_history_ == pending);
    assert(live.suggestions_attempted_ == !pending && name == L"Test site");
    live.GetCommandRows(nullptr, 0, false, &name, accept);
    assert(!live.workspace.selected && !live.last_command_query_ && !live.resume_history_);
    assert(live.query_.empty() && live.workspace.query.empty() && !live.lookups);
  }
  for (int inactive = 0; inactive < 3; ++inactive) {
    Owner other;
    if (inactive == 0) other.command_open_ = false;
    if (inactive == 1) other.ranked_command_open_ = false;
    if (inactive == 2) other.new_tab_ = false;
    std::wstring name = L"stale";
    other.GetCommandRows(nullptr, 0, true, &name, accept);
    assert(!other.lookups && other.icons && other.command_presentation_.ticket);
    assert(other.query_ == "discard me" && other.workspace.provider == L"Test site");
  }
}
"""
        links_settings_test.LinksSettingsTests.compile_run(self, fixture.replace("RESET", reset).replace("ROWS", rows))

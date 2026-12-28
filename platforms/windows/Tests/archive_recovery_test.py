"""Run the Windows archive decision and age label with disposable C++ peers."""

import unittest
from pathlib import Path

from platforms.windows.Tests import links_settings_test

WINDOWS = Path(__file__).resolve().parents[1]


class ArchiveRecoveryTests(unittest.TestCase):
    def test_relative_age_labels(self):
        links_settings_test.LinksSettingsTests.compile_run(
            self,
            r"""
#include <cassert>
#include <limits>
#include "platforms/windows/WinUI/RelativeAge.h"
int main() {
  using aven::winui::RelativeAge;
  double now = std::chrono::duration<double>(
      std::chrono::system_clock::now().time_since_epoch()).count();
  assert(RelativeAge(now - 7) == L"Just now");
  assert(RelativeAge(now - 80) == L"1 minute ago");
  assert(RelativeAge(now - 7500) == L"2 hours ago");
  assert(RelativeAge(now - 86401) == L"1 day ago");
  assert(RelativeAge(now - 86400 * 32) == L"1 month ago");
  assert(RelativeAge(now - 86400 * 731) == L"2 years ago");
  assert(RelativeAge(now + 86400 * 4 + 90) == L"In 4 days");
  assert(RelativeAge(-1).empty());
  assert(RelativeAge(std::numeric_limits<double>::quiet_NaN()).empty());
}
""",
        )

    def test_confirmation_covers_only_current_archive_and_regular_owner(self):
        native = (WINDOWS / "chromium/shortcut_native.h").read_text()
        start = native.index("void CancelArchiveDecision()")
        methods = native[start : native.index("void FinishPasteAsNewTab(", start)]
        source = (WINDOWS / "chromium/window.cc").read_text()
        methods += links_settings_test.method(source, "void RevokePinnedArchiveRestore(")
        methods += links_settings_test.method(source, "void RunPinnedArchive(")
        links_settings_test.LinksSettingsTests.compile_run(self, PEERS.replace("ARCHIVE_METHODS", methods) + CHECKS)


PEERS = r"""
#include <algorithm>
#include <cassert>
#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <set>
#include <utility>
#include <string>
#include <vector>
namespace base {
std::string WideToUTF8(std::wstring text) { return {text.begin(), text.end()}; }
std::wstring UTF16ToWide(std::u16string text) { return {text.begin(), text.end()}; }
struct Predicate {
  std::function<bool()> predicate;
  bool Run() { return predicate(); }
};
template<class... T> Predicate BindRepeating(T... args) { return {std::bind_front(args...)}; }
template<class... T> auto BindOnce(T... args) { return std::bind_front(args...); }
template<class T> struct WeakPtr {
  T* value;
  T* get() const { return value && value->live ? value : nullptr; }
  T* operator->() const { return get(); }
  explicit operator bool() const { return get(); }
};
}
using ShortcutRouteKey = int;
constexpr auto AVEN_SPACES_CLEAR_ARCHIVE = 22;
enum class ArchiveAction { kOpen, kClose, kSearch, kRestore };
enum class LibrarySection { kArchive, kDownloads, kFolios };
enum class PromptKind { kDestructive };
enum class PinnedToastSymbol { kPage };
struct PinnedArchiveRow {
  std::string id, profile;
  double closed = 10;
  std::string title{"title"}, host{"example.test"};
  bool enabled = true;
};
struct Panel {
  LibrarySection section = LibrarySection::kArchive;
  uint64_t restore = 0;
  std::string query = "search";
  std::vector<PinnedArchiveRow> archives{{"A", "Personal"}};
  uint64_t generation = 4;
  bool archive_dirty = false;
  std::wstring archive_status = L"old error";
};
struct WindowsWindow {
  bool live = true, can_start = true;
  bool quit = false, closing = false, profile_access = true;
  uintptr_t archive_confirmation_ = 0;
  struct Tools {
    void* cancelled = nullptr;
    void cancel(void* token) { cancelled = token; }
  } tools;
  Tools* archive_tools_ = &tools;
  bool IsWorkspaceProfileAccessible(std::string profile) const { return profile_access || profile != "Work"; }
  bool command_open_ = false, pinned_recent_ = false, restoring = false;
  bool access = true, can_save = true, can_read = true, can_show = true;
  struct Spaces { bool open = false, busy = false; } native_spaces_;
  struct Web { int id() const { return 0; } } web_prompt_;
  struct SidebarState { std::string space_id = "source"; } sidebar;
  SidebarState Sidebar() const { return sidebar; }
  std::optional<Panel> pinned_library_;
  std::vector<PinnedArchiveRow> rows{{"A","Personal"},{"B","Work"}};
  struct Factory {
    WindowsWindow* owner;
    base::WeakPtr<WindowsWindow> GetWeakPtr() const { return {owner}; }
  } weak_factory_{this};
  int host_ = 5, route = 7, revision = 1;
  static inline int foreground = 5;
  int prompts = 0, saved = 0, warnings = 0, toasts = 0, updates = 0;
  std::vector<base::WeakPtr<WindowsWindow>> owners{{this}};
  bool ApplicationQuitPending() const { return quit; }
  bool WindowClosePending() const { return closing; }
  bool RegularRestoreBusy() const { return restoring; }
  bool CanUsePinnedLibrary() const { return can_start; }
  bool PinnedLibraryCurrent() const { return can_start && pinned_library_.has_value(); }
  uint64_t pinned_library_serial_ = 0;
  int interruption = 0, restores = 0;
  void OpenPinnedLibrary(LibrarySection) { pinned_library_.emplace(); }
  void ClosePinnedLibrary(bool) { pinned_library_.reset(); }
  WindowsWindow* active() { return this; }
  void Focus() {}
  void ShowPinnedArchive(const wchar_t* = L"") {
    if (interruption == 1) ClosePinnedLibrary(false);
    if (interruption == 2) live = false;
    if (interruption == 3) pinned_library_->restore = 0;
    if (interruption == 4) can_start = false;
  }
  void RestorePinnedArchive(std::string id, base::Predicate current, auto) {
    assert(id == "A" && current.Run()); ++restores;
  }
  static int GetForegroundWindow() { return foreground; }
  bool IsWorkspaceSpaceAccessible(const std::string&) const { return access; }
  std::optional<int> CurrentShortcutRoute() const {
    return foreground == host_ ? std::optional(route) : std::nullopt;
  }
  int RegularApplicationQuitSource() const { return route; }
  bool RunBrowserShortcut(int key, std::string command) {
    return command == "clearArchive" && ConfirmClearArchive(key);
  }
  std::optional<std::vector<PinnedArchiveRow>> PinnedArchiveRows(std::string query) {
    assert(query.empty());
    return can_read ? std::optional(rows) : std::nullopt;
  }
  static void* FindPresentation(void* opaque) { return opaque; }
  static WindowsWindow* PresentationWindow(void* value) { return static_cast<WindowsWindow*>(value); }
  std::optional<int> ReadSpacesManager() { return revision; }
  void ShowRegularWindowWarning(std::u16string, std::u16string error) {
    assert(!error.empty()); ++warnings;
  }
  std::pair<std::string, std::u16string> ApplySpacesManager(
      int expected, int operation, std::string space,
      std::string row, std::string target, std::u16string text) {
    assert(expected == revision && operation == 22 && space == "source" && row.empty() &&
           target.empty() && text.empty());
    if (!can_save) return {{}, u"save failed"};
    ++saved; rows.clear(); return {space, {}};
  }
  auto RegularWindowOwners() const { return owners; }
  void UpdatePinnedLibrary() {
    assert(pinned_library_->archive_dirty && !pinned_library_->restore);
    if (interruption == 4) assert(pinned_library_->archive_status.starts_with(L"Restore cancelled"));
    else assert(pinned_library_->archive_status.empty());
    ++updates;
  }
  void* PresentationContext() { return this; }
  struct Toast {
    explicit operator bool() const { return true; }
    void operator()(int, void* owner, const wchar_t*, PinnedToastSymbol) const {
      ++static_cast<WindowsWindow*>(owner)->toasts;
    }
  } show_pinned_toast_;
  using Reply = void (*)(void*,bool,const wchar_t*,size_t,bool);
  struct Prompt {
    WindowsWindow* owner;
    void* token = nullptr;
    Reply reply = nullptr;
    explicit operator bool() const { return true; }
    bool operator()(int key, PromptKind kind, const wchar_t* title, const wchar_t* message,
                    size_t count, const wchar_t*, const wchar_t*, size_t,
                    const wchar_t* accept, const wchar_t* cancel, bool offer, void* ctx, Reply cb) {
      assert(key == owner->route && kind == PromptKind::kDestructive && !offer);
      assert(std::wstring(title) == L"Clear archived tabs?");
      assert(std::wstring(message, count).find(L"2 archived tabs") != std::wstring::npos);
      assert(std::wstring(message, count).find(L"all unlocked profiles") != std::wstring::npos);
      assert(std::wstring(accept) == L"Clear Archive" && std::wstring(cancel) == L"Cancel");
      if (!owner->can_show) return false;
      ++owner->prompts; token = ctx; reply = cb; return true;
    }
    void resolve(bool approve) { assert(token); auto t = token; token = nullptr; reply(t,approve,L"",0,false); }
  } show_prompt_{this};

  ARCHIVE_METHODS
};
"""

CHECKS = r"""
int main() {
  using W = WindowsWindow;
  assert(!W::ClearArchiveMenu(nullptr, true));
  for (int interruption = 0; interruption <= 4; ++interruption) {
    W w;
    w.pinned_library_.emplace();
    w.pinned_library_->archive_status.clear();
    w.RunPinnedArchive(ArchiveAction::kSearch, L"query");
    assert(w.pinned_library_->query == "query");
    w.interruption = interruption;
    w.RunPinnedArchive(ArchiveAction::kRestore, L"A");
    assert(w.restores == (interruption == 0));
    if (interruption == 4) {
      assert(!w.pinned_library_->restore && w.pinned_library_->archive_dirty);
      w.can_start = true;
      w.UpdatePinnedLibrary();
      assert(w.updates == 1 && W::ClearArchiveMenu(&w, false));
      w.interruption = 0;
      w.RunPinnedArchive(ArchiveAction::kRestore, L"A");
      assert(w.restores == 1);
    }
  }
  {
    W w;
    assert(W::ClearArchiveMenu(&w, false) && !w.prompts && !w.saved);
    assert(!w.ConfirmClearArchive(12));
    w.can_show = false;
    assert(!W::ClearArchiveMenu(&w, true) && !w.archive_confirmation_);
    w.can_show = true;
    assert(W::ClearArchiveMenu(&w, true));
    assert(!W::ClearArchiveMenu(&w, true) && w.prompts == 1);
    w.show_prompt_.resolve(false);
    assert(!w.archive_confirmation_ && !w.saved && w.rows.size() == 2);
    assert(W::ClearArchiveMenu(&w, true));
    ++w.revision;  // A page updated, the archive did not.
    w.show_prompt_.resolve(true);
    assert(w.saved == 1 && w.toasts == 1 && w.rows.empty());
    assert(!W::ClearArchiveMenu(&w, false) && !W::ClearArchiveMenu(&w, true));
  }
  {
    W w, other;
    w.owners.push_back({&other});
    w.pinned_library_.emplace(); other.pinned_library_.emplace();
    other.pinned_library_->restore = 3;
    assert(W::ClearArchiveMenu(&w, true));
    w.show_prompt_.resolve(true);
    assert(w.saved == 1 && w.updates == 1 && other.updates == 1 && !w.toasts);
  }
  {
    W w;
    w.access = false;
    assert(!W::ClearArchiveMenu(&w, false) && !W::ClearArchiveMenu(&w, true));
    w.access = true; w.profile_access = false;
    assert(!W::ClearArchiveMenu(&w, false) && !W::ClearArchiveMenu(&w, true));
    w.profile_access = true;
    assert(W::ClearArchiveMenu(&w, true));
    auto original = w.show_prompt_;
    w.CancelArchiveDecision();
    assert(w.tools.cancelled == original.token && !w.archive_confirmation_);
    assert(W::ClearArchiveMenu(&w, true));
    original.resolve(true);
    assert(!w.saved && w.archive_confirmation_);
    w.show_prompt_.resolve(true);
    assert(w.saved == 1);
  }
  for (int i = 0; i < 21; ++i) {
    W w;
    W::foreground = w.host_;
    w.pinned_library_.emplace();
    assert(W::ClearArchiveMenu(&w, true));
    switch (i) {
      case 0: w.quit = true; break;
      case 1: w.closing = true; break;
      case 2: w.command_open_ = true; break;
      case 3: w.native_spaces_.open = true; break;
      case 4: w.pinned_library_->restore = 1; break;
      case 5: w.pinned_library_->section = LibrarySection::kDownloads; break;
      case 6: ++w.pinned_library_->generation; break;
      case 7: w.pinned_library_.reset(); break;
      case 8: w.sidebar.space_id = "other"; break;
      case 9: w.foreground = 77; break;
      case 10: w.route = 9; break;
      case 11: w.live = false; break;
      case 12: w.rows[0].profile = "changed"; break;
      case 13: w.rows[0].id = "replacement"; break;
      case 14: w.rows.pop_back(); break;
      case 15: w.rows.push_back({"C", "Work"}); break;
      case 16: w.can_read = false; break;
      case 17: ++w.rows[0].closed; break;
      case 18: w.can_save = false; break;
      case 19: w.profile_access = false; break;
      case 20: w.access = false; break;
    }
    w.show_prompt_.resolve(true);
    assert(!w.saved && !w.updates && !w.toasts);
    if (i >= 12 && i < 20) assert(w.warnings == 1);
  }
}
"""

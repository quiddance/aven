"""Exercise Space command routing through the manager's existing ticketed edit path."""

import unittest
from pathlib import Path

import links_settings_test as peers

WINUI = Path(__file__).resolve().parents[1] / "WinUI"


class SpaceShortcutEditorTests(unittest.TestCase):
    def test_shortcuts_use_the_bound_manager_and_never_fall_through_on_refusal(self):
        view = (WINUI / "AvenView.h").read_text()
        manager = (WINUI / "SpacesManager.h").read_text()
        library = (WINUI / "LibraryView.h").read_text()
        start = view.index('    if (command == "renameSpace"', view.index("bool PerformBrowserShortcut("))
        commands = view[start : view.index("\n  }", start)]
        fixture = r"""
#include <cassert>
#include <string>
#include <string_view>
enum class Visibility { Visible, Collapsed };
struct Button {
  int id = 1;
  operator bool() const { return id != 0; }
  bool operator==(const Button&) const = default;
  bool IsLoaded() const { return true; }
  bool enabled = true;
  bool IsEnabled() const { return enabled; }
  bool XamlRoot() const { return true; }
  ::Visibility Visibility() const { return ::Visibility::Visible; }
};
int front = 9;
int GetForegroundWindow() {return front;}
bool IsWindowEnabled(int) {return true;}
struct SidebarSpaces {
  Button anchor;
  std::string selected = "home";
  bool pinned() const {return true;}
  Button SpaceEditorAnchor() const {return anchor;}
  std::string SelectedSpaceID() const {return selected;}
};
struct SpaceEditor {
  enum class Entry { kName, kIcon, kTheme };
  int opens = 0;
  void Open(Button, Entry) {++opens;}
};
struct Manager {
  bool available = true, busy_ = false, drag_ = false, dialog_ = false;
  int owner_ = 9, calls = 0;
  std::string current = "home";
  bool dispatch = false;
  SpaceEditor::Entry choice{};
  bool bound() const {return available;}
  std::string SelectedSpace() const {return current;}
  void EditSpace(const std::string& id, Button anchor, SpaceEditor::Entry entry) {
    assert(dispatch && id == "home" && anchor.id == 1);
    choice = entry;
    ++calls;
  }
  template<class Action> void DispatchMenuChoice(Action run) {
    assert(!dispatch);
    dispatch = true;
    run();
    dispatch = false;
  }
  MANAGER_COMMAND
};
struct Library {
  Manager spaces_manager_;
  bool open_ = false;
  bool SpacesManagerBound() const {return spaces_manager_.bound();}
  LIBRARY_COMMAND
};
struct View {
  struct {
    bool visible = true, revealed = false;
    bool sidebar_visible() const {return visible;}
    bool sidebar_revealed() const {return revealed;}
  } store_;
  int native_ = 9;
  SidebarSpaces spaces_;
  SpaceEditor space_editor_;
  Library library_;
  bool pinned_space_editor_ = true, unload_prompt_presented_ = false, naming_presented_ = false;
  struct {bool workspace_action = false; void (*dismiss_find)(void*) = nullptr; void* context = nullptr;} callbacks_;
  struct {bool presented() const {return false;} bool open() const {return false;} void Close() {}} command_bar_,
    quick_view_, recent_tabs_, downloads_;
  bool BrowsingFocusAvailable(bool) {return true;}
  void CancelReveal() {}
  OPEN_EDITOR
  bool PerformBrowserShortcut(std::string_view command) {
    COMMANDS
  }
};
int main() {
  View view;
  auto& manager = view.library_.spaces_manager_;
  using Entry = SpaceEditor::Entry;
  assert(view.PerformBrowserShortcut("renameSpace") && manager.choice == Entry::kName);
  assert(view.PerformBrowserShortcut("spaceIcon") && manager.choice == Entry::kIcon);
  assert(view.PerformBrowserShortcut("spaceTheme") && manager.choice == Entry::kTheme);
  assert(manager.calls == 3 && !manager.dispatch);
  for (auto* flag : {&manager.busy_, &manager.drag_, &manager.dialog_, &view.library_.open_}) {
    *flag = true;
    view.PerformBrowserShortcut("spaceTheme");
    *flag = false;
  }
  manager.current = "work";
  view.PerformBrowserShortcut("spaceIcon");
  manager.current = "home";
  view.OpenSpaceEditor(Button{2});
  front = 42;
  view.PerformBrowserShortcut("renameSpace");
  assert(manager.calls == 3 && !view.space_editor_.opens);
  front = 9;
  view.spaces_.anchor.enabled = false;
  view.PerformBrowserShortcut("renameSpace");
  assert(manager.calls == 3);
  view.store_.visible = false;
  view.PerformBrowserShortcut("spaceTheme");
  assert(manager.calls == 4 && manager.choice == Entry::kTheme);
  view.store_.revealed = true;
  view.PerformBrowserShortcut("renameSpace");
  assert(manager.calls == 4);
  manager.available = false;
  view.PerformBrowserShortcut("spaceTheme");
  assert(manager.calls == 4 && view.space_editor_.opens == 1);
}
"""
        fixture = fixture.replace("MANAGER_COMMAND", peers.method(manager, "  void EditSidebarSpace("))
        fixture = fixture.replace("LIBRARY_COMMAND", peers.method(library, "  void EditSidebarSpace("))
        fixture = fixture.replace("OPEN_EDITOR", peers.method(view, "  void OpenSpaceEditor("))
        peers.LinksSettingsTests.compile_run(self, fixture.replace("COMMANDS", commands))

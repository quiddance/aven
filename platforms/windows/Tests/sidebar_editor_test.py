"""Check the Windows sidebar and editor callbacks without a native desktop."""

import unittest
from pathlib import Path

import links_settings_test as peers

WINDOWS = Path(__file__).resolve().parents[1]


class SidebarEditorTests(unittest.TestCase):
    def test_sidebar_preference_refresh_and_editor_reveal(self):
        native = (WINDOWS / "chromium/window.cc").read_text()
        view = (WINDOWS / "WinUI/AvenView.h").read_text()
        fixture = r"""
#include <cassert>
#include <utility>
#include <initializer_list>

using HWND = int;
enum class PinnedSidebarPreference { kVisible, kRight };
struct Window {
  HWND host_ = 42;
  bool pinned_sidebar_preferences_bound_ = true;
  bool accept = true;
  int revision = 0, published = 0;
  struct Lifetime {
    Window* owner;
    Window* GetWeakPtr() { return owner; }
  } weak_factory_{this};
  bool CanRunPinnedSidebarAction() { return true; }
  bool Save() {
    if (accept) ++revision;
    return accept;
  }
  bool SetSidebarOnRight(bool) { return Save(); }
  bool SetSidebarVisible(bool) { return Save(); }
  void PublishNativeSpaces() { published = revision; }
  SAVE_PREFERENCE
};

struct View {
  struct {
    bool pinned = false;
    bool revealed = false;
    bool sidebar_visible() const { return pinned; }
    bool sidebar_revealed() const { return revealed; }
    void SetSidebarRevealed(bool value) { revealed = value && !pinned; }
  } store_;
  struct {
    bool editing = false;
    bool SidebarEditorPresented() const { return editing; }
  } library_;
  bool editing_presented_ = false, editor_holds_sidebar_ = false;
  bool sidebar_motion_ = false;
  int width_ = 800, height_ = 600, caption_inset_ = 0;
  int cancels = 0, resizes = 0;
  void CancelReveal() { ++cancels; }
  void Resize(int, int, int) { ++resizes; }
  void LayoutPage() {}
  EDITOR_OPEN
  EDITOR_CHANGED
};

int main() {
  Window w;
  using Preference = PinnedSidebarPreference;
  assert(w.SaveSidebarPreference(42, Preference::kVisible, false));
  assert(w.revision == 1 && w.published == 1);
  assert(w.SaveSidebarPreference(42, Preference::kRight, true));
  assert(w.revision == 2 && w.published == 2);
  assert(!w.SaveSidebarPreference(41, Preference::kVisible, true));
  w.accept = false;
  assert(!w.SaveSidebarPreference(42, Preference::kVisible, true));
  assert(w.revision == 2 && w.published == 2);

  for (bool pinned : {true, false}) {
    for (bool legacy : {true, false}) {
      View v;
      v.store_.pinned = pinned;
      v.store_.revealed = !pinned && !legacy;
      bool& editor = legacy ? v.editing_presented_ : v.library_.editing;
      editor = true;
      v.SpaceEditorLayoutChanged();
      v.SpaceEditorLayoutChanged();
      assert(v.store_.pinned == pinned && v.store_.revealed == !pinned);
      assert(v.resizes == (pinned || !legacy ? 0 : 1));
      editor = false;
      v.SpaceEditorLayoutChanged();
      assert(v.store_.pinned == pinned && !v.store_.revealed);
      assert(v.resizes == (pinned ? 0 : legacy ? 2 : 1));
      assert(v.cancels == (pinned ? 0 : 2));
    }
  }
}
"""
        fixture = fixture.replace("SAVE_PREFERENCE", peers.method(native, "  bool SaveSidebarPreference("))
        fixture = fixture.replace("EDITOR_OPEN", peers.method(view, "  bool SidebarEditorOpen("))
        fixture = fixture.replace("EDITOR_CHANGED", peers.method(view, "  void SpaceEditorLayoutChanged("))
        peers.LinksSettingsTests.compile_run(self, fixture)

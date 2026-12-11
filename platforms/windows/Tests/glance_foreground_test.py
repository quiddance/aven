"""Execute Glance's real focus method against documented WinUI/Win32 peers.

Window.Activate alone does not foreground a background app. The explicit user
entry must use the OS grant on the new Glance, never its main browser window.
AVEN_GLANCE_UI_SOURCE selects the qualified Windows cross-build header.
"""

import importlib.util
import os
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
SPEC = importlib.util.spec_from_file_location("glance_peers", Path(__file__).with_name("glance_links_test.py"))
PEERS = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PEERS)


class GlanceForegroundTests(unittest.TestCase):
    def test_external_focus_consumes_grant_on_glance_only_and_preserves_admission(self):
        path = Path(os.environ.get("AVEN_GLANCE_UI_SOURCE", ROOT / "platforms/windows/WinUI/GlanceWindow.h"))
        focus = PEERS.method(path.read_text(), "  bool Focus() {")
        edit = PEERS.method(path.read_text(), "  bool Edit() {")
        fixture = r"""
#include <cassert>
#include <functional>
using HWND = void*;
const HWND glance = reinterpret_cast<HWND>(1);
const HWND main_window = reinterpret_cast<HWND>(2);
const HWND source_app = reinterpret_cast<HWND>(3);
HWND foreground = source_app, last_requested = nullptr;
bool grant = true, enabled = true, clear = true, captured = false;
int requests = 0, activations = 0, page_focus = 0, edit_focus = 0;
HWND GetForegroundWindow() { return foreground; }
HWND GetCapture() { return captured ? glance : nullptr; }
bool IsWindowEnabled(HWND) { return enabled; }
bool PinnedGlancePopupsClear(HWND) { return clear; }
bool IsIconic(HWND) { return false; }
constexpr int SW_RESTORE = 9;
void ShowWindow(HWND window, int) { assert(window == glance); }
bool SetForegroundWindow(HWND window) {
  ++requests; last_requested = window; assert(window == glance);
  if (grant) foreground = window;
  return grant;
}
enum class FocusState { Programmatic };
enum class Visibility { Visible, Collapsed };
bool editor_visible = false;
struct Frame { void Visibility(::Visibility value) { editor_visible = value == ::Visibility::Visible; } };
struct Address { struct Display { void Visibility(::Visibility) {} }; Display& Root() { static Display root; return root; } };
enum class PinnedGlanceAction { kFocusPage };
struct Key { HWND window = glance, owner = nullptr; };
struct State {
  bool alive = true, closing = false, prompting = false, busy = false, ready = true;
  Key binding; bool edit = true; int committed = 0;
  bool live() const { return alive; }
  bool retiring() const { return closing; }
  bool prompt() const { return prompting; }
  Key key() const { return binding; }
  void Send(PinnedGlanceAction) { assert(foreground == glance); ++page_focus; }
};
struct Window {
  explicit operator bool() const { return true; }
  void Activate() {
    ++activations;
    // WinUI activates within an already foreground app, not from another app.
    if (foreground == main_window) foreground = glance;
  }
};
struct Root { bool loaded = true; bool IsLoaded() const { return loaded; } };
struct EditPeer {
  void Focus(FocusState) { assert(foreground == glance); ++edit_focus; }
  void Text(int) {}
  void Visibility(::Visibility) {}
  void SelectAll() {}
};
struct Subject {
  State state_; Window window_; Root root_; EditPeer edit_; Frame edit_frame_; Address address_;
  bool ownerless_ = true, ownerless_activation_pending_ = true;
  bool editing_ = false, composing_ = false;
  std::function<bool()> can_activate_ = [] { return true; };
  bool CanInteract() { return foreground == glance && state_.alive; }
  FOCUS
  EDIT
};
void reset() {
  foreground = source_app; last_requested = nullptr;
  grant = enabled = clear = true; captured = false;
  requests = activations = page_focus = edit_focus = 0; editor_visible = false;
}
int main() {
  Subject fresh;
  assert(fresh.Focus());
  assert(foreground == glance && requests == 1 && last_requested == glance);
  assert(page_focus == 1 && !fresh.ownerless_activation_pending_);
  foreground = source_app;
  assert(!fresh.Focus() && requests == 1); // No later background focus stealing.
  reset(); Subject empty; empty.editing_ = true;
  assert(empty.Focus() && edit_focus == 1 && page_focus == 0);
  reset(); Subject denied; grant = false;
  assert(!denied.Focus() && requests == 1 && !denied.ownerless_activation_pending_);
  grant = true; assert(!denied.Focus() && requests == 1); // No retry loop.
  for (int guard = 0; guard < 9; ++guard) {
    reset(); Subject blocked;
    switch (guard) {
      case 0: blocked.state_.alive = false; break;
      case 1: blocked.state_.closing = true; break;
      case 2: blocked.state_.prompting = true; break;
      case 3: blocked.state_.busy = true; break;
      case 4: blocked.root_.loaded = false; break;
      case 5: captured = true; break;
      case 6: enabled = false; break;
      case 7: clear = false; break;
      case 8: blocked.can_activate_ = [] { return false; }; break;
    }
    assert(!blocked.Focus() && requests == 0 && page_focus == 0 && edit_focus == 0);
  }
  reset(); Subject address; foreground = glance;
  assert(address.Edit() && editor_visible && edit_focus == 1);
  reset(); Subject unavailable; unavailable.state_.edit = false; foreground = glance;
  assert(!unavailable.Edit() && !editor_visible && edit_focus == 0);
  reset(); Subject regular;
  regular.ownerless_ = false; regular.state_.binding.owner = main_window;
  assert(!regular.Focus() && requests == 0);
  foreground = main_window;
  assert(regular.Focus() && requests == 0 && page_focus == 1);
}
"""
        PEERS.BASE.LinksSettingsTests.compile_run(self, fixture.replace("FOCUS", focus).replace("EDIT", edit))


if __name__ == "__main__":
    unittest.main()

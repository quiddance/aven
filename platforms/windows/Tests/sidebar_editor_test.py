"""Check the Windows sidebar and editor callbacks without a native desktop."""

import unittest
from pathlib import Path

import links_settings_test as peers

WINDOWS = Path(__file__).resolve().parents[1]


class SidebarEditorTests(unittest.TestCase):
    def test_unchanged_imported_symbol_survives_close_rename_and_quit(self):
        editor = (WINDOWS / "WinUI/SpaceEditor.h").read_text()
        methods = (
            "static hstring IconValue(",
            "std::wstring CurrentSymbol(",
            "bool CollectName(",
            "bool CollectSymbol(",
            "bool CollectTint(",
            "bool CollectText(",
            "bool SnapshotApplicationQuit(",
            "void StopDrag(",
            "static hstring Percent(",
            "void UpdatePercentages(",
            "bool Flush(",
            "bool Finish(",
            "void Close(",
        )
        fixture = r"""
#include <cassert>
#include <cmath>
#include <functional>
#include <optional>
#include <string>
#include <utility>
using hstring = std::wstring;
using PreparedCloseKey = int;
constexpr auto imported = L"legacy.custom";
bool IconPreset(const hstring& value) { return value == L"star.fill"; }
bool ParseSpaceTint(const hstring& value) { return value == L"#123456"; }
hstring to_hstring(int percent) { return std::to_wstring(percent); }
struct IconPicker {
  hstring text = imported;
  int writes = 0;
  hstring Value() const { return text; }
  void Set(hstring value) { ++writes; text = std::move(value); }
};
struct SpaceStyleDisplay {
  const char* id = "space";
  const wchar_t* name = L"Home";
  const wchar_t* symbol = imported;
  const wchar_t* tint = L"";
  int gradient_count = 3;
  double hue = .45, spread = .3, saturation = .65, second_hue = .8, third_hue = .1;
  double opacity = -1, effective_opacity = .5, grain = -1, effective_grain = .25;
};
struct Editor {
  DRAFT;
  Draft draft_{SpaceStyleDisplay{}};
  std::optional<Draft> saved_{draft_};
  struct Field { hstring text; hstring Text() const { return text; } } name_{L"Home"}, tint_{};
  struct Range { double value = -1; void Value(double n) { value = n; } } opacity_, grain_;
  struct Label { hstring value; void Text(hstring text) { value = std::move(text); } } opacity_label_, grain_label_;
  struct Button { bool enabled = true; void IsEnabled(bool value) { enabled = value; } } remove_color_, add_color_;
  const void* resolve_gradient_ = this;
  std::optional<int> drag_;
  struct Wheel { int releases = 0; void ReleasePointerCaptures() { ++releases; } } wheel_input_;
  struct Timer { bool running = false; explicit operator bool() const { return running; }
                 void Stop() { running = false; } } mouse_timer_;
  struct Sample {
    double opacity = -1, grain = -1;
    void PreviewSample(const SpaceStyleDisplay& value) {
      opacity = value.effective_opacity;
      grain = value.effective_grain;
    }
  } sample_background_;
  void DrawWave() {}
  IconPicker picker;
  IconPicker* icon_picker_ = &picker;
  using FirstIconLength = std::function<size_t(const wchar_t*)>;
  int lengths = 0, commits = 0;
  bool refuse = false;
  FirstIconLength first_icon_length_ = [this](const wchar_t* value) {
    ++lengths;
    return value[1] == L'\u0301' ? 2 : 1;
  };
  PreparedCloseKey quit_key_ = 0;
  bool open_ = true, dirty_ = false, composing_ = false, committing_ = false;
  bool updating_ = false, pinned_owner_ = true, save_failed_ = false;
  bool autosave() const { return true; }
  void Hide(bool, bool = true) { open_ = false; }
  void StopTimer() {}
  void RefreshIdentity() {}
  void UpdateAutosaveError() {}
  void preview_(const SpaceStyleDisplay&) {}
  bool commit_(const SpaceStyleDisplay& value) {
    ++commits;
    if (refuse)
      return false;
    saved_ = Draft(value);
    if (value.opacity < 0) saved_->values.effective_opacity = .75;
    if (value.grain < 0) saved_->values.effective_grain = .5;
    return true;
  }
  METHODS
};
struct Dispatch {
  Editor editor;
  int selections = 0;
  bool FinishPinnedSpaceEdit() { return editor.Finish(false); }
  void SelectSpace(const std::string& target, bool focus) {
    assert(target == "work" && focus && !editor.open_ && !editor.dirty_);
    ++selections;
  }
  bool Run(int scope, bool weak) {
    struct Key { int scope; } key{scope};
    const std::string operation = "selectSpace", target = "work";
    const auto *kind = &operation, *id = &target;
    const bool focus = true, *flag = &focus;
    SELECT_SPACE
    return false;
  }
};
int main() {
  Dispatch route;
  route.editor.name_.text = L"Draft";
  route.editor.refuse = true;
  assert(!route.Run(1, true) && !route.editor.commits);
  assert(!route.Run(0, true) && !route.selections);
  assert(route.editor.open_ && route.editor.dirty_ && route.editor.save_failed_);
  route.editor.refuse = false;
  assert(route.Run(0, true) && route.selections == 1);
  assert(route.editor.saved_->name == L"Draft" && route.editor.commits == 2);
  Dispatch retired;
  assert(!retired.Run(0, false) && !retired.selections);
  Editor untouched;
  untouched.Close();
  assert(!untouched.open_ && !untouched.commits && !untouched.picker.writes && !untouched.lengths);

  Editor rename;
  rename.name_.text = L"Renamed";
  rename.quit_key_ = 1;
  bool visited = false;
  assert(rename.SnapshotApplicationQuit(1, &visited, [](void* context,
      const SpaceStyleDisplay* base, const SpaceStyleDisplay* next) {
    assert(base && next && hstring(base->symbol) == imported && hstring(next->symbol) == imported);
    assert(hstring(next->name) == L"Renamed");
    assert(base->grain == -1 && next->grain == -1 && next->effective_grain == .25);
    assert(next->gradient_count == 3 && next->hue == .45 && next->saturation == .65);
    *static_cast<bool*>(context) = true;
  }));
  rename.quit_key_ = 0;
  rename.Close();
  assert(visited && !rename.open_ && rename.commits == 1 && !rename.picker.writes && !rename.lengths);
  assert(rename.saved_->symbol == imported && rename.saved_->name == L"Renamed");

  assert(rename.opacity_.value == 75 && rename.opacity_label_.value == L"75%");
  assert(rename.grain_.value == 50 && rename.grain_label_.value == L"50%");

  // An inactive card has no outer theme update to refresh its sample.
  Editor inactive;
  inactive.draft_.values.effective_opacity = .63;
  inactive.sample_background_.PreviewSample(inactive.draft_.Display());
  inactive.dirty_ = true;
  assert(inactive.Flush() && inactive.open_);
  assert(inactive.sample_background_.opacity == .75 && inactive.sample_background_.grain == .5);

  Editor solid;
  solid.drag_ = 1;
  solid.mouse_timer_.running = true;
  solid.tint_.text = L"#123456";
  solid.draft_.values.grain = solid.draft_.values.effective_grain = .375;
  solid.quit_key_ = 1;
  visited = false;
  assert(solid.SnapshotApplicationQuit(1, &visited, [](void* context,
      const SpaceStyleDisplay* base, const SpaceStyleDisplay* next) {
    assert(base && next && base->gradient_count == 3 && base->grain == -1);
    assert(!next->gradient_count && !next->hue && !next->spread && !next->saturation);
    assert(!next->second_hue && !next->third_hue && next->grain == .375);
    assert(hstring(next->tint) == L"#123456" && hstring(next->symbol) == imported);
    *static_cast<bool*>(context) = true;
  }));
  solid.quit_key_ = 0;
  solid.Close();
  assert(visited && solid.commits == 1 && !solid.open_ && !solid.drag_);
  assert(solid.wheel_input_.releases == 1 && !solid.mouse_timer_.running);
  assert(!solid.remove_color_.enabled && solid.add_color_.enabled);
  assert(solid.saved_->values.grain == .375 && solid.grain_label_.value == L"38%");
  assert(!solid.saved_->values.gradient_count && !solid.saved_->values.spread);

  Editor changed;
  changed.picker.text = L"e\u0301extra";
  changed.Close();
  assert(changed.commits == 1 && changed.lengths == 1 && changed.picker.writes == 1);
  assert(changed.saved_->symbol == L"e\u0301" && changed.picker.Value() == changed.saved_->symbol);
  Editor preset;
  preset.picker.text = L"star.fill";
  preset.Close();
  assert(preset.commits == 1 && !preset.lengths && preset.saved_->symbol == L"star.fill");
}
"""
        native = (WINDOWS / "chromium/shortcut_native.h").read_text()
        fixture = fixture.replace("SELECT_SPACE", peers.method(native, '  if (*kind == "selectSpace") {'))
        fixture = fixture.replace("DRAFT", peers.method(editor, "  struct Draft {"))
        fixture = fixture.replace("METHODS", "\n".join(peers.method(editor, "  " + name) for name in methods))
        peers.LinksSettingsTests.compile_run(self, fixture)

    def test_popup_shortcuts_require_the_foreground_owners_focused_editor(self):
        window = (WINDOWS / "WinUI/window.cpp").read_text()
        fixture = r"""
#include <cassert>
#include <iterator>
#include <string_view>
#include <cwchar>
using HWND = int;
struct ShortcutRouteKey { HWND window, parent; int context, generation, scope; };
constexpr int GA_ROOT = 1;
int focus = 3, front = 1, popup = 2;
bool enabled = true, visible = true;
const wchar_t *bridge = L"Microsoft.UI.Content.PopupWindowSiteBridge", *type = bridge;
HWND GetFocus() { return focus; }
HWND GetAncestor(HWND, int mode) { assert(mode == GA_ROOT); return popup; }
HWND GetForegroundWindow() { return front; }
bool IsWindowVisible(HWND) { return visible; }
bool IsWindowEnabled(HWND) { return enabled; }
int GetClassNameW(HWND, wchar_t* name, size_t size) { return std::swprintf(name, size, L"%ls", type); }
struct Window {
  HWND hwnd_ = 1;
  bool primary_close_queued_ = false, regular_close_queued_ = false, unload_dialog_ = false;
  bool owned = true, panel_focus = true;
  bool website = false;
  Window* view_ = this;
  struct Settings {
    bool CanShortcutInput(HWND, int, const char*) const { return false; }
    bool CanSelectCommandSection(HWND, int) const { return false; }
  } settings_;
  bool OwnsPinnedTabFocus(int context, HWND source) const { return context == 4 && source == hwnd_; }
  bool PrimaryOwnsActivation(HWND source) const { return owned && source == 2; }
  bool CanBrowserShortcut(const char*, bool popup_input = false) const { return popup_input && panel_focus; }
  POPUP_OWNER
  ROUTE
};
int main() {
  Window owner;
  ShortcutRouteKey key{1, 3, 4, 0, 0};
  const auto can_switch = [&] { return owner.CanShortcutRoute(key, "nextSpace"); };
  assert(can_switch());
  owner.website = true;
  assert(!can_switch());
  owner.website = false;
  front = popup;
  assert(can_switch());
  for (auto* guard : {&owner.owned, &owner.panel_focus, &enabled, &visible}) {
    *guard = false;
    assert(!can_switch());
    *guard = true;
  }
  for (auto* guard : {&front, &focus, &key.window, &key.parent, &key.context, &key.generation}) {
    const int old = *guard;
    *guard = 9;
    assert(!can_switch());
    *guard = old;
  }
  type = L"AnotherPopup";
  assert(!can_switch());
}
"""
        fixture = fixture.replace("POPUP_OWNER", peers.method(window, "  bool IsPrimaryWinUIPopup("))
        fixture = fixture.replace("ROUTE", peers.method(window, "  bool CanShortcutRoute("))
        peers.LinksSettingsTests.compile_run(self, fixture)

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

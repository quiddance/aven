"""Exercise the Views and CEF gradient adapters with a controlled Core export."""

import importlib.util
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
SPEC = importlib.util.spec_from_file_location("peers", ROOT / "platforms/windows/Tests/glance_links_test.py")
PEER = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PEER)


class SpaceGradientTests(unittest.TestCase):
    def test_both_editors_use_core_outputs_and_keep_the_last_valid_draft_on_failure(self):
        desktop = (ROOT / "platforms/desktop/chromium/desktop.h").read_text()
        workspace = (ROOT / "platforms/desktop/prototype/workspace.h").read_text()
        views = (ROOT / "platforms/linux/chromium/space_editor.h").read_text()
        cef = (ROOT / "platforms/linux/prototype/window.cc").read_text()
        fixture = r"""
#include <array>
#include <cassert>
#include <optional>
#include <string>
#include <string_view>
#include "platforms/desktop/prototype/aven_core_bridge.h"
#include "platforms/desktop/prototype/appearance.h"
static bool accepted = true;
static int calls = 0;
extern "C" int32_t aven_core_space_gradient_resolve(
    int32_t count, double hue, double spread, double saturation, int32_t handle,
    double requested_hue, double requested_saturation, double* primary, double* second,
    double* third, double* resolved_spread, double* resolved_saturation) {
  ++calls;
  assert(handle == -1 && !requested_hue && !requested_saturation);
  assert(spread == 1.0 / 3 && saturation == 0.70);
  assert((count == 2 && hue == .74) || (count == 3 && hue == .98));
  if (!accepted) return 0;
  *primary = .125;
  *second = .375;
  *third = count == 3 ? .875 : 0;
  *resolved_spread = .21;
  *resolved_saturation = .85;
  return 1;
}
using SpaceGradientResolver = decltype(&aven_core_space_gradient_resolve);
TYPES
namespace space_editor {
VIEWS_HELPERS
}
struct Editor {
  struct Field { int cleared = 0; void SetText(std::u16string s) { assert(s.empty()); ++cleared; } };
  Field field;
  Field* tint_ = &field;
  SpaceEditorDraft draft{};
  SpaceEditorDraft* draft_ = &draft;
  std::optional<SpaceBackdropStyle::Gradient> last_gradient_;
  SpaceGradientResolver resolve_gradient_ = nullptr;
  int edits = 0;
  void Publish() { ++edits; }
  VIEWS_METHODS
};
namespace cef {
CEF_HELPERS
}
int main() {
  Editor editor;
  editor.draft.backdrop.tint = "#123456";
  editor.SetGradientPreset(2);
  assert(!space_editor::Gradient(nullptr, .74, .70, 1.0 / 3, false));
  assert(!calls && !editor.edits && !editor.field.cleared);
  assert(!editor.draft.backdrop.gradient && editor.draft.backdrop.tint == "#123456");
  editor.resolve_gradient_ = &aven_core_space_gradient_resolve;
  for (const int index : {2, 7}) {
    editor.SetGradientPreset(index);
    const auto& gradient = editor.draft.backdrop.gradient;
    const auto preset = space_editor::kGradients[index];
    const auto other = cef::SpaceGradient(cef::kSpaceGradients[index]);
    assert(gradient && other && gradient->third == preset.third);
    assert(gradient->hues[0] == .125 && gradient->hues[1] == .375);
    assert(gradient->hues[2] == (preset.third ? .875 : 0));
    assert(gradient->saturation == .85 && editor.draft.gradient_spread == .21);
    assert(other->hue == gradient->hues[0] && other->second_hue == gradient->hues[1]);
    assert(other->third_hue == gradient->hues[2] && other->saturation == .85 && other->spread == .21);
    const auto colors = aven::desktop::appearance::SpaceGradientColors(
        gradient->hues, gradient->saturation, false, gradient->third);
    assert(colors.bottom.has_value() == preset.third);
  }
  assert(editor.draft.backdrop.tint.empty() && editor.edits == 2 && editor.field.cleared == 2);
  accepted = false;
  editor.SetGradientPreset(2);
  assert(!cef::SpaceGradient(cef::kSpaceGradients[2]));
  assert(calls == 6 && editor.edits == 2 && editor.field.cleared == 2);
  assert(editor.last_gradient_->third && editor.draft.backdrop.gradient->third);
  assert(editor.draft.gradient_spread == .21 && editor.draft.backdrop.gradient->hues[2] == .875);
}
"""
        types = [
            PEER.method(desktop, "struct SpaceBackdropStyle {"),
            PEER.method(desktop, "struct SpaceEditorDraft {"),
            PEER.method(workspace, "struct SpaceGradientStyle {"),
        ]
        source = (
            fixture.replace("TYPES", "\n".join(declaration + ";" for declaration in types))
            .replace(
                "VIEWS_HELPERS",
                views[views.index("struct GradientPreset") : views.index("inline std::optional<SkColor> Tint")],
            )
            .replace(
                "VIEWS_METHODS", PEER.method(views, "void SetGradientPreset(") + PEER.method(views, "void SetGradient(")
            )
            .replace(
                "CEF_HELPERS", cef[cef.index("struct GradientPreset") : cef.index("CefRefPtr<CefImage> SpaceSwatch")]
            )
        )
        PEER.BASE.LinksSettingsTests.compile_run(self, source)


if __name__ == "__main__":
    unittest.main()

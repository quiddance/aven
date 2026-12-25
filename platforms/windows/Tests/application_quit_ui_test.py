"""Exercise actual quit UI suspension rollback with refusing component peers."""

from __future__ import annotations

import subprocess
import tempfile
from pathlib import Path

from platforms.windows.Tests.application_quit_test import body

ROOT = Path(__file__).resolve().parents[3]


def main(source_path: Path | None = None) -> None:
    source = (source_path or ROOT / "platforms/windows/WinUI/AvenView.h").read_text()
    method = body(source, "  bool SetApplicationQuit(")
    message = body((ROOT / "platforms/windows/WinUI/QuitConfirmation.h").read_text(), "static std::wstring Message(")
    start = source.index("    const bool page_visible =")
    visibility = source[start : source.index(";", start) + 1]
    harness = (
        r"""
#include <cassert>
#include <memory>
#include <string>
#include "ACTUAL_KEY"
using aven::PreparedCloseKey;
struct Component {
  PreparedCloseKey key;
  bool refuse = false;
  bool takeover() { return false; }
  bool presented() { return false; }
  bool covers_page() { return false; }
  bool SetApplicationQuit(PreparedCloseKey next, bool pending) {
    if ((key && key != next) || (pending && refuse))
      return false;
    key = pending ? next : PreparedCloseKey{};
    return true;
  }
};
struct Root {
  bool interactive = true;
  void IsHitTestVisible(bool value) { interactive = value; }
};
enum class Visibility { Visible, Collapsed };
struct View {
  struct {
    bool visible = false;
    auto Visibility() const {
      return visible ? ::Visibility::Visible : ::Visibility::Collapsed;
    }
  } locked;
  Component space_editor_, library_, command_bar_;
  std::shared_ptr<int> sidebar_motion_lifetime_ = std::make_shared<int>(0);
  struct Resize { void Hide() {} } split_resize_;
  Root root_;
  PreparedCloseKey application_quit_key_;
  bool has_page_ = true, unload_prompt_presented_ = false, naming_presented_ = false;
  bool editing_presented_ = false, editing_covers_page_ = false, native_visible = true;
  void LayoutPage() {
ACTUAL_VISIBILITY
    native_visible = page_visible;
  }
ACTUAL_METHOD
};
ACTUAL_MESSAGE
int main() {
  for (bool restore : {false, true}) {
    for (bool private_open : {false, true}) {
      const auto text = Message(restore, private_open);
      assert((text.find(L"clears the private session") != text.npos) == private_open);
      assert((text.find(L"will not be restored") != text.npos) == !restore);
    }
  }
  const PreparedCloseKey ticket{1, 7};
  for (int refusing = 0; refusing != 3; ++refusing) {
    View view;
    Component* parts[] = {&view.space_editor_, &view.library_, &view.command_bar_};
    parts[refusing]->refuse = true;
    assert(!view.SetApplicationQuit(ticket, true));
    assert(!view.application_quit_key_ && view.root_.interactive);
    for (auto* part : parts)
      assert(!part->key);
    parts[refusing]->refuse = false;
    assert(view.SetApplicationQuit(ticket, true));
    assert(view.application_quit_key_ == ticket && !view.root_.interactive);
    assert(view.native_visible);
    view.LayoutPage();
    assert(view.native_visible && !view.root_.interactive);
    view.locked.visible = true;
    view.LayoutPage();
    assert(!view.native_visible && !view.root_.interactive);
    view.locked.visible = false;
    view.LayoutPage();
    assert(!view.SetApplicationQuit({1, 8}, false));
    for (auto* part : parts)
      assert(part->key == ticket);
    assert(view.SetApplicationQuit(ticket, false));
    assert(!view.application_quit_key_ && view.root_.interactive);
    assert(view.native_visible);
    for (auto* part : parts)
      assert(!part->key);
  }
}
""".replace("ACTUAL_KEY", str(ROOT / "platforms/desktop/chromium/prepared_close.h"))
        .replace("ACTUAL_METHOD", method)
        .replace("ACTUAL_MESSAGE", message)
        .replace("ACTUAL_VISIBILITY", visibility)
    )
    with tempfile.TemporaryDirectory(prefix="aven-quit-ui-") as directory:
        cpp = Path(directory) / "quit.cpp"
        binary = Path(directory) / "quit"
        cpp.write_text(harness)
        subprocess.run(
            [
                "clang++",
                "-std=c++20",
                "-Wall",
                "-Wextra",
                "-Werror",
                "-fsanitize=address,undefined",
                str(cpp),
                "-o",
                str(binary),
            ],
            check=True,
        )
        subprocess.run([str(binary)], check=True)
    print("application_quit_ui=component_refusal_unwinds_holds_and_native_page_stays_visible_while_busy")


if __name__ == "__main__":
    main()

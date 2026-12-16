"""Check Windows prompt ownership and Space pin capability against actual methods."""

import subprocess
import tempfile
from pathlib import Path

from platforms.windows.Tests.application_quit_test import body

ROOT = Path(__file__).resolve().parents[1]


def test_prompt_dispatch() -> None:
    ui = (ROOT / "WinUI/AvenPromptUi.h").read_text()
    native = (ROOT / "chromium/spaces_manager_native.h").read_text()
    harness = r"""
#include <algorithm>
#include <cassert>
#include <map>
#include <vector>
using HWND = int;
enum { VK_ESCAPE = 27, VK_RETURN = 13 };
enum class ContentDialogButton { Primary, Close };
struct Button {};
namespace Microsoft::UI::Xaml::Input {
struct FocusManager {
  static FocusManager GetFocusedElement(bool button) { return {button}; }
  explicit operator bool() const { return button; }
  template<class T> bool try_as() const { return button; }
  bool button;
};
}
struct Sheet {
  ContentDialogButton action = ContentDialogButton::Primary;
  bool enabled = true;
  auto DefaultButton() const { return action; }
  bool IsPrimaryButtonEnabled() const { return enabled; }
};
struct Overlay { HWND owner; bool root; Sheet dialog; };
struct Session { Overlay* overlay; bool field; };
std::map<int, Session> active_prompts;
int answer = 0;
void EndPrompt(int token, bool accepted) {
  assert(active_prompts.erase(token) == 1);
  answer = accepted ? token : -token;
}
enum { AVEN_WORKSPACE_TAB, AVEN_WORKSPACE_PIN, AVEN_WORKSPACE_ESSENTIAL,
       AVEN_WORKSPACE_FOLDER_TAB, AVEN_WORKSPACE_FOLDER, AVEN_WORKSPACE_PINNED = 4 };
struct SpacesManagerSnapshot {
  struct Row { int kind; unsigned flags; };
  struct Column { std::vector<Row> rows; };
};
"""
    harness += body(ui, "bool HandlePromptKey(")
    harness += body(native, "static bool HasResettablePins(")
    harness += r"""
int main() {
  Overlay a{1,false,{}}, b{2,false,{ContentDialogButton::Close}};
  active_prompts[14] = {&a,false};
  active_prompts[23] = {&b,false};
  assert(!HandlePromptKey(0,VK_RETURN) && !HandlePromptKey(3,VK_ESCAPE));
  assert(HandlePromptKey(2,VK_RETURN) && answer == -23);
  assert(!HandlePromptKey(2,VK_RETURN));
  a.root = true;
  assert(!HandlePromptKey(1,VK_RETURN));
  a.root = false;
  active_prompts[14].field = true;
  assert(!HandlePromptKey(1,VK_ESCAPE) && !HandlePromptKey(1,VK_RETURN));
  active_prompts[14].field = false;
  assert(HandlePromptKey(1,VK_RETURN) && answer == 14);
  active_prompts[31] = {&a,false};
  assert(HandlePromptKey(1,VK_ESCAPE) && answer == -31);
  assert(!HasResettablePins({{{AVEN_WORKSPACE_FOLDER,4},{AVEN_WORKSPACE_TAB,0}}}));
  for (int kind : {AVEN_WORKSPACE_PIN, AVEN_WORKSPACE_ESSENTIAL,
                   AVEN_WORKSPACE_FOLDER_TAB, AVEN_WORKSPACE_TAB})
    assert(HasResettablePins({{{kind,AVEN_WORKSPACE_PINNED}}}));
}
"""
    with tempfile.TemporaryDirectory() as directory:
        binary = Path(directory) / "prompt"
        subprocess.run(["clang++", "-std=c++20", "-x", "c++", "-", "-o", binary], input=harness, text=True, check=True)
        subprocess.run([binary], check=True)


if __name__ == "__main__":
    test_prompt_dispatch()

"""Exercise the actual private unload admission across activation reentry."""

from __future__ import annotations

import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]


def main(source_path: Path | None = None) -> None:
    source = (source_path or ROOT / "platforms/windows/chromium/pinned_private_page.h").read_text()
    start = source.index("inline void PinnedPrivatePage::RunBeforeUnloadDialog(")
    end = source.index("  if (!(tabs_ ? tabs_->closing()", start)
    admission = source[start:end].replace("inline void PinnedPrivatePage::", "void ")
    admission += "  std::move(callback).Run(true, {});\n}\n"
    harness = r"""
#include <cassert>
#include <functional>
#include <memory>
#include <string>
#include "ACTUAL_KEY"
using aven::PreparedCloseKey;
struct Weak { bool* live; explicit operator bool() const { return *live; } };
struct Lifetime { bool live = true; Weak GetWeakPtr() { return {&live}; } };
namespace content {
struct RenderFrameHost {};
struct WebContents : Lifetime {};
}
struct Callback {
  bool* result;
  void Run(bool allowed, std::u16string) { *result = allowed; }
};
using DialogClosedCallback = Callback;
int foreground = 1;
int GetForegroundWindow() { return foreground; }
struct Key { int window = 2; };
struct Ui { std::function<void(Key)> activate; };
struct Tabs {
  PreparedCloseKey ticket{5, 9};
  content::WebContents* expected = nullptr;
  bool valid = true;
  bool HasPreparedClose(PreparedCloseKey key) { return key && key == ticket; }
  bool CanPresentUnload(content::WebContents* page) { return valid && expected == page; }
};
struct Owner {
  PreparedCloseKey application_quit_key_{5, 9};
  std::unique_ptr<Tabs> tabs_ = std::make_unique<Tabs>();
  std::unique_ptr<content::WebContents> page_ = std::make_unique<content::WebContents>();
  Ui* ui_;
  Key key_;
  Lifetime weak_;
  bool dialog_ = false, owned = true;
  bool IsOwnedWindow() { return owned; }
  void CancelPageFocus() {}
ACTUAL_ADMISSION
};
int main() {
  for (int scenario = 0; scenario != 9; ++scenario) {
    Owner owner;
    owner.tabs_->expected = owner.page_.get();
    int activated = 0;
    Ui ui{[&](Key key) {
      ++activated;
      foreground = key.window;
      if (scenario == 2) owner.tabs_->ticket = {};
      if (scenario == 3) owner.weak_.live = false;
      if (scenario == 4) owner.page_->live = false;
      if (scenario == 5) owner.tabs_->valid = false;
      if (scenario == 6) foreground = 1;
      if (scenario == 7) owner.owned = false;
    }};
    owner.ui_ = &ui;
    foreground = scenario == 8 ? 2 : 1;
    if (scenario == 1 || scenario == 8) owner.application_quit_key_ = {};
    bool result = false;
    owner.RunBeforeUnloadDialog(owner.page_.get(), nullptr, false, {&result});
    assert(result == (scenario == 0 || scenario == 8));
    assert(activated == ((scenario == 1 || scenario == 8) ? 0 : 1));
  }
}
""".replace("ACTUAL_KEY", str(ROOT / "platforms/desktop/chromium/prepared_close.h")).replace(
        "ACTUAL_ADMISSION", admission
    )
    with tempfile.TemporaryDirectory(prefix="aven-quit-private-prompt-") as directory:
        cpp = Path(directory) / "prompt.cpp"
        binary = Path(directory) / "prompt"
        cpp.write_text(harness)
        subprocess.run(
            [
                "clang++",
                "-std=c++20",
                "-Wall",
                "-Wextra",
                "-Werror",
                "-Wno-unused-parameter",
                "-fsanitize=address,undefined",
                str(cpp),
                "-o",
                str(binary),
            ],
            check=True,
        )
        subprocess.run([str(binary)], check=True)
    print("private_quit_prompt=exact_ticket_activation_and_reentrant_owner_document_refusal_passed")


if __name__ == "__main__":
    main()

"""Run the delayed Windows Media insertion callback with synthetic document changes.

The host fixture controls the state between page focus and delivery. It neither
launches a browser nor accesses a clipboard. Run from the checkout root with
python3 -B -m platforms.windows.Tests.media_insert_test.
"""

import subprocess
import tempfile
from pathlib import Path

from platforms.windows.Tests.application_quit_test import body


def main() -> None:
    source = (Path(__file__).resolve().parents[1] / "chromium/media_panel_native.h").read_text()
    insertion = body(source, "bool InsertNativeMediaText(")
    callback = body(insertion, "[](base::WeakPtr<WindowsWindow> owner,")
    fixture = (
        r"""
#include <cassert>
#include <cstdint>
#include <memory>
#include <string>

namespace base {
template<class T> using WeakPtr = std::shared_ptr<T>;
}
using GURL = std::string;
namespace ui { constexpr int TEXT_INPUT_TYPE_NONE = 0; }
namespace content {
struct Frame { int revision = 1; };
struct WeakDocumentPtr {
  Frame* frame;
  int revision;
  Frame* AsRenderFrameHostIfValid() const {
    return frame->revision == revision ? frame : nullptr;
  }
};
struct RenderWidgetHostViewAura {
  bool HasFocus() const { return true; }
  int input = 1;
  int GetTextInputType() const { return input; }
};
struct WebContents {
  Frame main, child;
  Frame* focused = &child;
  RenderWidgetHostViewAura view;
  GURL url = "https://fixture.invalid/";
  Frame* GetPrimaryMainFrame() { return &main; }
  Frame* GetFocusedFrame() { return focused; }
  GURL GetLastCommittedURL() { return url; }
  bool IsLoading() const { return false; }
  auto* GetRenderWidgetHostView() { return &view; }
};
struct WebContentsImpl : WebContents {
  int insertions = 0;
  void ExecuteEditCommand(std::string command, std::u16string text) {
    assert(command == "InsertText" && text == u"ordinary text");
    ++insertions;
  }
};
}
bool GetCapture() { return false; }
int GetForegroundWindow() { return 1; }
enum class PinnedToastSymbol { kPage };
int messages = 0;
struct WindowsWindow {
  int host_ = 1;
  struct { int preview = 0; uint64_t generation = 1; } native_media_;
  bool command_open_ = false, accessible = true, retained = true;
  content::WebContents* selected = nullptr;
  bool NativeMediaCurrent(bool) { return true; }
  auto* active() { return selected; }
  bool IsWorkspacePageAccessible(content::WebContents*) { return accessible; }
  std::string PinnedLibraryProfileID() { return "owned"; }
  bool FindNativeMedia(bool, uint64_t token) { return retained && token == 13; }
  int PinnedLibraryContext() { return 1; }
  void (*show_pinned_toast_)(int, int, const wchar_t*, PinnedToastSymbol) =
      [](int, int, const wchar_t*, PinnedToastSymbol) { ++messages; };
};
int main() {
  const auto deliver =
"""
        + callback
        + r""";
  const auto check = [&](auto intervene, int expected = 0, int notices = 0) {
    messages = 0;
    auto owner = std::make_shared<WindowsWindow>();
    auto page = std::make_shared<content::WebContentsImpl>();
    owner->selected = page.get();
    const auto url = page->url;
    intervene(*owner, *page);
    deliver(owner, page, {&page->main, 1}, {&page->child, 1}, url, "owned", 1, 13, u"ordinary text");
    assert(page->insertions == expected && messages == notices);
  };
  check([](auto&, auto&) {}, 1);
  check([](auto&, auto& page) { page.view.input = 0; }, 0, 1);
  check([](auto&, auto& page) { page.focused = nullptr; }, 0, 1);
  check([](auto&, auto& page) { ++page.child.revision; });
  check([](auto&, auto& page) { ++page.main.revision; });
  check([](auto&, auto& page) { page.focused = &page.main; });
  check([](auto&, auto& page) { page.url += "#changed"; });
  check([](auto& window, auto&) { window.selected = nullptr; });
  check([](auto& window, auto&) { window.accessible = false; });
  check([](auto& window, auto&) { window.retained = false; });
  check([](auto& window, auto&) { ++window.native_media_.generation; });
  check([](auto& window, auto&) { window.native_media_.preview = 1; });
}
"""
    )
    with tempfile.TemporaryDirectory() as folder:
        binary = Path(folder) / "media_insert"
        subprocess.run(
            [
                "clang++",
                "-std=c++20",
                "-Wall",
                "-Wextra",
                "-Werror",
                "-fsanitize=address,undefined",
                "-x",
                "c++",
                "-",
                "-o",
                binary,
            ],
            input=fixture,
            text=True,
            check=True,
        )
        subprocess.run([binary], check=True)


if __name__ == "__main__":
    main()

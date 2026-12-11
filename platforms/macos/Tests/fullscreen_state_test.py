"""Exercise licensed Chromium fullscreen callbacks with isolated presentation peers."""

import json
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]


def main():
    lock = json.loads((ROOT / "platforms/macos/chromium/lock.json").read_text())
    source = ROOT / ".local/engines" / lock["commit"] / "src/third_party/blink/renderer/core/frame"
    text = (source / "fullscreen_controller.cc").read_text()
    methods = []
    for name, arguments in [
        ("DidEnterFullscreen", ""),
        ("DidExitFullscreen", ""),
        ("DidFailToEnterFullscreen", ""),
        ("EnterFullscreenCallback", "bool granted"),
    ]:
        start = text.index(f"void FullscreenController::{name}({arguments}) {{")
        end = text.index("\n}", start) + 2
        methods.append(text[start:end].replace("FullscreenController::", ""))
    assert "browser_fullscreen_ && !requesting_other_screen" in text
    assert "request_already_presented_" in methods[-1]
    fixture = r"""
#include <cassert>
#include <memory>
#include <set>
#include <iostream>
#define TRACE_EVENT(...) ((void)0)
#define DCHECK(value) assert(value)
namespace gfx { struct PointF {}; }
struct Frame;
struct Tree { Frame* TraverseNext() { return nullptr; }
  bool IsDescendantOf(Frame*) { return false; } };
struct Frame { struct Tree tree;
  bool IsRemoteFrame() { return false; }
  struct Tree& Tree() { return tree; } };
struct Document {};
struct LocalFrame : Frame {
  bool IsLocalRoot() { return true; }
  Document* GetDocument() { return nullptr; } };
template <class T> T* To(Frame* frame) { return static_cast<T*>(frame); }
struct Page { Frame* MainFrame() { return nullptr; } };
struct Fullscreen { static void DidExitFullscreen(Document&) {} };
struct WebView {
  Page page;
  void* MainFrameImpl() { return nullptr; }
  void SetPageScaleFactor(float) {}
  void SetVisualViewportOffset(gfx::PointF) {}
  Page* GetPage() { return &page; }
};
struct Controller {
  enum class State { kInitial, kEnteringFullscreen, kFullscreen,
    kChangingFullscreenDisplays, kExitingFullscreen };
  State state_ = State::kInitial;
  bool browser_fullscreen_ = false, request_already_presented_ = false;
  WebView view;
  WebView* web_view_base_ = &view;
  std::unique_ptr<std::set<int>> pending_frames_ = std::make_unique<std::set<int>>();
  int approved = 0, rejected = 0;
  void UpdatePageScaleConstraints(bool) {}
  void NotifyFramesOfFullscreenEntry(bool granted) {
    if (granted) ++approved; else ++rejected;
    pending_frames_->clear();
  }
  void Request(bool already) { state_ = State::kEnteringFullscreen;
    request_already_presented_ = already; pending_frames_->insert(1); }
__METHODS__
};
int main() {
  using S = Controller::State;
  { Controller c; c.DidEnterFullscreen();
    assert(c.browser_fullscreen_ && c.state_ == S::kInitial && c.approved == 0);
    c.Request(true); c.EnterFullscreenCallback(true);
    assert(c.state_ == S::kFullscreen && c.approved == 1 && c.pending_frames_->empty()); }
  { Controller c; c.DidEnterFullscreen(); c.Request(true); c.EnterFullscreenCallback(false);
    assert(c.state_ == S::kInitial && c.approved == 0 && c.rejected == 1); }
  { Controller c; c.Request(false); c.EnterFullscreenCallback(true);
    assert(c.state_ == S::kEnteringFullscreen && c.approved == 0);
    c.DidEnterFullscreen(); assert(c.state_ == S::kFullscreen && c.approved == 1); }
  { Controller c; c.DidEnterFullscreen(); c.Request(false);
    c.state_ = S::kChangingFullscreenDisplays; c.EnterFullscreenCallback(true);
    assert(c.state_ == S::kChangingFullscreenDisplays && c.approved == 0);
    c.DidEnterFullscreen(); assert(c.state_ == S::kFullscreen && c.approved == 1); }
  { Controller c; c.DidEnterFullscreen(); c.Request(true); c.DidExitFullscreen();
    assert(!c.browser_fullscreen_ && c.state_ == S::kEnteringFullscreen);
    c.EnterFullscreenCallback(true); assert(c.approved == 0);
    c.DidEnterFullscreen(); assert(c.approved == 1 && c.state_ == S::kFullscreen); }
  { Controller c; c.DidEnterFullscreen(); c.Request(true); c.DidFailToEnterFullscreen();
    assert(!c.browser_fullscreen_ && c.state_ == S::kInitial && c.rejected == 1);
    c.EnterFullscreenCallback(true); assert(c.approved == 0); }
  std::cout << "6 fullscreen presentation/approval state cases passed\n";
}
""".replace("__METHODS__", "\n".join(methods))
    with tempfile.TemporaryDirectory(prefix="aven-fullscreen-state-") as directory:
        cpp = Path(directory) / "state.cc"
        binary = Path(directory) / "state"
        cpp.write_text(fixture)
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


if __name__ == "__main__":
    main()

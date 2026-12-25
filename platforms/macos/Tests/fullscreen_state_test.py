"""Exercise licensed Chromium fullscreen callbacks with isolated presentation peers."""

import argparse
import json
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]


def main():
    lock = json.loads((ROOT / "platforms/macos/chromium/lock.json").read_text())
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--chromium-root", type=Path, default=ROOT / ".local/engines" / lock["commit"] / "src")
    source = parser.parse_args().chromium_root
    revision = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=source, text=True).strip()
    if revision != lock["commit"]:
        raise ValueError("Chromium pin differs from the Aven lock")
    # Always exercise the committed upstream code with this worktree's patch,
    # even when the shared builder currently stages another task.
    relative = Path("third_party/blink/renderer/core/frame")
    files = [relative / f"fullscreen_controller.{extension}" for extension in ("cc", "h")]
    files.append(relative.parent / "fullscreen/fullscreen.cc")
    with tempfile.TemporaryDirectory(prefix="aven-fullscreen-state-") as directory:
        scratch = Path(directory)
        for path in files:
            (scratch / path).parent.mkdir(parents=True, exist_ok=True)
            (scratch / path).write_bytes(subprocess.check_output(["git", "show", f"{revision}:{path}"], cwd=source))
        patch = ROOT / "platforms/macos/chromium/patches/native-ui.patch"
        subprocess.run(
            ["git", "apply", "--no-index", *(f"--include={path}" for path in files), patch], cwd=scratch, check=True
        )
        text = (scratch / files[0]).read_text()
        header = (scratch / files[1]).read_text()
        fullscreen = (scratch / files[2]).read_text()
    start = fullscreen.index("bool AvenRejectsFullscreenDisplay(")
    display_rule = fullscreen[start : fullscreen.index("\n}", start) + 2]
    start = fullscreen.index("  // Reject only this request")
    end = fullscreen.index("  if (error != RequestFullscreenError::kNone)", start)
    display_check = fullscreen[start:end]
    assert end < fullscreen.index("From(window).pending_requests_.push_back(")
    start = header.index("  enum class State {")
    state = header[start : header.index("\n  }", header.index("  bool IsEnteringFullscreen() const {", start)) + 4]
    methods = []
    for name in [
        "DidEnterFullscreen",
        "DidExitFullscreen",
        "DidFailToEnterFullscreen",
        "EnterFullscreen",
        "EnterFullscreenCallback",
    ]:
        start = text.index(f"void FullscreenController::{name}(")
        end = text.index("\n}", start) + 2
        methods.append(text[start:end].replace("FullscreenController::", "", 1))
    assert "browser_fullscreen_ && !requesting_other_screen" in text
    assert "request_already_presented_" in methods[-1]
    fixture = r"""
#include <cassert>
#include <functional>
#include <utility>
#include <memory>
#include <set>
#include <iostream>
#define TRACE_EVENT(...) ((void)0)
#define DCHECK(value) assert(value)
#define DCHECK_IS_ON() 0
#define CHECK(value) assert(value)
#define BindOnce std::bind_front
#define Unretained(value) (value)
#define CHECK_EQ(a, b) assert((a) == (b))
#define CHECK_NE(a, b) assert((a) != (b))
namespace gfx { struct PointF {}; }
struct Frame;
struct Tree { Frame* TraverseNext() { return nullptr; }
  bool IsDescendantOf(Frame*) { return false; } };
struct Frame { struct Tree tree;
  bool IsRemoteFrame() { return false; }
  struct Tree& Tree() { return tree; } };
namespace base {
struct FeatureList {
  static inline bool enabled=false;
  static bool IsEnabled(int) { return enabled; }
};
}
constexpr int kAvenCurrentScreenFullscreen=1;
struct Screen {
  constexpr static int kInvalidDisplayId=-1;
  int id;
  int DisplayId() const { return id; }
};
struct FullscreenOptions {
  const Screen* target;
  bool hasScreen() const { return target!=nullptr; }
  const Screen* screen() const { return target; }
};
struct LocalFrame;
struct Document {
  LocalFrame* frame;
  LocalFrame* GetFrame() { return frame; }
};
struct MojoOptions {
  bool prefers_status_bar=false, prefers_navigation_bar=false;
};
struct Host {
  int requests=0;
  std::function<void(bool)> callback;
  void EnterFullscreen(std::unique_ptr<MojoOptions>, std::function<void(bool)> reply) {
    assert(!callback);
    ++requests;
    callback=std::move(reply);
  }
  void Reply(bool granted) {
    assert(callback);
    std::exchange(callback, {})(granted);
  }
};
struct LocalFrame : Frame {
  Host host;
  Host& GetLocalFrameHostRemote() { return host; }
  int display_id=1;
  LocalFrame& GetChromeClient() { return *this; }
  LocalFrame& GetScreenInfo(LocalFrame&) { return *this; }
  bool IsLocalRoot() { return true; }
  Document* GetDocument() { return nullptr; } };
template <class T> T* To(Frame* frame) { return static_cast<T*>(frame); }
struct Page { Frame* MainFrame() { return nullptr; } };
enum class RequestFullscreenError { kNone, kNotGranted, kPermissionCheckFailed };
enum FullscreenRequestType { kUnprefixed=0, kForCrossProcessDescendant=2 };
auto ToMojoOptions(LocalFrame*, const FullscreenOptions*, FullscreenRequestType) {
  return std::make_unique<MojoOptions>();
}
__DISPLAY_RULE__
RequestFullscreenError Check(Document& document, const FullscreenOptions* options,
    FullscreenRequestType request_type=kUnprefixed,
    RequestFullscreenError error=RequestFullscreenError::kNone) {
__DISPLAY_CHECK__
  return error;
}
struct Fullscreen { static void DidExitFullscreen(Document&) {} };
struct WebView {
  Page page;
  void* MainFrameImpl() { return nullptr; }
  void SetPageScaleFactor(float) {}
  void SetVisualViewportOffset(gfx::PointF) {}
  Page* GetPage() { return &page; }
};
struct Controller {
__STATE__
  WebView view;
  WebView* web_view_base_ = &view;
  using FullscreenController = Controller;
  LocalFrame frame;
  std::unique_ptr<std::set<LocalFrame*>> pending_frames_ = std::make_unique<std::set<LocalFrame*>>();
  int approved = 0, rejected = 0;
  void UpdatePageScaleConstraints(bool) {}
  void NotifyFramesOfFullscreenEntry(bool granted) {
    if (granted) ++approved; else ++rejected;
    pending_frames_->clear();
  }
  void Request(FullscreenRequestType type=kUnprefixed, const Screen* target=nullptr) {
    FullscreenOptions options{target};
    EnterFullscreen(frame, &options, type);
  }
  void Reply(bool granted) { frame.host.Reply(granted); }
__METHODS__
};
int main() {
  using S = Controller::State;
  { Controller c; c.DidEnterFullscreen();
    assert(c.browser_fullscreen_ && c.state_ == S::kInitial && c.approved == 0);
    c.Request(); c.Reply(true);
    assert(c.state_ == S::kFullscreen && c.approved == 1 && c.pending_frames_->empty()); }
  { Controller c; c.DidEnterFullscreen(); c.Request(); c.Reply(false);
    assert(c.state_ == S::kInitial && c.approved == 0 && c.rejected == 1); }
  { Controller c; c.Request(); c.Reply(true);
    assert(c.state_ == S::kEnteringFullscreen && c.approved == 0);
    c.DidEnterFullscreen(); assert(c.state_ == S::kFullscreen && c.approved == 1); }
  { Controller c; c.DidEnterFullscreen(); c.state_=S::kFullscreen;
    Screen other{2};
    c.Request(kUnprefixed, &other); c.Reply(true);
    assert(c.state_ == S::kChangingFullscreenDisplays && c.approved == 0);
    c.DidEnterFullscreen(); assert(c.state_ == S::kFullscreen && c.approved == 1); }
  { Controller c; c.DidEnterFullscreen(); c.Request(); c.DidExitFullscreen();
    assert(!c.browser_fullscreen_ && c.state_ == S::kEnteringFullscreen);
    c.Reply(true); assert(c.approved == 0);
    c.DidEnterFullscreen(); assert(c.approved == 1 && c.state_ == S::kFullscreen); }
  { Controller c; c.DidEnterFullscreen(); c.Request(); c.DidFailToEnterFullscreen();
    assert(!c.browser_fullscreen_ && c.state_ == S::kInitial && c.rejected == 1);
    c.Reply(true); assert(c.approved == 0); }
  { Controller c; c.DidEnterFullscreen(); c.state_=S::kExitingFullscreen;
    c.Request();
    assert(c.state_ == S::kReenteringFullscreen);
    c.Reply(true); assert(c.approved == 0);
    c.DidEnterFullscreen();
    assert(c.browser_fullscreen_ && c.state_ == S::kFullscreen && c.approved == 1);
    c.Request();
    assert(c.frame.host.requests == 1);
    assert(c.state_ == S::kFullscreen && c.approved == 2); }
  { Controller c; c.DidEnterFullscreen(); c.state_=S::kExitingFullscreen;
    c.Request();
    assert(c.state_ == S::kReenteringFullscreen);
    c.Reply(false);
    assert(c.state_ == S::kExitingFullscreen && c.rejected == 1);
    c.DidExitFullscreen();
    assert(!c.browser_fullscreen_ && c.state_ == S::kInitial && c.approved == 0); }
  { Controller c; c.DidEnterFullscreen(); c.state_=S::kExitingFullscreen;
    c.Request();
    assert(c.state_ == S::kReenteringFullscreen);
    c.DidExitFullscreen();
    assert(c.state_ == S::kEnteringFullscreen && !c.browser_fullscreen_);
    c.DidFailToEnterFullscreen();
    assert(c.state_ == S::kInitial && c.rejected == 1 && c.approved == 0); }
  { Controller c; c.Request(); c.Reply(true);
    c.DidFailToEnterFullscreen();
    assert(!c.browser_fullscreen_ && c.state_ == S::kInitial && c.rejected == 1);
    assert(c.pending_frames_->empty() && c.approved == 0);
    c.Request(); c.Reply(true);
    c.DidEnterFullscreen();
    assert(c.state_ == S::kFullscreen && c.approved == 1 && c.rejected == 1); }
  { Controller c; c.Request(); c.Reply(true);
    c.DidEnterFullscreen(); c.DidExitFullscreen();
    assert(c.state_ == S::kInitial && !c.browser_fullscreen_ && c.approved == 1);
    c.Request(); c.Reply(true); c.DidEnterFullscreen();
    assert(c.state_ == S::kFullscreen && c.approved == 2); }
  { using E = RequestFullscreenError;
    LocalFrame frame;
    Document document{&frame};
    Screen current{1}, other{2}, invalid{-1};
    FullscreenOptions here{&current}, elsewhere{&other}, none{nullptr}, stale{&invalid};
    assert(Check(document,&elsewhere)==E::kNone);
    base::FeatureList::enabled=true;
    assert(Check(document,&elsewhere)==E::kNotGranted);
    assert(Check(document,&here)==E::kNone && Check(document,&none)==E::kNone);
    assert(Check(document,&stale)==E::kNone);
    assert(Check(document,&elsewhere,kForCrossProcessDescendant)==E::kNone);
    assert(Check(document,&elsewhere,kUnprefixed,E::kPermissionCheckFailed)==E::kPermissionCheckFailed);
    frame.display_id=2;
    assert(Check(document,&elsewhere)==E::kNone && Check(document,&here)==E::kNotGranted); }
  // A presents B. C then requests fullscreen inside B. Chromium grants
  // C and sends WillEnterFullscreen to each ancestor, without another resize.
  { Controller a,b,c;
    a.Request(); a.Reply(true);
    a.DidEnterFullscreen(); b.DidEnterFullscreen(); c.DidEnterFullscreen();
    assert(a.state_==S::kFullscreen && b.state_==S::kInitial && c.state_==S::kInitial);
    c.Request();
    assert(c.frame.host.requests==1 && c.approved==0);
    c.Reply(true);
    b.Request(kForCrossProcessDescendant);
    a.Request(kForCrossProcessDescendant);
    assert(b.state_==S::kFullscreen && b.approved==1 && b.pending_frames_->empty());
    assert(b.frame.host.requests==0 && a.frame.host.requests==1 && c.frame.host.requests==1);
    assert(a.approved==2 && c.approved==1);
    b.DidExitFullscreen();
    assert(b.state_==S::kInitial && !b.browser_fullscreen_); }
  // First presentation still needs a visual grant, even for an ancestor.
  { Controller b; b.Request(kForCrossProcessDescendant);
    assert(b.state_==S::kEnteringFullscreen && b.approved==0 && b.frame.host.requests==0);
    b.DidEnterFullscreen();
    assert(b.approved==1 && b.pending_frames_->empty()); }
  // An outstanding exit needs a fresh grant before re-entering.
  { Controller b; b.DidEnterFullscreen(); b.state_=S::kExitingFullscreen;
    b.Request(kForCrossProcessDescendant);
    assert(b.state_==S::kReenteringFullscreen && b.approved==0 && b.frame.host.requests==0);
    b.DidExitFullscreen(); b.DidFailToEnterFullscreen();
    assert(b.rejected==1 && b.pending_frames_->empty()); }
  // A descendant notification cannot authorize a pending local request.
  { Controller b; b.DidEnterFullscreen();
    b.Request(); b.Request(kForCrossProcessDescendant);
    assert(b.approved==0 && b.frame.host.requests==1);
    b.Reply(false);
    assert(b.rejected==1 && b.approved==0 && b.state_==S::kInitial); }
  std::cout << "16 fullscreen presentation/approval state cases passed\n";
}
""".replace("__STATE__", state).replace("__METHODS__", "\n".join(methods))
    fixture = fixture.replace("__DISPLAY_RULE__", display_rule).replace("__DISPLAY_CHECK__", display_check)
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

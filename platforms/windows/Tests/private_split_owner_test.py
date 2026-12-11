"""Run private Split capture/commit methods against controlled native peers.

The actual owning methods are compiled; this does not qualify WinUI, Chromium
rendering, real pointer capture, or Windows device behavior.
"""

import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]


def method(source: str, name: str) -> str:
    start = source.index(f"inline {name}")
    opening = source.index("{", start)
    depth = 1
    end = opening + 1
    while depth:
        depth += (source[end] == "{") - (source[end] == "}")
        end += 1
    return source[start:end].removeprefix("inline ")


def main() -> None:
    source = (ROOT / "platforms/windows/chromium/pinned_private_split.h").read_text()
    bodies = "\n".join(
        method(source, name)
        for name in (
            "bool PinnedPrivatePage::SplitRow(",
            "bool PinnedPrivatePage::BeginSplitGesture(",
            "bool PinnedPrivatePage::MatchSplitGesture(",
            "bool PinnedPrivatePage::CommitSplitDrop(",
            "void PinnedPrivatePage::CancelSplit(",
        )
    )
    harness = r"""
#include <cassert>
#include <cstdint>
#include <map>
#include <optional>
using HWND = int;
int capture = 5;
int GetCapture() { return capture; }
namespace base {
struct Uuid { int value = 0; bool is_valid() const { return value > 0; }
  auto operator<=>(const Uuid&) const = default; };
}
struct Frame {};
struct Document { Frame* frame; Frame* AsRenderFrameHostIfValid() const { return frame; } };
struct Page {
  Frame frame;
  bool crashed = false, pending = false;
  bool IsCrashed() const { return crashed; }
  Frame* GetPrimaryMainFrame() { return &frame; }
  Page& GetController() { return *this; }
  void* GetPendingEntry() { return pending ? this : nullptr; }
};
struct WeakPage { Page* page = nullptr; Page* get() const { return page; } };
struct Bounds { int width = 900; auto operator<=>(const Bounds&) const = default; };
struct Board { Bounds bounds; Bounds GetLocalBounds() const { return bounds; } };
struct Tabs {
  struct Entry { base::Uuid id; Page* page; };
  Entry entry{{1}, nullptr};
  base::Uuid selection{1};
  int origins = 0, cancellations = 0, restores = 0;
  Page* Page(base::Uuid id) { return id == entry.id ? entry.page : nullptr; }
  std::optional<base::Uuid> selected_id() const { return selection; }
  bool CaptureSplitOrigin(base::Uuid id) { ++origins; return id == entry.id; }
  bool RestoreSplit() { ++restores; return true; }
  void CancelSplit() { ++cancellations; }
};
struct Api {
  uint64_t expected = 7;
  bool private_captured(HWND, uint64_t, void*, uint64_t serial, HWND current, bool released) const {
    return serial == expected && (released ? current == 0 : current == 5);
  }
};
struct Widget {};
struct Key { HWND window = 1; uint64_t generation = 3; };
struct PinnedPrivatePage {
  bool available = true, owned = true, saves = true;
  int commits = 0;
  Widget widget;
  Widget* widget_ = &widget;
  Board board;
  Board* split_board_ = &board;
  Tabs tabs;
  Tabs* tabs_ = &tabs;
  Api api;
  Api* split_ui_ = &api;
  void* split_ui_context_ = nullptr;
  Key key_;
  std::map<base::Uuid,uint64_t> split_rows_{{{1},11}};
  struct SplitGesture {
    uint64_t serial, ticket; base::Uuid source; Document document; WeakPage page;
    base::Uuid selected; Bounds bounds; bool released = false;
  };
  std::optional<SplitGesture> split_gesture_;
  bool SplitAvailable() const { return available; }
  bool IsOwnedWindow() const { return owned; }
  bool CommitSplitAction(uint64_t token) { assert(token == 19); ++commits; return saves; }
  bool SplitRow(const base::Uuid&,uint64_t) const;
  bool BeginSplitGesture(const base::Uuid&,uint64_t,uint64_t,bool);
  bool MatchSplitGesture(uint64_t,bool) const;
  bool CommitSplitDrop(uint64_t,uint64_t);
  void CancelSplit(uint64_t);
};
"""
    # The controlled peers provide the exact platform methods used by the
    # production bodies; no production algorithm is rewritten in this fixture.
    harness = harness.replace("struct Frame {};", "struct Document;\nstruct Frame { Document GetWeakDocumentPtr(); };")
    harness = harness.replace("struct Page {", "struct WeakPage;\nstruct Page {")
    harness = harness.replace("  Page& GetController()", "  WeakPage GetWeakPtr();\n  Page& GetController()")
    harness += bodies
    harness += r"""
Document Frame::GetWeakDocumentPtr() { return {this}; }
WeakPage Page::GetWeakPtr() { return {this}; }
int main() {
  Page page;
  PinnedPrivatePage owner;
  owner.tabs.entry.page = &page;
  assert(!owner.BeginSplitGesture({1},12,7,false));
  assert(!owner.BeginSplitGesture({1},11,7,true));
  assert(owner.BeginSplitGesture({1},11,7,false));
  assert(owner.tabs.origins == 1 && owner.tabs.Page({1}) == &page);
  assert(owner.MatchSplitGesture(7,false));
  assert(!owner.MatchSplitGesture(8,false));
  owner.tabs.selection = {2};
  assert(!owner.MatchSplitGesture(7,false));
  owner.tabs.selection = {1};
  owner.board.bounds.width++;
  assert(!owner.MatchSplitGesture(7,false));
  owner.board.bounds.width--;
  page.pending = true;
  assert(!owner.MatchSplitGesture(7,false));
  page.pending = false;
  Frame replacement;
  owner.split_gesture_->document.frame = &replacement;
  assert(!owner.MatchSplitGesture(7,false));
  owner.split_gesture_->document.frame = &page.frame;
  capture = 0;
  assert(owner.MatchSplitGesture(7,true));
  assert(!owner.CommitSplitDrop(7,19));
  owner.split_gesture_->released = true;
  owner.split_gesture_->ticket = 19;
  assert(!owner.CommitSplitDrop(8,19) && owner.commits == 0);
  capture = 5;
  assert(!owner.CommitSplitDrop(7,19) && owner.commits == 0);
  capture = 0;
  assert(owner.CommitSplitDrop(7,19) && owner.commits == 1 && !owner.split_gesture_);
  assert(owner.tabs.Page({1}) == &page && owner.tabs.restores == 0);
  capture = 5;
  assert(owner.BeginSplitGesture({1},11,7,false));
  owner.split_gesture_->released = true; owner.split_gesture_->ticket = 19;
  owner.saves = false; capture = 0;
  assert(!owner.CommitSplitDrop(7,19) && owner.tabs.restores == 1);
  assert(owner.tabs.Page({1}) == &page);
  capture = 5;
  assert(owner.BeginSplitGesture({1},11,7,false));
  owner.CancelSplit(8);
  assert(owner.split_gesture_ && owner.tabs.cancellations == 0);
  owner.CancelSplit(7);
  assert(!owner.split_gesture_ && owner.tabs.cancellations == 1 && owner.tabs.restores == 2);
  owner.CancelSplit(0);
  assert(owner.tabs.cancellations == 2 && owner.tabs.restores == 2);
  owner.available = false;
  assert(!owner.BeginSplitGesture({1},11,7,false));
}
"""
    with tempfile.TemporaryDirectory(prefix="aven-private-split-test-") as directory:
        directory = Path(directory)
        cpp = directory / "owner.cpp"
        binary = directory / "owner"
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
    print("private_split_owner=capture_affinity_commit_refusal_continuity_passed")


if __name__ == "__main__":
    main()

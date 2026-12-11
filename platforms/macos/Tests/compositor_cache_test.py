"""Exercise the patched Chromium cache state methods with isolated lifecycle peers."""

import hashlib
import json
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]


def main():
    lock = json.loads((ROOT / "platforms/macos/chromium/lock.json").read_text())
    source = (
        ROOT / ".local/engines" / lock["commit"] / "src/content/browser/renderer_host/browser_compositor_view_mac.mm"
    )
    text = source.read_text()
    names = [
        "SetViewVisible",
        "SetPreserveCompositorOnHide",
        "UpdateState",
        "InvalidateLocalSurfaceIdOnEviction",
        "DidNavigateMainFramePreCommit",
        "DelegatedFrameHostIsVisible",
    ]
    methods = []
    for name in names:
        result = "bool" if name == "DelegatedFrameHostIsVisible" else "void"
        start = text.index(result + " BrowserCompositorMac::" + name + "(")
        end = text.index("\n}", start) + 2
        methods.append(text[start:end].replace("BrowserCompositorMac::", ""))
    assert "preserve_compositor_on_hide_" in methods[1], "Prepare the current licensed patch first"
    fixture = r"""
#include <cassert>
#include <functional>
#include <initializer_list>
#include <iostream>
#include <memory>
namespace content {
struct Layer {
  bool visible = true;
  std::function<void(bool)> changed;
  void SetVisible(bool value) { if (changed) changed(value); visible = value; }
};
struct Frame { bool empty = false; bool IsEmpty() const { return empty; } };
struct Compositor {
  static int next;
  int id = ++next, suspends = 0, resumes = 0;
  bool suspended = false, ready = true;
  void Suspend() { assert(!suspended); suspended = true; ++suspends; }
  void Unsuspend() { assert(suspended); suspended = false; ++resumes; }
};
int Compositor::next = 0;
struct DelegatedFrameHost {
  enum class HiddenCause { kOther };
  bool saved = true, visible = false;
  int shown = 0, navigation = 0;
  std::function<bool()> can_embed;
  bool HasSavedFrame() const { return saved; }
  void WasShown(int, int, std::initializer_list<int>) {
    assert(!can_embed || can_embed()); visible = true; ++shown;
  }
  void WasHidden(HiddenCause) { visible = false; }
  void DidNavigateMainFramePreCommit() { ++navigation; saved = false; }
};
struct Allocator { bool valid = true; void Invalidate() { valid = false; } };
class BrowserCompositorMac {
 public:
  enum State { HasOwnCompositor, HasNoCompositor, UseParentLayerCompositor };
  State state_ = HasNoCompositor;
  void* parent_ui_layer_ = nullptr;
  bool render_widget_host_is_hidden_ = true;
  bool preserve_compositor_on_hide_ = false, compositor_suspended_ = false;
  int dfh_size_dip_ = 1;
  Allocator dfh_local_surface_id_allocator_;
  Frame frame;
  std::unique_ptr<Layer> root_layer_ = std::make_unique<Layer>();
  std::unique_ptr<Compositor> recyclable_compositor_;
  std::unique_ptr<DelegatedFrameHost> delegated_frame_host_ = std::make_unique<DelegatedFrameHost>();
  BrowserCompositorMac() {
    delegated_frame_host_->can_embed = [this] { return DelegatedFrameHostIsVisible(); };
  }
  int GetRendererLocalSurfaceId() { return 1; }
  const Frame* GetLastCALayerParams() {
    return recyclable_compositor_ && recyclable_compositor_->ready ? &frame : nullptr;
  }
  // Model only the existing allocation boundary; cache decisions below are actual source.
  void TransitionToState(State next) {
    if (state_ == next) return;
    recyclable_compositor_.reset(); compositor_suspended_ = false; state_ = next;
    if (next == HasOwnCompositor) {
      recyclable_compositor_ = std::make_unique<Compositor>();
      delegated_frame_host_->WasShown(1, 1, {});
    } else { delegated_frame_host_->WasHidden(DelegatedFrameHost::HiddenCause::kOther); }
  }
__METHODS__
  void Show() { SetViewVisible(true); render_widget_host_is_hidden_ = false; UpdateState(); }
  void Hide() { SetViewVisible(false); render_widget_host_is_hidden_ = true; UpdateState(); }
};
}
int main() {
 using C = content::BrowserCompositorMac;
 { C c; c.Show(); c.Hide(); assert(c.state_ == C::HasNoCompositor); }
 { C c; c.SetPreserveCompositorOnHide(true); assert(!c.recyclable_compositor_); }
 { C c; c.Show(); c.SetPreserveCompositorOnHide(true);
   int id = c.recyclable_compositor_->id, shown = c.delegated_frame_host_->shown;
   c.root_layer_->changed = [&](bool visible) { if (!visible) assert(c.recyclable_compositor_->suspended); };
   c.Hide(); assert(c.recyclable_compositor_->id == id && c.compositor_suspended_);
   assert(!c.delegated_frame_host_->visible && !c.root_layer_->visible);
   assert(!c.DelegatedFrameHostIsVisible());
   c.Hide(); assert(c.recyclable_compositor_->suspends == 1);
   c.Show(); assert(c.recyclable_compositor_->id == id && !c.compositor_suspended_);
   assert(c.delegated_frame_host_->visible && c.delegated_frame_host_->shown == shown + 1);
   assert(c.recyclable_compositor_->resumes == 1);
   assert(c.DelegatedFrameHostIsVisible());
   c.root_layer_->changed = {}; c.Hide(); c.SetPreserveCompositorOnHide(false);
   assert(!c.recyclable_compositor_ && !c.compositor_suspended_);
   c.SetPreserveCompositorOnHide(true); assert(!c.recyclable_compositor_);
   c.Show(); assert(c.recyclable_compositor_->id != id);
 }
 { C c; c.SetPreserveCompositorOnHide(true); c.Show(); c.Hide();
   c.InvalidateLocalSurfaceIdOnEviction();
   assert(!c.recyclable_compositor_ && !c.dfh_local_surface_id_allocator_.valid);
   c.UpdateState(); assert(!c.recyclable_compositor_);
 }
 { C c; c.SetPreserveCompositorOnHide(true); c.Show(); int id = c.recyclable_compositor_->id;
   c.InvalidateLocalSurfaceIdOnEviction(); assert(c.recyclable_compositor_->id == id);
 }
 { C c; c.SetPreserveCompositorOnHide(true); c.Show(); c.Hide();
   c.DidNavigateMainFramePreCommit(); assert(!c.recyclable_compositor_);
   assert(c.delegated_frame_host_->navigation == 1);
 }
 { C c; c.SetPreserveCompositorOnHide(true); c.Show(); int id = c.recyclable_compositor_->id;
   c.DidNavigateMainFramePreCommit(); assert(c.recyclable_compositor_->id == id);
 }
 { C c; c.SetPreserveCompositorOnHide(true); c.Show(); c.delegated_frame_host_->saved = false;
   c.Hide(); assert(!c.recyclable_compositor_); }
 { C c; c.SetPreserveCompositorOnHide(true); c.Show(); c.recyclable_compositor_->ready = false;
   c.Hide(); assert(!c.recyclable_compositor_); }
 { C c; c.SetPreserveCompositorOnHide(true); c.Show(); c.frame.empty = true;
   c.Hide(); assert(!c.recyclable_compositor_); }
 { C c; c.SetPreserveCompositorOnHide(true); c.Show(); c.Hide(); c.parent_ui_layer_ = &c;
   c.UpdateState(); assert(c.state_ == C::UseParentLayerCompositor && !c.compositor_suspended_);
   assert(!c.recyclable_compositor_); }
 std::cout << "PASS: cache opt-in, cold/empty refusal, suspend-before-hide, stable reuse, relock, detach, eviction, navigation and parent-host lifecycle\n";
}
"""
    with tempfile.TemporaryDirectory(prefix="aven-compositor-state-") as directory:
        cpp, binary = Path(directory) / "cache.cc", Path(directory) / "cache"
        cpp.write_text(fixture.replace("__METHODS__", "\n".join(methods)))
        subprocess.run(
            [
                "xcrun",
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
    print("Actual method SHA256:", hashlib.sha256("\n".join(methods).encode()).hexdigest())


if __name__ == "__main__":
    main()

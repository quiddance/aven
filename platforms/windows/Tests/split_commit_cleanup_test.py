"""Actual drag cleanup prefix and controlled SetRows publication boundary.

This peer excludes HideDrag geometry and the rest of WinUI publication. It is
not mounted UI, real capture/focus, or proof of the observed release's cause.
"""

import importlib.util
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
SPEC = importlib.util.spec_from_file_location("split_cleanup_peers", Path(__file__).with_name("glance_links_test.py"))
PEER = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PEER)


class SplitCommitCleanupTests(unittest.TestCase):
    def test_actual_cleanup_prefix_preserves_commit_and_explicit_cancellation(self):
        source = (ROOT / "platforms/windows/WinUI/SidebarSpaces.h").read_text()
        hide = PEER.method(source, "void HideDrag(")
        hide = hide[: hide.index("    if (!keep_preview)")]
        self.assertTrue(hide.endswith("      split_drop_.cancel(drag_->serial);\n"))
        hide += "    (void)animate; (void)keep_preview;\n  }"
        cancel = PEER.method(source, "bool CancelDrag(")
        end = PEER.method(source, "void EndDrag(")
        end = end[: end.index("    if (!animate)")] + "    drag_.reset();\n  }"
        settling = re.search(r"    const bool settling_drag = [^;]+;", source).group()
        publication = re.search(
            r"      if \(!settling_drag \|\| mode_changed \|\| !same_owner\)\n"
            r"        CancelDrag\(\);\n      EndDrag\(false, keep_preview\);",
            source,
        ).group()
        guard = "if (split_drop_.cancel && (!drag_->split_committing || drag_->canceled))"
        self.assertEqual(hide.count(guard), 1)
        board_start = source.rfind(
            "            drag_->committing = true;", 0, source.index("            const bool eligible = !GetCapture()")
        )
        board = source[board_start : source.index("\n          });", board_start)]
        placement_start = source.index("          drag_->committing = true;\n          bool committed = false;")
        placement = source[
            placement_start : source.index(
                "\n          if (lifetime.expired() || split_transaction || !committed", placement_start
            )
        ]

        def peer(name, old=False):
            prefix = hide.replace(guard, "if (split_drop_.cancel)") if old else hide
            publish = (
                publication.replace("!settling_drag || mode_changed || !same_owner", "!settling_drag")
                if old
                else publication
            )
            return (
                "struct "
                + name
                + r""" {
 std::shared_ptr<int>lifetime_=std::make_shared<int>(0);
 struct Drag{bool started=true,canceled=false,committing=false,split_committing=false,finishing=true,released=true;uint64_t serial=7;std::optional<int>split_source;};
 std::optional<Drag>drag_{std::in_place};bool committed_preview_=false;
 struct WindowCallbacks{void*context=nullptr;std::function<void(void*,int,uint64_t)>cancel;}window_drag_callbacks_;
 struct SplitCallbacks{std::function<void(uint64_t)>cancel;std::function<bool(uint64_t,uint64_t)>commit;}split_drop_;
 int window_drag_owner_=1,window_drag_decision_=9,native_cancels=0,window_cancels=0,ghost_hides=0;
 bool canceled_seen=false,marker_seen=false,native_marker_seen=false,eligible=true;int split_commits=0,other_commits=0;std::function<bool()>on_split_commit,on_other_commit;std::function<void()>on_eligibility;std::function<bool(uint64_t)>commit_pinned_placement_;std::unique_ptr<int>window_preview_=std::make_unique<int>(42);std::function<void()>on_window_cancel;
 """
                + name
                + r"""(){
  split_drop_.cancel=[this](uint64_t){++native_cancels;canceled_seen|=drag_&&drag_->canceled;native_marker_seen|=drag_&&drag_->split_committing;};
  split_drop_.commit=[this](uint64_t,uint64_t){++split_commits;marker_seen|=drag_&&drag_->split_committing;return on_split_commit?on_split_commit():true;};
  commit_pinned_placement_=[this](uint64_t){++other_commits;marker_seen|=drag_&&drag_->split_committing;return on_other_commit?on_other_commit():true;};
  window_drag_callbacks_.cancel=[this](void*,int,uint64_t){++window_cancels;if(auto call=std::exchange(on_window_cancel,{}))call();};
 }
 void StopDragScroll(){}
 bool CancelBranchPress(){return false;}
 void HideGhost(){++ghost_hides;}
 bool CurrentDragSourceControl(){if(on_eligibility)on_eligibility();return eligible;}
"""
                + prefix
                + "\n"
                + cancel
                + "\n"
                + end
                + "\n void BoardCommit(){const auto lifetime=std::weak_ptr<int>(lifetime_);const auto serial=drag_->serial;const uint64_t split_ticket=9;\n"
                + board
                + "\n }\n"
                + " void PlacementCommit(bool split_transaction){const auto lifetime=std::weak_ptr<int>(lifetime_);const auto serial=drag_->serial;const uint64_t placement=9;\n"
                + placement
                + "\n }\n"
                + "\n void Publish(bool mode_changed,bool same_owner,bool preserve_drag=false){\n"
                + settling
                + "\n    (void)mode_changed;(void)same_owner;\n"
                + "    if(drag_&&!preserve_drag){bool keep_preview=false;\n"
                + publish
                + "\n    }\n }\n};\n"
            )

        cpp = (
            r"""
#include <cassert>
#include <cstdint>
#include <functional>
#include <initializer_list>
#include <memory>
#include <optional>
#include <utility>
#include <stdexcept>
int capture=0;int GetCapture(){return capture;}
"""
            + peer("Sidebar")
            + peer("OldSidebar", old=True)
            + r"""
int main(){
 // Only the actual Split callbacks mark their reentrant publication interval.
 {Sidebar s;s.on_split_commit=[&]{assert(s.drag_->split_committing);s.Publish(false,true);return true;};s.BoardCommit();assert(!s.drag_&&s.split_commits==1&&s.marker_seen&&!s.native_cancels);}
 {OldSidebar s;s.on_split_commit=[&]{s.Publish(false,true);return true;};s.BoardCommit();assert(!s.drag_&&s.native_cancels==1&&!s.canceled_seen);}
 {Sidebar s;s.on_split_commit=[&]{assert(s.drag_->split_committing);s.Publish(false,true);return true;};s.PlacementCommit(true);assert(!s.drag_&&s.split_commits==1&&s.marker_seen&&!s.native_cancels);}
 // Generic window/ordinary-placement committing must still retire old previews.
 {Sidebar s;s.drag_->committing=true;s.Publish(false,true);assert(!s.drag_&&s.native_cancels==1);}
 {Sidebar s;s.on_other_commit=[&]{assert(!s.drag_->split_committing);s.Publish(false,true);return true;};s.PlacementCommit(false);assert(!s.drag_&&s.other_commits==1&&!s.marker_seen&&s.native_cancels==1);}
 // A surviving callback clears the marker before ordinary EndDrag cleanup.
 {Sidebar s;s.BoardCommit();assert(!s.drag_&&s.marker_seen&&s.native_cancels==1&&!s.native_marker_seen);}
 {Sidebar s;s.PlacementCommit(true);assert(!s.drag_&&s.marker_seen&&s.native_cancels==1&&!s.native_marker_seen);}
 for(bool held:{false,true}){Sidebar s;s.eligible=false;capture=held?1:0;s.BoardCommit();assert(!s.drag_&&!s.split_commits&&s.native_cancels==1&&!s.native_marker_seen);}capture=0;
 {Sidebar s;s.drag_->released=false;s.HideDrag();assert(s.native_cancels==1&&!s.canceled_seen);}
 // Explicit cancellation and invalidated ownership still cancel during Split callbacks.
 {Sidebar s;s.on_split_commit=[&]{s.drag_->split_source=1;assert(s.CancelDrag());return false;};s.BoardCommit();assert(!s.drag_&&s.native_cancels>0&&s.canceled_seen);}
 for(bool changedMode:{false,true}){Sidebar s;s.on_split_commit=[&]{s.Publish(changedMode,changedMode);return false;};s.BoardCommit();assert(!s.drag_&&s.native_cancels>0&&s.canceled_seen);}
 // Board exceptions clear the same live marker; existing placement catch also cleans up.
 {Sidebar s;s.on_split_commit=[]()->bool{throw std::runtime_error("fixture");};try{s.BoardCommit();assert(false);}catch(const std::runtime_error&){}assert(!s.drag_&&s.native_cancels==1&&!s.native_marker_seen);}
 {Sidebar s;s.on_split_commit=[]()->bool{throw std::runtime_error("fixture");};try{s.PlacementCommit(true);assert(false);}catch(const std::runtime_error&){}assert(!s.drag_&&s.native_cancels==1&&!s.native_marker_seen);}
 // Eligibility and callback reentry never mark, clear, or end a replacement serial.
 {Sidebar s;s.on_eligibility=[&]{s.drag_->serial=8;};s.BoardCommit();assert(s.drag_&&s.drag_->serial==8&&!s.drag_->split_committing&&!s.split_commits&&!s.native_cancels);}
 {Sidebar s;s.on_eligibility=[&]{s.drag_.reset();};s.BoardCommit();assert(!s.drag_&&!s.split_commits&&!s.native_cancels);}
 {Sidebar s;s.on_split_commit=[&]{s.drag_.emplace();s.drag_->serial=8;return true;};s.BoardCommit();assert(s.drag_&&s.drag_->serial==8&&!s.drag_->split_committing&&!s.native_cancels);}
 {Sidebar s;s.on_window_cancel=[&]{s.drag_->serial=8;};s.HideDrag();assert(!s.native_cancels&&s.window_preview_&&s.window_drag_decision_==9&&s.drag_->serial==8);}
 {Sidebar s;s.on_window_cancel=[&]{s.lifetime_.reset();};s.HideDrag();assert(!s.native_cancels&&s.window_preview_&&s.window_drag_decision_==9);}
 {Sidebar s;s.drag_->started=false;s.HideDrag();assert(!s.native_cancels&&!s.window_cancels);}
 {Sidebar s;s.drag_->committing=true;s.Publish(false,true,true);assert(s.drag_&&!s.native_cancels&&!s.window_cancels);}
}
"""
        )
        PEER.BASE.LinksSettingsTests.compile_run(self, cpp)


if __name__ == "__main__":
    unittest.main()

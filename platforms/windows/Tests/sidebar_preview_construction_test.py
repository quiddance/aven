"""Actual preview aggregates with tracked UI boundaries; no WinUI runtime load."""

import importlib.util
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
SPEC = importlib.util.spec_from_file_location("preview_peers", Path(__file__).with_name("glance_links_test.py"))
PEER = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PEER)


class SidebarPreviewConstructionTests(unittest.TestCase):
    def test_actual_preview_defaults_moves_and_empty_optional_failures(self):
        source = (ROOT / "platforms/windows/WinUI/SidebarSpaces.h").read_text()
        face = PEER.method(source, "struct SplitJoinFace {") + ";"
        joined = PEER.method(source, "struct SplitJoinPreview {") + ";"
        window = PEER.method(source, "struct WindowPreview {") + ";"
        ensure = PEER.method(source, "void EnsureWindowPreview()")
        ensure = ensure[: ensure.index("    auto& visual")] + "  }"
        # During author-only review, exercise the exact proposed token in RAM.
        ensure = ensure.replace("window_preview_.emplace();", "window_preview_.emplace(WindowPreview{});")
        self.assertEqual(ensure.count("window_preview_.emplace(WindowPreview{});"), 1)
        start = source.index("      split_join_preview_.emplace(")
        statement = source[start : source.index(";", start) + 1]
        self.assertTrue(source[:start].endswith("      HideSplitJoin();\n"))
        statement = statement.replace(
            "split_join_preview_.emplace();", "split_join_preview_.emplace(SplitJoinPreview{});"
        )
        self.assertEqual(statement.strip(), "split_join_preview_.emplace(SplitJoinPreview{});")
        code = (
            r"""
#include <cassert>
#include <cstddef>
#include <cstdint>
#include <map>
#include <optional>
#include <string>
#include <type_traits>
#include <utility>
#include <vector>
struct ActivationFailure {};
struct Tracked {
  static inline int attempts=0, fail_at=0, activated=0, moves=0, copies=0, released=0, nulls=0;
  static inline std::map<int,int> refs;
  int id=0;
  Tracked() {
    if (++attempts==fail_at) throw ActivationFailure{};
    id=++activated;refs[id]=1;
  }
  Tracked(std::nullptr_t) noexcept { ++nulls; }
  Tracked(const Tracked& other):id(other.id) { ++copies;if(id)++refs[id]; }
  Tracked(Tracked&& other) noexcept:id(std::exchange(other.id,0)) { ++moves; }
  ~Tracked() { if(id&&!--refs.at(id)){refs.erase(id);++released;} }
  explicit operator bool() const { return id!=0; }
  static void Reset(int fail=0) {
    assert(refs.empty());attempts=activated=moves=copies=released=nulls=0;fail_at=fail;
  }
};
using Grid=Tracked;using TextBlock=Tracked;using Border=Tracked;
using FontIcon=Tracked;using ImageBrush=Tracked;using Canvas=Tracked;using TranslateTransform=Tracked;
namespace Microsoft::UI::Xaml::Media::Animation { using Storyboard=Tracked; }
struct Pane {};struct TabVisual {};
template<class T>struct weak_ref { T get() const noexcept { return T{nullptr}; } };
class PreviewOwner {
"""
            + face
            + joined
            + window
            + r"""
  std::optional<WindowPreview> window_preview_;
  std::optional<SplitJoinPreview> split_join_preview_;
  // UI hide/publication is outside this constructor peer. Its owning call site
  // completes HideSplitJoin/reset before the extracted emplacement statement.
  void HideSplitJoin() { split_join_preview_.reset(); }
"""
            + ensure
            + "\n  void MakeJoin() { HideSplitJoin();\n"
            + statement
            + r"""
  }
  static void WindowDefaults(const WindowPreview& p) {
    assert(p.root&&p.title&&p.page&&!p.fallback&&p.image);
    assert(p.root.id==1&&p.title.id==2&&p.page.id==3&&p.image.id==4);
  }
  static void JoinDefaults(const SplitJoinPreview& p) {
    assert(p.anchor.empty()&&p.ticket==0&&p.position==0&&p.target_opacity==1);
    assert(!p.target.get()&&p.strip&&p.faces.empty());
  }
 public:
  static void Check() {
    static_assert(std::is_nothrow_move_constructible_v<WindowPreview>);
    static_assert(std::is_nothrow_move_constructible_v<SplitJoinPreview>);
    Tracked::Reset();
    { WindowPreview direct;WindowDefaults(direct);assert(Tracked::activated==4&&Tracked::nulls==1); }
    assert(Tracked::moves==0&&Tracked::copies==0&&Tracked::released==4&&Tracked::refs.empty());
    Tracked::Reset();
    {
      PreviewOwner owner;owner.EnsureWindowPreview();WindowDefaults(*owner.window_preview_);
      assert(Tracked::activated==4&&Tracked::attempts==4&&Tracked::nulls==1);
      assert(Tracked::moves==5&&Tracked::copies==0&&Tracked::released==0);
      owner.EnsureWindowPreview();WindowDefaults(*owner.window_preview_);
      assert(Tracked::activated==4&&Tracked::moves==5&&Tracked::nulls==1);
    }
    assert(Tracked::refs.empty()&&Tracked::released==4);
    for(int fail=1;fail<=4;++fail) {
      Tracked::Reset(fail);PreviewOwner owner;bool caught=false;
      try { owner.EnsureWindowPreview(); } catch(const ActivationFailure&) { caught=true; }
      assert(caught&&!owner.window_preview_&&Tracked::refs.empty());
      assert(Tracked::attempts==fail&&Tracked::activated==fail-1&&Tracked::released==fail-1);
      assert(Tracked::moves==0&&Tracked::copies==0);
    }
    Tracked::Reset();
    { SplitJoinPreview direct;JoinDefaults(direct);assert(Tracked::activated==1); }
    assert(Tracked::moves==0&&Tracked::copies==0&&Tracked::released==1&&Tracked::refs.empty());
    Tracked::Reset();
    {
      PreviewOwner owner;owner.MakeJoin();JoinDefaults(*owner.split_join_preview_);
      assert(Tracked::activated==1&&Tracked::moves==1&&Tracked::copies==0&&Tracked::released==0);
      auto& p=*owner.split_join_preview_;p.anchor="retained";p.ticket=17;p.position=2;p.target_opacity=.4;
      p.faces.emplace_back();int strip=p.strip.id,face=p.faces[0].root.id;
      SplitJoinPreview moved(std::move(p));
      assert(moved.anchor=="retained"&&moved.ticket==17&&moved.position==2&&moved.target_opacity==.4);
      assert(moved.strip.id==strip&&moved.faces.size()==1&&moved.faces[0].root.id==face&&Tracked::copies==0);
    }
    assert(Tracked::refs.empty()&&Tracked::released==Tracked::activated);
    Tracked::Reset(1);PreviewOwner owner;bool caught=false;
    try { owner.MakeJoin(); } catch(const ActivationFailure&) { caught=true; }
    assert(caught&&!owner.split_join_preview_&&Tracked::refs.empty()&&Tracked::activated==0);
  }
};
int main() { PreviewOwner::Check(); }
"""
        )
        PEER.BASE.LinksSettingsTests.compile_run(self, code)


if __name__ == "__main__":
    unittest.main()

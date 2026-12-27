"""Compile private board attachment/preview methods with explicit owned peers.

Stable WebView identity and pre-mutation refusal are checked here. Native Views,
Windows rendering, timer motion and physical interaction still need guest tests.
"""

import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]


def method(source: str, marker: str) -> str:
    start = source.index(marker)
    opening = source.index("{", start)
    depth = 1
    end = opening + 1
    while depth:
        depth += (source[end] == "{") - (source[end] == "}")
        end += 1
    return source[start:end]


def main() -> None:
    source = (ROOT / "platforms/windows/chromium/private_split_board.h").read_text()
    methods = "\n".join(
        method(source, marker)
        for marker in (
            "  views::WebView* selected_view() const",
            "  std::vector<content::WebContents::ScopedIgnoreInputEvents> HoldInput()",
            "  std::vector<std::unique_ptr<views::WebView::ScopedAxDisconnectLock>>\n  HoldAccessibility()",
            "  void Block(bool blocked)",
            "  bool Present(",
            "  bool Preview(",
            "  bool PreviewAdd(",
            "  void Detach(",
            "  void Apply(",
            "  void Arrange(",
        )
    )
    transition = method(
        (ROOT / "platforms/windows/chromium/window.cc").read_text(),
        "void PrivateSplitBoard::SetWebsiteFullscreen(",
    )
    methods += "\n" + transition.replace("PrivateSplitBoard::", "")
    frames = (
        (ROOT / "platforms/desktop/chromium/split_frames.h")
        .read_text()
        .replace('#include "ui/gfx/geometry/rect.h"', "")
    )
    harness = r"""
#include <algorithm>
#include <array>
#include <cassert>
#include <memory>
#include <optional>
#include <span>
#include <vector>
#include <utility>
namespace desktop::appearance { constexpr int kPageCornerRadius=6; }
namespace gfx {
struct RoundedCornersF { int radius; explicit RoundedCornersF(int radius):radius(radius){} };
struct Rect {
  int left=0,top=0,w=0,h=0;
  Rect()=default; Rect(int width,int height):w(width),h(height){}
  Rect(int x,int y,int width,int height):left(x),top(y),w(width),h(height){}
  int x() const{return left;} int y() const{return top;}
  int width() const{return w;} int height() const{return h;}
  auto operator<=>(const Rect&)const=default;
};
}
struct Profile{};
namespace content { struct WebContents; }
struct WeakPage {
  content::WebContents* value=nullptr;
  WeakPage()=default; WeakPage(std::nullptr_t){}
  WeakPage(content::WebContents* page):value(page){}
  content::WebContents* get()const{return value;}
  void reset(){value=nullptr;}
};
namespace content {
struct WebContents {
  struct ScopedIgnoreInputEvents {
    int* count=nullptr;
    explicit ScopedIgnoreInputEvents(int* value):count(value){++*count;}
    ScopedIgnoreInputEvents(ScopedIgnoreInputEvents&& other)noexcept:count(std::exchange(other.count,nullptr)){}
    ScopedIgnoreInputEvents& operator=(ScopedIgnoreInputEvents&&)=delete;
    ~ScopedIgnoreInputEvents(){if(count)--*count;}
  };
  Profile* context; bool destroyed=false; int input=0;
  ScopedIgnoreInputEvents IgnoreInputEvents(std::nullopt_t){return ScopedIgnoreInputEvents(&input);}
  Profile* GetBrowserContext()const{return context;}
  bool IsBeingDestroyed()const{return destroyed;}
  WeakPage GetWeakPtr(){return {this};}
};
}
namespace views {
inline std::unique_ptr<int> CreateRoundedRectBorder(int,int,int){return std::make_unique<int>(0);}
struct View {
  bool visible=false; int changes=0;
  gfx::Rect bounds;
  void SetVisible(bool value){visible=value;}
  bool GetVisible()const{return visible;}
  void SetBorder(std::unique_ptr<int>){ }
  void SetText(const char16_t*){ }
  void SetBoundsRect(gfx::Rect value){bounds=value;}
  gfx::Rect GetLocalBounds()const{return {bounds.w,bounds.h};}
};
struct WebView : View {
  int radius=6;
  WebView* layer(){return this;}
  void SetRoundedCornerRadius(gfx::RoundedCornersF corner){radius=corner.radius;}
  struct ScopedAxDisconnectLock {
    int* count; explicit ScopedAxDisconnectLock(int* value):count(value){++*count;}
    ~ScopedAxDisconnectLock(){--*count;}
  };
  int ax_count=0; bool refuse_ax=false;
  std::unique_ptr<ScopedAxDisconnectLock> DisconnectWebContentsAccessibility(){
    return refuse_ax?nullptr:std::make_unique<ScopedAxDisconnectLock>(&ax_count);
  }
  content::WebContents* page=nullptr;
  content::WebContents* web_contents()const{return page;}
  void SetWebContents(content::WebContents* value){if(page!=value)++changes;page=value;}
};
}
"""
    harness += frames
    resizing = (ROOT / "platforms/desktop/chromium/split_resizing.h").read_text()
    harness += "\n#include <cmath>\nnamespace aven {\n"
    harness += resizing[resizing.index("struct SplitSizing {") : resizing.index("struct SplitDivider {")]
    harness += r"""
struct Board {
  bool website_fullscreen_=false;
  SplitSizing sizing_;
  struct ProfileRef { Profile* value; Profile& operator*()const{return *value;} } profile_;
  struct Slot {
    views::View* frame; views::WebView* web; views::View* selection;
    std::unique_ptr<views::WebView::ScopedAxDisconnectLock> ax;
    std::optional<content::WebContents::ScopedIgnoreInputEvents> input;
  };
  std::array<views::View,4> frame_storage;
  std::array<views::WebView,4> web_storage;
  std::array<views::View,4> selection_storage;
  std::array<Slot,4> slots_;
  views::View placeholder_storage;
  views::View* placeholder_=&placeholder_storage;
  std::vector<size_t> order_;
  std::optional<SplitLayout> layout_;
  WeakPage selected_;
  bool has_selection_=false,blocked_=false,adding_=false;
  gfx::Rect bounds_;
  struct {
    views::View* selected=nullptr;
    gfx::Rect last{};
    int count=0;
    explicit operator bool()const{return selected != nullptr;}
    void Run(){last=selected->bounds;++count;}
  } reader_layout_;
  struct Lifetime { bool GetWeakPtr()const{return true;} } weak_;
  std::array<gfx::Rect,kSplitLimit> target;

  Board(Profile& profile):profile_{&profile}{
    for(size_t i=0;i<4;++i){slots_[i].frame=&frame_storage[i];slots_[i].web=&web_storage[i];slots_[i].selection=&selection_storage[i];}
  }
  struct{int stops=0;void Stop(){++stops;}}motion_;
  bool animated=false;
  void Animate(const std::array<gfx::Rect,kSplitLimit>& frames,bool animate){target=frames;animated=animate;}
  gfx::Rect GetLocalBounds()const{return {900,600};}
"""
    harness += methods + "\n};\n}\n"
    winui = ROOT / "platforms/windows/WinUI"
    surface = method((winui / "PrivateSplitSurface.h").read_text(), "  bool Update(")
    window = (winui / "PrivateWindow.h").read_text()
    activation = method(window, "    window_.Activated(")
    guard = activation[activation.index("        if (!self->window_") : activation.index("        if (args.")]
    harness += (
        r"""
struct PrivateStartup {
  bool window_ = true, close_queued_ = false, application_quit_key_ = false;
  int themes = 0;
  void Activated() {
    auto* self = this;
"""
        + guard
        + r"""
    ++themes;
  }
  struct Root { bool attached = false; bool XamlRoot() { return attached; } } root_;
  struct Controls {
    bool cleared = false;
    void ClearControls() { cleared = true; }
    bool UpdateControls(bool attached, int owner, const std::vector<int>& panes) {
      return attached && owner && panes.size() == 2;
    }
  } board_;
  int owner_ = 1;
  bool Publish(const std::vector<int>& panes) {
"""
        + surface[surface.index("    const auto xaml =") :]
        + r"""
};
"""
    )
    native = ROOT / "platforms/windows/chromium"
    page = (native / "pinned_private_page.h").read_text()
    dispatch = method(page, "inline void PinnedPrivatePage::HandleTabbedWindowAction(")
    dismissal = dispatch[dispatch.index("  // Dismissal is") : dispatch.index("  auto* page = CurrentPage();")]
    finish = method(page, "inline void PinnedPrivatePage::ReturnFromCommand()")
    harness += r"""
#include <cstdint>
using LONG = int;
using UINT = unsigned;
struct POINT { LONG x, y; };
struct RECT { LONG left, top, right, bottom; };
int MulDiv(int extent, int numerator, int denominator) {
  return (extent * numerator + denominator / 2) / denominator;
}
"""
    harness += method((native / "pinned_private_split.h").read_text(), "inline bool FitPrivatePane(")
    harness += r"""
struct Fade {
  enum class Action { kSelect, kDismiss, kNewTab };
  bool command_open_ = false, command_return_pending_ = true;
  bool foreground = false, split_command_ = true, committed = false;
  bool current = true, dispatched = false;
  bool CanAcceptTabInput() { return foreground; }
  bool CommandSessionIsCurrent() { return true; }
  bool CommandOriginIsCurrent() { return current; }
  void ReturnFromCommand() {
"""
    harness += finish[finish.index("  command_return_pending_") : finish.index("  const HWND input_site")]
    harness += finish[finish.index("  const bool commit =") : finish.index("  auto accepted =")]
    harness += r"""
    committed = commit;
    dispatched = dispatch;
  }
  void Dispatch(Action action) {
"""
    harness += dismissal
    harness += r"""
  }
};
int main(){
  for (auto action : {Fade::Action::kSelect, Fade::Action::kDismiss}) {
    Fade lost;
    lost.Dispatch(action);
    assert(!lost.command_return_pending_ && !lost.committed);
    lost.foreground = true;
    lost.Dispatch(action);
    assert(!lost.committed);
    Fade active;
    active.foreground = true;
    active.Dispatch(action);
    assert(!active.command_return_pending_ && active.committed && active.dispatched);
    Fade stale;
    stale.foreground = true;
    stale.current = stale.split_command_ = false;
    stale.Dispatch(action);
    assert(stale.committed && !stale.dispatched && !lost.dispatched);
  }
  const RECT client{0, 0, 2501, 1627};
  POINT rounded{2502, 1628};
  assert(FitPrivatePane({652, 64}, rounded, client, 192));
  assert(rounded.x == client.right && rounded.y == client.bottom);
  POINT fractional{1002, 954};
  assert(FitPrivatePane({0, 0}, fractional, {0, 0, 1001, 953}, 144));
  assert(fractional.x == 1001 && fractional.y == 953);
  POINT valid{2501, 1627};
  assert(FitPrivatePane({0, 0}, valid, client, 96));
  POINT oversize{2503, 1629};
  assert(!FitPrivatePane({0, 0}, oversize, client, 192));
  assert(!FitPrivatePane({-1, 0}, valid, client, 192));
  assert(!FitPrivatePane({2501, 64}, valid, client, 192));
  assert(!FitPrivatePane({652, 1627}, valid, client, 192));
  POINT overflow{2502, 1627};
  assert(!FitPrivatePane({0, 0}, overflow, client, 96));
  PrivateStartup startup;
  startup.Activated();
  startup.window_ = false;
  startup.Activated();
  startup.window_ = true;
  startup.close_queued_ = true;
  startup.Activated();
  assert(startup.themes == 1);
  assert(startup.Publish({}) && startup.board_.cleared);
  assert(!startup.Publish({1, 2}));
  startup.root_.attached = true;
  assert(startup.Publish({1, 2}));
  using namespace aven;
  for (size_t i = 0; i < kSplitLayoutNames.size(); ++i) {
    const auto layout = static_cast<SplitLayout>(i);
    assert(SplitLayoutFromName(SplitLayoutName(layout)) == layout);
  }
  assert(SplitLayoutName(SplitLayout::kGrid) == "grid");
  assert(SplitLayoutName(static_cast<SplitLayout>(-1)).empty());
  assert(!SplitLayoutFromName("invalid"));
  Profile profile,other;
  content::WebContents a{&profile},b{&profile},c{&profile},d{&profile},foreign{&other};
  Board board(profile);
  std::array<content::WebContents*,2> pair{&a,&b};
  assert(board.Present(pair,SplitLayout::kSideBySide,&a,true,{.37}));
  assert(board.sizing_.primary==.37&&!board.animated);
  Board other_board(profile);
  std::array<content::WebContents*,2> alternate{&c,&d};
  assert(other_board.Present(alternate,SplitLayout::kStacked,&c,true,{.74}));
  assert(other_board.Present(pair,SplitLayout::kSideBySide,&b,true,{.39}));
  assert(other_board.motion_.stops==2&&!other_board.animated&&other_board.sizing_.primary==.39);
  assert(board.Present(pair,SplitLayout::kSideBySide,&a,true,{.51}));
  assert(board.sizing_.primary==.51&&!board.animated);
  auto* first=board.selected_view();
  assert(first==board.slots_[0].web);
  const auto layout=SplitFrames(board.GetLocalBounds(),SplitLayout::kSideBySide);
  std::array<gfx::Rect,kSplitLimit> frames{};std::copy(layout.begin(),layout.end(),frames.begin());
  board.Apply(frames);
  assert(board.slots_[0].selection->GetVisible()&&!board.slots_[1].selection->GetVisible());
  const auto original_bounds=first->bounds;
  assert(original_bounds==board.slots_[0].frame->GetLocalBounds());
  assert(board.Present(pair,SplitLayout::kSideBySide,&b,false,{}));board.Apply(frames);
  assert(first->bounds==original_bounds&&!board.slots_[0].selection->GetVisible()&&board.slots_[1].selection->GetVisible());
  assert(board.slots_[1].web->bounds==board.slots_[1].frame->GetLocalBounds());
  const auto changes=first->changes;
  std::array<content::WebContents*,2> reversed{&b,&a};
  assert(board.Present(reversed,SplitLayout::kStacked,&a,true,{}));
  assert(board.sizing_.primary==.5&&board.animated);
  assert(board.selected_view()==first && first->changes==changes);
  assert(board.slots_[1].web->web_contents()==&b && board.order_[0]==1);
  board.reader_layout_.selected=board.slots_[0].frame;
  board.Apply(frames);
  assert(board.reader_layout_.last==frames[0]);
  board.Apply(board.target);
  assert(board.reader_layout_.count==2&&board.reader_layout_.last==board.target[0]);
  assert(board.reader_layout_.last!=frames[0]&&board.selected_view()==first);
  board.SetWebsiteFullscreen(true);
  assert(!board.animated&&board.target[0]==board.GetLocalBounds()&&!first->radius);
  assert(!board.slots_[1].frame->GetVisible()&&!board.slots_[1].web->GetVisible());
  assert(!board.slots_[0].selection->GetVisible()&&board.selected_view()==first);
  assert(board.Present(reversed,SplitLayout::kStacked,&a,true,{.42}));
  assert(board.target[0]==board.GetLocalBounds()&&!board.slots_[1].frame->GetVisible());
  assert(!first->ax_count && board.slots_[1].web->ax_count==1);
  board.Block(true);
  assert(first->ax_count==1 && board.slots_[1].web->ax_count==1);
  board.Block(false);
  assert(!first->ax_count && board.slots_[1].web->ax_count==1);
  board.SetWebsiteFullscreen(false);
  assert(!first->ax_count && !board.slots_[1].web->ax_count);
  assert(!board.animated&&board.sizing_.primary==.42&&board.selected_view()==first);
  const auto custom=ResizedSplitFrames(board.GetLocalBounds(),SplitLayout::kStacked,{.42});
  assert(board.target[0]==custom[1]);
  // A same-layout drag keeps the user's divider and moves the retained views.
  assert(board.Preview(pair,SplitLayout::kStacked,&a));
  assert(board.target[0]==custom[0] && board.target[1]==custom[1]);
  const auto preview=board.target;
  board.Arrange(false);
  assert(board.target[0]==custom[1] && board.target[1]==custom[0]);
  assert(board.Present(pair,SplitLayout::kStacked,&a,false,{.42}));
  assert(board.target==preview);
  assert(board.Present(reversed,SplitLayout::kStacked,&a,false,{.42}));
  assert(first->radius==6&&first->changes==changes&&board.slots_[0].selection->GetVisible());
  assert(board.slots_[1].frame->GetVisible()&&board.slots_[1].web->GetVisible());
  std::array<content::WebContents*,2> duplicate{&a,&a};
  assert(!board.Present(duplicate,SplitLayout::kSideBySide,&a,true,{}));
  std::array<content::WebContents*,2> wrong{&a,&foreign};
  assert(!board.Present(wrong,SplitLayout::kSideBySide,&a,true,{}));
  assert(board.selected_view()==first && first->changes==changes);
  std::array<content::WebContents*,3> incoming{&b,&c,&a};
  assert(board.Preview(incoming,SplitLayout::kColumns,&c));
  const auto columns=ResizedSplitFrames(board.GetLocalBounds(),SplitLayout::kColumns,
                                       SplitSizing::Defaults(SplitLayout::kColumns));
  assert(board.target[0]==columns[2] && board.target[1]==columns[0]);
  assert(board.placeholder_->GetVisible());
  assert(board.slots_[0].web->web_contents()==&a && board.slots_[1].web->web_contents()==&b);
  assert(board.slots_[2].web->web_contents()==nullptr);
  assert(board.selected_view()==first && first->changes==changes);
  assert(board.PreviewAdd() && board.placeholder_->GetVisible());
  assert(board.slots_[2].web->web_contents()==nullptr && first->changes==changes);
  assert(board.Preview(pair,SplitLayout::kSideBySide,&a));
  assert(!board.placeholder_->GetVisible());
  board.selected_.reset();
  assert(board.selected_view()==nullptr); // Never borrow a sibling's source.
  assert(board.Present(pair,SplitLayout::kSideBySide,&b,false,{}));
  std::array<content::WebContents*,4> four{&a,&b,&c,&d};
  assert(board.Present(four,SplitLayout::kGrid,&b,false,{}));
  {
    auto input=board.HoldInput();auto ax=board.HoldAccessibility();
    assert(input.size()==4&&ax.size()==4);
    for(size_t i=0;i<4;++i)assert(four[i]->input==1&&board.slots_[i].web->ax_count==1);
    board.Block(true);
    for(size_t i=0;i<4;++i)assert(four[i]->input==2&&board.slots_[i].web->ax_count==2);
    board.Block(false);
    for(size_t i=0;i<4;++i)assert(four[i]->input==1&&board.slots_[i].web->ax_count==1);
  }
  for(size_t i=0;i<4;++i)assert(four[i]->input==0&&board.slots_[i].web->ax_count==0);
  board.slots_[2].web->refuse_ax=true;
  assert(board.HoldAccessibility().empty());
  for(size_t i=0;i<4;++i)assert(board.slots_[i].web->ax_count==0);
  board.slots_[2].web->refuse_ax=false;c.destroyed=true;
  assert(board.HoldInput().empty());
  for(auto* page:four)assert(page->input==0);
  c.destroyed=false;
  board.Block(true);
  board.Detach(&a);
  assert(board.slots_[0].web->web_contents()==nullptr && !board.slots_[0].ax && !board.slots_[0].input);
  assert(board.selected_view()==board.slots_[1].web && board.slots_[1].web->web_contents()==&b);
  assert(a.input==0&&board.slots_[0].web->ax_count==0&&b.input==1&&c.input==1&&d.input==1);
  board.Block(false);
  for(size_t i=0;i<4;++i)assert(four[i]->input==0&&board.slots_[i].web->ax_count==0);
  const std::vector<content::WebContents*> empty;
  assert(board.Present(empty,std::nullopt,nullptr,false,{}));
  assert(board.HoldInput().empty()&&board.HoldAccessibility().empty());
  board.Block(true);board.Block(false);
  for(size_t i=0;i<4;++i)assert(four[i]->input==0&&board.slots_[i].web->ax_count==0);
}
"""
    with tempfile.TemporaryDirectory(prefix="aven-private-board-test-") as directory:
        directory = Path(directory)
        cpp = directory / "board.cpp"
        binary = directory / "board"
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
    print("private_split_board=stable_views_preview_selected_affinity_zero_and_four_pane_scoped_holds_passed")


if __name__ == "__main__":
    main()

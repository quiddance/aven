"""Exercise the actual app-only private source predicate, without platform emulation."""

import subprocess
import tempfile
from pathlib import Path

from platforms.windows.Tests.application_quit_test import body

ROOT = Path(__file__).resolve().parents[3]


def main() -> None:
    source = (ROOT / "platforms/windows/chromium/pinned_private_page.h").read_text()
    predicate = body(source, "  bool OwnsPreparedHoverSource(")
    regular = (ROOT / "platforms/windows/chromium/application_quit_native.h").read_text()
    regular_predicate = body(regular, "bool OwnsApplicationQuitQuickViewSource(")
    harness = (
        r"""
#include <cassert>
#include <memory>
#include <optional>
#include "ACTUAL_KEY"
using aven::PreparedCloseKey;
namespace content {
struct Frame{};
struct WeakDocumentPtr{Frame* frame;Frame* AsRenderFrameHostIfValid()const{return frame;}};
struct WebContents {
 void* owner=nullptr;int* profile=nullptr;Frame* frame=nullptr;bool destroyed=false;
 void* GetDelegate()const{return owner;}int* GetBrowserContext()const{return profile;}
 Frame* GetPrimaryMainFrame()const{return frame;}bool IsBeingDestroyed()const{return destroyed;}
};
}
template<class T>struct Ptr {T* value=nullptr;T* get()const{return value;}T* operator->()const{return value;}explicit operator bool()const{return value;}};
struct View{content::WebContents* page;content::WebContents* web_contents()const{return page;}};
struct Widget{bool closed=false;bool IsClosed()const{return closed;}};
struct Tabs{PreparedCloseKey key;bool HasPreparedClose(PreparedCloseKey value)const{return key==value;}};
struct Board{View* selected;View* selected_view()const{return selected;}};
struct Owner {
 bool tabs_presentation_failed_=false,tabs_close_dispatched_=false,close_requested_=false,
 close_pending_=false,command_open_=false,page_library_=false,page_visible_=true,owned=true;
 Ptr<Tabs> tabs_;Ptr<Widget> widget_;Ptr<View> web_;Ptr<Board> split_board_;
 std::shared_ptr<int>profile_=std::make_shared<int>(4);
 content::WebContents* current=nullptr;
 content::WebContents* CurrentPage()const{return current;}bool IsOwnedWindow()const{return owned;}
ACTUAL_PREDICATE
};
using HWND=int;
struct ShortcutRouteKey{HWND window=0,parent=0;void* context=nullptr;unsigned long generation=0;int scope=0;};
struct QuickKey{HWND owner=0,window=0;unsigned long generation=0;auto operator<=>(const QuickKey&)const=default;};
bool visible=true,enabled=true;HWND foreground=3;
HWND GetForegroundWindow(){return foreground;}bool IsWindowVisible(HWND){return visible;}bool IsWindowEnabled(HWND){return enabled;}
struct Regular {
 HWND host_=1;struct Surface{QuickKey key{1,3,5};bool preview=true;};std::optional<Surface>pinned_quick_view_surface_=Surface{};
 void* PinnedQuickViewContext()const{return const_cast<Regular*>(this);}
 bool OwnsPinnedQuickViewSurface(QuickKey key)const{return pinned_quick_view_surface_&&key==pinned_quick_view_surface_->key;}
ACTUAL_REGULAR_PREDICATE
};
int main(){
 content::Frame frame,otherframe;content::WebContents page,other;Widget widget;View view{&page},sibling{&other};
 Tabs tabs{{9,7}};Board board{&view};Owner owner;
 owner.tabs_={&tabs};owner.widget_={&widget};owner.web_={&view};owner.split_board_={&board};owner.current=&page;
 page.owner=&owner;page.profile=owner.profile_.get();page.frame=&frame;
 assert(owner.OwnsPreparedHoverSource(&page,{&frame},{9,7}));
 assert(!owner.OwnsPreparedHoverSource(&page,{&frame},{9,8}));
 assert(!owner.OwnsPreparedHoverSource(&other,{&frame},{9,7}));
 assert(!owner.OwnsPreparedHoverSource(&page,{&otherframe},{9,7}));
 board.selected=&sibling;assert(!owner.OwnsPreparedHoverSource(&page,{&frame},{9,7}));board.selected=&view;
 owner.command_open_=true;assert(!owner.OwnsPreparedHoverSource(&page,{&frame},{9,7}));owner.command_open_=false;
 owner.owned=false;assert(!owner.OwnsPreparedHoverSource(&page,{&frame},{9,7}));owner.owned=true;
 page.profile=nullptr;assert(!owner.OwnsPreparedHoverSource(&page,{&frame},{9,7}));page.profile=owner.profile_.get();
 page.destroyed=true;assert(!owner.OwnsPreparedHoverSource(&page,{&frame},{9,7}));
 Regular regular;ShortcutRouteKey route{3,1,&regular,5,7};
 assert(regular.OwnsApplicationQuitQuickViewSource(route,true));
 route.generation=4;assert(!regular.OwnsApplicationQuitQuickViewSource(route,true));route.generation=5;
 regular.pinned_quick_view_surface_.reset();assert(!regular.OwnsApplicationQuitQuickViewSource(route,true));
 regular.pinned_quick_view_surface_=Regular::Surface{};regular.pinned_quick_view_surface_->key={1,4,6};
 assert(!regular.OwnsApplicationQuitQuickViewSource(route,true)); // retired/replaced view cannot borrow the source root.
 regular.pinned_quick_view_surface_=Regular::Surface{};
 visible=false;assert(!regular.OwnsApplicationQuitQuickViewSource(route,true));
 assert(regular.OwnsApplicationQuitQuickViewSource(route,false)); // Matching app hold can use its suspended popup's real root.
 visible=true;foreground=1;assert(!regular.OwnsApplicationQuitQuickViewSource(route,true));foreground=3;
 route.context=&owner;assert(!regular.OwnsApplicationQuitQuickViewSource(route,true));route.context=&regular;
 route.parent=9;assert(!regular.OwnsApplicationQuitQuickViewSource(route,true));
}
""".replace("ACTUAL_KEY", str(ROOT / "platforms/desktop/chromium/prepared_close.h"))
        .replace("ACTUAL_PREDICATE", predicate)
        .replace("ACTUAL_REGULAR_PREDICATE", regular_predicate)
    )
    with tempfile.TemporaryDirectory(prefix="aven-quit-source-") as directory:
        cpp = Path(directory) / "source.cpp"
        binary = Path(directory) / "source"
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
    print("application_quit_private_source=exact_ticket_document_profile_owner_and_slot_passed")


if __name__ == "__main__":
    main()

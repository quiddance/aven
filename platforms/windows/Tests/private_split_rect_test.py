"""Check actual selected-private-pane bounds and Quick View delegation methods.

Peers model physical Win32 mapping explicitly; compositor scaling and real
mixed-monitor/DPI behavior remain Windows qualification work.
"""

import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]


def method(source: str, marker: str) -> str:
    start = source.index(marker)
    opening = source.index("{", start)
    end = opening + 1
    depth = 1
    while depth:
        depth += (source[end] == "{") - (source[end] == "}")
        end += 1
    return source[start:end]


def main() -> None:
    owner = (ROOT / "platforms/windows/chromium/pinned_private_page.h").read_text()
    quick = (ROOT / "platforms/windows/chromium/pinned_private_quick_view.h").read_text()
    policy = (ROOT / "platforms/windows/chromium/link_hover_policy.h").read_text()
    owner_method = method(owner, "  std::optional<RECT> HoverSourceBounds(")
    quick_method = method(quick, "  bool SourceBounds(RECT* bounds) const")
    source = r"""
#include <algorithm>
#include <cassert>
#include <cmath>
#include <optional>
using HWND=int; using UINT=unsigned;
struct PreparedCloseKey {int issuer=0,serial=0;auto operator<=>(const PreparedCloseKey&)const=default;explicit operator bool()const{return issuer&&serial;}};
struct POINT { int x,y; };
struct RECT { int left,top,right,bottom; auto operator<=>(const RECT&)const=default; };
UINT owner_dpi=192, viewport_dpi=192;
int parent=1;
UINT GetDpiForWindow(HWND window){return window==1?owner_dpi:viewport_dpi;}
HWND GetParent(HWND){return parent;}
int MulDiv(int value,int numerator,int denominator){return value*numerator/denominator;}
bool ClientToScreen(HWND,POINT* point){point->x+=120;point->y+=80;return true;}
bool ScreenToClient(HWND,POINT* point){point->x-=100;point->y-=50;return true;}
bool GetClientRect(HWND,RECT* rect){*rect={0,0,2000,1400};return true;}
bool EqualRect(const RECT* a,const RECT* b){return *a==*b;}
bool IntersectRect(RECT* out,const RECT* a,const RECT* b){
 *out={std::max(a->left,b->left),std::max(a->top,b->top),std::min(a->right,b->right),std::min(a->bottom,b->bottom)};
 return out->right>out->left&&out->bottom>out->top;
}
namespace content {struct WebContents{};struct WeakDocumentPtr{int id=1;};}
struct Rect {
 int left=400,top=2,w=394,h=596;
 bool IsEmpty()const{return w<=0||h<=0;} int x()const{return left;}int y()const{return top;}
 int right()const{return left+w;}int bottom()const{return top+h;}
};
struct Widget {bool closed=false; bool IsClosed()const{return closed;}};
namespace views {HWND HWNDForWidget(Widget*){return 2;}}
template<class T>struct Ptr {
 T* value=nullptr;T* get()const{return value;}T* operator->()const{return value;}
 operator bool()const{return value!=nullptr;}
};
struct View{};
struct Board {
 View* selected=nullptr; Rect bounds;
 View* selected_view()const{return selected;}
 Rect WebFrame(content::WebContents*)const{return bounds;}
};
struct Key {HWND window=1;unsigned generation=3;auto operator<=>(const Key&)const=default;};
"""
    source += method(policy, "inline bool HoverEdgeMatches(")
    source += r"""
struct Owner {
 bool owns=true;
 content::WebContents* expected=nullptr;
 Ptr<Board> split_board_;Ptr<View> web_;Ptr<Widget> widget_;Key key_;PreparedCloseKey prepared_key;
 RECT page_layout_{0,0,2000,1400};
 bool OwnsHoverSource(content::WebContents* page,content::WeakDocumentPtr document)const{return owns&&page==expected&&document.id==1;}
 bool OwnsPreparedHoverSource(content::WebContents* page,content::WeakDocumentPtr doc,PreparedCloseKey key)const{return key&&key==prepared_key&&page==expected&&doc.id==1;}
 Key HoverOwner()const{return key_;}
 Ptr<Widget> RecentTabsWidget()const{return widget_;}
"""
    source += owner_method + "\n};\n"
    source += r"""
struct Preview {
 struct OwnerCallback {Owner* value;Owner* Run()const{return value;}};
 struct Callbacks {OwnerCallback owner;};
 Callbacks callbacks_;
 Key owner_;
 Ptr<Widget> source_widget_;
 Ptr<content::WebContents> source_;
 content::WeakDocumentPtr document_;PreparedCloseKey application_hold_key_;
"""
    source += quick_method + "\n};\n"
    source += r"""
int main(){
 content::WebContents page,other;
 Widget widget,replacement;
 View view,sibling;
 Board board{&view,{}};
 Owner owner{true,&page,{&board},{&view},{&widget},{},{}};
 auto rect=owner.HoverSourceBounds(&page,{});
 assert(rect&&*rect==RECT(820,34,1608,1226));
 owner.page_layout_.right=1607;
 assert(owner.HoverSourceBounds(&page,{})==RECT(820,34,1607,1226));
 owner.page_layout_.right=1606;
 assert(!owner.HoverSourceBounds(&page,{}));
 owner.page_layout_.right=2000;
 assert(!owner.HoverSourceBounds(&other,{}));
 assert(!owner.HoverSourceBounds(&page,{2}));
 board.selected=&sibling;assert(!owner.HoverSourceBounds(&page,{}));
 board.selected=nullptr;assert(!owner.HoverSourceBounds(&page,{}));
 board.selected=&view;viewport_dpi=144;assert(!owner.HoverSourceBounds(&page,{}));
 viewport_dpi=192;parent=9;assert(!owner.HoverSourceBounds(&page,{}));parent=1;
 board.bounds.left=700;assert(!owner.HoverSourceBounds(&page,{}));
 board.bounds.left=1000;assert(!owner.HoverSourceBounds(&page,{}));board.bounds.left=400;
 board.bounds.w=0;assert(!owner.HoverSourceBounds(&page,{}));board.bounds.w=394;
 Preview preview{{{&owner}},{},{&widget},{&page},{},{}};
 RECT output{0,0,0,0};
 assert(preview.SourceBounds(&output)&&output==*rect);
 preview.source_widget_.value=&replacement;
 assert(!preview.SourceBounds(&output)); // No whole-widget fallback.
 preview.source_widget_.value=&widget;preview.owner_.generation=7;
 assert(!preview.SourceBounds(&output));
 preview.owner_=owner.key_;owner.owns=false;
 assert(!preview.SourceBounds(&output));
 owner.prepared_key={7,9};preview.application_hold_key_={7,9};
 assert(preview.SourceBounds(&output)); // Exact app ticket admits busy parent geometry.
 preview.application_hold_key_={7,10};assert(!preview.SourceBounds(&output));
 preview.application_hold_key_={7,9};preview.document_.id=2;assert(!preview.SourceBounds(&output));
 preview.document_.id=1;board.selected=&sibling;assert(!preview.SourceBounds(&output));board.selected=&view;
 owner.owns=true;widget.closed=true;
 assert(!preview.SourceBounds(&output));
}
"""
    with tempfile.TemporaryDirectory(prefix="aven-private-rect-test-") as directory:
        directory = Path(directory)
        cpp = directory / "rect.cpp"
        binary = directory / "rect"
        cpp.write_text(source)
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
    print("private_split_rect=exact_document_slot_dpi_clipping_and_owner_delegation_passed")


if __name__ == "__main__":
    main()

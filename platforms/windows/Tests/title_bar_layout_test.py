"""Check the actual Windows title-bar layout across content and caption insets."""

import importlib.util
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
SPEC = importlib.util.spec_from_file_location("peers", Path(__file__).with_name("glance_links_test.py"))
PEERS = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PEERS)


def main():
    actual = PEERS.method((ROOT / "platforms/windows/WinUI/TitleBar.h").read_text(), "void Layout(double width,")
    source = r"""
#include <algorithm>
#include <cassert>
#include <cmath>
#include <limits>
#include <vector>
namespace Windows::Foundation {struct Size {float Width,Height;};}
enum class GridUnitType {Pixel,Auto};
struct Width {double value;GridUnitType unit;};
struct Insets {double Left,Top,Right,Bottom;};
struct Column {double value=0;void Width(::Width w){value=w.value;}};
struct Columns {std::vector<Column>items=std::vector<Column>(4);Column&GetAt(int i){return items.at(i);}};
struct Control {
 double width=0,height=0,natural=0;Insets margin{};Columns columns;Column*field=nullptr;
 void Height(double h){height=h;}void Width(double w){width=w;}void Margin(Insets m){margin=m;}Insets Margin(){return margin;}
 Columns&ColumnDefinitions(){return columns;}void Measure(Windows::Foundation::Size){}
 Windows::Foundation::Size DesiredSize(){return {float(natural+(field?field->value:0)+margin.Left+margin.Right),28};}
};
namespace appearance {constexpr double kSidebarHeaderButtonSize=28;}
struct Title {
 static constexpr double kMenuWidth=36;
 Control bar_,navigation_,address_group_,center_;Column address_column_;
 Title(double suffix){navigation_.natural=92;address_group_.natural=suffix;address_group_.field=&address_column_;}
ACTUAL
};
int main(){
 for(double suffix:{0.,50.,68.,96.,136.})for(double captions:{0.,138.,180.})for(bool left_caption:{false,true}){
  const double left=left_caption?captions:0,right=left_caption?0:captions;
  for(double width:{624.,800.,1240.,1720.})for(double sidebar:{0.,256.,320.,480.})for(bool right_sidebar:{false,true}){
   const double page_left=right_sidebar?0:sidebar,page_right=width-(right_sidebar?sidebar:0);
   Title t(suffix);t.Layout(width,left,right,32,page_left,page_right);
   const double start=left+78,nav=start+t.navigation_.margin.Left,group=start+t.center_.margin.Left;
   assert(nav>=start+12-0.001);assert(group>=nav+92+12-0.001);
   assert(group+t.center_.width<=width-right-12+0.001);
   assert(t.address_column_.value>0&&t.address_column_.value<=240);
   if(width==624&&captions==138&&suffix<=68)assert(t.address_column_.value>=160);
   if(sidebar>=start+12&&sidebar+92+12+240+suffix<=width-right-12&&!right_sidebar)
    assert(std::abs(nav-sidebar)<0.001);
  }
 }
 Title wide(68),narrow(68);wide.Layout(1240,0,138,32,320,1240);narrow.Layout(640,0,138,32,320,640);
 assert(wide.navigation_.margin.Left+78==320);
 assert(narrow.navigation_.margin.Left<wide.navigation_.margin.Left);
 assert(wide.address_column_.value==240);
 for(double width:{1240.,820.,640.,820.,1240.}){
  wide.Layout(width,0,138,32,320,width);
  assert(wide.address_column_.value>=160&&wide.address_column_.value<=240);
  if(width>=820)assert(wide.address_column_.value==240);
 }
}
""".replace("ACTUAL", actual)
    with tempfile.TemporaryDirectory(prefix="aven-title-layout-") as directory:
        path = Path(directory)
        (path / "test.cc").write_text(source)
        subprocess.run(
            ["clang++", "-std=c++20", "-fsanitize=address,undefined", str(path / "test.cc"), "-o", str(path / "test")],
            check=True,
        )
        subprocess.run([str(path / "test")], check=True)
    print("Title layout: narrow/wide, sidebar/caption sides, compact address, nonoverlap PASS")


if __name__ == "__main__":
    main()

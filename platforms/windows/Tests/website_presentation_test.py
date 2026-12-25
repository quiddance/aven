"""Exercise the WinUI website presenter with synchronous fake window events."""

import unittest

import links_settings_test as peer


class WebsitePresentationTests(unittest.TestCase):
    def test_presenter_cue_ownership_reentrancy_and_browser_fullscreen(self):
        ui = peer.ROOT / "platforms/windows/WinUI"
        source = (ui / "WebsiteFullscreen.h").read_text()
        bridge = (ui.parent / "chromium/website_fullscreen_bridge.h").read_text()
        fixture = r"""
#include <algorithm>
#include <cassert>
#include <cstdint>
#include <functional>
#include <limits>
#include <memory>
#include <string>
#include <utility>
using hstring=std::wstring;
struct ShortcutRouteKey {
  int window;
  bool operator==(const ShortcutRouteKey&) const = default;
};
BRIDGE
int foreground=1, swaps=0, exits=0;
bool constrained=false, minimized=false, visible=true, held=false, show=true;
bool IsWindow(int h){return h==1;}
bool IsIconic(int){return minimized;}
bool IsWindowVisible(int){return visible;}
bool IsWindowEnabled(int){return true;}
int GetForegroundWindow(){return foreground;}
int GetCapture(){return held;}
std::function<void()> change;
namespace Microsoft::UI::Windowing {
enum class AppWindowPresenterKind {Overlapped,FullScreen,CompactOverlay};
using K=AppWindowPresenterKind;
K mode=K::Overlapped;
struct AppWindowPresenter{
  K kind;
  bool present=true;
  AppWindowPresenter(K k):kind(k){}
  AppWindowPresenter(std::nullptr_t):kind(K::Overlapped),present(false){}
  auto Kind()const{return kind;}
  operator bool()const{return present;}
};
struct AppWindow{
  AppWindow(std::nullptr_t=nullptr){}
  operator bool()const{return true;}
  AppWindowPresenter Presenter()const{return mode;}
  void SetPresenter(AppWindowPresenter p)const{
    ++swaps;
    mode=p.kind;
    if(change)change();
  }
};
}
namespace Microsoft::UI::Input {enum class NonClientRegionKind{Caption,Passthrough};}
using namespace Microsoft::UI::Windowing;
enum class Visibility{Visible,Collapsed};
enum class TextWrapping{Wrap};
enum class FlowDirection{LeftToRight};
enum class HorizontalAlignment{Center};
struct Rect{int a,b,c,d;};
struct Dimensions{float Width,Height;};
float height=900;
struct Root{
  operator bool()const{return true;}
  Dimensions Size()const{return {1600,height};}
};
bool hidden=false;
struct Grid{
  Grid(std::nullptr_t=nullptr){}
  bool IsLoaded()const{return true;}
  operator bool()const{return true;}
  Root XamlRoot()const{return {};}
  auto Visibility()const{return hidden?::Visibility::Collapsed : ::Visibility::Visible;}
  void Visibility(::Visibility v)const{hidden=v==::Visibility::Collapsed;}
  int ActualTheme()const{return 0;}
};
struct TextBlock{
  TextBlock(std::nullptr_t=nullptr){}
  void Text(const hstring&){}
  void TextWrapping(::TextWrapping){}
  void FlowDirection(::FlowDirection){}
};
using UIElement=int;
struct Button{
  Button(std::nullptr_t=nullptr){}
  bool operator==(int other)const{return other==9;}
  void MaxWidth(float){}
  void Measure(Dimensions){}
  Dimensions DesiredSize(){return {360,40};}
  void HorizontalContentAlignment(::HorizontalAlignment){}
  void RequestedTheme(int){}
  void Content(TextBlock){}
  void Padding(Rect){}
  void CornerRadius(Rect){}
  template<class F>void Click(F){}
};
hstring label;
void Name(Button,const hstring& value){label=value;}
namespace Automation{struct AutomationProperties{static void SetAcceleratorKey(Button,hstring){}};}
namespace Controls::Primitives {
struct Popup {
  bool open=false;
  Popup(std::nullptr_t=nullptr){}
  operator bool()const{return true;}
  void XamlRoot(Root){}
  void IsOpen(bool v){open=v&&show;}
  bool IsOpen()const{return open;}
  bool IsConstrainedToRootBounds()const{return constrained;}
  void HorizontalOffset(float){}
  void VerticalOffset(float){}
  void ShouldConstrainToRootBounds(bool){}
  void IsLightDismissEnabled(bool){}
  void Child(Button){}
  template<class F>void Closed(F){}
};
}
PRESENTATION
using E=WebsiteFullscreenEvent;
WebsitePresentation host;
ShortcutRouteKey key{1};
bool send(E event,uint64_t serial);
void leave(ShortcutRouteKey k,uint64_t serial) {
  assert(k==key);
  ++exits;
  assert(send(E::kExit,serial));
}
bool send(E event,uint64_t serial) {
  const bool publish=event==E::kEnter||event==E::kUpdate;
  const auto* origin=event==E::kEnter?L"https://outer":L"https://inner";
  return host.Show(key,{event,serial,publish?origin:nullptr,publish?leave:nullptr},
                   AppWindow{},Grid{},true);
}
int main(){
  assert(send(E::kCheck,0)&&!hidden&&!swaps&&!host);
  for(auto* b:{&held,&minimized}) {
    *b=true;
    assert(!send(E::kEnter,1));
    *b=false;
  }
  foreground=2;
  assert(!send(E::kEnter,1));
  foreground=1;
  mode=K::CompactOverlay;
  assert(!send(E::kCheck,0)&&!swaps);
  mode=K::Overlapped;
  assert(send(E::kEnter,2)&&hidden&&swaps==1&&mode==K::FullScreen);
  assert(host.OwnsPopup(9)&&!host.OwnsPopup(8));
  assert(!send(E::kExit,1)&&!send(E::kUpdate,3)&&label.starts_with(L"https://outer"));
  assert(send(E::kUpdate,2)&&label.starts_with(L"https://inner"));
  foreground=3;
  host.Exit();
  assert(!hidden&&!host&&exits==1&&swaps==2&&mode==K::Overlapped);
  foreground=1;
  mode=K::FullScreen;
  assert(send(E::kEnter,3));
  height=62;
  host.Resize();
  assert(!hidden&&!host&&exits==2&&swaps==2&&mode==K::FullScreen);
  height=900;
  mode=K::Overlapped;
  change=[](){host.Exit();};
  assert(!send(E::kEnter,4));
  assert(!hidden&&!host&&exits==3&&mode==K::Overlapped);
  change=nullptr;
  constrained=true;
  assert(!send(E::kEnter,6));
  assert(send(E::kExit,6)&&!hidden&&mode==K::Overlapped);
  constrained=false;
  assert(send(E::kEnter,7));
  constrained=true;
  assert(!send(E::kUpdate,7));
  host.Resize();
  assert(!host&&!hidden&&mode==K::Overlapped);
  constrained=false;
  show=false;
  assert(!send(E::kEnter,5));
  assert(send(E::kExit,5)&&!hidden&&mode==K::Overlapped);
}
"""
        fixture = fixture.replace(
            "BRIDGE", bridge[bridge.index("enum class WebsiteFullscreenEvent") : bridge.index("using Publish")]
        )
        fixture = fixture.replace(
            "PRESENTATION", source[source.index("class WebsitePresentation") : source.index("}  // namespace aven")]
        )
        peer.LinksSettingsTests.compile_run(self, fixture)

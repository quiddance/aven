"""Exercise page progress against a controlled clock, including rapid updates."""

import importlib.util
import unittest
from pathlib import Path

SPEC = importlib.util.spec_from_file_location("glance_peers", Path(__file__).with_name("glance_links_test.py"))
PEERS = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PEERS)


class LoadingArcTests(unittest.TestCase):
    def test_estimates_animation_and_reduced_motion(self):
        source = (Path(__file__).resolve().parents[1] / "chromium/page_loading_badge.h").read_text()
        start = source.index("struct LoadingArc {")
        end = source.index("\n};", start) + 3
        fixture = r"""
#include <algorithm>
#include <cassert>
#include <cmath>
#include <optional>
ACTUAL
int main() {
  LoadingArc a;
  for (double value : {0., 1., -0.1, 1.1, double(NAN), double(INFINITY)}) {
    a.Update(0.45, 0, true);
    a.Update(value, 0, true);
    assert(!a.fraction && a.Sweep(55) == 0.28);
    assert(a.Angle(550, true) == 90 && a.Angle(1100, true) == -90);
    assert(a.Moving(160, true));
    assert(!a.Moving(160, false) && a.Angle(550, false) == -90);
  }
  a.Update(0.25, 0, true);
  assert(!a.Moving(0, true) && a.Sweep(0) == 0.25);
  a.Update(0.75, 20, true);
  assert(a.Sweep(20) == 0.25 && a.Moving(20, true));
  assert(a.Sweep(100) == 0.625 && a.Angle(100, true) == -90);
  a.Update(0.75, 100, true);
  assert(a.Sweep(180) == 0.75 && !a.Moving(180, true));
  a.Update(0.9, 180, true);
  const double previous = a.Sweep(240);
  a.Update(0.95, 240, true);
  assert(std::abs(a.Sweep(240) - previous) < 1e-9);
  assert(a.Sweep(400) == 0.95);
  a.Update(0.12, 410, false);
  assert(a.Sweep(410) == 0.12 && !a.Moving(410, false));
  a = {};
  assert(!a.fraction && a.Sweep(0) == 0.28);
}
""".replace("ACTUAL", source[start:end])
        PEERS.BASE.LinksSettingsTests.compile_run(self, fixture)

    def test_glance_can_display_a_page_before_it_can_be_promoted(self):
        source = (Path(__file__).resolve().parents[1] / "chromium/window.cc").read_text()
        start = source.index("WindowsWindow::PinnedGlanceController::ReadyDocument() const {")
        body = source[source.index("{", start) : source.index("\n}", start) + 2]
        fixture = r"""
#include <cassert>
#include <optional>
struct Page {
  bool loading = true;
  bool complete = false;
  bool IsLoading() const { return loading; }
  bool IsDocumentOnLoadCompletedInPrimaryMainFrame() const { return complete; }
};
struct Owner {
  Page* page_ = nullptr;
  std::optional<int> permitted;
  std::optional<int> PresentableDocument() const { return permitted; }
  std::optional<int> ReadyDocument() const ACTUAL
};
int main() {
  Owner owner;
  assert(!owner.ReadyDocument());
  Page page;
  owner.page_ = &page;
  owner.permitted = 17;
  assert(owner.PresentableDocument() && !owner.ReadyDocument());
  page.complete = true;
  assert(!owner.ReadyDocument());
  page.loading = false;
  assert(owner.ReadyDocument() == 17);
  owner.permitted.reset();
  assert(!owner.ReadyDocument());
  page.complete = false;
  owner.permitted = 18;
  assert(!owner.ReadyDocument());
}
""".replace("ACTUAL", body)
        PEERS.BASE.LinksSettingsTests.compile_run(self, fixture)

    def test_badge_tracks_only_its_current_visible_webview(self):
        root = Path(__file__).resolve().parents[1] / "chromium"
        header = (root / "page_loading_badge.h").read_text()
        arc = header[header.index("struct LoadingArc {") : header.index("// The view belongs")]
        observer = next(line for line in header.splitlines() if "ScopedObservation<" in line)
        source = (root / "window.cc").read_text()
        methods = "\n".join(
            PEERS.method(source, "void PageLoadingBadge::" + name + "(")
            for name in ("Attach", "Detach", "Hide", "DidStartLoading", "Refresh", "Tick")
        )
        fixture = r"""
#include <algorithm>
#include <cassert>
#include <cmath>
#include <optional>
#define FROM_HERE 0
namespace base {
template<class View,class Observer> struct ScopedObservation {
  View* view = nullptr;
  template<class T> explicit ScopedObservation(T*) {}
  View* GetSource() const {return view;}
};
int FormatPercent(int v) {return v;}
int Seconds(int v) {return v;}
struct TimeTicks {static int Now(){return 0;}};
}
namespace content {enum class Visibility {HIDDEN,VISIBLE};}
namespace gfx {
struct Animation {
  static inline bool reduced=false;
  static bool PrefersReducedMotion(){return reduced;}
  static bool ShouldRenderRichAnimation(){return true;}
};
}
struct Page {
  bool error=false,loading=true,hidden=false;
  double estimate=0.4;
  Page* GetPrimaryMainFrame(){return this;}
  bool IsErrorDocument(){return error;}
  bool IsCrashed(){return false;}
  bool IsLoading(){return loading;}
  auto GetVisibility(){return hidden?content::Visibility::HIDDEN:content::Visibility::VISIBLE;}
  double GetLoadProgress(){return estimate;}
};
namespace views {
struct ViewObserver {};
struct View {};
struct WebView : View {
  Page* page=nullptr;
  Page* web_contents(){return page;}
  bool IsDrawn(){return true;}
  int width(){return 200;}
  int height(){return 100;}
  int y(){return 10;}
  WebView& bounds(){return *this;}
  int right(){return 200;}
};
}
ARC
struct PageLoadingBadge {
  OBSERVER
  Page* page=nullptr;
  LoadingArc arc_;
  bool visible=false,motion_=false;
  int started_=0,value=-1;
  struct Timer {
    bool running=false;
    bool IsRunning(){return running;}
    void Stop(){running=false;}
    template<class... Args> void Start(Args...){running=true;}
  }tick_;
  auto* web_contents(){return page;}
  void Observe(Page* p){page=p;}
  void SetVisible(bool state){visible=state;}
  bool GetVisible(){return visible;}
  double Elapsed(){return 0;}
  void SetBounds(int x,int y,int,int){assert(x==144&&y==22);}
  void SchedulePaint(){}
  auto& GetViewAccessibility(){return *this;}
  void SetValue(int v){value=v;}
  void RemoveValue(){value=-1;}
  void Attach(views::WebView*);
  void Detach(views::WebView*);
  void Hide();
  void DidStartLoading();
  void Refresh();
  void Tick();
};
METHODS
int main(){
  Page first,second;
  views::WebView web;
  PageLoadingBadge badge;
  badge.host_.view=&web;web.page=&first;badge.Attach(&web);
  assert(badge.visible&&badge.value==40);
  first.estimate=.8;badge.Refresh();assert(badge.tick_.running);
  first.estimate=.12;badge.DidStartLoading();
  assert(badge.arc_.Sweep(0)==.12&&!badge.tick_.running);
  first.estimate=1;badge.Refresh();assert(badge.value==-1&&badge.tick_.running);
  gfx::Animation::reduced=true;badge.Tick();assert(!badge.tick_.running&&badge.visible);
  web.page=&second;badge.Refresh();assert(!badge.visible);
  badge.Detach(&web);assert(!badge.page&&!badge.visible);
  badge.Attach(&web);assert(badge.visible&&badge.value==40);
  second.hidden=true;badge.Refresh();assert(!badge.visible);
  second.hidden=false;second.error=true;badge.Refresh();assert(!badge.visible);
  second.error=false;second.loading=false;badge.Refresh();assert(!badge.visible);
}
"""
        fixture = fixture.replace("ARC", arc).replace("OBSERVER", observer).replace("METHODS", methods)
        PEERS.BASE.LinksSettingsTests.compile_run(self, fixture)


if __name__ == "__main__":
    unittest.main()

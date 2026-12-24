"""Test Aven's download cue clock and creation-only admission with inert peers."""

import unittest
from pathlib import Path

import links_settings_test

WINDOWS = Path(__file__).resolve().parents[1]


class DownloadFlightTests(unittest.TestCase):
    def test_curve_and_arrival(self):
        source = (WINDOWS / "WinUI/DownloadFlight.h").read_text()
        start = source.index("struct DownloadMotion {")
        motion = source[start : source.index("\n};", start) + 3]
        fixture = r"""
#include <cassert>
#include <cmath>
ACTUAL
int main() {
  using M = DownloadMotion;
  assert(M::Progress(-1) == 0 && M::Progress(520) == 1);
  assert(std::abs(M::Progress(520 * .365) - .5375) < .001);
  for (int ms = 1; ms <= 520; ++ms) {
    const auto t = M::Progress(ms);
    assert(t > M::Progress(ms - 1) && t <= 1);
    const auto left = M::Curve(500, 356, 20, t);
    const auto right = M::Curve(500, 644, 980, t);
    assert(std::abs(left + right - 1000) < .001);
    assert(left >= 20 && right <= 980);
    const auto y = M::Curve(250, 150, 700, t);
    assert(y >= 150 && y <= 700);
  }
  assert(M::Bounce(-1) == 1 && M::Bounce(0) == 1);
  assert(std::abs(M::Bounce(90) - 1.14) < .001);
  assert(std::abs(M::Bounce(210) - .97) < .001);
  assert(M::Bounce(340) == 1 && M::kEnd == 860);
}
"""
        links_settings_test.LinksSettingsTests.compile_run(self, fixture.replace("ACTUAL", motion))

    def test_new_items_only(self):
        source = (WINDOWS / "chromium/pinned_downloads.h").read_text()
        start = source.index("inline void PinnedDownloads::OnDownloadCreated(")
        methods = source[start : source.index("inline void PinnedDownloads::OnDownloadRemoved(", start)]
        fixture = r"""
#include <cassert>
namespace content { struct DownloadManager {}; }
using ManagerType = content::DownloadManager;
struct Item {
  enum State { IN_PROGRESS, COMPLETE, INTERRUPTED, CANCELLED };
  State state = IN_PROGRESS;
  State GetState() const {return state;}
  bool allowed = true;
};
struct PinnedDownloads {
  ManagerType manager;
  ManagerType* Manager() {return &manager;}
  int refreshes = 0;
  void SchedulePublish(ManagerType*) {++refreshes;}
  bool Includes(Item& item) {return item.allowed;}
  struct Callback {
    int count = 0;
    bool enabled = true;
    explicit operator bool() const {return enabled;}
    void Run(Item*) {++count;}
  } started_;
  void OnDownloadCreated(ManagerType*, Item*);
  void OnDownloadUpdated(ManagerType*, Item*);
};
ACTUAL
int main() {
  PinnedDownloads d;
  ManagerType other;
  Item i;
  d.OnDownloadCreated(nullptr, &i);
  d.OnDownloadCreated(&other, &i);
  d.OnDownloadCreated(d.Manager(), nullptr);
  i.allowed = false;
  d.OnDownloadCreated(d.Manager(), &i);
  i.allowed = true;
  i.state = Item::COMPLETE;
  d.OnDownloadCreated(d.Manager(), &i);
  i.state = Item::IN_PROGRESS;
  d.started_.enabled = false;
  d.OnDownloadCreated(d.Manager(), &i);
  assert(!d.started_.count);
  d.started_.enabled = true;
  d.OnDownloadCreated(d.Manager(), &i);
  d.OnDownloadUpdated(d.Manager(), &i);
  i.state = Item::COMPLETE;
  d.OnDownloadUpdated(d.Manager(), &i);
  assert(d.started_.count == 1 && d.refreshes == 9);
}
"""
        links_settings_test.LinksSettingsTests.compile_run(self, fixture.replace("ACTUAL", methods))

    def test_resize_docking_motion_and_retirement_cancel_before_arrival(self):
        source = (WINDOWS / "WinUI/DownloadFlight.h").read_text()
        tick = links_settings_test.method(source, "  void Tick() {")
        fixture = r"""
#include <cassert>
#include <chrono>
using Clock = std::chrono::steady_clock;
struct POINT {int x = 1, y = 2;};
struct RECT {int width = 100;};
bool EqualRect(RECT* a, RECT* b) {return a->width == b->width;}
struct DownloadMotion {
  static constexpr int kTravel = 520, kEnd = 860;
  static double Progress(double ms) {return ms;}
  static double Bounce(double) {return 1.1;}
};
struct Flight {
  POINT target_;
  RECT client_;
  Clock::time_point start_ = Clock::now();
  bool enabled = true, stopped = false, glyph = true;
  int paints = 0;
  double scale_ = 1;
  struct Button {
    Button& XamlRoot() {return *this;}
    double RasterizationScale() {return 1;}
  } button_;
  struct Indicator {
    int arrivals = 0;
    struct Vector {float x,y,z;};
    void Scale(Vector) {++arrivals;}
  } indicator_;
  void Stop() {stopped = true; glyph = false;}
  void RemoveGlyph() {glyph = false;}
  bool Endpoint(POINT&, RECT&) const {return enabled;}
  bool Paint(double) {++paints; return true;}
ACTUAL
};
int main() {
  Flight f;
  f.Tick();
  assert(!f.stopped && f.paints == 1 && f.glyph);
  f.start_ = Clock::now() - std::chrono::milliseconds(600);
  for (int i = 0; i < 5; ++i) {
    auto invalid = f;
    if (i == 0) invalid.client_.width = 110;
    if (i == 1) invalid.target_.x = 19;
    if (i == 2) invalid.target_.y = 30;
    if (i == 3) invalid.enabled = false;
    if (i == 4) invalid.scale_ = 1.5;
    invalid.Tick();
    assert(invalid.stopped && !invalid.glyph && !invalid.indicator_.arrivals);
  }
  f.Tick();
  assert(!f.stopped && !f.glyph && f.indicator_.arrivals == 1);
  f.start_ = Clock::now() - std::chrono::milliseconds(900);
  f.Tick();
  assert(f.stopped && f.indicator_.arrivals == 1);
}
"""
        links_settings_test.LinksSettingsTests.compile_run(self, fixture.replace("ACTUAL", tick))

    def test_thumbnail_requires_an_identical_second_observation(self):
        source = (WINDOWS / "WinUI/DownloadArtwork.h").read_text()
        verify = links_settings_test.method(source, "  bool Verify(")
        fixture = r"""
#include <string>
#include <cassert>
#include <memory>
struct Row {
  int* pending = nullptr;
  bool installed = false;
  std::string identity;
  void Set(int* pixels) {assert(pixels && *pixels == 5);}
ACTUAL
};
int main() {
  auto row = std::make_shared<Row>();
  std::weak_ptr<Row> late = row;
  int pixels = 5;
  row->pending = &pixels;
  assert(!row->Verify("") && !row->Verify(nullptr));
  row->identity = "original";
  assert(!row->Verify("replacement") && !row->installed);
  assert(row->Verify("original") && row->installed && !row->pending);
  assert(!row->Verify("original"));
  row.reset();
  assert(!late.lock());
}
"""
        links_settings_test.LinksSettingsTests.compile_run(self, fixture.replace("ACTUAL", verify))

    def test_only_the_originating_owner_animates(self):
        source = (WINDOWS / "chromium/window.cc").read_text()
        route = links_settings_test.method(source, "  void DownloadStarted(bool is_private,")
        fixture = r"""
#include <cassert>
#include <cstdint>
#include <numeric>
using HWND = int*;
int primary, child, session, page, unrelated;
HWND front = &primary, parent = &primary;
struct POINT {int x, y;};
struct RECT {int left, top, right, bottom;};
HWND GetForegroundWindow(){return front;}
bool IsWindowVisible(HWND){return true;}
bool IsWindowEnabled(HWND){return true;}
bool IsIconic(HWND){return false;}
bool IsChild(HWND owner, HWND view){return owner == parent && view == &page;}
bool GetWindowRect(HWND, RECT* result){*result = {40, 20, 140, 120}; return true;}
bool IsRectEmpty(RECT*){return false;}
bool PtInRect(RECT* r, POINT p){return p.x >= r->left && p.x < r->right && p.y >= r->top && p.y < r->bottom;}
bool ScreenToClient(HWND,POINT* p){p->x -= 40; p->y -= 20; return true;}
namespace base {
struct TimeTicks {
  int t = 0;
  static int Now(){return 1200;}
  bool is_null(){return !t;}
  operator int() const {return t;}
};
int Seconds(int s) {return 1000*s;}
}
namespace content {
struct RenderWidgetHostViewBase {
  HWND AccessibilityGetAcceleratedWidget(){return &page;}
  auto GetRenderWidgetHostView(){return this;}
} view;
struct DownloadItemUtils {
  static auto GetWebContents(void*){return &view;}
};
}
namespace download {
struct DownloadItem {bool gesture = true; bool HasUserGesture(){return gesture;}};
}
int count = 0;
POINT start;
uint64_t generation;
void flight(HWND owner, uint64_t gen, POINT p){
  assert(owner == parent); ++count; start = p; generation = gen;
}
struct Window {
  HWND host_ = &primary;
  struct Key {HWND window = &session; uint64_t generation = 9;} private_key_;
  POINT download_click_{60, 30};
  HWND download_click_window_ = &page;
  base::TimeTicks download_click_time_{1100};
  decltype(&flight) download_started_ = flight;
ACTUAL
};
int main(){
  Window a,b;
  b.host_ = &child;
  download::DownloadItem item;
  a.DownloadStarted(false,&item);
  b.DownloadStarted(false,&item);
  assert(count == 1 && generation == 0 && start.x == 20 && start.y == 10);
  front = &child;
  b.DownloadStarted(false,&item);
  assert(count == 1);
  parent = &child;
  b.download_click_window_ = &unrelated;
  b.DownloadStarted(false,&item);
  assert(count == 2 && start.x == 50 && start.y == 50);
  front = parent = &session;
  item.gesture = false;
  a.DownloadStarted(true,&item);
  assert(count == 3 && generation == 9 && start.x == 50 && start.y == 50);
}
"""
        links_settings_test.LinksSettingsTests.compile_run(self, fixture.replace("ACTUAL", route))

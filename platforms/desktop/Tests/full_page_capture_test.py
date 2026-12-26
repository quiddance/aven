"""Shared sizing tests and an optional, isolated Chromium compositor fixture."""

import base64
import io
import os
import subprocess
import tempfile
import unittest
from pathlib import Path

SOURCE = Path(__file__).resolve().parents[1] / "chromium/full_page_capture.inc"


class FullPageTests(unittest.TestCase):
    def test_physical_pixels_to_bounded_output(self):
        source = SOURCE.read_text()
        start = source.index("inline gfx::Size FullPageSize(")
        sizing = source[start : source.index("\n}", start) + 2]
        fixture = r"""
#include <cassert>
#include <cmath>
namespace gfx {
struct Size {
  int w = 0, h = 0;
  bool IsEmpty() const { return w == 0 || h == 0; }
  bool operator==(const Size&) const = default;
};
}
@SIZING@
int main() {
  using gfx::Size;
  assert(FullPageSize(1600, 14080, 2)==Size(800, 7040));
  assert(FullPageSize(1001, 2001, 1.25)==Size(801, 1601));
  assert(FullPageSize(1024, 16384, 1)==Size(1024, 16384));
  assert(FullPageSize(1025, 16384, 1).IsEmpty());
  assert(FullPageSize(200, 16385, 1).IsEmpty());
  assert(FullPageSize(16385, 100, 1).IsEmpty());
  assert(FullPageSize(INFINITY, 1, 1).IsEmpty());
  assert(FullPageSize(1, NAN, 1).IsEmpty());
  assert(FullPageSize(1, 1, NAN).IsEmpty());
  assert(FullPageSize(300, 0, 2).IsEmpty());
  assert(FullPageSize(300, 100, 0).IsEmpty());
}
"""
        self.compile_and_run(fixture.replace("@SIZING@", sizing))

    def test_interrupted_readback_releases_the_page_before_retry(self):
        source = SOURCE.read_text()
        methods = source[source.index("  void CheckRequest()") : source.index("  static inline const char kKey")]
        fixture = r"""
#include <cassert>
#include <functional>
#include <memory>
#include <string>
#include <utility>
#define FROM_HERE 0
namespace base {
struct SupportsUserData { struct Data {}; };
struct OnceClosure {
  std::function<void()> fn;
  explicit operator bool() const { return !!fn; }
  void Run() { std::exchange(fn,{})(); }
};
struct TimeTicks { static int Now() { return 20; } };
struct SequencedTaskRunner {
  std::function<void()> queued;
  static auto* GetCurrentDefault() { static SequencedTaskRunner loop; return &loop; }
  void PostTask(int, std::function<void()> fn) { assert(!queued); queued=std::move(fn); }
};
template<class T> auto BindOnce(void(T::*fn)(std::string), T* t, std::string arg) {
  return [=] { (t->*fn)(arg); };
}
}
struct FullPage;
struct Page {
  std::unique_ptr<FullPage> active;
  std::unique_ptr<base::SupportsUserData::Data> cleanup;
  void SetUserData(const char*, std::unique_ptr<base::SupportsUserData::Data> marker) {
    assert(!active);
    cleanup=std::move(marker);
  }
  void RemoveUserData(const char*) { cleanup.reset(); }
  struct Prefs { bool hide_scrollbars, record_whole_document, other; } prefs{true,true,true};
  auto TakeUserData(const char*) { return std::move(active); }
  bool IsBeingDestroyed() { return false; }
  auto GetOrCreateWebPreferences() { return prefs; }
  void SetWebPreferences(Prefs value) { prefs=value; }
};
struct Host {
  int detached=0;
  void DetachClient(FullPage*) { ++detached; }
};
struct FullPage {
  static inline const char kKey=0;
  Page* page_;
  Host* host_;
  int deadline_=20, waiting_=2;
  bool current=true, finishing_=false, hide_scrollbars_=false, record_whole_document_=false;
  std::string png_="pending";
  base::OnceClosure restore_layout_;
  struct Watch { bool stopped=false; void Stop() { stopped=true; } } watch_;
  struct Weak { FullPage* ptr; auto GetWeakPtr() { return ptr; } } weak_{this};
  struct Done {
    std::function<void(std::string,std::string)> fn;
    void Run(std::string data, std::string error) { fn(data,error); }
  } done_;
  bool Current() const { return current; }
@METHODS@
};
int main() {
  Page page;
  Host host;
  for (int i=0; i<5; ++i) {
    assert(!page.active);
    page.active=std::make_unique<FullPage>();
    auto* task=page.active.get();
    task->page_=&page;
    task->host_=&host;
    page.prefs={true,true,true};
    bool delivered=false, restored=false;
    task->restore_layout_.fn=[&] {
      assert(!restored && page.cleanup && host.detached==i+1);
      assert(!page.prefs.hide_scrollbars && !page.prefs.record_whole_document);
      restored=true;
    };
    task->done_.fn=[&](auto data, auto error) {
      assert(!page.active && !page.cleanup && host.detached==i+1);
      assert(!page.prefs.hide_scrollbars && !page.prefs.record_whole_document && page.prefs.other);
      assert((i==3)==error.empty());
      assert((i==3)==(data=="pending"));
      delivered=true;
    };
    if (i==0) task->CheckRequest(); // A screenshot reply never arrives.
    if (i==1) { task->current=false; task->CheckRequest(); }
    if (i==4) {
      task->waiting_=1;
      page.prefs={false,false,true};
      task->Finish("metrics failed");
    } else if (i>=2) {
      task->waiting_=3;
      page.prefs={false,false,true};
      task->Finish({});
      if (i==2) task->current=false; // Pane changed after response.
    }
    assert(task->watch_.stopped && page.active);
    task->Finish("late failure");
    std::exchange(base::SequencedTaskRunner::GetCurrentDefault()->queued, {})();
    assert(delivered && !page.active && restored==(i!=4));
  }
}
"""
        self.compile_and_run(fixture.replace("@METHODS@", methods))

    def compile_and_run(self, fixture):
        with tempfile.TemporaryDirectory() as directory:
            binary = Path(directory) / "capture"
            subprocess.run(
                ["clang++", "-std=c++20", "-x", "c++", "-", "-o", binary],
                input=fixture,
                text=True,
                check=True,
            )
            subprocess.run([binary], check=True)

    @unittest.skipUnless(os.getenv("AVEN_CAPTURE_HEADLESS_SHELL"), "Requires a dedicated Chromium headless shell")
    def test_chromium_beyond_viewport(self):
        from PIL import Image
        from playwright.sync_api import sync_playwright

        shell = Path(os.environ["AVEN_CAPTURE_HEADLESS_SHELL"]).resolve(strict=True)
        self.assertEqual(shell.name, "chrome-headless-shell")
        with sync_playwright() as playwright:
            for scale in (1, 2):
                with self.subTest(scale=scale):
                    browser = playwright.chromium.launch(
                        executable_path=shell, headless=True, args=[f"--force-device-scale-factor={scale}"]
                    )
                    try:
                        self.check_page(browser, scale, Image)
                    finally:
                        browser.close()

    def check_page(self, browser, scale, image):
        page = browser.new_page(no_viewport=True)
        rows = "".join(f"<section>Row {i}</section>" for i in range(70))
        page.set_content(
            """<!doctype html><style>
            body{margin:0}header{position:sticky;top:0;height:40px;background:red}
            section{height:100px;background:lime}section:last-child{background:blue}
            iframe,img{position:absolute;left:0;width:120px;height:60px;border:0}
            iframe{top:4800px}img{top:5100px}</style>
            <header>Sticky</header>
            <iframe srcdoc="<body style='margin:0;background:aqua'>"></iframe>
            <img src="data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg'%3E%3Crect
            width='120' height='60' fill='yellow'/%3E%3C/svg%3E">"""
            + rows
        )
        page.evaluate("""async () => {
            await document.images[0].decode();
            scrollTo(0,1400);
            getSelection().selectAllChildren(document.querySelector('section'));
            await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
        }""")
        session = page.context.new_cdp_session(page)
        before = session.send("Page.getLayoutMetrics")
        self.assertEqual(before["contentSize"]["height"], 7040 * scale)
        clip = {"x": 0, "y": 0, "width": 800, "height": 7040, "scale": 1 / scale}
        result = session.send(
            "Page.captureScreenshot",
            {"format": "png", "fromSurface": True, "captureBeyondViewport": True, "clip": clip},
        )
        after = session.send("Page.getLayoutMetrics")
        self.assertEqual(before["contentSize"], after["contentSize"])
        self.assertEqual(before["visualViewport"], after["visualViewport"])
        self.assertEqual(
            page.evaluate("[scrollY,innerWidth,innerHeight,getSelection().toString()]"), [1400, 800, 600, "Row 0"]
        )
        bitmap = image.open(io.BytesIO(base64.b64decode(result["data"])))
        self.assertEqual(bitmap.size, (800, 7040))
        self.assertEqual(bitmap.getpixel((20, 4820))[:3], (0, 255, 255))
        self.assertEqual(bitmap.getpixel((20, 5120))[:3], (255, 255, 0))
        self.assertEqual(bitmap.getpixel((300, 65))[:3], (0, 255, 0))
        self.assertEqual(bitmap.getpixel((300, 7039))[:3], (0, 0, 255))
        stripe = [bitmap.getpixel((300, y))[:3] for y in range(40, 7040)]
        self.assertEqual(stripe.count((255, 0, 0)), 40)
        self.assertTrue(set(stripe) <= {(255, 0, 0), (0, 255, 0), (0, 0, 255)})


if __name__ == "__main__":
    unittest.main()

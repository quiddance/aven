"""Exercise Windows' paired document hooks with a synchronous stand-in for the associated Mojo channel."""

import unittest
from pathlib import Path

import links_settings_test
import lorica_test_host

PLATFORMS = Path(__file__).resolve().parents[2]


class PlayerFilterTests(unittest.TestCase):
    def test_commit_and_document_start(self):
        browser = (PLATFORMS / "windows/chromium/content_blocking.cc").read_text()
        renderer = (PLATFORMS / "windows/chromium/site_style_renderer.cc").read_text()
        fixture = r"""
#include <cassert>
#include <map>
#include <string>
#include <utility>
#include "aven_desktop/lorica_youtube_player.h"
SETTINGS
BlockingSettings settings;
auto& Settings() { return settings; }
bool available = true;
bool ContentBlockingAvailable() { return available; }
#include "lorica_sdk.h"
#include "lorica_request.h"
struct Engine { decltype(&lorica_site_policy) policy=&lorica_site_policy; };
Engine& Rules(){static Engine rules;return rules;}
HOST_RULES
namespace blink {
struct WebString { static auto FromUtf8(const char* script) { return script; } };
using WebScriptSource = const char*;
}
SCRIPT
struct Frame {
  GURL url{"https", "www.youtube.com"};
  bool live = true, main = true;
  int runs = 0;
  bool IsRenderFrameLive() { return live; }
  bool IsMainFrame() { return main; }
  auto* GetRemoteAssociatedInterfaces() { return this; }
  void GetInterface(auto*) {}
  auto* GetWebFrame() { return this; }
  auto& GetDocument() { return *this; }
  auto Url() { return url; }
  void ExecuteScript(const char* source) {
    assert(source == kYouTubePlayerScript);
    ++runs;
  }
} frame;
struct Renderer {
  bool filter_next_player_ads_ = false;
  auto* render_frame() { return &frame; }
  void Apply() {}
  SET_NEXT
  START
} renderer;
namespace windows::mojom { using SiteStyle = Renderer; }
namespace mojo {
template <class T> struct AssociatedRemote { T* operator->() { return &renderer; } };
}
namespace content {
struct NavigationHandle {
  bool primary = true, same = false, error = false;
  bool IsInPrimaryMainFrame() { return primary; }
  bool IsSameDocument() { return same; }
  bool IsErrorPage() { return error; }
  auto* GetRenderFrameHost() { return &frame; }
  auto GetURL() { return frame.url; }
};
}
struct Browser {
  COMMIT
} browser;
int main() {
  content::NavigationHandle nav;
  const auto commit = [&] { browser.ReadyToCommitNavigation(&nav); };
  const auto start = [](bool expected) {
    const int before = frame.runs;
    renderer.RunAtDocumentStart();
    assert(frame.runs == before + expected);
    renderer.RunAtDocumentStart();
    assert(frame.runs == before + expected);  // One delivery per commit.
  };
  const auto load = [&](bool expected) { commit(); start(expected); };
  start(false);
  load(true);
  settings.exceptions["www.youtube.com"] = 2;  // Only trackers allowed.
  load(true);
  settings.trackers = false;
  load(true);
  settings.trackers = true;
  commit();  // Canceled before document start. The next commit must supersede it.
  settings.exceptions["www.youtube.com"] = 1;
  load(false);
  frame.url.name = "m.youtube.com";
  load(true);
  frame.url.name = "youtube.com";
  load(true);
  settings.ads = false;
  load(false);
  settings.ads = true;
  for (bool* skip : {&nav.error, &nav.same}) {
    *skip = true;
    load(false);
    *skip = false;
  }
  for (bool* required : {&available, &nav.primary, &frame.live, &frame.main}) {
    *required = false;
    load(false);
    *required = true;
  }
  commit();
  frame.url.name = "studio.youtube.com";
  start(false);  // Recheck the actual document, even after a positive decision.
  commit();
  frame.url.name = "youtube.com";
  start(false);  // An unsupported destination must not arm the renderer.
  frame.url = {"http", "www.youtube.com"};
  settings.exceptions.clear();
  commit();
  frame.url.scheme = "https";
  start(false);
  load(true);
}
"""
        loader = (lorica_test_host.sdk() / "lorica_loader.inc").read_text()
        settings = loader[
            loader.index("struct BlockingSettings {") : loader.index("inline BlockingSettings& Settings()")
        ]
        host = browser[browser.index("LoricaSitePolicy SitePolicy(") : browser.index("using CosmeticPage =")]
        script = renderer[
            renderer.index("constexpr char kYouTubePlayerScript") : renderer.index("class SiteStyleObserver")
        ]
        method = links_settings_test.method
        fixture = (
            fixture.replace("SETTINGS", settings)
            .replace("HOST_RULES", host)
            .replace("SCRIPT", script)
            .replace("SET_NEXT", method(renderer, "  void SetPlayerAdFilteringForNextDocument("))
            .replace("START", method(renderer, "  void RunAtDocumentStart()"))
            .replace("COMMIT", method(browser, "  void ReadyToCommitNavigation("))
            .replace(" override", "")
        )
        headers = {
            "aven_desktop/" + name: (lorica_test_host.sdk() / name).read_text()
            for name in ("lorica_youtube_player.h", "lorica_youtube_player_script.inc")
        }
        headers["url/gurl.h"] = """
struct GURL {
  std::string scheme, name;
  bool SchemeIs(const char* value) const { return scheme == value; }
  const auto& host() const { return name; }
};
"""
        lorica_test_host.compile_run(self, fixture, headers)


if __name__ == "__main__":
    unittest.main()

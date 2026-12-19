"""Exercise the actual borrowed Page Actions snapshot across the Windows UI boundary."""

import unittest
from pathlib import Path

import links_settings_test

ROOT = Path(__file__).resolve().parents[1]


class PageToolTests(unittest.TestCase):
    def test_snapshot_owns_its_data(self):
        bridge = (ROOT / "chromium/page_actions_bridge.h").read_text()
        native = (ROOT / "chromium/page_tools.h").read_text()
        panel = (ROOT / "WinUI/PageTools.h").read_text()
        fixture = r"""
#include <cassert>
#include <cstdint>
#include <string>
#include <vector>
#define AVEN_TOOL_BORROWED
BRIDGE
NATIVE
PANEL
int main() {
  ToolModel model;
  {
    Snapshot source;
    source.host = L"example.test";
    source.state.ads = 8;
    source.state.trackers = 12;
    source.state.allow_ads = true;
    source.profile = L"Work";
    source.favicon = {1, 2};
    source.css = L"body{color:red}";
    source.cleanup.push_back({L"banner",L"Banner",L"Remove",true,true,{}});
    source.extensions.push_back({L"pin",L"Action",L"7",true,false,{3,4}});
    source.Visit(&model, ToolModel::Read);
    source.extensions.clear();
    source.favicon[0] = 9;
    source.host.clear();
  }
  assert(model.host == L"example.test" && model.profile == L"Work");
  assert(model.ads && !model.trackers && model.ads_count == 8 && model.tracker_count == 12);
  assert(model.favicon[0] == 1 && model.css == L"body{color:red}");
  assert(model.cleanup.size() == 1 && model.cleanup[0].selected && model.cleanup[0].icon.empty());
  assert(model.extensions.size() == 1 && model.extensions[0].detail == L"7");
  assert(!model.extensions[0].enabled && model.extensions[0].icon[1] == 4);
}
"""
        fixture = fixture.replace(
            "BRIDGE", bridge[bridge.index("struct PageToolChoice") : bridge.index("struct PageToolBinding")]
        )
        fixture = fixture.replace(
            "NATIVE", native[native.index("struct Choice") : native.index("inline bool Eligible")]
        )
        fixture = fixture.replace("PANEL", panel[panel.index("struct ToolChoice") : panel.index("enum class Section")])
        links_settings_test.LinksSettingsTests.compile_run(self, fixture)

    def test_video_requires_one_live_renderer(self):
        native = (ROOT / "chromium/page_tools.h").read_text()
        selector = native[
            native.index("  std::optional<content::MediaPlayerId> Video()") : native.index(
                " private:", native.index("class Players final")
            )
        ]
        fixture = r"""
#include <cassert>
#include <optional>
#include <vector>
#include <utility>
namespace content {
struct MediaPlayerId { int frame_routing_id; };
struct RenderFrameHost {
  int id;
  bool IsActive() { return id > 0; }
  static RenderFrameHost* FromID(int id) {
    static RenderFrameHost frame{};
    frame.id = id;
    return id ? &frame : nullptr;
  }
};
struct WebContentsImpl {
  WebContentsImpl* media_web_contents_observer() { return this; }
  bool IsMediaPlayerRemoteAvailable(MediaPlayerId id) { return id.frame_routing_id != 4; }
};
}
struct Observer {
  content::WebContentsImpl contents;
  auto* web_contents() { return &contents; }
  std::vector<std::pair<content::MediaPlayerId,bool>> playing_;
  SELECTOR
};
int main() {
  Observer page;
  assert(!page.Video());
  page.playing_ = {{{1},false},{{-1},true},{{0},true},{{4},true}};
  assert(!page.Video());
  page.playing_.push_back({{2},true});
  assert(page.Video()->frame_routing_id == 2);
  page.playing_.push_back({{3},true});
  assert(!page.Video());
  page.playing_.pop_back();
  assert(page.Video()->frame_routing_id == 2);
}
"""
        links_settings_test.LinksSettingsTests.compile_run(self, fixture.replace("SELECTOR", selector))

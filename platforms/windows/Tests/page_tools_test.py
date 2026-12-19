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

    def test_picture_visit_owns_only_automatic_entry(self):
        native = (ROOT / "chromium/page_tools.h").read_text()
        visit = native[native.index("struct PictureVisit") : native.index("// Track players")]
        fixture = r"""
#include <cassert>
namespace base {
int now = 1;
struct TimeTicks {
  int value = 0;
  bool is_null() const { return !value; }
  static TimeTicks Now() { return {now}; }
  bool operator<(TimeTicks other) const { return value < other.value; }
  TimeTicks operator+(int delta) const { return {value + delta}; }
};
int Seconds(int s) { return s; }
}
VISIT
int main() {
  PictureVisit visit;
  assert(!visit.WaitingForVisibility());
  visit.visibility_deadline = base::TimeTicks::Now() + base::Seconds(1);
  assert(visit.WaitingForVisibility());
  ++base::now;
  assert(!visit.WaitingForVisibility());
  assert(!visit.Depart(true, false)); // a page starting in the background
  assert(!visit.Depart(false, false));
  assert(visit.Depart(true, false));
  visit.Request(true);
  assert(!visit.Depart(true, false)); // repeated metadata while pending
  assert(!visit.Depart(false, false) && visit.automatic);
  assert(!visit.Depart(false, true) && visit.automatic); // late open after return
  assert(!visit.Depart(false, false) && !visit.automatic);
  visit.Request(false);
  assert(!visit.Depart(true, true) && !visit.automatic);
  assert(!visit.Depart(false, true) && !visit.automatic);
  assert(!visit.Depart(false, false));
  assert(visit.Depart(true, false));
  visit.Request(true);
  base::now += 5;
  assert(!visit.Depart(true, false) && !visit.automatic); // declined
  assert(!visit.Depart(false, false));
  assert(visit.Depart(true, false));
  visit.Request(true);
  assert(!visit.Depart(true, true) && visit.automatic);
  assert(!visit.Depart(true, false) && !visit.automatic); // user dismissed
  assert(!visit.Depart(true, false));
}
"""
        links_settings_test.LinksSettingsTests.compile_run(self, fixture.replace("VISIT", visit))

    def test_minimize_keeps_last_usable_playback_geometry(self):
        window = (ROOT / "WinUI/window.cpp").read_text()
        resize = window[window.index("  void Resize() {") : window.index("  void InitializeTitleBarRegions()")]
        fixture = r"""
#include <cassert>
struct RECT { int left,top,right,bottom; };
struct Shell {
  int hwnd_=1;
  bool iconic=false;
  bool IsIconic(int) { return iconic; }
  RECT client{0,0,900,640};
  bool GetClientRect(int,RECT* rect) { *rect=client; return true; }
  struct Site {
    explicit operator bool() const { return true; }
    void MoveAndResize(RECT) {}
    void MoveInZOrderAtBottom() {}
  } site_;
  struct Backdrop { void Resize() {} } backdrop_;
  double Scale() { return 1; }
  bool custom_title_bar_=true;
  struct Title {
    int LeftInset() const { return 0; }
    int RightInset() const { return 90; }
    int Height() const { return 36; }
  };
  Title Caption() const { return {}; }
  struct View {
    int calls=0;
    void SetCaptionMetrics(double,double) {}
    void Resize(double width,double height,double) {
      assert(width>0 && height>0);
      ++calls;
    }
  } view;
  View* view_=&view;
  RESIZE
};
int main() {
  Shell window;
  window.Resize();
  window.iconic=true;
  window.Resize();
  window.client={};
  window.Resize();
  window.iconic=false;
  window.Resize();
  assert(window.view.calls==1);
  window.client={0,0,920,680};
  window.Resize();
  assert(window.view.calls==2);
}
"""
        links_settings_test.LinksSettingsTests.compile_run(self, fixture.replace("RESIZE", resize))

    def test_meeting_controls_before_any_media_player(self):
        native = (ROOT / "chromium/page_tools.h").read_text()
        controls = native[
            native.index("  bool HasCallControls()") : native.index("  using Id = content::MediaPlayerId;")
        ]
        fixture = r"""
#include <cassert>
#include <set>
namespace media_session::mojom {
enum class MediaSessionAction { kHangUp, kEnterPictureInPicture, kToggleCamera, kToggleMicrophone };
}
using Action = media_session::mojom::MediaSessionAction;
namespace content {
struct MediaSession {
  static MediaSession* GetIfExists(MediaSession* session) { return session; }
};
struct MediaSessionImpl : MediaSession {
  std::set<Action> registered;
  bool ShouldRouteAction(Action action) const { return registered.contains(action); }
};
}
struct Observer {
  struct Visit {
    bool Pending() const { return false; }
    bool automatic=false, blurred_for_app_switch=false, background_meeting=false;
  } visit;
  std::set<int> known_, peers_;
  content::MediaSessionImpl* session = nullptr;
  auto* web_contents() const { return session; }
  CONTROLS
};
int main() {
  Observer page;
  assert(!page.HasSource());
  content::MediaSessionImpl session;
  page.session = &session;
  session.registered = {Action::kEnterPictureInPicture};
  assert(!page.HasSource());
  for (auto toggle : {Action::kToggleCamera, Action::kToggleMicrophone}) {
    session.registered = {toggle};
    assert(!page.HasSource());
    session.registered.insert(Action::kEnterPictureInPicture);
    assert(page.HasSource());
  }
  session.registered = {Action::kHangUp, Action::kEnterPictureInPicture};
  assert(page.HasSource());
  session.registered.clear();
  assert(!page.HasSource());
  page.visit.blurred_for_app_switch = true;
  assert(page.HasSource());
  page.visit.blurred_for_app_switch = false;
  page.visit.background_meeting = true;
  assert(page.HasSource());
  page.visit.background_meeting = false;
  page.visit.automatic = true;
  assert(page.HasSource());
}
"""
        links_settings_test.LinksSettingsTests.compile_run(self, fixture.replace("CONTROLS", controls))

    def test_document_picture_resume_requires_current_owner(self):
        desktop = (ROOT.parent / "desktop/chromium/desktop.cc").read_text()
        method = desktop.index("Desktop::AddNewContents(")
        transfer = desktop.index("manager->EnterStandaloneDocumentPictureInPicture(", method)
        start = desktop.index("[](base::WeakPtr<Desktop> owner", transfer)
        resume = desktop[start : desktop.index(",\n            owner, opener, document, child", start)]
        fixture = r"""
#include <cassert>
#include <memory>
namespace base { template<class T> using WeakPtr = std::shared_ptr<T>; }
namespace content {
struct WebContents {
  bool destroying = false;
  int frame = 0;
  int resumes = 0;
  bool IsBeingDestroyed() { return destroying; }
  int* GetPrimaryMainFrame() { return &frame; }
  void ResumeLoadingCreatedWebContents() { ++resumes; }
};
struct WeakDocumentPtr {
  int* frame;
  int* AsRenderFrameHostIfValid() { return frame; }
};
}
struct Desktop {
  bool accessible = true;
  bool IsWorkspacePageAccessible(content::WebContents*) { return accessible; }
};
struct PictureInPictureWindowManager {
  static PictureInPictureWindowManager* GetInstance() {
    static PictureInPictureWindowManager instance;
    return &instance;
  }
  content::WebContents *source = nullptr, *child = nullptr;
  auto* GetWebContents() { return source; }
  auto* GetChildWebContents() { return child; }
};
int main() {
  auto resume = RESUME;
  auto owner = std::make_shared<Desktop>();
  auto source = std::make_shared<content::WebContents>();
  auto child = std::make_shared<content::WebContents>();
  auto* manager = PictureInPictureWindowManager::GetInstance();
  content::WeakDocumentPtr document{source->GetPrimaryMainFrame()};
  manager->child = child.get();
  resume(owner, source, document, child);
  manager->source = source.get();
  manager->child = source.get();
  resume(owner, source, document, child);
  manager->child = child.get();
  resume(nullptr, source, document, child);
  resume(owner, nullptr, document, child);
  resume(owner, source, document, nullptr);
  resume(owner, source, {nullptr}, child);
  resume(owner, source, {child->GetPrimaryMainFrame()}, child);
  child->destroying = true;
  resume(owner, source, document, child);
  child->destroying = false;
  owner->accessible = false;
  resume(owner, source, document, child);
  assert(child->resumes == 0);
  owner->accessible = true;
  resume(owner, source, document, child);
  assert(child->resumes == 1);
}
"""
        links_settings_test.LinksSettingsTests.compile_run(self, fixture.replace("RESUME", resume))

    def test_meeting_focus_follows_app_without_stealing_keyboard(self):
        native = (ROOT / "chromium/page_tools_native.h").read_text()
        transition = native[native.index("void UpdateMeetingFocus(") : native.index("void QueuePlayback()")]
        fixture = r"""
#include <cassert>
using HWND = int;
namespace tools {
struct PictureVisit { bool away = false, blurred_for_app_switch = false; };
}
namespace content {
struct Widget {
  int blur = 0, focus = 0;
  void Blur() { ++blur; }
  void Focus() { ++focus; }
};
struct View {
  Widget widget;
  bool focused = true;
  Widget* GetRenderWidgetHost() { return &widget; }
  bool HasFocus() { return focused; }
  HWND GetNativeView() { return 2; }
};
struct WebContents {
  View view;
  View* GetRenderWidgetHostView() { return &view; }
};
}
namespace views { HWND HWNDForNativeView(HWND window) { return window; } }
struct Window {
  bool playback_background_ = false;
  HWND host_ = 1, front = 1, focus = 3;
  HWND GetForegroundWindow() { return front; }
  HWND GetFocus() { return focus; }
  HWND GetParent(HWND window) { return window == 2 ? host_ : 0; }
  bool IsRendererFocusChild(HWND target, HWND parent) { return target == 3 && parent == 2; }
  TRANSITION
};
int main() {
  Window app;
  content::WebContents page;
  tools::PictureVisit visit;
  auto& widget = page.view.widget;
  auto update = [&](bool background, bool mounted=true, bool meeting=true) {
    app.playback_background_ = background;
    app.UpdateMeetingFocus(&page, visit, mounted, meeting);
    visit.away = background || !mounted;
  };
  update(false);
  update(true, true, false); // ordinary page
  update(true); // already away
  assert(!widget.blur);
  update(false);
  update(true);
  update(true);
  assert(widget.blur == 1 && !widget.focus);
  update(false);
  update(false);
  assert(widget.focus == 1);
  update(true);
  app.focus = 4; // focus moved to the address bar
  update(false);
  app.focus = 3;
  update(true);
  update(true, false); // unmounted while in the background
  update(false);
  assert(widget.focus == 1 && !visit.blurred_for_app_switch);
  update(true);
  page.view.focused = false;
  update(false);
  update(true);
  assert(widget.focus == 1 && widget.blur == 4);
  page.view.focused = true;
  update(false);
  update(true);
  app.front = 5; // a different app won activation
  update(false);
  assert(widget.focus == 1 && !visit.blurred_for_app_switch);
  app.front = app.focus = app.host_; // activation landed on the browser frame
  update(true);
  update(false);
  assert(widget.focus == 2 && app.focus == app.host_);
}
"""
        links_settings_test.LinksSettingsTests.compile_run(self, fixture.replace("TRANSITION", transition))

    def test_meeting_visibility_preserves_painting_and_restores_current_state(self):
        native = (ROOT / "chromium/page_tools.h").read_text()
        start = native.index("  void SetMeetingBackground(")
        visibility = native[start : native.index("  void OnVisibilityChanged(", start)]
        fixture = r"""
#include <cassert>
namespace blink::mojom {
enum class PageVisibilityState { kVisible, kHidden, kHiddenButPainting };
}
using State = blink::mojom::PageVisibilityState;
namespace content {
struct RenderViewHostImpl {
  State current = State::kVisible;
  int changes = 0;
  void SetFrameTreeVisibility(State state) { current = state; ++changes; }
};
struct Frame {
  RenderViewHostImpl view;
  bool active = true;
  bool IsActive() { return active; }
  auto* GetRenderViewHost() { return &view; }
};
struct WebContentsImpl {
  Frame frame;
  State actual = State::kVisible;
  bool captured = false;
  auto* GetPrimaryMainFrame() { return &frame; }
  State GetPageVisibilityState() { return actual; }
  bool IsBeingVisiblyCaptured() { return captured; }
};
}
struct Observer {
  content::WebContentsImpl page;
  auto* web_contents() { return &page; }
  struct Visit { bool background_meeting = false; int visibility_deadline = 0; } visit;
  struct Timer { int stops = 0; void Stop() { ++stops; } } meeting_wait_;
  VISIBILITY
};
int main() {
  Observer observer;
  auto& page = observer.page;
  auto& view = page.frame.view;
  observer.SetMeetingBackground(false);
  page.captured = true;
  observer.SetMeetingBackground(true);
  page.captured = false;
  page.frame.active = false;
  observer.SetMeetingBackground(true);
  assert(!view.changes && !observer.visit.background_meeting);
  page.frame.active = true;
  observer.SetMeetingBackground(true);
  assert(view.current == State::kHiddenButPainting);
  observer.SetMeetingBackground(false);
  assert(view.current == State::kVisible && observer.meeting_wait_.stops == 1);
  observer.SetMeetingBackground(true);
  page.actual = State::kHidden; // user switched tabs during the request
  observer.SetMeetingBackground(false);
  assert(view.current == State::kHidden && !observer.visit.background_meeting);
  int changes = view.changes;
  observer.SetMeetingBackground(true);
  assert(view.changes == changes);
  page.actual = State::kVisible;
  observer.SetMeetingBackground(false);
  assert(view.current == State::kVisible);
}
"""
        links_settings_test.LinksSettingsTests.compile_run(self, fixture.replace("VISIBILITY", visibility))

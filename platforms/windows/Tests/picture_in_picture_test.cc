#include <cassert>
#include <chrono>
#include <functional>
#include <memory>
#include <optional>
#include <vector>

#define FROM_HERE 0
namespace base {
template <class T>
using WeakPtr = std::shared_ptr<T>;
template <class... Args>
auto BindOnce(Args&&... args) {
  return std::bind_front(std::forward<Args>(args)...);
}
struct SequencedTaskRunner {
  static inline std::function<void()> callback;
  static SequencedTaskRunner* GetCurrentDefault() {
    static SequencedTaskRunner runner;
    return &runner;
  }
  void PostTask(int, std::function<void()> task) { callback = std::move(task); }
};
}  // namespace base

namespace media_session::mojom {
enum class MediaSessionAction { kEnterPictureInPicture, kHangUp };
}
namespace content {
using GlobalRenderFrameHostId = int;
enum class PictureInPictureResult { kSuccess, kNotSupported };
struct MediaPlayerId {
  int frame_routing_id;
  bool operator==(const MediaPlayerId&) const = default;
};
struct RenderFrameHost;
struct WeakDocumentPtr {
  RenderFrameHost* frame;
  RenderFrameHost* AsRenderFrameHostIfValid() const { return frame; }
};
struct RenderFrameHost {
  bool IsActive() const { return true; }
  WeakDocumentPtr GetWeakDocumentPtr() { return {this}; }
  static RenderFrameHost* FromID(int id) {
    static RenderFrameHost frames[4];
    return &frames[id];
  }
};
struct WebContents : std::enable_shared_from_this<WebContents> {
  RenderFrameHost* frame = RenderFrameHost::FromID(0);
  bool active = false;
  int fallback = 0;
  auto GetWeakPtr() { return shared_from_this(); }
  auto* GetPrimaryMainFrame() { return frame; }
  auto* media_web_contents_observer() { return this; }
  bool HasPictureInPictureVideo() const { return active; }
  bool HasPictureInPictureDocument() const { return false; }
  bool IsMediaPlayerRemoteAvailable(MediaPlayerId) { return true; }
  auto* GetMediaPlayerRemote(MediaPlayerId) { return this; }
  void RequestEnterPictureInPicture(std::nullopt_t) { ++fallback; }
};
using WebContentsImpl = WebContents;
struct MediaSession {
  static MediaSession* GetIfExists(WebContents*);
  auto GetMediaSessionActionsSync() {
    using Action = media_session::mojom::MediaSessionAction;
    return std::vector{Action::kHangUp, Action::kEnterPictureInPicture};
  }
};
struct MediaSessionImpl : MediaSession {
  RenderFrameHost* routed = RenderFrameHost::FromID(1);
  bool registered = false;
  int invoked = 0;
  bool ShouldRouteAction(media_session::mojom::MediaSessionAction) {
    return registered;
  }
  auto* GetRoutedFrame() { return routed; }
  void EnterPictureInPicture() { ++invoked; }
};
MediaSessionImpl session;
MediaSession* MediaSession::GetIfExists(WebContents*) {
  return &session;
}
}  // namespace content
struct MediaCaptureDevicesDispatcher {
  static auto* GetInstance() {
    static MediaCaptureDevicesDispatcher dispatcher;
    return &dispatcher;
  }
  auto* GetMediaStreamCaptureIndicator() { return this; }
  bool IsCapturingUserMedia(void*) { return false; }
  bool IsCapturingDisplay(void*) { return false; }
  bool IsCapturingWindow(void*) { return false; }
  bool IsCapturingTab(void*) { return false; }
};
struct PictureInPictureWindowManager {
  static auto* GetInstance() {
    static PictureInPictureWindowManager manager;
    return &manager;
  }
  content::WebContents *opener = nullptr, *child = nullptr;
  auto* GetWebContents() const { return opener; }
  auto* GetChildWebContents() const { return child; }
  auto EnterVideoPictureInPicture(content::WebContents* page) {
    opener = page;
    child = nullptr;
    return content::PictureInPictureResult::kSuccess;
  }
  bool ExitPictureInPicture() {
    opener = nullptr;
    return true;
  }
};
#include "shared.h"
namespace aven {
struct Delegate {
  virtual content::PictureInPictureResult EnterPictureInPicture(
      content::WebContents*) = 0;
};
struct Window : Delegate {
  content::WebContents* selected = nullptr;
  bool locked = false;
  auto* active() { return selected; }
  bool IsWorkspacePageAccessible(content::WebContents* page) {
    return page == selected && !locked;
  }
#include "admission.h"
};
}  // namespace aven
struct PageToolState {
  bool picture = false, meeting = false, can_picture = false;
  int ads = 0, trackers = 0;
};
namespace aven::tools {
struct Players {
  static Players* FromWebContents(content::WebContents*) {
    static Players players;
    return &players;
  }
  bool call = false;
  std::optional<content::MediaPlayerId> video;
  bool meeting() { return call; }
  auto Video() { return video; }
};
#include "target.h"
}  // namespace aven::tools
enum class PageTool { kCounts };
struct Panel {
  struct Timer {
    Timer CreateTimer() { return {}; }
    Timer DispatcherQueue() { return {}; }
    std::function<void(int, int)> tick;
    void Tick(auto cb) { tick = cb; }
    void Interval(std::chrono::seconds delay) { assert(delay.count() == 1); }
    void Start() {}
  } timer_, panel_;
  struct Model : PageToolState {
    bool blocking = false, updating = false;
  } model_;
  using Visit = void (*)(void*, const PageToolState*);
  struct Binding {
    std::function<bool(int, int, PageTool, const wchar_t*, bool, void*, Visit)>
        perform;
    int owner = 1, generation = 2;
  } tools_;
  std::shared_ptr<int> open_ = std::make_shared<int>(0);
  bool retiring_ = false, password_token_ = false, permission_token_ = false;
  int refreshes = 0;
  void Counts(int, int) { assert(false); }
  bool ReadTools() { assert(false); }
  void ReflectTools(bool) { assert(false); }
  void BuildChoices() { assert(false); }
  void ReflectPicture() { ++refreshes; }
#include "timer.h"
};

int main() {
  using namespace aven;
  using namespace content;
  auto a = std::make_shared<WebContents>();
  auto b = std::make_shared<WebContents>();
  auto* manager = PictureInPictureWindowManager::GetInstance();
  auto& process = base::SequencedTaskRunner::callback;
  Window window;
  window.selected = a.get();
  window.locked = true;
  assert(window.EnterPictureInPicture(a.get()) ==
         PictureInPictureResult::kNotSupported);
  window.locked = false;
  assert(window.EnterPictureInPicture(b.get()) ==
         PictureInPictureResult::kNotSupported);
  assert(!manager->opener);
  assert(window.EnterPictureInPicture(a.get()) ==
         PictureInPictureResult::kSuccess);
  DeferPictureExit(a.get());
  EnterVideoPicture(b.get());
  process();
  assert(manager->opener == b.get());
  DeferPictureExit(b.get());
  EnterVideoPicture(b.get());
  process();
  assert(manager->opener == b.get());
  manager->child = a.get();
  DeferPictureExit(b.get());
  auto replacement = std::make_shared<WebContents>();
  manager->child = replacement.get();
  process();
  assert(manager->opener == b.get());
  DeferPictureExit(b.get());
  b->frame = RenderFrameHost::FromID(3);
  process();
  assert(manager->opener == b.get());
  DeferPictureExit(b.get());
  process();
  assert(!manager->opener);
  MeetingPeers peers;
  UpdateMeetingPeer(peers, 1, 3, "onconnectionstatechange", "connected");
  assert(!peers.empty() && !IsMediaMeeting(a.get(), false, peers));
  UpdateMeetingPeer(peers, 1, 3, "close", "");
  assert(peers.empty() && IsMediaMeeting(a.get(), true, peers));

  auto& players = *tools::Players::FromWebContents(a.get());
  PageToolState state;
  auto refresh = [&] {
    state = {};
    return tools::Media(a.get(), state, 5);
  };
  players.call = true;
  players.video = MediaPlayerId{1};
  assert(!refresh().Apply(a.get()) && !state.can_picture && !a->fallback);
  session.registered = true;
  assert(refresh().Apply(a.get()) && state.meeting && session.invoked == 1);
  players.call = false;
  assert(refresh().Apply(a.get()) && !state.meeting && session.invoked == 2);
  session.routed = RenderFrameHost::FromID(2);
  assert(refresh().Apply(a.get()) && a->fallback == 1);
  auto stale = refresh();
  players.video = MediaPlayerId{2};
  assert(!stale.Current(a.get()) && !stale.Apply(a.get()));
  auto enter = refresh();
  a->active = true;
  EnterVideoPicture(a.get());
  assert(!enter.Apply(a.get()));
  auto exit = refresh();
  EnterVideoPicture(a.get());
  assert(!exit.Apply(a.get()) && manager->opener == a.get());
  assert(refresh().Apply(a.get()) && !manager->opener);

  Panel panel;
  panel.tools_.perform = [&](int, int, PageTool, const wchar_t*, bool,
                             void* output, Panel::Visit visit) {
    refresh();
    visit(output, &state);
    return true;
  };
  panel.BeginCounts();
  auto tick = [&] { panel.timer_.tick(0, 0); };
  a->active = false;
  tick();
  assert(panel.model_.can_picture && !panel.model_.picture);
  players.video.reset();
  tick();
  assert(!panel.model_.can_picture);
  players.call = true;
  tick();
  assert(panel.model_.can_picture && panel.model_.meeting);
  tick();
  assert(panel.refreshes == 3);
  panel.open_.reset();
  players.call = false;
  tick();
  assert(panel.refreshes == 3);
}

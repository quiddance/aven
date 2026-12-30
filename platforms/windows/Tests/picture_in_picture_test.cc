#include <cassert>
#include <chrono>
#include <functional>
#include <memory>
#include <optional>
#include <vector>

#define FROM_HERE 0
namespace base {
struct TimeTicks {
  static inline int now = 0;
  int tick;
  static TimeTicks Now() { return {now}; }
  TimeTicks operator+(int seconds) const { return {tick + seconds}; }
  auto operator<=>(const TimeTicks&) const = default;
};
constexpr int Milliseconds(int n) {
  return n;
}
constexpr int Seconds(int n) {
  return n;
}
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
enum class MediaSessionAction {
  kEnterPictureInPicture,
  kHangUp,
  kToggleMicrophone,
  kToggleCamera
};
}
namespace blink::mojom {
enum class PageVisibilityState { kVisible, kHidden };
}
namespace content {
struct RenderViewHostImpl {
  blink::mojom::PageVisibilityState visibility =
      blink::mojom::PageVisibilityState::kVisible;
  auto* GetPageLifecycleStateManager() { return this; }
  auto& last_acknowledged_state() { return *this; }
};
using GlobalRenderFrameHostId = int;
enum class PictureInPictureResult { kSuccess, kNotSupported };
struct MediaPlayerId {
  int frame_routing_id;
  int player_id = 1;
  bool operator==(const MediaPlayerId&) const = default;
};
struct RenderFrameHost;
struct WeakDocumentPtr {
  RenderFrameHost* frame;
  RenderFrameHost* AsRenderFrameHostIfValid() const { return frame; }
};
struct RenderFrameHost : RenderViewHostImpl {
  auto* GetRenderViewHost() { return this; }
  bool IsActive() const { return true; }
  WeakDocumentPtr GetWeakDocumentPtr() { return {this}; }
  static RenderFrameHost* FromID(int id) {
    static RenderFrameHost frames[4];
    return &frames[id];
  }
};
struct WebContents : std::enable_shared_from_this<WebContents> {
  void* GetBrowserContext() { return nullptr; }
  int GetLastCommittedURL() { return 1; }
  RenderFrameHost* frame = RenderFrameHost::FromID(0);
  bool active = false;
  int fallback = 0;
  base::TimeTicks input{0};
  bool recent = false;
  bool HasRecentInteraction() const { return recent; }
  auto GetLastInteractionTimeTicks() const { return input; }
  auto GetWeakPtr() { return shared_from_this(); }
  auto* GetPrimaryMainFrame() { return frame; }
  auto* media_web_contents_observer() { return this; }
  bool muted = false;
  bool IsAudioMuted() const { return muted; }
  bool IsBeingVisiblyCaptured() const { return false; }
  bool IsCurrentlyAudible() const { return false; }
  bool IsBeingDestroyed() const { return false; }
  bool HasPictureInPictureVideo() const { return active; }
  bool HasPictureInPictureDocument() const { return false; }
  bool IsMediaPlayerRemoteAvailable(MediaPlayerId) { return true; }
  auto* GetMediaPlayerRemote(MediaPlayerId) { return this; }
  void RequestEnterPictureInPicture(std::nullopt_t) { ++fallback; }
};
using WebContentsImpl = WebContents;
struct VideoPictureInPictureWindowControllerImpl {
  std::optional<MediaPlayerId> entering;
  static inline bool present = true;
  static auto* FromWebContents(WebContents*) {
    static VideoPictureInPictureWindowControllerImpl controller;
    return present ? &controller : nullptr;
  }
  auto GetEnteringPlayer() const { return entering; }
};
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
  bool microphone = false, camera = false, hang_up = false;
  bool ShouldRouteAction(media_session::mojom::MediaSessionAction action) {
    using Action = media_session::mojom::MediaSessionAction;
    if (action == Action::kHangUp)
      return hang_up;
    if (action == Action::kToggleMicrophone)
      return microphone;
    if (action == Action::kToggleCamera)
      return camera;
    return registered;
  }
  void EnterAutoPictureInPicture() { assert(false); }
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
  bool captureUserMedia = false;
  bool IsCapturingUserMedia(void*) { return captureUserMedia; }
  bool captureDisplay = false;
  bool IsCapturingDisplay(void*) { return captureDisplay; }
  bool captureWindow = false;
  bool IsCapturingWindow(void*) { return captureWindow; }
  bool captureTab = false;
  bool IsCapturingTab(void*) { return captureTab; }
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
struct GURL {};
struct Profile {
  static Profile* FromBrowserContext(void*) { return nullptr; }
};
enum class ContentSettingsType { AUTO_PICTURE_IN_PICTURE };
constexpr int CONTENT_SETTING_BLOCK = 0;
struct HostContentSettingsMapFactory {
  static inline bool allowed = true;
  static HostContentSettingsMapFactory* GetForProfile(Profile*) {
    static HostContentSettingsMapFactory settings;
    return &settings;
  }
  int GetContentSetting(int, GURL, ContentSettingsType) { return allowed; }
};
#include "shared.h"
#if defined(_WIN32)
uint64_t aven::video_picture_generation = 0;
#endif
struct PageToolState {
  bool picture = false, meeting = false, can_picture = false;
  int ads = 0, trackers = 0, requests = 0;
};
namespace aven::tools {
#include "request.h"
struct Players {
  struct Playback {
    std::optional<content::MediaPlayerId> video;
    auto Video(content::WebContents*) const { return video; }
  } playback;
  int dismissal = 0;
  std::optional<VideoRequest> request;
  std::optional<PictureSession> automatic;
  static Players* FromWebContents(content::WebContents*) {
    static Players players;
    return &players;
  }
  struct {
    std::optional<base::TimeTicks> sent;
    void Cancel(content::WebContents*) {}
  } visit;
  bool call = false;
  std::optional<content::MediaPlayerId> video;
  bool meeting() { return call; }
  auto Video() { return video; }
};
#include "target.h"
}  // namespace aven::tools
namespace aven {
struct ClearState {
  enum {
    AVEN_TAB_CLEAR_AUDIBLE = 1,
    AVEN_TAB_CLEAR_MEETING = 2,
    AVEN_TAB_CLEAR_PICTURE_IN_PICTURE = 4
  };
  content::WebContents* page_;
  bool media_observed_from_creation_ = true;
  std::set<int> capturing_frames_, playing_media_;
  MeetingPeers connections_;
  explicit ClearState(content::WebContents* page) : page_(page) {}
  auto* web_contents() const { return page_; }
#include "clear.h"
};
struct Delegate {
  virtual content::PictureInPictureResult EnterPictureInPicture(
      content::WebContents*) = 0;
};
struct Window : Delegate {
  content::WebContents* selected = nullptr;
  bool locked = false, away = false, eligible = true;
  int updates = 0;
  bool PlaybackSource(content::WebContents*) const { return eligible; }
  bool PlaybackBackground() const { return away; }
  bool RegularWindowHasForeground() const { return !away; }
  bool PlaybackMounted(content::WebContents* page) const {
    return page == selected;
  }
  void QueuePlayback() { ++updates; }
  struct Factory {
    bool GetWeakPtr() const { return true; }
  } weak_factory_;
  auto* active() const { return selected; }
  bool IsWorkspacePageAccessible(content::WebContents* page) {
    return page && !locked;
  }
#include "interaction.h"
#include "playback.h"
#include "admission.h"
};
}  // namespace aven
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
  void Counts(int, int, int) { assert(false); }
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
  // The active owner can explicitly request video. Background renderers
  // must match a pending, eligible and unexpired sidebar request.
  auto& source = *tools::Players::FromWebContents(b.get());
  const MediaPlayerId player{1};
  source.playback.video = player;
  auto attempt = [&] {
    return window.RequestPlaybackPicture(b.get(), source, player, true);
  };
  auto admitted = [&] {
    return window.EnterPictureInPicture(b.get()) ==
           PictureInPictureResult::kSuccess;
  };
  // An automatic meeting response may never open a video simply because
  // the source is selected. Even a stale reply cannot replace another PiP.
  source.visit.sent = base::TimeTicks::Now();
  window.selected = b.get();
  window.away = true;
  assert(!admitted());
  HostContentSettingsMapFactory::allowed = false;
  assert(!admitted());
  manager->opener = a.get();
  base::TimeTicks::now += 4;
  assert(!admitted() && manager->opener == a.get());
  window.away = false;
  assert(!admitted() && manager->opener == a.get());
  b->recent = true;
  b->input = base::TimeTicks::Now();
  window.away = true;
  assert(!admitted());
  window.away = false;
  window.eligible = false;
  assert(!admitted());
  window.eligible = true;
  assert(admitted() && !source.visit.sent && !source.automatic);
  manager->ExitPictureInPicture();
  b->recent = false;
  window.selected = a.get();
  assert(!attempt());
  HostContentSettingsMapFactory::allowed = true;
  b->muted = true;
  assert(!attempt());
  b->muted = false;
  assert(attempt() && !attempt());
  using Controller = VideoPictureInPictureWindowControllerImpl;
  auto* controller = Controller::FromWebContents(b.get());
  Controller::present = false;
  assert(!admitted());
  Controller::present = true;
  assert(!admitted());  // No synchronous player.
  controller->entering = MediaPlayerId{1, 2};
  assert(!admitted() && !manager->opener);  // Site chose another video.
  controller->entering = MediaPlayerId{2, 1};
  assert(!admitted() && !manager->opener);  // Same number, different frame.
  controller->entering = player;
  HostContentSettingsMapFactory::allowed = false;
  assert(!admitted());
  HostContentSettingsMapFactory::allowed = true;
  assert(attempt());
  b->muted = true;
  assert(!admitted());  // Tab was muted after dispatch.
  b->muted = false;
  assert(attempt());
  source.playback.video = MediaPlayerId{2};
  assert(!admitted());
  source.playback.video = player;
  assert(attempt());
  source.call = true;
  assert(!admitted());
  source.call = false;
  assert(attempt());
  source.dismissal = 1;
  assert(!admitted());
  source.dismissal = 0;
  assert(attempt());
  base::TimeTicks::now += 3;
  assert(!admitted());
  assert(attempt());
  window.selected = b.get();
  assert(!admitted());  // Already returned.
  // Declined entry must not mistake an old interaction or a delayed
  // response for a new manual click on the now visible page.
  window.selected = a.get();
  b->input = base::TimeTicks::Now();
  b->recent = true;
  assert(attempt());
  window.selected = b.get();
  base::TimeTicks::now += 3;
  assert(!admitted() && source.request && !source.request->Live());
  window.selected = a.get();
  assert(attempt());
  window.selected = b.get();
  base::TimeTicks::now += 4;
  controller->entering = MediaPlayerId{1, 2};
  assert(!admitted() && source.request &&
         !source.request->Live());  // Expire even a mismatch.
  for (int elapsed : {1, 5}) {
    window.selected = a.get();
    assert(attempt());
    window.selected = b.get();
    base::TimeTicks::now += elapsed;
    b->input = base::TimeTicks::Now();
    assert(admitted() && !source.automatic && !source.request);
    manager->ExitPictureInPicture();
  }
  controller->entering = player;
  b->recent = false;
  window.selected = a.get();
  assert(attempt());
  window.eligible = false;
  assert(!admitted());
  window.eligible = true;
  window.selected = b.get();
  assert(source.request && source.request->cancelled);
  assert(!admitted() && !admitted());  // Pending entry was cancelled.
  assert(!attempt());  // No automatic grant without fresh interaction.
  ++base::TimeTicks::now;
  b->input = base::TimeTicks::Now();
  b->recent = true;
  assert(admitted() && !source.automatic && !source.request);
  manager->ExitPictureInPicture();

  window.selected = a.get();
  assert(attempt());
  // WatchPlayback revokes the request before the transferred page becomes
  // selected in its new owner. The old interaction cannot acknowledge it.
  ++base::TimeTicks::now;
  b->input = base::TimeTicks::Now();
  source.request->Cancel();
  Window receiving;
  receiving.selected = b.get();
  auto transferred = [&] {
    return receiving.EnterPictureInPicture(b.get()) ==
           PictureInPictureResult::kSuccess;
  };
  assert(!transferred());
  receiving.away = true;
  ++base::TimeTicks::now;
  b->input = base::TimeTicks::Now();
  assert(!transferred());  // Minimized or otherwise backgrounded.
  receiving.away = false;
  assert(transferred() && !source.automatic && !source.request);
  manager->ExitPictureInPicture();
  b->recent = false;
  // A later player-specific automatic request still works after a decline.
  source.visit.sent = base::TimeTicks::Now();
  ++base::TimeTicks::now;
  assert(attempt() && admitted());
  source.visit.sent.reset();
  assert(source.automatic && source.automatic->Current(b.get()));
  assert(!attempt());
  EnterVideoPicture(b.get());  // User replaces this exact session.
  assert(!source.automatic->Exit());
  source.automatic.reset();
  manager->ExitPictureInPicture();
  assert(window.RequestPlaybackPicture(b.get(), source, player, false));
  assert(admitted() && !source.automatic);
  manager->ExitPictureInPicture();
  session.invoked = 0;
  b->fallback = 0;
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
  assert(!HasActiveMedia(a.get(), false));
  assert(HasActiveMedia(a.get(), true));
  auto* capture = MediaCaptureDevicesDispatcher::GetInstance();
  for (bool* flag : {&capture->captureUserMedia, &capture->captureDisplay,
                     &capture->captureWindow, &capture->captureTab}) {
    *flag = true;
    assert(HasActiveMedia(a.get(), false));
    assert(IsMediaMeeting(a.get(), false, peers));
    *flag = false;
  }
  assert(!HasActiveMedia(a.get(), false));
  UpdateMeetingPeer(peers, 1, 3, "close", "");
  assert(peers.empty() && IsMediaMeeting(a.get(), true, peers));

  auto& players = *tools::Players::FromWebContents(a.get());
  PageToolState state;
  auto refresh = [&](bool allow_document = true) {
    state = {};
    return tools::Media(a.get(), state, 5, allow_document);
  };
  players.call = true;
  players.video = MediaPlayerId{1};
  assert(!refresh().Apply(a.get()) && !state.can_picture && !a->fallback);
  ClearState tab(a.get());
  auto quiet = [&] {
    const bool detected = IsMediaMeeting(a.get(), false, peers,
                                         MeetingDetection::kIncludeQuietCalls);
    assert(!IsMediaMeeting(a.get(), false, peers));  // macOS active media.
    assert(tab.ClearMediaFlags() ==
           (detected ? ClearState::AVEN_TAB_CLEAR_MEETING : 0));
    return detected;
  };
  session.hang_up = true;
  assert(quiet() && !PictureHandler(a.get()));
  session.hang_up = false;
  session.microphone = true;
  assert(!quiet());
  session.registered = true;
  assert(quiet());
  assert(!refresh(false).Apply(a.get()) && !state.can_picture && state.meeting);
  session.microphone = false;
  session.camera = true;
  assert(quiet());
  session.camera = false;
  assert(!quiet());
  tab.media_observed_from_creation_ = false;
  assert(!tab.ClearMediaFlags());
  players.visit.sent = base::TimeTicks::Now();
  assert(refresh().Apply(a.get()) && state.meeting && session.invoked == 1);
  assert(!players.visit.sent);
  players.call = false;
  players.visit.sent = base::TimeTicks::Now();
  assert(refresh().Apply(a.get()) && !state.meeting && session.invoked == 2);
  assert(!players.visit.sent);
  assert(refresh(false).Current(a.get()) && state.can_picture);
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

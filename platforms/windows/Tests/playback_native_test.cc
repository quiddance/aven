#include <algorithm>
#include <cassert>
#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <utility>
#include <vector>

#define FROM_HERE 0
constexpr bool FALSE = false;
using HWND = int;
using DWORD = unsigned;
#include "display.h"
#include "departure.h"

namespace base {
struct TimeTicks {
  static inline int tick = 0;
  int value;
  static TimeTicks Now() { return {tick}; }
  TimeTicks operator+(int seconds) const { return {value + seconds}; }
  auto operator<=>(const TimeTicks&) const = default;
};
int Seconds(int n) {
  return n;
}
template <class T>
using WeakPtr = std::shared_ptr<T>;
struct Timer {
  bool running = false;
  bool IsRunning() const { return running; }
  void Stop() { running = false; }
  template <class F>
  void Start(int, int, F) {
    running = true;
  }
};
using OneShotTimer = Timer;
using RepeatingTimer = Timer;
int Milliseconds(int value) {
  return value;
}
template <class... Args>
int BindOnce(Args&&...) {
  return 0;
}
template <class... Args>
auto BindRepeating(Args&&... args) {
  return std::bind_front(std::forward<Args>(args)...);
}
std::wstring UTF16ToWide(const std::wstring& text) {
  return text;
}
}  // namespace base

struct WindowsWindow;
namespace content {
using MediaPlayerId = int;
struct NavigationHandle {
  bool primary = false;
  bool IsInPrimaryMainFrame() const { return primary; }
};
struct WebContentsObserver {
  virtual void DidStartNavigation(NavigationHandle*) = 0;
};
struct WebContents;
struct MediaSession {
  bool previous = false, next = false;
  int step = 0;
  static MediaSession* GetIfExists(WebContents*);
  void NextTrack() { ++step; }
  void PreviousTrack() { --step; }
};
}  // namespace content
struct Controller {
  bool supported = true, playing = true;
  int toggles = 0;
  std::optional<int> player;
  std::optional<int> Video(void*) const {
    return playing ? player : std::nullopt;
  }
  std::optional<bool> Playing(void*) const { return playing; }
  bool CanToggle(void*, bool) const { return supported; }
  bool Toggle(void*, bool expected) {
    assert(supported && playing == expected);
    ++toggles;
    return true;
  }
};
struct PictureSession {
  content::WebContents* source;
  bool Current(content::WebContents* page) const;
  bool Exit() const;
};
namespace tools {
#include "request.h"
struct Players : content::WebContentsObserver {
  static Players* FromWebContents(content::WebContents*);
  Controller playback;
  std::function<void()> changed;
  void ObserveSession() {}
  uint64_t token = 0;
  bool returning = false, away = true, dismissed_picture = false;
  int dismissal = 0;
  bool meeting = false, present = true;
  bool Eligible() const { return present && !meeting; }
  bool HasSource() const { return present; }
  std::optional<PictureSession> automatic, exit;
  std::optional<int> video;
  std::optional<VideoRequest> request;
  void DidStartNavigation(content::NavigationHandle*) override;
};
#include "navigation.h"
}  // namespace tools
namespace content {
struct WebContents {
  explicit WebContents(WindowsWindow* owner) : owner(owner) {}
  WindowsWindow* owner;
  bool pending = false, valid = true, locked = false, floating = false,
       muted = false;
  int exits = 0, generation = 0;
  struct Document {
    WebContents* page;
    int generation;
    auto* AsRenderFrameHostIfValid() const {
      return page->generation == generation ? page : nullptr;
    }
  };
  Document GetWeakDocumentPtr() { return {this, generation}; }
  auto GetWeakPtr() {
    return std::shared_ptr<WebContents>(this, [](WebContents*) {});
  }
  tools::Players players;
  MediaSession session;
  WindowsWindow* GetDelegate() const { return owner; }
  bool IsBeingDestroyed() const { return false; }
  bool IsCrashed() const { return false; }
  bool IsActive() const { return valid; }
  bool GetPendingEntry() const { return pending; }
  auto& GetController() { return *this; }
  auto* GetPrimaryMainFrame() { return this; }
  bool HasPictureInPictureVideo() const { return floating; }
  std::wstring GetTitle() const { return L"Source"; }
  bool IsAudioMuted() const { return muted; }
  void SetAudioMuted(bool value) { muted = value; }
};
MediaSession* MediaSession::GetIfExists(WebContents* page) {
  return &page->session;
}
}  // namespace content
tools::Players* tools::Players::FromWebContents(content::WebContents* page) {
  return &page->players;
}
bool PictureSession::Current(content::WebContents* page) const {
  return page == source && page->floating;
}
bool PictureSession::Exit() const {
  assert(Current(source));
  ++source->exits;
  source->floating = false;
  return true;
}
enum class MediaAction { kPreviousTrack, kNextTrack };
bool HasMediaAction(content::WebContents* page, MediaAction action) {
  return action == MediaAction::kPreviousTrack ? page->session.previous
                                               : page->session.next;
}
int minimized = 0;
bool IsIconic(int) {
  return minimized != 0;
}
struct Delegate {
  virtual bool ActivatePlayback(content::WebContents* page) = 0;
};
struct WindowsWindow : Delegate {
  using Page = content::WebContents;
  struct WindowPresentationContext {};
  struct Pane {
    struct Frame {
      bool GetVisible() { return true; }
    }* frame = nullptr;
    struct Web {
      Page* mounted = nullptr;
      Page* web_contents() { return mounted; }
    }* web = nullptr;
  };
  struct {
    int id() const { return 0; }
  } web_prompt_;
  struct {
    WindowsWindow* owner;
    auto GetWeakPtr() const {
      return std::shared_ptr<WindowsWindow>(owner, [](WindowsWindow*) {});
    }
  } weak_factory_{this};
  int host_ = 1, front = 1, publications = 0, auto_requests = 0,
      manual_requests = 0;
  bool board_ = true, parked_ = false, pinned_close_queued_ = false,
       pinned_retire_failed_ = false;
  bool pinned_permission_ = false, pinned_password_ = false, iconic = false;
  bool closed = false, busy = false, library = false;
  void ActivateExternalWindow() { front = host_; }
  bool RegularWindowHasForeground() const { return front == host_ && !library; }
  std::vector<Pane> panes_;
  Page* selected = nullptr;
  std::function<void()> on_prepare;
  std::vector<uint64_t> tokens;
  PlaybackAction invoke = nullptr;
  bool WindowClosePending() const { return closed; }
  bool RegularRestoreBusy() const { return busy; }
  bool ApplicationQuitPending() const { return false; }
  bool IsPinnedRegularOwner() const { return true; }
  bool CanRetainRegularPage(Page* page) const { return !page->locked; }
  bool IsWindowVisible(int) const { return true; }
  bool IsWindowEnabled(int) const { return true; }
  int GetForegroundWindow() const { return front; }
  void GetWindowThreadProcessId(int h, DWORD* value) const {
    *value = h == 2 ? 2 : 1;
  }
  DWORD GetCurrentProcessId() const { return 1; }
  Page* active() const { return selected; }
  void QueuePlayback() {}
  bool ReturnToPlayback(Page* page) {
    selected = page;
    return true;
  }
  bool PrepareSpaceSwitch() {
    library = false;
    if (on_prepare)
      on_prepare();
    return true;
  }
  using Advance = int (*)(int, int, int, int);
  static Advance PlaybackDismissal() {
    return [](int, int available, int playing, int dismiss) {
      assert(available && dismiss);
      return playing ? 1 : 2;
    };
  }
  std::vector<uint8_t> LivePageFavicon(Page*) { return {}; }
  bool RequestPlaybackPicture(Page* page,
                              tools::Players& players,
                              int id,
                              bool automatic) {
    assert(page->players.playback.player == id && players.Eligible());
    automatic ? ++auto_requests : ++manual_requests;
    return true;
  }
  void* PresentationContext() { return this; }
  template <class T>
  static WindowsWindow* CallbackWindow(void* value) {
    return static_cast<WindowsWindow*>(value);
  }
  WindowsWindow() {
    set_playback_ = [](HWND owner, void* context, void* sender,
                       PlaybackAction action, const PlaybackRow* rows,
                       size_t count) {
      auto& window = *static_cast<WindowsWindow*>(context);
      assert(sender == context && owner == window.host_ && !window.iconic);
      window.invoke = action;
      window.tokens.clear();
      ++window.publications;
      for (size_t i = 0; i < count; ++i) {
        assert(rows[i].token && std::wstring(rows[i].title) == L"Source");
        window.tokens.push_back(rows[i].token);
      }
      return true;
    };
  }
#include "native.h"
};

int main() {
  using Cmd = PlaybackCommand;
  WindowsWindow window;
  auto first = std::make_shared<content::WebContents>(&window);
  auto other = std::make_shared<content::WebContents>(&window);
  auto& state = first->players;
  window.playback_pages_ = {first, other};
  window.selected = first.get();
  state.playback.player = 8;
  other->players.meeting = true;
  window.PublishPlayback();
  assert(window.tokens.size() == 1 && !window.auto_requests);
  auto token = window.tokens.front();
  auto run = [&](Cmd action) { return window.invoke(&window, token, action); };
  other->players.meeting = false;
  window.selected = other.get();
  WindowsWindow::Pane::Frame frame;
  WindowsWindow::Pane::Web web{first.get()};
  window.panes_.push_back({&frame, &web});
  window.PublishPlayback();
  assert(window.tokens.size() == 2 && !window.auto_requests);
  window.panes_.clear();
  window.PublishPlayback();
  window.PublishPlayback();
  assert(window.auto_requests == 1);
  assert(!run(Cmd::kPrevious) && !run(Cmd::kNext));
  first->session.next = true;
  assert(run(Cmd::kNext) && first->session.step == 1);
  assert(run(Cmd::kMute) && !run(Cmd::kMute) && first->muted);
  assert(run(Cmd::kUnmute) && !first->muted);
  assert(!run(Cmd::kPlay));
  state.playback.supported = false;
  assert(!run(Cmd::kPause));
  state.playback.supported = true;
  assert(run(Cmd::kPause) && state.playback.toggles == 1);
  assert(window.selected == other.get());
  state.meeting = true;
  assert(!run(Cmd::kDismiss) && !run(Cmd::kMute));
  state.meeting = false;
  first->pending = true;
  assert(!run(Cmd::kPause));
  first->pending = false;
  first->locked = true;
  assert(!run(Cmd::kReturn));
  window.PublishPlayback();
  assert(window.tokens.size() == 1);
  first->locked = false;
  window.PublishPlayback();
  assert(!run(Cmd::kMute));
  token = state.token;
  assert(run(Cmd::kPicture) && window.manual_requests == 1);
  first->floating = true;
  assert(run(Cmd::kReturn));
  window.PublishPlayback();
  assert(first->floating && !first->exits);
  assert(run(Cmd::kExitPicture) && first->exits == 1);
  first->floating = true;
  state.automatic.emplace(first.get());
  window.PublishPlayback();
  assert(!first->floating && first->exits == 2);
  window.front = 2;
  window.PublishPlayback();
  assert(window.auto_requests == 2 && !run(Cmd::kReturn));
  window.front = 3;
  window.PublishPlayback();
  assert(window.auto_requests == 2 && state.away);
  window.front = 1;
  window.PublishPlayback();
  assert(!state.away);
  minimized = 1;
  window.iconic = true;
  const int count = window.publications;
  window.PublishPlayback();
  assert(window.playback_settle_.running && window.auto_requests == 2);
  window.playback_settle_.Stop();
  window.PublishPlayback();
  assert(window.auto_requests == 3 && window.publications == count);
  minimized = 0;
  window.iconic = false;
  window.PublishPlayback();
  other->players.playback.player = 9;
  window.panes_.push_back({&frame, &web});
  window.selected = other.get();
  window.PublishPlayback();
  window.front = 2;
  window.PublishPlayback();
  assert(window.auto_requests == 3);  // Two videos departing together.
  window.front = 1;
  window.PublishPlayback();
  // Chromium Return to Tab closes History/Downloads before it checks
  // regular browsing focus. Navigation or focus loss cancels the handoff.
  window.library = true;
  state.returning = true;
  window.front = 2;
  assert(window.ActivatePlayback(first.get()) && !window.library);
  assert(window.selected == first.get() &&
         !window.ActivatePlayback(first.get()));
  window.selected = other.get();
  state.returning = true;
  window.on_prepare = [&] { ++first->generation; };
  assert(window.ActivatePlayback(first.get()) &&
         window.selected == other.get());
  state.returning = true;
  window.on_prepare = [&] { window.front = 2; };
  assert(window.ActivatePlayback(first.get()) &&
         window.selected == other.get());
  window.front = 1;
  window.on_prepare = [&] { state.token++; };
  assert(!run(Cmd::kReturn));  // Replaced during UI dismissal.
  token = state.token;
  assert(run(Cmd::kDismiss) && !run(Cmd::kDismiss));
  assert(state.playback.toggles == 2 && state.dismissal);
  token = other->players.token;
  other->players.playback.playing = false;
  assert(run(Cmd::kDismiss) && !other->players.playback.toggles);
  window.PublishPlayback();
  assert(window.tokens.empty());

  // SetOwner precedes SetDelegate on a transfer. A still-playing document
  // needs an initial publication even when Chromium sends no new event.
  WindowsWindow receiving;
  state.dismissal = 0;
  auto start_request = [&] {
    state.request = tools::VideoRequest{8, base::TimeTicks::Now(), true};
    assert(state.request->Live());
    ++base::TimeTicks::tick;
  };
  auto revoked = [&] {
    return state.request && !state.request->Live() &&
           state.request->cancelled == base::TimeTicks::Now();
  };
  start_request();
  state.returning = true;
  state.away = false;
  receiving.WatchPlayback(first.get());
  assert(revoked() && !state.returning && state.away);
  first->owner = &receiving;
  receiving.PublishPlayback();
  assert(receiving.tokens.size() == 1 && !receiving.auto_requests);
  assert(!window.PerformPlayback(state.token, Cmd::kMute));
  assert(receiving.PerformPlayback(state.token, Cmd::kMute));
  start_request();
  content::NavigationHandle navigation;
  state.DidStartNavigation(&navigation);
  assert(state.request->Live());  // Unrelated iframe.
  navigation.primary = true;
  state.DidStartNavigation(&navigation);
  assert(revoked());  // Even before the next publication.
  start_request();
  first->pending = true;
  receiving.PublishPlayback();
  assert(revoked());
  first->pending = false;
  receiving.PublishPlayback();
  assert(revoked() && !receiving.auto_requests);
  start_request();
  state.present = false;
  state.changed();
  receiving.PublishPlayback();
  assert(receiving.tokens.empty() && !state.token && revoked());
}
